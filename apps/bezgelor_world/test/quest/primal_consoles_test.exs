defmodule BezgelorWorld.Quest.PrimalConsolesTest do
  @moduledoc """
  "Primal Transformation" (7924, Exile) and "Primal Empowerment" (7999, Dominion) in Farside's Bio-Dome 3: the step
  "Activate the Experimental Console, then kill the creatures" was done by the press alone, and no creature came. Two
  recordings of the live game show what the press starts: three waves of one creature each, whose end does the step.

  Each side has two platforms some 520 m apart with a console each, and one step for both: its record has two places
  (`also_at`, `BezgelorData.QuestHoldouts`), and each has a fight of its own.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3]
  import BezgelorWorld.WhyFixtures

  alias BezgelorData.QuestHoldouts
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.GodMode
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Sweep.Semantics
  alias BezgelorWorld.Zone.PlayerQuests

  @moduletag timeout: 600_000

  @farside 1421
  @exile 167
  @dominion 166

  # Frenzied Garr, Spastic Razortail, Hardened Boulderback
  @waves [38_133, 38_128, 38_250]

  # (`place`: the step's marker, `from`: where its creatures come in, both WorldLocation2 rows)
  @east %{
    quest: 7924,
    step: 14_144,
    side: @exile,
    console: 38_553,
    event: 417,
    place: {1792.62, -933.66, -906.62},
    from: {1797.8, -933.9, -887.4}
  }
  @west %{
    @east
    | console: 38_552,
      event: 416,
      place: {1269.19, -933.67, -909.16},
      from: {1261.4, -933.9, -891.8}
  }
  @dominion_east %{
    quest: 7999,
    step: 14_485,
    side: @dominion,
    console: 39_941,
    event: 437,
    place: {1791.86, -933.66, -2144.71},
    from: {1790.5, -934.0, -2187.1}
  }
  @dominion_west %{
    @dominion_east
    | console: 39_940,
      event: 435,
      place: {1275.65, -933.66, -2152.29},
      from: {1265.5, -927.8, -2185.6}
  }
  @fights [@east, @west, @dominion_east, @dominion_west]

  @success 9
  @fail_death 6
  @fail_leave 5
  # How long a test waits for what has to come (ms). Only one that fails waits that long: a busy machine is slow.
  @patience 30_000

  setup do
    id = 98_700_000 + 10 * System.unique_integer([:positive])
    for i <- 0..3, do: MemoryStore.reset(id + i)
    on_exit(fn -> for i <- 0..3, do: MemoryStore.reset(id + i) end)
    {:ok, id: id}
  end

  describe "the records" do
    for f <- @fights do
      @fight f
      test "#{f.quest}, console #{f.console}: the client's event and marker, and the three waves of the recordings" do
        f = @fight
        assert plan = plan(f), "the use of #{f.console} starts nothing"
        event = f.event

        assert %{
                 event: ^event,
                 type: 0,
                 world: @farside,
                 initial_spawn_time: 3_000,
                 max_time_between_waves: 60_000,
                 max_event_time: 300_000,
                 clear_pause_ms: 10_000,
                 ring: 16_585,
                 vigor?: true,
                 at_marker?: true
               } = plan

        assert distance(plan.position, f.place) < 0.1
        assert for(w <- plan.waves, do: w.spawns) == for(c <- @waves, do: [{c, 1}])
        for %{from: [from]} <- plan.waves, do: assert(distance(from, f.from) < 0.1)
      end
    end

    # What a run is known by is in its timers, its signals and its saved state.
    test "each holdout has a name of its own: its step's id, and a pair only for the second place of a step" do
      file = Path.join(:code.priv_dir(:bezgelor_data), "data/designed_quest_holdouts.json")
      records = file |> File.read!() |> Jason.decode!() |> Map.fetch!("holdouts")
      names = for h <- QuestHoldouts.all(), do: h.objective_id

      assert Enum.sort(for(r <- records, do: r["objective_id"])) ==
               Enum.sort(Enum.filter(names, &is_integer/1))

      assert Enum.sort(Enum.reject(names, &is_integer/1)) == [{14_144, 2}, {14_485, 2}]
      assert names == Enum.uniq(names)

      for h <- QuestHoldouts.all() do
        assert QuestHoldouts.get(h.objective_id) == h
        {:ok, info} = Info.get(h.quest_id)

        assert Enum.any?(info.objectives, &(&1.id == h.step_id)),
               "#{h.name}: #{h.step_id} is no step of it"
      end
    end
  end

  describe "the press alone" do
    test "does not do the step, and no spell of the quest's bar does" do
      for f <- @fights do
        objective = objective(f)

        for kind <- [:activate, :interact, :kill, :enter],
            do:
              refute(
                ObjectiveRules.matches?(
                  objective,
                  {kind, f.console},
                  MapSet.new(objective.target_group |> groups())
                ),
                "#{f.console} by #{kind}"
              )

        refute ObjectiveRules.location_objective?(objective)
        log = QuestLog.new([%{id: f.quest, state: 1, flags: 2, objectives: [0], reset: nil}])
        # (41289 and 41905, "holdout victory": what the live server did at the end of the fight)
        assert MapSet.size(Abilities.wanted(log)) == 0
        for spell <- [41_289, 41_905], do: refute(Abilities.allowed?(log, spell))
        # (both consoles can be used, for as long as the step is open)
        assert PlayerQuests.unit_usable?(%{quests: log}, f.console, {f.console, 1}),
               "#{f.console}"
      end
    end

    test "/c why says that the waves count, and that the console starts them" do
      for quest <- [7924, 7999] do
        log = QuestLog.new([%{id: quest, state: 1, flags: 2, objectives: [0], reset: nil}])
        {:ok, result} = BezgelorWorld.Why.Objective.explain(quest, 0, snap(%{log: log}))
        [%{counts: counts}] = result.objectives

        assert counts =~
                 "It counts when you defeat the waves of attackers at the place marked on your map."

        assert counts =~ "Using Experimental Console starts them."
      end
    end

    test "the semantic registry names the holdout as what does it, not the spells nobody casts" do
      ctx = Semantics.context()

      for f <- @fights,
          do: assert(Semantics.route(objective(f), ctx) == :quest_script, "#{f.quest}")
    end
  end

  describe "the platforms" do
    setup :zone

    test "each has its console, and no creature before the press", %{zone: zone} do
      for f <- @fights do
        assert [_] = creatures_of(zone, f.console, f.place, 5.0), "#{f.console}"

        for creature <- @waves,
            do:
              assert(
                creatures_of(zone, creature, f.place, 100.0) == [],
                "#{creature} at #{f.console}"
              )
      end
    end
  end

  describe "the fight" do
    setup :zone

    for f <- @fights do
      @fight f
      test "#{f.quest}, console #{f.console}: three creatures come one after another, and the last death does the step",
           %{id: id, zone: zone} do
        scale_time(0.2)
        f = @fight
        guid = fighter(zone, id, f)
        press(zone, guid, f)
        refute done?(id, f), "the press did the step"
        fight_through(zone, guid, id, f)
        assert ending(f) == @success
        assert eventually(fn -> done?(id, f) end, @patience), "the victory does not do the step"
        assert script_errors(zone) == []
      end
    end

    test "a second press while it runs starts nothing anew", %{id: id, zone: zone} do
      scale_time(0.2)
      guid = fighter(zone, id, @west)
      press(zone, guid, @west)
      [run] = runs(zone, 1)
      assert next_wave(@west) == 0
      kill(zone, guid, attacker(zone, @west, 0))
      assert next_wave(@west) == 1
      Instance.activate_unit(zone, guid, console(zone, @west).entity.guid)
      # (the press has been handled when the script answers)
      assert [^run] = runs(zone, 1)
      kill(zone, guid, attacker(zone, @west, 1))
      assert next_wave(@west) == 2
    end

    test "a player who dies has lost it, and the console starts it again", %{id: id, zone: zone} do
      scale_time(0.2)
      f = @dominion_west
      guid = fighter(zone, id, f)
      press(zone, guid, f)
      assert next_wave(f) == 0
      attacker(zone, f, 0)
      GodMode.set(guid, false)
      Instance.update_entity(zone, guid, &%{&1 | health: 1})
      assert ending(f) == @fail_death

      assert eventually(fn -> runs(zone) == [] and attackers(zone, f) == [] end, @patience),
             "the creature stays"

      refute done?(id, f)

      :ok = Instance.resurrect(zone, guid, 1)

      assert eventually(
               fn -> match?({:ok, %{health: h}} when h > 0, Instance.get_entity(zone, guid)) end,
               @patience
             )

      GodMode.set(guid, true)
      press(zone, guid, f)
      fight_through(zone, guid, id, f)
      assert ending(f) == @success
      assert eventually(fn -> done?(id, f) end, @patience)
    end

    test "a player who goes away has lost it, and the console starts it again", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = fighter(zone, id, @east)
      press(zone, guid, @east)
      assert next_wave(@east) == 0
      attacker(zone, @east, 0)
      {x, y, z} = @east.place
      walk(zone, guid, {x - 100.0, y, z})
      assert ending(@east) == @fail_leave
      assert eventually(fn -> runs(zone) == [] and attackers(zone, @east) == [] end, @patience)
      walk(zone, guid, @east.place)
      press(zone, guid, @east)
      assert next_wave(@east) == 0
    end

    test "after a victory the console starts it for the next player", %{id: id, zone: zone} do
      scale_time(0.2)
      first = fighter(zone, id, @west)
      press(zone, first, @west)
      fight_through(zone, first, id, @west)
      assert ending(@west) == @success
      assert eventually(fn -> done?(id, @west) and runs(zone) == [] end, @patience)

      second = fighter(zone, id + 1, @west)
      press(zone, second, @west)
      fight_through(zone, second, id + 1, @west)
      assert ending(@west) == @success
      assert eventually(fn -> done?(id + 1, @west) end, @patience)
    end

    test "a second player on the step who comes up takes part, and the victory does both their steps",
         %{id: id, zone: zone} do
      scale_time(0.2)
      first = fighter(zone, id, @west)
      press(zone, first, @west)
      [run] = runs(zone, 1)
      # (told the same as the first: not to this test)
      second =
        fighter(zone, id + 1, @west, connection(spawn_link(fn -> Process.sleep(:infinity) end)))

      assert eventually(
               fn -> MapSet.member?(run_state(zone, run).participants, second) end,
               @patience
             )

      fight_through(zone, first, id, @west)
      assert eventually(fn -> done?(id, @west) and done?(id + 1, @west) end, @patience)
    end
  end

  describe "two platforms at once" do
    setup :zone

    for {side, one, other} <- [
          {"Exile", @east, @west},
          {"Dominion", @dominion_east, @dominion_west}
        ] do
      @one one
      @other other
      test "#{side}: each of two players fights their own to its end, and has the step for it", %{
        id: id,
        zone: zone
      } do
        scale_time(0.2)
        {one, other} = {@one, @other}
        first = fighter(zone, id, one)
        second = fighter(zone, id + 1, other)
        press(zone, first, one)
        press(zone, second, other)
        assert length(runs(zone, 2)) == 2, "one platform's fight keeps the other's from starting"

        # (the first's three creatures die while the second's first one lives)
        attacker(zone, other, 0)
        fight_through(zone, first, id, one)
        assert ending(one) == @success
        assert eventually(fn -> done?(id, one) end, @patience)
        assert length(runs(zone, 1)) == 1

        refute done?(id + 1, other),
               "the victory on one platform did the step of who fights on the other"

        assert [_] = attackers(zone, other)

        fight_through(zone, second, id + 1, other)
        assert ending(other) == @success
        assert eventually(fn -> done?(id + 1, other) end, @patience)
        assert script_errors(zone) == []
      end
    end

    test "a player who leaves one fight for the other platform has the step for the one they win",
         %{id: id, zone: zone} do
      scale_time(0.2)
      guid = fighter(zone, id, @east)
      press(zone, guid, @east)
      attacker(zone, @east, 0)
      walk(zone, guid, @west.place)
      press(zone, guid, @west)
      assert ending(@east) == @fail_leave
      refute done?(id, @west)
      fight_through(zone, guid, id, @west)
      assert ending(@west) == @success
      assert eventually(fn -> done?(id, @west) end, @patience)
      assert eventually(fn -> attackers(zone, @east) == [] end, @patience)
    end
  end

  defp zone(_context) do
    {:ok,
     zone:
       start_zone(
         world_id: @farside,
         instance_id: 894_000 + System.unique_integer([:positive]),
         load_timeout: 240_000,
         scripts:
           for({module, args} <- Registry.lookup(:map, @farside), do: {:map, :all, module, args})
       )}
  end

  defp plan(f),
    do:
      Enum.find(QuestHoldouts.all(), &(&1.quest_id == f.quest and &1.start == {:use, f.console}))

  defp objective(f) do
    {:ok, info} = Info.get(f.quest)
    Enum.find(info.objectives, &(&1.id == f.step))
  end

  defp groups(nil), do: []
  defp groups(group), do: [group]

  defp done?(id, f) do
    quest = Enum.find(MemoryStore.load(id), &(&1.id == f.quest))
    quest != nil and hd(quest.objectives) == 1
  end

  # A player on the step at the place, whom the creatures cannot kill.
  defp fighter(zone, id, f, connection \\ connection()) do
    MemoryStore.save_quest(id, %{
      id: f.quest,
      state: 1,
      flags: 2,
      objectives: [0],
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection,
        id: id,
        position: f.place,
        character: [level: 31, faction_id: f.side, race: if(f.side == @exile, do: 1, else: 5)],
        health: 5_000_000
      )

    GodMode.set(guid, true)
    on_exit(fn -> GodMode.set(guid, false) end)
    guid
  end

  defp console(zone, f) do
    assert [unit] = creatures_of(zone, f.console, f.place, 5.0),
           "#{f.console} does not stand at its place"

    unit
  end

  defp press(zone, guid, f) do
    unit = console(zone, f)
    assert_offered(zone, guid, unit)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  # The three waves, each creature killed by `guid` as it comes; the step is not done before the last.
  defp fight_through(zone, guid, id, f) do
    for i <- 0..2 do
      assert next_wave(f) == i
      unit = attacker(zone, f, i)

      assert distance(unit.spawn_position, f.from) < 3.0,
             "#{unit.entity.creature_id} came from #{inspect(unit.spawn_position)}"

      refute done?(id, f)
      kill(zone, guid, unit)
    end
  end

  # The one living creature of wave `i`.
  defp attacker(zone, f, i) do
    creature = Enum.at(@waves, i)

    assert eventually(
             fn -> match?([%{entity: %{creature_id: ^creature}}], attackers(zone, f)) end,
             @patience
           ),
           "wave #{i + 1} at #{f.console}: #{inspect(for(c <- attackers(zone, f), do: c.entity.creature_id))} instead of #{creature}"

    hd(attackers(zone, f))
  end

  defp attackers(zone, f),
    do:
      for(
        creature <- @waves,
        c <- creatures_of(zone, creature, f.place, 70.0),
        c.entity.health > 0,
        do: c
      )

  defp kill(zone, guid, unit), do: damage(zone, unit.entity.guid, guid, 10_000_000)

  defp walk(zone, guid, position),
    do: Instance.player_moved(zone, guid, position, {0.0, 0.0, 0.0})

  # The fights that run, once there are `count`.
  defp runs(zone), do: for(s <- script_list(zone), s.name == "PathHoldout", do: s.id)

  defp runs(zone, count) do
    assert eventually(fn -> length(runs(zone)) == count end, @patience),
           "#{length(runs(zone))} fights instead of #{count}"

    runs(zone)
  end

  defp run_state(zone, run) do
    {:ok, state} = Instance.scripts(zone, {:state, run})
    state
  end

  defp scale_time(scale) do
    Application.put_env(:bezgelor_world, :holdout_time_scale, scale)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  # What the client is told of one fight: its wave, and how it ended. (The other platform's packets come between.)
  defp next_wave(f), do: told(:server_path_soldier_hold_out_next_wave, f.event)
  defp ending(f), do: told(:server_path_soldier_holdout_end, f.event)

  defp told(opcode, event) do
    early = Process.get({opcode, event}, [])

    case early do
      [number | rest] ->
        Process.put({opcode, event}, rest)
        number

      [] ->
        r = PacketReader.new(await_told(opcode))
        {:ok, of, r} = PacketReader.read_bits(r, 14)
        {:ok, number, _} = PacketReader.read_bits(r, 32)
        Process.put({opcode, of}, Process.get({opcode, of}, []) ++ [number])
        told(opcode, event)
    end
  end

  # (the other kind of the two stays in the mailbox)
  defp await_told(opcode) do
    receive do
      {:sent, ^opcode, data, verdict} ->
        assert verdict == :ok, "#{opcode} rejected by the client: #{inspect(verdict)}"
        data
    after
      @patience -> flunk("no #{opcode} within #{@patience} ms")
    end
  end
end
