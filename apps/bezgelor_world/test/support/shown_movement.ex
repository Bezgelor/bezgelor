defmodule BezgelorWorld.Test.ShownMovement do
  @moduledoc """
  Where a client shows a unit, worked out from the ServerEntityCommands it was sent.

  The position commands as the client's position evaluator takes them (WildStar64.exe 1.7.8.16042, 0x140714120 and
  0x1407142a0): a command applies from its message's time on. One without blend is shown where it says at once. One with
  blend is shown from where the unit is: the way between the two is taken off in the time the unit runs it, half a second at
  least. A SetPosition is a place, a SetPositionPath a walk at its speed from its message's time, SetPositionKeys a place at
  each of its times and the line between them, a SetPositionSpline the way along a `BezgelorCore.Spline` that the test gives.
  """

  alias BezgelorCore.Spline
  alias BezgelorProtocol.PacketReader

  @blend_ms 500
  # The run speed of the creatures of the tests (m/s); it only matters for a blend over more than half of it.
  @run_speed 6.0

  @doc "`{time, commands}` of a ServerEntityCommand on unit `guid`; nil for any other packet. `commands` are maps by `:type`."
  def read({:server_entity_command, <<guid::little-32, time::little-32, _::binary>> = data}, guid) do
    r = data |> PacketReader.new() |> skip(32) |> skip(32) |> skip(2)
    {count, r} = bits(r, 5)
    {commands, _} = Enum.map_reduce(1..count//1, r, fn _, r -> r |> bits(5) |> command() end)
    {time, commands}
  end

  def read(_packet, _guid), do: nil

  @doc "The messages on `guid` among `packets` (`{opcode, payload}`), as `read/2` gives them."
  def messages(packets, guid), do: for(p <- packets, m = read(p, guid), do: m)

  @doc "Where the unit is shown at each of `times`, `[{time, position}]`: at `from` until the first of `messages`."
  def shown(messages, from, times, spline \\ nil) do
    moves =
      for {at, commands} <- messages,
          c <- commands,
          c.type in [:position, :path, :keys, :spline],
          do: {at, Map.put(c, :on, spline)}

    start = %{base: fn _ -> from end, offset: {0.0, 0.0, 0.0}, since: 0, ms: 1}

    {positions, _} =
      Enum.map_reduce(times, {start, moves}, fn t, {current, moves} ->
        {due, moves} = Enum.split_while(moves, fn {at, _} -> at <= t end)
        current = Enum.reduce(due, current, fn {at, c}, current -> take(c, at, current) end)
        {{t, at(current, t)}, {current, moves}}
      end)

    positions
  end

  @doc "The farthest a unit is shown to move between two of the `positions` that follow each other."
  def widest_step(positions) do
    positions
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [{_, a}, {_, b}] -> distance(a, b) end)
    |> Enum.max()
  end

  def distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp take(c, at, current) do
    base = base(c, at)
    offset = if c.blend, do: sub(at(current, at), base.(at)), else: {0.0, 0.0, 0.0}
    ms = max(@blend_ms, distance(offset, {0.0, 0.0, 0.0}) / @run_speed * 1000)
    %{base: base, offset: offset, since: at, ms: ms}
  end

  defp at(%{base: base, offset: {ox, oy, oz}, since: since, ms: ms}, t) do
    left = max(0.0, 1 - (t - since) / ms)
    {x, y, z} = base.(t)
    {x + ox * left, y + oy * left, z + oz * left}
  end

  defp base(%{type: :position, position: position}, _at), do: fn _ -> position end

  defp base(%{type: :path, points: points, speed: speed}, at),
    do: fn t -> along(points, speed * (t - at) / 1000) end

  defp base(%{type: :spline, on: spline, position: along}, at),
    do: fn t -> Spline.position_at(spline, along * spline.cycle_ms + t - at) end

  defp base(%{type: :keys, keys: keys}, _at), do: fn t -> between(keys, t) end

  defp along([a, b | rest], left) do
    length = distance(a, b)

    if left > length,
      do: along([b | rest], left - length),
      else: lerp(a, b, left / max(length, 0.001))
  end

  defp along([last], _left), do: last

  defp between([{at, a} | _], t) when t <= at, do: a
  defp between([{at, a}, {next, b} | _], t) when t <= next, do: lerp(a, b, (t - at) / (next - at))
  defp between([{_, a}], _t), do: a
  defp between([_ | rest], t), do: between(rest, t)

  defp lerp({ax, ay, az}, {bx, by, bz}, f),
    do: {ax + (bx - ax) * f, ay + (by - ay) * f, az + (bz - az) * f}

  defp sub({ax, ay, az}, {bx, by, bz}), do: {ax - bx, ay - by, az - bz}

  # -- the commands a creature is sent (layouts as `ServerEntityCommand` writes them) ---------------------------------

  defp command({1, r}), do: {%{type: :platform}, skip(r, 32)}

  defp command({2, r}) do
    {position, r} = vector(r)
    {blend, r} = bits(r, 1)
    {%{type: :position, position: position, blend: blend == 1}, r}
  end

  defp command({3, r}) do
    {keys, r} = keys(r, &vector/1)
    r = skip(r, 34)
    {blend, r} = bits(r, 1)
    {%{type: :keys, keys: keys, blend: blend == 1}, r}
  end

  defp command({4, r}) do
    {count, r} = bits(r, 10)
    {points, r} = Enum.map_reduce(1..count//1, r, fn _, r -> vector(r) end)
    {speed, r} = packed(r)
    r = skip(r, 38)
    {blend, r} = bits(r, 1)
    {%{type: :path, points: points, speed: speed, blend: blend == 1}, r}
  end

  defp command({5, r}) do
    # (id and speed; then the packed formation, the mode and the offset)
    {<<position::float-32>>, r} =
      r |> skip(64) |> bits(32) |> then(fn {word, r} -> {<<word::32>>, r} end)

    {blend, r} = r |> skip(84) |> bits(1)
    {%{type: :spline, position: position, blend: blend == 1}, skip(r, 2)}
  end

  defp command({9, r}) do
    {keys, r} = keys(r, &packed_vector/1)
    {%{type: :velocity_keys, keys: keys}, skip(r, 35)}
  end

  defp command({10, r}), do: {%{type: :velocity_defaults}, skip(r, 1)}
  defp command({11, r}), do: {%{type: :move}, skip(r, 49)}
  defp command({13, r}), do: {%{type: :move_defaults}, skip(r, 1)}
  defp command({14, r}), do: {%{type: :rotation}, r |> skip(96) |> skip(1)}

  defp command({15, r}) do
    {_, r} = keys(r, &vector/1)
    {%{type: :rotation_keys}, skip(r, 35)}
  end

  defp command({18, r}), do: {%{type: :face_unit}, skip(r, 33)}
  defp command({21, r}), do: {%{type: :rotation_defaults}, skip(r, 1)}

  defp command({24, r}) do
    {state, r} = bits(r, 32)
    {%{type: :state, state: state}, r}
  end

  defp command({25, r}) do
    {count, r} = bits(r, 8)
    {_, r} = Enum.map_reduce(1..(2 * count)//1, r, fn _, r -> bits(r, 32) end)
    {%{type: :state_keys}, skip(r, 32)}
  end

  defp command({26, r}), do: {%{type: :state_default}, skip(r, 1)}

  defp command({27, r}) do
    {mode, r} = bits(r, 32)
    {%{type: :mode, mode: mode}, r}
  end

  defp keys(r, value) do
    {count, r} = bits(r, 10)
    {times, r} = Enum.map_reduce(1..count//1, r, fn _, r -> bits(r, 32) end)
    {values, r} = Enum.map_reduce(1..count//1, r, fn _, r -> value.(r) end)
    {Enum.zip(times, values), r}
  end

  defp vector(r) do
    {[x, y, z], r} =
      Enum.map_reduce(1..3, r, fn _, r ->
        {word, r} = bits(r, 32)
        <<value::float-32>> = <<word::32>>
        {value, r}
      end)

    {{x, y, z}, r}
  end

  defp packed_vector(r) do
    {[x, y, z], r} = Enum.map_reduce(1..3, r, fn _, r -> packed(r) end)
    {{x, y, z}, r}
  end

  defp packed(r) do
    {word, r} = bits(r, 16)
    <<value::float-16>> = <<word::16>>
    {value, r}
  end

  defp skip(r, count) when count > 32, do: r |> skip(32) |> skip(count - 32)
  defp skip(r, count), do: r |> bits(count) |> elem(1)

  defp bits(r, count) do
    {:ok, value, r} = PacketReader.read_bits(r, count)
    {value, r}
  end
end
