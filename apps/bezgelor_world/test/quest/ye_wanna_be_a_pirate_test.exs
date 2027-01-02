defmodule BezgelorWorld.Quest.YeWannaBeAPirateTest do
  @moduledoc """
  "So, Ye Wanna Be a Pirate" (10587 Exile, Deadstar Ravine; 10592 Dominion, Grimvoid Landing; GitHub #2962, #2960,
  reports 3469, 3466): neither the Pugilist with the Gloves, nor the Drunkard with the Jacket, nor Ish'amel's Leaky
  Blimp stood in the world, and nobody put the disguise on the player. What the quest does is from two recordings of
  10587 (youtube d3ipZtLiIOY, 0PnJ8oTtf8Y; docs/design/designed-values.md, "The Marauder disguise").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PacketReader, PositionSave, TaxiFlight}
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PirateDisguise

  @stages [87_488, 87_489, 87_490, 87_491, 87_492]
  @costume 87_513
  @started 3
  @succeeded 1
  @failed 0

  # The camp's Marauders, by the faction the disguise makes friends of: Deadstar Rifleman, Grimvoid Pirate.
  @sides %{
    exile: %{
      quest: 10_587,
      next: 10_588,
      world: 51,
      faction: 167,
      marauders: 797,
      camp: {3300.0, -1024.0, -4380.0},
      pugilist: {75_497, 2},
      drunkard: {75_496, 5},
      stripped: 75_499,
      blimp: 75_504,
      vehicle: 609,
      spline: 22_897,
      ride: 21_481,
      invitation: 21_445,
      marker: 53_134
    },
    dominion: %{
      quest: 10_592,
      next: 10_593,
      world: 22,
      faction: 166,
      marauders: 437,
      camp: {-4770.0, -940.0, 240.0},
      pugilist: {75_489, 2},
      drunkard: {75_487, 5},
      stripped: 75_494,
      blimp: 75_500,
      vehicle: 608,
      spline: 22_896,
      ride: 21_482,
      invitation: 21_464,
      marker: 53_133
    }
  }

  @nothing [0, 0, 0, 0, 0, 0]

  for {side, _} <- @sides do
    describe "#{side}" do
      @describetag side: side
      @describetag timeout: 180_000

      setup %{side: side} do
        s = @sides[side]
        id = 76_000 + System.unique_integer([:positive])
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)

        zone =
          start_zone(
            world_id: s.world,
            instance_id: 870_000 + System.unique_integer([:positive]),
            scripts: [{:map, :all, PirateDisguise, nil}],
            load_timeout: 240_000
          )

        {:ok, s: s, id: id, zone: zone}
      end

      test "the Pugilists, the Drunkards and the Blimp stand there, for the quest's holders",
           ctx do
        for {creature, count} <- [ctx.s.pugilist, ctx.s.drunkard],
            do: assert(length(creatures_of(ctx.zone, creature, ctx.s.camp, 600.0)) == count)

        [blimp] = creatures_of(ctx.zone, ctx.s.blimp, marker(ctx.s), 1.0)
        assert BezgelorWorld.Zone.VehicleSeats.vehicle_spawn?(blimp.spawn_def)

        # Prerequisites 43915 / 43917: accepted or achieved; 43929 / 43932: that, or one of the follow-up quests.
        stranger = enter_at(ctx, marker(ctx.s))
        assert MapSet.member?(info(ctx.zone, stranger).gated_units, blimp.entity.guid)
        save(ctx, @nothing)
        holder = enter_at(ctx, marker(ctx.s))
        refute MapSet.member?(info(ctx.zone, holder).gated_units, blimp.entity.guid)
      end

      test "accepting puts the disguise on, dropping the quest takes it off", ctx do
        guid = enter_at(ctx, ctx.s.camp)
        {:ok, _} = Instance.quest_command(ctx.zone, guid, {:add, ctx.s.quest})

        assert eventually(fn -> worn(ctx.zone, guid) == [87_488] end, 5_000),
               inspect(worn(ctx.zone, guid))

        assert info(ctx.zone, guid).auras |> peace() == [ctx.s.marauders]

        Instance.quest_abandon(ctx.zone, guid, ctx.s.quest)

        assert eventually(fn -> worn(ctx.zone, guid) == [] end, 5_000),
               inspect(worn(ctx.zone, guid))
      end

      test "a piece looted brings the next stage in place of the last; the fourth the costume button",
           ctx do
        save(ctx, @nothing)
        guid = enter_at(ctx, ctx.s.camp)
        Instance.zone_entered(ctx.zone, guid, 1)
        assert eventually(fn -> worn(ctx.zone, guid) == [87_488] end, 5_000)

        for {item, stage} <- [{1227, 1}, {1226, 2}, {1228, 3}, {1223, 4}] do
          refute costume(ctx) == {@costume, ctx.s.ride}
          Instance.quest_objective(ctx.zone, guid, 32, item)
          spell = Enum.at(@stages, stage)

          assert eventually(fn -> worn(ctx.zone, guid) == [spell] end, 5_000),
                 inspect({item, worn(ctx.zone, guid)})
        end

        assert costume(ctx) == {@costume, ctx.s.ride}
      end

      test "the Pugilist: a lost window counts nothing, a won one drops the Gloves; looting them counts",
           ctx do
        fight(ctx, ctx.s.pugilist, 87_571, [1, 0, 0, 0, 0, 0], [1, 1, 0, 0, 0, 0], 1226)
      end

      # Both recordings: thrown down as the window is won, stars round the head, on his feet again after 4 s.
      test "the beaten Pugilist is knocked down, and rises", ctx do
        save(ctx, [1, 0, 0, 0, 0, 0])
        [unit | _] = creatures_of(ctx.zone, elem(ctx.s.pugilist, 0), ctx.s.camp, 600.0)
        guid = enter_at(ctx, unit.entity.position)
        interact(ctx.zone, guid, unit.entity.guid, 87_571, @succeeded)

        down? = fn -> 8 in cc_states(ctx.zone, unit) end
        assert eventually(down?, 5_000)
        assert eventually(fn -> not down?.() end, 6_000)
      end

      # The recording (0PnJ8oTtf8Y 1:18): a puff, and he lies there without his coat.
      test "the robbed Drunkard wears the look without the coat for 4 s", ctx do
        save(ctx, [1, 1, 1, 0, 0, 0])
        [unit | _] = creatures_of(ctx.zone, elem(ctx.s.drunkard, 0), ctx.s.camp, 600.0)
        guid = enter_at(ctx, unit.entity.position)
        interact(ctx.zone, guid, unit.entity.guid, 87_572, @succeeded)

        looks = fn -> disguises(ctx.zone, unit) end
        assert eventually(fn -> looks.() == [ctx.s.stripped] end, 5_000), inspect(looks.())
        assert eventually(fn -> looks.() == [] end, 6_000)
      end

      test "the Drunkards lie asleep, with the captured sleepers' Zs", ctx do
        {creature, count} = ctx.s.drunkard
        sleepers = creatures_of(ctx.zone, creature, ctx.s.camp, 600.0)
        assert length(sleepers) == count

        for unit <- sleepers,
            do: assert(%{stat_id: 12, value: 2} in unit.spawn_def.stat_overrides)

        assert BezgelorData.CreatureVisualEffects.get(creature) == [6_523]
      end

      test "the Drunkard: the same with the Jacket", ctx do
        fight(ctx, ctx.s.drunkard, 87_572, [1, 1, 1, 0, 0, 0], [1, 1, 1, 1, 0, 0], 1223)
      end

      # GitHub #4975: a piece lies for three minutes, and the next Drunkard is out of its reach. The player as in the
      # report: an Esper in the disguise's third stage.
      test "a Jacket left lying at one Drunkard: the next one robbed drops it beside him", ctx do
        save(ctx, [1, 1, 1, 0, 0, 0])
        {creature, _} = ctx.s.drunkard
        [first | others] = creatures_of(ctx.zone, creature, ctx.s.camp, 600.0)
        away = &apart(&1.entity.position, first.entity.position)
        next = others |> Enum.filter(&(away.(&1) > 35.0)) |> Enum.min_by(away)

        guid = enter_at(ctx, first.entity.position, class: 3)
        Instance.zone_entered(ctx.zone, guid, 1)
        assert eventually(fn -> worn(ctx.zone, guid) == [87_491] end, 5_000)

        interact(ctx.zone, guid, first.entity.guid, 87_572, @succeeded)
        assert eventually(fn -> virtual(ctx.zone) != [] end, 5_000)
        [%{id: left}] = virtual(ctx.zone)

        Instance.player_moved(ctx.zone, guid, next.entity.position, {0.0, 0.0, 0.0})
        interact(ctx.zone, guid, next.entity.guid, 87_572, @succeeded)

        assert eventually(
                 fn -> match?([%{id: id}] when id != left, virtual(ctx.zone)) end,
                 5_000
               ),
               "no Jacket from the second Drunkard: #{inspect(virtual(ctx.zone))}"

        [%{id: drop, position: at, drop: %{item_id: 1223}, members: [^guid]}] = virtual(ctx.zone)
        assert apart(at, next.entity.position) < 5.0

        Instance.loot(ctx.zone, guid, {:loot_item, drop})

        assert eventually(fn -> quest(ctx).objectives == [1, 1, 1, 1, 0, 0] end, 3_000),
               inspect(quest(ctx))

        assert virtual(ctx.zone) == []
      end

      test "a player without it gets the stage they had on entering the world, once", ctx do
        save(ctx, [1, 1, 0, 0, 0, 0])
        guid = enter_at(ctx, ctx.s.camp)
        Instance.zone_entered(ctx.zone, guid, 1)
        assert eventually(fn -> worn(ctx.zone, guid) == [87_490] end, 5_000)
        starts = length(applied(ctx.zone))
        # Another subzone does not put it on again.
        Instance.zone_entered(ctx.zone, guid, 2)
        _ = Instance.info(ctx.zone)
        assert length(applied(ctx.zone)) == starts
      end

      test "the costume of the ability is the final stage: nothing goes over it, dropping the quest takes it",
           ctx do
        save(ctx, [1, 1, 1, 1, 0, 0])
        guid = enter_at(ctx, ctx.s.camp)
        Instance.scripts(ctx.zone, {:gm_aura, guid, @costume, :on})
        assert eventually(fn -> worn(ctx.zone, guid) == [@costume] end, 5_000)

        Instance.zone_entered(ctx.zone, guid, 1)
        _ = Instance.info(ctx.zone)
        assert applied(ctx.zone) == []

        Instance.quest_abandon(ctx.zone, guid, ctx.s.quest)
        assert eventually(fn -> worn(ctx.zone, guid) == [] end, 5_000)
      end

      test "handing the quest in leaves the disguise on", ctx do
        save(ctx, [1, 1, 1, 1, 1, 0], 2)
        guid = enter_at(ctx, ctx.s.camp)
        Instance.zone_entered(ctx.zone, guid, 1)
        assert eventually(fn -> worn(ctx.zone, guid) == [87_492] end, 5_000)

        {:ok, _} = Instance.quest_command(ctx.zone, guid, {:finish, ctx.s.quest})
        assert eventually(fn -> quest(ctx).state == 3 end, 3_000), inspect(quest(ctx))
        assert worn(ctx.zone, guid) == [87_492]
      end

      test "the next quest accepted without the disguise puts the final stage on", ctx do
        save(ctx, [1, 1, 1, 1, 1, 0], 3)
        guid = enter_at(ctx, ctx.s.camp)
        assert worn(ctx.zone, guid) == []
        {:ok, _} = Instance.quest_command(ctx.zone, guid, {:add, ctx.s.next})

        assert eventually(fn -> worn(ctx.zone, guid) == [87_492] end, 5_000),
               inspect(worn(ctx.zone, guid))
      end

      test "done, it is not given again; the next quest still calls for it", ctx do
        save(ctx, [1, 1, 1, 1, 1, 0], 3)
        guid = enter_at(ctx, ctx.s.camp)
        Instance.zone_entered(ctx.zone, guid, 1)
        _ = Instance.info(ctx.zone)
        assert applied(ctx.zone) == []

        save(ctx, [0, 0, 0], 1, ctx.s.next)
        guid = enter_at(ctx, ctx.s.camp)
        Instance.zone_entered(ctx.zone, guid, 1)
        assert eventually(fn -> worn(ctx.zone, guid) == [87_492] end, 5_000)
      end

      test "boarding the Blimp counts the ride and flies its spline, the rider let off in the air at its node",
           ctx do
        save(ctx, @nothing)
        guid = enter_at(ctx, marker(ctx.s))
        [blimp] = creatures_of(ctx.zone, ctx.s.blimp, marker(ctx.s), 1.0)
        # Coming up to it is no ride.
        {x, y, z} = marker(ctx.s)
        Instance.player_moved(ctx.zone, guid, {x + 1.0, y, z}, {0.0, 0.0, 0.0})
        _ = Instance.info(ctx.zone)
        assert quest(ctx).objectives == @nothing
        Instance.board_vehicle(ctx.zone, guid, blimp.entity.guid, 3, 0)
        assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000

        assert %{splines: [%{spline_id: spline}], vehicle: %{vehicle_id: vehicle}} = flight
        assert {spline, vehicle} == {ctx.s.spline, ctx.s.vehicle}

        # Off at the numbered node, over open ground (Spline2Node eventId 1), not at the spline's end.
        assert %{let_off: %{ms: ms, position: {x, y, z}}, destination: %{position: {gx, gy, gz}}} =
                 flight

        assert ms < hd(flight.splines).cycle_ms
        assert :math.sqrt((x - gx) ** 2 + (z - gz) ** 2) < 10.0
        assert y - gy > 15.0
        legs = flight |> Map.put(:pad, marker(ctx.s)) |> TaxiFlight.legs(0)
        assert %{kind: :spline, ms: ^ms} = List.last(legs)

        # Flown to its end: the rider is taken out of the seat up there, and is stored on the ground below.
        state = fly_to_end(ctx.zone, guid, flight)
        assert {:ok, %{position: at}} = Instance.get_entity(ctx.zone, guid)
        assert at == {x, y, z}
        off = TaxiFlight.off_vehicle_commands({x, y, z}, flight.destination.rotation)

        assert eventually(fn -> command_sent?(guid, off) end, 3_000),
               "not let off at #{inspect({x, y, z})}"

        now = System.monotonic_time(:millisecond)
        fall = %{state.session_data.entity | position: {x, y - 0.5, z}}
        assert PositionSave.place(state.session_data, fall, now).position == {gx, gy, gz}
        # A rider who has sent no step since is still up there; one who has is where they say.
        later = now + 10_000

        assert PositionSave.place(state.session_data, state.session_data.entity, later).position ==
                 {gx, gy, gz}

        assert PositionSave.place(state.session_data, fall, later).position == {x, y - 0.5, z}

        assert eventually(fn -> quest(ctx).objectives == [0, 0, 0, 0, 0, 1] end, 3_000),
               inspect(quest(ctx))
      end
    end
  end

  test "the disguise is a script of both camps' worlds and Palaver Point" do
    for world <- [22, 51, 3519],
        do:
          assert(
            {PirateDisguise, _} =
              List.keyfind(BezgelorWorld.Script.Registry.lookup(:map, world), PirateDisguise, 0)
          )
  end

  # The same two blimps serve 10590 and 10599, whose ride names no route of its own.
  test "the four rides that name a blimp are done by boarding it, not by standing at its marker" do
    assert ObjectiveRules.ride_steps() == %{
             21_481 => 75_504,
             21_484 => 75_504,
             21_482 => 75_500,
             21_483 => 75_500
           }

    for {quest, id, blimp} <- [
          {10_587, 21_481, 75_504},
          {10_590, 21_484, 75_504},
          {10_592, 21_482, 75_500},
          {10_599, 21_483, 75_500}
        ] do
      {:ok, info} = Info.get(quest)
      ride = Enum.find(info.objectives, &(&1.id == id))
      refute ObjectiveRules.location_objective?(ride)
      assert ObjectiveRules.matches?(ride, {:activate, blimp}, MapSet.new())
    end
  end

  test "with the ride done the costume button is on the invitation's line" do
    for {_, s} <- @sides do
      log =
        QuestLog.new([
          %{id: s.quest, state: 1, flags: 0, objectives: [1, 1, 1, 1, 0, 1], reset: nil}
        ])

      assert MapSet.member?(Abilities.wanted(log), {@costume, s.invitation})
      assert Abilities.allowed?(log, @costume)
    end
  end

  # -- helpers ---------------------------------------------------------------------

  # The ride as the rider's connection flies it (the test process runs it), its legs one after the other.
  defp fly_to_end({world, instance} = zone, guid, flight) do
    {:ok, entity} = Instance.get_entity(zone, guid)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{world_id: world, instance_id: instance, entity_guid: guid, entity: entity}
    }

    {_packets, state} = TaxiFlight.start(state, flight)

    Enum.reduce_while(1..10, state, fn _, state ->
      case state.session_data do
        %{taxi_flight: %{ref: ref}} ->
          {:cont, elem(TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state), 1)}

        _ ->
          {:halt, state}
      end
    end)
  end

  # Has a ServerEntityCommand of `commands` for `unit` (all but its time) come in?
  defp command_sent?(unit, commands) do
    want = BezgelorProtocol.CreatureMovement.encode(unit, commands)

    receive do
      {:sent, :server_entity_command, data, _verdict} ->
        (byte_size(data) == byte_size(want) and binary_part(data, 0, 4) == binary_part(want, 0, 4) and
           binary_part(data, 8, byte_size(data) - 8) == binary_part(want, 8, byte_size(want) - 8)) or
          command_sent?(unit, commands)
    after
      0 -> false
    end
  end

  defp fight(ctx, {creature, _}, window, before, later, item) do
    save(ctx, before)
    [unit | _] = creatures_of(ctx.zone, creature, ctx.s.camp, 600.0)
    guid = enter_at(ctx, unit.entity.position)

    interact(ctx.zone, guid, unit.entity.guid, window, @failed)
    _ = Instance.info(ctx.zone)
    assert virtual(ctx.zone) == []
    assert quest(ctx).objectives == before

    interact(ctx.zone, guid, unit.entity.guid, window, @succeeded)
    assert eventually(fn -> virtual(ctx.zone) != [] end, 5_000)
    assert [%{id: drop, drop: %{item_id: ^item}, members: [^guid]}] = virtual(ctx.zone)
    # The use itself counts nothing.
    assert quest(ctx).objectives == before

    Instance.loot(ctx.zone, guid, {:loot_item, drop})
    assert eventually(fn -> quest(ctx).objectives == later end, 3_000), inspect(quest(ctx))
    # It stays in view, for the others and for the looter (the recordings).
    refute MapSet.member?(info(ctx.zone, guid)[:hidden_units] || MapSet.new(), unit.entity.guid)
  end

  defp cc_states(zone, unit), do: for(%{cc_state: cc} when is_integer(cc) <- auras_of(zone, unit), do: cc)

  # The Creature2 ids of the Disguise rows (Spell4Effects 31, dataBits02) the unit wears.
  defp disguises(zone, unit) do
    for %{type: 31, effect_id: id, spell4_id: spell} <- auras_of(zone, unit),
        %{id: ^id, dataBits02: look} <- BezgelorData.Store.get_spell4_effects(spell),
        do: look
  end

  defp auras_of(zone, unit) do
    zone
    |> Instance.creatures_in_range(unit.entity.position, 5.0)
    |> Enum.filter(&(&1.entity.guid == unit.entity.guid))
    |> Enum.flat_map(&Map.values(&1[:auras] || %{}))
  end

  defp interact(zone, guid, unit, window, answer) do
    Instance.activate_unit(zone, guid, unit)

    {:ok, cast, _} =
      window |> await_spell_start(5_000) |> PacketReader.new() |> PacketReader.read_uint32()

    Instance.client_side_interaction(zone, guid, cast, @started)
    Instance.client_side_interaction(zone, guid, cast, answer)
  end

  defp enter_at(ctx, position, character \\ []),
    do:
      enter(ctx.zone, connection(),
        id: ctx.id,
        position: position,
        character: [level: 50, faction_id: ctx.s.faction] ++ character,
        health: 100_000
      )

  defp apart({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp marker(s) do
    {:ok, w} = BezgelorData.Store.get_world_location(s.marker)
    {w.position0, w.position1, w.position2}
  end

  defp save(ctx, objectives, state \\ 1, quest \\ nil),
    do:
      MemoryStore.save_quest(ctx.id, %{
        id: quest || ctx.s.quest,
        state: state,
        flags: 0,
        objectives: objectives,
        reset: nil
      })

  defp quest(ctx), do: ctx.id |> MemoryStore.dump() |> get_in([:quests, ctx.s.quest])

  defp costume(ctx) do
    [quest(ctx)] |> QuestLog.new() |> Abilities.wanted() |> Enum.find(&match?({@costume, _}, &1))
  end

  defp state({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))

  defp info(zone, guid), do: state(zone).player_info[guid]

  defp worn(zone, guid) do
    ctx = %Context{z: state(zone)}
    Enum.filter([@costume | @stages], &Context.has_aura?(ctx, guid, &1))
  end

  defp peace(auras), do: for({_, %{reputation_override: {faction, _}}} <- auras, do: faction)

  defp applied(zone), do: for({_, {:apply_aura, _, spell}} <- actions(zone), do: spell)

  defp virtual({world, instance}) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    Enum.filter(Instance.loot_list(pid).drops, &(&1.drop.kind == :virtual))
  end
end
