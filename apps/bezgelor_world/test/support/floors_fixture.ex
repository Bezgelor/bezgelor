defmodule BezgelorWorld.FloorsFixture do
  @moduledoc """
  Writes a floors file (`<Map>.bzf`, the layout `tools/terrain/extract_floors.py`
  writes and `BezgelorData.Floors` reads) for tests: the whole 32 m cell under
  `{x, z}` has the surfaces `heights`, upwards (`{y, :terrain}`: the terrain, as
  in the file of a map without a terrain file). No other cell was read.
  """

  def write(dir, map, {x, z}, heights) do
    File.mkdir_p!(dir)
    {tx, tz} = {floor(x) + 64 * 512, floor(z) + 64 * 512}
    grid_at = 8 + 128 * 128 * 4

    raw =
      for h <- heights do
        case h do
          {y, :terrain} -> round((y + 2048) * 8) + 0x8000
          y -> round((y + 2048) * 8)
        end
      end

    cell =
      :zlib.compress([
        :binary.copy(<<length(raw)>>, 1024),
        :binary.copy(for(h <- raw, into: <<>>, do: <<rem(h, 256)>>), 1024),
        :binary.copy(for(h <- raw, into: <<>>, do: <<div(h, 256)>>), 1024)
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

  defp offsets(number, count, at) do
    for i <- 0..(count - 1), into: <<>>, do: <<if(i == number, do: at, else: 0)::little-32>>
  end
end
