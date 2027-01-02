defmodule BezgelorWorld.Quest.SupplyDropTest do
  @moduledoc """
  "Supply Drop" (Crimson Badlands dailies 7443, Exile, and 7442, Dominion): lighting one of two flares brings a ship, its
  crates and the wave defence of that drop zone (`BezgelorData.QuestHoldouts`), in the west one with thieves
  (`BezgelorWorld.Scripts.PathHoldout.Thieves`); then the pile of rations is collected.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}

  alias BezgelorProtocol.Packets.World.{
    ServerPathSoldierTowerDefenseUnitRemove,
    ServerPathSoldierTowerDefenseUnitUpdate
  }

  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.SupplyDrop
  alias BezgelorWorld.Zone.{CreatureCombat, Instance, VisibilityGates}

  @moduletag timeout: 240_000

  @world 2997
  @west {-22_140.934, -991.0, -28_025.637}
  @east {-22_003.797, -994.001, -27_950.812}
  @west_pile {-22_134.62, -991.27, -28_020.47}
  @west_flare 36_985
  @east_flare 36_412
  @crate 37_015
  @east_crate 36_403
  @pile 36_533
  @rations 56_650
  @ship 36_552
  @raider 36_399
  @junker 36_400
  @scavenger 36_401
  @meatfiend 36_402
  @dregs [@raider, @junker, @scavenger, @meatfiend]
  @stolen 40_060
  @accepted 1
  @achieved 2

  # quest, faction, race, the giver, his words at each flare, the holdouts
  @exile %{
    quest: 7443,
    faction: 167,
    race: 1,
    giver: 36_498,
    west: 13_820,
    east: 13_816,
    calls: %{west: 341_850, east: 331_975}
  }
  @dominion %{
    quest: 7442,
    faction: 166,
    race: 5,
    giver: 36_494,
    west: 13_818,
    east: 13_819,
    calls: %{west: 341_851, east: 331_974}
  }

  setup do
    id = 98_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 890_000 + System.unique_integer([:positive]),
        scripts:
          for({module, args} <- Registry.lookup(:map, @world), do: {:map, :all, module, args})
      )

    {:ok, id: id, zone: zone}
  end

  defp on_quest(id, quest, objectives, state \\ @accepted),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp enter_at(zone, id, side, at) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 50, faction_id: side.faction, race: side.race],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
  defp near({x, y, z}, dx, dz), do: {x + dx, y, z + dz}
  defp distance({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)
  defp quest(id, quest), do: Enum.find(MemoryStore.load(id), &(&1.id == quest))
  defp objectives(id, quest), do: quest(id, quest).objectives

  defp living(zone, creature, at),
    do: for(c <- creatures_of(zone, creature, at, 80.0), c.entity.health > 0, do: c)

  defp kinds(zone, at), do: for(d <- @dregs, _ <- living(zone, d, at), do: d)
  defp crates(zone, at), do: for(c <- creatures_of(zone, @crate, at, 80.0), do: c.entity.position)

  defp light(zone, guid, flare, at) do
    [unit] = creatures_of(zone, flare, at, 1.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  defp kill(zone, guid, creatures, at),
    do:
      for(
        c <- creatures,
        u <- living(zone, c, at),
        do: damage(zone, u.entity.guid, guid, 10_000_000)
      )

  # Did a script do it (a spawn: of that creature)?
  defp said?(zone, {:spawn, creature}),
    do: Enum.any?(actions(zone), &match?({_, {:spawn, ^creature, _, _}}, &1))

  defp said?(zone, action), do: Enum.any?(actions(zone), &(elem(&1, 1) == action))

  defp snare(zone, unit, share) do
    aura = %{snare: share, spell4_id: 0, expires_at: nil}

    :sys.replace_state(pid(zone), fn state ->
      put_in(state.zone_creatures.creatures[unit][:auras], %{snare: aura})
    end)
  end

  defp carries?(zone, at),
    do:
      Enum.any?(
        living(zone, @scavenger, at),
        &(length(crates(zone, at)) < 3 and &1.script_flags[:never_fights])
      )

  describe "the drop zones" do
    test "a flare each, and nothing else before it is lit", %{zone: zone} do
      assert [_] = creatures_of(zone, @west_flare, @west, 0.1)
      assert [_] = creatures_of(zone, @east_flare, @east, 0.1)
      assert creatures_of(zone, @east_flare, @west, 20.0) == []

      # (what stands there for who has won: the pile and the quest's laborer)
      later = [@pile, @rations, 56_728, 56_729, 56_730, 56_732]

      for {at, flare} <- [{@west, @west_flare}, {@east, @east_flare}],
          c <- Instance.creatures_in_range(zone, at, 17.0, true),
          abs(elem(c.entity.position, 1) - elem(at, 1)) < 20.0 do
        assert c.entity.creature_id in [flare | later],
               inspect({c.entity.creature_id, c.entity.position})
      end

      for creature <- @dregs ++ [@crate, @east_crate],
          at <- [@west, @east],
          do: assert(creatures_of(zone, creature, at, 100.0) == [])
    end

    test "the pile and the laborer come with the victory", %{zone: zone} do
      for at <- [@west_pile, {-21_996.08, -993.59, -27_947.25}] do
        assert [_] = creatures_of(zone, @pile, at, 3.0)
        assert length(creatures_of(zone, @rations, at, 3.0)) == 6
      end

      for {creature, gate} <- [
            {@pile, 26_368},
            {@rations, 26_368},
            {56_728, 26_366},
            {56_729, 26_366},
            {56_730, 26_367},
            {56_732, 26_367}
          ],
          do: assert(VisibilityGates.gate(creature) == gate)
    end

    test "each laborer has lines of his own", %{zone: zone} do
      for {_quest, laborers} <- SupplyDrop.lines(),
          {_creature, lines} <- laborers,
          line <- lines do
        assert {:ok, text} = BezgelorData.get_text(line)
        assert text =~ "$(self.visual=30568)"
      end

      # (and kneels: the StandState of an emote, with "Emote_UseKneeling_Loop")
      for creature <- [56_728, 56_729, 56_730, 56_732] do
        assert [%{held_stand: {7, 42}}] = creatures_of(zone, creature, @west, 200.0)
      end
    end
  end

  describe "the holdouts" do
    test "the western one is the thieves', as recorded" do
      h = QuestHoldouts.get(@exile.west)

      assert %{
               event: 388,
               type: 7,
               start: {:use, @west_flare},
               start_after_ms: 6_000,
               clear_pause_ms: 0,
               look: %{idle: 4, running: 3}
             } = h

      assert %{initial_spawn_time: 5_000, max_time_between_waves: 20_000, max_event_time: 120_000} =
               h

      assert Holdout.thieves?(h)

      assert %{creature_id: @crate, thieves: [@scavenger], carry: @stolen, places: [_, _, _]} =
               h.items

      assert for(w <- 0..2, do: Enum.sort(Holdout.wave_creatures(h, w))) == [
               [@raider, @scavenger],
               [@junker, @junker, @scavenger],
               [@raider, @scavenger]
             ]

      assert for(w <- 1..3, do: Holdout.wave_number(h, w)) == [0, 1, 2]
      for %{at: at} <- h.items.places, do: assert(distance(at, @west) < 4.0)
    end

    test "the eastern one is a defence of the crates" do
      h = QuestHoldouts.get(@exile.east)

      assert %{
               event: 374,
               type: 1,
               start: {:use, @east_flare},
               defend: [@east_crate, @east_crate, @east_crate]
             } = h

      assert Holdout.wave_count(h) == 4
      assert Enum.map(1..4, &Holdout.wave_number(h, &1)) == [0, 1, 2, 3]
      assert Holdout.defend?(h) and not Holdout.thieves?(h)
    end

    test "every other holdout of the thieves' kinds keeps its waves until its items are known" do
      for {_id, h} <- Enum.map(QuestHoldouts.all(), &{&1.objective_id, &1}),
          h.type in [7, 8],
          do: assert(Holdout.thieves?(h))

      soldier =
        for m <- Store.list(:path_missions),
            {:ok, plan} <- [plan(m)],
            plan.type in [7, 8],
            do: {m.id, Holdout.thieves?(plan)}

      # (the Soldiers' whose crates and points are known, `mission_rules_test.exs`)
      assert Enum.sort(for {mission, true} <- soldier, do: mission) == [1743, 2079]
      assert length(soldier) > 2
    end
  end

  defp plan(%{pathTypeEnum: 0} = mission) do
    case BezgelorData.Paths.holdout(mission.id) do
      %{type: _} = plan -> {:ok, plan}
      _ -> :error
    end
  rescue
    _ -> :error
  end

  defp plan(_mission), do: :error

  test "standing at a marker does no step", %{
    id: id,
    zone: zone
  } do
    on_quest(id, 7443, [0, 0, 0, 0, 0, 0])
    _guid = enter_at(zone, id, @exile, near(@west, 2.0, 2.0))
    Process.sleep(3_000)
    assert objectives(id, 7443) == [0, 0, 0, 0, 0, 0]
  end

  test "the west: the call, the ship, the crates, the thieves, the victory and the rations", %{
    id: id,
    zone: zone
  } do
    zone_pid = pid(zone)
    on_quest(id, 7443, [0, 0, 0, 0, 0, 0])
    guid = enter_at(zone, id, @exile, near(@west, 2.0, 3.0))

    light(zone, guid, @west_flare, @west)
    assert eventually(fn -> objectives(id, 7443) == [0, 0, 0, 1, 0, 0] end, 5_000)
    assert eventually(fn -> creatures_of(zone, @ship, @west, 500.0) != [] end, 1_000)
    call = {:talking_head, [guid], {:text, @exile.calls.west, @exile.giver}}
    assert eventually(fn -> said?(zone, call) end, 1_000)

    assert eventually(fn -> length(crates(zone, @west)) == 3 end, 8_000)
    assert Enum.all?(creatures_of(zone, @crate, @west), & &1.spawn_def.birth)
    spawned = for {_script, {:spawn, creature, _at, _opts}} <- actions(zone), do: creature
    assert Enum.find_index(spawned, &(&1 == @ship)) < Enum.find_index(spawned, &(&1 == @crate))

    # wave 1: he has a crate, and dies with it
    assert eventually(fn -> living(zone, @scavenger, @west) != [] end, 10_000)
    collect_packets(0)
    standing = for c <- creatures_of(zone, @crate, @west), do: c.entity.guid
    assert eventually(fn -> carries?(zone, @west) end, 15_000)
    assert length(crates(zone, @west)) == 2
    [%{entity: %{guid: thief}}] = living(zone, @scavenger, @west)
    [taken] = standing -- for c <- creatures_of(zone, @crate, @west), do: c.entity.guid
    kill(zone, guid, [@scavenger], @west)
    assert eventually(fn -> length(crates(zone, @west)) == 3 end, 2_000)

    [new] = for(c <- creatures_of(zone, @crate, @west), do: c.entity.guid) -- standing

    # The window is told unit by unit: the crate is no more in its place (1), the thief has one (2), he has it no more,
    # and there is the one he dropped.
    told? = fn ->
      window =
        for {_script, {:packet, ^guid, %name{unit_id: unit, value: value} = packet}} <-
              actions(zone),
            do: {name, unit, value, Map.get(packet, :max_health)}

      window == [
        {ServerPathSoldierTowerDefenseUnitRemove, taken, 1, nil},
        {ServerPathSoldierTowerDefenseUnitUpdate, thief, 2, 3.0},
        {ServerPathSoldierTowerDefenseUnitRemove, thief, 2, nil},
        {ServerPathSoldierTowerDefenseUnitUpdate, new, 1, 3.0}
      ]
    end

    assert eventually(told?, 2_000), inspect(actions(zone), limit: :infinity)

    # (a status would write "Holdout starting!" over it; each packet comes here once the client's parser has seen it)
    sent =
      for({opcode, _} <- collect_packets_for(3_000), do: opcode)
      |> Enum.drop_while(&(&1 != :server_path_soldier_tower_defense_unit_remove))

    assert :server_path_soldier_tower_defense_unit_update in sent
    refute :server_path_soldier_holdout_status in sent

    places = for %{at: at} <- QuestHoldouts.get(@exile.west).items.places, do: at

    [dropped] =
      for at <- crates(zone, @west), Enum.all?(places, &(distance(&1, at) > 0.05)), do: at

    # (where his body lies)
    [body] = for c <- creatures_of(zone, @scavenger, @west), c.entity.guid == thief, do: c
    assert distance(dropped, body.entity.position) < 1.0
    [lying] = for c <- creatures_of(zone, @crate, @west), c.entity.position == dropped, do: c
    # (on the ground: the client sets it down where the terrain is)
    refute lying.spawn_def[:keep_height]

    # the others come at the player
    assert eventually(fn -> kinds(zone, @west) == [@raider] end, 10_000)

    assert eventually(
             fn -> match?([%{ai: %{state: :combat}}], living(zone, @raider, @west)) end,
             5_000
           )

    kill(zone, guid, @dregs, @west)

    # wave 2, at once but for its people: the thief goes for the one that was dropped
    assert eventually(fn -> kinds(zone, @west) == [@junker, @junker, @scavenger] end, 8_000)
    assert eventually(fn -> carries?(zone, @west) end, 10_000)
    refute dropped in crates(zone, @west)
    kill(zone, guid, @dregs, @west)
    assert eventually(fn -> length(crates(zone, @west)) == 3 end, 2_000)

    assert eventually(fn -> kinds(zone, @west) == [@raider, @scavenger] end, 8_000)
    kill(zone, guid, @dregs, @west)

    # won: every step but the collecting
    assert eventually(fn -> objectives(id, 7443) == [1, 0, 1, 1, 1, 1] end, 5_000)
    assert eventually(fn -> crates(zone, @west) == [] end, 2_000)

    [pile] = creatures_of(zone, @pile, @west_pile, 3.0)
    Instance.activate_unit(zone, guid, pile.entity.guid)
    assert eventually(fn -> quest(id, 7443).state == @achieved end, 6_000)

    # the laborer of this pile kneels, and says one of his lines
    lines = SupplyDrop.lines()[7443][56_732]
    [laborer] = creatures_of(zone, 56_732, @west_pile, 5.0)

    assert eventually(
             fn -> Enum.any?(lines, &said?(zone, {:say, laborer.entity.guid, {:line, &1}})) end,
             2_000
           )

    assert pid(zone) == zone_pid
  end

  test "a thief killed on his way keeps no crate from the next, and a Snare slows one", %{
    id: id,
    zone: zone
  } do
    on_quest(id, 7443, [0, 0, 0, 0, 0, 0])
    guid = enter_at(zone, id, @exile, near(@west, 2.0, 3.0))
    light(zone, guid, @west_flare, @west)

    # the first drops his, the second is killed before he has it, the third takes it
    assert eventually(fn -> carries?(zone, @west) end, 25_000)
    before = crates(zone, @west)
    kill(zone, guid, [@scavenger], @west)
    assert eventually(fn -> length(crates(zone, @west)) == 3 end, 2_000)
    [dropped] = crates(zone, @west) -- before
    assert eventually(fn -> kill(zone, guid, [@raider], @west) != [] end, 10_000)

    assert eventually(fn -> living(zone, @scavenger, @west) != [] end, 10_000)
    Process.sleep(600)
    assert length(crates(zone, @west)) == 3
    kill(zone, guid, @dregs, @west)

    assert eventually(fn -> living(zone, @scavenger, @west) != [] end, 10_000)
    [%{entity: %{guid: thief}} = runner] = living(zone, @scavenger, @west)
    own = CreatureCombat.running_pace(runner, System.monotonic_time(:millisecond))
    paces = fn -> for {_script, {:move_to, ^thief, _to, pace}} <- actions(zone), do: pace end

    # (under way at his own pace, then at half of it, before he has a crate)
    assert eventually(fn -> paces.() == [own] end, 1_000)
    snare(zone, thief, 0.5)
    assert eventually(fn -> paces.() == [own, own / 2] end, 1_500)
    assert length(crates(zone, @west)) == 3

    assert eventually(fn -> carries?(zone, @west) end, 15_000)
    refute dropped in crates(zone, @west)
  end

  # (the recording: "runs east with it"; the spell that puts the crate over his head, 40060, has no row for his speed)
  test "a thief runs out with a crate as fast as he ran in", %{id: id, zone: zone} do
    for h <- [@exile.west, @dominion.west],
        do: refute(Map.get(QuestHoldouts.get(h).items, :walks, false))

    on_quest(id, 7443, [0, 0, 0, 0, 0, 0])
    guid = enter_at(zone, id, @exile, near(@west, 2.0, 3.0))
    light(zone, guid, @west_flare, @west)

    assert eventually(fn -> living(zone, @scavenger, @west) != [] end, 25_000)
    [%{entity: %{guid: thief}} = runner] = living(zone, @scavenger, @west)
    own = CreatureCombat.running_pace(runner, System.monotonic_time(:millisecond))
    exit = QuestHoldouts.get(@exile.west).items.exit
    ways = fn -> for {_script, {:move_to, ^thief, to, pace}} <- actions(zone), do: {to, pace} end
    # (each order by itself: the script's log keeps only the last of its actions)
    assert [{crate, ^own}] = eventually(fn -> if ways.() != [], do: ways.() end, 2_000)
    assert crate in for(place <- QuestHoldouts.get(@exile.west).items.places, do: place.at)

    assert [^own] =
             eventually(
               fn -> with [] <- for({^exit, pace} <- ways.(), do: pace), do: nil end,
               15_000
             )
  end

  test "a crate carried off is gone, and with the last one the holdout is lost", %{
    id: id,
    zone: zone
  } do
    zone_pid = pid(zone)
    on_quest(id, 7443, [0, 0, 0, 0, 0, 0])
    guid = enter_at(zone, id, @exile, near(@west, 2.0, 3.0))
    light(zone, guid, @west_flare, @west)
    assert eventually(fn -> length(crates(zone, @west)) == 3 end, 10_000)

    # (the next wave comes at once: only the thieves are left alone)
    for left <- [2, 1, 0] do
      assert eventually(
               fn ->
                 kill(zone, guid, [@raider, @junker], @west)
                 crates(zone, @west) |> length() == left
               end,
               25_000
             )
    end

    assert eventually(fn -> kinds(zone, @west) == [] end, 10_000)
    assert objectives(id, 7443) == [0, 0, 0, 1, 0, 0]

    # it opens again by itself, with the ship
    assert creatures_of(zone, @ship, @west, 500.0) == []
    assert eventually(fn -> creatures_of(zone, @ship, @west, 500.0) != [] end, 14_000)
    assert crates(zone, @west) == []
    assert pid(zone) == zone_pid
  end

  describe "the Dominion's twin" do
    test "has the same units, places and waves, and its own giver's words" do
      for {exile, dominion} <- [{@exile.west, @dominion.west}, {@exile.east, @dominion.east}] do
        [e, d] = for id <- [exile, dominion], do: QuestHoldouts.get(id)
        own = [:objective_id, :step_id, :quest_id, :name, :lines, :also_does, :provenance, :basis]
        assert Map.drop(e, own) == Map.drop(d, own)
        assert d.quest_id == @dominion.quest
      end

      for side <- [@exile, @dominion], at <- [:west, :east] do
        assert [%{on: :used, talking_head: true} = call] = QuestHoldouts.get(side[at]).lines
        assert {call.creature_id, call.text_id} == {side.giver, side.calls[at]}
      end
    end

    test "is won for a Dominion player", %{id: id, zone: zone} do
      on_quest(id, 7442, [0, 0, 0, 0, 0, 0])
      guid = enter_at(zone, id, @dominion, near(@west, 2.0, 3.0))
      light(zone, guid, @west_flare, @west)
      assert eventually(fn -> objectives(id, 7442) == [0, 0, 0, 1, 0, 0] end, 5_000)

      assert eventually(
               fn ->
                 kill(zone, guid, @dregs, @west)
                 objectives(id, 7442) == [1, 0, 1, 1, 1, 1]
               end,
               60_000
             )

      [pile] = creatures_of(zone, @pile, @west_pile, 3.0)
      Instance.activate_unit(zone, guid, pile.entity.guid)
      assert eventually(fn -> quest(id, 7442).state == @achieved end, 6_000)
    end
  end

  test "the east: four waves at the crates, and the same steps", %{id: id, zone: zone} do
    on_quest(id, 7443, [0, 0, 0, 0, 0, 0])
    guid = enter_at(zone, id, @exile, near(@east, 2.0, 3.0))
    light(zone, guid, @east_flare, @east)
    assert eventually(fn -> objectives(id, 7443) == [0, 0, 1, 0, 0, 0] end, 5_000)
    assert eventually(fn -> length(living(zone, @east_crate, @east)) == 3 end, 8_000)

    assert eventually(
             fn ->
               kill(zone, guid, @dregs, @east)
               objectives(id, 7443) == [1, 0, 1, 1, 1, 1]
             end,
             60_000
           )

    waves = for {:server_path_soldier_hold_out_next_wave, _} <- collect_packets(1_500), do: :wave
    assert length(waves) == 4
  end
end
