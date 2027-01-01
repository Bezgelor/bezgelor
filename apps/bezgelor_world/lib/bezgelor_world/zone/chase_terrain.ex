defmodule BezgelorWorld.Zone.ChaseTerrain do
  @moduledoc """
  The points of a chase leg, and of the walk home after it, over rising ground
  (`BezgelorWorld.Zone.CreatureCombat`). A leg is a straight line, which runs inside a hill between
  its ends, so the line is sampled against the terrain (`BezgelorData.Terrain`) and lifted onto it
  where the ground is higher. On a map with no terrain file it stays straight.

  The terrain knows no caves, bridges or buildings, so the line is only changed where it plainly
  describes the ground the units are on: the creature stands on it, and so does its target (a
  jump allowed). A point is never lowered (a bridge over a ravine stays), and a rise of more than
  #{10} m over the line (a tunnel, a cliff) leaves the whole leg straight. Designed
  (docs/design/designed-values.md, Combat: creatures).

  The cost is bounded: at most #{12} heights are read for a leg, from cells the zone process keeps
  (`BezgelorData.Terrain.heights/2`).
  """

  alias BezgelorData.Terrain

  @type position :: {float(), float(), float()}

  # A sample about every this many metres along the ground, and no more than this many points
  # between the ends.
  @spacing 3.0
  @max_inner 9
  # The creature stands on the terrain: within this of it.
  @on_ground 1.5
  # Its target too, or above it by no more than a jump.
  @jump 3.0
  # A rise over the straight line above this is not walked over.
  @max_rise 10.0
  # Less than this under the ground is not worth a bent path.
  @worth 0.25

  @doc "The most points `path/4` answers: the two ends and those between."
  @spec max_points() :: pos_integer()
  def max_points, do: @max_inner + 2

  @doc """
  The points of the leg from `from` to `to` in world `world_id`, chasing a unit at `target`:
  `[from, to]` unchanged unless the line runs under the ground and may be lifted onto it.
  """
  @spec path(non_neg_integer() | nil, position(), position(), position()) :: [position()]
  def path(world_id, from, to, target) do
    case way(world_id, from, to, target) do
      {:ok, points} -> points
      _ -> [from, to]
    end
  end

  @doc """
  As `path/4`, or why the open ground is no way: `:cliff`, it rises too high in between; `:unknown`, it does
  not describe where the two are (a building, a bridge, a cave, a map with no terrain).
  """
  @spec way(non_neg_integer() | nil, position(), position(), position()) ::
          {:ok, [position()]} | :cliff | :unknown
  def way(nil, _from, _to, _target), do: :unknown

  def way(world_id, {fx, fy, fz} = from, {tx, ty, tz} = to, {ax, ay, az}) do
    along = :math.sqrt((tx - fx) * (tx - fx) + (tz - fz) * (tz - fz))
    n = min(trunc(along / @spacing), @max_inner)

    # The shares of the leg that are sampled: the points between, and its end.
    shares = for i <- 1..(n + 1), do: i / (n + 1)
    samples = Enum.map(shares, &{fx + (tx - fx) * &1, fz + (tz - fz) * &1})

    with map when is_binary(map) <- Terrain.map_name(world_id),
         [from_ground, target_ground | heights] <-
           Terrain.heights(map, [{fx, fz}, {ax, az} | samples]),
         true <- is_number(from_ground) and abs(fy - from_ground) <= @on_ground,
         true <-
           is_number(target_ground) and ay - target_ground >= -@on_ground and
             ay - target_ground <= @jump,
         true <- Enum.all?(heights, &is_number/1) do
      lift(from, to, Enum.zip([shares, samples, heights]), fy, ty)
    else
      _ -> :unknown
    end
  end

  defp lift(from, to, sampled, fy, ty) do
    {points, rise} =
      Enum.map_reduce(sampled, 0.0, fn {share, {x, z}, ground}, rise ->
        line = fy + (ty - fy) * share
        {{x, max(line, ground), z}, max(rise, ground - line)}
      end)

    cond do
      rise > @max_rise -> :cliff
      rise < @worth -> {:ok, [from, to]}
      true -> {:ok, [from | points]}
    end
  end
end
