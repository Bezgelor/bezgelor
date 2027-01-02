defmodule BezgelorWorld.DesignedSpawnsTest do
  @moduledoc """
  Designed spawns for quest creatures the world data lacks (#102), from
  `apps/bezgelor_data/priv/data/designed_spawns.json`
  (`tools/designed_spawns/generate.py`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{ClientActivation, Communicator, Info, QuestLog, Relations}
  alias BezgelorWorld.Sweep.Scope
  alias BezgelorWorld.Zone.Creatures

  @poxbrew_cage_props [6_545_530_479_236, 6_549_825_446_532, 6_554_120_413_828]

  test "Northern Wilds gets Scientist Lusk (12484), Bartol Sunward (12737) and the Signal Flares" do
    ids = DesignedSpawns.creature_ids(426)
    for id <- [12_484, 12_737, 12_521, 13_150, 13_151], do: assert(id in ids, "creature #{id}")
  end

  test "Firewalker SOS keeps the Captain beside the Deradune campfire" do
    assert [%{quest_id: 6037, position: [x, y, z]}] =
             Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == 33_776))

    # Campfire prop 307162 is only 0.38 m from the first objective marker (WorldLocation2 20330).
    from_fire = :math.sqrt((x + 4424.771) ** 2 + (z + 605.16) ** 2)
    assert from_fire > 4.0
    assert from_fire < 7.0
    assert_in_delta y, -967.75, 0.2
  end

  test "Electrical Disturbance's second Surge Beacon Placement stands on its overlook (#2562)" do
    # Jabbithole's users saw the first placement (36371) at both overlooks, so the second one (36373, the only
    # unit objective 13569 counts) stood nowhere and the beacon could not be placed. The shared sightings (#2686) place
    # it now; whoever places it, the world has exactly one.
    {:ok, defs, _designed} = Creatures.world_spawn_defs(2997)
    assert [beacon] = for(s <- defs, s.creature_id == 36_373, do: s)
    [x, _y, z] = beacon.position
    # objective 13569's marker, WorldLocation2 28609
    assert :math.sqrt(:math.pow(x - -22_446.363, 2) + :math.pow(z - -28_440.229, 2)) < 12.0
  end

  test "Freedom at Snowshadow's energy cages stand where the cages are (#2597)" do
    # The capture has one cage unit (20427) at (5886.0, -163.3); the other two stood 3 m round a direction marker, away
    # from the cages the players see. Jabbithole's users saw the cage at (5899, -144) and (5950, -175), where
    # the client's map has a cage prop each; the units stand on the props' origins, as the captured one does.
    cages =
      for s <- DesignedSpawns.for_world(51),
          s.creature_id == 20_427,
          do: {Enum.at(s.position, 0), Enum.at(s.position, 2)}

    assert Enum.sort(cages) == [{5899.805, -144.358}, {5950.71, -175.349}]
  end

  test "each of Freedom at Snowshadow's three cages takes its prop's place and holds a prisoner (#3996)" do
    # The captured cage is bound to the cage of the client's map it stands on (prop 970429). The two designed ones were
    # not, so the map's own cage stood there as well; and nobody was in them.
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    cages = for s <- defs, s.creature_id == 20_427, do: s
    prisoners = for s <- defs, s.creature_id == 20_426, do: s

    assert cages |> Enum.map(& &1[:active_prop_id]) |> Enum.sort() == [970_429, 970_431, 970_432]
    assert cages |> Enum.map(&hd(&1.rotation)) |> Enum.uniq() == [-3.141593]
    assert length(prisoners) == 3

    # In every cage at the captured prisoner's place in it, on the cage's floor.
    [captured] = Enum.filter(cages, &(&1[:active_prop_id] == 970_429))
    [first] = Enum.filter(prisoners, &(distance(&1.position, captured.position) < 1.0))
    place = offset(captured, first)

    for cage <- cages do
      assert [prisoner] = Enum.filter(prisoners, &(distance(&1.position, cage.position) < 1.0))
      assert distance(offset(cage, prisoner), place) < 0.01
      assert prisoner.rotation == first.rotation
    end

    # The three cages count for one checklist: each has a bit of its own.
    assert cages |> Enum.map(& &1.quest_checklist_idx) |> Enum.sort() == [0, 1, 2]
  end

  defp offset(%{position: a}, %{position: b}), do: Enum.zip_with(b, a, &-/2)

  test "Sim Core: Bay of Betrayal (9956) has an interface on each marker of its step 18994, facing the hall" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(2979)
    interfaces = for s <- defs, s.creature_id == 70_221, do: s
    assert length(interfaces) == 4

    # WorldLocation2 49779 to 49782, radius 1; the hall's middle is at (172.7, 121.5).
    for {mx, mz} <- [{146.09, 128.5}, {156.23, 114.57}, {189.21, 114.58}, {199.28, 128.6}] do
      near =
        for %{position: [x, _y, z]} = s <- interfaces,
            :math.sqrt((x - mx) ** 2 + (z - mz) ** 2) < 1.0,
            do: s

      assert length(near) == 1, "marker #{mx}, #{mz}"
      [%{position: [x, _y, z], rotation: [yaw | _]}] = near
      {dx, dz} = {172.7 - x, 121.5 - z}
      ahead = -:math.sin(yaw) * dx - :math.cos(yaw) * dz
      assert ahead / :math.sqrt(dx * dx + dz * dz) > 0.8, "marker #{mx}, #{mz} faces #{yaw}"
    end
  end

  # Units near a row with a facing that keep 0 ({world, creature}): Preceptor Alpha (5843) stands on his receiver
  # location 42622, which has no facing; row 19359, 3 cm beside it, has one, and nothing says that it is his. The one
  # captured unit between two such rows (23620) stands on the unset one too and faces 0.
  @faces_0_on_purpose [{22, 26_070}]

  test "a designed unit on a WorldLocation2 row faces as the row does, unless it has a facing of its own" do
    turned =
      for row <- Store.list(:world_locations),
          yaw = 2 * :math.atan2(row.facing1, row.facing3),
          abs(:math.atan2(:math.sin(yaw), :math.cos(yaw))) > 0.02,
          reduce: %{} do
        acc ->
          key = {row[:worldId], round(row.position0), round(row.position2)}
          Map.update(acc, key, [{row, yaw}], &[{row, yaw} | &1])
      end

    spawns =
      :code.priv_dir(:bezgelor_data)
      |> Path.join("data/designed_spawns.json")
      |> File.read!()
      |> Jason.decode!()
      |> Map.fetch!("spawns")

    on_turned_row =
      for %{"position" => [x, y, z]} = s <- spawns,
          rows =
            for(
              dx <- -1..1,
              dz <- -1..1,
              {row, yaw} <- Map.get(turned, {s["world_id"], round(x) + dx, round(z) + dz}, []),
              :math.sqrt(
                (row.position0 - x) ** 2 + (row.position1 - y) ** 2 + (row.position2 - z) ** 2
              ) <= 0.15,
              do: yaw
            ),
          rows != [],
          do: {s, rows}

    assert length(on_turned_row) > 250

    keeping_0 =
      for {%{"rotation" => [0.0 | _]} = s, _rows} <- on_turned_row,
          {:ok, c} = Store.get_creature_full(s["creature_id"]),
          not String.contains?(String.downcase(c[:description] || ""), "datacube"),
          do: {s["world_id"], s["creature_id"]}

    assert Enum.sort(keeping_0) == @faces_0_on_purpose

    as_the_row =
      Enum.count(on_turned_row, fn {%{"rotation" => [yaw | _]}, rows} ->
        Enum.any?(rows, &(:math.cos(yaw - &1) > 0.999))
      end)

    assert as_the_row > 0.8 * length(on_turned_row)
  end

  test "The Journey Ahead (8791, 8792): each camp has its own three pieces of Expedition Gear" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(1421)

    # The steps' markers, WorldLocation2 37707 and 37706
    for {units, {mx, mz}} <- [
          {54_513..54_515, {2937.1, -1111.8}},
          {54_517..54_519, {2896.1, -2055.4}}
        ],
        unit <- units do
      places = for s <- defs, s.creature_id == unit, do: s.position
      assert length(places) == 1, "#{unit}"
      [[x, _y, z]] = places
      assert :math.sqrt((x - mx) ** 2 + (z - mz) ** 2) < 8.7, "#{unit}"
    end
  end

  test "every designed spawn says where its position comes from and names a real creature" do
    # 1658 (Northern Wastes), 2997 (Crimson Badlands) and 3335 (Arcterra) have no captured spawns: their
    # designed units are the derived ways back of the one-way ships, each at its ship's arrival marker
    # (designed_scenery.json, tools/transport_returns), in the last two the level 50 quest units written by hand
    # (quest/level_50_quest_units_test.exs), and in Arcterra the units of three challenges
    # (quest/arcterra_challenge_units_test.exs). Farside (1421) has the Jabbithole sightings, and the
    # quest units they lack (#309). Star-Comm Basin (2979) has its Jabbithole sightings too (PR #2145), so its quests get
    # the units they lack. The Wurm Tunnels (3158-3170, 3187, 3457) stand on their escape ropes and nodes
    # (wurm_tunnels.json) and the Omni-Plasm Laboratories (3262, 3284, 3300-3302) on their relic nodes (relic_labs.json).
    # Palaver Point (3519) has the two ways back the capture lacks (designed_scenery.json).
    for {world, spawns} <- DesignedSpawns.all(), s <- spawns do
      assert world in [
               426,
               51,
               990,
               1387,
               870,
               22,
               1061,
               1421,
               1537,
               1634,
               1658,
               2979,
               2997,
               3158,
               3159,
               3160,
               3161,
               3162,
               3163,
               3164,
               3165,
               3166,
               3167,
               3168,
               3169,
               3170,
               3187,
               3262,
               3284,
               3300,
               3301,
               3302,
               3335,
               3457,
               3460,
               3519
             ]

      assert is_binary(s.label) and s.label != ""
      assert {:ok, creature} = BezgelorData.get_creature(s.creature_id)
      assert [_, _, _] = s.position

      display_group = Map.get(creature, :display_group_id, 0)

      assert s.display_info > 0 or Store.display_info_for_group(display_group) > 0,
             "creature #{s.creature_id} has no display info"

      assert s.designed
    end
  end

  # A unit sent with a display that its Creature2DisplayInfo lacks makes the client stop its game for an error report.
  # The packets send such a unit without a display (`Store.display_info_or_none/1`), so it is found here.
  test "every unit the open worlds spawn has a display the client has" do
    missing =
      for %{world_id: world} <- Store.get_all_spawn_zones(),
          {:ok, defs, _designed} <- [Creatures.world_spawn_defs(world)],
          s <- defs,
          display = s[:display_info] || 0,
          display > 0 and not Store.display_info?(display),
          do: {world, s.creature_id, display, s.position}

    assert missing == [],
           "{world, creature, display, position} without a Creature2DisplayInfo row: #{inspect(missing)}"
  end

  test "the Damaged Skywatch Battlebot (2368) southeast of Thermock Hold is drawn as an Exile Battlebot" do
    assert [battlebot] = for(s <- DesignedSpawns.for_world(51), s.creature_id == 2368, do: s)
    {:ok, exile_battlebot} = BezgelorData.get_creature(25_839)

    assert battlebot.display_info ==
             Store.display_info_for_group(exile_battlebot.display_group_id)
  end

  test "designed units keep a metre from other units except for intended scenery pairs" do
    # Check different creature IDs as well as duplicates. The Poxbrew prisoners are
    # deliberately inside their captured cage props, which remain separate cure targets;
    # Exo-Lab 14's XAS Scientists stand inside their designed Eldan Cages, the Exile Prisoners of Snowshadow in theirs.
    offenders =
      for zone <- Store.get_all_spawn_zones(),
          world = zone.world_id,
          {:ok, defs, _designed} <- [Creatures.world_spawn_defs(world)],
          {a, b} <- overlaps_within(defs, 1.0),
          Map.get(a, :designed, false) or Map.get(b, :designed, false),
          not poxbrew_cage_pair?(world, a, b),
          not exo_lab_cage_pair?(world, a, b),
          not snowshadow_cage_pair?(world, a, b),
          not exo_lab_hologram_pair?(world, a, b),
          not blackheart_hut_pair?(world, a, b),
          not felis_pair?(world, a, b),
          not burgaska_load_pair?(world, a, b) do
        {world, a.creature_id, Map.get(a, :designed, false), b.creature_id,
         Map.get(b, :designed, false), Float.round(distance(a.position, b.position), 3)}
      end

    assert offenders == [],
           "designed spawns within a metre of another unit: #{inspect(offenders, limit: 20)}"
  end

  defp poxbrew_cage_pair?(
         22,
         %{creature_id: 13_276, active_prop_id: prop_id, position: position} = cage,
         %{creature_id: 13_284, designed: true, quest_id: 5618, position: position} = prisoner
       )
       when prop_id in @poxbrew_cage_props do
    cage[:designed] != true and prisoner[:active_prop_id] in [nil, 0]
  end

  defp poxbrew_cage_pair?(
         world,
         %{creature_id: 13_284} = prisoner,
         %{creature_id: 13_276} = cage
       ),
       do: poxbrew_cage_pair?(world, cage, prisoner)

  defp poxbrew_cage_pair?(_world, _a, _b), do: false

  # Exo-Lab 14's XAS Scientists stand inside their Eldan Cages (Caged Science, 5261): both designed,
  # one place.
  @exo_lab_cage 23_556
  @exo_lab_scientists [23_437, 23_438, 23_439]

  defp exo_lab_cage_pair?(51, %{creature_id: @exo_lab_cage, position: p}, %{
         creature_id: s,
         position: p
       })
       when s in @exo_lab_scientists,
       do: true

  defp exo_lab_cage_pair?(51, %{creature_id: s} = scientist, %{creature_id: @exo_lab_cage} = cage)
       when s in @exo_lab_scientists,
       do: exo_lab_cage_pair?(51, cage, scientist)

  defp exo_lab_cage_pair?(_world, _a, _b), do: false

  # Freedom at Snowshadow (5315): an Exile Prisoner in each Snowshadow Energy Cage.
  defp snowshadow_cage_pair?(world, a, b), do: world == 51 and Enum.sort([a.creature_id, b.creature_id]) == [20_426, 20_427]

  # Exo-Lab 14's Caretakers come in quest-state copies at one place (Last One In, 4853, handed in or not): the green
  # Caretaker 18409 where the red Security Avatar 23836 stands, and over each console's hologram base (23580, 23581)
  # the red small hologram (23582, 23583) and its green copy (23584, 23585). Their gates exclude each other.
  @exo_lab_holograms [
    MapSet.new([18_409, 23_836]),
    MapSet.new([23_580, 23_582, 23_584]),
    MapSet.new([23_581, 23_583, 23_585])
  ]

  defp exo_lab_hologram_pair?(51, %{creature_id: a}, %{creature_id: b}),
    do:
      a != b and
        Enum.any?(@exo_lab_holograms, &(MapSet.member?(&1, a) and MapSet.member?(&1, b)))

  defp exo_lab_hologram_pair?(_world, _a, _b), do: false

  # Felis Gladedancer (46605) gives "In Memory" (8813) where her ghost (46666) takes it in: opposite visibility
  # prerequisites, so a player sees one of them (units_at_sightings_test.exs).
  @felis [46_605, 46_666]

  defp felis_pair?(51, %{creature_id: a}, %{creature_id: b}), do: Enum.sort([a, b]) == @felis
  defp felis_pair?(_world, _a, _b), do: false

  # Detonator Duplicates (6346): the hut's target unit, shown while its step is open, and the fire that burns in its
  # place once the quest is achieved. Their gates exclude each other.
  defp blackheart_hut_pair?(22, %{creature_id: a}, %{creature_id: b}), do: Enum.sort([a, b]) == [28_280, 28_337]
  defp blackheart_hut_pair?(_world, _a, _b), do: false

  # Swapping Troubles (7003): the Burgaska Eggs lie heaped on the Cargo Lifter they are loaded on, as on the captured one
  # beside it (designed-values.md), so closer than a metre to it and to each other, but not in one another.
  defp burgaska_load_pair?(51, a, b) do
    48_568 in [a.creature_id, b.creature_id] and Enum.all?([a, b], &(&1.creature_id in [48_568, 33_699])) and
      distance(a.position, b.position) >= 0.75
  end

  defp burgaska_load_pair?(_world, _a, _b), do: false

  defp overlaps_within(defs, radius) do
    defs
    |> Enum.sort_by(fn d -> hd(d.position) end)
    |> scan(radius, [])
  end

  defp scan([], _radius, acc), do: acc

  defp scan([d | rest], radius, acc) do
    [x | _] = d.position

    found =
      rest
      |> Enum.take_while(fn o -> hd(o.position) - x <= radius end)
      |> Enum.filter(fn o -> distance(d.position, o.position) < radius end)

    scan(rest, radius, Enum.reverse(found, acc))
  end

  defp distance([x1, y1, z1], [x2, y2, z2]) do
    :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
  end

  test "a quest's receivers stand once at its hand-in (report 52: five Artemis Zins at the Exo-Lab)" do
    # Creature2 questIdReceive names four Artemis Zins for "Unlocking Knowledge" (5861): 26072
    # (Levian Bay) and the Deradune and Ellevar copies 26199, 26200 and 30240, which the
    # capture saw on the other continent. Only 26072 stands at the receiver location, with 50949,
    # her copy after "The Elder Cube" (8826; the client shows one of the two, Zone.VisibilityGates).
    exo_lab = [-2710.4, -1326.3, -5985.6]

    near =
      for s <- DesignedSpawns.for_world(1387),
          distance(s.position, exo_lab) <= 10.0,
          s.creature_id in [26_072, 26_199, 26_200, 30_240, 50_949],
          do: s.creature_id

    assert Enum.sort(near) == [26_072, 50_949]

    # Any quest: one receiver at its receiver location, in every world.
    twice =
      for {world, spawns} <- DesignedSpawns.all(),
          {quest, [_, _ | _] = ids} <-
            spawns
            |> Enum.filter(&(&1.label =~ ~r/^quest \d+ receiver location/))
            |> Enum.group_by(& &1.quest_id, & &1.creature_id),
          do: {world, quest, ids}

    assert twice == [], "quests with several receivers at one hand-in: #{inspect(twice)}"
  end

  test "the Coldburrow Xenobreeder (36884), whose head starts Off with Her Head! (3783), stands in Coldburrow Cavern" do
    # Her quest has no objective and no marker, so neither the capture nor the generator placed her and
    # the quest could never start (designed_scenery.json; docs/design/designed-values.md, "The Coldburrow Xenobreeder").
    assert {3783, 6954} in Store.quest_starter_drops(36_884)

    assert [queen] = for(s <- DesignedSpawns.for_world(426), s.creature_id == 36_884, do: s)
    assert %{quest_id: 3783, area_id: 597, entity_type: 0, designed: true} = queen
    assert queen.display_info > 0

    # At the back of the cave, past its captured skeech and Xenobite Eggs (12836), not out on the snow.
    {:ok, defs, _designed} = Creatures.world_spawn_defs(426)
    eggs = for d <- defs, d.creature_id == 12_836, do: d.position
    assert eggs != []
    nearest = eggs |> Enum.map(&distance(&1, queen.position)) |> Enum.min()
    assert nearest < 100.0, "the Xenobreeder stands #{round(nearest)} m from the nearest egg"
  end

  test "the zone spawns them with the captured creatures" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(426), [])

    lusk = for {_g, c} <- cs.creatures, c.entity.creature_id == 12_484, do: c
    assert [%{spawn_def: %{designed: true, quest_id: 3668}} = lusk] = lusk
    assert lusk.entity.level == 6 or lusk.entity.level > 0
    assert lusk.entity.display_info > 0
  end

  test "Indigenous Intelligence (3668): its receiver and its talk target are placed" do
    {:ok, info} = Info.get(3668)
    receivers = Relations.receivers(3668)
    placed = DesignedSpawns.creature_ids(426)
    assert Enum.any?(receivers, &(&1 in placed))
    assert Enum.any?(info.objectives, &(&1.data in placed))
  end

  test "the Coldburrow prisoners of 3668 each stand beside a different captured unit (reports 73, 81, 223)" do
    # Rescue Exile Prisoners (objective 4745) needs 5 Imprisoned Survivors (14124); the capture has 2,
    # deep in Coldburrow Cavern. The 3 top-ups stood on a 12 m ring round marker 8858, which no data
    # says is floor: players found them in the cave walls. Each now stands within a few metres of a
    # spot where a captured unit stood (so on the floor at that height), and no two share one.
    {:ok, defs, _designed} = Creatures.world_spawn_defs(426)
    captured = Enum.reject(defs, &Map.get(&1, :designed, false))

    prisoners =
      Enum.filter(
        DesignedSpawns.for_world(426),
        &(&1.creature_id == 14_124 and &1.quest_id == 3668)
      )

    assert length(prisoners) == 3
    assert length(Scope.places(14_124)) == 5

    beside =
      for p <- prisoners do
        c = Enum.min_by(captured, &distance(&1.position, p.position))
        d = distance(c.position, p.position)

        assert d <= 2.5,
               "prisoner at #{inspect(p.position)} is #{Float.round(d, 1)} m from the nearest captured unit"

        assert abs(Enum.at(c.position, 1) - Enum.at(p.position, 1)) <= 0.5

        refute c.creature_id == 14_124,
               "prisoner at #{inspect(p.position)} stands on a captured prisoner"

        c.position
      end

    assert Enum.uniq(beside) == beside,
           "two prisoners beside one captured unit: #{inspect(beside)}"
  end

  test "the Dominion start and levelling worlds get their quest creatures too (day one as a Mechari, #308)" do
    # Huntress Kezzia (Blood for Blood), the Captured Shadeleaf Weaver (Enhanced Interrogation),
    # Watti Mozz (No Refunds) and the Eldan Artifact (Mysteries from the Lake) had no spawn in world 22.
    ids = DesignedSpawns.creature_ids(22)
    for id <- [10_334, 10_137, 31_269, 30_843], do: assert(id in ids, "creature #{id}")
    {_count, cs} = Creatures.load_spawns(Creatures.new(22), [])

    assert Enum.any?(cs.creatures, fn {_g, c} ->
             c.entity.creature_id == 10_334 and c.spawn_def.designed
           end)
  end

  test "a Soldier holdout's missing beacon stands at the mission's location (Levian Bay 1356: HOLDOUT: Unruly Sentries 26695)" do
    assert 26_695 in DesignedSpawns.creature_ids(1387)

    assert [%{position: [x, _y, z], label: label}] =
             Enum.filter(DesignedSpawns.for_world(1387), &(&1.creature_id == 26_695))

    assert_in_delta x, -1710.8, 0.01
    assert_in_delta z, -6054.7, 0.01
    assert label =~ "holdout path mission 1356"
  end

  test "a Soldier mission's missing beacon stands at the mission's first location (Whitevale 894: ASSASSINATION: Brother Vasker 23468)" do
    # Without its beacon (Creature2.pathMissionIdSoldier) the mission waits forever
    # (Missions.awaits_beacon?/2). PathMission 894's worldLocation2Id00 is WorldLocation2 17105; the
    # captured beacons of other Soldier missions stand within a metre of theirs.
    {:ok, mission} = Store.get(:path_missions, 894)
    {:ok, wl} = Store.get_world_location(mission.worldLocation2Id00)

    assert [%{position: [x, y, z], label: label, designed: true}] =
             Enum.filter(DesignedSpawns.for_world(wl.worldId), &(&1.creature_id == 23_468))

    assert_in_delta x, wl.position0, 0.01
    assert_in_delta y, wl.position1, 0.01
    assert_in_delta z, wl.position2, 0.01
    assert label =~ "path mission 894 beacon"
  end

  test "Grimvault's holdouts get their beacons (3224, and 2513 now that it has waves)" do
    assert 54_585 in DesignedSpawns.creature_ids(1061)
    assert 42_622 in DesignedSpawns.creature_ids(1061)
  end

  test "a chain quest's giver the captures lack stands at the receiver location (Save the Keepers 6304: Queen Myala Everstar 28789, who then gives Mender Bender 6306)" do
    assert 28_789 in DesignedSpawns.creature_ids(990)

    assert [%{label: label, quest_id: 6304}] =
             Enum.filter(DesignedSpawns.for_world(990), &(&1.creature_id == 28_789))

    assert label =~ "giver is its receiver"
    assert 28_789 in Relations.givers(6306)
  end

  test "the Combat Training Room's creatures are not in the open world (#103)" do
    placed = DesignedSpawns.creature_ids(51)
    for id <- [70_967, 70_975, 71_386], do: refute(id in placed)
  end

  test "an instance's boss is not a guessed kill target in the open world (9798: Wrathbone stood beside the giver in Algoroc)" do
    # Academic Excellence's kill objective 18782 has no map marker, and the rule for that put the
    # Protogames Academy's last boss (67944, veteran 71226) beside the quest giver, with the dungeon's loot.
    for {world, spawns} <- DesignedSpawns.all(), s <- spawns do
      refute s.creature_id in [67_944, 71_226],
             "Wrathbone is placed in world #{world}: #{s.label}"
    end

    assert 68_467 in DesignedSpawns.creature_ids(51), "the quest's giver still stands in Algoroc"
  end

  test "level 1-20 givers, receivers and targets the captures lack get the client's own location (#308)" do
    # Receiver locations (Quest2 WorldLocation2IdReceiver). Creature 71089 is captured a
    # metre off WorldLocation2 50325, so the receiver 71088 offsets onto the ring around it.
    assert [%{world_id: 426, position: [x, _y, z]}] =
             Enum.filter(DesignedSpawns.for_world(426), &(&1.creature_id == 71_088))

    assert_in_delta x, 4114.07, 0.01
    assert_in_delta z, -5253.89, 0.01

    assert [%{world_id: 426, position: [x2, _y2, z2]}] =
             Enum.filter(DesignedSpawns.for_world(426), &(&1.creature_id == 54_658))

    assert_in_delta x2, 4334.99, 0.01
    assert_in_delta z2, -5719.22, 0.01

    # Objective marker (QuestObjective worldLocationsIdIndicator)
    assert [%{world_id: 426, position: [x3, _y3, z3], label: label}] =
             Enum.filter(DesignedSpawns.for_world(426), &(&1.creature_id == 12_521))

    assert label =~ "objective 4888 marker WorldLocation2 8867"
    assert_in_delta x3, 4386.0, 0.01
    assert_in_delta z3, -5636.93, 0.01

    # Path mission locations (PathMission worldLocation2Id). The target of 1029 walks Exo-Lab 14's upper floor
    # (designed_scenery), and none stands at the mission's marker, the lab's door (#3602).
    refute Enum.any?(DesignedSpawns.for_world(51), &(&1.creature_id == 23_850 and &1.label =~ "path mission 1029"))

    assert [%{world_id: 51, position: [x5, _y5, z5]}] =
             Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == 53_484))

    assert_in_delta x5, 3535.93, 0.01
    assert_in_delta z5, -3143.07, 0.01

    assert 52_611 in DesignedSpawns.creature_ids(51)
    assert 33_803 in DesignedSpawns.creature_ids(1634)
    assert 32_560 in DesignedSpawns.creature_ids(22)
  end

  test "the Galeras quests of level 16-20 get their creatures (4929, 4907, 4508, 4732, 7348)" do
    ids = DesignedSpawns.creature_ids(51)
    for id <- [19_123, 18_489, 16_595, 17_355, 19_134], do: assert(id in ids, "creature #{id}")
  end

  test "a giver stands in the zone its quest's accept prerequisite names (Levian Bay 10088-10090: Trinix 71137 at WorldLocation2 50341)" do
    # Quest 10088's prerequisite 15516 is InSubZone (26, Equal) on WorldZone 1304 (Levian Bay);
    # Trinix's only other spawn is the Crimson Isle copy's (10084) receiver location.
    levian = Enum.filter(DesignedSpawns.for_world(1387), &(&1.creature_id == 71_137))
    assert [%{label: label, position: [x, _y, z]}] = levian
    assert label =~ "giver inside WorldZone 1304 (accept prerequisite 15516)"
    assert label =~ "receiver location (WorldLocation2 50341)"
    assert_in_delta x, -3820.92, 0.01
    assert_in_delta z, -6055.97, 0.01

    # still on Crimson Isle for its own copy
    assert [%{world_id: 870}] =
             Enum.filter(DesignedSpawns.for_world(870), &(&1.creature_id == 71_137))

    # the new spawn's area is inside the prerequisite's zone (through parent_zone_id)
    assert {:ok, %{parent_zone_id: 1305}} = Store.get(:zones, 1411)
    assert {:ok, %{parent_zone_id: 1304}} = Store.get(:zones, 1305)
  end

  test "Mayor Crofton (17553) stands once in Galeras: his quest 5136 does not need him in Windward Notch (#5034)" do
    # Prerequisite 7228 asks for quest 4926 completed or (flag 1) Windward Notch (WorldZone 1037).
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    assert [crofton] = for(s <- defs, s.creature_id == 17_553, do: s)
    assert_in_delta Enum.at(crofton.position, 0), 5182.7, 0.1
    assert_in_delta Enum.at(crofton.position, 2), -2301.7, 0.1

    # In Windward Notch the client's call 2175 offers the quest.
    player = %{level: 15, log: QuestLog.new()}
    assert Communicator.offers?(5136, player)
    call = Enum.find(Store.list(:communicator_messages), &(&1[:questIdDelivered] == 5136))
    assert Communicator.meets?(call, Map.merge(player, %{world_id: 51, zones: [1037]}))
    refute Communicator.meets?(call, Map.merge(player, %{world_id: 51, zones: [1101]}))
  end

  test "no giver gets a second place for a zone that is only one way to meet its quest's prerequisite (#5034)" do
    prerequisites =
      for %{"role" => "giver", "basis" => basis} <- designed_entries(),
          [_, id] <- [Regex.run(~r/inside WorldZone \d+ \(accept prerequisite (\d+)\)/, basis)],
          uniq: true,
          do: String.to_integer(id)

    assert 15_516 in prerequisites

    for id <- prerequisites do
      {:ok, row} = Store.get_prerequisite(id)
      assert Bitwise.band(Map.get(row, :flags, 0), 1) == 0, "prerequisite #{id}"
    end
  end

  test "a giver the accept prerequisite's zone has no place for is listed unplaced, not guessed" do
    unplaced = designed_unplaced()

    # 4969 (Algoroc) names WorldZone 1083, and 16622 stands only in world 51;
    # neither its receiver location, the quest it follows nor an objective marker lies in 1083.
    assert %{"creature_id" => 16_622, "role" => "giver", "quest_id" => 4969, "reason" => reason} =
             Enum.find(unplaced, &(&1["creature_id"] == 16_622 and &1["quest_id"] == 4969))

    assert reason =~ "no place inside zone 1083"
  end

  test "no giver is placed for a quest that no creature receives (Torine Battlecall 6558, report 3511)" do
    # Torine Battlecall is handed in over the datachron (Quest2 flag 0x8), but no Creature2 row names it in
    # questIdReceive, and the client takes the contact it offers to call from those rows: the quest could be taken from
    # its placed giver 29929 and never handed in.
    placed =
      for e <- designed_entries(), e["role"] == "giver", do: {e["creature_id"], e["quest_id"]}

    assert length(placed) > 100

    assert Enum.filter(placed, fn {_creature, quest} -> Relations.receivers(quest) == [] end) ==
             []

    assert %{"role" => "giver", "reason" => reason} =
             Enum.find(
               designed_unplaced(),
               &(&1["creature_id"] == 29_929 and &1["quest_id"] == 6558)
             )

    assert reason =~ "no Creature2 row receives the quest"
    assert for(%{creature_id: 29_929} = spawn <- DesignedSpawns.for_world(22), do: spawn) == []

    # The receiver of the quest it follows (6227) takes the spot the giver held.
    assert %{"position" => [2202.065, -747.238, -2251.023]} =
             Enum.find(
               designed_entries(),
               &(&1["creature_id"] == 27_455 and &1["quest_id"] == 6227)
             )
  end

  defp designed_unplaced do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/designed_spawns.json")
    path |> File.read!() |> Jason.decode!() |> Map.fetch!("unplaced")
  end

  defp designed_entries do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/designed_spawns.json")
    path |> File.read!() |> Jason.decode!() |> Map.fetch!("spawns")
  end

  defp near_location?(spawn, location_id, within) do
    {:ok, wl} = Store.get_world_location(location_id)
    distance(spawn.position, [wl.position0, wl.position1, wl.position2]) <= within
  end

  describe "levels 31-50, placed since 1.1.2 (Wilderrun, Murkmire, Malgrave, Grimvault)" do
    test "Lost Lady Zin (6270): the Turned Dirtpile is on its objective's marker and Artemis Zin at the hand-in" do
      # Report 630: objective 9571 (SucceedCSI on 28133) leads to WorldLocation2 21444, where nothing stood.
      ws = DesignedSpawns.for_world(22)

      assert Enum.any?(
               ws,
               &(&1.creature_id == 28_133 and &1.quest_id == 6270 and
                   near_location?(&1, 21_444, 3.0))
             )

      assert Enum.any?(
               ws,
               &(&1.creature_id == 27_988 and &1.quest_id == 6270 and
                   near_location?(&1, 21_442, 3.0))
             )

      assert BezgelorWorld.Quest.ObjectiveRules.matches?(
               %{type: 12, data: 28_133, target_group: 0},
               {:activate, 28_133},
               Relations.target_groups(28_133)
             )
    end

    test "Makeshift Medic (8841): the bottle of Pixpox Antibodies is on its objective's marker and can be used" do
      # Report 618: objective 15875 (SucceedCSI on 47464, TargetGroup 6634) marks WorldLocation2 44667.
      ws = DesignedSpawns.for_world(22)

      assert Enum.any?(
               ws,
               &(&1.creature_id == 47_464 and &1.quest_id == 8841 and
                   near_location?(&1, 44_667, 3.0))
             )

      assert BezgelorWorld.Quest.ObjectiveRules.matches?(
               %{type: 12, data: 47_464, target_group: 6634},
               {:activate, 47_464},
               Relations.target_groups(47_464)
             )
    end

    test "Trial of Courage (6339): Varonia Cazalon's hologram stands at the trial, marked a guess" do
      # Report 622: objectives 9737 and 14639 ("Listen to Varonia Cazalon", TargetGroup 8874 = 28198) have no
      # marker; the quest's other objectives mark the trial (WorldLocation2 21531), 4 m from the giver 28221.
      assert [varonia] = Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == 28_198))
      assert varonia.quest_id == 6339
      assert near_location?(varonia, 21_531, 12.0)
      assert varonia.label =~ ~r/: guess$/

      assert BezgelorWorld.Quest.ObjectiveRules.matches?(
               %{type: 5, data: 0, target_group: 8874},
               {:interact, 28_198},
               Relations.target_groups(28_198)
             )
    end

    test "a quest whose own hand-in is in a world the server does not spawn gets no receiver beside its giver" do
      # "Report to Walker's Landing" 8730, "Report to Virtue's Landing" 8731 and "Venture into Farside!" 9462 are
      # given at the capitals' spaceports and handed in on Farside (world 1421). A receiver guessed beside the giver
      # then gave the next Farside quest at the spaceport, and so on. The receivers stand on Farside, where
      # Jabbithole's users saw them (creature_spawns_jabbithole.json), and none is designed.
      entries = designed_entries()

      refute Enum.any?(
               entries,
               &(&1["quest_id"] in [8730, 8731, 9462] or &1["creature_id"] in [38_561, 38_566])
             )

      {:ok, farside} = Store.get_creature_spawns(1421)
      on_farside = MapSet.new(farside.creature_spawns, & &1.creature_id)

      for {cid, quest} <- [{38_561, 8730}, {38_566, 8731}, {38_561, 9462}] do
        assert cid in on_farside, "receiver #{cid} of #{quest}"

        refute Enum.find(
                 designed_unplaced(),
                 &(&1["creature_id"] == cid and &1["quest_id"] == quest)
               )
      end
    end

    test "Farside: the quest units the sightings lack stand on the client's markers, the sighted ones once" do
      # #309: Farside (1421) has no capture; its spawns are the Jabbithole sightings (#1757). The generator reads them
      # as the world's spawns and places the quest units they lack: Corporal Garen (44222), who gives Touchdown Site
      # Bravo (7946), at the hand-in of 7943, and Private Tafu (44223), Sovereign's Landing (8012), at that of 8009.
      farside = DesignedSpawns.for_world(1421)

      for {cid, quest, previous} <- [{44_222, 7946, 7943}, {44_223, 8012, 8009}] do
        {:ok, q} = Store.get_quest(previous)
        hand_in = q[:WorldLocation2IdReceiver]

        assert Enum.any?(
                 farside,
                 &(&1.creature_id == cid and &1.quest_id == quest and
                     near_location?(&1, hand_in, 5.0))
               ),
               "giver #{cid} of #{quest}"
      end

      # Specialist Millburn (27367, receiver of 6151), Specialist Fifield (29319, of 6455) and Private Paxton (29320,
      # giver of 6458) were seen at the Ravenous Ravine camps, inside the area of the quests' places (radius 160 m)
      # but more than 50 m from their centres: they are not placed a second time, under the camp.
      {:ok, seen} = Store.get_creature_spawns(1421)
      sighted = MapSet.new(seen.creature_spawns, & &1.creature_id)

      for cid <- [27_367, 29_319, 29_320] do
        assert cid in sighted
        refute Enum.any?(farside, &(&1.creature_id == cid)), "creature #{cid} placed again"
      end
    end

    test "above level 30 no kill target is guessed round a quest giver, and no unit stands in a world without spawns" do
      worlds = MapSet.new(Store.get_all_spawn_zones(), & &1.world_id)

      for e <- designed_entries() do
        assert e["world_id"] in worlds or e["world_id"] in [1537, 1634, 3460],
               "quest #{e["quest_id"]}: creature #{e["creature_id"]} in world #{e["world_id"]}"

        if e["role"] == "kill" and e["basis"] =~ "around the quest giver" do
          {:ok, quest} = Store.get_quest(e["quest_id"])

          assert Map.get(quest, :conLevel) <= 30,
                 "quest #{e["quest_id"]}: kill target #{e["creature_id"]} guessed round its giver"
        end
      end
    end

    test "every guessed entry is marked a guess, and every sighted one reference" do
      for e <- designed_entries() do
        expected =
          cond do
            # A unit on a sighting, in a room whose number of units is our count (`COUNTED_ROOMS` of the generator, 9015).
            e["basis"] =~ "how many stand in this room is our count" -> "guess"
            String.starts_with?(e["basis"], "Jabbithole's database") -> "reference"
            # A unit stood by hand where Jabbithole's users saw it (the Fuses of Redmoon's Ruin, #2077).
            e["basis"] =~ "corrected by hand: where Jabbithole's users saw" -> "reference"
            # And one that stands on the very place of a sighting, whose number the basis gives, or hangs on the wall
            # beside it (#1305, "Units where players saw them"). A unit on a marker near a sighting (Gim, 5916) or at a
            # place measured in the client (the Cage Panels, 5261) is derived.
            e["basis"] =~ ~r/by hand: stands (on the ground )?where Jabbithole's users saw [^;:(]*\(\d+ sighting/ -> "reference"
            e["basis"] =~ "by hand: hangs on the wall beside the place where Jabbithole's users saw it" -> "reference"
            # The same for a recording of the retail quest (the Caretaker of the Divergence, #2453).
            e["basis"] =~ "corrected by hand: where a recording of the quest has him" -> "reference"
            # A unit for each place of its step's direction, which are the places of the sightings (#3491).
            e["basis"] =~ ~r/ entry \d+ of \d+ \(WorldLocation2 \d+\): where Jabbithole's users saw/ -> "reference"
            # Units stood by hand where a recording of the live quest has them (the Eldan Energy Shards, #2483).
            e["basis"] =~ ~r/corrected by hand: .*where a recording of the quest has the five/ -> "reference"
            # Three Lopps in one trap, as a recording has them (Breaking Free, #4242).
            e["basis"] =~ ~r/^one of three side by side, .*, as a recording of the retail quest shows it,/ -> "reference"
            # The crates of an Explorer hunt's clue whose row names no unit: the page of the crate names the hunt (#3873).
            e["basis"] =~ ~r/in clue \d+ of path mission \d+, where Jabbithole's users saw one;/ -> "reference"
            # A unit of a hunt that no capture and no archived page has (#3873).
            e["basis"] =~ ~r/^the middle of the circle of clue \d+ of path mission \d+ \(WorldLocation2 \d+\)$/ -> "guess"
            # A single placement can serve the corresponding clue of each faction's hunt.
            e["basis"] =~ ~r/^the middle of the circle of clues \d+ and \d+ of path missions \d+ and \d+ \(WorldLocation2 \d+\)$/ -> "guess"
            # The units of a challenge where a recording of it shows the player beside them (Roan Tipping, 138).
            e["basis"] =~ ~r/^challenge \d+: read from the minimap of a recording of the retail challenge/ -> "reference"
            e["basis"] =~ ~r/: guess$/ -> "guess"
            true -> "derived"
          end

        assert e["provenance"] == expected
      end
    end

    test "a quest creature no client row places stands where Jabbithole's users saw it (Wounded Lifecaller, 7795)" do
      # The Wounded Lifecaller gives 7795 and was listed unplaced: no quest it follows, no marker. Jabbithole
      # saw it once, in Wilderrun (world 22).
      assert [lifecaller] =
               Enum.filter(
                 designed_entries(),
                 &(&1["creature_id"] == 40_517 and &1["quest_id"] == 7795)
               )

      assert %{"world_id" => 22, "role" => "giver", "provenance" => "reference"} = lifecaller
      assert lifecaller["position"] == [1002.0, -587.0, -4119.0]

      refute Enum.any?(
               designed_unplaced(),
               &(&1["creature_id"] == 40_517 and &1["quest_id"] == 7795)
             )

      sighted =
        Path.join(Application.app_dir(:bezgelor_data, "priv/data"), "jabbithole_positions.json")
        |> File.read!()
        |> Jason.decode!()

      assert sighted["provenance"] == "reference"

      # (A unit stood by hand on a sighting, `CORRECTED_PLACES`, is not in that file: redmoon_fuses_test.exs.
      # Nor are the units that stand at several sightings, `SIGHTED_QUEST_UNITS`: perfect_blemishes_test.exs,
      # nor those that are props of the client's map, `SIGHTED_QUEST_PROPS`: checklist_units_count_test.exs,
      # nor those of rooms, which have the height of the floor, `SIGHTED_ROOM_UNITS`: misery_loves_company_test.exs and
      # primal_elements_test.exs.
      # Nor are the three Lopps a recording has in one trap: breaking_free_test.exs.
      # Nor is one on a place of its step's direction: "a unit on each place of its step's direction" below.)
      for e <- designed_entries(),
          e["provenance"] == "reference",
          e["quest_id"] > 0,
          not (e["basis"] =~ "corrected by hand"),
          not (e["basis"] =~ "places where its users saw this unit"),
          not (e["basis"] =~ "the height is the floor's of the client's map"),
          not (e["basis"] =~ ~r/^one of three side by side, .*, as a recording of the retail quest shows it,/),
          e["active_prop_id"] == nil,
          not (e["basis"] =~ ~r/QuestDirection \d+ entry \d+ of \d+/) do
        assert Enum.any?(
                 sighted["positions"],
                 &(&1["creature_id"] == e["creature_id"] and &1["quest_id"] == e["quest_id"] and
                     &1["position"] == e["position"])
               ),
               "creature #{e["creature_id"]} of #{e["quest_id"]}"
      end
    end
  end

  test "a challenge's objects stand where Jabbithole's users saw them (Don't Drink and Fly, 446)" do
    # The beer cans of Don't Drink and Fly (446, reward pane unit 30049) were never captured; those
    # of Radiant Contraband (443, 30048) were, and every captured one is a Jabbithole sighting.
    assert %{reward_pane: pane} = BezgelorWorld.Challenge.info(446)
    assert {:ok, %{data0: 30_049}} = Store.get(:target_groups, pane)

    cans = Enum.filter(designed_entries(), &(&1["creature_id"] == 30_049))
    assert length(cans) > 40

    for c <- cans do
      assert %{
               "world_id" => 22,
               "role" => "activate",
               "provenance" => "reference",
               "quest_id" => 0
             } = c

      assert c["respawn_time_ms"] > 0
    end

    units =
      Path.join(
        Application.app_dir(:bezgelor_data, "priv/data"),
        "jabbithole_challenge_units.json"
      )
      |> File.read!()
      |> Jason.decode!()

    assert units["provenance"] == "reference"

    # (The units of a path mission are sighted too: `BezgelorWorld.Path.MissionUnitsTest`. The Slush Crates of an Explorer
    # hunt's clue come from the crate's own page; `PathExplorerHuntTest` has one in the clue's circle. The longhorns of Roan
    # Tipping, 138, come from a recording: `Scripts.RoanTippingTest`.)
    for e <- designed_entries(),
        e["provenance"] == "reference",
        e["quest_id"] == 0,
        not (e["basis"] =~ ~r/this unit path mission|in clue \d+ of path mission|a recording of the retail challenge/) do
      assert Enum.any?(
               units["units"],
               &(&1["creature_id"] == e["creature_id"] and &1["world_id"] == e["world_id"] and
                   e["position"] in &1["positions"])
             ),
             "creature #{e["creature_id"]} at #{inspect(e["position"])}"
    end
  end

  test "a Combat challenge none of whose creatures the world has gets them where they were seen (Grubling Gluttony 111)" do
    assert %{type: 0, target: target} = BezgelorWorld.Challenge.info(111)
    assert {:ok, %{type: 1, data0: 57_171}} = Store.get(:target_groups, target)

    grublings = Enum.filter(designed_entries(), &(&1["creature_id"] == 57_171))
    assert length(grublings) > 40

    for g <- grublings do
      assert %{"world_id" => 51, "role" => "kill", "provenance" => "reference", "quest_id" => 0} =
               g

      assert g["respawn_time_ms"] > 0
    end

    # Incorruptible (657): its illusions come with the Bio-Phage effect, so none stands.
    refute Enum.any?(designed_entries(), &(&1["creature_id"] == 39_516))
  end

  test "an activation objective is topped up to its count (6170: 4 units of 16655)" do
    # One captured unit of Pure Loftite Vein (16655) plus three designed; together the four distinct
    # units the count needs. They stood on a ring round objective 6170's single marker (WorldLocation2
    # 20373), the mouth of Icemaw Cavern, and blocked it (reports 1563, 1597, 2209); they now stand on
    # the free points of the objective's QuestDirection 791 (`IcemawLoftiteVeinsTest`), away from it.
    assert length(Scope.places(16_655)) == 4

    designed = Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == 16_655))
    assert length(designed) == 3

    for s <- designed do
      assert s.label =~ "top-up to count 4 for objective 6170"
      refute_in_delta s.position |> Enum.at(0), 2964.434, 12.0
    end
  end

  # Production report 829: "only 3 Loose Rocks for 8 digs". The dig step (12793, count 8) draws
  # three areas on the map; the capture has six rocks, none within 78 m of the middle area's
  # centre (WorldLocation2 25432, radius 80), and the top-ups went to the other two areas.
  test "each dig area of the step has a Loose Rock (7005)" do
    {:ok, row} = Store.get_quest_objective(12_793)

    markers = [
      row.worldLocationsIdIndicator00,
      row.worldLocationsIdIndicator01,
      row.worldLocationsIdIndicator02
    ]

    assert Enum.sort(markers) == [25_431, 25_432, 25_433]

    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    rocks = for d <- defs, d.creature_id == 33_119, do: d.position
    assert length(rocks) >= row.count

    for id <- markers do
      {:ok, m} = Store.get_world_location(id)
      centre = [m.position0, m.position1, m.position2]
      nearest = rocks |> Enum.map(&distance(&1, centre)) |> Enum.min()
      # the designed rocks stand where the archive saw them, at least one rock inside each area the client draws
      assert nearest <= m.radius,
             "marker #{id}: the nearest Loose Rock is #{Float.round(nearest, 1)} m from its centre"
    end
  end

  test "the Celestion daily Weed Zapper (8772) has its giver in Woodhaven" do
    assert ClientActivation.dialog(31_494, %{}) == [{:new, 8772}]
    assert {:ok, info} = Info.get(8772)
    assert Info.communicator_received?(info)

    assert {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    assert [serge] = Enum.filter(defs, &(&1.creature_id == 31_494))
    assert %{designed: true, quest_id: 8772, area_id: 1570} = serge
    assert serge.position == [946.0, -954.5, -2284.0]
  end

  test "the Ellevar daily De-Probing Time (8968) has its giver at the De-Probing Center" do
    assert ClientActivation.dialog(51_166, %{}) == [{:new, 8968}]
    assert 51_166 in Relations.receivers(8968)

    assert {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    assert [lutton] = Enum.filter(defs, &(&1.creature_id == 51_166))
    assert %{designed: true, quest_id: 8968, area_id: 1959} = lutton
    assert lutton.position == [-1618.0, -730.25, -3810.0]
  end

  test "Field Medic Lutton (8968) stands beside his marker, and the build animation on it is gone" do
    assert {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    assert [lutton] = Enum.filter(defs, &(&1.creature_id == 51_166))
    [x, _y, z] = lutton.position

    # The capture has a build animation on the marker (Creature2 23789, 31 m wide), which never ended: it is left out
    # (`designed_spawn_moves.json`, `BuildingAnimationsTest`), so nothing hides the medic.
    assert {:ok, marker} = Store.get_world_location(40_661)

    refute Enum.any?(defs, fn d ->
             [bx, _by, bz] = d.position
             d.creature_id == 23_789 and :math.sqrt((bx - x) ** 2 + (bz - z) ** 2) < 60.0
           end)

    assert :math.sqrt((x - marker.position0) ** 2 + (z - marker.position2) ** 2) < 25.0
  end

  test "the Ellevar daily The Hottest Fashions (9427) has its giver in Larallen Lowlands" do
    assert ClientActivation.dialog(58_644, %{}) == [{:new, 9427}]
    assert Relations.receivers(9427) == [58_645]

    assert {:ok, defs, _designed} = Creatures.world_spawn_defs(22)

    assert [alexxa] = Enum.filter(defs, &(&1.creature_id == 58_644))
    assert %{designed: true, quest_id: 9427, area_id: 410} = alexxa
    assert alexxa.position == [-2956.0, -754.75, -2714.0]

    assert Enum.any?(defs, &(&1.creature_id == 58_645 and &1.area_id == 410))
  end

  test "Ellevar's daily quest givers return after an Exile kills them" do
    assert_return(22, 167, [51_166, 58_644])
  end

  test "the leads of Fallen Stars (9618, 9621) return after the other faction kills them" do
    assert_return(1061, 167, [63_620, 64_909, 64_914])
    assert_return(1061, 166, [65_070, 65_072, 65_074])
  end

  # Each of `ids`, killed by a player of `faction`, is back where it stood, in full health.
  defp assert_return(world, faction, ids) do
    {_count, cs} = Creatures.load_spawns(Creatures.new(world), [])
    killer = %{type: :player, faction: faction}
    now = System.monotonic_time(:millisecond)

    for id <- ids do
      assert [{guid, %{entity: entity}}] =
               Enum.filter(cs.creatures, fn {_guid, c} -> c.entity.creature_id == id end)

      assert BezgelorWorld.Faction.units_hostile?(killer, entity)

      assert {{:ok, :killed, _}, dead} =
               Creatures.damage(cs, guid, 0x2000_0001, entity.health, now)

      assert %{respawn_timer: timer} = dead.creatures[guid]
      assert is_reference(timer), "creature #{id} must schedule a respawn"
      assert is_integer(Process.cancel_timer(timer))

      despawned = Creatures.despawn_corpse(dead, guid)
      assert %{despawned: true} = despawned.creatures[guid]

      alive = Creatures.respawn(despawned, guid)
      assert Creatures.targetable?(alive, guid)
      assert alive.creatures[guid].entity.position == entity.position
      assert alive.creatures[guid].entity.health == entity.health
    end
  end

  test "the Galeras daily Chomping at the Roots (9257) is placed, though it repeats" do
    # Farmer Fieldstar (56681) gives and takes the quest, and the Pumpkin, Radish and Corn (56678-80)
    # are its five objects to use; none had a spawn. The quest repeats (Quest2 questRepeatPeriodEnum 1),
    # which the generator leaves out unless it is in PLACED_REPEATABLES. Everything stands in the area of objective
    # 17713's one marker (WorldLocation2 43838, world 51, radius 32), the vegetables where the archive saw them.
    designed = Enum.filter(DesignedSpawns.for_world(51), &(&1.quest_id == 9257))

    counts = designed |> Enum.map(& &1.creature_id) |> Enum.frequencies()
    assert counts[56_681] == 1
    for vegetable <- [56_678, 56_679, 56_680], do: assert(counts[vegetable] > 10)

    for %{position: [x, _y, z]} <- designed do
      assert :math.sqrt((x - 6053.268) ** 2 + (z - -2367.385) ** 2) < 40.0
    end
  end

  test "the Whitevale daily Special Delivery (5837, Dominion 9105) is placed, though it repeats" do
    # Objective 8766 (activate, count 10) names no creature; its reward-pane TargetGroup 6286 does (26429, 26667, 26668),
    # and none stood in a world (audit for levels 26-30). The quest repeats, so it is in PLACED_REPEATABLES. The units
    # stand on the objective's one marker (WorldLocation2 19297, world 51) and are shared with the Dominion twin 9105.
    designed =
      Enum.filter(
        DesignedSpawns.for_world(51),
        &(&1.quest_id == 5837 and &1.creature_id != 26_032)
      )

    assert designed != []
    assert Enum.all?(designed, &(&1.creature_id in [26_429, 26_667, 26_668]))

    # on the marker's ring, or where the archive saw one
    for s <- designed do
      assert s.label =~ "WorldLocation2 19297" or
               s.label =~ "places where its users saw this unit"
    end

    assert length(designed) >= 10

    assert Enum.all?([26_429, 26_667, 26_668], &(Scope.places(&1) != []))
  end

  test "Straining to be Heard (8873, Illium level 28) is placed in world 22 though Illium is not a levelling zone" do
    designed = Enum.filter(DesignedSpawns.for_world(22), &(&1.quest_id == 8873))
    # Chancellor Juro takes it in the Enigma Chamber. Nobody stands at the portal of "Opening Doors": Drusera (48664) only
    # calls to offer the quest, and a recording shows neither of them there.
    assert [juro] = Enum.filter(designed, &(&1.creature_id == 61_415))
    assert Enum.at(juro.position, 1) < -1000
    refute Enum.any?(DesignedSpawns.for_world(22), &(&1.creature_id == 48_664))
  end

  test "no unit is placed for a step on a member its quest ability is refused on (7000: Rowsdower 33385)" do
    # Objective 12751 (type 23, TargetGroup 4015 = 32882, 33411, 45892, 33385): the three captured Rowsdowers
    # have no activation spell, and 33385, the quest's own with Spell4 35900, stood nowhere. Rowsdower Roundup
    # (36312) is the step's tool and is refused on a Rowsdower already friendly to the player, which 33385 is
    # (Faction2 368), so the step is done on the captured wild ones (32882) and none is placed.
    {:ok, rowsdower} = Store.get_creature_full(33_385)
    assert (Map.get(rowsdower, :spell4IdActivate00) || 0) > 0
    assert BezgelorWorld.Quest.ZoneAbilities.friendly_spent?(36_312)

    assert Enum.filter(DesignedSpawns.for_world(51), &(&1.quest_id == 7000 and &1.creature_id in [33_385, 32_882])) ==
             []
  end

  test "A Healing Hand (6575) has its six Injured Radiant Guards: a creature that shares the activation spell's id is not one" do
    # Objective 10358's `data` is the guards' activation spell 34519; creature 34519 (a Vigilant Treasure Digger,
    # captured, no activation spell) was counted as a unit to heal, so four guards stood for a count of six.
    guards = [30_616, 30_617, 30_619, 30_621]

    designed =
      Enum.filter(
        DesignedSpawns.for_world(22),
        &(&1.creature_id in guards and &1.quest_id == 6575)
      )

    assert length(designed) == 6
  end

  test "objectives whose standing members can be activated are unchanged by the usable-member rule (5959, 5960)" do
    # The counts on 1.1.1, before the rule: a broader version of it moved the Skeech units of these two quests. (The burrows
    # of 5960, 26640, stand where the archive saw them.)
    count = fn quest ->
      Enum.count(
        DesignedSpawns.for_world(1387),
        &(&1.quest_id == quest and &1.creature_id != 26_640)
      )
    end

    assert {count.(5959), count.(5960)} == {7, 2}
  end

  test "the Deathwood Ranch chain (4626-4652) is not placed: its locations are in the developer test map, world 825" do
    # Every receiver location and marker of the chain is in World 825 ("Map\\DeathwoodRanchDanaTestMap"),
    # which the server has no world, terrain or spawn file for. A spawn in Galeras would be a guess
    # (bez-krfn), so none is designed; the audit keeps naming the givers.
    for id <- [17_031, 17_035, 17_036, 17_044, 17_422] do
      refute Enum.any?(Map.values(DesignedSpawns.all()), fn ds ->
               Enum.any?(ds, &(&1.creature_id == id))
             end),
             "creature #{id} was designed a spawn"
    end
  end

  # {quest, objective, creatures, world}: steps whose units stood on one ring, though their QuestDirection has a place for each,
  # where Jabbithole's users saw them (#3491; `UNITS_OF_DIRECTION` of the generator).
  @units_of_direction [
    {9958, 19_003, [70_247, 70_248, 70_249], 1061},
    {5118, 7341, [20_201, 20_203, 20_204, 20_205, 20_206], 51},
    {9368, 17_863, [57_065], 22},
    {7663, 14_025, [38_196], 1061},
    {8053, 14_570, [40_231], 1061}
  ]

  test "a unit on each place of its step's direction" do
    for {quest, objective, creatures, world} <- @units_of_direction do
      {:ok, row} = Store.get_quest_objective(objective)

      places =
        for id <- Store.quest_direction_locations(row.questDirectionId) do
          {:ok, place} = Store.get_world_location(id)
          for at <- [place.position0, place.position1, place.position2], do: Float.round(at, 3)
        end

      units = Enum.filter(DesignedSpawns.for_world(world), &(&1.creature_id in creatures))
      assert Enum.all?(units, &(&1.quest_id == quest))
      assert units |> Enum.map(& &1.position) |> Enum.sort() == Enum.sort(places), "objective #{objective}"
      assert length(units) >= row.count
      # (its own bit each: a checklist counts bits)
      assert units |> Enum.map(& &1.quest_checklist_idx) |> Enum.sort() == Enum.to_list(0..(length(units) - 1))
    end
  end

  describe "an activation checklist with no marker in a spawned world (bez-wla)" do
    # {quest, objective, creature, count, units, world}: activation objectives whose count the
    # captures and the marker rules left short (one unit, beside the giver, or none). The nine of
    # "The Truth Comes Out" (3753) are counted on one prisoner, used again and again (#1461).
    @direction_objectives [
      {5694, 8491, 25_248, 6, 6, 22},
      {3753, 4822, 25_337, 9, 1, 22},
      {6639, 10_436, 30_903, 8, 8, 22}
    ]

    test "each gets its count of units where its QuestDirection leads" do
      for {quest, objective, creature, count, units, world} <- @direction_objectives do
        {:ok, row} = Store.get_quest_objective(objective)
        assert row.count == count

        assert row.worldLocationsIdIndicator00 == 0,
               "objective #{objective} has a marker of its own"

        designed = Enum.filter(DesignedSpawns.for_world(world), &(&1.creature_id == creature))

        assert length(designed) == units,
               "objective #{objective}: #{length(designed)} of #{units} units"

        [first | _] = Store.quest_direction_locations(row.questDirectionId)
        {:ok, place} = Store.get_world_location(first)
        [px, _, pz] = [place.position0, place.position1, place.position2]

        for s <- designed do
          assert s.quest_id == quest
          refute s.label =~ ": guess"

          assert s.label =~
                   "objective #{objective} has no marker: QuestDirection #{row.questDirectionId}"

          [x, _, z] = s.position
          # on the ring round the direction's place (12 units is the ring's cap)
          assert :math.sqrt((x - px) * (x - px) + (z - pz) * (z - pz)) <= 12.0 + 0.01
        end

        # the distinct units the server counts: all of them, the old guess beside the giver gone
        assert length(Scope.places(creature)) >= units
        refute Enum.any?(designed, &(&1.label =~ "around the quest giver"))
      end
    end

    test "Fragments of the Past (5694): six Eldan Datacube Fragments at the Datacube Terminal, not by the giver" do
      fragments = Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == 25_248))
      assert length(fragments) == 6

      # the captured Datacube Terminal (25253) of the next objective stands in the same place
      {tx, _, tz} = hd(Scope.places(25_253)).position

      for %{position: [x, _, z]} <- fragments do
        assert :math.sqrt((x - tx) * (x - tx) + (z - tz) * (z - tz)) < 70.0
      end
    end

    test "without a marker or a direction, the units beyond the captured ones stand where the archive saw them (7671: 5 units of 39370)" do
      assert [unit] = Enum.filter(DesignedSpawns.for_world(1061), &(&1.creature_id == 39_370))
      assert unit.label =~ "places where its users saw this unit"
      assert length(Scope.places(39_370)) == 5
    end

    test "a hidden step another step counts gets no copies: one Potential Recruit 18876 (4944, report 3965)" do
      assert Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == 18_876)) == []
      assert length(Scope.places(18_876)) == 1
    end
  end

  test "Follow the Data (6970): the Identity Module stands in the Identity Core Chamber, where its QuestDirection leads" do
    # "Reload the Identity Module in the Identity Core Chamber" (12794) has no map marker. The module (33948) was
    # guessed round the quest giver on the surface, about 1.37 km from the chamber, and players found nothing to use
    # there (production reports 997, 999, 1007). QuestDirection 171's first location is in the chamber (zone 1755).
    {:ok, row} = Store.get_quest_objective(12_794)
    assert row.worldLocationsIdIndicator00 == 0
    [first | _] = Store.quest_direction_locations(row.questDirectionId)
    {:ok, place} = Store.get_world_location(first)
    assert place.worldZoneId == 1755

    [module] = Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == 33_948))
    assert module.quest_id == 6970
    refute module.label =~ ": guess"
    assert module.label =~ "objective 12794 has no marker: QuestDirection 171"

    # within the module's 6 m activation range of the place (the player reports stood 2 and 5 m from it)
    [x, y, z] = module.position
    dx = x - place.position0
    dy = y - place.position1
    dz = z - place.position2
    assert :math.sqrt(dx * dx + dy * dy + dz * dz) < 1.0

    # one unit to use, and only this one
    assert length(Scope.places(33_948)) == 1
  end

  test "An Eerie Eldan Glow (6881): the Recombinated Canimid stands in the Recombination Wing, where its QuestDirection leads" do
    # "Kill the Recombinated Canimid in the Bio-Mech AH47 Complex" (12614) has no map marker. The Canimid (32986) was
    # guessed round the quest giver 32509, 207 m above the Prototype Recombination Wing, where no player found it
    # (GitHub 2357, report 2822). QuestDirection 128's first location is in the wing (WorldZone 407).
    {:ok, row} = Store.get_quest_objective(12_614)
    assert row.worldLocationsIdIndicator00 == 0
    assert row.questDirectionId == 128
    [first | _] = Store.quest_direction_locations(128)

    # the direction's first entry is where a player in the wing (WorldZone 407) is sent
    {:ok, direction} = Store.get(:quest_directions, 128)
    {:ok, entry} = Store.get(:quest_direction_entries, direction.questDirectionEntryId00)
    assert entry.worldZoneId == 407
    assert entry.worldLocation2Id == first
    {:ok, place} = Store.get_world_location(first)
    assert place.worldId == 22

    [canimid] = Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == 32_986))
    assert canimid.quest_id == 6881
    refute canimid.label =~ ": guess"
    assert canimid.label =~ "objective 12614 has no marker: QuestDirection 128"

    assert distance(canimid.position, [place.position0, place.position1, place.position2]) < 1.0

    # in the wing, by the Recombination Prototype Controls (32833) the step before it uses
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    controls = for d <- defs, d.creature_id == 32_833, do: d.position

    assert Enum.any?(controls, &(distance(canimid.position, &1) < 30.0)),
           "the Canimid stands #{inspect(canimid.position)}, away from the controls #{inspect(controls)}"
  end

  test "Advanced Science (6640): the Eldan and Ikthian Data Centers and Cortex Breachscale stand in the Diluvian Depths" do
    # GitHub 1023 (reports 1226, 1227, 1229): the Eldan Tech and Ikthian Tech Data Centers could not be used and the
    # Cortex was at the quest giver's village. Objectives 12554, 12555 (SucceedCSI) and 10444 (KillCreature) have no
    # map marker, so their units were guessed round the quest giver 30567, about 1 km from the Depths. The first
    # location of each objective's QuestDirection is in the Depths, where the reports were filed, and where
    # Jabbithole's users saw the two Data Centers (within 3 m of WorldLocation2 24904 and 24905).
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)

    for {objective, creature, direction, within} <- [
          {12_554, 31_489, 324, 1.0},
          {12_555, 31_490, 325, 1.0},
          {10_444, 31_000, 884, 2.0}
        ] do
      {:ok, row} = Store.get_quest_objective(objective)
      assert row.worldLocationsIdIndicator00 == 0
      assert row.questDirectionId == direction
      [first | _] = Store.quest_direction_locations(direction)
      {:ok, place} = Store.get_world_location(first)
      assert place.worldId == 22

      assert [unit] = Enum.filter(defs, &(&1.creature_id == creature)), "creature #{creature}"
      assert unit.quest_id == 6640
      refute unit.label =~ ": guess"
      assert unit.label =~ "objective #{objective} has no marker: QuestDirection #{direction}"

      [x, y, z] = unit.position
      dx = x - place.position0
      dy = y - place.position1
      dz = z - place.position2

      assert :math.sqrt(dx * dx + dy * dy + dz * dz) < within,
             "creature #{creature} stands #{inspect(unit.position)}, not at WorldLocation2 #{first}"
    end

    # The reporters of the Eldan step stood within 9 m of its Data Center (its activation range is 8 m).
    [eldan] = Enum.filter(defs, &(&1.creature_id == 31_489))
    assert distance(eldan.position, [-617.9, -641.1, -3464.5]) < 9.0
    assert distance(eldan.position, [-602.3, -641.6, -3463.8]) < 17.0
  end

  test "Breaching Security (4828): the Avatar Control Panel stands inside Exo-Lab 14, not on the shaft top; the Purifiers come by script" do
    # Report 2427 (#1841): "the control panel is missing", filed in Annihilator Control Room 14A with all three objectives
    # at 0/1. The objectives' map marker, WorldLocation2 37190, is the surface end of the Exo-Lab's shaft (zone 786
    # Exo-Site 14, 165 m above the lab; the derived teleporter wl20384-wl37190 lands players on it), the catch-all entry
    # of their QuestDirections (83, 84: entry 125, WorldLocation2 13262, 0.7 m from it). For a player inside, in WorldZone
    # 2773, the client's direction points at WorldLocation2 16147 (panel steps 7778, 7779) and 13474 (Purifier step 6883),
    # and Jabbithole's users saw the panel at (5036, -1229, -4218), on 16147.
    shaft_top = [4872.068, -1063.542, -4228.964]

    for {objective, creature, location, radius} <- [{7778, 22_115, 16_147, 5.0}] do
      {:ok, row} = Store.get_quest_objective(objective)
      assert row.worldLocationsIdIndicator00 == 37_190
      assert [^location | _] = Store.quest_direction_locations(row.questDirectionId)
      {:ok, place} = Store.get_world_location(location)
      assert place.worldZoneId == 2773

      assert [unit] =
               Enum.filter(
                 DesignedSpawns.for_world(51),
                 &(&1.creature_id == creature and &1.quest_id == 4828)
               )

      refute unit.label =~ ": guess"

      assert distance(unit.position, [place.position0, place.position1, place.position2]) <=
               radius,
             "creature #{creature} at #{inspect(unit.position)}, not within #{radius} of WorldLocation2 #{location}"

      assert distance(unit.position, shaft_top) > 100.0
    end

    # The Purifiers (step 6883) have no designed spawn: `Scripts.ExoLab14Purifiers` brings them out of their chambers
    # once the panel is used (the generator's SCRIPTED_UNITS), so none stands in the room before.
    for creature <- [21_009, 21_571] do
      assert Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == creature)) == []
    end

    [panel] = Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == 22_115))
    assert distance(panel.position, [5036.0, -1229.0, -4218.0]) < 3.0
    # the panel is the one unit both panel steps (7778, and 7779 through TargetGroup 7569) use
    assert length(Scope.places(22_115)) == 1
  end

  test "Against All Odds (6605): Toric Antevian's Highlands copy stands at the Confront marker" do
    # "Confront Toric Antevian" (10314) has marker 23470 in the Larallen Highlands. The capture has Toric (30238)
    # only at his command post in Lightreach Mission, 500 m away; the objective's TargetGroup 3547 holds his other
    # copy, "Toric Antevian 2" (30949), which stood nowhere, and players found nobody there (reports 1005, 1006).
    {:ok, row} = Store.get_quest_objective(10_314)
    assert row.worldLocationsIdIndicator00 == 23_470
    {:ok, marker} = Store.get_world_location(23_470)

    [toric] = Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == 30_949))
    assert toric.quest_id == 6605
    refute toric.label =~ ": guess"
    assert toric.label =~ "objective 10314 marker WorldLocation2 23470"

    [x, y, z] = toric.position
    dx = x - marker.position0
    dy = y - marker.position1
    dz = z - marker.position2
    assert :math.sqrt(dx * dx + dy * dy + dz * dz) < 1.0

    # the captured Toric at the command post stays where he is
    assert length(Scope.places(30_238)) == 1
  end

  test "kill targets that hide in other units stand beside them (8582: 12 of 50557 beside the 50558)" do
    # The objective's targetGroupIdRewardPane (7728) names the units its targets hide in.
    {:ok, store} = BezgelorData.Store.get_creature_spawns(1061)

    hides =
      for s <- store.creature_spawns,
          s.creature_id == 50_558,
          do: Enum.map(s.position, &(&1 * 1.0))

    hiding =
      Enum.filter(
        DesignedSpawns.for_world(1061),
        &(&1.label =~ "objective 15351: beside a spawn of 50558 it hides in")
      )

    assert length(hiding) == 12

    for h <- hiding,
        do:
          assert(
            Enum.any?(hides, &(distance(&1, h.position) <= 2.5)),
            "#{inspect(h.position)} beside none"
          )
  end

  test "every group member without a spawn gets one (9195: seven members, 26919 captured)" do
    # TargetGroup 4005 names seven members; only 26919 already had a spawn (one). The six others stand where the archive
    # saw them, the two kinds of Firewalker Guard on several places.
    members = [26_910, 26_932, 26_953, 26_917, 26_919, 26_911, 26_912]

    placed =
      Enum.filter(
        DesignedSpawns.for_world(22),
        &(&1.quest_id == 6037 and &1.creature_id in members)
      )

    unspawned = members -- [26_919]

    assert placed |> Enum.map(& &1.creature_id) |> Enum.uniq() |> Enum.sort() ==
             Enum.sort(unspawned)

    refute Enum.any?(
             placed -- Enum.uniq_by(placed, & &1.creature_id),
             &(&1.creature_id not in [26_911, 26_912])
           )

    refute Enum.any?(placed, &(&1.creature_id == 26_919)), "the member that already had a spawn"

    for s <- placed do
      assert s.label =~ "places where its users saw this unit"
    end

    # every member now has at least one live unit: the count needs seven distinct units
    assert Enum.all?(members, fn cid -> Scope.places(cid) != [] end)
  end

  # Report 49 (5960 Skeech Incursion): the burrow at WorldLocation2 20020 turned to face the player,
  # fought, moved and could not be collapsed. Every designed spawn was a NonPlayer unit, so the
  # player's area attacks on the Skeech beside it (Shaman 26049, Hag 26620) hit the burrow too, and
  # it went into combat. Creature2 26640 is CreationTypeEnum 10 (Simple), as the captures carry such
  # objects: a Simple unit can't be attacked, so it never fights and stays a thing to activate.
  test "a designed quest object is created as the entity type its Creature2 names (5960: the Skeech Burrows are Simple)" do
    burrows = Enum.filter(DesignedSpawns.for_world(1387), &(&1.creature_id == 26_640))
    assert length(burrows) == 6
    assert Enum.all?(burrows, &(&1.entity_type == 10))

    skeech =
      Enum.filter(DesignedSpawns.for_world(1387), &(&1.creature_id in [26_047, 26_049, 26_620]))

    assert skeech != [] and Enum.all?(skeech, &(&1.entity_type == 0))

    {_count, cs} = Creatures.load_spawns(Creatures.new(1387), [])
    units = for {_g, c} <- cs.creatures, c.entity.creature_id in [26_640, 26_049, 26_620], do: c

    by_creature = Enum.group_by(units, & &1.entity.creature_id)
    assert length(by_creature[26_640]) == 6

    for c <- by_creature[26_640] do
      refute BezgelorWorld.Spell.Unit.attackable?(BezgelorWorld.Spell.Unit.from_creature(c))
    end

    for c <- by_creature[26_049] ++ by_creature[26_620] do
      assert BezgelorWorld.Spell.Unit.attackable?(BezgelorWorld.Spell.Unit.from_creature(c))
    end
  end

  # Report 50: "only 3 mobs and two burrows" in Engineering Sublevel Theta. No capture ever saw the
  # sublevel; "Kill Skeech" (9027, count 7: 1000/7 per kill) had only the five Skeech 5959's
  # "Collect fragments from Skeech" (9024) placed on the same three markers, and the second burrow on
  # each of two markers stood 2 units from the first (the next ring slot after a refusal).
  @theta_markers [
    {-1905.6, -972.4, -6251.9, 15.0},
    {-1834.3, -956.8, -6235.2, 10.0},
    {-1948.4, -1004.7, -6191.9, 5.0}
  ]

  test "a kill objective in an area the capture never saw is topped up to its count (5960: seven Skeech on Theta's markers)" do
    on_markers = fn s ->
      [x, y, z] = s.position

      Enum.any?(@theta_markers, fn {mx, my, mz, r} ->
        distance([x, y, z], [mx, my, mz]) <= r + 12.0
      end)
    end

    skeech =
      DesignedSpawns.for_world(1387)
      |> Enum.filter(&(&1.creature_id in [26_047, 26_049, 26_620] and on_markers.(&1)))

    assert length(skeech) >= 7
    assert Enum.all?(skeech, &(&1.respawn_time_ms == 60_000))
    assert Enum.count(skeech, &(&1.label =~ "top-up to count 7 for objective 9027")) == 2

    # the six burrows stand apart, not side by side
    burrows = Enum.filter(DesignedSpawns.for_world(1387), &(&1.creature_id == 26_640))
    assert length(burrows) == 6

    for a <- burrows, b <- burrows, a != b do
      assert distance(a.position, b.position) > 8.0
    end

    # Security Hub Sigma (Seizing Control 5859, "Collect from the remains of Eldan Constructs", 8787,
    # count 5), as uncaptured, had no construct at all; they stand where the archive saw them
    constructs =
      Enum.filter(
        DesignedSpawns.for_world(1387),
        &(&1.quest_id == 5859 and &1.creature_id in [25_986, 25_988, 28_883, 50_920])
      )

    assert length(constructs) == 5
    assert Enum.all?(constructs, &(&1.label =~ "places where its users saw this unit"))

    # where the capture saw creatures on the markers, its density stands: Exo-Site 14's scientists
    # (5318, 16224) are not topped up
    refute Enum.any?(DesignedSpawns.for_world(51), &(&1.label =~ "objective 16224"))
  end

  # bez-7yh: the designed spawns file carries no QuestChecklistIdx (DesignedSpawns gives none), but the
  # zone numbers a checklist objective's units as it loads them (`Quest.ChecklistIndex.assign/1`):
  # the five burrows of "Collapse Skeech Burrows" (9032, ActivateTargetGroupChecklist, count 5) go
  # out in ServerEntityCreate with indices 0 to 4, one bit each (the dev log's progress after two
  # collapses was the bitmask 6, bits 1 and 2).
  test "the five Skeech Burrows of 5960 are sent with distinct checklist indices, as Simple units" do
    assert Enum.all?(
             Enum.filter(DesignedSpawns.for_world(1387), &(&1.creature_id == 26_640)),
             &(&1.quest_checklist_idx == nil)
           )

    {_count, cs} = Creatures.load_spawns(Creatures.new(1387), [])

    packets =
      for {_g, c} <- cs.creatures,
          c.entity.creature_id == 26_640,
          do: BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(c)

    assert Enum.map(packets, & &1.quest_checklist_idx) |> Enum.sort() == [0, 1, 2, 3, 4, 5]
    assert Enum.all?(packets, &(&1.entity_type == 10))
  end

  # The day-one drills of 2026-11-02 found these level 23-25 Whitevale quests stopped on "no spawn of ...
  # in world 51": no capture holds the units. The band (level 30) and the levelling zones (Whitevale) of
  # tools/designed_spawns/generate.py now cover them.
  describe "the Whitevale quests above the level band" do
    defp whitevale(creature_id, quest_id),
      do:
        Enum.filter(
          DesignedSpawns.for_world(51),
          &(&1.creature_id == creature_id and &1.quest_id == quest_id)
        )

    test "Miner Cutoff (5357): four of each Bomb Plant Loc at its own drill site" do
      for {id, x, z} <- [
            {45_043, 2306.51, -643.36},
            # (the middle of the four places where it was seen; its marker, WorldLocation2 16339, lies 33 m from one)
            {45_046, 2479.0, -496.0},
            # (between its marker, WorldLocation2 16341, and the drill, 26 m from it)
            {45_047, 2542.0, -356.5}
          ] do
        spawns = whitevale(id, 5357)
        assert length(spawns) == 4, "creature #{id}"

        for s <- spawns do
          assert_in_delta Enum.at(s.position, 0), x, 28.0
          assert_in_delta Enum.at(s.position, 2), z, 28.0
          # on the wall it was seen at, not lowered to the ground (units_at_sightings_test.exs)
          assert s[:keep_height], "creature #{id} at #{inspect(s.position)}"
        end

        # each one a place of its own: the step counts every one of the four
        for a <- spawns, b <- spawns, a != b do
          {[ax, _, az], [bx, _, bz]} = {a.position, b.position}
          assert :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2) >= 2.0, "creature #{id}"
        end
      end
    end

    test "the Bomb Marker (5532), the receiver of 5539 and the Dawngrazer (5546) stand on their markers" do
      assert [m] = whitevale(24_343, 5532)
      assert_in_delta Enum.at(m.position, 0), 3823.77, 0.01
      assert_in_delta Enum.at(m.position, 2), 811.093, 0.01
      assert m.label =~ "marker WorldLocation2 17938"

      # the groomsmen and the snoglug of 5539 are each player's own (`BezgelorWorld.Scripts.LoppGroomsmen`)
      for unit <- [24_119, 24_120, 24_121, 24_122, 24_218, 25_644], do: assert(whitevale(unit, 5539) == [])
      # the receiver of 5539 is the giver of 5540: one unit at the receiver location, placed once
      assert [r] = whitevale(24_241, 5540)
      assert r.label =~ "receiver location (WorldLocation2 17809)"

      assert [b] = whitevale(24_372, 5546)
      assert_in_delta Enum.at(b.position, 0), 4104.844, 0.01
      assert_in_delta Enum.at(b.position, 2), -978.418, 0.01
    end

    test "Borrow a Hoverbike (5535): the Corpse Rider vehicle stands at the marker and is one the client boards" do
      assert [bike] = whitevale(24_340, 5535)
      assert bike.label =~ "marker WorldLocation2 37755"
      assert_in_delta Enum.at(bike.position, 0), 4229.262, 12.0
      assert BezgelorWorld.Zone.VehicleSeats.vehicle(24_340) != nil
    end

    # "Answer the Game Show Host's questions" (8872, count 3) is three questions of the captured host; two more
    # hosts beside him let a press of each count (GitHub #1791).
    test "The Intern (5832): no second Game Show Host" do
      assert whitevale(26_210, 5832) == []
    end

    test "Elder Tree saplings (5118, level 23): the five Soul Sprouts each have a spawn" do
      for id <- [20_201, 20_203, 20_204, 20_205, 20_206] do
        assert [sprout] = whitevale(id, 5118)
        assert sprout.label =~ "QuestDirection"
      end
    end

    test "the face of a communicator call is not placed beside the captured NPC it stands for (Explorer Vectra, 6005)" do
      # "Vectra's Distress" (6005) is offered by communicator call 2643, whose face is 26779 ("Q6005 - Vectra -
      # Comm Call - Quest Giver"). Placed from a Jabbithole sighting, it stood 1 m from the captured Explorer
      # Vectra 26654, who takes the quest in: two Vectras (report 1727, #1300). Overseer Tongo's call face
      # 11285 (3506) stood the same way beside the captured Tongo 11086.
      for {creature_id, quest_id} <- [{26_779, 6005}, {11_285, 3506}] do
        refute Enum.any?(
                 designed_entries(),
                 &(&1["creature_id"] == creature_id and &1["quest_id"] == quest_id)
               ),
               "creature #{creature_id} of #{quest_id}"

        assert Enum.any?(
                 designed_unplaced(),
                 &(&1["creature_id"] == creature_id and &1["quest_id"] == quest_id and
                     &1["reason"] =~ "communicator call")
               )
      end
    end
  end
end
