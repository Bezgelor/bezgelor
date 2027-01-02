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

  test "nobody in a camp of Farside is an enemy of the camp's own side" do
    # Of several units with one name the archive's sightings had gone to a copy that fights the players who live there:
    # both sides' Warbots to the enemies of a housing challenge, the Dominion's Appearance Modificators and Caretakers
    # to the Exiles' ones, Belle Walker and Kezrek Warbringer to their hostile copies from elsewhere.
    {:ok, zone} = Store.get_creature_spawns(@farside)
    of = fn id -> Enum.filter(zone.creature_spawns, &(&1.creature_id == id)) end

    for enemy <- [40_344, 40_345, 43_669, 50_803],
        do: assert(of.(enemy) == [], "#{enemy} stands on Farside")

    # Each side's Warbots are in its half of the Alpha Complex, north and south of z -1540.
    exile = of.(45_815)
    dominion = of.(45_813)
    assert length(exile) == 7 and length(dominion) == 9

    assert Enum.all?(exile, fn %{position: [_, _, z], faction1: faction} ->
             faction == 171 and z > -1540
           end)

    assert Enum.all?(dominion, fn %{position: [_, _, z], faction1: faction} ->
             faction == 170 and z < -1540
           end)

    # The Modificator of each camp is the camp's.
    assert Enum.sort(for %{position: [_, _, z], faction1: 171} <- of.(51_913), do: round(z)) == [
             -5654,
             -1138,
             -1136
           ]

    assert Enum.sort(for %{position: [_, _, z], faction1: 170} <- of.(51_914), do: round(z)) == [
             -5194,
             -1938,
             -1933
           ]
  end

  test "the staff of the Alpha Complex's two camps is each camp's own" do
    # One name has a unit for each side ("Dominion - Flavor 1", "Exile - Flavor 1"); the archive names both alike.
    {:ok, zone} = Store.get_creature_spawns(@farside)
    of = fn id -> Enum.filter(zone.creature_spawns, &(&1.creature_id == id)) end

    away = fn %{position: [x, _, z]}, %{position: [x2, _, z2]} ->
      :math.sqrt(:math.pow(x - x2, 2) + :math.pow(z - z2, 2))
    end

    exile = [40_207, 40_209, 40_211, 46_149, 54_038, 54_044]
    dominion = [40_212, 40_215, 40_216, 46_154, 53_963, 53_964]

    for {warbot, own, own_side, others} <- [
          {45_815, exile, 171, dominion},
          {45_813, dominion, 170, exile}
        ] do
      beside = fn ids ->
        for id <- ids,
            unit <- of.(id),
            Enum.any?(of.(warbot), &(away.(unit, &1) < 100.0)),
            do: unit
      end

      assert length(beside.(own)) > 20
      assert Enum.all?(beside.(own), &(&1.faction1 == own_side))

      assert beside.(others) == [],
             "enemies in the camp of #{warbot}: #{inspect(for u <- beside.(others), do: {u.creature_id, u.position})}"
    end

    # The Eldan Probes are Farside's own, friendly to both sides; 18002 is Galeras's, of the Dominion's side.
    assert of.(18_002) == []

    # Eight in the two camps of the Alpha Complex ("AC Eldan Bot"), eight at Bio-Dome 4 ("Bio-Dome 4 Flavor").
    for probe <- [45_714, 46_167] do
      assert length(of.(probe)) == 8
      assert Enum.all?(of.(probe), &(&1.faction1 == 219))
    end

    # Three of the Settlers' Corporate Vendors are in a camp of the Dominion's, three in one of the Exiles'.
    assert Enum.sort(for %{position: [_, _, z], faction1: 170} <- of.(28_975), do: round(z)) == [
             -12_025,
             -5390,
             -5206
           ]

    assert Enum.sort(for %{position: [_, _, z], faction1: 171} <- of.(28_970), do: round(z)) == [
             -12_021,
             -5631,
             -5353
           ]
  end

  test "nobody of the other side stands in sight of a camp's guards on Farside" do
    {:ok, zone} = Store.get_creature_spawns(@farside)
    units = zone.creature_spawns ++ zone.object_spawns

    # The Dominion's guard and the Exiles' ("Farside - Tract 1"), who stand in every camp of the first tract.
    guards = for %{creature_id: id} = g when id in [40_359, 40_360] <- units, do: g
    assert length(guards) == 65

    # (Their sides are known: a row without one would let everybody pass.)
    side_of = fn id ->
      with {:ok, creature} <- Store.get_creature_full(id), do: side(creature[:factionId])
    end

    assert {side_of.(40_359), side_of.(40_360)} == {:dominion, :exile}

    # What belongs to no camp: the beacons of the Soldiers' holdouts, and the broken banners a Settler repairs, which the
    # archive has under one name for both sides.
    ours = [26_293, 26_306, 39_316, 39_440, 39_596]

    wrong =
      for %{position: [x, y, z]} = unit <- units,
          side = side_of.(unit.creature_id),
          side != nil and unit.creature_id not in ours,
          guard <- guards,
          [x2, y2, z2] = guard.position,
          :math.sqrt(:math.pow(x - x2, 2) + :math.pow(y - y2, 2) + :math.pow(z - z2, 2)) < 60.0,
          side_of.(guard.creature_id) != side,
          uniq: true,
          do: {unit.creature_id, unit.position}

    assert wrong == []
  end

  defp side(faction) when faction in [166, 170], do: :dominion
  defp side(faction) when faction in [167, 171], do: :exile
  defp side(_faction), do: nil

  test "a quest giver of Farside stands on the client's marker, and no second copy of him beside it" do
    # The archive's copy of another place (a hologram, a holdout's Rusty) stood on the marker and the giver 3 m off.
    {:ok, zone} = Store.get_creature_spawns(@farside)

    %{"spawns" => designed} =
      Application.app_dir(:bezgelor_data, "priv/data/designed_spawns.json")
      |> File.read!()
      |> Jason.decode!()

    name = fn id ->
      {:ok, creature} = Store.get(:creatures, id)
      Map.get(creature, :localizedTextIdName) || Map.fetch!(creature, :name_text_id)
    end

    for giver <- [
          27_404,
          27_780,
          27_787,
          37_901,
          38_211,
          38_212,
          38_213,
          38_215,
          38_532,
          38_533,
          45_786
        ] do
      # Artemis Zin (38212) has a second place in the zone; each of a giver's places is on a marker.
      spawns =
        Enum.filter(designed, &(&1["world_id"] == @farside and &1["creature_id"] == giver))

      assert spawns != [], "#{giver} has no spawn"

      for %{"position" => [x, _, z], "basis" => basis} <- spawns do
        [_, marker] = Regex.run(~r/WorldLocation2 (\d+)/, basis)
        {:ok, at} = Store.get(:world_locations, String.to_integer(marker))
        assert_in_delta x, at.position0, 0.01, "#{giver}"
        assert_in_delta z, at.position2, 0.01, "#{giver}"

        same =
          for %{creature_id: id, position: [x2, _, z2]} <- zone.creature_spawns,
              :math.sqrt(:math.pow(x - x2, 2) + :math.pow(z - z2, 2)) < 5.0,
              name.(id) == name.(giver),
              do: id

        assert same == [], "#{inspect(same)} beside #{giver}"
      end
    end
  end

  test "one Caretaker stands at each place that has a quest of his" do
    # The Exiles' giver of 7939 (37916) stood in the Caretakers of 8005 and 8787 to 8790 as well.
    {:ok, zone} = Store.get_creature_spawns(@farside)
    places = for %{creature_id: id, position: [x, _, z]} <- zone.creature_spawns, do: {id, x, z}

    %{"spawns" => designed} =
      Application.app_dir(:bezgelor_data, "priv/data/designed_spawns.json")
      |> File.read!()
      |> Jason.decode!()

    designed =
      for %{"world_id" => @farside, "creature_id" => id, "position" => [x, _, z]} <- designed,
          do: {id, x, z}

    for {quest, unit} <- [
          {7939, 37_916},
          {8005, 37_917},
          {8787, 45_786},
          {8788, 45_787},
          {8789, 45_788},
          {8790, 45_789}
        ] do
      {:ok, info} = Store.get_quest(quest)

      {:ok, at} =
        Store.get(
          :world_locations,
          info[:WorldLocation2IdReceiver] || info[:worldLocation2IdReceiver]
        )

      near =
        for {id, x, z} <- places ++ designed,
            id in [37_916, 37_917, 45_786, 45_787, 45_788, 45_789],
            :math.sqrt(:math.pow(x - at.position0, 2) + :math.pow(z - at.position2, 2)) < 10.0,
            do: id

      assert near == [unit], "the Caretaker of #{quest}"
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

  # The archive listed the plants a harvest brings out now and then ("Budding Stoutroot": "Harvesting -
  # Farming - Random Add") as creatures. They are neutral, so one that stands is a yellow dot on the
  # minimap; four recordings of the Beryl Forest and one of the Crimson Badlands show the farming nodes
  # without any.
  test "no plant that comes out of a harvest stands beside the farming nodes" do
    for world <- [@farside, @northern_wastes, @star_comm_basin, @crimson_badlands] do
      {:ok, zone} = Store.get_creature_spawns(world)

      farming =
        for %{creature_id: id} <- zone.creature_spawns ++ zone.object_spawns,
            {:ok, %{description: "" <> text}} <- [Store.get_creature_full(id)],
            text =~ "Harvesting - Farming",
            do: text

      adds = Enum.filter(farming, &(&1 =~ ~r/\bAdd\b/))
      assert Enum.frequencies(adds) == %{}, "world #{world}"
      assert length(farming) > 50, "world #{world} has lost its farming nodes"
    end
  end

  # The Beryl Forest (Farside, Bio-Dome 3), counted on the minimaps of four recordings, 2014 to 2018, both
  # sides (`UNSEEN` of the importer): the Fungal Spores stand where the archive has them; of the animals that
  # walk more than a quarter did not stand there.
  describe "the Beryl Forest" do
    setup do
      {:ok, zone} = Store.get_creature_spawns(@farside)

      places =
        for %{creature_id: id, position: [x, _y, z]} <- zone.creature_spawns,
            x > 1700 and x < 2150 and z > -1805 and z < -1210,
            do: {id, round(x), round(z)}

      %{places: places, counts: Enum.frequencies_by(places, &elem(&1, 0))}
    end

    test "nobody stands where the recordings show nobody", %{places: places} do
      # (at most 1 dot in the 570 to 610 frames of each of the first three, 4 in 586 at the last)
      gone = [
        {38_115, 1920, -1464},
        {61_766, 1887, -1481},
        {62_002, 1892, -1470},
        {38_127, 1873, -1445}
      ]

      assert Enum.filter(gone, &(&1 in places)) == []

      # (a dot in most of the frames)
      stays = [{19_193, 1885, -1462}, {38_115, 1921, -1573}, {38_115, 1933, -1499}]
      assert stays -- places == []
    end

    test "its quests keep their targets", %{counts: counts} do
      # "Alchemical Potential", "Destructive Potential" (7854, 7855): 32 Life Essences from these
      animals = [38_110, 38_115, 38_127, 38_136, 50_623, 61_766, 62_002]
      assert Enum.map(animals, &counts[&1]) == [24, 23, 12, 14, 8, 16, 8]

      # "A New Friend", "A Hungry Cub" (7862, 7863): 8 of the Timber ravenok
      assert Enum.map([38_112, 61_767, 61_972], &counts[&1]) == [13, 9, 9]

      # "Primal Vengeance", "Primal Aggression" (7864, 7865): the Banespore
      assert counts[38_719] == 3
    end

    test "the attackers of its Soldier holdout (2223) come with it, not before", %{counts: counts} do
      assert Map.take(counts, [39_219, 39_221, 39_229, 39_230, 43_517]) == %{}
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

  # GitHub #4490: the archive saw up to four kinds of plant at one place, and each got a node, one in the other. The live
  # game had one node at a place (of 4,994 captured ones of other worlds six spots have two within 3 m), and its kind changed.
  describe "a gathering place of Farside" do
    setup do
      {:ok, zone} = Store.get_creature_spawns(@farside)

      nodes =
        for s <- zone.creature_spawns ++ zone.object_spawns,
            %{tradeskill_id: trade} when trade in [13, 15, 18, 20] <- [
              BezgelorData.Tradeskills.harvest_node(s.creature_id)
            ],
            do: Map.put(s, :trade, trade)

      %{nodes: nodes}
    end

    test "has one node of a trade", %{nodes: nodes} do
      close =
        for {trade, [_ | _] = of} <- Enum.group_by(nodes, & &1.trade),
            {%{position: [x, y, z]} = a, i} <- Enum.with_index(of),
            %{position: [x2, y2, z2]} = b <- Enum.drop(of, i + 1),
            :math.sqrt((x - x2) ** 2 + (z - z2) ** 2) <= 10.0 and abs(y - y2) <= 20.0,
            do: {trade, a.creature_id, b.creature_id, round(x), round(z)}

      assert close == [], "#{length(close)} pairs, such as #{inspect(Enum.take(close, 5))}"
    end

    test "is still there, whatever grew on it", %{nodes: nodes} do
      # Farming 87, Mining 79, Survivalist 57 (no "Farside Tree - Disguise 1", which stood in each tree), Relic Hunter 79
      assert Enum.frequencies_by(nodes, & &1.trade) == %{20 => 87, 13 => 79, 15 => 57, 18 => 79}
      refute Enum.any?(nodes, &(&1.creature_id == 29_538))
    end

    test "has every kind the archive saw there", %{nodes: nodes} do
      kinds = fn x, z ->
        [node] = Enum.filter(nodes, &match?(%{position: [^x, _, ^z], trade: 20}, &1))
        assert node.creature_id in Enum.map(node.kinds, & &1.creature_id)
        Enum.map(node.kinds, &{&1.creature_id, &1.display_info, &1.weight})
      end

      # where the report was made: Coralscale, Logicleaf and the Overgrown ones
      assert kinds.(4299.0, -1378.0) ==
               [
                 {23_293, 24_922, 39_436},
                 {23_294, 24_932, 15_455},
                 {26_179, 24_932, 969},
                 {27_959, 24_922, 2_340}
               ]

      all = for %{kinds: kinds} <- nodes, k <- kinds, uniq: true, do: k.creature_id

      assert Enum.sort(all) ==
               [23_276, 23_278, 23_293, 23_294, 26_179, 27_267, 27_959, 27_970, 28_033, 31_811]
    end

    test "keeps the nodes of two trades beside each other", %{nodes: nodes} do
      for {x, z} <- [{1191, -1434}, {1972, -1333}] do
        near =
          for %{position: [a, _, b]} = s <- nodes,
              abs(a - x) <= 2 and abs(b - z) <= 2,
              do: s.trade

        assert Enum.sort(near) == [15, 20], "at #{x}, #{z}"
      end
    end
  end

  # The client draws a tree only when it is told its health, and the archive has none. The other nodes are drawn without it.
  test "every tree has its health and level, and no other gathering node has" do
    rows =
      for world <- [@farside, @northern_wastes, @star_comm_basin, @crimson_badlands],
          {:ok, zone} = Store.get_creature_spawns(world),
          s <- zone.creature_spawns ++ zone.object_spawns,
          %{tradeskill_id: trade} when trade in [13, 15, 18, 20] <- [BezgelorData.Tradeskills.harvest_node(s.creature_id)],
          do: {world, trade, s.creature_id, for(o <- s[:stat_overrides] || [], do: {o.stat_id, o.value})}

    {trees, others} = Enum.split_with(rows, &(elem(&1, 1) == 15))

    assert Enum.frequencies_by(trees, fn {world, _, tree, stats} -> {world, tree, stats} end) == %{
             {@farside, 29_536, [{0, 17_839.0}, {10, 30.0}]} => 57,
             {@northern_wastes, 24_861, [{0, 1_992.0}, {10, 8.0}]} => 15,
             {@star_comm_basin, 29_506, [{0, 1_992.0}, {10, 8.0}]} => 10,
             {@crimson_badlands, 29_548, [{0, 28_452.0}, {10, 42.0}]} => 44
           }

    assert length(others) == 962
    assert for({_, _, _, [_ | _]} = row <- others, do: row) == []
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
