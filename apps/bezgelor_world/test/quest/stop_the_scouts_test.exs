defmodule BezgelorWorld.Quest.StopTheScoutsTest do
  @moduledoc """
  "HOLDOUT: Stop the Scouts" (Exile 7464, Dominion 7468; level 50 dailies of the Crimson Badlands): the Perimeter Alarm
  brings the quest's wave defence (`BezgelorData.QuestHoldouts`) and what the scouts come out of, which goes with it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.QuestHoldouts
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @world 2997
  # A drill's StandStates: State1 stands, State2 has its hatches open (State0 is in the ground).
  @shut 4
  @open 5

  @exile %{
    quest: 7464,
    step: 13_498,
    event: 369,
    between: 35_000,
    alarm: 36_313,
    alarm_at: {-22_089.086, -965.036, -28_368.623},
    # an Infiltrator, a Commando, the Lieutenant
    kinds: {36_353, 36_360, 36_361},
    props: {36_393, 2},
    panel: 329_999,
    ground: {{-22_085.5, -965.0, -28_384.0}, 20.0, [36_313]},
    faction: 167,
    race: 1
  }
  @dominion %{
    quest: 7468,
    step: 13_506,
    event: 370,
    between: 40_000,
    alarm: 36_314,
    alarm_at: {-22_467.598, -938.004, -27_720.904},
    # a Skirmisher, an Infiltrator, the Officer
    kinds: {36_363, 36_364, 36_365},
    props: {13_747, 3},
    panel: 330_000,
    ground: {{-22_477.0, -940.0, -27_716.0}, 17.0, [36_003, 36_314]},
    faction: 166,
    race: 13
  }

  setup do
    id = 99_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 891_000 + System.unique_integer([:positive]),
        scripts:
          for({module, args} <- Registry.lookup(:map, @world), do: {:map, :all, module, args})
      )

    {:ok, id: id, zone: zone}
  end

  # {who comes, by kind (0 the light one, 1 the heavy one, 2 the boss)}, wave by wave
  defp waves(%{kinds: kinds}),
    do:
      for(
        wave <- [[0, 0], [1, 0], [0, 0, 0], [0, 1], [2]],
        do: wave |> Enum.map(&elem(kinds, &1)) |> Enum.sort()
      )

  defp begin_quest(zone, id, side) do
    MemoryStore.save_quest(id, %{
      id: side.quest,
      state: 1,
      flags: 2,
      objectives: [0],
      checklist: %{},
      reset: nil
    })

    {x, y, z} = side.alarm_at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.5, y, z},
        character: [level: 50, faction_id: side.faction, race: side.race],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp use_alarm(zone, guid, side) do
    [alarm] = creatures_of(zone, side.alarm, side.alarm_at, 0.1)
    Instance.activate_unit(zone, guid, alarm.entity.guid)
  end

  defp attackers(zone, side) do
    for creature <- Tuple.to_list(side.kinds),
        c <- creatures_of(zone, creature, side.alarm_at, 90.0),
        c.entity.health > 0,
        do: c
  end

  defp kinds(zone, side),
    do: zone |> attackers(side) |> Enum.map(& &1.entity.creature_id) |> Enum.sort()

  defp props(zone, side), do: creatures_of(zone, elem(side.props, 0), side.alarm_at, 90.0)

  defp done?(id, side),
    do: Enum.any?(MemoryStore.load(id), &(&1.id == side.quest and &1.objectives == [1]))

  defp kill_all(zone, side, guid),
    do: for(c <- attackers(zone, side), do: damage(zone, c.entity.guid, guid, 10_000_000))

  for {name, side} <- [{"the Exile's", @exile}, {"the Dominion's", @dominion}] do
    describe name do
      @describetag side: side

      test "record has the client's event, five waves and a boss", %{side: side} do
        h = QuestHoldouts.get(side.step)
        between = side.between
        {quest, event, alarm, panel} = {side.quest, side.event, side.alarm, side.panel}

        assert %{quest_id: ^quest, event: ^event, type: 0, world: @world, start: {:use, ^alarm}} =
                 h

        assert %{
                 initial_spawn_time: 5_000,
                 max_time_between_waves: ^between,
                 max_event_time: 400_000
               } = h

        assert %{clear_pause_ms: 9_800, vigor?: false, ring: 16_585} = h
        assert [%{on: :start, panel: ^panel, at_ms: 0}] = h.lines

        assert for(
                 w <- h.waves,
                 do:
                   w.spawns |> Enum.flat_map(fn {c, n} -> List.duplicate(c, n) end) |> Enum.sort()
               ) ==
                 waves(side)

        assert List.last(h.waves).boss
        assert {h.props.creature_id, length(h.props.places)} == side.props
      end

      test "ground is empty before the alarm is used", %{side: side, zone: zone} do
        assert [_] = creatures_of(zone, side.alarm, side.alarm_at, 0.1)
        assert attackers(zone, side) == []
        assert props(zone, side) == []
        {at, radius, stay} = side.ground

        for c <- Instance.creatures_in_range(zone, at, radius, true),
            do:
              assert(
                c.entity.creature_id in stay,
                "#{c.entity.creature_id} at #{inspect(c.entity.position)}"
              )
      end

      test "alarm brings the waves, and the boss's death does the step", %{
        side: side,
        id: id,
        zone: zone
      } do
        # (the times are the next test's)
        scale = Application.get_env(:bezgelor_world, :holdout_time_scale)
        Application.put_env(:bezgelor_world, :holdout_time_scale, 0.2)

        on_exit(fn ->
          if scale,
            do: Application.put_env(:bezgelor_world, :holdout_time_scale, scale),
            else: Application.delete_env(:bezgelor_world, :holdout_time_scale)
        end)

        guid = begin_quest(zone, id, side)
        use_alarm(zone, guid, side)

        for wave <- waves(side) do
          assert eventually(fn -> kinds(zone, side) == wave end, 20_000),
                 inspect({wave, kinds(zone, side)})

          assert length(props(zone, side)) == elem(side.props, 1)
          refute done?(id, side)
          kill_all(zone, side, guid)
        end

        assert eventually(fn -> done?(id, side) end, 5_000)
        assert eventually(fn -> props(zone, side) == [] end, 5_000)
      end
    end
  end

  test "the drills stand there from the start, open, shut after the end and are gone", %{
    id: id,
    zone: zone
  } do
    side = @exile
    guid = begin_quest(zone, id, side)
    hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
    use_alarm(zone, guid, side)
    assert eventually(fn -> length(props(zone, side)) == 2 end, 5_000)
    tags = for i <- 0..1, do: {:prop, side.step, i}

    places = QuestHoldouts.get(side.step).props.places

    for drill <- props(zone, side) do
      # (each turned and leaning as its own place says)
      assert %{turn: turn} = Enum.find(places, &(Context.distance(&1.at, drill.entity.position) < 0.1))
      assert drill.entity.rotation == turn
      # (stat 12 is the StandState)
      assert %{stat_id: 12, value: @shut} in drill.spawn_def.stat_overrides
      # (nobody fights them)
      assert damage(zone, drill.entity.guid, guid, 10_000_000) == {:error, :invulnerable}
    end

    for tag <- tags do
      assert_action(zone, {:timer, ^tag, 3_000, {:open, @open}})
      trigger(zone, "QuestHoldouts", :on_timer, [tag, {:open, @open}])
      assert_action(zone, {:keep_stand_state, {:spawned, ^tag}, @open})
    end

    # A run that ends, whoever won: each shuts 1 s later and is gone 0.6 s after that.
    trigger(zone, "QuestHoldouts", :on_signal, [
      {:quest_holdout_ended, side.step},
      {:fail_death, []}
    ])

    for tag <- tags do
      assert_action(zone, {:timer, ^tag, 1_000, {:shut, @shut, 600}})
      trigger(zone, "QuestHoldouts", :on_timer, [tag, {:shut, @shut, 600}])
      assert_action(zone, {:keep_stand_state, {:spawned, ^tag}, @shut})
      assert_action(zone, {:timer, ^tag, 600, :gone})
      trigger(zone, "QuestHoldouts", :on_timer, [tag, :gone])
    end

    assert props(zone, side) == []
  end

  test "a new run is rid of the last one's pods and their timers", %{id: id, zone: zone} do
    side = @dominion
    guid = begin_quest(zone, id, side)
    hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
    use_alarm(zone, guid, side)
    assert eventually(fn -> length(props(zone, side)) == 3 end, 5_000)
    for i <- 0..2, do: assert_action(zone, {:cancel_timer, {:prop, 13_506, ^i}})

    # In the air until they fall and open; at the end they go as they are.
    for pod <- props(zone, side),
        do: assert(%{stat_id: 12, value: 3} in pod.spawn_def.stat_overrides)

    for i <- 0..2, do: assert_action(zone, {:timer, {:prop, 13_506, ^i}, 3_000, {:open, 0}})

    trigger(zone, "QuestHoldouts", :on_signal, [{:quest_holdout_ended, side.step}, {:success, []}])

    for i <- 0..2, do: assert_action(zone, {:timer, {:prop, 13_506, ^i}, 1_600, :gone})
  end

  test "the first wave comes 5 s after the start, the next 9.8 s after the last kill", %{
    id: id,
    zone: zone
  } do
    side = @exile
    guid = begin_quest(zone, id, side)
    [one, two | _] = waves(side)
    used = System.monotonic_time(:millisecond)
    use_alarm(zone, guid, side)
    assert eventually(fn -> kinds(zone, side) == one end, 15_000)
    # (the 1 s of the use before it)
    assert System.monotonic_time(:millisecond) - used >= 5_900
    dead = System.monotonic_time(:millisecond)
    kill_all(zone, side, guid)
    assert eventually(fn -> kinds(zone, side) == two end, 20_000)
    assert System.monotonic_time(:millisecond) - dead >= 9_700
  end

  test "props that shut after they are gone, or open into no state, are refused" do
    record = %{
      "objective_id" => 13_498,
      "quest_id" => 7464,
      "start" => %{"on" => "accept"},
      "waves" => [[[36_353, 1]]],
      "props" => %{
        "creature_id" => 36_393,
        "at" => [[0, 0, 0]],
        "turns" => [0],
        "gone_ms" => 100,
        "shuts_ms" => 200
      }
    }

    assert_raise ArgumentError, ~r/props/, fn -> QuestHoldouts.from_record(record) end

    for props <- [%{"shuts_ms" => 0, "opens_ms" => 5}, %{"shuts_ms" => 0, "open" => 5}] do
      record = update_in(record["props"], &Map.merge(&1, props))
      assert_raise ArgumentError, ~r/props/, fn -> QuestHoldouts.from_record(record) end
    end

    assert QuestHoldouts.from_record(Map.delete(record, "props")).props == nil

    # (one that leans has a pitch and a roll too)
    assert [%{turn: {left, 0.0, _}}, %{turn: {_, 0.0, roll}}] =
             QuestHoldouts.get(13_498).props.places

    assert_in_delta left, 3.927, 0.001
    assert_in_delta roll, -0.349, 0.001
  end
end
