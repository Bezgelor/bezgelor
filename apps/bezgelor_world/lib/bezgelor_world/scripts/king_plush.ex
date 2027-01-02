defmodule BezgelorWorld.Scripts.KingPlush do
  @moduledoc """
  King Plush (Creature2 71731; world boss, public event 847, King Plush's Kingdom in Galeras, Eastern's world): the
  encounter block in `world-bosses.json` plus the mechanics his Spell4 rows imply, Level 2. Research:
  `docs/world-bosses/king-plush.md`, `docs/research/2026-10-13-world-bosses-level-2c.md`.

  **What the public record says** (reference): the Reloaded patch put "a swank dust devil in Galeras potentially
  leading to a showdown with a deadly plushie-obsessed Murgh" there (he replaced Doomthorn); the Gaiscioch world
  boss thread says "jump before his air attack lands". Everything else is read from the client's tables
  (**derived**: spells, cast times, telegraphs, the cast chain) and every cadence is a **guess**.

    * **Windbreak** (82568) is a 16 s cast whose Proxy starts the Blocking row (82453) at once: a 60 m, 300 degree
      cone of damage every 0.5 s for 15 s (the 60 degrees behind him are out of it), and, 15 s after the start,
      Moment of Opportunity (82488: Vulnerable for 7 s, 50% more damage taken) which proxies A Foul Wind Blows
      (82475: a cone *behind* him, a damage-over-time and a disorient). The tables give the proxies a delay of 15 s,
      which the spell pipeline waits, so the whole chain is the pipeline's and runs on the tables' timeline.
    * **Whirlwind Uppercut** (82467: the tank buster), **Foul Weather** (82456: a lightning strike under a player,
      three five seconds apart, from a hazard unit) and the autos are the pipeline's too.
    * **King Crusher** (82499): a 14 s cast; when the bar runs out (`on_cast_completed`) the Ground Slam hits
      everyone it did not already hit (**designed**: 5.0 x assault power, physical). The Gaiscioch line reads it as
      the "air attack" the players jump, and its rows ask for it (damage 217149 and push 217150, target prerequisite
      12848): neither they nor the slam land on a player in a jump (`Zone.Jump`).

  Not built: the pushes on players (ForcedMove, #274), a warning before instant casts (#273),
  the Dust Devil that carries players up (no creature, spawn or script for it in the data), a simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @windbreak 82_568
  @king_crusher 82_499
  @crusher_power 5.0

  @boss_name "King Plush"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{82_467 => "whirlwind_uppercut", 82_456 => "foul_weather", 82_568 => "windbreak", 82_499 => "king_crusher"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{windbreaks: 0, crushes: 0})}
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index))

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index))

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # The Windbreak bar ran out: the wind has blown its 15 s, the Vulnerable window and the Foul Wind follow.
  @impl true
  def on_cast_completed(@windbreak, _hit, ctx) do
    s = state(ctx)
    Logger.info("[Script] King Plush's Windbreak is over", zone_id: ctx.world_id)
    BossKit.mechanic(@boss_name, "windbreak", "completed")
    {[], %{s | windbreaks: s.windbreaks + 1}}
  end

  # King Crusher landed: everyone it did not already hit takes the slam, but for the players in a jump.
  def on_cast_completed(@king_crusher, hit, ctx) do
    hit = hit ++ for(%{guid: guid} <- Context.players(ctx), Context.jumping?(ctx, guid), do: guid)
    s = state(ctx)
    Logger.info("[Script] King Plush's King Crusher lands", zone_id: ctx.world_id)
    BossKit.mechanic(@boss_name, "king_crusher", "landed")

    {BossKit.hurt_all(ctx, @king_crusher, @crusher_power, BossKit.physical(), hit),
     %{s | crushes: s.crushes + 1}}
  end

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_evade(ctx), do: BossKit.cleanup_first(super(ctx), [], ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: BossKit.cleanup_first(super(killer, ctx), [], ctx, &reset/1)

  defp follow(result, nil), do: result

  defp follow(result, %{spell4_id: spell}) do
    if BossKit.cast?(result, spell), do: BossKit.mechanic(@boss_name, Map.get(@mechanics, spell), "cast")
    result
  end

  defp reset(s), do: %{s | windbreaks: 0, crushes: 0}
end
