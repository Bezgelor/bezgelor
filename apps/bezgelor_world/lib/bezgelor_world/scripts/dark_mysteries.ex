defmodule BezgelorWorld.Scripts.DarkMysteries do
  @moduledoc """
  "EXPLORATION: Dark Mysteries" (path mission 1304, Explorer, Dominion, Deradune): the Platform Control Panel (26651)
  in the tar of Exo-Lab A37 brings the platforms that lead up to the ledge with the Eldan Teleport Panel (26475), the
  way into the lab's secret room (player report 4116).

  From the client's tables: the panel's 4 s activation (`activateSpellCastTime`, text 231151), offered to an Explorer
  only (prerequisite 9151); the round platform 35050; the two splines of the hall, 10568 and 10569, 14.3 m straight up
  at each end of it, 2 s of rest at both ends.

  From a retail recording (youtu.be/kHUNJJkbwxg, 0:37 to 1:36): as the cast ends the two round platforms start on
  their splines and go up and down for as long as the platforms are there, and a floor of square 7 m platforms (26648)
  forms at the height of the lifts' upper end. Five squares stand all the time: one beside each lift's upper end and
  three before the ledge. The others stand in two patterns that take turns: every 6 s the next one forms, and the one
  before it stands on for 1 s more. The squares lie on a grid of 7 m about the middle of the hall. Their places are
  measured from the picture, with the camera of each frame solved against the hall's own props and the two splines
  (within about 0.3 m); the recording shows every square of the west and south sides, and those of the north-east
  where it passes.

  Designed (docs/design/designed-values.md, "Dark Mysteries"): how long the platforms run (`run_ms/0`, 90 s; the
  recording shows them 54 s after the use and no more at 107 s), and that a use while they run gives the full time
  again and starts nothing new. Logs `[DarkMysteries]`.
  """
  use BezgelorWorld.Script, creature: 26_651

  require Logger

  alias BezgelorWorld.Script.Context

  @explorer 3
  @platform_unit 11
  @lift 35_050
  @square 26_648

  # {spline, the place of its lower end}
  @lifts [{10_568, {-5122.45, -1147.0, 372.0}}, {10_569, {-5122.45, -1147.0, 450.0}}]

  # The upper end of the lifts, the middle of the hall and the grid: square {i, j} is i steps west of x0, j south of z0.
  @floor -1132.7
  @x0 -5132.2
  @z0 411.0
  @step 7.0
  # The long side of the figure on each square lies north and south.
  @square_yaw :math.pi() / 2

  # Beside the lifts, on their line.
  @landings [{-5131.6, @floor, 372.0}, {-5131.6, @floor, 450.0}]
  @ledge [{9, -1}, {9, 0}, {9, 1}]

  # The first pattern, and the one that takes turns with it.
  @first [{0, -4}, {1, -4}, {2, -2}, {2, 0}, {3, 0}, {2, 2}, {0, 4}, {1, 4}] ++
           [{5, -1}, {5, 1}, {7, -3}, {7, 0}, {7, 3}, {9, -4}]
  @second [
            {1, -3},
            {1, -2},
            {1, 0},
            {1, 2},
            {1, 3},
            {3, -4},
            {3, -2},
            {3, -1},
            {3, 1},
            {3, 2},
            {3, 4}
          ] ++
            [{5, 0}, {6, -4}, {6, 0}, {6, 4}, {8, 0}, {8, 1}]

  @turn_ms 6_000
  @stands_ms 7_000
  @run_ms 90_000

  @doc "How long the platforms run after the last use of the panel (ms)."
  def run_ms, do: @run_ms

  @doc "The time from one pattern to the next (ms)."
  def turn_ms, do: @turn_ms

  @doc "The places of pattern `n` (0 the first)."
  def pattern(n), do: Enum.map(if(rem(n, 2) == 0, do: @first, else: @second), &place/1)

  @doc "The places of the squares that stand all the time."
  def standing, do: @landings ++ Enum.map(@ledge, &place/1)

  defp place({i, j}), do: {@x0 - i * @step, @floor, @z0 + j * @step}

  @impl true
  def on_load(_ctx), do: {[], %{until: nil}}

  @impl true
  def on_activate(%{path: @explorer} = player, _unit, :activate, ctx) do
    s = Context.state(ctx)
    until = Context.now(ctx) + @run_ms

    Logger.info(
      "[DarkMysteries] #{Map.get(player, :name)} uses the panel#{if s.until, do: " again"}"
    )

    if s.until,
      do: {[], %{s | until: until}},
      else: {lifts() ++ squares(standing(), :run) ++ turn(0), %{s | until: until}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:turn, n, ctx) do
    s = Context.state(ctx)

    if Context.now(ctx) + div(@turn_ms, 2) >= s.until do
      Logger.info("[DarkMysteries] the platforms go after #{n} patterns")

      {[
         {:cancel_timers}
         | Enum.map([:run, {:pattern, n - 1}, {:pattern, n - 2}], &{:despawn, {:spawned, &1}})
       ], %{s | until: nil}}
    else
      turn(n)
    end
  end

  def on_timer({:gone, n}, _data, _ctx), do: [{:despawn, {:spawned, {:pattern, n}}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp turn(n) do
    squares(pattern(n), {:pattern, n}) ++
      [{:timer, {:gone, n}, @stands_ms}, {:timer, :turn, @turn_ms, n + 1}]
  end

  defp lifts do
    for {spline, at} <- @lifts,
        do: platform(@lift, at, %{tag: :run, rail: {spline, :back_and_forth}})
  end

  defp squares(places, tag),
    do: Enum.map(places, &platform(@square, &1, %{tag: tag, yaw: @square_yaw}))

  # (`birth`: each forms with its model's own appearing effect)
  defp platform(creature, at, opts),
    do:
      {:spawn, creature, at,
       Map.merge(%{entity_type: @platform_unit, keep_height: true, birth: true}, opts)}
end
