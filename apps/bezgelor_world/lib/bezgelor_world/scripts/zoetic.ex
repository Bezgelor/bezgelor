defmodule BezgelorWorld.Scripts.Zoetic do
  @moduledoc """
  Zoetic (Creature2 43506; world boss, public event 491, The Silent Clearing in Northern Wilderrun, Western's
  world): the encounter block in `world-bosses.json` plus the mechanics his Spell4 rows imply, Level 2. Research:
  `docs/world-bosses/zoetic.md`, `docs/research/2026-10-13-world-bosses-level-2c.md`.

  **What the public record says** (reference): the Reloaded patch made him a level 50 encounter that no longer
  needs the twelve Primal Sacrifices ("Encounter has been updated"); the Gaiscioch thread calls him the hardest world
  boss; the launch-era Jabbithole page (older era) lists Lightning Strike, Raging Storms, Flash Flood, Noxious
  Ground, Rusting Grasp, Swat, Pound, Shocking Explosion, Shocking Strike and Conductive Water. The final tables
  replace that kit with the Reloaded rows below (**derived**); every cadence is a **guess**.

    * **Overgrowth** (69613, the auto), **Flash Flood** (48128: a centre circle and a ring that move players, twelve
      wave cones with a knockback) and **Raging Storms** (69713: a 3 s cast, a 30 s channel over 100 m) are the spell
      pipeline's.
    * **Interrupt armor.** Infinite, except for the 3 s in which he casts Raging Storms: nobody can walk out of 100 m, and the
      client gives him a Moment of Opportunity of his own (82753, "MOO", derived). His armor is then 5, as Kraggar's for
      Boulder Collapse (**designed**: a group has that many interrupts within the cast, one player has not). Interrupted:
      the storm does not come and he is open to the 10 s of his Moment of Opportunity. Otherwise it runs in full.
    * **Thunderclap** (82518): a 3.5 s cast of magic damage with no telegraph; when the bar runs out
      (`on_cast_completed`) it hits everyone its own spell did not (**designed**: 2.0 x support power).
    * **Tornados** (Tornado 82739, creature 59000): while Raging Storms lasts a tornado is set down near a player
      every 5 s; its 4 m circle hurts (magic, every second) for 10 s (the aura's `DespawnUnit` delay).
    * **Nature's Fury** (82755 ticks every 5 s and signals): two forms, **Conduction** (82551: a 4 m circle under a
      player after a 4 s cast, then a Conductive Basin, 82700, for 10 s: it stuns, cc 0 for 4 s, and burns every
      second) and **Rampant Growth** (82684: three 5.5 x 15 m strips 120 degrees apart after a 4 s cast, then
      Hungering Roots, 82698, for 10 s: magic damage every 2 s). They alternate in the data (**designed**).
    * **Mossy Guardians** (59029): every 120 s (the first after 40 s) two more come, up to four; each living one
      casts **Natural Might** (69490: a 6.5 s cast, then a channel of up to 120 s that keeps his magic damage up) on
      him, again when its channel is over. Killing them stops it.
      (**designed**: the tables give the cast and the aura, not who sends the guardians or when.)

  Not built: Storm Shield (82555, the 12 m shield of Flash Flood), the Tornado that finds a guardian (82741,
  82742, 82749), the Infested Roots, Infused Rootbrutes, Swarm and Defiled Ground units (no spell uses them), the
  Primal Sacrifices that give Progenitor Access Particles (#181), a warning before instant casts (#273), a simulator
  run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @raging_storms 69_713
  @storms_cast_ms 3_000
  # Interrupt armor while he casts it (designed: Kraggar's for Boulder Collapse).
  @storms_armor 5
  @moo 82_753
  @thunderclap 82_518
  @thunderclap_power 2.0
  @conduction 82_551
  @rampant_growth 82_684

  @tornado 59_000
  @tornado_shape 15_444
  @tornados 6
  @tornado_every_ms 5_000
  @tornado_ms 10_000

  @basin 82_700
  @basin_shape 11_025
  @cast_4s_ms 4_000
  @nature_ms 10_000
  @roots_shapes [11_049, 15_441, 15_442]

  @guardian 59_029
  @natural_might 69_490
  @guardians_first_ms 40_000
  @guardians_every_ms 120_000
  @guardians_per_call 2
  @guardians_max 4
  @might_every_ms 8_000
  # (a guardian's channel lasts 120 s: it casts again when that is over)
  @might_ms 125_000

  @boss_faction 218
  # The adds hit as hard as the boss's tuning (the encounter's damage scale: 1.0, the retail formula).
  # (his damage value: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(43_506)

  @boss_name "Zoetic"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{48_128 => "flash_flood", 69_713 => "raging_storms", 82_518 => "thunderclap", 82_551 => "conduction", 82_684 => "rampant_growth"}

  @doc "His interrupt armor while he casts Raging Storms (designed)."
  def armor(:raging_storms), do: @storms_armor

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:set_interrupt_armor, :self, -1}, {:set_flags, :self, %{moo_spell: @moo}}],
       Map.merge(state(ctx), %{zones: %{}, next_zone: 1, calls: 0, might: %{}, storms: false})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn _ctx ->
      [{:timer, :guardians, @guardians_first_ms}, {:timer, :might, @might_every_ms}]
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  # The bar of Raging Storms ran out: the storm is there and cannot be stopped.
  def on_timer(:armor_off, _data, ctx), do: {[{:set_interrupt_armor, :self, -1}], %{state(ctx) | storms: false}}

  def on_timer({:zone, id}, _data, ctx), do: BossKit.tick_zone(id, ctx, state(ctx))

  # A tornado is set down near a player (while Raging Storms lasts).
  def on_timer({:tornado, n}, _data, ctx) do
    with true <- state(ctx).phase != nil,
         %{position: {x, y, z}} <- Context.random_player(ctx, 100.0) do
      angle = :rand.uniform() * 2 * :math.pi()
      position = {x + :math.cos(angle) * 5.0, y, z + :math.sin(angle) * 5.0}
      tag = :"tornado_#{n}_#{System.unique_integer([:positive])}"

      {s, _id, zone_actions} =
        BossKit.add_zone(
          state(ctx),
          %{kind: :tornado, position: position, shapes: [@tornado_shape], ms: @tornado_ms, tick_ms: 1_000, power: 1.0, school: BossKit.magic(), tag: tag},
          ctx
        )

      BossKit.mechanic(@boss_name, "tornado", "set")

      {[
         {:spawn, @tornado, position, tag: tag, count: 1, level: 50, faction: @boss_faction},
         {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
         {:auto_attack, {:spawned, tag}, false}
       ] ++ zone_actions, s}
    else
      _ -> :ok
    end
  end

  # Mossy Guardians come: two more, up to four alive.
  def on_timer(:guardians, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      alive = length(living(ctx, :guardians))
      count = min(@guardians_per_call, @guardians_max - alive)
      BossKit.mechanic(@boss_name, "mossy_guardians", "called")

      spawn =
        if count > 0 do
          [
            {:spawn, @guardian, {:around, :self, 15.0}, tag: :guardians, count: count, level: 50, faction: @boss_faction, aggro: true},
            {:set_damage_scale, {:spawned, :guardians}, @add_scale},
            {:timer, :might, 500}
          ]
        else
          []
        end

      {spawn ++ [{:timer, :guardians, @guardians_every_ms}], %{s | calls: s.calls + 1}}
    end
  end

  # Each living guardian casts Natural Might on Zoetic (a 6.5 s cast, then a channel of up to 120 s: once per channel).
  def on_timer(:might, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      now = Context.now(ctx)
      fresh = for g <- living(ctx, :guardians), (last = Map.get(s.might, g)) == nil or now - last >= @might_ms, do: g
      casts = for g <- fresh, do: {:apply_aura, :self, @natural_might, g}
      {casts ++ [{:timer, :might, @might_every_ms}], %{s | might: Enum.reduce(fresh, s.might, &Map.put(&2, &1, now))}}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # Thunderclap's bar ran out: the whole group takes it.
  @impl true
  def on_cast_completed(@thunderclap, hit, ctx) do
    BossKit.mechanic(@boss_name, "thunderclap", "landed")
    BossKit.hurt_all(ctx, @thunderclap, @thunderclap_power, BossKit.magic(), hit)
  end

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  # Raging Storms stopped in its cast: no storm and no tornados. (The interrupt itself opens his Moment of Opportunity, `moo_spell`.)
  @impl true
  def on_interrupted(spell4_ids, ctx) do
    Encounter.chain(super(spell4_ids, ctx), ctx, fn ctx ->
      s = state(ctx)

      if s.storms and @raging_storms in spell4_ids do
        BossKit.mechanic(@boss_name, "raging_storms", "interrupted")
        calm = for n <- 0..(@tornados - 1), do: {:cancel_timer, {:tornado, n}}

        {[{:cancel_timer, :armor_off}, {:set_interrupt_armor, :self, -1} | calm], %{s | storms: false}}
      else
        :ok
      end
    end)
  end

  @impl true
  def on_evade(ctx), do: BossKit.cleanup_first(super(ctx), gone(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: BossKit.cleanup_first(super(killer, ctx), gone(ctx), ctx, &reset/1)

  # -- what a cast implies -----------------------------------------------------------

  defp follow(result, nil, _ctx), do: result

  defp follow(result, %{spell4_id: spell}, ctx) do
    if BossKit.cast?(result, spell) do
      BossKit.mechanic(@boss_name, Map.get(@mechanics, spell), "cast")
      Encounter.chain(result, ctx, fn ctx -> after_cast(spell, result, ctx) end)
    else
      result
    end
  end

  # A tornado every 5 s for the channel's 30 s (the first once the 3 s cast has run).
  # Until then a group can interrupt it.
  defp after_cast(@raging_storms, _result, ctx) do
    tornados = for n <- 0..(@tornados - 1), do: {:timer, {:tornado, n}, @storms_cast_ms + n * @tornado_every_ms}

    {[{:set_interrupt_armor, :self, @storms_armor}, {:timer, :armor_off, @storms_cast_ms + 200}] ++ tornados, %{state(ctx) | storms: true}}
  end

  # The basin forms under the player's feet once the 4 s cast has run.
  defp after_cast(@conduction, result, ctx) do
    case BossKit.aimed(result, @conduction, ctx) do
      %{position: position} ->
        {s, _id, actions} =
          BossKit.add_zone(
            state(ctx),
            %{
              kind: :conductive_basin,
              position: position,
              shapes: [@basin_shape],
              delay_ms: @cast_4s_ms,
              ms: @nature_ms,
              tick_ms: 1_000,
              aura: @basin,
              aura_every_ms: @nature_ms
            },
            ctx
          )

        {actions, s}

      _ ->
        :ok
    end
  end

  # The roots grow where the player stood, after the 4 s cast.
  defp after_cast(@rampant_growth, result, ctx) do
    case BossKit.aimed(result, @rampant_growth, ctx) do
      %{position: position} ->
        {s, _id, actions} =
          BossKit.add_zone(
            state(ctx),
            %{
              kind: :hungering_roots,
              position: position,
              shapes: @roots_shapes,
              delay_ms: @cast_4s_ms,
              ms: @nature_ms,
              tick_ms: 2_000,
              power: {82_698, 1.0},
              school: BossKit.magic()
            },
            ctx
          )

        {actions, s}

      _ ->
        :ok
    end
  end

  defp after_cast(_spell, _result, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------

  # Unit ids of the live creatures this script spawned with `tag`.
  defp living(ctx, tag),
    do: Enum.filter(Context.spawned(ctx, tag), &((Context.creature(ctx, &1) || %{alive?: false}).alive?))

  # What to take away when the fight ends: the zones' tornados, the guardians.
  defp gone(ctx) do
    {actions, _} = BossKit.clear_zones(state(ctx))
    [{:despawn, {:spawned, :guardians}} | actions]
  end

  defp reset(s), do: %{s | zones: %{}, calls: 0, might: %{}, storms: false}
end
