defmodule BezgelorWorld.FloorsFixture do
  @moduledoc """
  Writes a floors file (`<Map>.bzf`, the layout `tools/terrain/extract_floors.py`
  writes and `BezgelorData.Floors` reads) for tests: the whole 32 m cell under
  `{x, z}` has the surfaces `heights`, upwards (`{y, :terrain}`: the terrain, as
  in the file of a map without a terrain file). `heights` may be a function that
  gives them for each 1 m square, by its lower `x` and `z` (a ramp, an edge).
  No other cell was read.
  """

  def write(dir, map, at, heights) when is_list(heights),
    do: write(dir, map, at, fn _x, _z -> heights end)

  def write(dir, map, {x, z}, heights) when is_function(heights, 2) do
    File.mkdir_p!(dir)
    {tx, tz} = {floor(x) + 64 * 512, floor(z) + 64 * 512}
    grid_at = 8 + 128 * 128 * 4
    {x0, z0} = {floor(x) - rem(tx, 32), floor(z) - rem(tz, 32)}

    squares =
      for dz <- 0..31, dx <- 0..31 do
        for h <- heights.(x0 + dx, z0 + dz) do
          case h do
            {y, :terrain} -> round((y + 2048) * 8) + 0x8000
            y -> round((y + 2048) * 8)
          end
        end
      end

    raw = Enum.concat(squares)

    cell =
      :zlib.compress([
        for(square <- squares, into: <<>>, do: <<length(square)>>),
        for(h <- raw, into: <<>>, do: <<rem(h, 256)>>),
        for(h <- raw, into: <<>>, do: <<div(h, 256)>>)
      ])

    File.write!(Path.join(dir, map <> ".bzf"), [
      "BZFL",
      <<1::little-32>>,
      offsets(div(tz, 512) * 128 + div(tx, 512), 128 * 128, grid_at),
      offsets(div(rem(tz, 512), 32) * 16 + div(rem(tx, 512), 32), 256, grid_at + 1024),
      <<byte_size(cell)::little-32>>,
      cell
    ])
  end

  @doc "A terrain file (`<Map>.bzt`, what `BezgelorData.Terrain` reads): flat at `height` in the 512 m square under `{x, z}`."
  def write_terrain(dir, map, {x, z}, height) do
    File.mkdir_p!(dir)
    grid_at = 8 + 128 * 128 * 4
    grid = div(floor(z) + 64 * 512, 512) * 128 + div(floor(x) + 64 * 512, 512)
    cell = :binary.copy(<<round((height + 2048) * 8)::little-16>>, 289)

    File.write!(Path.join(dir, map <> ".bzt"), [
      "BZTR",
      <<1::little-32>>,
      offsets(grid, 128 * 128, grid_at),
      for(i <- 0..255, do: <<grid_at + 1024 + i * 578::little-32>>),
      :binary.copy(cell, 256)
    ])
  end

  # One area of the map (grid gx, gz) whose 16 x 16 cells all have heights `fun.(x, z)`
  # at world coordinates (the layout of BezgelorData.Terrain).
  def write_map(dir, map, gx, gz, fun) do
    File.mkdir_p!(dir)
    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4
    cell_bytes = 17 * 17 * 2

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == gz * 128 + gx, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * cell_bytes::little-32>>

    cells =
      for cz <- 0..15, cx <- 0..15, into: <<>> do
        for vz <- 0..16, vx <- 0..16, into: <<>> do
          x = (gx - 64) * 512 + cx * 32 + vx * 2
          z = (gz - 64) * 512 + cz * 32 + vz * 2
          <<round((fun.(x, z) + 2048) * 8)::little-16>>
        end
      end

    File.write!(Path.join(dir, map <> ".bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      cells
    ])
  end

  defp offsets(number, count, at) do
    for i <- 0..(count - 1), into: <<>>, do: <<if(i == number, do: at, else: 0)::little-32>>
  end
end
