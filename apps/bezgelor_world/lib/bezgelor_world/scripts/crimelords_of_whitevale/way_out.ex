defmodule BezgelorWorld.Scripts.CrimelordsOfWhitevale.WayOut do
  @moduledoc """
  The walk of a freed person out of a hideout of the Crimelords of Whitevale: a hostage out of the Meatlocker, the Void's Fury or
  Sub-Basement 101 (events 308, 320, 321), First Mate Barugh out of the Holding Cells (292).

  These functions are pure: where the person is on the way, whether they walk or stand, who comes at them and what it costs them. The
  script (`.Escort`) looks twice a second and acts on the orders. The values are those of the quests' escorts (`BezgelorWorld.Escorts`)
  where those have one.

    * they walk while a living player is within `Escorts.wait_range/0` and nobody who wants to stop them is near;
    * a wave comes when they have 22 m of the way left to its place;
    * an attacker no player has drawn goes for them, and costs them health within `Escorts.attacker_maul_range/0`;
    * they are out at the pad, and lost when they die.
  """
  alias BezgelorWorld.Escorts

  # Ours (docs/design/designed-values.md, "Crimelords of Whitevale"): the way left to an ambush when it comes, how near an enemy
  # stops the walk, how near the pad is out, and when a point of the way is passed.
  @ambush_ahead 22.0
  @held_up 26.0
  @out 4.0
  @passed 2.0
  @looks_a_second 2

  @type point :: {float(), float(), float()}
  @type foe :: %{guid: term(), position: point(), busy?: boolean()}
  @type seen :: %{person: nil | %{position: point(), alive?: boolean()}, players: [point()], foes: [foe()]}
  @type order :: :lost | :out | :stand | {:walk, [point()]} | {:ambush, map()} | {:go_for, term()} | {:hurt, float()}

  @doc "A walk along `points`, whose first is where the person stands. `waves` have their place at `\"at\"`."
  def new(points, waves) do
    waves =
      for %{"at" => [x, y, z]} = wave <- waves do
        {_, at} = points |> Enum.with_index() |> Enum.min_by(fn {p, _} -> distance(p, {x, y, z}) end)
        {at, wave}
      end

    %{points: points, next: 1, waves: waves, walking?: false, after_them: MapSet.new(), looks: 0}
  end

  @doc "The points of the way, without those that lie on the one before them (a spline's ends are there twice)."
  def points(nodes), do: Enum.dedup_by(nodes, fn {x, y, z} -> {round(x), round(y), round(z)} end)

  @doc "One look at the walk: the walk as it is now, and what is to be done."
  @spec look(map(), seen()) :: {map(), [order()]}
  def look(walk, %{person: nil}), do: {walk, [:lost]}
  def look(walk, %{person: %{alive?: false}}), do: {walk, [:lost]}

  def look(walk, %{person: %{position: at}, players: players, foes: foes}) do
    walk = %{pass(walk, at) | looks: walk.looks + 1}

    if distance(at, List.last(walk.points)) <= @out do
      {walk, [:out]}
    else
      {coming, waiting} = Enum.split_with(walk.waves, fn {point, _} -> way_left(walk, at, point) <= @ambush_ahead end)
      near = Enum.filter(foes, &(distance(at, &1.position) <= @held_up))
      go? = coming == [] and near == [] and Enum.any?(players, &(distance(at, &1) <= Escorts.wait_range()))

      {walk, steps} = step(%{walk | waves: waiting}, go?)
      {walk, attack} = attack(walk, at, Enum.reject(near, & &1.busy?))
      {walk, for({_, wave} <- coming, do: {:ambush, wave}) ++ steps ++ attack}
    end
  end

  # The points behind them: the one they walk to is passed when they are at it.
  defp pass(%{points: points, next: next} = walk, at) do
    if next < length(points) - 1 and distance(at, Enum.at(points, next)) <= @passed,
      do: pass(%{walk | next: next + 1}, at),
      else: walk
  end

  # Metres of the way from where they are to one of its points, 0 for one behind them.
  defp way_left(%{next: next}, _at, point) when point < next, do: 0.0

  defp way_left(%{points: points, next: next}, at, point) do
    [at | Enum.slice(points, next..point)]
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.reduce(0.0, fn [a, b], sum -> sum + distance(a, b) end)
  end

  defp step(%{walking?: same} = walk, same), do: {walk, []}
  defp step(walk, true), do: {%{walk | walking?: true}, [{:walk, Enum.drop(walk.points, walk.next)}]}
  defp step(walk, false), do: {%{walk | walking?: false}, [:stand]}

  # Who no player fights: sent at the person once, and again after a fight that was broken off.
  defp attack(walk, at, idle) do
    sent = for foe <- idle, not MapSet.member?(walk.after_them, foe.guid), do: {:go_for, foe.guid}
    beside = Enum.count(idle, &(distance(at, &1.position) <= Escorts.attacker_maul_range()))

    hurt =
      if beside > 0 and rem(walk.looks, @looks_a_second) == 0,
        do: [{:hurt, min(beside * Escorts.attacker_maul(), Escorts.attacker_maul_cap())}],
        else: []

    {%{walk | after_them: MapSet.new(idle, & &1.guid)}, sent ++ hurt}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}), do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
