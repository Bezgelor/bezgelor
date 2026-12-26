defmodule BezgelorWorld.Scripts.BlackheartDetonators do
  @moduledoc """
  The Blackheart Detonators of the Gildgrass Battlefront (Creature2 27456, Auroria): each runs from the village to the
  manor's wall, blows up there, and another comes ("Disable the Detonators" 6332, "Detonator Duplicates" 6346;
  GitHub #3209).

  From the capture (`creature_spawns.json`): two routes, the client's splines 7738 (to the west side of the gate) and
  7739 (east), one detonator on its way along each at 10 m/s and one that waits at its start. They were read as four
  lasting units, so two ran once when the zone loaded and then stood at the wall for good, and two never moved. This
  script takes the four away and runs the routes.

  From a recording of the quests: a detonator goes off at the west wall every 21.8 s (three times over 218 s), at the
  east one 0.8 s after it; its route is 1.1 s shorter, so it sets off 1.9 s after the west one. The blast is the
  client's own unit for it, "Invis Unit - Detonator FX UNIT" (28143), whose action set holds the explosions, the pieces
  and the fire that goes on smouldering; it stays until the next blast.

  A detonator does not turn on a player who hits it, and one held up on its way blows up when it gets to the wall.
  Everyone who hit one shares its kill. Nobody near, nobody runs. docs/design/designed-values.md, "Blackheart
  Detonators".
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.{Context, TimedHazard}

  @detonator 27_456
  @blast 28_143
  @speed 10.0
  @every_ms 21_800
  # Designed: the next one stands at the start 2 s after the last has set off (the capture has one waiting and one
  # running).
  @next_ms 2_000

  # route => {spline, where the captured one waits, its yaw, how long after the other route it sets off}
  @routes %{
    west: {7738, {-2069.207, -918.954, -767.266}, 0.0, 0},
    east: {7739, {-1959.024, -925.308, -775.685}, 0.055, 1_900}
  }
  # The middle of the field and how far off a player keeps the routes running.
  @field {-2015.0, -915.0, -835.0}
  @watch_m 250.0

  # A runner that is held up on its way (a stun) blows up when it gets there, looked for this often and this long.
  @look_ms 250
  @late_ms 20_000
  @at_wall_m 2.0

  @flags %{passive: true, never_fights: true, shared_kill: true}

  @doc "The routes' names."
  def routes, do: Map.keys(@routes)

  @doc "How often a detonator sets off on a route (ms)."
  def every_ms, do: @every_ms

  @doc "The points a detonator runs through on `route`, from where it waits to the wall."
  def path(route) do
    {spline, start, _yaw, _after} = @routes[route]
    # (the last node is there twice)
    [start | spline |> TimedHazard.lane() |> Enum.dedup()]
  end

  @doc "How long the run along `route` takes (ms)."
  def run_ms(route), do: round(TimedHazard.length_of(path(route)) / @speed * 1000)

  @impl true
  def on_load(_ctx) do
    starts = for {route, {_, _, _, late}} <- @routes, do: {:timer, {:go, route}, @every_ms + late}
    waiting = Enum.flat_map(routes(), &waiter(&1, 0))

    {[{:despawn, {:creature_id, @detonator}}] ++ waiting ++ starts,
     Map.new(@routes, fn {route, _} -> {route, 0} end)}
  end

  @impl true
  def on_timer({:go, route}, _data, ctx) do
    again = {:timer, {:go, route}, @every_ms}

    if Context.players_in_range(ctx, @field, @watch_m) == [] do
      [again]
    else
      # Three numbers in turn: a run, with the time it may come late, is over before its number is used again.
      n = Context.state(ctx)[route]
      next = rem(n + 1, 3)
      runner = {:spawned, {route, n}}

      {[
         again,
         {:patrol, {:alive, runner}, tl(path(route)), %{speed: @speed, mode: :one_shot}},
         {:timer, {:wall, route, n}, run_ms(route), 0},
         {:timer, {:next, route, next}, @next_ms}
       ], Map.put(Context.state(ctx), route, next)}
    end
  end

  def on_timer({:next, route, n}, _data, _ctx),
    do: [{:despawn, {:spawned, {route, n}}} | waiter(route, n)]

  def on_timer({:wall, route, n}, waited, ctx) do
    wall = List.last(path(route))

    # One killed on its way blows up nothing; its body lies where it fell.
    runner =
      Enum.find_value(Context.spawned(ctx, {route, n}), fn guid ->
        with %{alive?: true} = creature <- Context.creature(ctx, guid),
             do: creature,
             else: (_ -> nil)
      end)

    cond do
      runner == nil ->
        :ok

      Context.distance(runner.position, wall) <= @at_wall_m ->
        [
          {:despawn, {:spawned, {:blast, route}}},
          {:spawn, @blast, wall, tag: {:blast, route}},
          {:despawn, {:spawned, {route, n}}}
        ]

      waited < @late_ms ->
        [{:timer, {:wall, route, n}, @look_ms, waited + @look_ms}]

      true ->
        [{:despawn, {:spawned, {route, n}}}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp waiter(route, n) do
    {_spline, at, yaw, _late} = @routes[route]

    [
      {:spawn, @detonator, at, tag: {route, n}, yaw: yaw, level: 18},
      {:set_flags, {:spawned, {route, n}}, @flags}
    ]
  end
end
