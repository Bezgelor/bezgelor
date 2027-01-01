defmodule BezgelorData.InstancesTest do
  @moduledoc "The one instance data format (bezgelor.instance.v2, master plan F4b)."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorData.Instances

  test "every instance file is v2 and every spawn, ability and entrance is labelled" do
    all = Instances.all()
    assert length(all) >= 30
    assert Enum.flat_map(all, &Instances.validate/1) == []
  end

  test "the three research shapes are one: dungeons, raids, world bosses" do
    stl = Instances.get("stormtalons-lair")
    assert %{"kind" => "dungeon", "world_id" => 382} = stl
    assert Instances.for_world(382) == stl
    assert Instances.kind(stl) == :dungeon
    assert Instances.max_players(stl) == 5
    assert Instances.lockout_period(stl) == :none
    assert %{position: {x, _, _}, world_location_id: 17697} = Instances.start(stl)
    assert_in_delta x, 15.76, 0.01

    ga = Instances.get("genetic-archives")
    assert Instances.kind(ga) == :raid
    assert Instances.lockout_period(ga) == :weekly
    assert Instances.max_players(ga) == 20
    # The raid's boss locations became spawns, labelled like the dungeons'.
    assert [%{role: "boss", creature_id: 49_198} | _] = Instances.spawns(ga, :veteran)

    kraggar = Instances.get("kraggar")
    assert Instances.kind(kraggar) == :world_boss
    assert [%{"script" => %{"encounter" => %{"creature_id" => 26_732}}}] = kraggar["encounters"]
    assert length(Instances.world_bosses()) == 13
  end

  test "difficulty picks the veteran creature where the data has one" do
    stl = Instances.get("stormtalons-lair")
    invoker = fn d -> Enum.find(Instances.spawns(stl, d), &(&1.id == "stl-invoker")) end
    assert invoker.(:normal).creature_id == 17_160
    assert invoker.(:veteran).creature_id == 33_405
    assert Instances.encounter_creatures(stl)[17_160] == "blade_wind"
    assert Instances.encounter_creatures(stl)[33_405] == "blade_wind"
  end

  test "wave_attackers: the units of the expeditions' waves and holdouts, both rows; not the escort's friend or the eggs" do
    attackers = Instances.wave_attackers()

    # Space Madness: the lab's last wave (normal, veteran) and a theme's boss in the sixth wave of the air scrubbers.
    # Fragment Zero: a Skeech of the hordes. Infestation: a unit of the attack on the medbay.
    for id <- [46_483, 69_204, 46_889, 67_516, 69_629, 36_506, 69_870], do: assert(id in attackers, "#{id} is missing")

    # Captain Hugo (his escort), the Xenobite Eggs that hatch, Space Madness's Panicked Workers (its spawns).
    for id <- [68_860, 69_695, 69_132, 69_133, 46_062, 46_063], do: refute(id in attackers, "#{id} is no attacker")
  end

  # The owner on vm1: "in STL the first two NPCs are floating 4 m off the ground". The lair has no
  # terrain under any spawn (its map is a structure, so the client cannot lower a unit onto ground and
  # draws it at the sent height). Both intro units stood at their WorldLocation2 markers' heights
  # (38051 y 15.17, 38056 y 17.02). The floor: the median height of the ground-cover props (bushes,
  # mushrooms, debris) of the lair's layout round each one: 8.89 (5 within 25 m, 8.88-9.36; the start
  # marker 17697 is 8.94) and 10.08 (4 within 15 m, 10.04-10.28; marker 38055 10 m away is 9.06).
  test "Stormtalon's Lair: the two intro units stand on the floor, not at their markers' height" do
    stl = Instances.get("stormtalons-lair")
    spawn = fn id -> Enum.find(Instances.spawns(stl, :normal), &(&1.id == id)) end
    raw = fn id -> Enum.find(stl["spawns"], &(&1["id"] == id)) end

    floors = [{"stl-intro-candidate", 47_441, 8.89}, {"stl-intro-high-priest", 24_315, 10.08}]

    for {id, creature, floor} <- floors do
      assert %{creature_id: ^creature, position: {_, y, _}} = spawn.(id)
      assert_in_delta y, floor, 0.5, "#{id} stands at y #{y}, the floor is #{floor}"
      assert %{"provenance" => "derived", "basis" => _} = raw.(id)["height"]
    end
  end

  # The owner on vm1: "a lot of trash is still missing before the first boss". Archived Jabbithole NPC
  # pages of the lair draw each unit's retail sightings on the zone map, with the world x,z as the dot's
  # title (the four Channelers' dots sit exactly on their posts, WL28625-28628). Between the intro hall and
  # Blade-Wind they show two Sentinel + Shaman pairs and two Storm-Watcher + Fleshripper trios (2 m spread);
  # our one guessed pair and trio stood 25-37 m from any sighting. Heights: the floor, never a sighting.
  test "Stormtalon's Lair: the trash before Blade-Wind stands where retail sightings put it" do
    stl = Instances.get("stormtalons-lair")
    spawns = Instances.spawns(stl, :normal)

    near = fn creature, {x, y, z} ->
      Enum.find(spawns, fn %{creature_id: c, position: {sx, sy, sz}} ->
        c == creature and :math.sqrt((sx - x) ** 2 + (sz - z) ** 2) <= 2.5 and abs(sy - y) <= 0.5
      end)
    end

    expected = [
      # the pair on the way north out of the intro hall (floor: ground cover 17-25 m off, 10.0-12.45)
      {36_758, {12.0, 12.08, 90.0}},
      {34_697, {12.0, 12.08, 94.5}},
      # the trio at the north bend (floor: ground cover 18-20 m off at 0.23-0.31)
      {36_862, {27.0, 0.30, 130.0}},
      {36_861, {29.5, 0.30, 131.5}},
      # the pair where the way turns west: see the next test (centre line, provenance derived)
      # the trio before Blade-Wind's door (floor: WL50172 at 14 m, -8.71)
      {36_862, {-41.0, -8.71, 131.0}},
      {36_861, {-38.0, -8.71, 133.0}}
    ]

    for {creature, pos} <- expected do
      assert %{} = unit = near.(creature, pos), "no #{creature} within 2.5 m of #{inspect(pos)}"
      raw = Enum.find(stl["spawns"], &(&1["id"] == unit.id))
      assert %{"provenance" => "reference", "basis" => basis} = raw
      assert basis =~ "Jabbithole"
    end

    # Two Fleshrippers in each trio before Blade-Wind (the corridor, x -60..40, z 80..160).
    fleshrippers =
      Enum.filter(spawns, fn %{creature_id: c, position: {x, _, z}} ->
        c == 36_861 and x >= -60 and x <= 40 and z >= 80 and z <= 160
      end)
    assert length(fleshrippers) == 4

    # No trash left at the guessed spots no sighting supports.
    for {x, z} <- [{-29.5, 93.56}, {-35.5, 90.1}, {-30.85, 128.0}, {-36.85, 128.0}] do
      refute Enum.any?(spawns, fn %{position: {sx, _, sz}} -> abs(sx - x) < 0.1 and abs(sz - z) < 0.1 end)
    end
  end

  # The owner on vm1 (build 6d66452554): the second-to-last pack before Blade-Wind "is next to and facing
  # the wall where it should be in the middle of the cave path and facing east"; the pack right before
  # the boss "should face east as well". The pair stood on its sightings (z 125-128), beside the rocks at
  # the corridor's north edge (z 116-124), at yaw 0, which faces -z, north (WorldLocation2 yaw 180 faces
  # +z; north is -z on the client's maps). The corridor's centre line at x -5..-11: the midpoint of the
  # floor-level layout props across it (z 116.5-156.8) and of every Jabbithole sighting across it
  # (z 124-139 within 3 m of x -8): z 134.3. East (+x) is yaw -90 (atan2(-dx, -dz)), back along the route
  # towards the approaching group: the route heading from the pair to the trio before it is -83.5, from
  # the last trio to the pair -93.1.
  test "Stormtalon's Lair: the last pair before Blade-Wind stands mid-path and the last two packs face east" do
    stl = Instances.get("stormtalons-lair")
    spawns = Instances.spawns(stl, :normal)
    in_box = fn %{position: {x, _, z}} -> x >= -16 and x <= 0 and z >= 115 and z <= 160 end

    pair = Enum.filter(spawns, &(&1.creature_id in [36_758, 34_697] and in_box.(&1)))
    assert length(pair) == 2, "the pair at x -5..-11: #{inspect(Enum.map(pair, & &1.position))}"

    centre_z = Enum.sum(Enum.map(pair, fn %{position: {_, _, z}} -> z end)) / 2
    assert_in_delta centre_z, 134.3, 2.0, "the pair's centre z #{centre_z}, the centre line is 134.3"

    for %{id: id} <- pair do
      raw = Enum.find(stl["spawns"], &(&1["id"] == id))
      assert %{"provenance" => "derived", "basis" => basis} = raw
      assert basis =~ "centre line" and basis =~ "Jabbithole"
    end

    trio = Enum.filter(spawns, fn %{creature_id: c, position: {x, _, z}} ->
      c in [36_862, 36_861] and x >= -45 and x <= -33 and z >= 125 and z <= 140
    end)

    assert length(trio) == 3

    east = -:math.pi() / 2

    for %{id: id, yaw: yaw} <- pair ++ trio do
      off = abs(:math.atan2(:math.sin(yaw - east), :math.cos(yaw - east))) * 180 / :math.pi()
      assert off <= 15, "#{id} faces #{Float.round(yaw * 180 / :math.pi(), 1)}, #{Float.round(off, 1)} degrees off east"
    end
  end

  # The owner on vm1 (build f2ddf45c61): "We're missing a lot of trash in STL, between bosses". Past
  # Blade-Wind only 5 hostile trash units stood on the main path, all at guessed spots; the archived
  # Jabbithole pages show about 31-42 there. The packs below have strong sighting clusters and floor
  # evidence (the layout's floor-standing props or WorldLocation2 markers within 15 m, within 3 m of the
  # unit's height). Positions from sightings, heights from the floor, never from a sighting.
  test "Stormtalon's Lair: the trash past Blade-Wind stands where retail sightings put it" do
    stl = Instances.get("stormtalons-lair")
    spawns = Instances.spawns(stl, :normal)

    near = fn creature, {x, y, z} ->
      Enum.find(spawns, fn %{creature_id: c, position: {sx, sy, sz}} ->
        c == creature and :math.sqrt((sx - x) ** 2 + (sz - z) ** 2) <= 2.5 and abs(sy - y) <= 0.5
      end)
    end

    expected = [
      # the prisoner cave (floor y -32)
      {36_796, {-163.5, -32.27, 162.0}},
      {36_796, {-217.0, -31.74, 141.0}},
      {36_859, {-210.0, -31.74, 144.0}},
      {36_859, {-157.0, -32.4, 197.0}},
      {36_758, {-202.0, -32.5, 175.0}},
      {34_697, {-199.0, -32.5, 178.0}},
      # the ramp from Aethros's east door round to Stormtalon's arena (y -47 rising to -19)
      {36_862, {60.0, -46.9, 157.0}},
      {36_859, {75.5, -45.6, 174.0}},
      {36_862, {97.0, -44.8, 186.5}},
      {36_859, {115.0, -44.75, 176.0}},
      {34_697, {144.0, -38.0, 198.0}},
      {36_796, {151.0, -32.3, 219.0}},
      {34_697, {160.0, -29.6, 247.5}},
      {36_796, {175.0, -29.3, 253.0}},
      {36_796, {172.0, -25.8, 291.0}},
      {34_697, {158.0, -25.4, 308.0}},
      {36_862, {125.0, -18.7, 311.0}}
    ]

    for {creature, pos} <- expected do
      assert %{} = unit = near.(creature, pos), "no #{creature} within 2.5 m of #{inspect(pos)}"
      raw = Enum.find(stl["spawns"], &(&1["id"] == unit.id))
      assert %{"provenance" => prov, "basis" => basis} = raw
      assert prov in ["reference", "derived"]
      assert basis =~ "Jabbithole"
    end

    hostile = [36_758, 34_697, 36_862, 36_861, 36_796, 36_859]
    count = fn x0, x1, z0, z1, y0, y1 ->
      Enum.count(spawns, fn %{creature_id: c, position: {x, y, z}} ->
        c in hostile and x >= x0 and x <= x1 and z >= z0 and z <= z1 and y >= y0 and y <= y1
      end)
    end

    # the cave: 2 Tempests, 2 Storm-Weavers, 1 pair (was 2 guessed Tempests)
    assert count.(-235, -135, 75, 215, -36, -28) == 6
    # the ramp: 3 trios, 3 pairs, 2 Tempests, 3 Storm-Weavers (was 1 guessed pair)
    assert count.(45, 185, 145, 320, -50, -15) == 20

    # No trash left at the guessed spots no sighting supports.
    for {x, z} <- [{-154.59, 153.13}, {-178.59, 153.13}, {42.08, 231.51}, {36.08, 231.51}] do
      refute Enum.any?(spawns, fn %{creature_id: c, position: {sx, _, sz}} ->
               c in hostile and abs(sx - x) < 0.1 and abs(sz - z) < 0.1
             end)
    end
  end

  test "Evil from the Ether: phased spawns, entrance, portals" do
    efte = Instances.get("evil-from-the-ether")
    refute Instances.world_spawns?(efte)
    # The 236 NexusForever entities and the 15 Tethered Organisms round the portals (designed).
    assert length(Instances.spawns(efte, :normal)) == 251
    assert length(Enum.filter(Instances.spawns(efte, :normal), &(&1.creature_id == 71_133))) == 15
    assert length(Instances.phase_spawns(efte, :normal, 0)) == 5
    assert 24 in Instances.phases(efte)
    assert [%{creature_id: 71_287, phase: 7, entity_type: 0}] = Enum.filter(Instances.spawns(efte, :normal), &(&1.creature_id == 71_287))
    assert Instances.validate(efte) == []
    assert Instances.for_world(3404) == efte
    assert %{world_location_id: 50_210} = Instances.start(efte)
    assert %{world_id: 51} = Instances.open_world_entrance(efte)
    assert %{slug: "evil-from-the-ether", world_id: 3404, direction: :enter} = Instances.portals()[70_993]
    assert %{direction: :exit} = Instances.portals()[70_992]
    assert Instances.encounter_creatures(efte) == %{
             71_287 => "kondovich",
             71_288 => "kondovich",
             71_467 => "crew_chief",
             71_472 => "crew_chief",
             71_037 => "katja",
             71_039 => "katja"
           }
  end

  test "Outpost M-13: designed spawns by phase, entrance, boss encounters" do
    m13 = Instances.get("outpost-m-13")
    assert Instances.for_world(1319) == m13
    assert Instances.validate(m13) == []
    assert %{world_location_id: 16_970} = Instances.start(m13)
    assert Instances.phases(m13) == [0, 1, 2, 3, 5, 6, 7, 8]
    assert Instances.encounter_creatures(m13) == %{23_455 => "rorgh", 23_513 => "hive_queen", 69_078 => "hive_queen"}

    # Four open-world doors (Creature2 "Transport to Steady Traveler", InstancePortal 15 and 29).
    assert Enum.sort(for(%{"kind" => "open_world_portal", "creature_id" => id} <- m13["entrances"], do: id)) == [23_765, 36_642, 51_752, 51_805]
    assert %{slug: "outpost-m-13", world_id: 1319, direction: :enter, instance_portal_id: 29} = Instances.portals()[36_642]
    assert %{instance_portal_id: 15} = Instances.portals()[23_765]

    # Every spawn has the faction of its Creature2 row (without one a creature stands neutral, faction 219).
    # (The Accelerite Fragments, 23451, are quest objects the marauders steal: they stand neutral and cannot be hurt;
    # the Exit Panel, 23470, and the Door Controls, 41221, are consoles; the Lonely Lost Larvae, 29718, are friendly to all;
    # the end's ring, 69886, and the ladder out, 36660, are objects, and so are the units bound to the parked ships, 34156,
    # which the capture has without a faction on other maps.)
    for s <- Instances.spawns(m13, :normal), s.creature_id not in [23_451, 23_470, 41_221, 29_718, 69_886, 36_660, 34_156], s.entity_type != 4,
        do: assert(s.faction1 in [395, 448, 383, 513, 514, 245, 466, 858, 859, 843], "#{s.id} #{s.creature_id}")

    # The cargo hold (retail): 17 shards on the floor, no marauders waiting (they come in at the exits,
    # Scripts.OutpostM13Shards), and Rorgh in phase 7 at the lower exit.
    assert Enum.count(m13["spawns"], &(&1["phase"] == 1 and &1["creature_id"] == 23_451)) == 17
    refute Enum.any?(m13["spawns"], &(&1["phase"] == 1 and &1["creature_id"] in [23_453, 23_454, 23_455]))
    assert [%{"phase" => 7, "position" => [9781.8, -945.25, 5186.51]}] = Enum.filter(m13["spawns"], &(&1["creature_id"] == 23_455))

    # The Exit Panel (262 "Go to the asteroid surface": activate 23470) stands in the ship from the start,
    # where it was measured in the client (the Jabbithole archive's one retail sighting agrees).
    assert [%{"phase" => 0, "position" => [9687.39, -926.88, 5035.08], "keep_height" => true}] = Enum.filter(m13["spawns"], &(&1["creature_id"] == 23_470))

    # The bridge door (issue #965, reports 1575, 1810): a door, faction 219, on map prop 1057013, open, and open by
    # Creature2 22494 (Infestation's door: the prop's model, display 24764, with no animation prerequisite, unlike the
    # mission's own 23591, whose 4106 never holds, so the client kept the door drawn shut).
    # In the zone: outpost_m13_bridge_door_test.
    # The barracks gate on the surface (map prop 2502137) stands closed from the start; its Door Controls
    # (41221) appear with phase 8, when the ten datachrons (656) are in, and open it (Scripts.OutpostM13).
    assert [
             %{
               "creature_id" => 22_494,
               "faction1" => 219,
               "active_prop_id" => 1_057_013,
               "open" => true,
               "phase" => 0
             } = door,
             %{
               "creature_id" => 41_224,
               "faction1" => 219,
               "active_prop_id" => 2_502_137,
               "phase" => 0
             } = gate
           ] = Enum.filter(m13["spawns"], &(&1["entity_type"] == 4))

    refute Map.has_key?(gate, "open")
    refute Map.has_key?(door, "switch")

    # The unit the change relies on is placed by the spawn data, on both difficulties, where the map's prop is;
    # 23591 stands nowhere.
    for difficulty <- [:normal, :veteran] do
      assert [
               %{
                 id: "p0-5",
                 creature_id: 22_494,
                 open: true,
                 position: {9782.28, -929.38, 5224.59}
               }
             ] =
               Enum.filter(Instances.spawns(m13, difficulty), &(&1.entity_type == 4 and &1.open))

      assert [%{creature_id: 22_494}, %{creature_id: 41_224}] =
               Enum.filter(Instances.spawns(m13, difficulty), &(&1.entity_type == 4))

      refute Enum.any?(Instances.spawns(m13, difficulty), &(&1.creature_id == 23_591))
    end

    assert [%{"phase" => 8, "position" => [-335.64, -501.54, 152.41], "yaw" => -47.69, "keep_height" => true}] = Enum.filter(m13["spawns"], &(&1["creature_id"] == 41_221))

    # The three Lonely Lost Larvae (achievement 1922 "Love of the Larva": activate Creature2 29718), friendly, where they
    # were measured in the client.
    assert [[-466.58, -504.69, 434.6], [-478.99, -504.78, 437.44], [-479.85, -504.73, 424.88]] =
             for(%{"creature_id" => 29_718, "phase" => 2, "faction1" => 219} = s <- m13["spawns"], do: s["position"])

    # The end (retail, measured in the client): the blue ring beside Milo's shuttle and the shuttle's ladder out
    # (Creature2 36660 "Return to Nexus", a ladder, InstancePortal 16), both with phase 6; no second shuttle unit.
    assert [%{"phase" => 6, "position" => [-382.42, -500.52, 136.91]}] = Enum.filter(m13["spawns"], &(&1["creature_id"] == 69_886))
    assert [%{"phase" => 6, "position" => [-403.39, -487.69, 114.59], "entity_type" => 14}] =
             Enum.filter(m13["spawns"], &(&1["creature_id"] == 36_660))
    assert %{slug: "outpost-m-13", direction: :exit} = Instances.portals()[36_660]
    refute Enum.any?(m13["spawns"], &(&1["creature_id"] == 11_470))

    # No Space Fraz in the outpost hall (retail, a community tester): only the six groups outside it
    # (the hall's outline: M13_OUTPOST_HALL, Scripts.OutpostM13Asteroids).
    assert [{-223.3, -54.3}, {-198.5, -89.2}, {-180.0, -102.5}, {-146.0, -11.0}, {-141.0, -31.0}, {-139.0, -78.0}] =
             for(%{"creature_id" => 23_626, "position" => [x, _y, z]} <- m13["spawns"], do: {x, z})

    # Of the Steady Traveler Mercenaries only the two northern sightings; the five M-13 Miners each where seen, the two
    # guards where the level 50 rows were seen (a community tester).
    assert [[-200.0, -499.0, -23.0], [-206.0, -499.0, -26.0]] =
             for(%{"creature_id" => c} = s <- m13["spawns"], c in [23_560, 23_511], do: s["position"])
    assert 5 == Enum.count(m13["spawns"], &(&1["creature_id"] in [29_469, 29_470]))
    assert 2 == Enum.count(m13["spawns"], &(&1["creature_id"] in [29_471, 29_477]))

    # The hive from the landing on (phase 2): the 17 pods, one infector at each of two places and four infected miners
    # at each of three (placed in the client); the hall's young are the event script's (no spawns here).
    hive = Enum.filter(m13["spawns"], &(&1["creature_id"] in [23_514, 23_536, 23_500]))
    assert Enum.all?(hive, &(&1["phase"] == 2))
    assert %{23_514 => 17, 23_536 => 2, 23_500 => 12} == Enum.frequencies_by(hive, & &1["creature_id"])
    refute Enum.any?(m13["spawns"], &(&1["creature_id"] in [29_612, 29_703]))
  end

  describe "a spawn that stands in for an earlier one of the same person (`replaces`)" do
    # The client has a Creature2 for each part of one person; the earlier part has to leave when the next one comes
    # (reports 2901, 3129: Captain Hugo ran for the ship and also stayed behind at the Creche's door).
    defp named(instance) do
      for s <- instance["spawns"] || [], s["name"] && is_list(s["position"]), do: s
    end

    defp normal(%{"normal" => id}), do: id
    defp normal(id), do: id

    # (normal and veteran; a unit without a veteran row of its own is the same one at both, as the loader reads it)
    defp both(%{} = ids), do: {ids["normal"], ids["veteran"] || ids["normal"]}
    defp both(id), do: {id, id}

    test "names a creature of the same name which an earlier phase of the document brings in" do
      replacing = for i <- Instances.all(), s <- named(i), s["replaces"], do: {i, s}
      assert replacing != []

      for {i, s} <- replacing do
        # (one creature for each difficulty where the client has two: the earlier spawn names the same pair)
        assert Enum.any?(named(i), fn earlier ->
                 both(earlier["creature_id"]) == both(s["replaces"]) and
                   earlier["name"] == s["name"] and
                   earlier["phase"] < s["phase"]
               end),
               "#{i["slug"]}: #{s["id"]} replaces #{inspect(s["replaces"])}, which no earlier phase spawns under its name"
      end
    end

    test "is said of every friendly person two phases put on the same spot" do
      unsaid =
        for i <- Instances.all(),
            {_who, spawns} <- Enum.group_by(named(i), &{&1["name"], &1["event"], &1["variant"]}),
            a <- spawns,
            b <- spawns,
            a["role"] in ["npc", nil] and b["role"] in ["npc", nil],
            (a["phase"] || 0) < (b["phase"] || 0),
            normal(a["creature_id"]) != normal(b["creature_id"]),
            Enum.zip(a["position"], b["position"])
            |> Enum.all?(fn {p, q} -> abs(p - q) < 1.0 end),
            b["replaces"] != normal(a["creature_id"]),
            do: {i["slug"], b["id"], a["id"]}

      assert unsaid == []
    end

    test "reaches the spawn list" do
      hugo = Instances.get("fragment-zero") |> Instances.phase_spawns(:normal, 7)
      assert [%{creature_id: 68_854, replaces: 68_886}] = hugo

      assert [%{replaces: 68_886}] =
               Instances.get("fragment-zero") |> Instances.phase_spawns(:veteran, 7)
    end
  end

  test "validation names what is missing" do
    assert ["x: spawn s has no derived/reference/guess source"] =
             Instances.validate(%{
               "schema" => "bezgelor.instance.v2",
               "slug" => "x",
               "name" => "X",
               "kind" => "dungeon",
               "world_id" => 1,
               "entrances" => [],
               "spawns" => [%{"id" => "s"}],
               "encounters" => []
             })
  end
end
