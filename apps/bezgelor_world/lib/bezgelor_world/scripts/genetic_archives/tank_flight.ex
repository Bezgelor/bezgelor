defmodule BezgelorWorld.Scripts.GeneticArchives.TankFlight do
  @moduledoc """
  A thrown Plasma Tank of Phage Maw's pull (`GeneticArchives.PhageMaw`), pure: where it flies and who stops it.

  From the client's tables (reference): "Plasma Tank - Move Ball" (Spell4 56775) carries the tank 50 m ahead in 5 s;
  "Throw Ball" (56774) looks every 250 ms, from 750 ms after the throw on, who is in the 3.5 m circle round it.
  A unit is in the circle when its own hit radius touches it: 8 m for a Plasma Shield Generator, 1 m for a player.

  Designed (docs/design/designed-values.md): a generator comes before a player at the same point, the one who threw
  it does not catch it, and it comes down at the edge of the room at the latest.
  """

  alias BezgelorCore.Telegraph

  @range 50.0
  @speed 10.0
  @armed_ms 750
  @circle 3.5
  @generator_radius 8.0
  @player_radius 1.0
  # Two points of its way this far apart: nothing is passed over between two looks.
  @step_ms 50

  @type vec3 :: {float(), float(), float()}
  @type t :: %{
          by: integer(),
          from: vec3(),
          yaw: float(),
          reach: float(),
          thrown_at: integer(),
          seen_ms: non_neg_integer()
        }

  @doc "Metres a second."
  def speed, do: @speed

  @doc "A tank thrown by `by` from `from` along `yaw` at `now` (ms), in a room of `radius` round `centre`."
  @spec new(integer(), vec3(), float(), integer(), {vec3(), float()}) :: t()
  def new(by, from, yaw, now, {centre, radius}) do
    reach =
      for(
        metres <- 0..round(@range),
        flat(ahead(from, yaw, metres / 1), centre) <= radius,
        do: metres
      )
      |> Enum.max(fn -> 0 end)

    %{by: by, from: from, yaw: yaw, reach: reach / 1, thrown_at: now, seen_ms: 0}
  end

  @doc "Where it comes down when nobody stops it."
  @spec lands_at(t()) :: vec3()
  def lands_at(flight), do: ahead(flight.from, flight.yaw, flight.reach)

  @doc """
  What became of it by `now`: `{:generator, id}`, `{:player, id}`, `{:lands, position}` or `{:flies, flight}`.
  `generators` and `players` are `[{id, position}]` of those that can take it.
  """
  @spec look(t(), integer(), [{integer(), vec3()}], [{integer(), vec3()}]) ::
          {:generator, integer()} | {:player, integer()} | {:lands, vec3()} | {:flies, t()}
  def look(flight, now, generators, players) do
    flown = max(now - flight.thrown_at, 0)
    lands_ms = max(round(flight.reach / @speed * 1000), @armed_ms)
    first = max(flight.seen_ms, @armed_ms)
    last = min(flown, lands_ms)
    players = Enum.reject(players, fn {id, _} -> id == flight.by end)

    met =
      if first <= last do
        Enum.find_value(points(first, last), fn ms ->
          at = ahead(flight.from, flight.yaw, min(ms / 1000 * @speed, flight.reach))

          cond do
            id = touched(generators, at, @generator_radius) -> {:generator, id}
            id = touched(players, at, @player_radius) -> {:player, id}
            true -> nil
          end
        end)
      end

    cond do
      met -> met
      flown >= lands_ms -> {:lands, lands_at(flight)}
      true -> {:flies, %{flight | seen_ms: flown}}
    end
  end

  defp points(first, last), do: Enum.to_list(first..last//@step_ms) ++ [last]

  # The nearest of those the circle round `at` touches.
  defp touched(units, at, radius) do
    units
    |> Enum.map(fn {id, position} -> {distance(position, at), id} end)
    |> Enum.filter(fn {metres, _} -> metres <= @circle + radius end)
    |> Enum.min(fn -> nil end)
    |> then(&(&1 && elem(&1, 1)))
  end

  defp ahead(from, yaw, metres),
    do: Telegraph.point_for_telegraph(from, yaw + :math.pi() / 2, metres)

  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
