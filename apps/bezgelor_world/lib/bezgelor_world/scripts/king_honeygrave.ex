defmodule BezgelorWorld.Scripts.KingHoneygrave do
  @moduledoc """
  King Honeygrave (Creature2 29688; world boss, public event 372, the Protostar Honeyworks in Auroria): the
  encounter block in `world-bosses.json` plus the mechanics his Spell4 rows imply, Level 2. Research:
  `docs/world-bosses/king-honeygrave.md`, `docs/research/2026-10-13-world-bosses-level-2b.md`.

  **What the public record says** (reference): "he goes invulnerable to heal; kill the healing hives during
  those phases" (the Gaiscioch world boss thread); at launch he reset mid-fight and was "always up" (Dulfy,
  2014-07-24), and the Reloaded patch made him stay in his encounter space (the leash); Jabbithole's page
  (Drop 5) lists Sting, Stinger Flurry, Needle, Honey Blast, Stinger Charge, Lingering Venom and Mending
  Swarm. The rest is read from the client's tables (**derived**) and every cadence is a **guess**.

    * **Stinger Flurry** (64829: a 15 m cone of three stings, then a knockdown), **Honey Blast** (41430: a 6.3 s
      cast, five missiles whose pools snare and hurt) and **Encircling Swarm** (83335: the Storm of the
      Hivelord, an 8 s cast whose rings close in from the edge) are the spell pipeline's.
    * **Stir the Swarm** (41521): a 3 s cast, then **Sting of the Swarm** (41520) hurts the whole group with magic
      damage (1.0 x support power) every 3 s, three times (designed: the Proxy row ticks every 3 s without an end).
    * **Wandering Swarms** (65454): a 10 s channel that sends out a Wandering Swarm (72182) every 2 s; each
      lives 15 s (the summon's duration) and stings whoever it reaches.
    * **The heal phases** (**designed**: the public record gives no thresholds; 75, 50 and 25% of his health):
      he becomes invulnerable (Shielding Swarm 41467's UnitStateSet), three Buzzbing Hives (39458, his faction)
      rise round him, and while a hive lives it mends him (Mending Swarm: designed as 0.25% of his health per hive
      every 2 s). The phase ends when the last hive is dead, or after 60 s (Blinding Swarm's duration).

  Not built: the Blinding Swarm's full-screen effect and forced action (41482), Fury of the Swarm's ramp
  (82866), the Hive Explosion knockback (83337, #274), a warning before instant casts (#273), a simulator
  run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @stir_the_swarm 41_521
  @wandering_swarms 65_454
  @summon_swarm 41_468

  @sting_pulses [3_000, 6_000, 9_000]
  @sting_power 1.0

  @swarm 72_182
  @swarm_pulses 5
  @swarm_every_ms 2_000
  @swarm_ms 15_000

  @hive 39_458
  @hive_count 3
  @heal_thresholds [75.0, 50.0, 25.0]
  @heal_tick_ms 2_000
  @heal_share 0.0025
  @heal_max_ms 60_000

  @boss_faction 901
  # The adds hit as hard as the boss's tuning (the encounter's damage scale: 1.0, the retail formula).
  # (lower while the boss is held: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(29_688)

  @boss_name "King Honeygrave"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{64_829 => "stinger_flurry", 41_430 => "honey_blast", 41_521 => "stir_the_swarm", 65_454 => "wandering_swarms", 83_335 => "encircling_swarm"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{zones: %{}, next_zone: 1, healing: false, healed: MapSet.new()})}
    end)
  end

  # A heal phase begins when his health reaches 75, 50 or 25%.
  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      s = state(ctx)

      with false <- s.healing,
           true <- s.phase != nil,
           %{health_pct: pct, alive?: true} <- Context.owner(ctx),
           threshold when not is_nil(threshold) <- Enum.find(@heal_thresholds, &(pct <= &1 and not MapSet.member?(s.healed, &1))) do
        begin_heal(threshold, %{s | healed: MapSet.put(s.healed, threshold)}, ctx)
      else
        _ -> :ok
      end
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:zone, id}, _data, ctx), do: BossKit.tick_zone(id, ctx, state(ctx))

  # Sting of the Swarm: the whole group.
  def on_timer({:sting, _n}, _data, ctx) do
    if state(ctx).phase != nil, do: BossKit.hurt_list(ctx, Enum.filter(Context.players(ctx), & &1.alive?), @sting_power, BossKit.magic()), else: :ok
  end

  # A Wandering Swarm comes out near a player.
  def on_timer({:swarm, _n}, _data, ctx) do
    with true <- state(ctx).phase != nil,
         %{position: {x, y, z}} <- Context.random_player(ctx, 100.0) do
      angle = :rand.uniform() * 2 * :math.pi()

      [
        {:spawn, @swarm, {x + :math.cos(angle) * 6.0, y, z + :math.sin(angle) * 6.0}, tag: :swarms, count: 1, level: 50, faction: @boss_faction, aggro: true},
        {:set_damage_scale, {:spawned, :swarms}, @add_scale},
        {:timer, :swarms_gone, @swarm_ms + 500}
      ]
    else
      _ -> :ok
    end
  end

  def on_timer(:swarms_gone, _data, ctx) do
    # (the pulses go on for 10 s and each swarm lives 15 s: the last one's timer clears the rest)
    if Enum.any?(Context.spawned(ctx, :swarms)), do: [{:despawn, {:spawned, :swarms}}], else: :ok
  end

  # Mending Swarm: every living hive mends him; the phase ends with the last hive.
  def on_timer(:heal_tick, _data, ctx) do
    s = state(ctx)

    if s.healing do
      hives = Enum.count(Context.spawned(ctx, :hives), &((Context.creature(ctx, &1) || %{alive?: false}).alive?))

      case Context.owner(ctx) do
        _ when hives == 0 ->
          end_heal(:hives_dead, s, ctx)

        %{health: health, max_health: max} when is_integer(health) and is_integer(max) ->
          mend = trunc(max * @heal_share * hives)
          {[{:set_health, :self, min(health + mend, max)}, {:timer, :heal_tick, @heal_tick_ms}], s}

        _ ->
          :ok
      end
    else
      :ok
    end
  end

  def on_timer(:heal_end, _data, ctx) do
    s = state(ctx)
    if s.healing, do: end_heal(:time_up, s, ctx), else: :ok
  end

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

  # Three pulses of Sting of the Swarm after the cast.
  defp after_cast(@stir_the_swarm, _result, _ctx),
    do: for({ms, n} <- Enum.with_index(@sting_pulses), do: {:timer, {:sting, n}, ms})

  # A swarm every 2 s for the channel's 10 s.
  defp after_cast(@wandering_swarms, _result, _ctx),
    do: for(n <- 0..(@swarm_pulses - 1), do: {:timer, {:swarm, n}, 1_000 + n * @swarm_every_ms})

  defp after_cast(_spell, _result, _ctx), do: :ok

  # -- the heal phase -------------------------------------------------------------------

  defp begin_heal(threshold, s, ctx) do
    Logger.info("[Script] King Honeygrave shields himself at #{threshold}% (hives rise)", zone_id: ctx.world_id)
    BossKit.mechanic(@boss_name, "heal_phase", "started")

    {[
       {:set_flags, :self, %{invulnerable: true}},
       {:cast, :self, @summon_swarm, :self},
       {:spawn, @hive, {:around, :self, 12.0}, tag: :hives, count: @hive_count, level: 50, faction: @boss_faction},
       {:set_flags, {:spawned, :hives}, %{passive: true, stationary: true}},
       {:auto_attack, {:spawned, :hives}, false},
       {:timer, :heal_tick, @heal_tick_ms},
       {:timer, :heal_end, @heal_max_ms}
     ], %{s | healing: true}}
  end

  defp end_heal(reason, s, ctx) do
    Logger.info("[Script] King Honeygrave's shield ends (#{reason})", zone_id: ctx.world_id)
    BossKit.mechanic(@boss_name, "heal_phase", Atom.to_string(reason))

    {[
       {:set_flags, :self, %{invulnerable: false}},
       {:despawn, {:spawned, :hives}},
       {:cancel_timer, :heal_tick},
       {:cancel_timer, :heal_end}
     ], %{s | healing: false}}
  end

  # What to take away when the fight ends: the hives, the swarms and the shield.
  defp gone(ctx) do
    {actions, _} = BossKit.clear_zones(state(ctx))

    [
      {:set_flags, :self, %{invulnerable: false}},
      {:despawn, {:spawned, :hives}},
      {:despawn, {:spawned, :swarms}}
      | actions
    ]
  end

  defp reset(s), do: %{s | zones: %{}, healing: false, healed: MapSet.new()}
end
