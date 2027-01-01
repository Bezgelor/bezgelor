defmodule BezgelorWorld.Quest.RoseForgottenTest do
  @moduledoc """
  "A Rose Forgotten" (Quest2 9614 Exile, 9615 Dominion; The Defile, GitHub #3574, report 3943): the journal in the cryo pod
  did the next steps too, once for each time it was read. Four journals do the first four steps, each at its own place, the
  last by its wave defence; the tracker's device shows the way, and Doctor Rose speaks in her cave.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.QuestHoldouts
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog, StepPlaces}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.RoseForgotten
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.VisibilityGates

  @moduletag timeout: 300_000

  # {quest, faction, its call as the defence starts}
  @quests [{9614, 167, 7132}, {9615, 166, 7148}]
  @journal 63_334
  @rose 63_359
  @hologram 63_462
  @pod {4715.587, -935.293, -4892.326}
  @camp_fire {4767.496, -895.908, -4963.128}
  @blood {5130.969, -861.345, -5253.32}
  @mound {5544.123, -883.874, -4829.786}
  @cave {5924.346, -834.96, -5135.893}
  @event 606
  @success 9
  @patience 30_000

  setup_all do
    scripts =
      for({module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}) ++
        for {type, id} <- [
              quest: 9614,
              quest: 9615,
              spell: 73_101,
              spell: 73_110,
              spell: 73_111,
              spell: 73_112
            ],
            {module, args} <- Registry.lookup(type, id),
            do: {type, [id], module, args}

    {:ok, scripts: Enum.uniq(scripts)}
  end

  setup %{scripts: scripts} = context do
    if context[:pure] do
      :ok
    else
      id = 96_000 + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 870_000 + System.unique_integer([:positive]),
          scripts: scripts,
          load_timeout: 240_000
        )

      {:ok, id: id, zone: zone}
    end
  end

  defp player(zone, id, {quest, faction, _call}, objectives, position) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        health: 5_000_000,
        character: [level: 50, faction_id: faction]
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp objectives(id, quest),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == quest && &1.objectives))

  defp journal(zone, at) do
    [%{entity: %{guid: guid}}] = creatures_of(zone, @journal, at, 3.0)
    guid
  end

  # The 2 s cast of "Reading Journal" is the client's bar: the use counts as it ends.
  defp read(zone, guid, unit), do: assert(:ok = Instance.activate_unit(zone, guid, unit))

  defp move(zone, guid, position),
    do: Instance.player_moved(zone, guid, position, {0.0, 0.0, 0.0})

  defp log(quest, objectives),
    do: QuestLog.new([%{id: quest, state: 1, flags: 2, objectives: objectives, reset: nil}])

  # The start in the SetPositionSpline command of `spline`, from the ServerEntityCommand sent for it.
  defp spline_start(spline) do
    r = PacketReader.new(await_packet(:server_entity_command, @patience))
    # (unit, time, two flags, the count; SetMode, SetState and the two defaults come before it)
    r =
      Enum.reduce_while([32, 32, 7, 5, 32, 5, 32, 6, 6], r, fn n, r ->
        case PacketReader.read_bits(r, n) do
          {:ok, _, r} -> {:cont, r}
          _ -> {:halt, nil}
        end
      end)

    with %{} <- r,
         {:ok, 5, r} <- PacketReader.read_bits(r, 5),
         {:ok, ^spline, r} <- PacketReader.read_bits(r, 32),
         {:ok, _speed, r} <- PacketReader.read_bits(r, 32),
         {:ok, bits, _} <- PacketReader.read_bits(r, 32) do
      <<start::float-32>> = <<bits::32>>
      start
    else
      _ -> spline_start(spline)
    end
  end

  defp script_id(zone, name) do
    s = eventually(fn -> script(zone, name) end, @patience)
    assert s, "no script #{name} runs in world 1061"
    s.id
  end

  defp next_wave do
    r = PacketReader.new(await_packet(:server_path_soldier_hold_out_next_wave, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  defp ending do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  defp attackers(zone, kinds),
    do:
      for(
        k <- kinds,
        c <- creatures_of(zone, k, @mound, 45.0),
        c.entity.health > 0,
        spawned_by_run?(zone, c),
        do: c
      )

  defp spawned_by_run?(zone, creature) do
    at = Map.get(creature, :spawn_position)

    Enum.any?(actions(zone), &match?({_, {:spawn, _, ^at, %{tag: :wave}}}, &1)) or
      Enum.any?(
        for({_, {:spawn, _, {x, _, z}, %{tag: :wave}}} <- actions(zone), do: {x, z}),
        fn {x, z} ->
          {cx, _, cz} = at
          abs(cx - x) < 4 and abs(cz - z) < 4
        end
      )
  end

  describe "the journals" do
    @tag :pure
    test "one stands at each of the four places" do
      places =
        for s <- DesignedSpawns.for_world(1061),
            s.creature_id == @journal,
            do: List.to_tuple(s.position)

      assert Enum.sort(places) == Enum.sort([@pod, @camp_fire, @blood, @mound])
    end

    for {quest, _, _} = q <- @quests do
      test "the pod's does the first step and none after it (#{quest})", %{zone: zone, id: id} do
        {quest, _, _} = q = unquote(Macro.escape(q))
        guid = player(zone, id, q, [0, 0, 0, 0, 0, 0], @pod)
        unit = journal(zone, @pod)
        read(zone, guid, unit)
        assert eventually(fn -> objectives(id, quest) == [1, 0, 0, 0, 0, 0] end, @patience)
        # it goes from the reader's view at once
        assert_receive {:connection_message, {:hide_creature, ^unit}}, @patience

        for _ <- 1..3, do: read(zone, guid, unit)
        assert script_errors(zone) == []
        assert objectives(id, quest) == [1, 0, 0, 0, 0, 0]
      end

      test "each later one does its own step, in order (#{quest})", %{zone: zone, id: id} do
        {quest, _, _} = q = unquote(Macro.escape(q))
        guid = player(zone, id, q, [1, 0, 0, 0, 0, 0], @blood)

        # (out of its turn)
        read(zone, guid, journal(zone, @blood))
        assert script_errors(zone) == []
        assert objectives(id, quest) == [1, 0, 0, 0, 0, 0]

        move(zone, guid, @camp_fire)
        read(zone, guid, journal(zone, @camp_fire))
        assert eventually(fn -> objectives(id, quest) == [1, 1, 0, 0, 0, 0] end, @patience)
        move(zone, guid, @blood)
        read(zone, guid, journal(zone, @blood))
        assert eventually(fn -> objectives(id, quest) == [1, 1, 1, 0, 0, 0] end, @patience)
      end
    end

    @tag :pure
    test "a read one has nothing left for its reader, however long ago" do
      key = fn {x, y, z} -> {{@journal, [x, y, z, 1]}, 60_000} end

      for {quest, _, _} <- @quests do
        log = log(quest, [1, 0, 0, 0, 0, 0])
        assert StepPlaces.done?(log, key.(@pod))
        for at <- [@camp_fire, @blood, @mound], do: refute(StepPlaces.done?(log, key.(at)))
        assert StepPlaces.done?(log(quest, [1, 1, 1, 1, 0, 0]), key.(@mound))
      end

      refute StepPlaces.done?(QuestLog.new([]), key.(@pod))
    end
  end

  describe "the wave defence" do
    @tag :pure
    test "both quests have it round the last journal" do
      for {{quest, _, call}, step} <- Enum.zip(@quests, [18_396, 18_400]) do
        h = QuestHoldouts.get(step)

        assert %{
                 quest_id: ^quest,
                 event: @event,
                 world: 1061,
                 start: {:use, @journal},
                 starter_goes?: true
               } = h

        assert h.initial_spawn_time == 1_000 and h.max_time_between_waves == 45_000 and
                 h.max_event_time == 600_000

        assert Enum.map(h.waves, & &1.spawns) == [
                 [{54_916, 1}, {54_916, 1}, {54_916, 1}],
                 [{54_914, 2}, {54_914, 2}, {54_914, 2}],
                 [{63_558, 1}]
               ]

        assert List.last(h.waves).boss_creature == 63_558
        assert [%{message: ^call, on: :start}] = h.lines
      end
    end

    for {quest, _, _} = q <- @quests do
      test "the last journal starts it, and Bonebreaker's death does the step (#{quest})", %{
        zone: zone,
        id: id
      } do
        {quest, _, call} = q = unquote(Macro.escape(q))
        guid = player(zone, id, q, [1, 1, 1, 0, 0, 0], @mound)
        hold_timers(zone, script_id(zone, "QuestHoldouts"), 0)
        unit = journal(zone, @mound)
        read(zone, guid, unit)
        hold_timers(zone, script_id(zone, "PathHoldout"), 4_000)
        assert next_wave() == {@event, 0}

        assert Enum.any?(
                 actions(zone),
                 &match?({_, {:talking_head, [^guid], {:message, ^call}}}, &1)
               )

        for {kinds, count, i} <- [{[54_916], 3, 0}, {[54_914], 6, 1}, {[63_558], 1, 2}] do
          if i > 0 do
            trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
            assert next_wave() == {@event, i}
          end

          assert eventually(fn -> length(attackers(zone, kinds)) == count end, @patience),
                 "wave #{i + 1}: #{length(attackers(zone, kinds))}"

          assert objectives(id, quest) == [1, 1, 1, 0, 0, 0]
          for c <- attackers(zone, kinds), do: damage(zone, c.entity.guid, guid, 10_000_000)
          assert eventually(fn -> attackers(zone, kinds) == [] end, @patience)
        end

        assert ending() == {@event, @success}
        assert eventually(fn -> objectives(id, quest) == [1, 1, 1, 1, 0, 0] end, @patience)
        assert_receive {:connection_message, {:hide_creature, ^unit}}, @patience
        assert script_errors(zone) == []
      end
    end

    @tag :pure
    test "one defence for both quests, as for every pair of quests that share one" do
      pairs =
        for h <- QuestHoldouts.all(),
            twin <- QuestHoldouts.twins(h.objective_id),
            h.objective_id < twin.objective_id,
            do: {h.objective_id, twin.objective_id}

      assert pairs == [
               {12_996, 12_998},
               {13_601, 15_258},
               {13_816, 13_819},
               {13_818, 13_820},
               {18_396, 18_400}
             ]

      # (the lines of a victory are the run's alone)
      for {a, b} <- pairs, id <- [a, b] do
        refute Enum.any?(QuestHoldouts.get(id).lines, &(&1.on not in [:start, :used]))
      end
    end

    # GitHub #3708
    test "players of both factions have one defence, each with their own call and step", %{
      zone: zone,
      id: id
    } do
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      [{exile_quest, _, exile_call} = exile, dominion] = @quests
      {dominion_quest, _, dominion_call} = dominion
      first = player(zone, id, exile, [1, 1, 1, 0, 0, 0], @mound)
      second = player(zone, id + 1, dominion, [1, 1, 1, 0, 0, 0], @mound)
      hold_timers(zone, script_id(zone, "QuestHoldouts"), 0)
      unit = journal(zone, @mound)
      read(zone, first, unit)
      hold_timers(zone, script_id(zone, "PathHoldout"), 4_000)
      read(zone, second, unit)

      heard = fn ->
        for {_, {:talking_head, to, {:message, call}}} <- actions(zone), do: {to, call}
      end

      assert eventually(fn -> length(heard.()) == 2 end, @patience), inspect(heard.())
      assert Enum.sort(heard.()) == Enum.sort([{[first], exile_call}, {[second], dominion_call}])

      for {kinds, count, i} <- [{[54_916], 3, 0}, {[54_914], 6, 1}, {[63_558], 1, 2}] do
        if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])

        assert eventually(fn -> length(attackers(zone, kinds)) == count end, @patience),
               "wave #{i + 1}: #{length(attackers(zone, kinds))}"

        assert Enum.count(script_list(zone), &(&1.name == "PathHoldout")) == 1
        for c <- attackers(zone, kinds), do: damage(zone, c.entity.guid, first, 10_000_000)
        assert eventually(fn -> attackers(zone, kinds) == [] end, @patience)
      end

      for {character, quest} <- [{id, exile_quest}, {id + 1, dominion_quest}] do
        assert eventually(fn -> objectives(character, quest) == [1, 1, 1, 1, 0, 0] end, @patience)
      end

      assert script_errors(zone) == []
    end

    test "the pod's journal does not start it", %{zone: zone, id: id} do
      guid = player(zone, id, hd(@quests), [1, 1, 1, 0, 0, 0], @pod)
      hold_timers(zone, script_id(zone, "QuestHoldouts"), 0)
      read(zone, guid, journal(zone, @pod))
      assert script_errors(zone) == []
      refute script(zone, "PathHoldout")
    end

    test "who walks up to a run hears its call too", %{zone: zone, id: id} do
      {_, _, call} = q = hd(@quests)
      guid = player(zone, id, q, [1, 1, 1, 0, 0, 0], @mound)
      read(zone, guid, journal(zone, @mound))
      assert next_wave() == {@event, 0}
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      other = player(zone, id + 1, q, [1, 1, 1, 0, 0, 0], @mound)

      heard = fn ->
        for {_, {:talking_head, [^other], {:message, ^call}}} <- actions(zone), do: other
      end

      assert eventually(fn -> heard.() == [other] end, @patience)
    end

    test "who joins a run by a hit from farther off hears it once", %{zone: zone, id: id} do
      {_, _, call} = q = hd(@quests)
      guid = player(zone, id, q, [1, 1, 1, 0, 0, 0], @mound)
      read(zone, guid, journal(zone, @mound))
      assert next_wave() == {@event, 0}
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      {x, y, z} = @mound
      other = player(zone, id + 1, q, [1, 1, 1, 0, 0, 0], {x - 70.0, y, z})

      heard = fn ->
        for {_, {:talking_head, to, {:message, ^call}}} <- actions(zone), other in to, do: other
      end

      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      assert heard.() == []
      trigger(zone, "PathHoldout", :on_signal, [{:quest_holdout_hit, 18_396}, other])
      assert heard.() == [other]
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      assert heard.() == [other]
    end
  end

  describe "the Holographic Tracking Device" do
    @tag :pure
    test "each of its steps has its own on the tracker" do
      for {{quest, _, _}, steps} <-
            Enum.zip(@quests, [[18_377, 18_395, 18_396, 18_397], [18_379, 18_399, 18_400, 18_401]]) do
        assert MapSet.size(Abilities.wanted(log(quest, [0, 0, 0, 0, 0, 0]))) == 0

        for {{step, spell}, i} <-
              Enum.with_index(Enum.zip(steps, [73_101, 73_110, 73_111, 73_112])) do
          done = List.duplicate(1, i + 1) ++ List.duplicate(0, 5 - i)
          assert Abilities.wanted(log(quest, done)) == MapSet.new([{spell, step}])
        end

        assert MapSet.size(Abilities.wanted(log(quest, [1, 1, 1, 1, 1, 0]))) == 0
      end
    end

    @tag :pure
    test "it works in the areas of its step's markers alone" do
      met = fn id, position, world ->
        Prerequisite.met?(id, %{position: position, world_id: world})
      end

      assert met.(31_473, @pod, 1061)
      refute met.(31_473, @blood, 1061)
      refute met.(31_473, @pod, 51)
      assert met.(31_474, @blood, 1061)
      assert met.(31_475, @mound, 1061)
      assert met.(31_476, @cave, 1061)
      refute met.(31_476, @blood, 1061)
    end

    test "its hologram runs ahead along the client's own way, for its user alone, and does no step",
         %{zone: zone, id: id} do
      {quest, _, _} = q = hd(@quests)
      guid = player(zone, id, q, [1, 0, 0, 0, 0, 0], @pod)

      :ok =
        Instance.cast_objective_ability(zone, guid, %{
          spell4_id: 73_101,
          target_id: 0,
          client_cast_id: 1
        })

      hologram = fn -> creatures_of(zone, @hologram, @pod, 200.0) end
      assert eventually(fn -> length(hologram.()) == 1 end, @patience)
      [%{entity: %{guid: unit}}] = hologram.()
      assert get_in(Instance.get_creature(zone, unit), [:spawn_def, :only_for]) == guid

      ahead = fn ->
        case Instance.get_creature(zone, unit) do
          %{entity: %{position: {x, _, z}}} -> :math.sqrt((x - 4767.5) ** 2 + (z + 4963.1) ** 2)
          _ -> 0.0
        end
      end

      start = ahead.()
      assert eventually(fn -> ahead.() < start - 20 end, 6_000)
      assert objectives(id, quest) == [1, 0, 0, 0, 0, 0]
      assert eventually(fn -> hologram.() == [] end, RoseForgotten.life_ms() + 5_000)
      assert script_errors(zone) == []
    end

    test "used part-way it shows the way from there, not from its start", %{zone: zone, id: id} do
      # A node half-way from the camp fire to the third journal.
      {x, _, z} = middle = {4959.0, -887.0, -5109.7}
      guid = player(zone, id, hd(@quests), [1, 1, 0, 0, 0, 0], middle)
      collect_packets(300)

      :ok =
        Instance.cast_objective_ability(zone, guid, %{
          spell4_id: 73_110,
          target_id: 0,
          client_cast_id: 1
        })

      # The share of the way (0 to 1) the client is told to start at.
      start = spline_start(RoseForgotten.way(73_110))
      assert start > 0.3 and start < 0.7

      [%{entity: %{guid: unit}}] = creatures_of(zone, @hologram, middle, 150.0)

      to = fn {px, _, pz} ->
        {hx, _, hz} = Instance.get_creature(zone, unit).entity.position
        :math.sqrt((hx - px) ** 2 + (hz - pz) ** 2)
      end

      # (its way starts 246 m from here; a slow machine gives it some seconds at 12 m/s)
      assert to.({x, 0, z}) < 100
      left = to.(@blood)
      assert eventually(fn -> to.(@blood) < left - 15 end, 6_000)
    end

    @tag :pure
    test "its ways lead from place to place" do
      ends =
        for spell <- [73_101, 73_110, 73_111, 73_112] do
          {:ok, %{nodes: nodes}} = BezgelorData.Store.get_spline(RoseForgotten.way(spell))
          n = List.last(nodes)
          {n.position0, n.position1, n.position2}
        end

      for {{x, _, z}, {px, _, pz}, within} <-
            Enum.zip([ends, [@camp_fire, @blood, @mound, @cave], [5, 5, 5, 25]]),
          do: assert(:math.sqrt((x - px) ** 2 + (z - pz) ** 2) < within)
    end
  end

  describe "the cave" do
    @tag :pure
    test "the last search is done in its mouth, not where it begins" do
      for {quest, _, _} <- @quests do
        {:ok, info} = Info.get(quest)
        step = Enum.at(info.objectives, 4)
        assert ObjectiveRules.location_objective?(step)
        refute ObjectiveRules.at_location?(step, 1061, @mound)
        refute ObjectiveRules.at_location?(step, 1061, {5905.0, -836.0, -5060.0})
        assert ObjectiveRules.at_location?(step, 1061, {5907.0, -836.0, -5125.0})
      end
    end

    test "Doctor Rose says her five lines when she is talked to, once for who comes meanwhile", %{
      zone: zone,
      id: id
    } do
      {quest, _, _} = q = hd(@quests)
      [%{entity: %{guid: rose}}] = creatures_of(zone, @rose, @cave, 3.0)

      %{id: secret} =
        Enum.find(
          script_list(zone),
          &(&1.name == "Secret" and match?({:quest, ^quest, _}, &1.key))
        )

      # (her timers are fired by hand)
      hold_timers(zone, secret, 0)
      {lines, apart} = RoseForgotten.Secret.lines()
      assert length(lines) == 5 and apart in 6_500..7_500

      said = fn ->
        for {_, {:say, {:creature_id, @rose}, {:text_id, t}}} <- actions(zone), do: t
      end

      talk = fn character ->
        on_exit(fn -> MemoryStore.reset(character) end)
        guid = player(zone, character, q, [1, 1, 1, 1, 1, 0], {5922.0, -835.0, -5133.0})
        Instance.entity_interact(zone, guid, rose)
        assert eventually(fn -> objectives(character, quest) == [1, 1, 1, 1, 1, 1] end, @patience)
      end

      next = fn rest ->
        Instance.scripts(zone, {:trigger, secret, :on_timer, [{:next, rest}, nil]})
      end

      talk.(id)
      assert said.() == [hd(lines)]
      talk.(id + 1)
      assert said.() == [hd(lines)]
      for n <- 1..4, do: next.(Enum.drop(lines, n))
      assert said.() == lines
      next.([])
      talk.(id + 2)
      assert said.() == lines ++ [hd(lines)]
      assert script_errors(zone) == []
    end
  end

  @tag :pure
  test "Doctor Rose sits in her cave, her Squirgs about her" do
    spawns = DesignedSpawns.for_world(1061)
    assert [rose] = for(s <- spawns, s.creature_id == @rose, do: s)
    # (Stat StandState, 12: 1 sits)
    assert %{stat_id: 12, value: 1} in rose.stat_overrides
    {rx, _, rz} = @cave

    squirgs =
      for %{creature_id: 63_618, position: [x, _, z]} <- spawns,
          do: :math.sqrt((x - rx) ** 2 + (z - rz) ** 2)

    assert length(squirgs) == 6 and Enum.all?(squirgs, &(&1 < 10))
    # (they move about: a recording)
    assert for(%{creature_id: 63_618, wander: wander} <- spawns, uniq: true, do: wander) == [3.0]
  end

  @tag :pure
  test "the pod and the medkit are there for who is on the quest" do
    for creature <- [63_328, 63_346] do
      assert [_ | _] = for(s <- DesignedSpawns.for_world(1061), s.creature_id == creature, do: s)
      assert VisibilityGates.gate(creature) == 31_330
    end
  end
end
