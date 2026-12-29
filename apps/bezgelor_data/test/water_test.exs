defmodule BezgelorData.WaterTest do
  @moduledoc """
  Depth under water (`BezgelorData.Water`) from a `.bzw` file: the layout
  `tools/terrain/extract_terrain.py` writes. With the generated Western file present, also the
  place of a player's report.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  alias BezgelorData.Water

  @tmp Path.join(System.tmp_dir!(), "bezgelor_water_test_#{System.unique_integer([:positive])}")

  # One area (the world's origin) whose cell (0, 0) holds `surfaces`, each the heights of the corners
  # {0, 0}, {32, 0}, {0, 32} and {32, 32} of a square of two triangles.
  defp write_map(map, surfaces) do
    vertices =
      for heights <- surfaces,
          {y, {x, z}} <- Enum.zip(heights, [{0, 0}, {32, 0}, {0, 32}, {32, 32}]),
          into: <<>>,
          do: <<x::little-float-32, y::little-float-32, z::little-float-32>>

    triangles =
      for {_, n} <- Enum.with_index(surfaces),
          i <- [0, 1, 2, 1, 3, 2],
          into: <<>>,
          do: <<n * 4 + i::little-16>>

    write_cell(map, vertices, triangles)
  end

  # A map whose only water is one cell of these vertices (12 bytes each) and triangles (6 bytes each):
  # cell {cx, cz} of area {gx, gz}, the world's origin unless said otherwise.
  defp write_cell(map, vertices, triangles, {gx, gz} \\ {64, 64}, {cx, cz} \\ {0, 0}) do
    File.mkdir_p!(@tmp)
    grid_at = 8 + 128 * 128 * 4
    cell_at = grid_at + 256 * 4
    index = gz * 128 + gx
    cell = cz * 16 + cx

    File.write!(Path.join(@tmp, map <> ".bzw"), [
      "BZWT",
      <<1::little-32>>,
      :binary.copy(<<0::32>>, index),
      <<grid_at::little-32>>,
      :binary.copy(<<0::32>>, 128 * 128 - index - 1),
      :binary.copy(<<0::32>>, cell),
      <<cell_at::little-32>>,
      :binary.copy(<<0::32>>, 255 - cell),
      <<div(byte_size(vertices), 12)::little-16, div(byte_size(triangles), 6)::little-16>>,
      vertices,
      triangles
    ])
  end

  # A cell of `side` x `side` x 2 triangles whose surface is at height(x, z) in its corners.
  defp write_mesh(map, side, height) do
    step = 32 / side

    vertices =
      for z <- 0..side, x <- 0..side, into: <<>> do
        y = height.(x * step, z * step)
        <<x * step::little-float-32, y::little-float-32, z * step::little-float-32>>
      end

    triangles =
      for z <- 0..(side - 1), x <- 0..(side - 1), into: <<>> do
        n = z * (side + 1) + x

        for i <- [n, n + 1, n + side + 1, n + 1, n + side + 2, n + side + 1],
            into: <<>>,
            do: <<i::little-16>>
      end

    write_cell(map, vertices, triangles)
  end

  defp use_tmp do
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(@tmp)
    end)
  end

  describe "a file made here" do
    setup do
      use_tmp()
    end

    test "the depth is the way up to the surface, 0 above it" do
      write_map("Lake", [[-810.0, -810.0, -810.0, -810.0]])
      assert Water.map_depth("Lake", {5.0, -815.0, 20.0}) == {:ok, 5.0}
      assert Water.map_depth("Lake", {30.0, -811.0, 30.0}) == {:ok, 1.0}
      assert Water.map_depth("Lake", {5.0, -809.0, 20.0}) == {:ok, 0.0}
    end

    test "a river's surface slopes" do
      write_map("River", [[0.0, 32.0, 0.0, 32.0]])
      assert {:ok, depth} = Water.map_depth("River", {8.0, 0.0, 8.0})
      assert_in_delta depth, 8.0, 1.0e-4
      assert {:ok, depth} = Water.map_depth("River", {24.0, 0.0, 24.0})
      assert_in_delta depth, 24.0, 1.0e-4
    end

    test "under other water, the nearest surface above counts" do
      write_map("Cave", [[0.0, 0.0, 0.0, 0.0], [-50.0, -50.0, -50.0, -50.0]])
      assert Water.map_depth("Cave", {10.0, -51.0, 10.0}) == {:ok, 1.0}
      assert Water.map_depth("Cave", {10.0, -40.0, 10.0}) == {:ok, 40.0}
    end

    test "a finely cut surface answers everywhere, on the edges of its triangles and squares too" do
      # 7 x 7 squares (98 triangles) do not line up with the index's squares of 2 m; 40 x 40 do not either.
      for side <- [7, 16, 40] do
        write_mesh("Mesh#{side}", side, fn x, z -> x + 2 * z end)

        for x <- [0.0, 0.01, 1.99, 2.0, 7.3, 15.999, 16.0, 31.99],
            z <- [0.0, 0.01, 2.0, 4.571428, 9.6, 24.0, 31.99] do
          assert [_ | _] = heights = Water.surfaces("Mesh#{side}", x, z), "#{side}: #{x}, #{z}"
          for height <- heights, do: assert_in_delta(height, x + 2 * z, 1.0e-3)
        end
      end
    end

    test "a big cell answers as the same triangles do in small ones" do
      # Area {61, 66}, cell {5, 9}: x from -1376, z from 1312. Triangles of all sizes and shapes, some of
      # them thin, in a file of 200 and in files of 50, which are few enough to be tried one by one.
      :rand.seed(:exsss, {2476, 1, 1})
      {left, top} = {-1376.0, 1312.0}
      corner = fn -> {:rand.uniform() * 32, :rand.uniform() * 32} end

      triangles =
        for n <- 1..200 do
          {x, z} = corner.()
          reach = Enum.random([0.5, 4, 32])
          near = fn v -> min(max(v + (:rand.uniform() - 0.5) * reach, 0.0), 32.0) end

          for {px, pz} <- [{x, z}, {near.(x), near.(z)}, {near.(x), z}],
              do: {left + px, n, top + pz}
        end

      write = fn map, triangles ->
        vertices =
          for {x, y, z} <- List.flatten(triangles),
              into: <<>>,
              do: <<x::little-float-32, y::little-float-32, z::little-float-32>>

        numbers = for n <- 0..(length(triangles) * 3 - 1), into: <<>>, do: <<n::little-16>>
        write_cell(map, vertices, numbers, {61, 66}, {5, 9})
      end

      write.("Big", triangles)

      small =
        for {part, n} <- triangles |> Enum.chunk_every(50) |> Enum.with_index() do
          write.("Small#{n}", part)
          "Small#{n}"
        end

      # The corners and middles of the triangles, the lines between squares, and anywhere.
      middles =
        for [{ax, _, az}, {bx, _, bz}, {cx, _, cz}] <- triangles,
            do: {(ax + bx + cx) / 3, (az + bz + cz) / 3}

      points =
        for([{x, _, z} | _] <- triangles, do: {x, z}) ++
          middles ++
          for(n <- 0..15, do: {left + n * 2, top + elem(corner.(), 1)}) ++
          for(_ <- 1..300, {x, z} = corner.(), do: {left + x, top + z})

      wet =
        for {x, z} <- points do
          expected = small |> Enum.flat_map(&Water.surfaces(&1, x, z)) |> Enum.sort()
          assert Water.surfaces("Big", x, z) == expected, "#{x}, #{z}"
          expected
        end

      assert Enum.count(wet, &(length(&1) > 1)) > 100
    end

    test "a file that cannot be opened is tried again" do
      write_map("Locked", [[-10.0, -10.0, -10.0, -10.0]])
      path = Path.join(@tmp, "Locked.bzw")
      File.chmod!(path, 0o000)

      # (the superuser reads it all the same)
      if match?({:error, _}, File.open(path, [:read])),
        do: assert(Water.surfaces("Locked", 5.0, 20.0) == [])

      File.chmod!(path, 0o644)
      assert Water.surfaces("Locked", 5.0, 20.0) |> Enum.uniq() == [-10.0]
    end

    test "a cell is read once, and again when its file is replaced" do
      write_map("Pool", [[-10.0, -10.0, -10.0, -10.0]])
      assert Water.surfaces("Pool", 5.0, 20.0) |> Enum.uniq() == [-10.0]
      path = Path.join(@tmp, "Pool.bzw")
      %{size: size, mtime: mtime} = File.stat!(path, time: :posix)

      # The same size and time: the file is not opened again.
      File.write!(path, :binary.copy(<<0>>, size))
      File.touch!(path, mtime)
      assert Water.surfaces("Pool", 5.0, 20.0) |> Enum.uniq() == [-10.0]

      write_map("Pool", [[-20.0, -20.0, -20.0, -20.0]])
      File.touch!(path, mtime + 60)
      assert Water.surfaces("Pool", 5.0, 20.0) |> Enum.uniq() == [-20.0]
    end

    test "no water there, no file, or a file cut short is unknown" do
      write_map("Lake", [[-810.0, -810.0, -810.0, -810.0]])
      assert Water.map_depth("Lake", {40.0, -815.0, 5.0}) == :unknown
      assert Water.map_depth("Lake", {5000.0, -815.0, 5.0}) == :unknown
      assert Water.map_depth("Lake", {1.0e9, -815.0, 5.0}) == :unknown
      assert Water.map_depth("Nowhere", {5.0, -815.0, 5.0}) == :unknown
      assert Water.depth(nil, {5.0, -815.0, 5.0}) == :unknown

      path = Path.join(@tmp, "Lake.bzw")
      File.write!(path, binary_part(File.read!(path), 0, File.stat!(path).size - 4))
      assert Water.map_depth("Lake", {5.0, -815.0, 5.0}) == :unknown
    end
  end

  # Maiden Pool in Wilderrun, where a player reported it (GitHub #2476). Skipped without the generated file.
  test "the Maiden Pool's surface" do
    if File.regular?(Path.join(BezgelorData.Terrain.dir(), "Western.bzw")) do
      assert [surface] = Water.surfaces("Western", 1682.8, -2922.4) |> Enum.uniq_by(&round/1)
      assert_in_delta surface, -812.2, 0.1
    end
  end
end
