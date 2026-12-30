defmodule BezgelorData.StoreJabbitholeSpawnsTest do
  @moduledoc """
  Farside (world 1421), the Northern Wastes (1658), Star-Comm Basin (2979) and the Crimson Badlands (2997) have
  no NexusForever capture. Their spawns come
  from the Jabbithole archive's sightings (`creature_spawns_jabbithole.json`, derived, written by
  `tools/spawn_importer/jabbithole_spawns.py`) and the store adds them to the captured worlds.
  """
  use ExUnit.Case

  alias BezgelorData.Store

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

    assert Enum.sort(at_landing) == [
             {36_023, 171},
             {62_316, 171},
             {62_316, 171},
             {62_316, 171},
             {62_316, 171}
           ]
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
  # Dominion, 7091 Exile, #3940), whose reward pane names four kinds of Augmented (TargetGroup 4075).
  test "all four kinds of Augmented stand in the Kinetic Enhancement Lab" do
    {:ok, %{type: 1, data0: a, data1: b, data2: aurin, data3: c}} =
      Store.get(:target_groups, 4075)

    assert aurin == 34_083
    assert {:ok, zone} = Store.get_creature_spawns(@northern_wastes)
    of = fn ids -> Enum.filter(zone.creature_spawns, &(&1.creature_id in ids)) end
    aurins = of.([aurin])
    assert length(aurins) == 7
    assert Enum.uniq(for s <- aurins, do: {s.faction1, s.faction2}) == [{1067, 1067}]
    {:ok, looks} = Store.get(:creature_display_groups, 28_305)
    displays = for [display, _weight] <- looks.entries, do: display
    assert Enum.all?(aurins, &(&1.display_info in displays))

    away = fn [x, y, z], [x2, y2, z2] ->
      :math.sqrt(:math.pow(x - x2, 2) + :math.pow(y - y2, 2) + :math.pow(z - z2, 2))
    end

    # Each stands on the floor the others stand on, among them and in nobody.
    for s <- aurins do
      nearest = [a, b, c] |> of.() |> Enum.map(&away.(&1.position, s.position)) |> Enum.min()
      assert nearest > 1.9 and nearest < 15.0, "#{inspect(s.position)}: #{Float.round(nearest, 1)} m"
    end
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
