defmodule BezgelorData.TerrainTest do
  @moduledoc """
  Terrain heights (`BezgelorData.Terrain`) from a `.bzt` file: the layout
  `tools/terrain/extract_terrain.py` writes, NexusForever's triangle
  interpolation, and nil where there is no terrain. With the generated Eastern
  terrain present, also a check against the captured spawns.
  """
  use ExUnit.Case, async: false

  import Bitwise

  alias BezgelorData.Terrain

  @tmp Path.join(System.tmp_dir!(), "bezgelor_terrain_test_#{System.unique_integer([:positive])}")

  # A one-area map: grid (gx, gz), the cells in `cells` (default [{0, 0}]) with heights from
  # `fun.(cx, cz, vx, vz)` (or `fun.(vx, vz)` for the default cell), every other cell absent. The
  # vertices in `flagged` carry the client's flag bit (0x8000) on their raw value.
  def write_map(dir, map, gx, gz, fun, flagged \\ [], cells \\ [{0, 0}]) do
    File.mkdir_p!(dir)
    grid_at = 8 + 128 * 128 * 4
    cell_at = grid_at + 256 * 4
    arity = :erlang.fun_info(fun, :arity) |> elem(1)

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == gz * 128 + gx, do: grid_at, else: 0)::little-32>>

    cell_index =
      for i <- 0..255,
          into: <<>>,
          do: <<if(div(i, 16) * 16 + rem(i, 16) in Enum.map(cells, fn {cx, cz} -> cz * 16 + cx end), do: cell_at + Enum.find_index(cells, fn {cx, cz} -> cz * 16 + cx == i end) * 17 * 17 * 2, else: 0)::little-32>>

    heights =
      for {cx, cz} <- cells, vz <- 0..16, vx <- 0..16, into: <<>> do
        h = if arity == 4, do: fun.(cx, cz, vx, vz), else: fun.(vx, vz)
        flag = if {vx, vz} in flagged, do: 0x8000, else: 0
        <<bor(round((h + 2048) * 8), flag)::little-16>>
      end

    File.write!(Path.join(dir, map <> ".bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      heights
    ])
  end

  setup do
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(@tmp)
    end)

    :ok
  end

  # Grid 72, 59 (x 4096..4608, z -2560..-2048): Galeras. Cell (0, 0) is x
  # 4096..4128, z -2560..-2528.
  test "height of a flat cell, nil outside it" do
    write_map(@tmp, "Flat", 72, 59, fn _, _ -> -855.5 end)

    assert_in_delta Terrain.height("Flat", 4100.0, -2550.0), -855.5, 0.001
    assert_in_delta Terrain.height("Flat", 4127.9, -2528.1), -855.5, 0.001
    # The next cell has no heightmap, the next grid isn't there.
    assert Terrain.height("Flat", 4130.0, -2550.0) == nil
    assert Terrain.height("Flat", 3000.0, -2550.0) == nil
    # Outside the 128 x 128 grids.
    assert Terrain.height("Flat", 40_000.0, 0.0) == nil
  end

  test "heights between vertices on the cell's two triangles (NexusForever MapFileCell)" do
    # A slope in x: 1 m per 2 m vertex, plus 0.5 m per vertex in z.
    write_map(@tmp, "Slope", 72, 59, fn vx, vz -> -800.0 + vx + vz * 0.5 end)

    # On a vertex.
    assert_in_delta Terrain.height("Slope", 4096.0 + 4, -2560.0 + 6), -800.0 + 2 + 1.5, 0.001
    # Halfway between vertices 0 and 1 in x (first triangle): planar.
    assert_in_delta Terrain.height("Slope", 4097.0, -2560.0), -799.5, 0.001
    # Upper triangle (sx + sz >= 1): still planar on a plane.
    assert_in_delta Terrain.height("Slope", 4097.5, -2558.5), -800.0 + 0.75 + 0.375, 0.001
  end

  # Eastern at {4126, -5730} (Northern Wilds): raw 43397 is 0x8000 + 10629, the ground at -719.375 m beside
  # neighbours at -713 to -723 m. Without the mask it reads 3376.625 m.
  test "the top bit of a raw height is a flag, not 4096 m of height" do
    write_map(@tmp, "Flagged", 72, 59, fn _, _ -> -719.375 end, [{2, 3}, {3, 3}])

    assert_in_delta Terrain.height("Flagged", 4096.0 + 4, -2560.0 + 6), -719.375, 0.001
    # Between a flagged and an unflagged vertex, and through heights/2 (line of sight's reader).
    assert_in_delta Terrain.height("Flagged", 4101.0, -2554.0), -719.375, 0.001
    assert [h] = Terrain.heights("Flagged", [{4102.5, -2553.5}])
    assert_in_delta h, -719.375, 0.001

    # At 100 m the raw value is 17184 (0x4320): bit 14 is height, so only the top bit may be masked.
    write_map(@tmp, "FlaggedHigh", 72, 59, fn _, _ -> 100.0 end, [{0, 0}])
    assert_in_delta Terrain.height("FlaggedHigh", 4096.0, -2560.0), 100.0, 0.001
  end

  test "heights/2 reads several points with one open, nil where there is no terrain" do
    write_map(@tmp, "Slope", 72, 59, fn vx, vz -> -800.0 + vx + vz * 0.5 end)

    assert [a, b, nil, nil] =
             Terrain.heights("Slope", [
               {4100.0, -2560.0 + 6},
               {4097.0, -2560.0},
               {4130.0, -2550.0},
               {40_000.0, 0.0}
             ])

    assert_in_delta a, Terrain.height("Slope", 4100.0, -2560.0 + 6), 0.001
    assert_in_delta b, -799.5, 0.001
    assert Terrain.heights("NoSuchMap", [{0.0, 0.0}]) == [nil]
  end

  test "a map without a file, a bad file" do
    assert Terrain.height("NoSuchMap", 0.0, 0.0) == nil

    File.mkdir_p!(@tmp)
    File.write!(Path.join(@tmp, "Bad.bzt"), "nope")
    assert Terrain.height("Bad", 0.0, 0.0) == nil
  end

  test "map_name/1 from World.assetPath" do
    assert Terrain.map_name(51) == "Eastern"
    assert Terrain.map_name(999_999) == nil
  end

  describe "the generated Eastern terrain" do
    # Needs the height files of tools/terrain/extract_terrain.py; the test helper
    # excludes :terrain when they are absent (BezgelorData.DataDir.test_tags/0).
    @describetag :terrain
    setup do
      # The module's setup points at its temporary maps; read the real ones here
      # (the module's on_exit restores the setting).
      Application.delete_env(:bezgelor_data, :terrain_dir)
      :ok
    end

    # Ground creatures stand on the terrain; the Pollinating Buzzbings of
    # Galeras (captured in flight) are well above it.
    test "captured ground spawns are on it, flyers above it" do
      {:ok, zone} = BezgelorData.Store.get_creature_spawns(51)

      above = fn id ->
        for %{creature_id: ^id, position: [x, y, z]} <- zone.creature_spawns,
            h = Terrain.height("Eastern", x, z),
            h != nil,
            do: y - h
      end

      # Every creature of world 51 with 20 spawns or more and no flyer or swimmer flag.
      ground =
        zone.creature_spawns
        |> Enum.frequencies_by(& &1.creature_id)
        |> Enum.filter(fn {id, n} ->
          n >= 20 and
            match?(
              {:ok, %{flags: f}} when (f &&& 0x1220) == 0,
              BezgelorData.Store.get_creature_full(id)
            )
        end)
        |> Enum.flat_map(fn {id, _} -> above.(id) end)

      on_terrain = Enum.count(ground, &(abs(&1) <= 0.5))
      assert on_terrain / length(ground) > 0.6

      buzzbings = above.(21_924)
      assert buzzbings != []
      assert Enum.all?(buzzbings, &(&1 > 2.0))
    end
  end
end
