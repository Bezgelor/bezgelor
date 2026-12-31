defmodule BezgelorWorld.Spell.VoidHitsTest do
  @moduledoc """
  GitHub #1039: nothing crosses between the Void and the world. A creature's cast, a missile, a heal or a crowd control
  does not reach who is in the Void, nor do theirs reach the world; what was on them before goes on ticking, and what
  shares their plane (another Spellslinger there, a boss "present in the Void") reaches them as ever
  (`BezgelorWorld.Planes`).

  Each test first sees the same cast land with both in one plane, so that a cast that did nothing cannot pass for one
  that was kept out.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.{Planes, SeeingClient}
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{Instance, PlaneViews, PlayerAuras}

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @slinger 7
  @void_slip 58_428
  @boss_to_void 79_236
  # One row each, at the primary target: a shot, damage every second for 10 s, an instant heal.
  @shot 435
  @dot 38_441
  @other_dot 35_287
  @bile 54_731
  # A buff of 15 s on the primary target, which asks nothing of who it is.
  @buff 30_137
  @heal 33_368
  # Kick: damage and a Knockdown, for whoever its telegraph covers.
  @kick 58_591
  # Restrictor at its eighth tier (its field lies 6 s) and the field's Snare.
  @field 60_010
  @field_snare 77_127
  # Exo-Lab 71's Eldan Security Beam: hits every 250 ms who is within 2 m.
  @beam 36_198
  @health 1_000_000

  setup do
    {zone, world_id} = start_zone(948_000)
    slinger = enter(zone, 1, class: @slinger)
    {:ok, zone: zone, world_id: world_id, slinger: slinger}
  end

  defp enter(zone, id, opts) do
    enter_player(
      zone,
      id,
      [level: 12, position: @pos, health: @health, luck: false, report: false] ++ opts
    )
  end

  defp foe(ctx, metres, opts \\ []) do
    guid =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, metres), [health: @health, level: 12] ++ opts)

    :ok =
      Instance.update_creature(
        ctx.zone,
        guid,
        &Map.merge(&1, %{auto_attack: false, script_flags: %{passive: true, stationary: true}})
      )

    guid
  end

  # Somebody of the world fights it, so it does not go home and heal when the slinger is gone.
  defp held_by_another(ctx, foe) do
    other = enter(ctx.zone, 9, class: 1, position: ahead(@pos, 0.0, 12.0))
    Instance.creature_enter_combat(ctx.zone, foe, other)
    eventually(fn -> creature(ctx.zone, foe).ai.state == :combat end)
    foe
  end

  defp pid(ctx), do: GenServer.whereis(Instance.via_tuple(ctx.world_id, 1))

  defp creature_cast(ctx, creature, request),
    do:
      send(
        pid(ctx),
        {:creature_delayed_cast, creature,
         Map.merge(%{user_initiated: false, fight: nil}, request)}
      )

  # Cast by the server for the player, so no cooldown and no key is in the way.
  defp player_cast(ctx, guid, spell4, target),
    do:
      Instance.cast_spell(ctx.zone, guid, %{
        spell4_id: spell4,
        target_id: target,
        client_cast_id: 0,
        user_initiated: false
      })

  defp planes(ctx, guid), do: PlayerAuras.planes(zone_state(ctx.zone).player_info[guid])

  defp slip(ctx, guid) do
    cast(ctx.zone, guid, {:spell4, @void_slip}, 0)
    eventually(fn -> planes(ctx, guid) == Planes.void() end, 3_000, "not in the Void")
  end

  defp health(ctx, guid) do
    case zone_state(ctx.zone).entities[guid] do
      nil -> creature(ctx.zone, guid).entity.health
      entity -> entity.health
    end
  end

  defp full(ctx, guid), do: zone_state(ctx.zone).entities[guid].max_health

  defp hurt?(ctx, guid),
    do:
      health(ctx, guid) <
        if(guid in Map.keys(zone_state(ctx.zone).entities), do: full(ctx, guid), else: @health)

  defp mend(ctx, guid), do: set_player_health(ctx.zone, guid, full(ctx, guid))
  defp unit(ctx, guid), do: Instance.spell_world(zone_state(ctx.zone)).unit.(guid)

  defp held?(ctx, guid),
    do:
      Enum.any?(
        Map.values(zone_state(ctx.zone).player_info[guid][:auras] || %{}),
        &is_integer(Map.get(&1, :cc_state))
      )

  test "a telegraph and its crowd control, and a shot at them, miss who is in the Void", ctx do
    # (a creature has a cooldown on its kick, so one for each)
    [kicker, second] =
      for _ <- 1..2 do
        guid = foe(ctx, 2.0)

        :ok =
          Instance.update_creature(
            ctx.zone,
            guid,
            &put_in(&1.entity.rotation, {:math.pi(), 0.0, 0.0})
          )

        guid
      end

    slip(ctx, ctx.slinger)
    mend(ctx, ctx.slinger)
    creature_cast(ctx, kicker, %{spell4_id: @kick, target_id: ctx.slinger})
    creature_cast(ctx, foe(ctx, 10.0), %{spell4_id: @shot, target_id: ctx.slinger})
    Process.sleep(900)
    refute held?(ctx, ctx.slinger), "knocked down in the Void"
    refute hurt?(ctx, ctx.slinger), "hurt in the Void"
    assert planes(ctx, ctx.slinger) == Planes.void()

    eventually(fn -> planes(ctx, ctx.slinger) == Planes.world() end, 4_000)
    mend(ctx, ctx.slinger)
    creature_cast(ctx, second, %{spell4_id: @kick, target_id: ctx.slinger})

    eventually(
      fn -> held?(ctx, ctx.slinger) and hurt?(ctx, ctx.slinger) end,
      3_000,
      "the kick does nothing in the world either"
    )

    creature_cast(ctx, foe(ctx, 10.0), %{spell4_id: @shot, target_id: ctx.slinger})
    left = health(ctx, ctx.slinger)

    eventually(
      fn -> health(ctx, ctx.slinger) < left end,
      2_000,
      "the shot does nothing in the world either"
    )
  end

  test "the slinger's shot from the Void does not hit the world", ctx do
    foe = foe(ctx, 10.0)
    player_cast(ctx, ctx.slinger, @shot, foe)
    eventually(fn -> hurt?(ctx, foe) end, 3_000, "the shot does nothing in the world")
    slip(ctx, ctx.slinger)
    # (out of the fight it is healed)
    eventually(fn -> not hurt?(ctx, foe) end, 2_000)
    player_cast(ctx, ctx.slinger, @shot, foe)
    Process.sleep(1_000)
    refute hurt?(ctx, foe)
    refute Caster.damageable?(unit(ctx, foe), unit(ctx, ctx.slinger))
    refute Caster.damageable?(unit(ctx, ctx.slinger), unit(ctx, foe))
  end

  test "a heal does not cross either way, one's own lands", ctx do
    friend = enter(ctx.zone, 2, class: 4, position: ahead(@pos, 0.0, 5.0))

    # What a heal does in 200 ms; the little that comes back by itself out of combat is less than a tenth of it.
    healed = fn from, to ->
      set_player_health(ctx.zone, to, 100)
      player_cast(ctx, from, @heal, to)
      Process.sleep(200)
      health(ctx, to) - 100
    end

    size = healed.(friend, ctx.slinger)
    assert size > 300, "the heal does nothing in the world: #{size}"
    slip(ctx, ctx.slinger)
    assert healed.(friend, ctx.slinger) < size / 5
    assert healed.(ctx.slinger, friend) < size / 5

    assert healed.(ctx.slinger, ctx.slinger) > size / 3,
           "one's own heal does not land in the Void"

    assert planes(ctx, ctx.slinger) == Planes.void()
  end

  test "a friend's buff does not cross either way", ctx do
    friend = enter(ctx.zone, 2, class: 4, position: ahead(@pos, 0.0, 5.0))

    on? = fn who ->
      Enum.any?(
        Map.values(zone_state(ctx.zone).player_info[who][:auras] || %{}),
        &(&1.spell4_id == @buff)
      )
    end

    slip(ctx, ctx.slinger)
    player_cast(ctx, friend, @buff, ctx.slinger)
    player_cast(ctx, ctx.slinger, @buff, friend)
    Process.sleep(300)
    refute on?.(ctx.slinger), "a buff of the world's landed in the Void"
    refute on?.(friend), "a buff from the Void landed in the world"

    eventually(fn -> planes(ctx, ctx.slinger) == Planes.world() end, 4_000)

    # (its cooldown started at the cast that reached nobody)
    for who <- [friend, ctx.slinger],
        do:
          :sys.replace_state(pid(ctx), fn state ->
            update_in(
              state.player_info[who].caster,
              &elem(Caster.reset_cooldowns(&1, System.monotonic_time(:millisecond)), 0)
            )
          end)

    player_cast(ctx, friend, @buff, ctx.slinger)
    player_cast(ctx, ctx.slinger, @buff, friend)

    eventually(
      fn -> on?.(ctx.slinger) and on?.(friend) end,
      2_000,
      "the buff does not land in the world either"
    )
  end

  # Bilge Bile: a 4 m circle that stays where it was laid, 7 s, a tick a second.
  test "a creature's field lets go of who slips out of it, for its client too, and does not take them in again",
       ctx do
    packet_log()
    foe = foe(ctx, 3.0)

    # Two with clients that are shown the creature.
    [slinger, other] =
      for {id, class} <- [{3, @slinger}, {4, 1}] do
        conn = SeeingClient.start(ctx.zone, id, @pos)
        guid = enter(ctx.zone, id, class: class, connection: conn)
        SeeingClient.look(conn)
        eventually(fn -> SeeingClient.has?(conn, foe) end, 3_000, "the creature is not shown")
        guid
      end

    field = fn ->
      for {id, %{standing: %{until: until}}} <-
            zone_state(ctx.zone).creature_casters[foe].finishing,
          do: {id, until}
    end

    ticks? = fn who ->
      Enum.any?(
        Map.values(zone_state(ctx.zone).player_info[who][:auras] || %{}),
        &(&1.spell4_id == @bile)
      )
    end

    creature_cast(ctx, foe, %{
      spell4_id: @bile,
      target_id: slinger,
      target_position: @pos,
      own_ability: true
    })

    eventually(fn -> ticks?.(slinger) and ticks?.(other) end, 4_000, "the field takes nobody")
    [{cast, until}] = field.()

    assert zone_state(ctx.zone).creature_casters[foe].pending == %{}
    flush_sent()
    slip(ctx, slinger)
    eventually(fn -> not ticks?.(slinger) end, 600, "it still ticks in the Void")

    assert_receive {:sent, 3, :server_spell_finish, <<^cast::little-32, _::binary>>},
                   600,
                   "the client still draws the field"

    refute_received {:sent, 4, :server_spell_finish, <<^cast::little-32, _::binary>>}

    eventually(fn -> planes(ctx, slinger) == Planes.world() end, 4_500)
    Process.sleep(600)

    assert System.monotonic_time(:millisecond) < until,
           "the field was over before the slinger was back"

    refute ticks?.(slinger), "it took them in again, unseen"
    assert ticks?.(other)
  end

  test "only a field that takes nobody back in is closed for the client that loses its caster" do
    closed = fn shown ->
      PlaneViews.closed_casts(%{
        pending: %{},
        finishing: %{88_001 => %{standing: %{shown: shown}}, 88_002 => %{standing: nil}}
      })
    end

    assert [{:server_spell_finish, <<88_001::little-32, _::binary>>}] = closed.(MapSet.new())
    assert closed.(:all) == [], "it hurts whoever comes back, undrawn"
  end

  test "a damage over time from before goes on, and one put on them now does not take", ctx do
    on? = fn spell4 ->
      Enum.any?(
        Map.values(zone_state(ctx.zone).player_info[ctx.slinger][:auras] || %{}),
        &(&1.spell4_id == spell4)
      )
    end

    creature_cast(ctx, foe(ctx, 10.0), %{spell4_id: @dot, target_id: ctx.slinger})
    eventually(fn -> on?.(@dot) end, 3_000, "no damage over time")

    slip(ctx, ctx.slinger)
    mend(ctx, ctx.slinger)
    creature_cast(ctx, foe(ctx, 11.0), %{spell4_id: @other_dot, target_id: ctx.slinger})
    eventually(fn -> hurt?(ctx, ctx.slinger) end, 2_500, "it stopped ticking in the Void")
    assert planes(ctx, ctx.slinger) == Planes.void()
    refute on?.(@other_dot), "a new one took in the Void"

    eventually(fn -> planes(ctx, ctx.slinger) == Planes.world() end, 4_000)
    creature_cast(ctx, foe(ctx, 11.0), %{spell4_id: @other_dot, target_id: ctx.slinger})
    eventually(fn -> on?.(@other_dot) end, 3_000, "the other does not take in the world either")
  end

  describe "a hit on its way as they slip" do
    test "misses them; one the slinger sent off before still lands", ctx do
      foe = held_by_another(ctx, foe(ctx, 10.0))
      hit = fn from, to -> [{:damage, to, 500, from}] end
      slip(ctx, ctx.slinger)

      send(
        pid(ctx),
        {:creature_spell_impact, foe, ctx.slinger, hit.(foe, ctx.slinger), nil, Planes.world()}
      )

      refute hurt?(ctx, ctx.slinger)
      # (one from its own plane lands)
      send(
        pid(ctx),
        {:creature_spell_impact, foe, ctx.slinger, hit.(foe, ctx.slinger), nil, {5, 5}}
      )

      eventually(fn -> hurt?(ctx, ctx.slinger) end)

      visit = zone_state(ctx.zone).player_info[ctx.slinger].monitor

      send(
        pid(ctx),
        {:spell_impact, ctx.slinger, foe, hit.(ctx.slinger, foe), nil, nil, visit, Planes.void()}
      )

      assert health(ctx, foe) == @health

      send(
        pid(ctx),
        {:spell_impact, ctx.slinger, foe, hit.(ctx.slinger, foe), nil, nil, visit, Planes.world()}
      )

      eventually(fn -> hurt?(ctx, foe) end)
    end

    # Mind Burst's bird flies 684 ms at 15 m.
    test "a real missile is known by the plane it was sent off in", ctx do
      esper = enter(ctx.zone, 3, class: 3, level: 15)
      foe = held_by_another(ctx, foe(ctx, 15.0))
      Instance.change_vital(ctx.zone, esper, 6, 5)
      cast(ctx.zone, esper, 19_019, foe)

      eventually(
        fn -> map_size(zone_state(ctx.zone).player_info[esper].caster.finishing) > 0 end,
        3_000,
        "no cast"
      )

      refute hurt?(ctx, foe)
      player_cast(ctx, esper, @void_slip, 0)
      eventually(fn -> planes(ctx, esper) == Planes.void() end)
      refute hurt?(ctx, foe), "the bird was there before the slip"
      eventually(fn -> hurt?(ctx, foe) end, 2_000, "the bird sent off in the world was lost")
      assert planes(ctx, esper) == Planes.void()
    end
  end

  test "two in the Void reach each other, one there and one in the world do not", ctx do
    rival = enter(ctx.zone, 2, class: @slinger, position: ahead(@pos, 0.0, 5.0), faction: 167)

    for {guid, other} <- [{ctx.slinger, rival}, {rival, ctx.slinger}],
        do:
          :sys.replace_state(pid(ctx), fn s ->
            put_in(s.player_info[guid][:duel_opponent], other)
          end)

    may? = fn a, b -> Caster.damageable?(unit(ctx, b), unit(ctx, a)) end
    assert may?.(ctx.slinger, rival) and may?.(rival, ctx.slinger)
    slip(ctx, ctx.slinger)
    refute may?.(ctx.slinger, rival) or may?.(rival, ctx.slinger)
    slip(ctx, rival)
    assert may?.(ctx.slinger, rival) and may?.(rival, ctx.slinger)
  end

  test "a boss in both planes keeps the fight, any other creature gives it up", ctx do
    [boss, mob] =
      for {metres, _} <- [{8.0, :boss}, {12.0, :mob}] do
        guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, metres), health: @health, level: 12)
        :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
        guid
      end

    creature_cast(ctx, boss, %{spell4_id: @boss_to_void, target_id: boss})
    eventually(fn -> Planes.of_creature(creature(ctx.zone, boss)) == {5, 5} end)
    for c <- [boss, mob], do: Instance.creature_enter_combat(ctx.zone, c, ctx.slinger)
    on_list? = fn c -> Map.has_key?(creature(ctx.zone, c).ai.threat_table, ctx.slinger) end
    eventually(fn -> on_list?.(boss) and on_list?.(mob) end)

    slip(ctx, ctx.slinger)
    eventually(fn -> not on_list?.(mob) end, 2_000, "the creature of the world fights on")

    for _ <- 1..6 do
      Process.sleep(250)
      assert on_list?.(boss), "the boss in both planes gave the fight up"
      assert creature(ctx.zone, boss).ai.state == :combat
    end

    assert planes(ctx, ctx.slinger) == Planes.void()

    creature_cast(ctx, boss, %{
      spell4_id: @shot,
      target_id: ctx.slinger,
      fight: creature(ctx.zone, boss).ai.combat_start_time
    })

    eventually(fn -> hurt?(ctx, ctx.slinger) end, 1_500, "the boss does not reach the Void")
  end

  # 38441 on it: damage every second for 10 s.
  defp left_behind(ctx, foe) do
    player_cast(ctx, ctx.slinger, @dot, foe)

    eventually(
      fn -> ticking?(ctx, foe) and hurt?(ctx, foe) end,
      3_000,
      "no damage over time on the creature"
    )

    slip(ctx, ctx.slinger)
  end

  defp ticking?(ctx, foe),
    do: Enum.any?(Map.values(creature(ctx.zone, foe)[:auras] || %{}), &(&1.spell4_id == @dot))

  test "a damage over time left on a creature fought alone goes with its fight, and does not pull it after the Void",
       ctx do
    # (one that fights, as `foe/3` does not)
    mob = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 20.0), health: @health, level: 12)
    :ok = Instance.update_creature(ctx.zone, mob, &Map.put(&1, :auto_attack, false))
    left_behind(ctx, mob)

    eventually(
      fn -> not ticking?(ctx, mob) end,
      2_500,
      "it still ticks on a creature that went home"
    )

    eventually(
      fn -> not hurt?(ctx, mob) and creature(ctx.zone, mob).ai.state == :idle end,
      3_000,
      "it did not go home"
    )

    eventually(fn -> planes(ctx, ctx.slinger) == Planes.world() end, 4_500)

    for _ <- 1..8 do
      Process.sleep(200)
      assert creature(ctx.zone, mob).ai.state == :idle, "a tick after the Void pulled it"
      refute hurt?(ctx, mob)
    end
  end

  test "one left on a creature somebody else fights goes on; the slinger is not whom it fights till they are back",
       ctx do
    mob = foe(ctx, 20.0, [])
    held_by_another(ctx, mob)
    left_behind(ctx, mob)
    # (what its ticks do to its list lasts until it looks next)
    on_list? = fn -> Map.has_key?(creature(ctx.zone, mob).ai.threat_table, ctx.slinger) end
    left = health(ctx, mob)
    target = fn -> creature(ctx.zone, mob).ai.target_guid end

    seen =
      for _ <- 1..50 do
        Process.sleep(40)
        assert target.() != ctx.slinger, "it fights who is in the Void"
        on_list?.()
      end

    assert planes(ctx, ctx.slinger) == Planes.void()
    assert health(ctx, mob) < left, "it stopped ticking"
    assert ticking?(ctx, mob)
    assert false in seen, "the slinger stays on its list"

    eventually(fn -> planes(ctx, ctx.slinger) == Planes.world() end, 4_500)
    eventually(on_list?, 2_500, "its ticks count for nothing after the Void")
  end

  test "an attack from the Void starts no fight that lasts", ctx do
    mob = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 20.0), health: @health, level: 12)
    slip(ctx, ctx.slinger)
    Instance.creature_enter_combat(ctx.zone, mob, ctx.slinger)

    eventually(
      fn -> creature(ctx.zone, mob).ai.threat_table == %{} end,
      1_500,
      "it holds who is in the Void on its list"
    )
  end

  # The Medic's Restrictor leaves a field that snares whoever stands in it every half second.
  test "one's own field on the ground takes nobody while its owner is in the Void, and takes them again after",
       ctx do
    medic = enter(ctx.zone, 4, class: 4, level: 50)
    foe = foe(ctx, 4.0)

    # When it took the foe last, nil for a foe free of its Snare. (Monotonic time: below 0.)
    taken = fn ->
      Enum.find_value(Map.values(creature(ctx.zone, foe)[:auras] || %{}), fn aura ->
        if aura.spell4_id == @field_snare, do: aura.applied_at
      end)
    end

    player_cast(ctx, medic, @field, medic)
    first = eventually(taken, 3_000, "the field snares nobody")
    eventually(fn -> taken.() > first end, 1_000, "the field does not take its foe again")
    slip(ctx, medic)
    # (what was on its way)
    Process.sleep(200)
    last = taken.()
    assert is_integer(last)

    for _ <- 1..20 do
      Process.sleep(100)
      assert taken.() in [last, nil], "it took the foe from the Void"
    end

    assert planes(ctx, medic) == Planes.void()

    eventually(fn -> planes(ctx, medic) == Planes.world() end, 4_000)
    again = eventually(taken, 1_500, "it takes nobody any more")
    assert again > last
  end

  test "a hazard passes over who is in the Void", ctx do
    friend = enter(ctx.zone, 2, class: 4, level: 50, position: ahead(@pos, 0.0, 3.0))
    beam = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 1.0), creature_id: @beam, level: 12)
    slip(ctx, ctx.slinger)
    set_player_health(ctx.zone, ctx.slinger, div(full(ctx, ctx.slinger), 2))
    low = health(ctx, ctx.slinger)
    view(beam, self())
    Process.sleep(1_200)
    assert planes(ctx, ctx.slinger) == Planes.void()
    assert health(ctx, ctx.slinger) >= low, "the beam hit who is in the Void"
    assert hurt?(ctx, friend), "the beam hits nobody"

    eventually(fn -> planes(ctx, ctx.slinger) == Planes.world() end, 4_000)
    low = health(ctx, ctx.slinger)

    eventually(
      fn -> health(ctx, ctx.slinger) < low end,
      3_000,
      "the beam does not hit the slinger in the world either"
    )
  end

  test "what a script does to a player by its own word still reaches them", ctx do
    slip(ctx, ctx.slinger)
    assert {:ok, :killed} = Instance.death_admin(ctx.zone, ctx.slinger, :kill)
  end
end
