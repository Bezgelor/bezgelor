defmodule BezgelorWorld.Quest.PrimalExtractionTest do
  @moduledoc """
  "Primal Extraction" (6995, Exile, Celestion; GitHub #3981, report 4365): each of the three Godwood Nodes used starts
  the defence of a drill that drives in (`BezgelorData.QuestHoldouts`). From a recording of the retail quest
  (docs/design/designed-values.md, "Primal Extraction").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.QuestHoldouts
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Instance

  defmodule Wild do
    @moduledoc false
    use BezgelorWorld.Script, name: "PrimalExtractionTestWild"

    @impl true
    def on_signal({:cast, unit, spell4_id, target}, _data, _ctx),
      do: [{:cast, unit, spell4_id, target}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  @quest 6995
  @protector 33_926
  @manstalker 33_923
  @swordsister 33_924
  @battlemaiden 33_925
  @bladesinger 33_927
  @althea 33_008
  @attackers [@protector, @manstalker, @swordsister, @battlemaiden, @bladesinger, @althea]
  @light 47_189
  @pose 46_275
  @gate 33_950

  # {the index of the step to use the node, the node, its place, its defence, the drill, the alchemist, the waves}
  @nodes [
    {0, 36_175, {1915.291, -1083.27, -3433.262}, 12_780, 47_879, 47_893,
     [
       [{@protector, 3}],
       [{@manstalker, 3}, {@swordsister, 1}],
       [{@swordsister, 1}, {@battlemaiden, 1}, {@bladesinger, 1}]
     ]},
    {2, 36_181, {2013.306, -1097.895, -3439.46}, 12_961, 47_937, 47_939,
     [
       [{@protector, 3}],
       [{@manstalker, 3}, {@swordsister, 1}],
       [{@manstalker, 2}, {@swordsister, 1}, {@battlemaiden, 1}]
     ]},
    {4, 36_182, {2040.151, -1132.108, -3519.27}, 12_965, 47_938, 47_940,
     [[{@protector, 3}], [{@manstalker, 3}, {@swordsister, 1}], [{@althea, 1}]]}
  ]

  setup do
    id = 97_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    MemoryStore.reset(id + 1)

    Application.put_env(:bezgelor_world, :holdout_time_scale, 0.1)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :holdout_time_scale)
      MemoryStore.reset(id)
      MemoryStore.reset(id + 1)
    end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 899_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, Wild, nil}
          | for({module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args})
        ]
      )

    {:ok, id: id, zone: zone}
  end

  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))
  defp objectives(id), do: quest(id).objectives

  # (the log of a character who has done the first `done` steps)
  defp on_quest(id, done) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: List.duplicate(1, done) ++ List.duplicate(0, 6 - done),
      checklist: %{},
      reset: nil
    })
  end

  defp enter_as(zone, id, at, sink \\ self()) do
    guid =
      enter(zone, connection(sink),
        id: id,
        position: at,
        character: [level: 12, faction_id: 167, race: 1],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  # (a record of the first defence with nobody but its attackers)
  defp bare do
    %{
      "objective_id" => 12_780,
      "quest_id" => @quest,
      "world" => 51,
      "place" => [1915.0, -1083.4, -3433.4],
      "start" => %{"on" => "use", "creature_id" => 36_175},
      "clear_pause_ms" => 1,
      "points" => %{},
      "waves" => [[[@protector, 1]]]
    }
  end

  defp beside({x, y, z}), do: {x - 2.5, y, z}

  defp living(zone, creatures, at) do
    for creature <- List.wrap(creatures),
        c <- creatures_of(zone, creature, at, 80.0),
        c.entity.health > 0,
        do: c
  end

  # (the Torine who live there first, as in the recording: the Sanctum Bladesinger 10 m from the second node can stop the use)
  defp use_node(zone, guid, node, at) do
    for c <- Instance.creatures_in_range(zone, at, 45.0, true),
        c.entity.creature_id in [32_554, 41_701, 41_706],
        c.entity.health > 0,
        do: damage(zone, c.entity.guid, guid, 10_000_000)

    [unit] = creatures_of(zone, node, at, 5.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  defp wave(zone, at),
    do:
      zone
      |> living(@attackers, at)
      |> Enum.frequencies_by(& &1.entity.creature_id)
      |> Enum.sort()

  defp fight(zone, guid, at, waves, between \\ fn -> :ok end) do
    for wave <- waves do
      assert eventually(fn -> wave(zone, at) == Enum.sort(wave) end, 10_000),
             "#{inspect(wave(zone, at))} is not #{inspect(wave)}"

      between.()
      for c <- living(zone, @attackers, at), do: damage(zone, c.entity.guid, guid, 10_000_000)
    end
  end

  defp seen?(zone, guid, unit),
    do: not Instance.unseen?(:sys.get_state(pid(zone)).player_info[guid], unit)

  defp lights(zone, guid) do
    for {_, _, at, _, _, _, _} <- @nodes do
      Enum.count(creatures_of(zone, @light, at, 18.0), &seen?(zone, guid, &1.entity.guid))
    end
  end

  describe "the records" do
    test "each defence is its step's own, with the event's times and the recording's waves" do
      for {{_, node, _, step, drill, alchemist, waves}, event} <-
            Enum.zip(@nodes, [336, 337, 338]) do
        h = QuestHoldouts.get(step)

        assert %{
                 quest_id: @quest,
                 event: ^event,
                 type: 1,
                 world: 51,
                 start: {:use, ^node},
                 defend: [^drill]
               } = h

        assert h.initial_spawn_time == 5_000
        assert h.max_event_time == 180_000
        assert h.max_time_between_waves == 40_000
        refute h.loot?

        assert for(
                 w <- h.waves,
                 do:
                   w.spawns
                   |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
                   |> Enum.map(fn {c, n} -> {c, Enum.sum(n)} end)
                   |> Enum.sort()
               ) ==
                 Enum.map(waves, &Enum.sort/1)

        assert [%{creature_id: ^alchemist, on: :start, pose: @pose}] = h.leavers
      end
    end

    test "no defence is done with the use before it" do
      {:ok, info} = Info.get(@quest)
      assert [_, _, _] = defences = Enum.filter(info.objectives, &(&1.type == 25))

      for o <- defences,
          do: refute(ObjectiveRules.paired_event?(o) or ObjectiveRules.event_stand_in?(o))
    end

    test "a way that does not end at the place is refused" do
      record = fn at ->
        %{
          "objective_id" => 12_780,
          "quest_id" => @quest,
          "world" => 51,
          "place" => [1915.0, -1083.4, -3433.4],
          "start" => %{"on" => "use", "creature_id" => 36_175},
          "clear_pause_ms" => 1,
          "points" => %{},
          "waves" => [[[@protector, 1]]],
          "defenders" => %{
            "creature_id" => 47_879,
            "at" => [at],
            "arrive" => %{"splines" => [14_659], "speed" => 12}
          }
        }
      end

      assert %{defend_arrive: %{splines: [14_659], from: [{x, _, _}]}} =
               QuestHoldouts.from_record(record.([1919.6, -1083.6, -3438.6]))

      assert_in_delta x, 1894.5, 0.1

      assert_raise ArgumentError, ~r/does not end at/, fn ->
        QuestHoldouts.from_record(record.([1915.0, -1083.6, -3438.6]))
      end
    end
  end

  describe "a record is refused" do
    test "with a spline without a speed, or experience of who is no attacker of it" do
      alchemist = %{
        "on" => "start",
        "creature_id" => 47_893,
        "at" => [1912.895, -1083.145, -3434.669],
        "come" => %{"spline" => 17_014},
        "speed" => 9
      }

      read = fn more -> more |> Map.merge(bare()) |> QuestHoldouts.from_record() end

      assert %{
               leavers: [%{come_spline: 17_014}],
               experience: []
             } =
               read.(%{"leavers" => [alchemist], "experience" => []})

      for {message, more} <- [
            {~r/speed above 0/, %{"leavers" => [Map.delete(alchemist, "speed")]}},
            {~r/there from the start/, %{"leavers" => [%{alchemist | "on" => "won"}]}},
            {~r/experience/, %{"experience" => true}},
            {~r/experience/, %{"experience" => [@althea]}}
          ],
          do: assert_raise(ArgumentError, message, fn -> read.(more) end)
    end

    test "nor can a designed unit go with a prerequisite a quest log cannot decide" do
      ids =
        for %{gone_with: id} <- BezgelorWorld.DesignedSpawns.for_world(51), uniq: true, do: id

      assert Enum.sort(ids) == [13_999, 14_000, 14_001]
      for id <- ids, do: assert(BezgelorWorld.Zone.VisibilityGates.quest_gate?(id))
    end
  end

  describe "a defence" do
    @describetag timeout: 240_000

    test "all three in turn, from the first use to the quest achieved; the zone stays up", %{
      id: id,
      zone: zone
    } do
      on_quest(id, 0)
      zone_pid = pid(zone)
      {_, _, first, _, _, _, _} = hd(@nodes)
      guid = enter_as(zone, id, beside(first))
      assert lights(zone, guid) == [3, 3, 3]

      experience = fn ->
        Enum.count(packets_so_far(zone, guid), &match?({:server_experience_gained, _}, &1))
      end

      for {{index, node, at, step, drill, alchemist, waves}, n} <- Enum.with_index(@nodes) do
        Instance.player_moved(zone, guid, beside(at), {0.0, 0.0, 0.0})
        collect_packets(200)
        assert living(zone, [drill, alchemist | @attackers], at) == []

        use_node(zone, guid, node, at)
        assert eventually(fn -> Enum.at(objectives(id), index) == 1 end, 8_000)
        # (the use alone does not do the defence)
        assert Enum.at(objectives(id), index + 1) == 0

        assert eventually(fn -> living(zone, drill, at) != [] end, 3_000)

        # (the clock between two waves, 4 s in this test's time, would race the drive of the drill, up to 3.5 s in any)
        hold_timers(zone, script(zone, "PathHoldout").id, 3_800)
        %{defend_at: [stop], leavers: [%{at: post}]} = QuestHoldouts.get(step)

        fight(zone, guid, at, Enum.drop(waves, -1), fn ->
          assert Enum.at(objectives(id), index + 1) == 0
          assert eventually(fn -> stands_at?(zone, drill, at, stop) end, 6_000)
        end)

        # (he is at the node by then)
        assert eventually(fn -> stands_at?(zone, alchemist, at, post) end, 6_000)

        # (in his pose)
        assert eventually(fn -> posed?(zone, alchemist, at) end, 3_000)

        assert Enum.at(lights(zone, guid), n) > 0
        experience.()
        fight(zone, guid, at, [List.last(waves)])
        assert eventually(fn -> Enum.at(objectives(id), index + 1) == 1 end, 3_000)

        # (he gets up before he runs off)
        tag = {:leaver, step, alchemist, :everybody}

        assert eventually(
                 fn ->
                   {"QuestHoldouts", {:remove_aura, {:spawned, tag}, @pose, :any}} in actions(
                     zone
                   )
                 end,
                 2_000
               )

        # (Matron Althea alone gives experience)
        assert experience.() == if(node == 36_182, do: 1, else: 0)

        assert eventually(fn -> living(zone, [drill, alchemist], at) == [] end, 5_000)
        assert eventually(fn -> Enum.at(lights(zone, guid), n) == 0 end, 2_000)

        assert for(d <- Instance.loot_list(zone_pid).drops, d.creature_id in @attackers, do: d) ==
                 []
      end

      assert quest(id).state == 2
      assert pid(zone) == zone_pid
      assert script_errors(zone) == []
    end

    test "is lost when the drill is destroyed, and comes again; the use is not lost", %{
      id: id,
      zone: zone
    } do
      on_quest(id, 0)
      zone_pid = pid(zone)
      {_, node, at, _, drill, alchemist, waves} = hd(@nodes)
      guid = enter_as(zone, id, beside(at))
      use_node(zone, guid, node, at)
      assert eventually(fn -> wave(zone, at) == [{@protector, 3}] end, 12_000)
      assert eventually(fn -> living(zone, alchemist, at) != [] end, 3_000)

      [unit] = living(zone, drill, at)
      damage(zone, unit.entity.guid, hd(living(zone, @protector, at)).entity.guid, 10_000_000)

      assert eventually(fn -> living(zone, [drill, alchemist | @attackers], at) == [] end, 5_000)
      assert objectives(id) == [1, 0, 0, 0, 0, 0]

      # (by itself for who stands there)
      fight(zone, guid, at, waves)
      assert eventually(fn -> objectives(id) == [1, 1, 0, 0, 0, 0] end, 3_000)
      assert pid(zone) == zone_pid
      assert script_errors(zone) == []
    end

    test "is lost when its only player leaves the world, and is taken again by who comes back", %{
      id: id,
      zone: zone
    } do
      on_quest(id, 0)
      zone_pid = pid(zone)
      {_, node, at, _, drill, alchemist, waves} = hd(@nodes)
      guid = enter_as(zone, id, beside(at))
      use_node(zone, guid, node, at)
      assert eventually(fn -> wave(zone, at) == [{@protector, 3}] end, 12_000)

      Instance.remove_entity(zone, guid)
      assert eventually(fn -> living(zone, [drill, alchemist | @attackers], at) == [] end, 8_000)
      assert objectives(id) == [1, 0, 0, 0, 0, 0]

      guid = enter_as(zone, id, beside(at))
      fight(zone, guid, at, waves)
      assert eventually(fn -> objectives(id) == [1, 1, 0, 0, 0, 0] end, 3_000)
      assert pid(zone) == zone_pid
      assert script_errors(zone) == []
    end

    test "counts for a second player on the step who comes in the middle of it", %{
      id: id,
      zone: zone
    } do
      on_quest(id, 0)
      on_quest(id + 1, 1)
      {_, node, at, _, _, _, [first | rest]} = hd(@nodes)
      guid = enter_as(zone, id, beside(at))
      use_node(zone, guid, node, at)
      fight(zone, guid, at, [first])

      {x, y, z} = at
      enter_as(zone, id + 1, {x, y, z + 3.0}, spawn_link(fn -> Process.sleep(:infinity) end))
      fight(zone, guid, at, rest)

      assert eventually(
               fn ->
                 objectives(id) == [1, 1, 0, 0, 0, 0] and objectives(id + 1) == [1, 1, 0, 0, 0, 0]
               end,
               4_000
             )
    end

    test "comes by itself for a log from before it: the node used, the defence not done", %{
      id: id,
      zone: zone
    } do
      on_quest(id, 3)
      {_, _, at, _, _, _, waves} = Enum.at(@nodes, 1)
      guid = enter_as(zone, id, beside(at))
      fight(zone, guid, at, waves)
      assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 0, 0] end, 3_000)
    end

    # Her Spell4 49410 knocks down for 4 s; the use is an ordinary cast of 4 s.
    test "is not started by a use that the Bladesinger by the second node stops, and can be used again",
         %{id: id, zone: zone} do
      on_quest(id, 2)
      {_, node, at, _, drill, _, _} = Enum.at(@nodes, 1)
      guid = enter_as(zone, id, beside(at))
      [unit] = creatures_of(zone, node, at, 5.0)
      # (she walks her round, 10 to 29 m from the node, and is the only one there)
      [bladesinger] = creatures_of(zone, 32_554, at, 35.0)
      Instance.activate_unit(zone, guid, unit.entity.guid)
      Process.sleep(500)

      [%{id: wild}] =
        for script <- script_list(zone), script.name == "PrimalExtractionTestWild", do: script

      Instance.scripts(
        zone,
        {:trigger, wild, :on_signal, [{:cast, bladesinger.entity.guid, 49_410, guid}, nil]}
      )

      collect_packets_for(6_000)
      assert objectives(id) == [1, 1, 0, 0, 0, 0]
      assert living(zone, [drill | @attackers], at) == []

      use_node(zone, guid, node, at)
      assert eventually(fn -> Enum.at(objectives(id), 2) == 1 end, 12_000)
      assert eventually(fn -> living(zone, drill, at) != [] end, 3_000)
    end

    test "does not start for a player whose step is another", %{id: id, zone: zone} do
      on_quest(id, 0)
      {_, node, at, _, drill, _, _} = Enum.at(@nodes, 1)
      guid = enter_as(zone, id, beside(at))
      use_node(zone, guid, node, at)
      collect_packets(3_000)
      assert living(zone, [drill | @attackers], at) == []
      assert objectives(id) == [0, 0, 0, 0, 0, 0]
    end
  end

  describe "round the quest" do
    test "the lights go node by node, and are gone after it", %{id: id, zone: zone} do
      for {done, seen} <- [{0, [3, 3, 3]}, {1, [3, 3, 3]}, {2, [0, 3, 3]}, {4, [0, 0, 3]}] do
        on_quest(id, done)
        guid = enter_as(zone, id, beside({1915.291, -1083.27, -3433.262}))
        assert {done, lights(zone, guid)} == {done, seen}
        Instance.remove_entity(zone, guid)
      end
    end

    test "the Gate to the Pools of Vitara stands for who has achieved it, and takes them there",
         %{id: id, zone: zone} do
      at = {1959.686, -1120.849, -3508.329}
      on_quest(id, 5)
      guid = enter_as(zone, id, beside(at))
      assert [%{entity: %{guid: gate}}] = creatures_of(zone, @gate, at, 6.0)
      refute seen?(zone, guid, gate)
      Instance.remove_entity(zone, guid)

      MemoryStore.save_quest(id, %{quest(id) | state: 3, objectives: [1, 1, 1, 1, 1, 1]})
      guid = enter_as(zone, id, beside(at))
      assert seen?(zone, guid, gate)
      Instance.activate_unit(zone, guid, gate, :cast)
      {tx, ty, tz} = pools()

      assert_receive {:teleport_to, %{world_id: 51, position: {x, y, z}}}, 5_000
      assert_in_delta x, tx, 1.0
      assert_in_delta y, ty, 1.0
      assert_in_delta z, tz, 1.0
    end
  end

  defp posed?(zone, creature, near) do
    Enum.any?(living(zone, creature, near), fn c ->
      Enum.any?(Map.get(c, :auras, %{}), fn {_, aura} -> aura.spell4_id == @pose end)
    end)
  end

  defp stands_at?(zone, creature, near, place) do
    match?([_], living(zone, creature, near)) and
      distance(hd(living(zone, creature, near)).entity.position, place) < 1.0
  end

  defp distance({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)

  defp pools do
    {:ok, l} = BezgelorData.Store.get_world_location(25_443)
    {l.position0, l.position1, l.position2}
  end
end
