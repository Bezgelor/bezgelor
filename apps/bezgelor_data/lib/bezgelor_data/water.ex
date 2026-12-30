defmodule BezgelorData.Water do
  @moduledoc """
  How deep a point of a world is under water, from the client's own map files.

  A world map's areas (`BezgelorData.Terrain`) carry, per 32 m cell, the triangles of its water
  surfaces (the WAtG chunk): lakes and the sea are flat, rivers slope, and caves may hold water
  under other water. `tools/terrain/extract_terrain.py` writes them as one `<Map>.bzw` per map
  beside the terrain heights.

  The files live in the terrain directory (`BezgelorData.Terrain.dir/0`) and are not part of the
  repository. Where a map has no file, or the point has no water over or under it in the file (water
  that is a prop, not the map's), `depth/2` is `:unknown` and callers keep what they did without.

  A lookup is made for swimmers only, inside the zone's process: once a second each
  (`BezgelorWorld.Zone.Breath`), and per movement packet while a swimmer uses a unit
  (`BezgelorWorld.Zone.Carried`). A cell is read from its file at the first lookup there and stays in
  memory, one copy for all zones. Most cells have a few dozen triangles; one with more (up to 16,000
  where the map's water is finely cut) gets an index by squares of 2 m, so that a lookup only tries
  the triangles near its point. A replaced file is read anew: its size and time are part of the key.
  """

  require Record

  alias BezgelorData.Terrain

  Record.defrecordp(:file_info, Record.extract(:file_info, from_lib: "kernel/include/file.hrl"))

  @magic "BZWT"
  @version 1
  @grids 128
  @origin 64
  @grid_size 512
  @cell_size 32
  @table __MODULE__
  # A cell with more triangles than this gets an index of its squares, `@side` to a side.
  @index_from 65
  @side 16
  # Metres added around a triangle when it is put in squares (more than `@edge` lets it reach).
  @reach 0.01
  # How far outside a triangle (as a share of it) a point still counts as on it: its edges are shared.
  @edge 1.0e-4

  @doc """
  Metres from `{x, y, z}` in world `world_id` up to the nearest water surface above it: `{:ok, 0.0}`
  when all the water there is below the point, `:unknown` when the map files know no water there.
  """
  @spec depth(non_neg_integer() | nil, {number(), number(), number()} | nil) ::
          {:ok, float()} | :unknown
  def depth(world_id, {_x, _y, _z} = position) when is_integer(world_id) do
    case Terrain.map_name(world_id) do
      nil -> :unknown
      map -> map_depth(map, position)
    end
  end

  def depth(_world_id, _position), do: :unknown

  @doc "As `depth/2`, on map `map` (`\"Western\"`)."
  @spec map_depth(String.t(), {number(), number(), number()}) :: {:ok, float()} | :unknown
  def map_depth(map, {x, y, z}) do
    case surfaces(map, x, z) do
      [] ->
        :unknown

      heights ->
        {:ok,
         heights
         |> Enum.filter(&(&1 > y))
         |> Enum.min(fn -> y end)
         |> Kernel.-(y)
         |> Kernel.*(1.0)}
    end
  end

  @doc """
  Make the table of the cells read so far. Called when the application starts; without the table
  every lookup reads the file.
  """
  @spec init() :: :ok
  def init do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])

    :ok
  end

  @doc "The heights (y) of the water surfaces at `{x, z}` on map `map`, lowest first; `[]` where none is known."
  @spec surfaces(String.t(), number(), number()) :: [float()]
  def surfaces(map, x, z) when is_binary(map) and is_number(x) and is_number(z) do
    tx = x + @origin * @grid_size
    tz = z + @origin * @grid_size
    gx = floor(tx / @grid_size)
    gz = floor(tz / @grid_size)
    path = Path.join(Terrain.dir(), map <> ".bzw")

    with true <- gx in 0..(@grids - 1) and gz in 0..(@grids - 1),
         {:ok, info} <- :file.read_file_info(path, [:raw, time: :posix]) do
      file_info(size: size, mtime: mtime) = info
      cx = floor(tx / @cell_size)
      cz = floor(tz / @cell_size)

      {path, size, mtime, cx, cz}
      |> cell()
      |> heights(square(tx - cx * @cell_size, tz - cz * @cell_size), x, z)
    else
      _ -> []
    end
  end

  # {vertices, triangles, index or nil} of the cell, or nil where the file has no water.
  defp cell(key) do
    case held(key) do
      {:ok, cell} ->
        cell

      :error ->
        case read_cell(key) do
          # The file could not be read just now: not kept, so the next lookup tries again.
          :error ->
            nil

          cell ->
            cell = index(cell, key)
            if :ets.whereis(@table) != :undefined, do: :ets.insert(@table, {key, cell})
            cell
        end
    end
  end

  defp held(key) do
    with table when table != :undefined <- :ets.whereis(@table),
         [{_, cell}] <- :ets.lookup(table, key) do
      {:ok, cell}
    else
      _ -> :error
    end
  end

  # {vertices (12 bytes each: x, y, z), triangles (6 bytes each: three vertices)}, or nil.
  defp read_cell({path, _size, _mtime, cell_x, cell_z}) do
    case :file.open(String.to_charlist(path), [:read, :raw, :binary]) do
      {:ok, fd} ->
        try do
          read_cell(fd, div(cell_x, 16), div(cell_z, 16), rem(cell_x, 16), rem(cell_z, 16))
        after
          :file.close(fd)
        end

      _ ->
        :error
    end
  end

  defp read_cell(fd, gx, gz, cx, cz) do
    with {:ok, <<@magic, @version::little-32>>} <- :file.pread(fd, 0, 8),
         {:ok, grid} when grid > 0 <- read_u32(fd, 8 + (gz * @grids + gx) * 4),
         {:ok, cell} when cell > 0 <- read_u32(fd, grid + (cz * 16 + cx) * 4),
         {:ok, <<nv::little-16, nt::little-16>>} <- :file.pread(fd, cell, 4),
         vertex_bytes = nv * 12,
         triangle_bytes = nt * 6,
         {:ok, <<vertices::binary-size(vertex_bytes), triangles::binary-size(triangle_bytes)>>} <-
           :file.pread(fd, cell + 4, vertex_bytes + triangle_bytes) do
      {vertices, triangles}
    else
      {:error, _} -> :error
      _ -> nil
    end
  end

  # The index of a big cell: for each square (row by row) where its list ends, then the lists, the
  # numbers of the triangles whose bounding box touches the square.
  defp index(nil, _key), do: nil

  defp index({vertices, triangles}, _key) when byte_size(triangles) < @index_from * 6,
    do: {vertices, triangles, nil}

  defp index({vertices, triangles}, {_, _, _, cell_x, cell_z}) do
    left = cell_x * @cell_size - @origin * @grid_size
    top = cell_z * @cell_size - @origin * @grid_size

    squares =
      for n <- 0..(div(byte_size(triangles), 6) - 1), reduce: %{} do
        squares ->
          {{ax, _, az}, {bx, _, bz}, {cx, _, cz}} = triangle(vertices, triangles, n)

          {x0, z0} =
            square(min(ax, min(bx, cx)) - left - @reach, min(az, min(bz, cz)) - top - @reach)

          {x1, z1} =
            square(max(ax, max(bx, cx)) - left + @reach, max(az, max(bz, cz)) - top + @reach)

          for sz <- z0..z1, sx <- x0..x1, reduce: squares do
            squares ->
              Map.update(squares, sz * @side + sx, [<<n::16>>], fn list -> [<<n::16>> | list] end)
          end
      end

    lists = for square <- 0..(@side * @side - 1), do: Map.get(squares, square, [])
    ends = lists |> Enum.map(&length/1) |> Enum.scan(&(&1 + &2)) |> Enum.map(&<<&1::32>>)

    {vertices, triangles, IO.iodata_to_binary([ends, lists])}
  end

  defp square(dx, dz), do: {side(dx), side(dz)}
  defp side(d), do: (d * @side / @cell_size) |> floor() |> max(0) |> min(@side - 1)

  defp read_u32(fd, offset) do
    case :file.pread(fd, offset, 4) do
      {:ok, <<value::little-32>>} -> {:ok, value}
      other -> other
    end
  end

  defp heights(nil, _square, _x, _z), do: []

  defp heights({vertices, triangles, index}, square, x, z) do
    for(
      n <- candidates(triangles, index, square),
      {a, b, c} = triangle(vertices, triangles, n),
      height = height(a, b, c, x, z),
      do: height
    )
    |> Enum.sort()
  end

  # The numbers of the triangles to try.
  defp candidates(<<>>, nil, _square), do: []
  defp candidates(triangles, nil, _square), do: 0..(div(byte_size(triangles), 6) - 1)

  defp candidates(_triangles, index, {sx, sz}) do
    square = sz * @side + sx
    from = if square == 0, do: 0, else: list_end(index, square - 1)
    count = list_end(index, square) - from
    list = binary_part(index, @side * @side * 4 + from * 2, count * 2)
    for <<n::16 <- list>>, do: n
  end

  defp list_end(index, square) do
    <<list_end::32>> = binary_part(index, square * 4, 4)
    list_end
  end

  defp triangle(vertices, triangles, n) do
    <<a::little-16, b::little-16, c::little-16>> = binary_part(triangles, n * 6, 6)
    {vertex(vertices, a), vertex(vertices, b), vertex(vertices, c)}
  end

  defp vertex(vertices, n) do
    <<x::little-float-32, y::little-float-32, z::little-float-32>> =
      binary_part(vertices, n * 12, 12)

    {x, y, z}
  end

  # The height of triangle a, b, c at {x, z}; nil when the point is not over it.
  defp height({ax, ay, az}, {bx, by, bz}, {cx, cy, cz}, x, z) do
    area = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)

    if abs(area) > 1.0e-9 do
      u = ((bz - cz) * (x - cx) + (cx - bx) * (z - cz)) / area
      v = ((cz - az) * (x - cx) + (ax - cx) * (z - cz)) / area
      w = 1.0 - u - v
      if u >= -@edge and v >= -@edge and w >= -@edge, do: u * ay + v * by + w * cy
    end
  end
end
