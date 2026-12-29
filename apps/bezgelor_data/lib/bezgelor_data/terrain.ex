defmodule BezgelorData.Terrain do
  @moduledoc """
  Terrain height at a point of a world, from the client's own map files.

  A world map (World.assetPath, `Map\\Eastern`) is a grid of 512 m areas, each
  of 16 x 16 cells of 32 m with a heightmap of 17 x 17 vertices 2 m apart
  (NexusForever.IO.Area, which reads the same files for NexusForever's .nfmap;
  `tools/terrain/extract_terrain.py` writes them as one `<Map>.bzt` per map).
  The height between vertices is interpolated on the cell's two triangles, as
  NexusForever's MapFileCell.GetTerrainHeight does.

  Only the terrain: not buildings, bridges or props (`BezgelorData.Floors`), nor
  water (`BezgelorData.Water`). Checked against
  the captured creature spawns of the Eastern map: 16,106 of 24,813 within
  0.5 m of the terrain (the rest fly, swim, stand on structures or are in caves;
  docs/research/2026-10-14-flyer-death-fall.md).

  The files are generated from a client installation and are not part of the
  repository. Their directory is `config :bezgelor_data, :terrain_dir`, else
  `BEZGELOR_TERRAIN_DIR`, else `$XDG_DATA_HOME/bezgelor/terrain`
  (`~/.local/share/bezgelor/terrain`). Without a file
  for a map, `height/3` returns nil (and logs that once per map), and callers
  keep what they did without terrain.

  A lookup opens the file and reads three small blocks (grid offset, cell
  offset, 578 bytes of heights): no process, no memory held. A line of sight's
  samples (`heights/2`) keep the cells they read in the calling process.
  """

  require Logger

  require Record

  alias BezgelorData.Store

  Record.defrecordp(:file_info, Record.extract(:file_info, from_lib: "kernel/include/file.hrl"))

  @magic "BZTR"
  @version 1
  @grids 128
  @origin 64
  @grid_size 512
  @cell_size 32
  @cell_bytes 17 * 17 * 2
  # `heights/2`: the process dictionary key of its kept cells, and how many it keeps.
  @cells {__MODULE__, :cells}
  @max_cells 1_024

  @doc "The terrain directory (see the module doc)."
  @spec dir() :: String.t()
  def dir do
    Application.get_env(:bezgelor_data, :terrain_dir) ||
      System.get_env("BEZGELOR_TERRAIN_DIR") ||
      Path.join([data_home(), "bezgelor", "terrain"])
  end

  defp data_home do
    case System.get_env("XDG_DATA_HOME") do
      dir when is_binary(dir) and dir != "" -> dir
      _ -> Path.join([System.user_home!(), ".local", "share"])
    end
  end

  @doc "The map name of a world (World.assetPath without `Map\\`), or nil."
  @spec map_name(non_neg_integer()) :: String.t() | nil
  def map_name(world_id) do
    case Store.get_world(world_id) do
      {:ok, %{assetPath: path}} when is_binary(path) and path != "" ->
        path |> String.split(["\\", "/"]) |> List.last()

      _ ->
        nil
    end
  rescue
    _ -> nil
  end

  @doc """
  Terrain height (y) under `{x, z}` in world `world_id`, or nil when the map
  has no terrain file or no heightmap there.
  """
  @spec height_at(non_neg_integer(), number(), number()) :: float() | nil
  def height_at(world_id, x, z) do
    case map_name(world_id) do
      nil -> nil
      map -> height(map, x, z)
    end
  end

  @doc "Terrain height under `{x, z}` on map `map` (`\"Eastern\"`), or nil."
  @spec height(String.t(), number(), number()) :: float() | nil
  def height(map, x, z) when is_binary(map) and is_number(x) and is_number(z) do
    tx = x + @origin * @grid_size
    tz = z + @origin * @grid_size
    gx = floor(tx / @grid_size)
    gz = floor(tz / @grid_size)

    if gx in 0..(@grids - 1) and gz in 0..(@grids - 1) do
      path = Path.join(dir(), map <> ".bzt")

      case :file.open(String.to_charlist(path), [:read, :raw, :binary]) do
        {:ok, fd} ->
          try do
            read_height(fd, map, gx, gz, tx, tz)
          after
            :file.close(fd)
          end

        {:error, reason} ->
          missing(map, path, reason)
          nil
      end
    end
  end

  def height(_map, _x, _z), do: nil

  @doc """
  Terrain heights under each `{x, z}` of `points` on map `map`, in order (nil
  where there is none): for a line of sight's samples. All nil when the map has
  no file.

  The cells read are kept in the calling process (up to #{@max_cells}, then all
  are dropped), so the samples of one cell, and the next line over the same
  ground, read nothing. Each call looks at the file once: cells are kept for
  the file as it then is (its inode, size and time), so a file that is replaced
  or removed is seen at once. It is opened only for a cell not yet kept.
  """
  @spec heights(String.t(), [{number(), number()}]) :: [float() | nil]
  def heights(map, points) when is_binary(map) and is_list(points) do
    path = Path.join(dir(), map <> ".bzt")

    case :file.read_file_info(String.to_charlist(path), [:raw, {:time, :posix}]) do
      {:ok, info} ->
        source = {path, file_info(info, :inode), file_info(info, :size), file_info(info, :mtime)}
        kept_heights(map, source, points)

      {:error, reason} ->
        no_heights(map, path, reason, points)
    end
  end

  # `source`: the file as it is now, `{path, inode, size, mtime}`.
  defp kept_heights(map, {path, _, _, _} = source, points) do
    kept = Process.get(@cells, {%{}, 0})

    {heights, {file, now_kept}} =
      Enum.map_reduce(points, {nil, kept}, &point_height(&1, &2, source))

    with {:ok, fd} <- file, do: :file.close(fd)
    if now_kept != kept, do: Process.put(@cells, now_kept)

    case file do
      {:error, reason} -> no_heights(map, path, reason, points)
      _ -> heights
    end
  end

  defp no_heights(map, path, reason, points) do
    missing(map, path, reason)
    Enum.map(points, fn _ -> nil end)
  end

  @doc "How many terrain cells the calling process keeps (`heights/2`)."
  @spec cells_kept() :: non_neg_integer()
  def cells_kept, do: Process.get(@cells, {%{}, 0}) |> elem(1)

  # The accumulator: the file (nil until a cell is needed) and the kept cells with their count.
  defp point_height(_point, {{:error, _}, _kept} = acc, _source), do: {nil, acc}

  defp point_height({x, z}, {file, {cells, _count} = kept} = acc, source) do
    tx = x + @origin * @grid_size
    tz = z + @origin * @grid_size
    gx = floor(tx / @grid_size)
    gz = floor(tz / @grid_size)

    if gx in 0..(@grids - 1) and gz in 0..(@grids - 1) do
      key = {source, floor(tx / @cell_size), floor(tz / @cell_size)}

      case cells do
        %{^key => cell} -> {cell_height(cell, tx, tz), acc}
        _ -> read_and_keep(open(file, source), kept, key, {gx, gz, tx, tz})
      end
    else
      {nil, acc}
    end
  end

  defp read_and_keep({:error, _} = file, kept, _key, _at), do: {nil, {file, kept}}

  defp read_and_keep({:ok, fd} = file, {cells, count} = kept, {{path, _, _, _}, _, _} = key, at) do
    {gx, gz, tx, tz} = at

    case read_cell(fd, Path.basename(path, ".bzt"), gx, gz, tx, tz) do
      :error -> {nil, {file, kept}}
      cell -> {cell_height(cell, tx, tz), {file, keep(cells, count, key, cell)}}
    end
  end

  defp open(nil, {path, _, _, _}),
    do: :file.open(String.to_charlist(path), [:read, :raw, :binary])

  defp open(file, _source), do: file

  defp keep(_cells, count, key, cell) when count >= @max_cells, do: {%{key => cell}, 1}
  defp keep(cells, count, key, cell), do: {Map.put(cells, key, cell), count + 1}

  defp cell_height(:none, _tx, _tz), do: nil
  defp cell_height(heights, tx, tz), do: interpolate(heights, tx, tz)

  defp read_height(fd, map, gx, gz, tx, tz) do
    case read_cell(fd, map, gx, gz, tx, tz) do
      :error -> nil
      cell -> cell_height(cell, tx, tz)
    end
  end

  # The cell's raw heights, `:none` where the map has no heightmap, or `:error` for a file that
  # cannot be read there (not kept: it is tried again).
  defp read_cell(fd, map, gx, gz, tx, tz) do
    cx = rem(floor(tx / @cell_size), 16)
    cz = rem(floor(tz / @cell_size), 16)

    with {:ok, <<@magic, @version::little-32>>} <- :file.pread(fd, 0, 8),
         {:ok, grid} when grid > 0 <- read_u32(fd, 8 + (gz * @grids + gx) * 4),
         {:ok, cell} when cell > 0 <- read_u32(fd, grid + (cz * 16 + cx) * 4),
         {:ok, <<heights::binary-size(@cell_bytes)>>} <- :file.pread(fd, cell, @cell_bytes) do
      :binary.copy(heights)
    else
      {:ok, 0} ->
        :none

      {:ok, <<_::binary-size(8)>>} ->
        missing(map, "#{map}.bzt", :bad_version)
        :error

      _ ->
        :error
    end
  end

  defp read_u32(fd, offset) do
    case :file.pread(fd, offset, 4) do
      {:ok, <<value::little-32>>} -> {:ok, value}
      other -> other
    end
  end

  @doc false
  # Height in a cell's 17 x 17 raw heights (z outer, x inner; (value &&& 0x7FFF) / 8 - 2048)
  # at true coordinates `tx`, `tz` (world + 64 * 512): NexusForever
  # MapFileCell.GetTerrainHeight.
  @spec interpolate(binary(), number(), number()) :: float()
  def interpolate(heights, tx, tz) do
    vx = floor(tx / 2)
    vz = floor(tz / 2)
    lx = rem(vx, 16)
    lz = rem(vz, 16)
    sx = tx / 2 - vx
    sz = tz / 2 - vz

    p1 = vertex(heights, lx + 1, lz)
    p2 = vertex(heights, lx, lz + 1)

    if sx + sz < 1 do
      p0 = vertex(heights, lx, lz)
      p0 + (p1 - p0) * sx + (p2 - p0) * sz
    else
      p3 = vertex(heights, lx + 1, lz + 1)
      p3 + (p1 - p3) * (1 - sz) + (p2 - p3) * (1 - sx)
    end
  end

  defp vertex(heights, x, z) do
    offset = (z * 17 + x) * 2
    <<_::binary-size(offset), raw::little-16, _::binary>> = heights

    # The top bit is a flag, not height (its meaning is not known): 18,366 of the Eastern map's 34.4 million
    # values carry it, and with it masked they sit a median 1 m from their unflagged neighbours; unmasked,
    # 4096 m above them.
    Bitwise.band(raw, 0x7FFF) / 8 - 2048
  end

  # Logged once per map and reason, so a server without terrain files says so
  # without repeating it on every lookup.
  defp missing(map, path, reason) do
    key = {__MODULE__, :missing, map}

    if :persistent_term.get(key, nil) != reason do
      :persistent_term.put(key, reason)

      Logger.warning(
        "[Terrain] no terrain for map #{map} (#{path}: #{inspect(reason)}); " <>
          "generate it with tools/terrain/extract_terrain.py"
      )
    end
  end
end
