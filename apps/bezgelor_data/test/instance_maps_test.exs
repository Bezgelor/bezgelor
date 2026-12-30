defmodule BezgelorData.InstanceMapsTest do
  @moduledoc """
  The map levels of the instance worlds, the world to image rule and the level
  of a position. Needs the client tables (MapZone, WorldLocation2, WorldZone).
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{InstanceMaps, Instances}

  @pve ~w(dungeon adventure expedition raid)a

  @skullcano 1263
  @skullcano_island 20
  @molten_cavern 72
  @golden_cave 73

  defp instance_worlds do
    for i <- Instances.all(), Instances.kind(i) in @pve, uniq: true, do: i["world_id"]
  end

  test "the instances have 103 levels, each with a folder and a size" do
    levels = Enum.flat_map(instance_worlds(), &InstanceMaps.levels/1)

    # (one of them the SuperMall's, world 3094, and five the expeditions of the housing plots)
    assert length(levels) == 103
    assert Enum.all?(levels, &(&1.folder != "" and &1.side > 0))
  end

  test "top-level maps come first" do
    assert [
             %{id: @skullcano_island, folder: "SkullcanoIsland", parent_id: 0},
             %{id: @molten_cavern},
             %{id: @golden_cave}
           ] =
             InstanceMaps.levels(@skullcano)
  end

  test "a level's image is the square around its hex rectangle" do
    # SkullcanoIsland: hexes 652..697 by 569..589, wider than tall.
    [island | _] = InstanceMaps.levels(@skullcano)

    assert island.side == 46 * 48.0
    assert_in_delta elem(island.center, 0), -368.0, 0.001
    assert InstanceMaps.to_image(island, island.center) == {0.5, 0.5}
    assert {u, _} = InstanceMaps.to_image(island, {652 * 48 - 32_768, 0})
    assert_in_delta u, 0.0, 1.0e-9
  end

  test "image to world and back returns the position on every level" do
    for world <- instance_worlds(),
        level <- InstanceMaps.levels(world),
        point <- [{0.0, 0.0}, {512.25, -977.5}, {-3_000.0, 4_100.75}] do
      {x, z} = InstanceMaps.to_world(level, InstanceMaps.to_image(level, point))

      assert_in_delta x, elem(point, 0), 0.1
      assert_in_delta z, elem(point, 1), 0.1
    end
  end

  test "a world with one level puts everything on it" do
    assert [%{id: only}] = InstanceMaps.levels(382)
    assert InstanceMaps.level_of(382, {9_999.0, 0.0, 9_999.0}) == {:ok, only}
  end

  test "a cave under the island is told apart by height" do
    for {zone, level} <- [{1270, @molten_cavern}, {1692, @golden_cave}] do
      location =
        Enum.find(BezgelorData.world_locations_for_zone(zone), &(&1.worldId == @skullcano))

      position = {location.position0, location.position1, location.position2}

      assert InstanceMaps.level_of(@skullcano, position) == {:ok, level}
    end
  end

  test "a position near no location of a level is unknown" do
    assert InstanceMaps.level_of(@skullcano, {20_000.0, 0.0, 20_000.0}) == :unknown
    assert InstanceMaps.level_of(999_999, {0.0, 0.0, 0.0}) == :unknown
  end

  test "most spawns of the instances have a level" do
    results =
      for i <- Instances.all(),
          Instances.kind(i) in @pve,
          spawn <- Instances.spawns(i, :normal),
          do: InstanceMaps.level_of(i["world_id"], spawn.position)

    unknown = Enum.count(results, &(&1 == :unknown))

    # 135 of about 3,750 when this was written; a jump means the rule or data broke.
    assert length(results) > 3_000
    assert unknown / length(results) < 0.05
  end

  describe "image_path/1" do
    setup do
      dir =
        Path.join(System.tmp_dir!(), "bezgelor_maps_test_#{System.unique_integer([:positive])}")

      File.mkdir_p!(Path.join(dir, "maps"))
      File.write!(Path.join([dir, "maps", "SkullcanoIsland.png"]), "png")
      File.write!(Path.join(dir, "secret.png"), "png")
      previous = Application.get_env(:bezgelor_data, :extracted_dir)
      Application.put_env(:bezgelor_data, :extracted_dir, dir)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_data, :extracted_dir, previous),
          else: Application.delete_env(:bezgelor_data, :extracted_dir)

        File.rm_rf!(dir)
      end)

      %{dir: dir}
    end

    test "finds an extracted image", %{dir: dir} do
      assert InstanceMaps.image_path("SkullcanoIsland") ==
               {:ok, Path.join([dir, "maps", "SkullcanoIsland.png"])}
    end

    test "is an error when it was not extracted" do
      assert InstanceMaps.image_path("StormtalonLair") == :error
    end

    test "refuses a name that leaves the maps directory" do
      assert InstanceMaps.image_path("../secret") == :error
    end
  end
end
