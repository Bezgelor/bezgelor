defmodule BezgelorData.StoreJabbitholeSpawnsTest do
  @moduledoc """
  Farside (world 1421), the Northern Wastes (1658), Star-Comm Basin (2979) and the Crimson Badlands (2997) have
  no NexusForever capture. Their spawns come
  from the Jabbithole archive's sightings (`creature_spawns_jabbithole.json`, derived, written by
  `tools/spawn_importer/jabbithole_spawns.py`) and the store adds them to the captured worlds.
  """
  use ExUnit.Case

  alias BezgelorData.{IdleWander, Store}

  @farside 1421
  @star_comm_basin 2979
  @northern_wastes 1658
  @crimson_badlands 2997

  for {world, name} <- [
        {@farside, "Farside"},
        {@northern_wastes, "Northern Wastes"},
        {@star_comm_basin, "Star-Comm Basin"},
        {@crimson_badlands, "Crimson Badlands"}
      ] do
    test "#{name}'s creatures and objects are in the store" do
      assert {:ok, zone} = Store.get_creature_spawns(unquote(world))
      assert zone.zone_name == unquote(name)
      assert zone.creature_spawns != []
      assert zone.object_spawns != []
    end
  end

  test "Star-Comm Basin's daily givers stand there" do
    # Station Optimization (9396) is given by Creature2 59763 and Secure Star-Comm Basin (9378) by 58369
    # (questIdGiven); both were seen in the basin.
    {:ok, zone} = Store.get_creature_spawns(@star_comm_basin)
    placed = MapSet.new(zone.creature_spawns, & &1.creature_id)
    assert 59_763 in placed
    assert 58_369 in placed
  end

  test "each faction's Work Order Board stands at its own base on Farside" do
    # 32280 "Work Order Board - Farside - Exile", 32281 "... - Dominion": one creature in the archive. Their
    # work orders are handed in at WorldLocation2 33030 and 33047.
    {:ok, zone} = Store.get_creature_spawns(@farside)

    for {board, faction, location} <- [{32_280, 171, 33_030}, {32_281, 170, 33_047}] do
      assert [%{position: [x, _, z], faction1: ^faction, faction2: ^faction}] =
               Enum.filter(zone.creature_spawns, &(&1.creature_id == board))

      assert {:ok, at} = Store.get(:world_locations, location)
      assert :math.sqrt(:math.pow(x - at.position0, 2) + :math.pow(z - at.position2, 2)) < 6.0
    end
  end

  test "the Northern Wastes' and the Crimson Badlands' quest givers stand there" do
    # Varynn Longstar 33952 gives They'll Thank You Later (7076); Zami Tel 35872 gives Slash And Burn (7456).
    for {world, giver} <- [{@northern_wastes, 33_952}, {@crimson_badlands, 35_872}] do
      {:ok, zone} = Store.get_creature_spawns(world)
      assert giver in MapSet.new(zone.creature_spawns, & &1.creature_id)
    end
  end

  test "what an ability makes for a while is no permanent spawn" do
    # The archive listed them as creatures: the anchor of a Tether (33916), a warbot's Anchor (63139), a spiked
    # mine (65147), a vortex (62275). The server makes each when the ability is cast.
    made = MapSet.new([33_916, 63_139, 65_147, 62_275])

    for world <- [@farside, @northern_wastes, @star_comm_basin, @crimson_badlands] do
      {:ok, zone} = Store.get_creature_spawns(world)
      standing = MapSet.new(zone.creature_spawns ++ zone.object_spawns, & &1.creature_id)
      assert MapSet.to_list(MapSet.intersection(standing, made)) == []
    end
  end

  # GitHub #3938: the archive has an Enhancement Field Generator and a Primal Potency Infuser on the very places of the
  # Discoveries, which turned them up. The captures of the other worlds have 246 Discoveries and neither of the two.
  test "nothing stands on a Discovery before it is uncovered" do
    for world <- [@farside, @northern_wastes, @star_comm_basin, @crimson_badlands] do
      {:ok, zone} = Store.get_creature_spawns(world)
      standing = zone.creature_spawns ++ zone.object_spawns
      refute Enum.any?(standing, &(&1.creature_id in [36_953, 18_874])), "world #{world}"
      discoveries = Enum.filter(standing, &(&1.creature_id == 11_254))
      if world != @farside, do: assert(length(discoveries) >= 19)

      for d <- discoveries, s <- standing, s != d, do: refute(s.position == d.position, "#{s.creature_id} stands on one")
    end
  end

  # GitHub #2468: players set up Crafting Stations (21793) wherever they were, and the archive has them under the name of
  # the lasting ones.
  test "a Crafting Station stands in a camp" do
    counts =
      for world <- [@farside, @northern_wastes, @star_comm_basin, @crimson_badlands] do
        {:ok, zone} = Store.get_creature_spawns(world)
        stations = Enum.filter(zone.creature_spawns, &(&1.creature_id == 21_793))

        for %{position: [x, _, z]} <- stations do
          camp =
            for %{position: [x2, _, z2], faction1: side} <- zone.creature_spawns,
                side in [170, 171],
                :math.sqrt(:math.pow(x - x2, 2) + :math.pow(z - z2, 2)) <= 20.0,
                do: side

          most = camp |> Enum.frequencies() |> Map.values() |> Enum.max(fn -> 0 end)
          assert most >= 2, "the station at #{x}, #{z} of world #{world} stands by itself"
        end

        length(stations)
      end

    assert counts == [4, 2, 0, 3]
  end

  # GitHub #3943: the archive saw a patrol all along its way, and a unit stood at each of those places.
  test "the Dusty Crushers and SCS Prime walk their splines, one on each" do
    for {world, unit, ways} <- [
          {@crimson_badlands, 36_104, %{11_001 => 1, 11_002 => 1}},
          {@star_comm_basin, 59_316, %{19_915 => 2}}
        ] do
      {:ok, zone} = Store.get_creature_spawns(world)
      walkers = Enum.filter(zone.creature_spawns, &(&1.creature_id == unit))
      assert Map.new(walkers, &{&1.patrol_path_id, &1.patrol_mode}) == ways
      assert length(walkers) == map_size(ways)

      for %{position: [x, y, z], patrol_path_id: path} <- walkers do
        {:ok, spline} = Store.get_spline(path)
        assert spline.world_id == world

        nearest =
          spline.nodes
          |> Enum.map(fn n ->
            :math.sqrt(:math.pow(x - n.position0, 2) + :math.pow(y - n.position1, 2) + :math.pow(z - n.position2, 2))
          end)
          |> Enum.min()

        assert nearest < 15.0, "#{unit} starts #{nearest} m from spline #{path}"
      end
    end
  end

  # GitHub #2639: the archive names the scanbot and the Tactical Uplink of both sides' camps alike, and the tool took
  # the Dominion row everywhere; at the Exile camp, Bloodstone Landing, the Dominion scanbots attacked Exiles.
  test "Bloodstone Landing's scanbots and Tactical Uplink are the Exile ones" do
    assert {:ok, zone} = Store.get_creature_spawns(@crimson_badlands)

    at_landing =
      for s <- zone.creature_spawns,
          s.creature_id in [62_315, 62_316, 36_022, 36_023],
          [x, _y, z] = s.position,
          :math.sqrt(:math.pow(x + 21_990.0, 2) + :math.pow(z + 28_320.0, 2)) < 60.0,
          do: {s.creature_id, s.faction1}

    assert Enum.sort(at_landing) == [{36_023, 171}, {62_316, 171}, {62_316, 171}, {62_316, 171}, {62_316, 171}]
  end

  # GitHub #3892: the client writes this unit's name with its plural ("Shard of Aggregor{p:Shards of Aggregor}"), so the
  # extract, which went by whole names, had no Creature2 row for it and it stood nowhere.
  test "the Shards of Aggregor stand in the markers of Boulders to Pebbles" do
    assert {:ok, zone} = Store.get_creature_spawns(@crimson_badlands)
    shards = Enum.filter(zone.creature_spawns, &(&1.creature_id == 36_138))
    looks = for s <- shards, do: {s.faction1, s.faction2, s.display_info}
    assert length(shards) == 19
    assert Enum.uniq(looks) == [{310, 310, 24_388}]

    # The steps of 7572 (Exile) and 7573 (Dominion) have the same three markers, 80 m round each.
    for step <- [13_787, 13_788] do
      {:ok, step} = Store.get(:quest_objectives, step)

      fields = [
        :worldLocationsIdIndicator00,
        :worldLocationsIdIndicator01,
        :worldLocationsIdIndicator02
      ]

      markers =
        for field <- fields,
            {:ok, at} = Store.get(:world_locations, Map.fetch!(step, field)),
            do: at

      near? = fn [x, _y, z], at ->
        :math.sqrt(:math.pow(x - at.position0, 2) + :math.pow(z - at.position2, 2)) <= at.radius
      end

      inside = Enum.count(shards, fn s -> Enum.any?(markers, &near?.(s.position, &1)) end)
      assert inside == 16, "#{inside} of 19 stand in the markers of step #{step.id}"
    end
  end

  # The same fault: "Stolen Munitions{p:Stolen Munitions}", a collectable (CreationTypeEnum 8), so an object.
  test "the Stolen Munitions of Guarding the Front stand in both Dreg camps" do
    assert {:ok, zone} = Store.get_creature_spawns(@crimson_badlands)
    refute Enum.any?(zone.creature_spawns, &(&1.creature_id == 36_211))
    crates = Enum.filter(zone.object_spawns, &(&1.creature_id == 36_211))
    assert Enum.uniq(for c <- crates, do: {c.entity_type, c.display_info}) == [{8, 28_039}]

    # Megatech Station, where the steps of 7463 (Exile) and 7467 (Dominion) have their two markers, and the Megatech
    # Shield Generator north of it.
    {station, generator} = Enum.split_with(crates, fn %{position: [_x, _y, z]} -> z < -28_000 end)
    assert {length(station), length(generator)} == {29, 31}

    for step <- [13_496, 13_504] do
      {:ok, step} = Store.get(:quest_objectives, step)
      {:ok, west} = Store.get(:world_locations, step.worldLocationsIdIndicator00)
      {:ok, east} = Store.get(:world_locations, step.worldLocationsIdIndicator01)

      near? = fn [x, _y, z], at ->
        :math.sqrt(:math.pow(x - at.position0, 2) + :math.pow(z - at.position2, 2)) <= at.radius
      end

      inside = Enum.count(station, &(near?.(&1.position, west) or near?.(&1.position, east)))
      assert inside == 28, "#{inside} of 29 stand in the markers of step #{step.id}"
    end

    # Where a recording shows one on a platform and not on the ground under it: by Control Panel Beta, by the Radar Dish
    # Control Panel and on the eastern landing pad.
    for {x, y, z} <- [
          {-22_507, -933.8, -28_545},
          {-22_584, -931.1, -27_418},
          {-22_630, -945.2, -28_465}
        ] do
      assert [_crate] = Enum.filter(crates, &(&1.position == [x * 1.0, y, z * 1.0]))
    end
  end

  # The same fault left the Augmented Aurin ("Augmented Aurin{p:Augmented Aurin}") out of "Timely Observations" (7090
  # Dominion, 7091 Exile, #3940), whose reward pane names four kinds of Augmented (TargetGroup 4075). The lab has three
  # zone names, and the import gave it the other three kinds once for each: 82 units, 56 of all four in the west room,
  # where a recording names nine (https://www.youtube.com/watch?v=ZkX6_zUPNNc&t=751, 12:31 to 12:34).
  test "one or two Augmented stand at a place of the Kinetic Enhancement Lab, of all four kinds" do
    {:ok, %{type: 1, data0: a, data1: b, data2: aurin, data3: c}} =
      Store.get(:target_groups, 4075)

    assert aurin == 34_083
    assert {:ok, zone} = Store.get_creature_spawns(@northern_wastes)
    lab = Enum.filter(zone.creature_spawns, &(&1.creature_id in [a, b, aurin, c]))

    away = fn %{position: [x, y, z]}, %{position: [x2, y2, z2]} ->
      :math.sqrt(:math.pow(x - x2, 2) + :math.pow(y - y2, 2) + :math.pow(z - z2, 2))
    end

    # Never more than two together, and nobody in another.
    for s <- lab do
      near = for o <- lab, o != s, away.(o, s) < 12.0, do: away.(o, s)
      assert length(near) <= 1, "#{length(near)} others within 12 m of #{inspect(s.position)}"
      assert Enum.all?(near, &(&1 > 1.9)), "#{inspect(s.position)}: #{inspect(near)} m"
    end

    # The west, the middle and the east room.
    rooms =
      Enum.frequencies_by(lab, fn %{position: [x, _y, _z]} ->
        cond do
          x < -28_800 -> :west
          x < -28_640 -> :middle
          true -> :east
        end
      end)

    assert rooms == %{west: 11, middle: 4, east: 5}
    assert Enum.frequencies_by(lab, & &1.creature_id) == %{a => 7, b => 4, aurin => 4, c => 5}

    # Those in the corners of the middle room keep their place in the recording (8:58 to 13:26): none has a walk.
    for %{creature_id: id, position: [x, y, z]} <- lab, x > -28_800 and x < -28_640 do
      assert IdleWander.get(@northern_wastes, id, {x, y, z}) == nil, "#{id} walks from #{x}, #{z}"
    end

    aurins = Enum.filter(lab, &(&1.creature_id == aurin))
    assert Enum.uniq(for s <- aurins, do: {s.faction1, s.faction2}) == [{1067, 1067}]
    {:ok, looks} = Store.get(:creature_display_groups, 28_305)
    displays = for [display, _weight] <- looks.entries, do: display
    assert Enum.all?(aurins, &(&1.display_info in displays))
  end

  # "Station Optimization" (9396): ten of the bays. Its Eldan Support Construct (58865) had a spawn on eight of the bays'
  # places; the scan of a bay brings it (BezgelorWorld.Scripts.StationOptimization), so it has none.
  test "the Eldan Maintenance Construct Bays stand all over Star-Comm Basin, without a construct on them" do
    assert {:ok, zone} = Store.get_creature_spawns(@star_comm_basin)
    bays = Enum.filter(zone.creature_spawns, &(&1.creature_id == 58_829))
    assert length(bays) == 19

    # On one of the basin's two floors, in the client's own look.
    floors = Enum.uniq(for %{position: [_, y, _]} <- bays, do: y)
    assert Enum.sort(floors) == [-1091.0, -1080.9]
    assert Enum.uniq(for b <- bays, do: {b.display_info, b.faction1}) == [{29_324, 219}]
    refute Enum.any?(zone.creature_spawns ++ zone.object_spawns, &(&1.creature_id == 58_865))

    # Nothing else stands on one (a player's campfire did).
    for %{position: [x, _, z]} <- bays, %{position: [x2, _, z2]} = s <- zone.creature_spawns do
      assert s.creature_id == 58_829 or
               :math.sqrt(:math.pow(x - x2, 2) + :math.pow(z - z2, 2)) > 2.0,
             "#{s.creature_id} stands on the bay at #{x}, #{z}"
    end
  end

  # "Moodie Mash" (7083 and 7084) counts the Risen Aurin (33988) as it does the Risen Granok (33978), and recordings show
  # about as many of one as of the other. A Released Granok (34133) or Aurin (34134) is the ghost a Risen leaves for some
  # seconds as it dies (BezgelorWorld.Scripts.ReleasedExiles), so neither has a spawn.
  test "the Risen Aurin stand in the Ghostpyre Plains, and no Released one does" do
    assert {:ok, zone} = Store.get_creature_spawns(@northern_wastes)
    aurins = Enum.filter(zone.creature_spawns, &(&1.creature_id == 33_988))
    assert length(aurins) == 14
    assert Enum.count(zone.creature_spawns, &(&1.creature_id == 33_978)) == 14
    refute Enum.any?(zone.creature_spawns, &(&1.creature_id in [34_133, 34_134]))

    # In the client's own looks, hostile, and nobody in another.
    {:ok, looks} = Store.get(:creature_display_groups, 28_470)
    displays = for [display, _weight] <- looks.entries, do: display
    assert Enum.all?(aurins, &(&1.display_info in displays and &1.faction1 == 1079))

    for %{position: [x, _, z]} = a <- aurins,
        %{position: [x2, _, z2]} = o <- zone.creature_spawns,
        o != a do
      assert :math.sqrt(:math.pow(x - x2, 2) + :math.pow(z - z2, 2)) > 1.0,
             "#{o.creature_id} stands in the Risen Aurin at #{x}, #{z}"
    end
  end

  # The robots of the lab (Eldan Eradication, 7077 and 7078, TargetGroup 4085) had the same fault: 68 units, two or three to
  # a corner of the middle room. The recording above names them with their distance: a KE-42 Guardian by itself, KE-19
  # Watchers in threes, or two about a KE-73 Enhancer, and one robot beside the Augmented of each corner.
  test "the robots of the Kinetic Enhancement Lab stand as the recording shows them" do
    {guardian, watcher, enhancer, kel} = {33_986, 50_043, 33_987, 34_159}
    assert {:ok, zone} = Store.get_creature_spawns(@northern_wastes)
    below = Enum.filter(zone.creature_spawns, fn %{position: [_x, y, _z]} -> y < -800 end)
    of = fn id -> Enum.filter(below, &(&1.creature_id == id)) end

    away = fn %{position: [x, _, z]}, %{position: [x2, _, z2]} ->
      :math.sqrt(:math.pow(x - x2, 2) + :math.pow(z - z2, 2))
    end

    near = fn units, spot, reach ->
      Enum.filter(units, &(&1 != spot and away.(&1, spot) < reach))
    end

    at = fn x, z -> %{position: [x, 0, z]} end

    for g <- of.(guardian) do
      assert near.(of.(guardian), g, 20.0) == [], "two Guardians at #{inspect(g.position)}"
    end

    robots = of.(guardian) ++ of.(watcher) ++ of.(enhancer)

    for {x, z} <- [{-28_745, -29_640}, {-28_734, -29_602}, {-28_692, -29_601}, {-28_691, -29_650}] do
      beside = for r <- near.(robots, at.(x, z), 15.0), do: r.creature_id
      assert length(beside) == 1, "beside the Augmented of #{inspect({x, z})}: #{inspect(beside)}"
      assert hd(beside) in [watcher, enhancer]
    end

    for w <- of.(watcher), o <- near.(robots, w, 2.0) do
      flunk("#{inspect(w.position)} and #{inspect(o.position)} stand in each other")
    end

    places =
      for {x, z} <- [{-28_773, -29_569}, {-28_671, -29_561}, {-28_716, -29_565}] do
        Enum.frequencies_by(near.(robots, at.(x, z), 12.0), & &1.creature_id)
      end

    assert places == [%{watcher => 3}, %{watcher => 3}, %{watcher => 2, enhancer => 1}]
    assert {length(of.(guardian)), length(of.(watcher)), length(of.(enhancer))} == {17, 15, 10}

    # All in the middle room keep their place in the recording but two Guardians: nobody else has a walk.
    middle = for %{position: [x, _y, _z]} = r <- robots, x > -28_800 and x < -28_640, do: r
    assert length(middle) == 8 + 4 + 9

    for %{creature_id: id, position: [x, y, z]} <- middle,
        {round(x), round(z)} not in [{-28_747, -29_576}, {-28_675, -29_590}] do
      assert IdleWander.get(@northern_wastes, id, {x, y, z}) == nil, "#{id} walks from #{x}, #{z}"
    end

    # Its room is WorldLocation2 26569 (radius 50 m), and it is one of a kind.
    assert [%{position: [x, _y, z]}] =
             Enum.filter(zone.creature_spawns, &(&1.creature_id == kel))

    assert away.(at.(x, z), at.(-28_718, -29_449)) < 50.0
  end

  test "a captured world is still the captured one" do
    # Whitevale (51) is in creature_spawns.json; the Jabbithole file holds no world of its own.
    assert {:ok, zone} = Store.get_creature_spawns(51)
    assert length(zone.creature_spawns) > 1_000
  end

  test "the file names its provenance" do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/creature_spawns_jabbithole.json")
    doc = path |> File.read!() |> Jason.decode!()
    assert doc["provenance"] == "derived"
    assert doc["basis"] =~ "Jabbithole"
    worlds = [@farside, @northern_wastes, @star_comm_basin, @crimson_badlands]
    assert Enum.map(doc["zone_spawns"], & &1["world_id"]) == worlds
    assert Enum.all?(doc["skipped"], &(Map.get(&1, "world_id", @farside) in worlds))
  end

  test "a name several units share does not put the wrong one there" do
    # The archive does not name a creature's Creature2 row, and the import took the lowest id: 9875 for the Supply
    # Crates beside two holdouts, Tract 2's Meteorite Fall 45161 for Tract 1's 45961 in Bio-Dome 4, and the Thayd sim
    # core's Transimulator Interface 53480 for the adventure hub's 70221, which quest 9956 has markers for.
    {:ok, farside} = Store.get_creature_spawns(@farside)
    {:ok, basin} = Store.get_creature_spawns(@star_comm_basin)

    z = fn unit ->
      for %{creature_id: ^unit, position: [_, _, z]} <- farside.object_spawns, do: z
    end

    assert z.(45_161) != [] and Enum.all?(z.(45_161), &(&1 < -2976.0))
    assert z.(45_961) != [] and Enum.all?(z.(45_961), &(&1 > -2976.0))
    refute 9_875 in MapSet.new(farside.creature_spawns, & &1.creature_id)
    refute 53_480 in MapSet.new(basin.creature_spawns, & &1.creature_id)
  end
end
