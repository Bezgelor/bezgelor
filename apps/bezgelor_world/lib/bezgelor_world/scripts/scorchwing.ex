defmodule BezgelorWorld.Scripts.Scorchwing do
  @moduledoc """
  Scorchwing (Creature2 53918; world boss, public event 855, Blighthaven): the encounter block in
  `world-bosses.json` plus the mechanics her Spell4 rows imply, Level 2. Research:
  `docs/world-bosses/scorchwing.md`, `docs/research/2026-10-13-world-bosses-level-2.md`.

  **What the public record says** (reference): she was added in Drop 1 with 12,500,000 health and
  respawned about every 90 minutes then (Dulfy's world boss guide, 2014-07-24); the 11 September 2014
  patch reduced her health, made her damageable "during the Molten Phase" and stopped her regenerating
  "during the Hatching Phase"; the Reloaded patch made her Scorchlings five-player creatures. Jabbithole
  (archived) lists her abilities: Wind Buffet, Wind Buffet (Flames), Peck, Tear, Flame and Ash, Flame
  Paths, Flame Arcs and Fiery Crash. Everything else is read from the client's tables (**derived**) and
  every cadence is a **guess**.

  **The cycle.** The spells chain: Hatching (70074: a 60 s cast, Disguise for 58 s, summons the
  guardians 70096, then Fixated) -> Fixated (70116: 120 s, then Molten) -> Molten (70126: 60 s, then the
  Interrupt signal 76671, which casts Hatching again). Read together with the patch notes that name the
  Hatching and Molten phases, this module runs her fight as: **Fixated for 120 s** (her flames), then the
  **egg for 60 s** (Hatching and Molten together: she sits disguised, does nothing, and can be damaged;
  the guardians and the fire fields are up), then Fixated again. The guess is the order and the first
  egg at 120 s; the 120 s and 60 s are the spells' own.

  In the Fixated phase the pipeline casts her kit: Flame and Ash (a cone), Flame Paths (a 50 m line
  that burns on for 20 s: a zone), Fiery Crash, Flame Arcs, and Wind Buffet (a 20 s cast, then a
  ring of fire from 50 to 75 m for 20 s: a zone; the knockback of its channel is not built, #274).
  In the egg: two guardians (a Vulcarrion Shaman 59738, whose Regenerating Presence heals her while it
  lives: designed as 0.5% of her health every 2 s, and a Vulcarrion Blazer 59744), four Burning Cinders
  fields for the 60 s (6 m, 3.0 x assault power every 0.75 s) and, after 25 s, four Flickering Flames
  (4 m, 1.8 x assault power every 0.75 s, 30 s).

  Not built: the Disguise (she does not look like an egg: the pipeline has no Disguise effect), the
  Scorchwing's Egg unit (59716), the yetis and the Scorchlings of her plateau.

  Open: the egg's Disguise and unit, the Scorchlings and the Feast yetis (#275), the Wind Buffet push (#274), a
  warning before the instant casts (#273), a simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @flame_paths 69_980
  # rect[10, 17, 50] of the Flaming Path (69993): 20 s, a tick every 0.5 s.
  @path_shape 11_190
  @path_delay_ms 3_500
  @path_ms 20_000
  @path_power {69_993, 3.75}
  @wind_buffet 70_073
  # ring[50, 75] of Wind Buffet (Flames) (70067), 20 s once the 20 s cast has run.
  @ring_shape 11_204
  @wind_cast_ms 20_000
  @ring_ms 20_000
  @ring_power 1.8
  @fiery_crash 69_942

  @fixated_ms 120_000
  @egg_ms 60_000
  @shaman 59_738
  @blazer 59_744
  @cinders 70_098
  @cinder_shape 11_213
  @cinder_power 3.0
  @flame 70_110
  @flame_shape 11_216
  @flame_power 1.8
  @flame_ms 30_000
  @flame_after_ms 25_000
  @field_tick_ms 750
  @field_range 30.0
  @hazard_unit 26_762
  @boss_faction 198
  @shaman_heal_share 0.005
  @shaman_tick_ms 2_000
  # The guardians' damage scale: the boss's (the encounter's tuning: 1.0, the retail formula).
  # (lower while the boss is held: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(53_918)

  @boss_name "Scorchwing"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{69_980 => "flame_paths", 70_073 => "wind_buffet", 69_942 => "fiery_crash", 69_880 => "flame_arcs", 69_922 => "flame_and_ash"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{zones: %{}, next_zone: 1, egg: false, eggs: 0})}
    end)
  end

  # The fight begins in Fixated: the first egg comes after 120 s.
  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn _ctx -> [{:timer, :egg_start, @fixated_ms}] end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    if state(ctx).egg do
      # (she is an egg: nothing is cast until she hatches)
      [{:timer, name, 2_000}]
    else
      follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)
    end
  end

  def on_timer(:egg_start, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      Logger.info("[Script] Scorchwing hatches from an egg in #{@egg_ms} ms (egg #{s.eggs + 1})", zone_id: ctx.world_id)
      {s, fields} = fire_fields(s, ctx)
      BossKit.mechanic(@boss_name, "egg", "started")

      {[
         {:hold, :self, @egg_ms - 2_000},
         {:set_flags, :self, %{stationary: true}},
         {:spawn, @shaman, {:around, :self, 8.0}, tag: :guardians, count: 1, aggro: true, level: 50, faction: @boss_faction},
         {:spawn, @blazer, {:around, :self, 8.0}, tag: :guardians, count: 1, aggro: true, level: 50, faction: @boss_faction},
         {:set_damage_scale, {:spawned, :guardians}, @add_scale},
         {:timer, :shaman_tick, @shaman_tick_ms},
         {:timer, :flames, @flame_after_ms},
         {:timer, :egg_end, @egg_ms}
       ] ++ fields, %{s | egg: true, eggs: s.eggs + 1}}
    end
  end

  def on_timer(:egg_end, _data, ctx) do
    s = state(ctx)
    Logger.info("[Script] Scorchwing has hatched", zone_id: ctx.world_id)
    BossKit.mechanic(@boss_name, "egg", "hatched")

    # (the fire fields go with the egg)
    {zone_actions, s} = BossKit.clear_zones(s)

    {[
       {:set_flags, :self, %{stationary: false}},
       {:despawn, {:spawned, :guardians}},
       {:cancel_timer, :shaman_tick},
       {:cancel_timer, :flames},
       {:timer, :egg_start, @fixated_ms}
     ] ++ zone_actions, %{s | egg: false}}
  end

  # Regenerating Presence: while a Shaman lives she is tended.
  def on_timer(:shaman_tick, _data, ctx) do
    with true <- state(ctx).egg,
         %{health: health, max_health: max} when is_integer(health) and is_integer(max) <- Context.owner(ctx),
         true <- Enum.any?(Context.creatures(ctx, @shaman), & &1.alive?) do
      [{:set_health, :self, min(health + trunc(max * @shaman_heal_share), max)}, {:timer, :shaman_tick, @shaman_tick_ms}]
    else
      _ -> if(state(ctx).egg, do: [{:timer, :shaman_tick, @shaman_tick_ms}], else: :ok)
    end
  end

  # Flickering Flames: four fields that burn for 30 s.
  def on_timer(:flames, _data, ctx) do
    s = state(ctx)

    if s.egg do
      {s, actions} = fields(s, ctx, 4, @flame, @flame_shape, @flame_power, @flame_ms, :flame)
      {actions, s}
    else
      :ok
    end
  end

  def on_timer({:zone, id}, _data, ctx), do: BossKit.tick_zone(id, ctx, state(ctx))
  def on_timer(name, data, ctx), do: super(name, data, ctx)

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

  # Flame Paths leaves the path burning where its line was.
  defp after_cast(@flame_paths, result, ctx) do
    with %{position: from} <- Context.owner(ctx),
         guid when is_integer(guid) <- aimed(result, @flame_paths),
         %{position: to} <- Context.player(ctx, guid) do
      {s, _id, actions} =
        BossKit.add_zone(
          state(ctx),
          %{
            kind: :flaming_path,
            position: from,
            yaw: BossKit.yaw_toward(from, to),
            shapes: [@path_shape],
            delay_ms: @path_delay_ms,
            ms: @path_ms,
            tick_ms: 500,
            power: @path_power
          },
          ctx
        )

      {actions, s}
    else
      _ -> :ok
    end
  end

  # Wind Buffet: when the 20 s cast has run, the ring of fire at the edge burns for 20 s.
  defp after_cast(@wind_buffet, _result, ctx) do
    case Context.owner(ctx) do
      %{position: from} ->
        {s, _id, actions} =
          BossKit.add_zone(
            state(ctx),
            %{
              kind: :wind_buffet_flames,
              position: from,
              yaw: 0.0,
              shapes: [@ring_shape],
              delay_ms: @wind_cast_ms,
              ms: @ring_ms,
              tick_ms: 500,
              power: @ring_power
            },
            ctx
          )

        {actions, s}

      _ ->
        :ok
    end
  end

  defp after_cast(@fiery_crash, _result, _ctx), do: :ok
  defp after_cast(_spell, _result, _ctx), do: :ok

  # -- fire fields (hazard units cast the spell for the circle; the zone keeps the burning going) ------

  # The Burning Cinders for the whole egg phase.
  defp fire_fields(s, ctx), do: fields(s, ctx, 4, @cinders, @cinder_shape, @cinder_power, @egg_ms, :cinder)

  defp fields(s, ctx, count, spell, shape, power, ms, kind) do
    case Context.owner(ctx) do
      %{position: {bx, by, bz}} ->
        Enum.reduce(1..count, {s, []}, fn _, {s, acc} ->
          angle = :rand.uniform() * 2 * :math.pi()
          distance = 6.0 + :rand.uniform() * (@field_range - 6.0)
          position = {bx + :math.cos(angle) * distance, by, bz + :math.sin(angle) * distance}
          tag = :"#{kind}_#{System.unique_integer([:positive])}"

          # (the zone takes the unit with it when it ends)
          {s, _id, zone_actions} =
            BossKit.add_zone(s, %{kind: kind, position: position, shapes: [shape], ms: ms, tick_ms: @field_tick_ms, power: power, tag: tag}, ctx)

          unit = [
            {:spawn, @hazard_unit, position, tag: tag, count: 1, level: 50, faction: @boss_faction},
            {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
            {:auto_attack, {:spawned, tag}, false},
            {:cast, {:spawned, tag}, spell, {:spawned, tag}}
          ]

          {s, acc ++ unit ++ zone_actions}
        end)

      _ ->
        {s, []}
    end
  end

  # -- helpers -------------------------------------------------------------------------

  defp aimed(result, spell) do
    target = result |> BossKit.actions_of() |> Enum.find_value(fn {:cast, _, ^spell, t} -> t; _ -> nil end)
    if is_list(target), do: List.first(target), else: target
  end

  # What to take away when the fight ends: the guardians and the fire fields.
  defp gone(ctx) do
    {actions, _} = BossKit.clear_zones(state(ctx))
    [{:set_flags, :self, %{stationary: false}}, {:despawn, {:spawned, :guardians}} | actions]
  end

  defp reset(s), do: %{s | zones: %{}, egg: false, eggs: 0}
end
