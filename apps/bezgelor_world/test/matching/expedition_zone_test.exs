defmodule BezgelorWorld.Matching.ExpeditionZoneTest do
  @moduledoc """
  The two expeditions in a real zone instance (ScriptCase): their public
  events run from the first objective to the last, each room's creatures
  appear as their phase begins, the teleports happen, the medal objectives
  decide the medal, and the end is reported to the group finder.

  The player is moved by the test (the fake connection forwards a
  teleport request but does not move anyone) and objectives that a click or a
  kill would advance are advanced through the GM interface, which is the same
  code path as the credit from the zone.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.{EvilFromTheEther, Expedition, OutpostM13}

  # A quest the test character holds before entering, with its one step at 0.
  defp hold(quest_id) do
    on_exit(fn -> MemoryStore.reset(7_701) end)

    MemoryStore.save_quest(7_701, %{id: quest_id, state: 1, flags: 0, objectives: [0], reset: nil})
  end

  defp held(quest_id), do: MemoryStore.dump(7_701).quests[quest_id]

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp efte_zone,
    do: start_zone(scripts: [{:map, :all, EvilFromTheEther, nil}, {:public_event, [781], EvilFromTheEther.Event, nil}])

  defp m13_zone(difficulty \\ 0),
    do:
      start_zone(
        scripts: [{:map, :all, OutpostM13, nil}, {:public_event, [108], OutpostM13.Event, nil}],
        instance: %{kind: :expedition, owner: nil, difficulty: difficulty, defeated: []}
      )

  # A player the ship's crew cannot kill during the walk. The health is set after entering: the zone gives a player
  # who enters the health of their class and level, whatever `enter` was told.
  defp enter_sturdy(zone, conn, position) do
    guid = enter(zone, conn, position: position, id: 7_701)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})
    guid
  end

  # A hook of the expedition's map script (found by module).
  defp map_trigger(zone, hook, args) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == EvilFromTheEther))
    Instance.scripts(zone, {:trigger, id, hook, args})
  end

  defp event(zone, id), do: public_events(zone)[id]

  defp objective(zone, id, objective) do
    case event(zone, id) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == objective))
    end
  end

  defp await_status(zone, id, objective, status, timeout \\ 30_000) do
    eventually(fn -> match?(%{status: ^status}, objective(zone, id, objective)) end, timeout) ||
      flunk(
        "objective #{objective} is #{inspect(objective(zone, id, objective))}, not #{status}; " <>
          "player at #{inspect(Instance.get_entity(zone, player_guid()) |> then(fn {:ok, e} -> {e.position, e.health}; o -> o end))}, " <>
          "members #{inspect(event(zone, id) && event(zone, id).members)}"
      )
  end

  defp advance(zone, id, objective, n \\ 1) do
    assert :ok = activity(zone, {:advance, id, objective, n})
  end

  defp move(zone, player, position), do: Instance.player_moved(zone, player, position, {0.0, 0.0, 0.0})

# The ship's hostile crew (faction 218) would kill the test player while the walk
  # checks the next room; every look at the zone first puts down the ones that
  # are not the creature being looked for (a kill is credit like any other, and
  # advancing an objective that is already done changes nothing).
  @hostile [71_025, 71_037, 71_040, 71_042, 71_066, 71_068, 71_074, 71_287, 71_466, 71_467, 71_468, 71_469, 71_621, 71_628, 71_630]

  defp count_of(zone, creature_id) do
    if Process.get(:pacify, false) do
      for id <- @hostile, id != creature_id, c <- creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0) do
        damage(zone, c.entity.guid, player_guid(), 100_000_000)
      end
    end

    length(creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0))
  end

  # The fake connection forwards the teleport a script asked for.
  defp await_teleport(zone) do
    receive do
      {:teleport_to, %{world_id: _} = location} -> location
    after
      4_000 -> flunk("no teleport; script errors: #{inspect(script_errors(zone), limit: 5)}")
    end
  end

  defp flush do
    receive do
      {:sent, _, _, _} -> flush()
      {:connection_message, _} -> flush()
    after
      30 -> :ok
    end
  end

  describe "phase spawns" do
    test "every phase of Evil from the Ether is spawned from the instance data; doors come with an open command" do
      doc = BezgelorData.Instances.for_world(3404)
      counts = doc["phases"]["counts"]

      for {phase, n} <- counts, phase != "0" do
        actions = Expedition.phase_actions(3404, String.to_integer(phase))
        spawns = Enum.count(actions, &match?({:spawn, _, _, _}, &1))
        assert spawns == n, "phase #{phase}: #{spawns} spawns, data has #{n}"
      end

      doors = Expedition.phase_actions(3404, 8)
      assert {:door, {:spawned, :doors}, :open} in doors
      assert Expedition.phase_actions(3404, 99) == []
    end

    test "the platform the server cannot show is left out, the exit portal is kept" do
      all = for p <- 0..30, a <- Expedition.phase_actions(3404, p), match?({:spawn, _, _, _}, a), do: elem(a, 1)
      refute 71_265 in all
      assert 70_992 in (BezgelorData.Instances.spawns(BezgelorData.Instances.for_world(3404), :normal) |> Enum.map(& &1.creature_id))
    end

    test "the instance data of both expeditions is valid and every definition names known objectives" do
      for world <- [3404, 1319] do
        doc = BezgelorData.Instances.for_world(world)
        assert BezgelorData.Instances.validate(doc) == []
        [event_id] = doc["public_event_ids"]
        definition = BezgelorWorld.PublicEvent.Definitions.get(event_id)
        template = BezgelorData.PublicEvents.template(event_id)
        ids = Enum.map(template.objectives, & &1.id)

        for step <- definition.sequence, id <- step, do: assert(id in ids, "objective #{id} of event #{event_id}")
        for id <- definition.bonus, do: assert(id in ids)
        for {id, _} <- definition.credit, do: assert(id in ids)
        # (phases 23 and 25 of Evil from the Ether are script actions: schematics and the way back)
        for %{phase: p} <- definition.phase_on, p not in [23, 25], do: assert(p in BezgelorData.Instances.phases(doc), "phase #{p} has spawns")
      end
    end
  end

  describe "Evil from the Ether" do
    test "from the first talk to the last: rooms appear as their phase begins, a gold medal for all bonus objectives" do
      Process.put(:pacify, true)
      # "Expedition: Evil from the Ether!", taken from Captain Weir, and Rage Logic's quest.
      hold(10_114)
      hold(6837)
      zone = efte_zone()
      conn = connection()
      player = enter_sturdy(zone, conn, wl(50_210))
      flush()

      assert eventually(fn -> event(zone, 781) end, 3_000)
      assert %{status: :active} = objective(zone, 781, 4895)
      # the medal objectives run from the start
      for id <- [4944, 4947, 4942], do: assert(%{status: :active} = objective(zone, 781, id))
      assert %{status: :inactive} = objective(zone, 781, 4908)

      # Talk to Captain Weir -> the airlock's gather ring appears (phase 1).
      advance(zone, 781, 4895)
      await_status(zone, 781, 4908, :active)
      assert eventually(fn -> count_of(zone, 71_003) == 1 end, 10_000)

      # Gather at the airlock: every member must be in the area.
      move(zone, player, wl(50_278))
      await_status(zone, 781, 4908, :succeeded)

      # Phase 2: the group is taken from the airlock into the Shade's Medical Bay (issue 1575).
      into = await_teleport(zone)
      assert_in_delta elem(into.position, 2), elem(wl(50_688), 2), 1.0

      # The decontamination bay (phase 2): refugees, corpses, the door control.
      assert eventually(fn -> count_of(zone, 71_283) == 1 end, 10_000)
      assert length(creatures_of(zone, 71_040, {0.0, 0.0, 0.0}, 100_000.0)) + length(creatures_of(zone, 71_042, {0.0, 0.0, 0.0}, 100_000.0)) == 9
      advance(zone, 781, 4937)
      assert eventually(fn -> count_of(zone, 71_322) == 3 end, 10_000), "the spare parts crates (phase 3)"
      advance(zone, 781, 4956, 3)
      await_status(zone, 781, 4957, :active)
      assert eventually(fn -> count_of(zone, 71_323) == 1 end, 10_000), "the repaired control (phase 4)"
      advance(zone, 781, 4957)

      # The medbay (5, 6), then Kondovich (7).
      assert eventually(fn -> count_of(zone, 71_371) == 1 end, 10_000)
      assert count_of(zone, 71_287) == 0
      advance(zone, 781, 4938)
      assert eventually(fn -> count_of(zone, 71_287) == 1 end, 10_000)
      advance(zone, 781, 4939)

      # The corridor of lasers (8); gather at the power plant; the plant (9).
      assert eventually(fn -> count_of(zone, 71_311) == 22 end, 10_000)
      move(zone, player, wl(50_631))
      await_status(zone, 781, 4940, :succeeded)
      assert eventually(fn -> count_of(zone, 71_374) == 1 end, 10_000)
      advance(zone, 781, 4941, 2)

      # The crew quarters: entering completes 4974 (by being there), the organism (10).
      await_status(zone, 781, 4974, :active)
      move(zone, player, wl(50_622))
      await_status(zone, 781, 4974, :succeeded)
      assert eventually(fn -> count_of(zone, 71_621) == 1 end, 10_000)
      advance(zone, 781, 4975)
      # (retail's order: the teleporter is restored first, then found, then the organisms come out of it)
      assert eventually(fn -> count_of(zone, 71_631) == 1 end, 10_000), "the teleport controls (phase 12)"
      advance(zone, 781, 4978)
      move(zone, player, wl(50_623))
      await_status(zone, 781, 4976, :succeeded)
      assert eventually(fn -> count_of(zone, 71_628) == 2 end, 10_000), "the waves (phase 14)"
      advance(zone, 781, 4977, 2)
      move(zone, player, wl(50_632))
      await_status(zone, 781, 4979, :succeeded)

      # Phase 16: the group is taken up to the upper deck.
      up = await_teleport(zone)
      assert_in_delta elem(up.position, 2), elem(wl(50_343), 2), 1.0
      move(zone, player, wl(50_348))
      await_status(zone, 781, 4920, :succeeded)

      # The bridge access hall, the bridge, the drive, Katja.
      assert eventually(fn -> count_of(zone, 71_132) == 1 end, 10_000)
      advance(zone, 781, 4921)
      await_status(zone, 781, 4922, :active)
      move(zone, player, wl(50_349))
      await_status(zone, 781, 4922, :succeeded)
      assert eventually(fn -> count_of(zone, 71_221) == 3 end, 10_000)
      advance(zone, 781, 4923, 3)
      assert eventually(fn -> count_of(zone, 71_228) == 1 end, 10_000)
      advance(zone, 781, 4924)
      assert eventually(fn -> count_of(zone, 71_037) == 1 end, 10_000), "Katja (phase 22)"
      advance(zone, 781, 4925)
      assert eventually(fn -> count_of(zone, 71_821) == 1 end, 10_000), "the drive schematics drop where Katja stood"
      advance(zone, 781, 5013)

      # The escape: standing at the teleporter completes 4927; the group goes back to Weir's ship.
      await_status(zone, 781, 4927, :active)
      move(zone, player, wl(50_343))
      await_status(zone, 781, 4927, :succeeded)
      back = await_teleport(zone)
      assert_in_delta elem(back.position, 0), elem(wl(50_210), 0), 1.0
      await_status(zone, 781, 4948, :active)

      # All the crew logs (the third medal), then the final talk.
      advance(zone, 781, 4947, 7)
      assert held(10_114).objectives == [0], "the expedition is not over before the final talk"
      advance(zone, 781, 4948)
      assert %{status: :success} = event(zone, 781)

      assert eventually(fn -> held(10_114).objectives == [1] end, 5_000),
             "10114 is not done: #{inspect(held(10_114))}"

      assert held(10_114).state == QuestLog.state(:achieved)
      assert held(6837).objectives == [0]
      assert %{4944 => :succeeded, 4942 => :succeeded, 4947 => :succeeded} = event(zone, 781).bonus
      assert event(zone, 781).medals == %{7_701 => 3}
      await_packet(:server_public_event_end)
    end

    test "missing the crew logs and getting hit on the bridge leaves a bronze medal" do
      zone = efte_zone()
      player = enter_sturdy(zone, connection(), wl(50_210))
      flush()
      assert eventually(fn -> event(zone, 781) end, 3_000)

      # The bridge phase arms the "don't get hit" medal; a death there loses it.
      :ok = map_trigger(zone, :on_signal, [:bridge, nil])
      :ok = map_trigger(zone, :on_unit_death, [%{type: :player, guid: player}, nil])
      await_status(zone, 781, 4942, :failed)

      assert :ok = activity(zone, {:stop, 781, :success})
      assert %{4942 => :failed, 4947 => :active} = event(zone, 781)[:bonus] || Map.get(hd(Map.values(activity(zone, :public_events).finished |> Map.new(&{&1.id, &1}))), :bonus)
    end

    test "an Etheric Burst that hits a player loses the don't-get-hit medal once the bridge has begun, and only then" do
      zone = efte_zone()
      player = enter_sturdy(zone, connection(), wl(50_210))
      flush()
      assert eventually(fn -> event(zone, 781) end, 3_000)
      caster = %{type: :creature, guid: 1}

      # Before the bridge the medal is not armed: a burst on a player (Katja's portals come after the bridge) does not fail it.
      :ok = map_trigger(zone, :on_creature_spell, [caster, 81_986, [player]])
      assert %{status: :active} = objective(zone, 781, 4942)

      :ok = map_trigger(zone, :on_signal, [:bridge, nil])

      # A burst that hits nobody (its telegraph was empty) and a veteran burst that hits nobody keep it.
      :ok = map_trigger(zone, :on_creature_spell, [caster, 81_986, []])
      :ok = map_trigger(zone, :on_creature_spell, [caster, 82_773, [9_999_999]])
      assert %{status: :active} = objective(zone, 781, 4942)

      # Another spell that hits a player does not fail it; the veteran burst on a player does.
      :ok = map_trigger(zone, :on_creature_spell, [caster, 12_345, [player]])
      assert %{status: :active} = objective(zone, 781, 4942)
      :ok = map_trigger(zone, :on_creature_spell, [caster, 82_773, [player]])
      await_status(zone, 781, 4942, :failed)
    end

    test "when the event finishes the map script reports the match as over" do
      zone = efte_zone()
      enter(zone, connection(), position: wl(50_210))
      assert eventually(fn -> event(zone, 781) end, 3_000)
      assert :ok = activity(zone, {:stop, 781, :success})
      assert_action(zone, {:match, :finish, :success})
    end
  end

  describe "Outpost M-13" do
    test "from Captain Milo to the shuttle: the airlock moves the group, the mine fills as objectives open" do
      zone = m13_zone()
      conn = connection()
      player = enter_sturdy(zone, conn, wl(16_970))
      flush()

      assert eventually(fn -> event(zone, 108) end, 3_000)
      assert %{status: :active} = objective(zone, 108, 1441)
      # The gold medal's timer (4702) and the shards (252: Scripts.OutpostM13Shards, not loaded here)
      # open with the cargo hold, not on the bridge.
      for id <- [4702, 252], do: assert(%{status: :inactive} = objective(zone, 108, id))
      # The Exit Panel (262, to the asteroid surface) stands in the ship from the start: a phase-0 spawn,
      # which the instance loads with the map (this test zone starts without them).
      m13 = BezgelorData.Instances.for_world(1319)
      assert [_] = Enum.filter(BezgelorWorld.Zone.InstanceHooks.spawn_defs(m13, :normal), &(&1.creature_id == 23_470))

      advance(zone, 108, 1441)
      await_status(zone, 108, 1442, :active)
      move(zone, player, wl(33_115))
      await_status(zone, 108, 1442, :succeeded)
      await_status(zone, 108, 4702, :active)

      # The cargo hold (phase 1): the shards on the floor; the marauders come in at the exits
      # (Scripts.OutpostM13Shards, not loaded here). Rorgh only after the twelfth kill (phase 7).
      assert eventually(fn -> count_of(zone, 23_451) == 17 end, 10_000)
      assert count_of(zone, 23_455) == 0
      advance(zone, 108, 253, 12)
      await_status(zone, 108, 254, :active)
      assert eventually(fn -> count_of(zone, 23_455) == 1 end, 10_000)
      advance(zone, 108, 254)
      await_status(zone, 108, 262, :active)

      # The Exit Panel: through the airlock to the outpost (phase 2).
      advance(zone, 108, 262)
      outpost = await_teleport(zone)
      # (set down where retail set the group down, not on Foreman Krause's marker 33042)
      assert_in_delta elem(outpost.position, 0), -121.55, 1.0
      assert_in_delta elem(outpost.position, 2), -158.35, 1.0
      assert eventually(fn -> count_of(zone, 29_468) == 1 end, 10_000)
      advance(zone, 108, 1440)
      advance(zone, 108, 656, 10)

      # Normal: no gathering and no raiders' camp outside the mine (veteran steps, done as they open).
      for id <- [4701, 4697, 4700], do: await_status(zone, 108, id, :succeeded)
      assert count_of(zone, 23_453) == 0, "the raiders' camp (phase 3) is veteran only"

      # Search the mine by standing in it; the hive (phase 4) and its queen (5).
      move(zone, player, wl(17_282))
      await_status(zone, 108, 1439, :succeeded)
      assert eventually(fn -> count_of(zone, 23_500) + count_of(zone, 23_514) + count_of(zone, 23_536) == 31 end, 10_000)
      advance(zone, 108, 256, 30)
      assert eventually(fn -> count_of(zone, 23_513) == 1 end, 10_000)
      advance(zone, 108, 257)

      # Back to Milo's shuttle: the blue ring beside it (measured in the client; the event's `centers`).
      move(zone, player, {-382.42, -500.52, 136.91})
      await_status(zone, 108, 5134, :succeeded)
      assert %{status: :success} = event(zone, 108)
      # both bonus objectives held: gold
      assert event(zone, 108).medals == %{7_701 => 3}
      assert_action(zone, {:match, :finish, :success})
    end

    test "veteran: the gathering outside the mine and the raiders' camp are steps of their own" do
      zone = m13_zone(1)
      conn = connection()
      player = enter_sturdy(zone, conn, wl(16_970))
      flush()

      assert eventually(fn -> event(zone, 108) end, 3_000)

      advance(zone, 108, 1441)
      # (1442 "go to the cargo hold" is done by being there)
      await_status(zone, 108, 1442, :active)
      move(zone, player, wl(33_115))

      for {id, n} <- [{253, 12}, {254, 1}, {262, 1}] do
        await_status(zone, 108, id, :active)
        advance(zone, 108, id, n)
      end

      _ = await_teleport(zone)
      await_status(zone, 108, 1440, :active)
      advance(zone, 108, 1440)
      advance(zone, 108, 656, 10)

      await_status(zone, 108, 4701, :active)
      move(zone, player, wl(49_538))
      await_status(zone, 108, 4701, :succeeded)
      await_status(zone, 108, 4697, :active)
      assert eventually(fn -> count_of(zone, 23_453) >= 8 end, 10_000)
      advance(zone, 108, 4697, 8)
      advance(zone, 108, 4700)
      await_status(zone, 108, 1439, :active)
    end
  end
end
