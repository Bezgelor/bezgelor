defmodule BezgelorWorld.Scripts.Grendelus do
  @moduledoc """
  Grendelus the Guardian (Creature2 33734; world boss, public event 593, the Grove of the Guardian in
  Celestion): the encounter block in `world-bosses.json` plus the mechanics his Spell4 rows imply, Level 2.
  Research: `docs/world-bosses/grendelus.md`, `docs/research/2026-10-13-world-bosses-level-2b.md`.

  **What the public record says** (reference): "some of his mechanics drop AoEs in large areas" (Dulfy,
  2014-07-24) and "interrupt his bomb immediately" (the Gaiscioch world boss thread); Jabbithole's launch-era page lists
  Infuse Ground, Energy Boulder, Swipe and Pound (the final tables drop the boulder). The rest is read from the
  client's tables (**derived**) and every cadence is a **guess**.

    * **Infuse Ground** (63215 -> 63220): a 4 m circle under the tank that stays infused: 1.0 x assault power a
      second (physical) for the spell's own 180 s. It is a **zone** (`BossKit`) with an Infused Ground unit (57144)
      that casts the circle so that it stays drawn. Designed: at most 6 pools stand at once (the oldest goes
      when a seventh comes), because a 180 s pool every 22 s would otherwise cover the arena.
    * **Augmentation Bomb** (63364 -> 63450): an Augmentation Bomb (57006, Raid Prime) is set down where the
      player stood and starts a 15 s cast (63431). **Designed**: if it still lives when the cast ends it
      explodes, 4.0 x assault power physical within 30 m (the table's Damage row has no telegraph); killing
      it first stops it. The public record says to "interrupt" it: read as stopping it, whichever way
      (a guess: the bomb is the only bomb spell, and its 15 s cast fits).
    * **Summon Probe** (63484): four Grendelus Probes (56993) for 30 s; each casts **Scorching Beam**
      (63478: a 30 s channel, a 3 m circle) at a player of its own.
    * **Empower Tower** (63556 -> 66514): the Empowered Eldan Tower (57042) casts **Energy Overload**
      (63464): 5 s of warning, then 40 s of a circle of 20 m and nine arcs (rings at 22.5, 34 and 45.5 m, 120
      degrees apart) that burn every second: a **zone** with the table's ten shapes. Where the tower stands is a guess
      (25 m from him toward a player; no capture of Exo-Site N22 survives).

  Not built: the Energy Boulder of the launch kit, the interrupt on the bomb's cast as a defuse (the bomb's
  cast has no script of its own), a warning before the instant casts (#273), a simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @infuse_ground 63_215
  @infused_aura 63_220
  @infused_unit 57_144
  # TelegraphDamage circle[4] of the Infused Ground aura.
  @pool_shape 9_415
  @pool_delay_ms 1_500
  @pool_ms 180_000
  @pool_power 1.0
  @max_pools 6

  @bomb_spell 63_364
  @bomb 57_006
  @bomb_explosion 63_431
  # The bomb is set down when its 1.55 s cast has run.
  @bomb_set_ms 1_600
  @bomb_fuse_ms 15_000
  @bomb_radius 30.0
  @bomb_power 4.0

  @summon_probe 63_484
  @probe 56_993
  @scorching_beam 63_478
  # Its range (Spell4 `max_range`).
  @beam_range 120.0
  @probe_ms 30_000

  @empower_tower 63_556
  @tower 57_042
  @energy_overload 63_464
  # circle[20] and the nine arcs of the active window (t5000-45000).
  @tower_shapes [9_580, 15_451, 15_452, 15_453, 15_454, 15_455, 15_456, 15_457, 15_458, 15_459]
  @tower_warn_ms 5_000
  @tower_ms 40_000
  @tower_power 1.0
  @tower_distance 25.0

  @boss_faction 302
  # The adds hit as hard as the boss's tuning (the encounter's damage scale: 1.0, the retail formula).
  # (his damage value: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(33_734)

  @boss_name "Grendelus"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{63_215 => "infuse_ground", 63_364 => "augmentation_bomb", 63_484 => "summon_probe", 63_556 => "empower_tower"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{zones: %{}, next_zone: 1, pools: [], bombs: %{}})}
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:zone, id}, _data, ctx), do: BossKit.tick_zone(id, ctx, state(ctx))

  # A bomb is set down where its player stood.
  def on_timer({:bomb, tag}, position, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      {[
         {:spawn, @bomb, position, tag: tag, count: 1, level: 50, faction: @boss_faction},
         {:set_flags, {:spawned, tag}, %{passive: true, stationary: true}},
         {:auto_attack, {:spawned, tag}, false},
         {:set_damage_scale, {:spawned, tag}, @add_scale},
         {:cast, {:spawned, tag}, @bomb_explosion, {:spawned, tag}},
         {:timer, {:explode, tag}, @bomb_fuse_ms, position}
       ], %{s | bombs: Map.put(s.bombs, tag, position)}}
    end
  end

  # The fuse has run out: a bomb that lives explodes, one that was killed was stopped.
  def on_timer({:explode, tag}, position, ctx) do
    s = state(ctx)

    if Map.has_key?(s.bombs, tag) do
      alive = Enum.any?(Context.spawned(ctx, tag), &((Context.creature(ctx, &1) || %{alive?: false}).alive?))
      s = %{s | bombs: Map.delete(s.bombs, tag)}

      if alive do
        Logger.info("[Script] Grendelus' Augmentation Bomb explodes", zone_id: ctx.world_id)
        BossKit.mechanic(@boss_name, "augmentation_bomb", "exploded")
        {BossKit.hurt_at(ctx, position, @bomb_radius, @bomb_power, BossKit.physical()) ++ [{:despawn, {:spawned, tag}}], s}
      else
        Logger.info("[Script] Grendelus' Augmentation Bomb was stopped", zone_id: ctx.world_id)
        BossKit.mechanic(@boss_name, "augmentation_bomb", "stopped")
        {[{:despawn, {:spawned, tag}}], s}
      end
    else
      :ok
    end
  end

  # Each Probe lasers a player of its own.
  def on_timer(:probe_beams, _data, ctx) do
    if state(ctx).phase == nil do
      :ok
    else
      probes = Enum.filter(Context.spawned(ctx, :probes), &((Context.creature(ctx, &1) || %{alive?: false}).alive?))
      players = Enum.shuffle(Context.within_reach(ctx, BossKit.group_within(ctx, @beam_range)))

      for {probe, i} <- Enum.with_index(probes), players != [] do
        {:cast, probe, @scorching_beam, Enum.at(players, rem(i, length(players))).guid}
      end
    end
  end

  def on_timer(:probes_gone, _data, _ctx), do: [{:despawn, {:spawned, :probes}}]
  def on_timer(:tower_gone, _data, _ctx), do: [{:despawn, {:spawned, :tower}}]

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

  # The ground stays infused where the cast hit.
  defp after_cast(@infuse_ground, result, ctx) do
    case aimed(result, @infuse_ground, ctx) do
      %{position: position} -> pool(position, state(ctx), ctx)
      _ -> :ok
    end
  end

  # A bomb will be set down where the player stood.
  defp after_cast(@bomb_spell, result, ctx) do
    case aimed(result, @bomb_spell, ctx) do
      %{position: position} -> [{:timer, {:bomb, :"bomb_#{System.unique_integer([:positive])}"}, @bomb_set_ms, position}]
      _ -> :ok
    end
  end

  defp after_cast(@summon_probe, _result, _ctx) do
    [
      {:spawn, @probe, {:around, :self, 8.0}, tag: :probes, count: 4, level: 50, faction: @boss_faction, aggro: true},
      {:set_damage_scale, {:spawned, :probes}, @add_scale},
      {:timer, :probe_beams, 1_000},
      {:timer, :probes_gone, @probe_ms}
    ]
  end

  # The tower stands 25 m from him toward a player and casts Energy Overload.
  defp after_cast(@empower_tower, _result, ctx) do
    s = state(ctx)

    with [] <- Context.spawned(ctx, :tower),
         %{position: from} <- Context.owner(ctx) do
      toward =
        case Context.random_player(ctx, 100.0) do
          %{position: to} -> BossKit.yaw_toward(from, to)
          _ -> 0.0
        end

      position = BossKit.offset(from, toward, 0, @tower_distance)

      {s, _id, zone_actions} =
        BossKit.add_zone(
          s,
          %{
            kind: :energy_overload,
            position: position,
            shapes: @tower_shapes,
            delay_ms: @tower_warn_ms,
            ms: @tower_ms,
            tick_ms: 1_000,
            power: @tower_power,
            school: BossKit.tech()
          },
          ctx
        )

      {[
         {:spawn, @tower, position, tag: :tower, count: 1, level: 50, faction: @boss_faction},
         {:set_flags, {:spawned, :tower}, %{passive: true, stationary: true, invulnerable: true}},
         {:auto_attack, {:spawned, :tower}, false},
         {:cast, {:spawned, :tower}, @energy_overload, {:spawned, :tower}},
         {:timer, :tower_gone, @tower_warn_ms + @tower_ms + 500}
       ] ++ zone_actions, s}
    else
      _ -> :ok
    end
  end

  defp after_cast(_spell, _result, _ctx), do: :ok

  # -- the infused ground ----------------------------------------------------------------

  defp pool(position, s, ctx) do
    {dropped, s} = drop_oldest_pool(s)
    tag = :"pool_#{System.unique_integer([:positive])}"

    {s, _id, zone_actions} =
      BossKit.add_zone(
        s,
        %{
          kind: :infused_ground,
          position: position,
          shapes: [@pool_shape],
          delay_ms: @pool_delay_ms,
          ms: @pool_ms,
          tick_ms: 1_000,
          power: @pool_power,
          school: BossKit.physical(),
          tag: tag
        },
        ctx
      )

    unit = [
      {:spawn, @infused_unit, position, tag: tag, count: 1, level: 50, faction: @boss_faction},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
      {:auto_attack, {:spawned, tag}, false},
      {:cast, {:spawned, tag}, @infused_aura, {:spawned, tag}}
    ]

    {dropped ++ unit ++ zone_actions, %{s | pools: s.pools ++ [tag]}}
  end

  # A seventh pool takes the oldest down (designed).
  defp drop_oldest_pool(%{pools: pools} = s) when length(pools) >= @max_pools do
    [oldest | rest] = pools
    zones = s.zones |> Enum.reject(fn {_id, z} -> z.tag == oldest end) |> Map.new()
    {[{:despawn, {:spawned, oldest}}], %{s | pools: rest, zones: zones}}
  end

  defp drop_oldest_pool(s), do: {[], s}

  # -- helpers -------------------------------------------------------------------------

  # The unit a result aimed `spell` at (a view), or nil.
  defp aimed(result, spell, ctx) do
    target = result |> BossKit.actions_of() |> Enum.find_value(fn {:cast, _, ^spell, t} -> t; _ -> nil end)
    guid = if is_list(target), do: List.first(target), else: target
    # (an ability aimed at his `target` carries `:target`: the player he is fighting, or a pet, a Tier 8 Geist)
    guid = if guid == :target, do: (Context.owner(ctx) || %{})[:target], else: guid
    if is_integer(guid), do: Context.unit(ctx, guid)
  end

  # What to take away when the fight ends: the pools, the bombs, the probes and the tower.
  defp gone(ctx) do
    s = state(ctx)
    {actions, _} = BossKit.clear_zones(s)

    [
      {:despawn, {:spawned, :probes}},
      {:despawn, {:spawned, :tower}}
      | for(tag <- Map.keys(s.bombs), do: {:despawn, {:spawned, tag}})
    ] ++ actions
  end

  defp reset(s), do: %{s | zones: %{}, pools: [], bombs: %{}}
end
