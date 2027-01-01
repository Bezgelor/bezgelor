defmodule BezgelorWorld.Zone.ChaseTrail do
  @moduledoc """
  The way to a unit up a ramp, over a bridge or into a building: the steps it took itself
  (`BezgelorWorld.Zone.CreatureCombat`). The server knows the open ground (`Zone.ChaseTerrain`) and no
  ramps or floors, so a straight chase leg to a player on a deck ran through both. What a player has
  walked is walkable, so a creature follows it.

  Each player's last steps are kept while they are in the zone (`tick/2`), about one every 2 m, newest
  first. A creature keeps its own steps since its fight began (`walked/2`), and goes home by them.

  A leg goes by the steps only when the open ground does not describe the way and it leads up or down, or when
  the ground rises too high in between; and only when they are not much longer than the straight line, the
  more so the steeper that is: a long way round leads to a deck, not up a slope. Nor when they leave the
  creature's leash: it would turn back on the way and be of no use against a player up there. Else the leg is
  the straight line, through a floor if there is one, and the creature arrives (`way/3`). Once on the steps of a
  target it stays on them until it is on that target's floor.

  Limits: a step in the air (a jump) is not kept, but a fall is, so a creature follows a player off a deck
  down the way they fell. Steps more than 20 m apart (a teleport) begin a new trail. With no steps that lead
  there, the leg is the straight line.
  """

  alias BezgelorCore.Entity
  alias BezgelorWorld.Zone.CreatureCombat

  @type position :: {float(), float(), float()}
  @type t :: %{points: [position()], footing: map()}
  @typedoc """
  What a leg may go by: the `steps` (those nearest `at` first), the unit they lead to `at`, how many metres from
  it the leg ends (`stop`), whether the creature is on the way by these steps already (`climbing?`), and the
  place it is leashed to with the metres it may go from there, or nil.
  """
  @type over :: %{
          :steps => [position()],
          :at => position(),
          :stop => number(),
          :climbing? => boolean(),
          :leash => {position(), number()} | nil,
          optional(atom()) => term()
        }

  # A step is kept when it is this far from the last one kept (a run makes about 2 m a tick), ...
  @step 1.5
  # ... and begins a new trail when it is farther than this.
  @gap 20.0
  # The most steps kept: about 100 m of way.
  @most 48
  # Two places no more than this apart in height are on one floor. (With 1 m a creature cut the corner at the
  # head of a ramp, through the edge of the deck.)
  @level 0.5
  # A metre up or down counts this many times when the nearest step is looked for: one above the creature's
  # head is on another floor.
  @steep 3.0
  # The steps may be this many times as long as the straight line, by how much that rises or falls for each metre
  # along the ground: up to @slope it may be one (round a corner is 1.4 times as long), over @no_slope it is none.
  @slope 1 / 3
  @no_slope 1.0
  @round_a_corner 1.5
  @round_to_a_deck 3.0

  @doc "Keep the steps the zone's players took since the last tick (`:chase_trail` of their player info)."
  @spec tick(map(), integer()) :: map()
  def tick(state, now) do
    Enum.reduce(state.player_info, state, &stepped(&2, &1, now))
  end

  defp stepped(state, {guid, info}, now) do
    with %Entity{position: position} <- Map.get(state.entities, guid),
         trail = Map.get(info, :chase_trail),
         new when new != trail <- step(trail, position, now) do
      %{state | player_info: Map.put(state.player_info, guid, Map.put(info, :chase_trail, new))}
    else
      _ -> state
    end
  end

  @doc "The trail after the unit was seen at `position`: unchanged when it has not moved."
  @spec step(t() | nil, position(), integer()) :: t()
  def step(nil, position, now),
    do: %{points: [position], footing: CreatureCombat.new_footing(position, now)}

  def step(%{footing: %{last: position}} = trail, position, _now), do: trail
  def step(%{footing: %{at: at}} = trail, _position, now) when now <= at, do: trail

  def step(%{points: points, footing: footing}, position, now) do
    footing = CreatureCombat.step_footing(footing, position, now)

    %{
      points: if(footing.airborne, do: points, else: keep(points, position)),
      footing: footing
    }
  end

  defp keep([last | _] = points, position) do
    if distance(last, position) > @gap,
      do: [position],
      else: points |> add(position) |> Enum.take(@most)
  end

  @doc """
  A creature's own steps, newest first, with `position` when it is a step farther. Where it comes by a place
  it has been, the round it made is forgotten. Full, it keeps the steps nearest home.
  """
  @spec walked([position()], position()) :: [position()]
  def walked([], position), do: [position]

  def walked(steps, position) do
    case add(steps, position) do
      longer when length(longer) > @most -> steps
      longer -> longer
    end
  end

  # `position` as the newest step; at one of the `steps`, they end there.
  defp add(steps, position) do
    case last_index(steps, &(distance(&1, position) < @step)) do
      nil -> [position | steps]
      i -> Enum.drop(steps, i)
    end
  end

  defp last_index(steps, fun) do
    steps
    |> Enum.with_index()
    |> Enum.reduce(nil, fn {s, i}, at -> if fun.(s), do: i, else: at end)
  end

  @doc """
  The points of a leg from `from` by the steps of `over`, or nil for the straight line. `why` it is asked
  (`ChaseTerrain.way/4`): `:unknown`, the open ground does not describe the way: then only up or down, from the
  step on the creature's own floor that is nearest the end; `:cliff`, the ground rises too high in between: from
  the step nearest the creature.
  """
  @spec way(over(), position(), :unknown | :cliff) :: [position()] | nil
  def way(%{steps: []}, _from, _why), do: nil

  def way(%{steps: steps, at: to} = over, from, why) do
    with true <- why == :cliff or rise(from, to) > @level,
         ahead = steps |> Enum.take(join(steps, from, why) + 1) |> Enum.reverse() |> ahead(from),
         [_, _ | _] = back <- short([to | Enum.reverse([from | ahead])], over.stop),
         true <- worth?(over, from, back) do
      Enum.reverse(back)
    else
      _ -> nil
    end
  end

  # Within the leash all the way, and not too long (one it is on already is not).
  defp worth?(%{at: to} = over, from, points) do
    leashed? =
      case over.leash do
        {home, metres} -> Enum.all?(points, &(distance(home, &1) <= metres))
        nil -> true
      end

    along = ground(from, to)

    leashed? and
      cond do
        over.climbing? or rise(from, to) > @no_slope * along -> true
        rise(from, to) > @slope * along -> metres(points) <= @round_to_a_deck * distance(from, to)
        true -> metres(points) <= @round_a_corner * distance(from, to)
      end
  end

  defp rise({_, a, _}, {_, b, _}), do: abs(a - b)

  # The steps of the way still ahead of `from`: none it stands at or that it would go back to.
  defp ahead([step, next | rest], from) do
    if distance(from, step) < @step / 2 or distance(from, next) <= distance(step, next),
      do: ahead([next | rest], from),
      else: [step, next | rest]
  end

  defp ahead(steps, _from), do: steps

  # Where the creature gets on to the steps: the index in them.
  defp join(steps, {_, y, _} = from, :unknown),
    do:
      Enum.find_index(steps, fn {_, sy, _} -> abs(sy - y) <= @level end) ||
        join(steps, from, :cliff)

  defp join(steps, {x, y, z}, :cliff) do
    steps
    |> Enum.with_index()
    |> Enum.min_by(fn {{sx, sy, sz}, _} ->
      :math.sqrt((sx - x) * (sx - x) + (sz - z) * (sz - z)) + @steep * abs(sy - y)
    end)
    |> elem(1)
  end

  # `points` without the first `left` metres.
  defp short([a, b | rest], left) when left > 0 do
    length = distance(a, b)

    if length <= left,
      do: short([b | rest], left - length),
      else: [between(a, b, left / length), b | rest]
  end

  defp short(points, _left), do: points

  defp between({ax, ay, az}, {bx, by, bz}, t),
    do: {ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t}

  defp metres([a, b | rest]), do: distance(a, b) + metres([b | rest])
  defp metres(_), do: 0.0

  defp ground({ax, _, az}, {bx, _, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (az - bz) * (az - bz))

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))
end
