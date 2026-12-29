defmodule BezgelorWorld.Spell.CreatureFieldTest do
  @moduledoc """
  GitHub #2304: a player who had left a creature's circle on the ground went on taking its damage for as long as the spell
  lasts, and one who walked in later took none. The field that a creature's own ability lays (`own_ability`,
  `Spell.GroundField`) hurts whoever stands in it, where the client draws it (`Spell.Caster`, `stand_field/10`). In a real
  zone, with spells of the client's tables.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias BezgelorCore.{AI, Telegraph}
  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.Spell.GroundField
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @pos {1000.0, 10.0, 1000.0}
  @health 1_000_000
  # Bilge Bile: a 4 m circle that stays where it was laid, 7 s, a tick a second.
  @bile 54_731
  # Contamination Cloud: 5 m round its creature and going with it, 5 s, a tick every 0.5 s.
  @cloud 57_396
  # Angry Swarm: 2 s of a circle on the ground, then the swarm in it (its Proxy spell, 5 m, 10 s).
  @angry_swarm 56_074
  @swarm 56_075
  # Ice Breath of a Yeti Snowstalker.
  @ice_breath 55_635
  @snowstalker 51_126

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id, foe: foe(zone, world_id, @pos)}
  end

  # It stands where it is and does nothing of its own.
  defp foe(zone, world_id, position) do
    foe = spawn_creature(world_id, position, level: 10, health: @health)

    :ok =
      Instance.update_creature(
        zone,
        foe,
        &Map.put(&1, :script_flags, %{passive: true, stationary: true})
      )

    foe
  end

  defp at(distance), do: ahead(@pos, 0.0, distance)

  # Entering fills a player's health to the maximum of their properties. Set above it afterwards, it outlasts every field
  # here and does not come back by itself, so each tick shows.
  defp enter(ctx, id, distance) do
    player = enter_player(ctx.zone, id, level: 10, position: at(distance), luck: false)
    set_player_health(ctx.zone, player, @health)
    player
  end

  defp lays(ctx, spell4_id, target, opts \\ %{own_ability: true}) do
    request = %{
      spell4_id: spell4_id,
      target_id: target,
      target_position: position(ctx, target),
      user_initiated: false
    }

    send(zone_pid(ctx.zone), {:creature_delayed_cast, ctx.foe, Map.merge(request, opts)})
  end

  defp position(%{foe: foe}, foe), do: @pos
  defp position(ctx, player), do: player(ctx.zone, player).position

  defp zone_pid({world_id, instance}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp health(ctx, player), do: player(ctx.zone, player).health

  defp ticks(ctx, player, spell4_id) do
    for {_, %{spell4_id: ^spell4_id, periodic: %{}} = aura} <-
          Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{},
        do: aura
  end

  defp ticks?(ctx, player, spell4_id), do: ticks(ctx, player, spell4_id) != []

  # Its cast may wait longer for its Finish than it lies: Bilge Bile's Proxy row leaves 20 s of Power Depletion on its target.
  defp lies?(ctx) do
    now = System.monotonic_time(:millisecond)

    case zone_state(ctx.zone).creature_casters[ctx.foe] do
      nil -> false
      caster -> Enum.any?(caster.finishing, fn {_, entry} -> match?(%{standing: %{until: u}} when now < u, entry) end)
    end
  end

  # `enter/3` left the living above their maximum.
  defp assert_zone_consistent(ctx) do
    for guid <- Map.keys(zone_state(ctx.zone).player_info) do
      raised = &%{&1 | max_health: max(&1.max_health, &1.health)}
      :ok = Instance.update_entity(ctx.zone, guid, raised)
    end

    assert_consistent(ctx.zone)
  end

  defp held_inside(ctx) do
    for {_, %{standing: field}} <- zone_state(ctx.zone).creature_casters[ctx.foe].finishing,
        guid <- field.inside,
        do: guid
  end

  test "who steps out takes nothing more, and who walks in takes the ticks for the time left",
       ctx do
    inside = enter(ctx, 23_041, 2.0)
    outside = enter(ctx, 23_042, 20.0)
    lays(ctx, @bile, inside)
    eventually(fn -> health(ctx, inside) < @health end)
    refute ticks?(ctx, outside, @bile)

    move(ctx.zone, inside, at(20.0))
    eventually(fn -> not ticks?(ctx, inside, @bile) end, 1_000, "still ticks outside the field")
    left_with = health(ctx, inside)
    assert lies?(ctx), "the field was over before the player had left it"

    move(ctx.zone, outside, at(2.0))
    eventually(fn -> ticks?(ctx, outside, @bile) end, 1_000, "nothing happens to who walks in")
    assert Enum.all?(ticks(ctx, outside, @bile), &(&1.duration > 0 and &1.duration < 7_000))
    eventually(fn -> health(ctx, outside) < @health end, 2_000)

    eventually(fn -> not lies?(ctx) and not ticks?(ctx, outside, @bile) end, 9_000)
    assert health(ctx, inside) >= left_with
    assert_zone_consistent(ctx)
  end

  test "who stands still in it to the end takes as many ticks as before", ctx do
    still = enter(ctx, 23_043, 2.0)

    # The aura is the one the press gave them: its effect and its end do not change while they stand there.
    given = fn opts ->
      lays(ctx, @bile, still, opts)
      eventually(fn -> ticks?(ctx, still, @bile) end)
      [first] = ticks(ctx, still, @bile)

      seen =
        for _ <- 1..60, reduce: [] do
          seen ->
            Process.sleep(100)
            for(a <- ticks(ctx, still, @bile), do: {a.effect_unique_id, a.expires_at}) ++ seen
        end

      assert Enum.uniq(seen) == [{first.effect_unique_id, first.expires_at}]
      eventually(fn -> not ticks?(ctx, still, @bile) end, 3_000)
      first.duration
    end

    assert given.(%{}) == given.(%{own_ability: true})
  end

  test "a cast that is not a creature's own ability is as it was", ctx do
    player = enter(ctx, 23_044, 2.0)
    lays(ctx, @bile, player, %{})
    eventually(fn -> ticks?(ctx, player, @bile) end)
    refute lies?(ctx)
    move(ctx.zone, player, at(20.0))
    Process.sleep(1_000)
    assert ticks?(ctx, player, @bile)
  end

  test "a field that goes with its creature lies where the creature stands", ctx do
    player = enter(ctx, 23_045, 2.0)
    lays(ctx, @cloud, ctx.foe)
    eventually(fn -> ticks?(ctx, player, @cloud) end)

    away = ahead(@pos, :math.pi(), 20.0)

    :ok =
      Instance.update_creature(
        ctx.zone,
        ctx.foe,
        &put_in(&1, [Access.key(:entity), Access.key(:position)], away)
      )

    eventually(
      fn -> not ticks?(ctx, player, @cloud) end,
      1_000,
      "it stayed where its creature had stood"
    )

    move(ctx.zone, player, away)
    eventually(fn -> ticks?(ctx, player, @cloud) end, 1_000, "it did not come along")
  end

  test "the field an ability casts with its Proxy row is one as well, and a player who has left before it lands is free",
       ctx do
    player = enter(ctx, 23_046, 6.0)
    lays(ctx, @angry_swarm, player)
    # (its circle is on the ground for 2 s)
    Process.sleep(500)
    move(ctx.zone, player, at(20.0))
    eventually(fn -> lies?(ctx) end, 4_000)
    Process.sleep(600)
    refute ticks?(ctx, player, @swarm)
    left_with = health(ctx, player)
    Process.sleep(2_500)
    assert health(ctx, player) == left_with

    # (it lies where its circle was shown)
    move(ctx.zone, player, at(6.0))
    eventually(fn -> ticks?(ctx, player, @swarm) end, 1_000)
  end

  test "a field whose target has left its circle takes nothing of them, and its creature turns again",
       ctx do
    player = enter(ctx, 23_052, 2.0)
    laid = System.monotonic_time(:millisecond)

    # (as after a cast bar: it stood for this cast, so it holds its facing until the cast has settled)
    :ok = Instance.update_creature(ctx.zone, ctx.foe, &Map.put(&1, :casting_until, laid))

    lays(ctx, @bile, player, %{own_ability: true, target_position: at(15.0)})
    release = fn -> Map.get(creature(ctx.zone, ctx.foe), :facing_release_at) end
    turns_at = eventually(fn -> is_integer(release.()) and release.() end, 2_000)
    assert turns_at < laid + 1_500, "it waits for the end of a field that took nobody"
    assert lies?(ctx)
    Process.sleep(1_300)
    refute ticks?(ctx, player, @bile)
    assert health(ctx, player) == @health
  end

  test "two fields of one spell hurt once, and who leaves the later one is still in the earlier one",
       ctx do
    player = enter(ctx, 23_053, 2.0)
    other = enter(ctx, 23_054, 6.0)
    casts = fn -> for a <- ticks(ctx, player, @bile), do: a.cast_id end

    lays(ctx, @bile, player)
    eventually(fn -> casts.() != [] end)
    [first] = casts.()

    # (4 m circles round 2 m and 6 m: the player stands in both)
    lays(ctx, @bile, other)
    eventually(fn -> match?([cast] when cast != first, casts.()) end, 2_000)
    [second] = casts.()

    # They do not take the player from each other.
    seen =
      for _ <- 1..12 do
        Process.sleep(100)
        casts.()
      end

    assert Enum.uniq(seen) == [[second]]

    move(ctx.zone, player, at(-1.5))
    eventually(fn -> casts.() == [first] end, 1_500, "it stood in the earlier field for nothing")
    move(ctx.zone, player, at(-20.0))
    eventually(fn -> casts.() == [] end, 1_000)
  end

  test "a second field whose target had left its circle does not end the first one's ticks",
       ctx do
    player = enter(ctx, 23_061, 2.0)
    casts = fn -> for a <- ticks(ctx, player, @bile), do: a.cast_id end
    lays(ctx, @bile, player)
    eventually(fn -> casts.() != [] end)
    [first] = casts.()

    # (its look alone is for them, and takes the first one's place)
    lays(ctx, @bile, player, %{own_ability: true, target_position: at(15.0)})
    fields = fn -> zone_state(ctx.zone).creature_casters[ctx.foe].finishing end
    eventually(fn -> Enum.count(fields.(), fn {_, e} -> is_map_key(e, :standing) end) == 2 end)
    eventually(fn -> casts.() == [first] end, 1_000, "it stood in the first field for nothing")

    seen =
      for _ <- 1..10 do
        Process.sleep(100)
        casts.()
      end

    assert Enum.uniq(seen) == [[first]]

    # And so for each that comes after it.
    lays(ctx, @bile, player, %{own_ability: true, target_position: at(15.0)})
    eventually(fn -> Enum.count(fields.(), fn {_, e} -> is_map_key(e, :standing) end) == 3 end)
    eventually(fn -> casts.() == [first] end, 1_000, "the third field took it off for good")
    Process.sleep(500)
    assert casts.() == [first]
  end

  test "another creature's field of the same spell keeps nobody out of this one's", ctx do
    player = enter(ctx, 23_062, 2.0)
    other = enter(ctx, 23_063, 6.0)
    second_foe = foe(ctx.zone, ctx.world_id, ahead(@pos, :math.pi(), 2.0))

    casts = fn foe ->
      for %{caster_guid: ^foe} = a <- ticks(ctx, player, @swarm), uniq: true, do: a.cast_id
    end

    # (5 m circles; the spell is in no stack group, so each creature's own ticks count)
    lays(ctx, @swarm, player)
    eventually(fn -> casts.(ctx.foe) != [] end)
    [first] = casts.(ctx.foe)
    lays(ctx, @swarm, other)
    eventually(fn -> match?([cast] when cast != first, casts.(ctx.foe)) end, 2_000)
    lays(%{ctx | foe: second_foe}, @swarm, player)
    eventually(fn -> casts.(second_foe) != [] end, 2_000)
    # (a look of the first field with all three on the ground)
    Process.sleep(400)

    move(ctx.zone, player, at(-2.5))

    eventually(
      fn -> casts.(ctx.foe) == [first] end,
      1_500,
      "it stood in the first field for nothing"
    )

    assert length(casts.(second_foe)) == 1
  end

  test "a player who dies in a field takes nothing more from it while dead", ctx do
    id = 23_057
    player = enter(ctx, id, 2.0)
    outside = enter(ctx, 23_058, 20.0)

    # A tick's damage goes out as the result of its effect, not as a line of the combat log.
    hurt? = fn packets ->
      Enum.any?(packets, fn {opcode, data} ->
        opcode == :server_spell_effect_result_announce and
          SpellPacketDecode.effect_result_announce(data).target_id == player
      end)
    end

    lays(ctx, @bile, player)
    eventually(fn -> hurt?.(collect(100, id)) end, 3_000, "no tick was sent")

    set_player_health(ctx.zone, player, 1)

    eventually(
      fn -> zone_state(ctx.zone).player_info[player].ghost != nil end,
      2_500,
      "the field did not kill"
    )

    refute ticks?(ctx, player, @bile)
    eventually(fn -> player not in held_inside(ctx) end, 1_000, "the field still holds the dead")

    flush_sent()
    refute hurt?.(collect(1_500, id)), "the dead player was hurt again"
    refute ticks?(ctx, player, @bile)
    assert health(ctx, player) == 0

    # (the field is still there)
    move(ctx.zone, outside, at(2.0))
    eventually(fn -> ticks?(ctx, outside, @bile) end, 1_000, "the field was over")
    refute ticks?(ctx, player, @bile)
    assert_zone_consistent(ctx)
  end

  test "a player who changes world in a field is dropped from it, and the zone logs no error",
       ctx do
    player = enter(ctx, 23_059, 2.0)
    stays = enter(ctx, 23_060, 2.0)
    pid = zone_pid(ctx.zone)
    {elsewhere, _} = start_zone()

    log =
      capture_log(fn ->
        lays(ctx, @bile, player)
        eventually(fn -> ticks?(ctx, player, @bile) and ticks?(ctx, stays, @bile) end)
        {:ok, left} = Instance.leave(ctx.zone, player)
        assert left.health > 0
        ^player = enter(%{ctx | zone: elsewhere}, 23_059, 2.0)

        # (two looks and two ticks)
        eventually(
          fn -> player not in held_inside(ctx) end,
          1_000,
          "the field still holds who has left the world"
        )

        Process.sleep(2_100)
        assert ticks?(ctx, stays, @bile), "the field was over"
        refute ticks?(%{ctx | zone: elsewhere}, player, @bile)
        assert health(%{ctx | zone: elsewhere}, player) == @health
      end)

    refute log =~ "[error]"
    assert zone_pid(ctx.zone) == pid
    assert_zone_consistent(ctx)
  end

  test "nobody walks into the field of a creature that is hidden from them", ctx do
    first = enter(ctx, 23_055, 2.0)
    blind = enter(ctx, 23_056, 20.0)

    :sys.replace_state(
      zone_pid(ctx.zone),
      &put_in(&1.player_info[blind][:hidden_units], MapSet.new([ctx.foe]))
    )

    lays(ctx, @bile, first)
    eventually(fn -> ticks?(ctx, first, @bile) end)
    move(ctx.zone, blind, at(2.0))
    Process.sleep(700)
    refute ticks?(ctx, blind, @bile)
  end

  test "nobody walks into a field their client was not sent, or from a taxi's seat", ctx do
    first = enter(ctx, 23_047, 2.0)
    rider = enter(ctx, 23_048, 20.0)
    lays(ctx, @bile, first)
    eventually(fn -> lies?(ctx) end)

    late = enter(ctx, 23_049, 2.0)
    pid = zone_pid(ctx.zone)
    :sys.replace_state(pid, &put_in(&1.player_info[rider].taxi, %{guid: 1}))

    :sys.replace_state(
      pid,
      &put_in(&1.entities[rider], %{&1.entities[rider] | position: at(2.0)})
    )

    Process.sleep(700)
    refute ticks?(ctx, late, @bile)
    refute ticks?(ctx, rider, @bile)
    assert ticks?(ctx, first, @bile)
    :sys.replace_state(pid, &put_in(&1.player_info[rider].taxi, nil))
  end

  test "a dead creature's field takes in nobody new, and who leaves it is still rid of it", ctx do
    inside = enter(ctx, 23_050, 2.0)
    outside = enter(ctx, 23_051, 20.0)
    lays(ctx, @bile, inside)
    eventually(fn -> ticks?(ctx, inside, @bile) end)

    :ok =
      Instance.update_creature(
        ctx.zone,
        ctx.foe,
        &%{&1 | ai: AI.set_dead(&1.ai), entity: %{&1.entity | health: 0}}
      )

    move(ctx.zone, outside, at(2.0))
    Process.sleep(700)
    assert ticks?(ctx, inside, @bile), "it goes on for who was in it, as before"
    refute ticks?(ctx, outside, @bile)

    move(ctx.zone, inside, at(20.0))
    eventually(fn -> not ticks?(ctx, inside, @bile) end, 1_000)
  end

  test "which spells lay such a field, and when the client draws it" do
    field? = fn id ->
      {:ok, spell4} = Store.get(:spells, id)
      GroundField.field?(spell4)
    end

    for id <- [@bile, @cloud, @swarm, 60_894, 70_633, 58_593, 28_869, 70_291, 75_793, 65_456],
        do: assert(field?.(id), "#{id}")

    # A breath, an ability that only casts one, and Autonomous Support, which goes with its target.
    for id <- [@ice_breath, @angry_swarm, 56_509], do: refute(field?.(id), "#{id}")

    row = fn td -> %Telegraph{telegraph_damage: td, position: @pos} end
    always = row.(%{telegraphDamageFlags: 0x5000, telegraphTimeStartMs: 0, telegraphTimeEndMs: 0})
    hidden = row.(%{telegraphDamageFlags: 0x40, telegraphTimeStartMs: 0, telegraphTimeEndMs: 0})
    late = row.(%{telegraphDamageFlags: 0, telegraphTimeStartMs: 800, telegraphTimeEndMs: 2_000})
    assert GroundField.drawn([always, hidden, late], 0) == [always]
    assert GroundField.drawn([always, hidden, late], 800) == [always, late]
    assert GroundField.drawn([always, hidden, late], 2_000) == [always]
  end

  test "a creature's own ability says so above level 6 in the open world only", ctx do
    CreatureAbilities.put_index(%{@snowstalker => {:designed, [@ice_breath]}})
    on_exit(&CreatureAbilities.reload/0)

    guid =
      spawn_creature(ctx.world_id, ahead(@pos, :math.pi(), 60.0),
        creature_id: @snowstalker,
        level: 10
      )

    {x, y, z} = at = creature(ctx.zone, guid).entity.position
    # (its abilities are looked up as it enters the fight)
    c =
      %{creature(ctx.zone, guid) | ai: AI.enter_combat(AI.new(at, wander_enabled: false), 10)}
      |> CreatureCombat.entered_combat(at)

    says = fn level, world_id ->
      target = %{
        position: {x, y, z + 2.0},
        hit_radius: 1.0,
        faction: 166,
        alive?: true,
        level: level,
        connection: nil,
        world_id: world_id,
        unseen: MapSet.new()
      }

      now = System.monotonic_time(:millisecond)

      c =
        %{c | entity: %{c.entity | level: level}}
        |> Map.merge(%{
          ability_ready: %{@ice_breath => now},
          ability_last_at: nil,
          next_attack_at: now
        })
        |> Map.delete(:casting_until)

      assert {_, [{^guid, %{spell4_id: @ice_breath} = request}]} =
               CreatureCombat.tick(c, %{10 => target}, now)

      Map.get(request, :own_ability, false)
    end

    assert says.(7, 22)
    refute says.(6, 22)
    refute says.(20, 382)
  end
end
