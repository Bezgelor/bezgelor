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
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Spell.GroundField
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Instance, PlayerAuras}

  @pos {1000.0, 10.0, 1000.0}
  @health 1_000_000
  # Bilge Bile: a 4 m circle that stays where it was laid, 7 s, a tick a second.
  @bile 54_731
  # Contamination Cloud: 5 m round its creature and going with it, 5 s, a tick every 0.5 s.
  @cloud 57_396
  # Angry Swarm: 2 s of a circle on the ground, then the swarm in it (its Proxy spell, 5 m, 10 s).
  @angry_swarm 56_074
  @swarm 56_075
  # Toxic Web of the Sanctuary's spiders: 1 s of a circle at its target, then the web there (3 m, 5 s, a tick every 0.5 s).
  @toxic_web 43_845
  @web 43_846
  # The bolt of Stormtalon's Lightning Strike: a circle at the place of its target.
  @lightning_strike 39_596
  # The Warbot's Missile Swarm: a circle at its target, then the hit in it (its Proxy spell, with the same telegraph).
  @missile_swarm 38_589
  @missile_swarm_hit 38_625
  # Tri-Shot of the Eldan Probes: three circles at its target, 8 m apart across its facing, then the hits in circles of its
  # Proxy spell's own.
  @tri_shot 39_037
  @tri_shot_left 5_314
  # Marauder Mortar of Skullcano: a circle where its target stands (its row has no target flag), then the hit in one like it.
  @mortar 46_782
  # Warnings the client draws on their target, with which they go: Golgox's shared damage and a rifleman's Mortar Barrage.
  @shared_damage 56_877
  @mortar_barrage 51_960
  # Bosun Octog's Scab Stab: a line 10 m wide and 100 m long about its target.
  @scab_stab 41_443
  # Blast Force Globe: 8 m round its creature, cast 0.5 s, drawn until 12 s after the cast began, 12 s of ticks every 0.5 s.
  @globe 72_813
  # Spark: every 3 s its creature lays a puddle (its periodic Proxy row: 2.5 m, 20 s, a tick every 0.25 s).
  @spark 77_706
  @puddle 77_670
  # Pulverizing Vault: a spell for a point whose row names no place (targetTypeFlags 0, telegraphDamageFlags 0x1000).
  @vault 39_868
  # A Telekinetic Storm Proxy (targetType 8): its one row lies at the field position (targetTypeFlags 0x8).
  @storm 45_156
  # Ice Breath of a Yeti Snowstalker.
  @ice_breath 55_635
  @snowstalker 51_126
  # The Exile Warbot of Levian Bay (level 6) and its Liquefy: the blow, the ground it leaves, and the burn of who stands there.
  @warbot 25_992
  @liquefy 58_548
  @liquefied 58_593
  @liquefy_burn 46_670

  # Smoldering Pool of Rayna Darkspeaker: 5 m round its unit, a spell without an end that casts 75935 every 0.5 s on who is in it.
  @pool 42_323
  @pool_burn 75_935
  # Noxious Ink of Star-Eater: 4 m, the same without an end, and the next size of it (6 m, the same base spell).
  @ink 86_791
  @more_ink 86_792
  # Void Slip, tier 1: 3.5 s in a plane no ordinary creature is in.
  @void_slip 58_428
  # The beam Disintegrate of Invulnotron leaves: 80 m x 4 m at the unit it was cast at.
  @beam 81_694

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
    # (its client has been shown the creature: a creature's casts go to those alone)
    connection = connection(id)
    CreatureViewers.add(ctx.foe, connection)
    player = enter_player(ctx.zone, id, level: 10, position: at(distance), luck: false, connection: connection)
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

  # The pool's burn asks for the difficulty its unit fights at (Prerequisite 14409 / 14893).
  defp in_a_fight(ctx) do
    :ok = Instance.update_creature(ctx.zone, ctx.foe, &put_in(&1, [Access.key(:script_flags), :difficulty], 0))
  end

  # (a dead creature has no casts)
  defp standing(ctx) do
    caster = zone_state(ctx.zone).creature_casters[ctx.foe] || %{finishing: %{}}
    for {_, %{standing: %{cast: cast}}} <- caster.finishing, do: cast.spell4.id
  end

  test "the field of a spell without an end burns who stands in it, ends at its edge, and goes with its creature", ctx do
    in_a_fight(ctx)
    inside = enter(ctx, 23_081, 2.0)
    outside = enter(ctx, 23_082, 20.0)
    lays(ctx, @pool, ctx.foe)
    eventually(fn -> health(ctx, inside) < @health end, 3_000, "the pool burns nobody")
    refute ticks?(ctx, outside, @pool)

    move(ctx.zone, inside, at(20.0))
    eventually(fn -> not ticks?(ctx, inside, @pool) end, 1_000, "still burns outside the pool")
    left_with = health(ctx, inside)

    # It lies on, for who walks in and for who comes back.
    move(ctx.zone, outside, at(2.0))
    eventually(fn -> health(ctx, outside) < @health end, 3_000, "nothing happens to who walks in")
    assert health(ctx, inside) >= left_with, "hit outside of the pool"
    move(ctx.zone, inside, at(2.0))
    eventually(fn -> health(ctx, inside) < left_with end, 3_000, "nothing happens to who comes back")
    assert standing(ctx) == [@pool]

    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, ctx.foe, inside, 100_000_000)
    eventually(fn -> not ticks?(ctx, inside, @pool) and not ticks?(ctx, outside, @pool) end, 1_500, "it burns on without its creature")
    assert standing(ctx) == []
    assert_zone_consistent(ctx)
  end

  test "who slips into the Void out of such a field comes back without it when its creature has died meanwhile", ctx do
    in_a_fight(ctx)
    player = enter(ctx, 23_085, 2.0)
    planes = fn -> PlayerAuras.planes(zone_state(ctx.zone).player_info[player]) end
    lays(ctx, @pool, ctx.foe)
    eventually(fn -> health(ctx, player) < @health end, 3_000, "the pool burns nobody")

    Instance.cast_spell(ctx.zone, player, %{spell4_id: @void_slip, target_id: player, user_initiated: false})
    eventually(fn -> planes.() == {4, 4} end, 2_000, "not in the Void")
    entered = health(ctx, player)

    :ok =
      Instance.update_creature(
        ctx.zone,
        ctx.foe,
        &%{&1 | ai: AI.set_dead(&1.ai), entity: %{&1.entity | health: 0}}
      )

    eventually(fn -> not ticks?(ctx, player, @pool) and not ticks?(ctx, player, @pool_burn) end, 1_500, "it burns on without its creature")
    assert planes.() == {4, 4}, "back before the field was gone: this shows nothing"
    assert standing(ctx) == []
    assert health(ctx, player) >= entered, "hit in the Void"

    eventually(fn -> planes.() == {1, 1} end, 6_000, "still in the Void")
    back_with = health(ctx, player)
    Process.sleep(1_500)
    refute ticks?(ctx, player, @pool)
    assert health(ctx, player) >= back_with, "it burns again after the Void"
  end

  test "a creature's next field of a spell without an end takes the place of the one before", ctx do
    player = enter(ctx, 23_083, 5.5)
    lays(ctx, @ink, ctx.foe)
    eventually(fn -> standing(ctx) == [@ink] end, 4_000)
    refute ticks?(ctx, player, @ink)
    lays(ctx, @more_ink, ctx.foe)
    eventually(fn -> ticks?(ctx, player, @more_ink) end, 4_000)
    assert standing(ctx) == [@more_ink]
  end

  test "a spell without an end whose ticks a script gives itself lays no field of its own", ctx do
    player = enter(ctx, 23_084, 2.0)
    lays(ctx, @pool, ctx.foe, %{own_ability: true, skip_proxies: [@pool_burn]})
    lays(ctx, @pool, ctx.foe, %{own_ability: true, repeat_ms: 500})
    Process.sleep(1_000)
    assert standing(ctx) == []
    refute ticks?(ctx, player, @pool)
  end

  test "a tick that falls between two looks of its field hurts nobody who has left", ctx do
    # (a tick a second against four looks a second: some of these ticks fall before the first look after the step)
    for n <- 0..2 do
      player = enter(ctx, 23_070 + n, 2.0)
      lays(ctx, @bile, player)
      eventually(fn -> health(ctx, player) < @health end)
      Process.sleep(700 + n * 90)
      move(ctx.zone, player, at(20.0))
      left_with = health(ctx, player)
      Process.sleep(1_300)
      assert health(ctx, player) >= left_with, "hit outside of the field"
      eventually(fn -> not lies?(ctx) end, 9_000)
    end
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

  test "Toxic Web is drawn where it lands, at its target, and who steps out of the web is rid of it", ctx do
    player = enter(ctx, 23_064, 8.0)
    flush_sent()
    lays(ctx, @toxic_web, player)

    # The client draws a circle aimed at a point at the start's field position.
    [start | _] =
      eventually(fn ->
        found = for {:server_spell_start, data} <- collect(100, 23_064), %{spell4_id: @toxic_web} = s <- [SpellPacketDecode.start(data)], do: s
        found != [] and found
      end)

    {x, _, z} = start.field_position
    {px, _, pz} = at(8.0)
    assert_in_delta x, px, 0.1
    assert_in_delta z, pz, 0.1

    # (its damage rows ask for a dungeon's difficulty, which this zone has not: its Root and its look are what it puts on here)
    on? = fn -> Enum.any?(Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}, &match?({_, %{spell4_id: @web}}, &1)) end
    eventually(on?)
    move(ctx.zone, player, at(20.0))
    eventually(fn -> not on?.() end, 1_000, "the web still holds outside of it")
  end

  test "the hit that follows a warning is drawn where the warning was, not where its target has run to (Missile Swarm)", ctx do
    player = enter(ctx, 23_066, 8.0)
    flush_sent()
    lays(ctx, @missile_swarm, player)
    eventually(fn -> List.keymember?(collect(50, 23_066), :server_spell_start, 0) end)
    move(ctx.zone, player, at(20.0))

    hit =
      eventually(fn ->
        found = for {:server_spell_start, data} <- collect(100, 23_066), %{spell4_id: @missile_swarm_hit} = s <- [SpellPacketDecode.start(data)], do: s.field_position
        found != [] and hd(found)
      end)

    {x, _, z} = hit
    {px, _, pz} = at(8.0)
    assert_in_delta x, px, 0.1
    assert_in_delta z, pz, 0.1
  end

  test "a hit in circles of its own lands where the warning lay when its target turns in the meantime (Tri-Shot)", ctx do
    player = enter(ctx, 23_069, 12.0)
    beside = enter(ctx, 23_070, 30.0)
    flush_sent()
    lays(ctx, @tri_shot, player)

    drawn =
      eventually(fn ->
        found = for {:server_spell_start, data} <- collect(100, 23_069), %{spell4_id: @tri_shot} = s <- [SpellPacketDecode.start(data)], do: s.telegraphs
        found != [] and hd(found)
      end)

    left = Enum.find(drawn, &(&1.telegraph_id == @tri_shot_left)).position
    assert Telegraph.distance(left, at(12.0)) > 7.0
    move(ctx.zone, beside, left)
    move(ctx.zone, player, at(12.0), :math.pi() / 2)
    eventually(fn -> health(ctx, player) < @health end, 5_000, "the circle on the target did not hit")
    eventually(fn -> health(ctx, beside) < @health end, 2_000, "who stood in the drawn circle was not hit")
  end

  test "who has left a warning's circle is not hit by what follows it, and who stands in it is", ctx do
    in_a_fight(ctx)

    for {spell4_id, n} <- [{@tri_shot, 0}, {@mortar, 2}] do
      player = enter(ctx, 23_075 + n, 12.0)
      stays = enter(ctx, 23_076 + n, 12.0)
      flush_sent()
      lays(ctx, spell4_id, player)
      eventually(fn -> List.keymember?(collect(50, 23_075 + n), :server_spell_start, 0) end)
      # (within reach of the warning, 20 m: further off nothing follows it)
      move(ctx.zone, player, at(20.0))
      eventually(fn -> health(ctx, stays) < @health end, 6_000, "#{spell4_id}: who stood in the circle was not hit")
      Process.sleep(1_000)
      assert health(ctx, player) == @health, "#{spell4_id}: hit where nothing was drawn"
      for guid <- [player, stays], do: move(ctx.zone, guid, at(60.0))
    end
  end

  test "a warning that goes with its target is followed by a hit where that target is, not where it stood", ctx do
    in_a_fight(ctx)

    for {spell4_id, n} <- [{@shared_damage, 0}, {@mortar_barrage, 2}] do
      player = enter(ctx, 23_081 + n, 2.0)
      stays = enter(ctx, 23_082 + n, 2.0)
      flush_sent()
      lays(ctx, spell4_id, player)
      eventually(fn -> List.keymember?(collect(50, 23_081 + n), :server_spell_start, 0) end)
      move(ctx.zone, player, at(14.0))
      eventually(fn -> health(ctx, player) < @health end, 6_000, "#{spell4_id}: not hit in the circle it is in")
      Process.sleep(1_000)
      assert health(ctx, stays) == @health, "#{spell4_id}: hit where nothing was drawn any more"
      for guid <- [player, stays], do: move(ctx.zone, guid, at(60.0))
    end
  end

  test "a line laid at a target runs as its creature faces, however the target has turned (Scab Stab)", ctx do
    player = enter(ctx, 23_071, 12.0)
    move(ctx.zone, player, at(12.0), 1.0)
    flush_sent()
    lays(ctx, @scab_stab, player)

    start =
      eventually(fn ->
        found = for {:server_spell_start, data} <- collect(100, 23_071), %{spell4_id: @scab_stab} = s <- [SpellPacketDecode.start(data)], do: s
        found != [] and hd(found)
      end)

    foe = Enum.find(start.initial_positions, &(&1.unit_id == ctx.foe))
    aimed = Enum.find(start.initial_positions, &(&1.unit_id == player))
    assert Telegraph.distance(aimed.position, at(12.0)) < 0.1
    assert_in_delta aimed.yaw, foe.yaw, 0.01
    refute_in_delta aimed.yaw, 1.0, 0.1

    for row <- start.telegraphs do
      assert row.attached_unit_id == player
      assert_in_delta row.yaw, foe.yaw, 0.01
    end
  end

  test "a circle that stays at its target's place is drawn there, not under the creature (Lightning Strike, #4229)", ctx do
    player = enter(ctx, 23_065, 8.0)
    flush_sent()
    lays(ctx, @lightning_strike, player)

    named =
      eventually(fn ->
        found = for {:server_spell_start, data} <- collect(100, 23_065), %{spell4_id: @lightning_strike} = s <- [SpellPacketDecode.start(data)], do: s.initial_positions
        found != [] and hd(found)
      end)

    # The caster as caster (0x1), the player as the primary target (0x2) where they stand.
    assert Enum.sort(Enum.map(named, &{&1.unit_id, &1.flags})) == Enum.sort([{ctx.foe, 0x1}, {player, 0x2}])
    {x, _, z} = Enum.find(named, &(&1.unit_id == player)).position
    {px, _, pz} = at(8.0)
    assert_in_delta x, px, 0.1
    assert_in_delta z, pz, 0.1
  end

  test "a cast at a point is drawn there with a row that names no place, and at its creature with rows that hit round it", ctx do
    player = enter(ctx, 23_067, 8.0)
    {px, _, pz} = at(8.0)
    {fx, _, fz} = @pos

    start = fn spell4_id ->
      flush_sent()
      lays(ctx, spell4_id, player)

      eventually(fn ->
        found = for {:server_spell_start, data} <- collect(100, 23_067), %{spell4_id: ^spell4_id} = s <- [SpellPacketDecode.start(data)], do: s
        found != [] and hd(found)
      end)
    end

    named = start.(@vault).initial_positions
    assert {x, _, z} = Enum.find(named, &(&1.unit_id == player)).position
    assert_in_delta x, px, 0.1
    assert_in_delta z, pz, 0.1

    {x, _, z} = start.(@storm).field_position
    assert_in_delta x, fx, 0.1
    assert_in_delta z, fz, 0.1
  end

  test "whom the cast spares its field spares as well", ctx do
    spared = enter(ctx, 23_068, 2.0)
    struck = enter(ctx, 23_069, 2.5)
    lays(ctx, @bile, struck, %{own_ability: true, spared: [spared]})
    eventually(fn -> health(ctx, struck) < @health end)
    # (four looks a second)
    Process.sleep(1_300)
    refute ticks?(ctx, spared, @bile)
    assert health(ctx, spared) == @health
  end

  test "a field that strikes at its cast's own ticks (`field: true`) does not stand once more after them", ctx do
    player = enter(ctx, 23_073, 2.0)
    lays(ctx, @bile, player, %{own_ability: true, field: true})
    eventually(fn -> health(ctx, player) < @health end)

    for _ <- 1..90 do
      refute lies?(ctx)
      Process.sleep(100)
    end

    left_with = health(ctx, player)
    Process.sleep(1_500)
    assert health(ctx, player) >= left_with, "hit after the field's end"
  end

  test "nobody is hit in a field that is drawn no more", ctx do
    player = enter(ctx, 23_074, 2.0)
    began = System.monotonic_time(:millisecond)
    lays(ctx, @globe, ctx.foe)
    eventually(fn -> ticks?(ctx, player, @globe) end, 2_000)
    # Its last tick falls on the end of the drawing, 12 s after the cast began; its spell would tick to 12.5 s.
    eventually(fn -> not ticks?(ctx, player, @globe) end, 13_000)
    assert System.monotonic_time(:millisecond) - began >= 11_900
    caster = %BezgelorWorld.Spell.Caster{finishing: %{7 => %{standing: standing(@pos, 12_000)}}}
    held = %{guid: 1, position: @pos, hit_radius: 1.0}
    left? = &BezgelorWorld.Spell.Caster.left_field?(caster, 7, held, %{guid: 2, position: @pos}, &1)
    refute left?.(12_000)
    assert left?.(12_300)
  end

  # (a field as the caster keeps it, laid at `position` with a cast that began at 0 and drawn until `ends`)
  defp standing(position, ends) do
    circle = %{damageShapeEnum: 0, param00: 4.0, param01: 5.0, telegraphDamageFlags: 0x1000, targetTypeFlags: 1, phaseFlags: 0xFFFFFFFF, telegraphTimeStartMs: 0, telegraphTimeEndMs: ends}
    {:ok, spell4} = Store.get(:spells, @bile)
    %{shown: :all, inside: [1], cast: %{spell4: spell4, started_at: 0}, params: %{phase: -1}, telegraphs: [Telegraph.new(circle, position, 0.0, [])]}
  end

  test "a tick asks where its target stands", _ctx do
    caster = %BezgelorWorld.Spell.Caster{finishing: %{7 => %{standing: standing(@pos, 0)}}}
    left? = &BezgelorWorld.Spell.Caster.left_field?(caster, 7, %{guid: 1, position: &1, hit_radius: 1.0}, %{guid: 2, position: @pos}, 1_000)
    refute left?.(at(2.0))
    assert left?.(at(20.0))
  end

  test "a field goes with its creature: once that is taken off the map its ticks hurt nobody", ctx do
    player = enter(ctx, 23_075, 2.0)
    lays(ctx, @bile, player)
    eventually(fn -> health(ctx, player) < @health end)

    :sys.replace_state(zone_pid(ctx.zone), fn state ->
      %{state | zone_creatures: Creatures.remove(state.zone_creatures, ctx.foe), creature_casters: Map.delete(state.creature_casters, ctx.foe)}
    end)

    move(ctx.zone, player, at(20.0))
    left_with = health(ctx, player)
    eventually(fn -> not ticks?(ctx, player, @bile) end, 2_000, "its ticks go on without it")
    assert health(ctx, player) >= left_with, "hit by a field whose creature is gone"
  end

  test "the field that a tick of its creature's own aura lays is one to step out of", ctx do
    player = enter(ctx, 23_076, 1.0)
    lays(ctx, @spark, ctx.foe)
    eventually(fn -> ticks?(ctx, player, @puddle) end, 5_000)
    move(ctx.zone, player, at(20.0))
    eventually(fn -> not ticks?(ctx, player, @puddle) end, 1_000, "still ticks outside the puddle")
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

  test "the field laid later holds a player who came into both, when the one that held them ends first",
       ctx do
    early = enter(ctx, 23_064, 6.0)
    player = enter(ctx, 23_065, -1.0)
    casts = fn -> for a <- ticks(ctx, player, @bile), do: a.cast_id end

    lays(ctx, @bile, early)
    eventually(fn -> ticks?(ctx, early, @bile) end)
    Process.sleep(1_500)

    # (4 m circles round 6 m and -1 m)
    lays(ctx, @bile, player)
    eventually(fn -> casts.() != [] end)
    [later] = casts.()

    # From the later one to where both lie: the field a player comes into takes them, so the earlier one holds them now.
    # (Out of both and back in, it would be the later one's again, once it had seen them outside.)
    move(ctx.zone, player, at(2.5))
    eventually(fn -> match?([cast] when cast != later, casts.()) end, 1_500)
    [first] = casts.()
    Process.sleep(600)
    assert casts.() == [first]

    # Its 7 s are over some 1.5 s before the other's: they go over, never with two at once, and are free with the last.
    seen =
      for _ <- 1..90 do
        Process.sleep(100)
        casts.()
      end

    assert Enum.all?(seen, &(length(&1) <= 1)), "in two at once"
    assert Enum.dedup(Enum.reject(seen, &(&1 == []))) == [[first], [later]]
    assert List.last(seen) == []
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

    # (not the friends list's and the mail's own: their database connection ends with the test before)
    errors = for line <- String.split(log, "\n"), line =~ "[error]", not (line =~ ~r/\[error\] \[(Friends|Mail)\]/), do: line
    assert errors == []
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

  # Every attack has the damage of the client's rows, also in a new character's first hours: the same Warbot flagged veteran, to
  # which no share could apply (`limits` in held_attacks.json), takes as much.
  @tag timeout: 180_000
  test "the Levian Bay Warbot's Liquefy, the ground it leaves and the burn take all of the client's damage", ctx do
    taken = fn n, spell, difficulty ->
      spot = at(60.0 * n)
      warbot = spawn_creature(ctx.world_id, spot, creature_id: @warbot, level: 6, health: @health)
      flags = %{passive: true, stationary: true, difficulty: difficulty}
      :ok = Instance.update_creature(ctx.zone, warbot, &Map.put(&1, :script_flags, flags))
      ctx = %{ctx | foe: warbot}
      player = enter(ctx, 23_080 + n, 60.0 * n + 2.0)
      request = %{spell4_id: spell, target_id: player, target_position: spot, user_initiated: false, own_ability: true}
      send(zone_pid(ctx.zone), {:creature_delayed_cast, warbot, request})
      eventually(fn -> health(ctx, player) < @health end, 8_000, "#{spell} takes nothing")
      @health - health(ctx, player)
    end

    # (each hit is 0.95 to 1.02 of its value: the least of three, so that no critical hit is among them)
    for {spell, n} <- Enum.with_index([@liquefy, @liquefied, @liquefy_burn]) do
      least = fn first, difficulty -> Enum.min(for k <- 0..2, do: taken.(6 * n + first + k, spell, difficulty)) end
      full = least.(1, 1)
      assert full > 10
      now = least.(4, 0)
      assert_in_delta now, full, full * 0.08 + 1.0, "#{spell}: #{full} on veteran, #{now} on normal"
    end
  end

  test "which spells lay such a field, and when the client draws it" do
    field? = fn id ->
      {:ok, spell4} = Store.get(:spells, id)
      GroundField.field?(spell4)
    end

    # (the last three aim at a point, which holds their row without a flag that fixes it: Toxic Web, the pool of Warrior's
    # Charge, Manifest Cyclone)
    for id <- [@bile, @cloud, @swarm, 60_894, 70_633, 58_593, 28_869, 70_291, 75_793, 65_456, 43_846, 63_702, 39_984],
        do: assert(field?.(id), "#{id}")

    # Without an end, by the row that casts a spell at each tick (Tainted Suppression Field of the Mining Bots is the last).
    for id <- [@pool, @ink, @more_ink, 78_287], do: assert(field?.(id), "#{id}")

    # Cast at its own caster, a row of its target lies at the caster (Disintegrate's beam, Inferno Wave).
    for id <- [@beam, 73_185] do
      {:ok, spell4} = Store.get(:spells, id)
      refute GroundField.field?(spell4), "#{id}"
      assert GroundField.field?(spell4, true), "#{id}"
    end

    # The Untombed Horror's Bone Cage holds whom it caught, and Frost Waves strike once.
    for id <- [86_975, 62_567], do: refute(field?.(id), "#{id}")

    # A breath, an ability that only casts one, and Autonomous Support, which goes with its target.
    for id <- [@ice_breath, @angry_swarm, 56_509], do: refute(field?.(id), "#{id}")

    row = fn td -> %Telegraph{telegraph_damage: td, position: @pos} end
    always = row.(%{telegraphDamageFlags: 0x5000, telegraphTimeStartMs: 0, telegraphTimeEndMs: 0})
    hidden = row.(%{telegraphDamageFlags: 0x40, telegraphTimeStartMs: 0, telegraphTimeEndMs: 0})
    late = row.(%{telegraphDamageFlags: 0, telegraphTimeStartMs: 800, telegraphTimeEndMs: 2_000})
    assert GroundField.drawn([always, hidden, late], 0) == [always]
    assert GroundField.drawn([always, hidden, late], 800) == [always, late]
    assert GroundField.drawn([always, hidden, late], 2_000) == [always]
    refute GroundField.over?([hidden, late], 1_999)
    assert GroundField.over?([hidden, late], 2_000)
    refute GroundField.over?([always, late], 2_000)
    refute GroundField.over?([hidden], 2_000)
  end

  # The owner's rule of 2026-12-30: nothing is hit outside of a telegraph. So it holds in an instance too (Stormtalon's Lair,
  # 382) and in a raid (the Genetic Archives, 1462).
  test "a creature's own ability says so at every level, in the open world and in every instance", ctx do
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
    assert says.(6, 22)
    assert says.(20, 382)
    assert says.(6, 382)
    assert says.(20, 1462)
    assert says.(6, 1462)
  end
end
