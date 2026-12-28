defmodule BezgelorWorld.Zone.Thaw do
  @moduledoc """
  Where a thawed frozen animal runs (Finding Frozen Fuzzies 5367, Thawing Out the Wildlife 5061):

  away from the player who thawed it, 8 m a second (ours), 16 m long, a point every 2 m at the
  terrain's height (`BezgelorData.Terrain.height_at/3`). The way ends before a step where the
  ground rises or falls more than 1.5 m from one point to the next or has no height. If less than
  4 m are left it is tried turned by 45, -45, 90, -90, 135, -135 and 180 degrees and the first
  with 4 m or more is taken, else the longest. No way, no terrain file, or an animal that stands
  more than 1 m off the terrain (on a rock, say) gives nil: the animal is just hidden after the
  ice ends.
  """

  @speed 8.0
  @length 16.0
  @step 2.0
  @max_drop 1.5
  @least 4.0
  @off_ground 1.0
  @turns [45, -45, 90, -90, 135, -135, 180]

  @doc "The path of a thawed animal: a list of ground points (empty start excluded) or nil."
  @spec way(non_neg_integer(), {number(), number(), number()}, {number(), number(), number()}) ::
          [{float(), float(), float()}] | nil
  def way(world_id, from, player_position) do
    with {fx, fy, fz} <- from,
         {px, _, pz} <- player_position,
         base when is_number(base) <- BezgelorData.Terrain.height_at(world_id, fx, fz),
         true <- abs(fy - base) <= @off_ground do
      # (any way will do from a player who stands in it)
      away = :math.atan2(fx - px + 0.0, fz - pz + 0.0)
      offset = fy - base

      straight = run(world_id, fx, fz, base, offset, away)

      if length_m(straight) >= @least do
        straight
      else
        turned =
          for turn <- @turns do
            run(world_id, fx, fz, base, offset, away + turn * :math.pi() / 180.0)
          end

        case Enum.find(turned, &(length_m(&1) >= @least)) do
          nil -> longest([straight | turned])
          way -> way
        end
      end
    else
      _ -> nil
    end
  end

  @doc "How long the run takes in ms: 8 m a second."
  @spec duration_ms([{number(), number(), number()}]) :: non_neg_integer()
  def duration_ms(way), do: round(length_m(way) / @speed * 1000)

  @doc "The speed of the run in m/s."
  @spec speed() :: float()
  def speed, do: @speed

  @doc "The longest run: 16 m."
  @spec length() :: float()
  def length, do: @length

  @doc "The least run worth taking: 4 m."
  @spec least() :: float()
  def least, do: @least

  @doc "How far the ground may shift between two points: 1.5 m."
  @spec max_drop() :: float()
  def max_drop, do: @max_drop

  # A run from {fx, fz} in direction `angle`, a point every @step up to @length, stopping before a
  # point with no ground or a step that rises or falls more than @max_drop.
  defp run(world_id, fx, fz, base, offset, angle) do
    count = trunc(@length / @step)

    {points, _last_h} =
      Enum.reduce_while(1..count, {[], base}, fn i, {acc, last_h} ->
        d = i * @step
        x = fx + :math.sin(angle) * d
        z = fz + :math.cos(angle) * d

        case BezgelorData.Terrain.height_at(world_id, x, z) do
          h when is_number(h) ->
            if abs(h - last_h) <= @max_drop do
              y = h + offset
              {:cont, {[{x, y, z} | acc], h}}
            else
              {:halt, {acc, last_h}}
            end

          _ ->
            {:halt, {acc, last_h}}
        end
      end)

    Enum.reverse(points)
  end

  # Length of a run in metres (2 m per point, straight).
  defp length_m(points), do: length(points) * @step

  defp longest(ways) do
    case Enum.max_by(ways, &length_m/1, fn -> nil end) do
      [] -> nil
      way -> way
    end
  end
end
