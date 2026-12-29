defmodule BezgelorData.Floors do
  @moduledoc """
  The surfaces of buildings, platforms, bridges and props at a point of a world, from the client's own collision
  meshes: what `BezgelorData.Terrain`, the ground alone, does not have.

  `tools/terrain/extract_floors.py` writes them as one `<Map>.bzf` per map into the terrain directory
  (`BezgelorData.Terrain.dir/0`). It holds, for the 32 m cells within 64 m of a unit or of a captured flyer's patrol,
  the heights of the surfaces that look up at the middle of each 1 m square, floors above one another included
  (what is left out: the script's header). A height is within 1 m of the mesh at about nine
  points of ten; at an edge or on a steep rock it can be the neighbour's.

  The files are generated from a client installation and are not part of the repository. Where a map has no file, or
  the point lies outside its cells, `at/3` says `:unknown` and callers keep what they did without.

  A lookup opens the file, unpacks the whole cell (4 KB on average, up to 60 KB) and keeps nothing: it is for single
  events, not for ticks or lines of sight. Its callers are the death of a flyer (`BezgelorWorld.Zone.CorpseFall`), the death
  or knockback of a creature that walks on a prop (`BezgelorProtocol.Packets.World.ServerEntityCreate.rest_mode/2`) and a
  press of the Medic's Rejuvenator (`BezgelorWorld.Spell.Traps`), one lookup for each of its 15 metres.
  """

  require Logger

  alias BezgelorData.Terrain

  @magic "BZFL"
  @version 1
  @grids 128
  @origin 64
  @grid_size 512
  @cell_size 32
  @squares @cell_size * @cell_size
  # The top bit of a height: the terrain, in cells that were read while the map had no terrain file.
  @terrain 0x8000
  # The offset of a cell that was read and has no surface.
  @nothing 1

  @typedoc "A height, and whether it is a floor (of a building or a prop) or the terrain."
  @type surface :: {float(), :floor | :terrain}

  @doc """
  All surfaces over and under `{x, z}` in world `world_id`, upwards; `:unknown` where there is no file that can be used,
  or the point is outside its cells.
  """
  @spec at(non_neg_integer(), number(), number()) :: [surface()] | :unknown
  def at(world_id, x, z) do
    case Terrain.map_name(world_id) do
      nil -> :unknown
      map -> levels(map, x, z)
    end
  end

  @doc "As `at/3`, on map `map` (`\"NewCentral\"`)."
  @spec levels(String.t(), number(), number()) :: [surface()] | :unknown
  def levels(map, x, z) when is_binary(map) and is_number(x) and is_number(z) do
    tx = floor(x) + @origin * @grid_size
    tz = floor(z) + @origin * @grid_size

    if tx in 0..(@grids * @grid_size - 1) and tz in 0..(@grids * @grid_size - 1) do
      path = Path.join(Terrain.dir(), map <> ".bzf")

      case read_cell(path, tx, tz) do
        {:ok, cell} ->
          square(cell, rem(tz, @cell_size) * @cell_size + rem(tx, @cell_size))

        :nothing ->
          []

        :not_read ->
          :unknown

        {:error, reason} ->
          unusable(map, path, reason)
          :unknown
      end
    else
      :unknown
    end
  end

  defp read_cell(path, tx, tz) do
    case :file.open(String.to_charlist(path), [:read, :raw, :binary]) do
      {:ok, fd} ->
        try do
          read_cell_at(fd, tx, tz)
        after
          :file.close(fd)
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp read_cell_at(fd, tx, tz) do
    grid = div(tz, @grid_size) * @grids + div(tx, @grid_size)
    cell = div(rem(tz, @grid_size), @cell_size) * 16 + div(rem(tx, @grid_size), @cell_size)

    with {:ok, <<@magic, @version::little-32>>} <- :file.pread(fd, 0, 8),
         {:ok, grid_at} when grid_at > 0 <- read_u32(fd, 8 + grid * 4),
         {:ok, cell_at} when cell_at > @nothing <- read_u32(fd, grid_at + cell * 4),
         {:ok, size} <- read_u32(fd, cell_at),
         {:ok, <<packed::binary-size(^size)>>} <- :file.pread(fd, cell_at + 4, size) do
      unpack(packed)
    else
      {:ok, 0} -> :not_read
      {:ok, @nothing} -> :nothing
      {:ok, <<_::binary-size(8)>>} -> {:error, :bad_version}
      {:error, reason} -> {:error, reason}
      _ -> {:error, :cut_short}
    end
  end

  defp read_u32(fd, offset) do
    case :file.pread(fd, offset, 4) do
      {:ok, <<value::little-32>>} -> {:ok, value}
      _ -> {:error, :cut_short}
    end
  end

  # The number of heights of each square, all low bytes, all high bytes.
  defp unpack(packed) do
    <<counts::binary-size(@squares), heights::binary>> = :zlib.uncompress(packed)
    number = for <<n <- counts>>, reduce: 0, do: (sum -> sum + n)
    <<low::binary-size(^number), high::binary-size(^number)>> = heights
    {:ok, {counts, low, high}}
  rescue
    _ in [ErlangError, MatchError] -> {:error, :bad_cell}
  end

  defp square({counts, low, high}, number) do
    before = for <<n <- binary_part(counts, 0, number)>>, reduce: 0, do: (sum -> sum + n)

    case :binary.at(counts, number) do
      0 ->
        []

      n ->
        for i <- before..(before + n - 1),
            do: level(:binary.at(low, i) + 256 * :binary.at(high, i))
    end
  end

  defp level(raw) when raw >= @terrain, do: {(raw - @terrain) / 8 - 2048, :terrain}
  defp level(raw), do: {raw / 8 - 2048, :floor}

  # Logged once per map and reason, as `BezgelorData.Terrain` does.
  defp unusable(map, path, reason) do
    key = {__MODULE__, :unusable, map}

    if :persistent_term.get(key, nil) != reason do
      :persistent_term.put(key, reason)

      Logger.info(
        "[Floors] no floors of buildings for map #{map} (#{path}: #{inspect(reason)}): dead flyers do not come " <>
          "to rest on them; generate them with tools/terrain/extract_floors.py"
      )
    end
  end
end
