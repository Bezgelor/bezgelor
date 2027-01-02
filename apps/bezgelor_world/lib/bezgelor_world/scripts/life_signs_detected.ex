defmodule BezgelorWorld.Scripts.LifeSignsDetected do
  @moduledoc """
  "Life Signs Detected" (Farside; Exile Quest2 6151, Dominion 6455; GitHub #923): the holographic life sign detector, Spell4
  32680, which the quest puts on the tracker (`BezgelorWorld.Quest.Abilities`, `@quest_line_devices`). Its only row is a
  RavelSignal to retail's server script; its cast does no step.

  In two recordings of the live game (BLIwDKDgPAk 21:48 to 21:58 for the Exiles, vMWZsFVgT8c 4:27 on for the Dominion) a ball
  of light comes up where the player stands and runs ahead of them for 10 s, and leaves a beam of light on the ground every half
  second. The ball is Creature2 28044 "Life Sign Detection Visual - Q6151". The beams are the spell of the same name, 40387:
  twenty visuals 500 ms apart, 3 s each. They are target visuals, so the ball casts it on itself.

  Each of the four steps has its stretch of the way: four splines of the client, each from the end of the one before, from
  Arcanus Base through the ravine to the quest's last marker, and each ends in the marker of its step. The ball goes along the
  stretch of the first step that is open and waits at its end until its time is up, as the first recording shows twice (23:19 to
  23:23 at the crates, 29:07 to 29:10 at the tunnel). No table ties the splines to the quest: 27 of the 42 places where players'
  add-ons saw a 28044 (the Jabbithole archive) lie within 10 m of them. From wherever the player stands the ball runs straight to
  the nearest point of the stretch first (docs/design/designed-values.md, "The life sign detector").
  """
  use BezgelorWorld.Script, spell: 32_680

  alias BezgelorCore.Spline
  alias BezgelorData.Terrain
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Taxi

  @farside 1421
  @orb 28_044
  @beams 40_387
  @quests [6151, 6455]
  # One for each step of the quest, in their order.
  @splines [7794, 7791, 7792, 7793]
  @life_ms 10_000
  # As fast as a player who sprints (12 m/s in the client): in the recording they pass a beam every half second, as the beams
  # are laid, and the orb's lead stays 1.3 to 1.6 s from 21:54 to 21:59.
  @speed 12.0
  # A point of the way, and of the line to it, every so many metres.
  @step_m 4.0

  @doc "How long the orb lasts (ms), and its speed (m/s)."
  def run, do: {@life_ms, @speed}

  @impl true
  def on_cast(player, _detector, _targets, ctx) do
    case Context.player(ctx, player) do
      %{position: at} ->
        tag = {:orb, player}

        [
          {:despawn, {:spawned, tag}},
          {:spawn, @orb, at, %{tag: tag, only_for: player, keep_height: true}},
          {:move_path, {:spawned, tag}, ahead(at, step(ctx, player)), @speed},
          {:cast, {:spawned, tag}, @beams, {:spawned, tag},
           visual_only: true, visual_target: true, keep_rotation: true},
          {:timer, tag, @life_ms}
        ]

      _ ->
        :ok
    end
  end

  @impl true
  def on_timer({:orb, _player} = tag, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # The player's first step that is open, from 0; the last one when none is (the button stays on the finished quest).
  defp step(ctx, player) do
    done = Enum.find_value(@quests, [], &Context.quest_objectives(ctx, player, &1))
    done |> Enum.take_while(&(&1 > 0)) |> length() |> min(length(@splines) - 1)
  end

  @doc """
  The path of an orb that comes up at `at` with the quest at `step` (from 0): over the ground to the nearest point of that step's
  stretch of the way, and on along it, as far as it gets in its time. At its end it stays.
  """
  @spec ahead(Context.position(), 0..3) :: [Context.position(), ...]
  def ahead(at, step) do
    way = way(step)
    {nearest, n} = way |> Enum.with_index() |> Enum.min_by(fn {point, _} -> across(point, at) end)

    (line(at, nearest) ++ Enum.drop(way, n + 1))
    |> within(at, @speed * @life_ms / 1000)
    |> Enum.map(&on_the_ground/1)
  end

  @doc "The stretch of the way for a step of the quest (from 0), a point every few metres, as the client has it."
  @spec way(0..3) :: [Context.position()]
  def way(step) do
    {:ok, spline} = @splines |> Enum.at(step) |> Taxi.spline(1.0)
    steps = ceil(spline.cycle_ms / 1000 / @step_m)
    for i <- 0..steps, do: Spline.position_at_offset(spline, i / steps)
  end

  defp line({x, y, z} = from, {tx, ty, tz} = to) do
    steps = max(ceil(across(from, to) / @step_m), 1)
    for i <- 1..steps, f = i / steps, do: {x + (tx - x) * f, y + (ty - y) * f, z + (tz - z) * f}
  end

  # The points of `path` from `at` on, up to `metres` along it (at least one).
  defp within([first | _] = path, at, metres) do
    path
    |> Enum.reduce_while({at, 0.0, []}, fn point, {from, gone, kept} ->
      gone = gone + across(from, point)

      if gone <= metres,
        do: {:cont, {point, gone, [point | kept]}},
        else: {:halt, {from, gone, kept}}
    end)
    |> then(fn
      {_, _, []} -> [first]
      {_, _, kept} -> Enum.reverse(kept)
    end)
  end

  defp on_the_ground({x, y, z}), do: {x, Terrain.height_at(@farside, x, z) || y, z}

  defp across({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
