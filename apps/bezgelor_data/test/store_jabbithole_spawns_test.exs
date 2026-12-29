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

  test "what an ability or a player makes for a while is no permanent spawn" do
    # The archive listed them as creatures: the anchor of a Tether (33916), a warbot's Anchor (63139), a spiked
    # mine (65147), a vortex (62275), a Settler's campfire (28142) and travel speed station (25857), a Soldier's
    # supply drop (59334). The server makes each when the ability is cast or the station built.
    made = MapSet.new([33_916, 63_139, 65_147, 62_275, 28_142, 25_857, 59_334])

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

    assert Enum.sort(at_landing) == [{36_023, 171}, {62_316, 171}, {62_316, 171}, {62_316, 171}, {62_316, 171}]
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
