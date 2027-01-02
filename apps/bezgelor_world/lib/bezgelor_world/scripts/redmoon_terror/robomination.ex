defmodule BezgelorWorld.Scripts.RedmoonTerror.Robomination do
  @moduledoc """
  The Robomination (objective 4549; Creature2 66085): the encounter block in `redmoon-terror.json` plus the
  maze. Research: `docs/raids/redmoon-terror.md` ("2. Robomination").

    * **The fight above the compactors** is the JSON's (reference, RaidCore `Robomination.lua`): the Crush that
      follows a player (7.5 s, then 17.5 s), the Incineration Laser (18.5 s, then 42.5 s), the Noxious Belch
      (15.6 s, then 31.75 s) and the Cannon and Flailing Arms every 45 s, new ones only
      when both of the last are down (`at_most`, designed). Killing a Cannon Arm while a
      Flailing Arm lives loses "Defeat the Robomination without killing any Cannon Arm while a Flailing Arm
      is alive" (5349); that is the map script's, which hears every death.
    * **The maze** (reference: at 75 and 50 %, "Robomination sinks down into the trash"; a Scanning Eye 66021
      appears and the raid runs a maze among the compactors, whose rows and columns crush): the boss can't be
      hurt while it lasts. Our maze is designed from those facts: a Scanning Eye (9,200,000 health) stands at the edge of the compactor grid (WorldLocation2 51435-51442, 73 m apart) and the
      compactors crush the position of a random player every 4 s (Crush, Spell4 75120, from a Trash Compactor
      unit 73310); the maze ends when the Eye is dead, or after 60 s, and the Robomination comes up again.
      The maze's real geometry (Spell4 84169-84285, rows and columns of 160 x 8 squares) is not built.

  Script state for the simulator: `maze` (`%{n, until, eye}`), `mazes`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.RedmoonTerror.Fight

  @eye 66_021
  @compactor 73_310
  @crush 75_120
  @grid_centre {-4.0, -203.0, -1334.9}
  @eye_at {-4.0, -203.0, -1295.0}
  @maze_ms 60_000
  @crush_every_ms 4_000
  @check_ms 1_000

  @doc "Where the Scanning Eye stands (designed: the north edge of the grid)."
  def eye_at, do: @eye_at

  @doc "The phase the fight returns to after maze `n`."
  def phase_after(1), do: 2
  def phase_after(_n), do: 3

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.merge(state(ctx), %{maze: nil, mazes: 0})} end)

  @impl true
  def on_signal("maze", _data, ctx) do
    s = state(ctx)

    if s.maze != nil do
      :ok
    else
      n = s.mazes + 1
      Logger.info("[Script] Robomination: maze #{n}", zone_id: ctx.world_id)
      Fight.mechanic(ctx, "Robomination", "maze", "started_#{n}")

      {[
         {:set_flags, :self, %{invulnerable: true, passive: true}},
         {:spawn, @eye, @eye_at, %{tag: :eye, faction: 1209, level: 50, aggro: false}},
         {:timer, :maze_crush, @crush_every_ms},
         {:timer, :maze_check, @check_ms},
         {:timer, :maze_end, @maze_ms}
       ], %{s | maze: %{n: n, until: now(ctx) + @maze_ms}, mazes: n}}
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer(:maze_crush, _data, ctx) do
    s = state(ctx)

    case s.maze && Context.random_player(ctx, 150.0, @grid_centre) do
      %{position: at} ->
        tag = {:crush, now(ctx)}
        Fight.hazard(tag, @compactor, at, @crush, 2_600) ++ [{:timer, :maze_crush, @crush_every_ms}]

      _ ->
        if s.maze, do: [{:timer, :maze_crush, @crush_every_ms}], else: :ok
    end
  end

  def on_timer(:maze_check, _data, ctx) do
    s = state(ctx)

    cond do
      s.maze == nil ->
        :ok

      eye_dead?(ctx) ->
        Logger.info("[Script] Robomination: the Scanning Eye is dead, the maze is over", zone_id: ctx.world_id)
        end_maze(ctx, s, "eye_dead")

      true ->
        [{:timer, :maze_check, @check_ms}]
    end
  end

  def on_timer(:maze_end, _data, ctx) do
    s = state(ctx)
    if s.maze != nil, do: end_maze(ctx, s, "timeout"), else: :ok
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  defp eye_dead?(ctx) do
    case Context.spawned(ctx, :eye) do
      [] -> false
      guids -> Enum.all?(guids, fn g -> match?(%{alive?: false}, Context.creature(ctx, g)) or Context.creature(ctx, g) == nil end)
    end
  end

  defp end_maze(ctx, s, how) do
    Fight.mechanic(ctx, "Robomination", "maze", "over_#{how}")

    {[
       {:cancel_timer, :maze_crush},
       {:cancel_timer, :maze_check},
       {:cancel_timer, :maze_end},
       {:despawn, {:spawned, :eye}},
       {:set_flags, :self, %{invulnerable: false, passive: false}},
       {:signal, :self, :phase, phase_after(s.maze.n)}
     ], %{s | maze: nil}}
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:despawn, {:spawned, :eye}}, {:despawn, {:spawned, :cannon_arms}}, {:despawn, {:spawned, :flail_arms}}],
       Map.merge(state(ctx), %{maze: nil, mazes: 0})}
    end)
  end
end
