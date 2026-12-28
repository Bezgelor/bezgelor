defmodule BezgelorWorld.Quest.WelcomingCommitteeTest do
  @moduledoc """
  "Welcoming Committee" (8584, Dominion, and 8992, Exile; Western Grimvault, #3429). Walking up to the Platform Control
  Panel did the only step. The client's tables make it a holdout that is won by lasting 150 s, with four waves. By
  our record (`BezgelorData.QuestHoldouts`) activating the panel brings wired beasts, and the Spawner Pod sends out
  constructs, who walk off on the client's own splines.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{CreatureAbilities, QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Creatures

  @pumera 51_887
  @ravenok 51_888
  @malverine 51_889
  @attackers [@pumera, @ravenok, @malverine]
  @protector 43_530
  @custodian 43_043
  # The unit that stands in for the pod while the holdout runs.
  @machine 29_952
  # {quest, step, panel, event, pod, splines, the attackers' WorldLocation2 rows, a faction of the quest}
  @sides [
    {8584, 15_320, 43_565, 490, 43_013, [12_988, 16_444, 16_445, 16_446],
     [34_797, 34_800, 34_801, 34_802, 35_581, 35_582, 35_583], 166},
    {8992, 16_210, 51_909, 565, 51_907, [16_453, 16_454, 16_455, 16_456],
     Enum.to_list(41_145..41_151), 167}
  ]
  @success 9
  @patience 30_000

  describe "the data" do
    test "each side's step is the timed holdout of its event, started at its panel, round its pod" do
      for {quest, step, panel, event, _pod, _splines, rows, _faction} <- @sides do
        assert %{
                 quest_id: ^quest,
                 start: {:use, ^panel},
                 event: ^event,
                 type: 2,
                 world: 1061,
                 initial_spawn_time: 7_000,
                 max_time_between_waves: 20_000,
                 max_event_time: 150_000,
                 levels: {47, 47}
               } = h = QuestHoldouts.get(step)

        assert Holdout.timed?(h) and Holdout.repeats?(h)

        # (the event's four rows; as many of each kind as the archive's counts of their drops say, 3 to 2 to 1)
        assert length(h.waves) == 4

        kinds =
          for w <- h.waves,
              {creature, n} <- w.spawns,
              reduce: %{},
              do: (acc -> Map.update(acc, creature, n, &(&1 + n)))

        assert kinds == %{@pumera => 3, @ravenok => 2, @malverine => 1}

        points =
          for id <- rows do
            {:ok, wl} = Store.get_world_location(id)
            {wl.position0, wl.position1, wl.position2}
          end

        for w <- h.waves, {:any, from} <- w.from do
          assert length(from) == length(points)
          for {a, b} <- Enum.zip(from, points), do: assert(distance(a, b) < 0.05)
        end

        {:ok, info} = Info.get(quest)
        assert [%{id: ^step, type: 25, data: ^event} = objective] = info.objectives
        refute ObjectiveRules.event_stand_in?(objective)
      end
    end

    test "the constructs' ways start in the pod and end at the node with event 100" do
      for {_quest, step, _panel, _event, _pod, splines, _rows, _faction} <- @sides do
        h = QuestHoldouts.get(step)
        assert %{lanes: lanes, creatures: creatures, speed: 3.0} = h.deliveries
        assert Enum.frequencies(creatures) == %{@protector => 5, @custodian => 1}

        for {spline, lane} <- Enum.zip(splines, lanes) do
          assert distance(hd(lane.points), h.position) < 3.0
          nodes = Store.get_spline_nodes(spline)
          last = Enum.find(nodes, &(&1.event_id == 100))
          assert List.last(lane.points) == {last.position0, last.position1, last.position2}
        end

        assert length(lanes) == 4
      end

      # (Spline2 16444 waits 2 s at its first node)
      assert [0, 2_000 | _] = for(l <- QuestHoldouts.get(15_320).deliveries.lanes, do: l.wait_ms)
    end

    test "the attackers cast the spells the archive lists for them" do
      for {creature, spells} <- [
            {@pumera, [45_898]},
            {@ravenok, [34_455, 54_839]},
            {@malverine, [47_806, 47_853]}
          ] do
        assert CreatureAbilities.source(creature) == :designed
        assert Enum.sort(CreatureAbilities.spell_ids(creature)) == spells
        for spell <- spells, do: assert({:ok, _} = Store.get(:spells, spell))
      end
    end
  end

  describe "at the panel" do
    setup do
      id = 98_000 + 10 * System.unique_integer([:positive])
      on_exit(fn -> for i <- 0..1, do: MemoryStore.reset(id + i) end)
      scripts = for {module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 887_000 + System.unique_integer([:positive]),
          scripts: scripts,
          load_timeout: 240_000
        )

      {:ok, id: id, zone: zone}
    end

    test "walking up to it does nothing", %{id: id, zone: zone} do
      side = hd(@sides)
      {x, y, z} = marker(side)
      guid = at_panel(zone, id, side, {x + 60.0, y, z})
      Instance.player_moved(zone, guid, {x + 1.5, y, z + 1.0}, nil)
      Process.sleep(2_500)
      trigger(zone, "QuestHoldouts", :on_timer, [:check, nil])
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert objectives(id, side) == [0]
      assert script(zone, "PathHoldout") == nil
    end

    for {side, name} <- Enum.zip(@sides, ["Dominion", "Exile"]) do
      @side side
      test "#{name}: four waves, then the first again; lasting the time does the step for all on it",
           %{
             id: id,
             zone: zone
           } do
        side = @side
        {_quest, step, _panel, event, _pod, _splines, _rows, _faction} = side
        guid = at_panel(zone, id, side)
        # (another one on the quest beside them, who does not use the panel)
        at_panel(zone, id + 1, side, nil, spawn_link(fn -> Process.sleep(:infinity) end))
        pid = zone_pid(zone)
        hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
        use_panel(zone, guid, side)
        run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
        assert run
        hold_timers(zone, run.id, 0)
        assert objectives(id, side) == [0]

        for {wave, i} <-
              Enum.with_index([
                [@pumera],
                [@pumera, @ravenok],
                [@pumera, @ravenok],
                [@malverine],
                [@pumera]
              ]) do
          trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
          assert next_wave() == {event, rem(i, 4)}
          units = living(zone, side, Enum.frequencies(wave))
          for c <- units, do: assert(c.entity.level == 47)
          # (the client's tables give them their interrupt armor)
          armor = %{@pumera => 1, @malverine => 2}

          for c <- units, points = armor[c.entity.creature_id] do
            assert eventually(
                     fn -> armor_of(zone, c.entity.guid) == {points, points} end,
                     @patience
                   )
          end

          # (the last one is left alive: the time wins it)
          if i < 4, do: for(c <- units, do: damage(zone, c.entity.guid, guid, 100_000_000))
          if i < 4, do: living(zone, side, %{})
        end

        assert objectives(id, side) == [0]
        trigger(zone, "PathHoldout", :on_timer, [:time_up, nil])
        assert ending() == {event, @success}

        assert eventually(
                 fn -> objectives(id, side) == [1] and objectives(id + 1, side) == [1] end,
                 @patience
               )

        living(zone, side, %{})
        assert [_] = creatures_of(zone, elem(side, 2), marker(side), 4.0)
        assert script(zone, "QuestHoldouts") && QuestHoldouts.get(step)
        assert script_errors(zone) == []
        # (a zone that crashed is back by itself, empty)
        assert zone_pid(zone) == pid
      end
    end

    for {side, name} <- Enum.zip(@sides, ["Dominion", "Exile"]) do
      @side side
      test "#{name}: the pod comes in with the run, turned as the captured one, opens, and leaves with it",
           %{
             id: id,
             zone: zone
           } do
        side = @side
        step = elem(side, 1)
        pod = QuestHoldouts.get(step).position
        machine = fn -> creatures_of(zone, @machine, pod, 5.0) end
        guid = at_panel(zone, id, side)
        assert machine.() == []
        hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
        use_panel(zone, guid, side)
        assert eventually(fn -> match?([_], machine.()) end, @patience)
        hold_timers(zone, script(zone, "PathHoldout").id, 0)

        assert [
                 %{
                   script_flags: %{passive: true, invulnerable: true},
                   entity: %{rotation: {yaw, _, _}}
                 }
               ] = machine.()

        [%{entity: %{rotation: {captured, _, _}}}] = creatures_of(zone, elem(side, 4), pod, 1.0)
        assert_in_delta yaw, captured, 0.01
        tag = {:machine, step}

        # (the VisualEffects of the pod's model: its arrival and its leaving)
        {1, come} = timer(zone, tag)
        trigger(zone, "QuestHoldouts", :on_timer, [tag, come])
        assert_action(zone, {:visual_effect, {:spawned, ^tag}, 16_504})
        assert timer(zone, tag) == {3_400, :open}
        trigger(zone, "QuestHoldouts", :on_timer, [tag, :open])
        assert_action(zone, {:keep_stand_state, {:spawned, ^tag}, 4})

        # (who is alive at the end stops casting before it goes)
        trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
        living(zone, side, %{@pumera => 1})
        trigger(zone, "PathHoldout", :on_timer, [:time_up, nil])
        assert ending() == {elem(side, 3), @success}
        wave = {:alive, {:spawned, :wave}}
        assert_action(zone, {:stop_casting, ^wave})
        ends = for {_, {what, ^wave}} <- actions(zone), do: what
        assert ends == [:stop_casting, :despawn]

        assert_action(zone, {:visual_effect, {:spawned, ^tag}, 16_507})
        assert eventually(fn -> timer(zone, tag) == {3_300, :gone} end, @patience)
        assert [_] = machine.()
        trigger(zone, "QuestHoldouts", :on_timer, [tag, :gone])
        assert eventually(fn -> machine.() == [] end, @patience)
        assert script_errors(zone) == []
      end
    end

    test "constructs come out of the pod one by one and walk off along their ways, also after the end",
         %{
           id: id,
           zone: zone
         } do
      side = hd(@sides)
      step = elem(side, 1)
      %{position: pod, deliveries: d} = QuestHoldouts.get(step)
      guid = at_panel(zone, id, side)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      use_panel(zone, guid, side)
      assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
      hold_timers(zone, script(zone, "PathHoldout").id, 0)

      # (the timers are held: each is read from the zone's log, and brought by the test with the data it has there)
      assert timer(zone, {:deliver, step}) == {7_000, 0}

      walks =
        for n <- 0..5 do
          trigger(zone, "QuestHoldouts", :on_timer, [{:deliver, step}, n])
          next = n + 1
          assert timer(zone, {:deliver, step}) == {10_000, next}
          {ms, walk} = timer(zone, {:delivery, step, n})
          # (the ways in turn; the second waits 2 s at its first node)
          assert %{wait_ms: wait} = Enum.at(d.lanes, rem(n, 4))
          assert ms == max(wait, 1)
          walk
        end

      assert eventually(fn -> length(out(zone, pod, 10.0)) == 6 end, @patience)

      assert Enum.frequencies_by(out(zone, pod, 10.0), & &1.entity.creature_id) == %{
               @protector => 5,
               @custodian => 1
             }

      for c <- out(zone, pod, 10.0),
          do: assert(%{passive: true, invulnerable: true} = c.script_flags)

      # the first one's walk: 221 m of Spline2 12988 at 3 m/s
      way = tl(hd(d.lanes).points)
      assert {^way, ms, 3.0} = hd(walks)
      assert_in_delta ms, 73_700, 1_000
      first = {:delivery, step, 0}
      trigger(zone, "QuestHoldouts", :on_timer, [first, hd(walks)])
      assert_action(zone, {:move_path, {:spawned, ^first}, ^way, 3.0})
      assert timer(zone, first) == {ms, :there}

      # it is over: nobody else comes out, those outside stay
      trigger(zone, "PathHoldout", :on_timer, [:time_up, nil])
      assert ending() == {490, @success}
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      trigger(zone, "QuestHoldouts", :on_timer, [{:deliver, step}, 6])
      assert length(out(zone, pod, 200.0)) == 6

      # a new run's first comes beside them
      MemoryStore.reset(id)
      again = at_panel(zone, id + 1, side)
      # (its spell's SetBusy keeps the panel from another player for 5 s)
      [panel] = creatures_of(zone, elem(side, 2), marker(side), 4.0)

      assert eventually(
               fn -> not Creatures.busy?(creatures(zone), panel.entity.guid) end,
               @patience
             )

      use_panel(zone, again, side)
      assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
      # (one pod, though the last run's had not gone yet)
      assert [_] = creatures_of(zone, @machine, pod, 5.0)
      trigger(zone, "QuestHoldouts", :on_timer, [{:deliver, step}, 0])
      assert eventually(fn -> length(out(zone, pod, 200.0)) == 7 end, @patience)

      # at the end of its way it goes
      trigger(zone, "QuestHoldouts", :on_timer, [first, :there])
      assert eventually(fn -> length(out(zone, pod, 200.0)) == 6 end, @patience)
      assert script_errors(zone) == []
    end
  end

  # The delay and the data of the last timer of a name the scripts set.
  defp timer(zone, name),
    do: List.last(for {_, {:timer, ^name, ms, data}} <- actions(zone), do: {ms, data})

  defp out(zone, pod, range),
    do: for(kind <- [@protector, @custodian], c <- creatures_of(zone, kind, pod, range), do: c)

  # The step's marker, at the panel.
  defp marker({quest, _, _, _, _, _, _, _}) do
    {:ok, %{objectives: [%{locations: [id | _]}]}} = Info.get(quest)
    {:ok, at} = Store.get_world_location(id)
    {at.position0, at.position1, at.position2}
  end

  defp at_panel(zone, id, {quest, _, _, _, _, _, _, faction} = side, at \\ nil, conn \\ nil) do
    MemoryStore.reset(id)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: [0],
      checklist: %{},
      reset: nil
    })

    {x, y, z} = marker(side)

    guid =
      enter(zone, conn || connection(),
        id: id,
        position: at || {x + 2.0, y, z},
        character: [level: 50, faction_id: faction],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp use_panel(zone, guid, side) do
    [unit] = creatures_of(zone, elem(side, 2), marker(side), 4.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  defp living(zone, side, wave) do
    ours = fn ->
      for kind <- @attackers,
          c <- creatures_of(zone, kind, marker(side), 80.0),
          c.entity.health > 0,
          do: c
    end

    kinds = fn -> Enum.frequencies_by(ours.(), & &1.entity.creature_id) end
    assert eventually(fn -> kinds.() == wave end, @patience), inspect({kinds.(), wave})
    ours.()
  end

  defp armor_of(zone, guid), do: Creatures.interrupt_armor(creatures(zone), guid)

  defp creatures({world, instance}),
    do: :sys.get_state(Instance.via_tuple(world, instance)).zone_creatures

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp objectives(id, side),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == elem(side, 0) && &1.objectives))

  defp next_wave, do: two(:server_path_soldier_hold_out_next_wave)
  defp ending, do: two(:server_path_soldier_holdout_end)

  # An event's id and the number after it.
  defp two(packet) do
    r = PacketReader.new(await_packet(packet, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, n, _} = PacketReader.read_bits(r, 32)
    {event, n}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
