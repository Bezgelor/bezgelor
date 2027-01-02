defmodule BezgelorCore.FloorPlan do
  @moduledoc """
  The way over the floors of a building or a ship, for a creature that runs after a target on another deck. The server
  knows no floors to walk on: a chase is a straight line, which from a walkway to the bay under it goes through the
  walkway. A script that knows its map gives such a creature the plan of the place (`floor_plan:` of a `:spawn`).

  A plan is a list of rectangles, `{{x0, x1}, {z0, z1}, height}`; the height is a number, or `{:x, y0, y1}` or
  `{:z, y0, y1}` for a flight of stairs or a ramp that rises along that axis. Within one a creature walks straight. Two that
  share a stretch of an edge, at one height there, are joined; what is not in the plan (a rail, an opening, a crate) is
  walked round. A point is on the rectangle nearest to it, so one a little beside the plan is still placed. Every way is tried,
  so a plan is for one place, a dozen rectangles or so.
  """

  @type position :: {number(), number(), number()}
  @type height :: number() | {:x | :z, number(), number()}
  @type floor :: {{number(), number()}, {number(), number()}, height()}

  # Heights at a common edge that differ by no more are one floor (a step).
  @step 0.5
  # Rounds of pulling the way tight over the edges it crosses.
  @rounds 12
  # A point this near to the line between its neighbours is no corner.
  @bend 0.05

  @doc """
  The points from `from` to `to` by the shortest way over the plan, both included; nil when that is the straight line, or
  when the plan does not join the two.
  """
  @spec path([floor()], position(), position()) :: [position()] | nil
  def path(plan, from, to) do
    start = nearest(plan, from)
    goal = nearest(plan, to)

    if start != goal do
      plan
      |> ways(start, goal, [start])
      |> Enum.map(&tight(&1, from, to))
      |> Enum.min_by(&length_of/1, fn -> [from, to] end)
      |> corners()
      |> then(&if(&1 != [from, to], do: &1))
    end
  end

  @doc "The path without its last `metres`: `[first]` when it is no longer than that."
  @spec short_of([position()], number()) :: [position()]
  def short_of([first | _] = path, metres) do
    case path |> Enum.reverse() |> cut(metres) do
      [] -> [first]
      left -> Enum.reverse(left)
    end
  end

  defp cut([last, before | rest], metres) do
    step = distance(last, before)

    if step <= metres,
      do: cut([before | rest], metres - step),
      else: [lerp(last, before, metres / step), before | rest]
  end

  defp cut(_, _metres), do: []

  # -- the plan ----------------------------------------------------------------------

  defp nearest(plan, {x, _, z} = point) do
    Enum.min_by(plan, fn {xs, zs, _} = floor ->
      {cx, cz} = {within(x, xs), within(z, zs)}
      distance({cx, height(floor, cx, cz), cz}, point)
    end)
  end

  defp height({_, _, y}, _x, _z) when is_number(y), do: y
  defp height({{x0, x1}, _, {:x, y0, y1}}, x, _z), do: y0 + (y1 - y0) * (x - x0) / (x1 - x0)
  defp height({_, {z0, z1}, {:z, y0, y1}}, _x, z), do: y0 + (y1 - y0) * (z - z0) / (z1 - z0)

  # Every way from one floor to another that crosses none twice, each as the edges it crosses.
  defp ways(_plan, goal, goal, _seen), do: [[]]

  defp ways(plan, floor, goal, seen) do
    for next <- plan,
        next not in seen,
        edge = edge(floor, next),
        way <- ways(plan, next, goal, [next | seen]),
        do: [edge | way]
  end

  # The stretch two floors share, `{axis it lies across, where, {from, to}, the floor it is on}`; nil for two that do not touch.
  defp edge({{ax0, ax1}, {az0, az1}, _} = a, {{bx0, bx1}, {bz0, bz1}, _} = b) do
    xs = {max(ax0, bx0), min(ax1, bx1)}
    zs = {max(az0, bz0), min(az1, bz1)}

    edge =
      cond do
        width(xs) == 0 and width(zs) > 0 -> {:x, elem(xs, 0), zs, a}
        width(zs) == 0 and width(xs) > 0 -> {:z, elem(zs, 0), xs, a}
        true -> nil
      end

    if edge && Enum.all?(ends(edge), fn {x, y, z} -> abs(height(b, x, z) - y) <= @step end),
      do: edge
  end

  defp width({from, to}), do: to - from
  defp ends({_, _, {from, to}, _} = edge), do: [on(edge, from), on(edge, to)]
  defp on({:x, x, _, floor}, z), do: {x, height(floor, x, z), z}
  defp on({:z, z, _, floor}, x), do: {x, height(floor, x, z), z}

  # -- the way -----------------------------------------------------------------------

  # The shortest line over the edges, found by turns: each crossing goes to its best place between the ones beside it.
  defp tight(edges, from, to) do
    start = Enum.map(edges, fn {_, _, {a, b}, _} = edge -> on(edge, (a + b) / 2) end)

    crossings =
      Enum.reduce(1..@rounds, start, fn _, crossings ->
        {crossings, _} =
          [edges, crossings, tl(crossings ++ [to])]
          |> Enum.zip()
          |> Enum.map_reduce(from, fn {edge, _, next}, before ->
            crossing = cross(edge, before, next)
            {crossing, crossing}
          end)

        crossings
      end)

    [from | crossings] ++ [to]
  end

  # Where the way from `a` to `b` by the edge is shortest (also for two on one side of it).
  defp cross({axis, at, stretch, _} = edge, a, b) do
    {{a_off, a_along}, {b_off, b_along}} = {split(axis, a), split(axis, b)}
    {a_off, b_off} = {abs(a_off - at), abs(b_off - at)}
    share = if a_off + b_off < 1.0e-6, do: 0.0, else: a_off / (a_off + b_off)
    on(edge, within(a_along + (b_along - a_along) * share, stretch))
  end

  defp split(:x, {x, _, z}), do: {x, z}
  defp split(:z, {x, _, z}), do: {z, x}

  defp corners([a, b, c | rest]) do
    whole = distance(a, c)
    on = if whole < 1.0e-6, do: a, else: lerp(a, c, min(distance(a, b) / whole, 1.0))
    if distance(on, b) <= @bend, do: corners([a, c | rest]), else: [a | corners([b, c | rest])]
  end

  defp corners(path), do: path

  defp length_of(path),
    do: path |> Enum.zip(tl(path)) |> Enum.map(fn {a, b} -> distance(a, b) end) |> Enum.sum()

  defp within(v, {from, to}), do: v |> max(from) |> min(to)

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))

  defp lerp({ax, ay, az}, {bx, by, bz}, t),
    do: {ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t}
end
