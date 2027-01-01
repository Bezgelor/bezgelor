defmodule BezgelorWorld.Scripts.UltimateProtogames.Football do
  @moduledoc """
  The ball of Hut-Hut's football, a Protostar Intern, pure: where it is, who has it, and whether it is in the end zone. The fight is
  `HutHut`'s. "Pass the Protostar Intern between your teammates into the end zone!" (the client's text 635688).

  From the client's tables (derived):

    * who holds the Intern is rooted and has a bar of one button (Spell4 71373), "The Forward Pass" (71353): 40 m ahead in 3 s; from
      750 ms after the throw on, a 3.5 m circle round it finds the next holder;
    * a fumble sends it 15 to 20 m in 2 s (72746);
    * the Intern on the ground can be taken 1.5 s after it came down (the cast of 71424), within the same 3.5 m;
    * an end zone is 35 m deep and 100 m wide (71962).

  Designed (docs/design/designed-values.md, "Ultimate Protogames"): a point needs somebody who holds it in the end zone; the one who threw
  it does not catch it; it stays on the field.
  """

  alias BezgelorCore.Telegraph

  @pass_metres 40.0
  @pass_ms 3_000
  @armed_ms 750
  @ready_ms 1_500
  # The circle and the hit radius of a player.
  @reach 4.5
  @fumble_ms 2_000
  @depth 35.0
  @width 100.0
  # The floor goes on 92 m behind the middle and 96 m ahead of it, and 52 m to each side.
  @end_line 92.0
  @side_line 49.0
  # Two points of a pass this far apart: nobody is passed over between two looks.
  @step_ms 50

  @type vec3 :: {float(), float(), float()}
  @type field :: %{middle: vec3(), ahead: {float(), float()}, goal: float()}
  @type where :: {:lies, integer()} | {:flies, map()} | {:held, integer()}
  @type t :: %{kind: :play | :extra, at: vec3(), where: where(), dropped?: boolean(), until: integer() | nil}

  @doc "The field of `middle` and the middle of the players' end zone, both `[x, y, z]`."
  @spec field([number()], [number()]) :: field()
  def field([x, y, z], [gx, _, gz]) do
    goal = :math.sqrt((gx - x) ** 2 + (gz - z) ** 2)
    %{middle: {x / 1, y / 1, z / 1}, ahead: {(gx - x) / goal, (gz - z) / goal}, goal: goal}
  end

  @doc "Hut-Hut loses the Intern at `from`: it flies `metres` along `angle` (radians)."
  @spec fumble(field(), vec3(), float(), float(), integer()) :: t()
  def fumble(field, {x, y, z} = from, angle, metres, now) do
    to = on_field(field, {x + metres * :math.cos(angle), y, z + metres * :math.sin(angle)})
    %{kind: :play, at: from, where: flight(from, to, now, @fumble_ms, nil), dropped?: false, until: nil}
  end

  @doc "The Intern of an extra point lies at `at` until `until` (ms)."
  @spec extra(vec3(), integer(), integer()) :: t()
  def extra(at, now, until), do: %{kind: :extra, at: at, where: {:lies, now}, dropped?: false, until: until}

  @doc "Its holder, at `from`, throws it along `yaw`."
  @spec pass(t(), field(), vec3(), float(), integer()) :: t()
  def pass(%{where: {:held, by}} = ball, field, from, yaw, now) do
    to = on_field(field, Telegraph.point_for_telegraph(from, yaw + :math.pi() / 2, @pass_metres))
    %{ball | at: from, where: flight(from, to, now, @pass_ms, by)}
  end

  @doc "Its holder lets it fall where they are."
  @spec drop(t(), integer()) :: t()
  def drop(ball, now), do: %{ball | where: {:lies, now}, dropped?: true}

  @doc "Where a flying one comes down, and how fast it goes there (metres a second)."
  @spec flies_to(t()) :: {vec3(), float()}
  def flies_to(%{where: {:flies, %{from: from, to: to, ms: ms}}}), do: {to, max(distance(from, to) * 1000 / ms, 0.1)}

  @doc """
  One look at it at `now`. `players` are the living, `%{guid => position}`. What happened: nothing (`nil`), somebody has it now
  (`{:taken, guid}`), it came down or its holder is gone (`:down`), a point (`:scored`), or the time is up (`:over`).
  """
  @spec look(t(), field(), %{integer() => vec3()}, integer()) :: {t(), nil | {:taken, integer()} | :down | :scored | :over}
  def look(%{until: until} = ball, _field, _players, now) when is_integer(until) and now >= until, do: {ball, :over}

  def look(%{where: {:held, guid}} = ball, field, players, now) do
    case players do
      %{^guid => at} -> if end_zone?(field, at), do: {%{ball | at: at}, :scored}, else: {%{ball | at: at}, nil}
      _ -> {drop(ball, now), :down}
    end
  end

  def look(%{where: {:lies, since}} = ball, _field, players, now) do
    case if(now - since >= @ready_ms, do: nearest(players, ball.at)) do
      nil -> {ball, nil}
      guid -> {%{ball | at: players[guid], where: {:held, guid}}, {:taken, guid}}
    end
  end

  def look(%{where: {:flies, flight}} = ball, _field, players, now) do
    flown = max(now - flight.since, 0)
    catchers = Map.delete(players, flight.by)

    caught =
      if flight.by,
        do: Enum.find_value(points(max(flight.seen, @armed_ms), min(flown, flight.ms)), &nearest(catchers, point(flight, &1)))

    cond do
      caught -> {%{ball | at: players[caught], where: {:held, caught}}, {:taken, caught}}
      flown >= flight.ms -> {%{ball | at: flight.to, where: {:lies, flight.since + flight.ms}, dropped?: ball.dropped? or flight.by != nil}, :down}
      true -> {%{ball | at: point(flight, flown), where: {:flies, %{flight | seen: flown}}}, nil}
    end
  end

  @doc "Is the place in the players' end zone?"
  @spec end_zone?(field(), vec3()) :: boolean()
  def end_zone?(field, at) do
    {ahead, side} = on_axes(field, at)
    abs(ahead - field.goal) <= @depth / 2 and abs(side) <= @width / 2
  end

  @doc "The point `metres` ahead of the middle (behind it when negative)."
  @spec ahead(field(), number()) :: vec3()
  def ahead(field, metres), do: off_axes(field, metres, 0.0)

  defp flight(from, to, now, ms, by), do: {:flies, %{from: from, to: to, since: now, ms: ms, by: by, seen: 0}}

  defp point(%{from: {x1, y1, z1}, to: {x2, y2, z2}, ms: ms}, at) do
    share = at / ms
    {x1 + (x2 - x1) * share, y1 + (y2 - y1) * share, z1 + (z2 - z1) * share}
  end

  defp points(first, last) when first > last, do: []
  defp points(first, last), do: Enum.to_list(first..last//@step_ms) ++ [last]

  defp nearest(players, at) do
    players
    |> Enum.map(fn {guid, position} -> {distance(position, at), guid} end)
    |> Enum.filter(fn {metres, _} -> metres <= @reach end)
    |> Enum.min(fn -> {nil, nil} end)
    |> elem(1)
  end

  defp on_field(field, at) do
    {ahead, side} = on_axes(field, at)
    off_axes(field, clamp(ahead, @end_line), clamp(side, @side_line))
  end

  defp clamp(value, most), do: value |> max(-most) |> min(most)

  defp on_axes(%{middle: {mx, _, mz}, ahead: {ax, az}}, {x, _, z}), do: {(x - mx) * ax + (z - mz) * az, (z - mz) * ax - (x - mx) * az}
  defp off_axes(%{middle: {mx, my, mz}, ahead: {ax, az}}, ahead, side), do: {mx + ahead * ax - side * az, my, mz + ahead * az + side * ax}

  defp distance({x1, y1, z1}, {x2, y2, z2}), do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
