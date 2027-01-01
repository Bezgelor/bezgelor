defmodule BezgelorCore.Spline do
  @moduledoc """
  Server-side model of a client Spline2 table spline that a creature follows.

  The client moves the unit itself once it receives a `SetPositionSpline` entity
  command (spline id, mode, speed, starting position); this module only tracks
  where the unit is so the server's view (visibility, aggro, combat stop point)
  stays close to what the client shows.

  Client semantics (WildStar64.exe, see docs/research/2026-10-09-client-error-logs.md):

  * `nodes[0]` and `nodes[n-1]` are control points (Catmull-Rom tangents / linear
    "amplitude" points). The unit only travels `nodes[1..n-2]`; a spline needs at
    least 4 nodes.
  * The time parameter `t` advances by `1 / (travel_time + node_delays)` per second,
    starting from the command's `position`; `travel_time = length / speed`, or the
    nodes' frameTime when speed is -1.
  * The mode maps `t` to a point on the travelled section (`0.0` first node,
    `1.0` last node). Modes 0, 3, 9 and 10 end at `t >= 1`; mode 8 is a ping-pong
    that pauses once at each end per turnaround (mode 1 pauses twice).

  Positions are interpolated with the same Hermite curve as the client for
  Catmull-Rom splines and linearly for linear splines; segment lengths are
  sampled, so timing matches the client to within a fraction of a percent.

  A unit can go beside its route (`formation`, the command's formation vector): x metres to the
  right of it, y up and z behind, seen along the route towards its last node. The client (0x1407a5460)
  takes the direction of the nodes, so on the way back of an out-and-back the unit keeps its side of
  the route and the one behind is ahead.
  """

  @type position :: {float(), float(), float()}

  @type t :: %__MODULE__{
          spline_id: non_neg_integer(),
          formation: position() | nil,
          type: 0 | 1,
          mode: non_neg_integer(),
          speed: float(),
          points: [position()],
          tangents: [{position(), position()}],
          # Normalized timeline: for each travelled point, the offset it is reached at
          # and the offset it departs at (they differ by the point's delay).
          arrive: [float()],
          depart: [float()],
          cycle_ms: float(),
          first_delay: float(),
          last_delay: float()
        }

  defstruct spline_id: 0,
            formation: nil,
            type: 1,
            mode: 0,
            speed: 0.0,
            points: [],
            tangents: [],
            arrive: [],
            depart: [],
            cycle_ms: 0.0,
            first_delay: 0.0,
            last_delay: 0.0

  @linear 0
  @samples_per_segment 16
  @default_speed 3.0
  @terminating_modes [0, 3, 9, 10]
  @max_mode 10

  @doc """
  Build a spline from Spline2Node rows (sorted by ordinal), the Spline2 type
  (0 linear, 1 Catmull-Rom), a mode (0-10) and a speed (units/s, or -1 to use
  the nodes' frameTime).

  Nodes are maps with `:position` ({x, y, z}), `:delay` (seconds) and optionally
  `:frame_time` (seconds). Returns `{:error, reason}` for splines the client
  can't follow either.
  """
  @spec new(non_neg_integer(), [map()], 0 | 1, integer(), number()) ::
          {:ok, t()} | {:error, atom()}
  def new(spline_id, nodes, type, mode, speed) do
    cond do
      length(nodes) < 4 -> {:error, :too_few_nodes}
      not is_integer(mode) or mode < 0 or mode > @max_mode -> {:error, :invalid_mode}
      true -> build(spline_id, nodes, type, mode, speed)
    end
  end

  defp build(spline_id, nodes, type, mode, speed) do
    all = Enum.map(nodes, &node_position/1)
    travelled = nodes |> Enum.slice(1..-2//1)
    points = Enum.map(travelled, &node_position/1)
    delays = Enum.map(travelled, &(Map.get(&1, :delay) || 0.0) / 1)
    tangents = if type == @linear, do: [], else: tangents(all)

    segment_lengths =
      points
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.with_index()
      |> Enum.map(fn {[a, b], i} -> segment_length(type, a, b, Enum.at(tangents, i), Enum.at(tangents, i + 1)) end)

    travel_times = travel_times(travelled, segment_lengths, speed)
    travel_total = Enum.sum(travel_times)
    delay_total = Enum.sum(delays)
    cycle_s = travel_total + delay_total

    if cycle_s <= 0.0 do
      {:error, :zero_length}
    else
      {arrive, depart} = timeline(travel_times, delays, cycle_s)

      {:ok,
       %__MODULE__{
         spline_id: spline_id,
         type: type,
         mode: mode,
         speed: speed / 1,
         points: points,
         tangents: tangents,
         arrive: arrive,
         depart: depart,
         cycle_ms: cycle_s * 1000.0,
         first_delay: List.first(delays) / cycle_s,
         last_delay: List.last(delays) / cycle_s
       }}
    end
  end

  # Seconds to travel each segment.
  defp travel_times(_travelled, segment_lengths, speed) when is_number(speed) and speed > 0 do
    Enum.map(segment_lengths, &(&1 / speed))
  end

  # Speed -1: the client times the spline from the nodes' frameTime (cumulative
  # seconds from the first travelled node, including the delays spent on the
  # way). Fall back to a walking pace if absent.
  defp travel_times(travelled, segment_lengths, _speed) do
    frame_times = travelled |> Enum.map(&((Map.get(&1, :frame_time) || 0.0) / 1)) |> in_order()
    delays = Enum.map(travelled, &((Map.get(&1, :delay) || 0.0) / 1))

    diffs =
      frame_times
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.zip(delays)
      |> Enum.map(fn {[a, b], delay} -> b - a - delay end)

    # Some exported flight paths have two points at the same time: an endpoint
    # repeated, or a short step (8301, 6676). Such a step takes no
    # time, and the other intervals still carry the frame timing.
    if Enum.all?(diffs, &(&1 >= 0)) and Enum.any?(diffs, &(&1 > 0)) do
      diffs
    else
      Enum.map(segment_lengths, &(&1 / @default_speed))
    end
  end

  # A point whose time is later than that of a point after it (two of the 801 of 8301, just before its end) takes the
  # later point's time: the route keeps its whole length in time.
  defp in_order(times), do: times |> Enum.reverse() |> Enum.scan(&min/2) |> Enum.reverse()

  # A point's delay is spent standing on it: the first point waits before
  # leaving, the last after arriving.
  defp timeline(travel_times, delays, cycle_s) do
    [first_delay | rest_delays] = delays

    {arrive, depart, _} =
      Enum.zip(travel_times, rest_delays)
      |> Enum.reduce({[0.0], [first_delay], first_delay}, fn {travel, delay}, {arr, dep, time} ->
        reached = time + travel
        {[reached | arr], [reached + delay | dep], reached + delay}
      end)

    normalize = fn list -> list |> Enum.reverse() |> Enum.map(&min(1.0, &1 / cycle_s)) end
    {normalize.(arrive), normalize.(depart)}
  end

  @doc "The same route for a unit that goes `{x, y, z}` beside it (right, up, behind); `nil` or no distance at all: on it."
  @spec in_formation(t(), {number(), number(), number()} | nil) :: t()
  def in_formation(%__MODULE__{} = spline, {x, y, z}) when x != 0 or y != 0 or z != 0,
    do: %{spline | formation: {x / 1, y / 1, z / 1}}

  def in_formation(%__MODULE__{} = spline, _on_it), do: %{spline | formation: nil}

  @doc "Does the client stop following this spline once `t` reaches 1?"
  @spec terminates?(t()) :: boolean()
  def terminates?(%__MODULE__{mode: mode}), do: mode in @terminating_modes

  @doc "The client's time parameter after `elapsed_ms` from a start of `t = 0`."
  @spec t_at(t(), number()) :: float()
  def t_at(%__MODULE__{cycle_ms: cycle_ms}, elapsed_ms), do: max(0.0, elapsed_ms / cycle_ms)

  @doc "Has a terminating spline finished after `elapsed_ms`?"
  @spec finished?(t(), number()) :: boolean()
  def finished?(%__MODULE__{} = spline, elapsed_ms),
    do: terminates?(spline) and t_at(spline, elapsed_ms) >= 1.0

  @doc "Position on the spline after `elapsed_ms`."
  @spec position_at(t(), number()) :: position()
  def position_at(%__MODULE__{} = spline, elapsed_ms) do
    spline
    |> offset_for_t(t_at(spline, elapsed_ms))
    |> then(&position_at_offset(spline, &1))
  end

  @doc """
  Milliseconds from `elapsed_ms` until a unit that goes round the spline (mode 2, Cyclic) next comes to its travelled
  point `index` (0 the first; the table's first and last nodes are control points). `nil` in any other mode, or
  without such a point.
  """
  @spec next_pass_ms(t(), non_neg_integer(), number()) :: non_neg_integer() | nil
  def next_pass_ms(%__MODULE__{mode: 2, arrive: arrive, cycle_ms: cycle_ms}, index, elapsed_ms)
      when is_integer(index) and index >= 0 do
    case Enum.at(arrive, index) do
      nil -> nil
      at -> round(fmod(at * cycle_ms - elapsed_ms, cycle_ms))
    end
  end

  def next_pass_ms(%__MODULE__{}, _index, _elapsed_ms), do: nil

  @doc """
  Map the client time parameter to an offset along the travelled section
  (0.0 first point .. 1.0 last point) for the spline's mode.
  """
  @spec offset_for_t(t(), float()) :: float()
  def offset_for_t(%__MODULE__{mode: mode} = spline, t) do
    case mode do
      m when m in [0, 9] -> clamp(t)
      m when m in [3, 10] -> 1.0 - clamp(t)
      m when m in [1, 6] -> back_and_forth(t)
      m when m in [4, 7] -> back_and_forth(1.0 - t)
      2 -> fmod(t, 1.0)
      5 -> 1.0 - fmod(t, 1.0)
      8 -> ping_pong(spline, t)
    end
  end

  # Mode 8 (client 0x1407a3400): like BackAndForth, but each end's pause happens
  # once per turnaround and the unit leaves the first point immediately.
  defp ping_pong(%__MODULE__{first_delay: p2, last_delay: p3}, t) do
    t = max(t, 0.0)
    p5 = 1.0 - p3
    p6 = 2.0 - p2 - p3

    if p6 <= 0.0 do
      back_and_forth(t)
    else
      back_and_forth(t + :math.floor((t + p5) / p6) * p3 + (:math.floor(t / p6) + 1) * p2)
    end
  end

  defp back_and_forth(t) do
    m = fmod(t, 2.0)
    if m > 1.0, do: 2.0 - m, else: m
  end

  defp fmod(t, n) do
    m = t - :math.floor(t / n) * n
    if m < 0.0, do: m + n, else: m
  end

  defp clamp(t), do: t |> max(0.0) |> min(1.0)

  @doc "Position at an offset along the travelled section (0.0 .. 1.0), beside the route for a unit in formation."
  @spec position_at_offset(t(), float()) :: position()
  def position_at_offset(%__MODULE__{formation: nil} = spline, u), do: route_position(spline, u)

  def position_at_offset(%__MODULE__{formation: {right, up, behind}} = spline, u) do
    {x, y, z} = at = route_position(spline, u)

    case heading(spline, u) do
      {dx, dz} -> {x - right * dz - behind * dx, y + up, z + right * dx - behind * dz}
      nil -> at
    end
  end

  # Which way the route runs over the ground at offset `u`, towards its last point (length 1); nil where it has no direction.
  defp heading(%__MODULE__{points: points, arrive: arrive, depart: depart} = spline, u) do
    {index, s} =
      case Enum.find_index(tl(arrive), &(u < &1)) do
        nil ->
          {length(points) - 2, 1.0}

        index ->
          from = Enum.at(depart, index)
          to = Enum.at(arrive, index + 1)
          {index, if(to > from, do: clamp((u - from) / (to - from)), else: 1.0)}
      end

    {x, _y, z} = slope(spline, index, s)
    run = :math.sqrt(x * x + z * z)
    if run > 0.01, do: {x / run, z / run}
  end

  defp slope(%__MODULE__{type: @linear, points: points}, i, _s),
    do: sub(Enum.at(points, i + 1), Enum.at(points, i))

  # (the derivative of `hermite/5`)
  defp slope(%__MODULE__{points: points, tangents: tangents}, i, s) do
    {_left, leaving} = Enum.at(tangents, i)
    {reaching, _right} = Enum.at(tangents, i + 1)
    s2 = s * s

    scale(sub(Enum.at(points, i + 1), Enum.at(points, i)), 6.0 * s - 6.0 * s2)
    |> add(scale(leaving, 3.0 * s2 - 4.0 * s + 1.0))
    |> add(scale(reaching, 3.0 * s2 - 2.0 * s))
  end

  defp route_position(%__MODULE__{points: points, arrive: arrive, depart: depart} = spline, u) do
    last = length(points) - 1

    # Find the segment [i, i+1] whose departure..arrival window contains u.
    # (one pass: a flight's route has hundreds of points, and every view of a player asks for its place)
    index = Enum.find_index(tl(arrive), &(u < &1)) || last

    cond do
      index >= last ->
        List.last(points)

      u <= Enum.at(depart, index) ->
        Enum.at(points, index)

      true ->
        from = Enum.at(depart, index)
        to = Enum.at(arrive, index + 1)
        s = if to > from, do: (u - from) / (to - from), else: 1.0
        interpolate(spline, index, s)
    end
  end

  @doc """
  The elapsed time at which a spline started at `t = 0` is nearest to `position`
  on its first pass, so a creature spawned part-way along its patrol carries on
  from there instead of jumping back to the first node. Terminating (one-shot)
  splines always start from the beginning, as NexusForever does. A unit in
  formation is captured at the place on the route it goes beside, so it keeps
  step with the others captured there.
  """
  @spec elapsed_nearest(t(), position()) :: float()
  def elapsed_nearest(%__MODULE__{} = spline, position) do
    if terminates?(spline), do: 0.0, else: elapsed_beside(spline, position)
  end

  @doc """
  The elapsed time at which a spline started at `t = 0` is nearest to `position` on its first pass, of a one-shot spline
  too: for a unit sent along the rest of a way from beside somebody on it.
  """
  @spec elapsed_beside(t(), position()) :: float()
  def elapsed_beside(%__MODULE__{} = spline, position) do
    span = first_pass_span(spline)
    step = span / 200
    near = nearest_t(spline, position, 0.0, step, 200)
    # (a step of a way of kilometres is 20 m: the place is looked for once more between its neighbours)
    from = max(near - step, 0.0)
    nearest_t(spline, position, from, (min(near + step, span) - from) / 100, 100) * spline.cycle_ms
  end

  defp nearest_t(spline, position, from, step, steps) do
    0..steps
    |> Enum.map(&(from + &1 * step))
    |> Enum.min_by(&distance_sq(route_position(spline, offset_for_t(spline, &1)), position))
  end

  # Range of t covering one traversal of the path in the mode's starting direction.
  defp first_pass_span(%__MODULE__{mode: 8, first_delay: p2, last_delay: p3}),
    do: max(0.0, 1.0 - p2 - p3)

  defp first_pass_span(_spline), do: 1.0

  ## Geometry

  defp interpolate(%__MODULE__{type: @linear, points: points}, i, s),
    do: lerp(Enum.at(points, i), Enum.at(points, i + 1), s)

  defp interpolate(%__MODULE__{points: points, tangents: tangents}, i, s),
    do: hermite(Enum.at(points, i), Enum.at(points, i + 1), Enum.at(tangents, i), Enum.at(tangents, i + 1), s)

  defp segment_length(@linear, a, b, _ta, _tb), do: distance(a, b)

  defp segment_length(_type, a, b, ta, tb) do
    0..@samples_per_segment
    |> Enum.map(&hermite(a, b, ta, tb, &1 / @samples_per_segment))
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [p, q] -> distance(p, q) end)
    |> Enum.sum()
  end

  # Tangents for each travelled node (NexusForever SplineTypeCatmullRom
  # CalculateLeftRight, from the client): both sides share the direction of
  # |right|^2 * left + |left|^2 * right, scaled by each side's length.
  defp tangents(all) do
    all
    |> Enum.chunk_every(3, 1, :discard)
    |> Enum.map(fn [prev, cur, next] ->
      left = sub(cur, prev)
      right = sub(next, cur)
      dot_left = dot(left, left)
      dot_right = dot(right, right)

      if dot_left > 0.0001 and dot_right > 0.0001 do
        dir = add(scale(left, dot_right), scale(right, dot_left))
        len = :math.sqrt(dot(dir, dir))

        if len > 0.0 do
          unit = scale(dir, 1.0 / len)
          {scale(unit, :math.sqrt(dot_left)), scale(unit, :math.sqrt(dot_right))}
        else
          {left, right}
        end
      else
        {left, right}
      end
    end)
  end

  # Hermite between p1 and p2 with p1's outgoing (right) and p2's incoming (left) tangent.
  defp hermite(p1, p2, {_l1, r1}, {l2, _r2}, t) do
    t2 = t * t
    t3 = t2 * t
    a = 2.0 * t3 - 3.0 * t2 + 1.0
    b = t3 - t2
    c = t3 - 2.0 * t2 + t
    d = 3.0 * t2 - 2.0 * t3

    scale(p1, a) |> add(scale(p2, d)) |> add(scale(r1, c)) |> add(scale(l2, b))
  end

  defp node_position(%{position: {x, y, z}}), do: {x / 1, y / 1, z / 1}
  defp node_position(%{position: [x, y, z]}), do: {x / 1, y / 1, z / 1}

  defp lerp({x1, y1, z1}, {x2, y2, z2}, s),
    do: {x1 + (x2 - x1) * s, y1 + (y2 - y1) * s, z1 + (z2 - z1) * s}

  defp add({x1, y1, z1}, {x2, y2, z2}), do: {x1 + x2, y1 + y2, z1 + z2}
  defp sub({x1, y1, z1}, {x2, y2, z2}), do: {x1 - x2, y1 - y2, z1 - z2}
  defp scale({x, y, z}, k), do: {x * k, y * k, z * k}
  defp dot({x1, y1, z1}, {x2, y2, z2}), do: x1 * x2 + y1 * y2 + z1 * z2
  defp distance(a, b), do: :math.sqrt(distance_sq(a, b))
  defp distance_sq(a, b), do: sub(a, b) |> then(&dot(&1, &1))
end
