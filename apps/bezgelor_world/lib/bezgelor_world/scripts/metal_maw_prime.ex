defmodule BezgelorWorld.Scripts.MetalMawPrime do
  @moduledoc """
  Metal Maw Prime (Creature2 26190; world boss, public event 177, Whitevale): the encounter
  block in `world-bosses.json` plus the mechanics his Spell4 rows imply, Level 2. Research:
  `docs/world-bosses/metal-maw-prime.md`, `docs/research/2026-10-13-world-bosses-level-2.md`.

  The spells, cast times, telegraphs and damage coefficients are **derived** from the client's
  tables; every cadence and threshold is a **guess**; the one thing the public record says of him
  is **reference**: "he becomes untargetable when he flies up to fire lasers" (the Gaiscioch world
  boss thread), which is the Reckless Plasma Barrage.

    * **Thrust Blitz** (69615), **Point Blank Plasma Beam** (66604: a 270 degree cone round him
      and a ring, a knockdown, and a Destructo Drone that lives 3 s), **Genetic Transfiguration**
      (82983) and the Astro Drop (66611) are the spell pipeline's.
    * **Tri-Plasma Beam** (66458, proxying 66459): three parallel lines from him for 30 s,
      4.0 x assault power a second to whoever stands in one (the spell's Damage row, tick 1000). The
      pipeline hits once when the cast has run; the script keeps the lines as a **zone** (`BossKit`)
      and turns them 90 degrees every 10 s (designed: the three "forcedmove" proxies, 66460 / 66467 /
      66468, are the sweeps, a quarter turn each in 2 s; their cadence is a guess).
    * **Genetic Transfiguration**: the line's hits are "deconstructed" (82984: 5% less damage dealt,
      5% more taken, 10 s) and he is "reconstructed" (82985, the reverse, 15 s). Which side gets which
      row is designed (the rows are named Debuff Proxy and Buff Proxy).
    * **Discombobulate** (82997): his group (`BossKit.group_within/2`: who is in the fight, a bystander only within
      40 m) is pulled to him from 15 to 70 m away (83002, a ring the client does not draw), and when the 4 s
      cast has run whoever is within 15 m takes 6.0 x assault power of tech damage (82998). Designed: the
      pipeline has no pull; the script puts players 8 m from him.
    * **Reckless Plasma Barrage** (66606): he flies up (invulnerable), fires missiles from both hands
      (66608: a 4 m circle under a random player every 1.5 s each, 15 s) and crashes down on a player
      (66611). The missile rows carry no Damage; the script deals 1.0 x assault power in the circle
      (guess: the Metal Maw's missile of the same kind is 1.0). The "Aura" (66651 / 66652) is not built.
    * **Deploy Repair Drones** (68529): three Repair Drones (58695) for 120 s. What they do is not
      in the tables (their spell, 66701, is gone): designed as repairs, 1% of his health every 5 s
      for each living drone, so that they are killed.
    * **System Upgrade** (83006): at 60% and 30% of his health (guess) he grows and hits 50% harder with tech
      damage (property 142), stacking.

  Not built: the barrage's aura, the dome and cage that held him, what the Repair Drones really do (#277), a
  warning before the instant missiles (#273), the Data Cache summon (#181), a simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @tri_beam 66_458
  @tri_shapes [15_513, 10_770, 10_783]
  @tri_cast_ms 3_000
  @tri_ms 27_000
  @point_blank 66_604
  @destructo_drone 58_649
  @transfig 82_983
  # rect[6, 15, 70] of the Genetic Transfiguration.
  @transfig_shape 15_508
  @deconstruct 82_984
  @reconstruct 82_985
  @disco 82_997
  @disco_power 6.0
  @barrage 66_606
  # (both hands draw the left hand's circle, 66608: the right hand's row, 66610, has no telegraph)
  @missile 66_608
  @missile_hit_power 1.0
  @missile_radius 4.0
  @astro_drop 66_611
  @drones 68_529
  @repair_drone 58_695
  @repair_ms 120_000
  @repair_tick_ms 5_000
  @repair_share 0.01
  @bomb_start_ms 2_400
  @bomb_ms 15_500
  @crash_ms 3_100
  # The adds hit as hard as the boss's tuning (the encounter's damage scale: 1.0, the retail formula).
  # (his damage value: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(26_190)

  @flight_spells [@missile, @astro_drop]

  @boss_name "Metal Maw Prime"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{69_615 => "thrust_blitz", 66_458 => "tri_plasma_beam", 66_604 => "point_blank_beam", 82_983 => "transfiguration", 82_997 => "discombobulate", 68_529 => "repair_drones", 66_606 => "barrage", 83_006 => "system_upgrade"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{zones: %{}, next_zone: 1, flight: nil})}
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    ability = Enum.at(args(ctx).abilities, index)

    if ability && state(ctx).flight && ability.spell4_id not in @flight_spells do
      [{:timer, name, 2_000}]
    else
      follow(super(name, data, ctx), ability, ctx)
    end
  end

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:zone, id}, _data, ctx), do: BossKit.tick_zone(id, ctx, state(ctx))

  # A missile has landed.
  def on_timer({:strike, _n}, position, ctx) do
    if state(ctx).phase != nil, do: BossKit.hurt_at(ctx, position, @missile_radius, @missile_hit_power, BossKit.physical()), else: :ok
  end

  def on_timer(:destructo, _data, ctx) do
    if state(ctx).phase != nil,
      do: [
        {:spawn, @destructo_drone, {:around, :self, 6.0}, tag: :destructo, count: 2, aggro: true, level: 50},
        {:set_damage_scale, {:spawned, :destructo}, @add_scale},
        {:timer, :destructo_gone, 3_000}
      ],
      else: :ok
  end

  def on_timer(:destructo_gone, _data, _ctx), do: [{:despawn, {:spawned, :destructo}}]

  def on_timer(:transfig, %{position: position, yaw: yaw}, ctx) do
    if state(ctx).phase != nil do
      hit = BossKit.players_inside(ctx, BossKit.shapes([@transfig_shape]), position, yaw)
      for(p <- hit, do: {:apply_aura, p.guid, @deconstruct, :self}) ++ if(hit == [], do: [], else: [{:apply_aura, :self, @reconstruct}])
    else
      :ok
    end
  end

  # Discombobulate: the pull is at the start of the cast. (Not of one in the Void: a push has no caster.)
  def on_timer(:disco_pull, _data, ctx) do
    with true <- state(ctx).phase != nil, %{position: boss} <- Context.owner(ctx) do
      for p <- Context.reached(ctx, BossKit.group_within(ctx, 70.0)),
          Context.distance(p.position, boss) >= 15.0,
          do: {:push, p.guid, toward(boss, p.position, 8.0)}
    else
      _ -> :ok
    end
  end

  def on_timer(:disco_hit, _data, ctx) do
    if state(ctx).phase != nil, do: BossKit.hurt_around_owner(ctx, 15.0, @disco_power, BossKit.tech()), else: :ok
  end

  def on_timer(:crash, _data, ctx) do
    s = state(ctx)

    if s.flight == :bombarding do
      {Enum.reject([BossKit.trigger(ctx, @astro_drop, 0), {:timer, :landed, @crash_ms}], &is_nil/1), %{s | flight: :crashing}}
    else
      :ok
    end
  end

  def on_timer(:landed, _data, ctx) do
    Logger.info("[Script] Metal Maw Prime lands", zone_id: ctx.world_id)
    BossKit.mechanic(@boss_name, "barrage", "landed")
    {[{:set_flags, :self, %{invulnerable: false}}], %{state(ctx) | flight: nil}}
  end

  # The repair drones tend him while they live.
  def on_timer(:repair_tick, _data, ctx) do
    with true <- state(ctx).phase != nil,
         %{health: health, max_health: max} when is_integer(health) and is_integer(max) <- Context.owner(ctx),
         n when n > 0 <- length(for(g <- Context.spawned(ctx, :repair_drones), Context.creature(ctx, g)[:alive?], do: g)) do
      [{:set_health, :self, min(health + trunc(max * @repair_share * n), max)}, {:timer, :repair_tick, @repair_tick_ms}]
    else
      _ -> :ok
    end
  end

  def on_timer(:repair_gone, _data, _ctx), do: [{:despawn, {:spawned, :repair_drones}}]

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

  defp after_cast(@tri_beam, result, ctx) do
    with %{position: from} <- Context.owner(ctx),
         %{position: to} <- aimed(result, @tri_beam, ctx) do
      {s, _id, actions} =
        BossKit.add_zone(
          state(ctx),
          %{
            kind: :tri_plasma_beam,
            position: from,
            yaw: BossKit.yaw_toward(from, to),
            shapes: @tri_shapes,
            delay_ms: @tri_cast_ms,
            ms: @tri_ms,
            tick_ms: 1_000,
            power: {66_459, 4.0},
            school: BossKit.tech(),
            turn_every_ms: 10_000,
            turn: :math.pi() / 2
          },
          ctx
        )

      {actions, s}
    else
      _ -> :ok
    end
  end

  defp after_cast(@point_blank, _result, _ctx), do: [{:timer, :destructo, 2_800}]

  defp after_cast(@transfig, result, ctx) do
    with %{position: from} <- Context.owner(ctx),
         %{position: to} <- aimed(result, @transfig, ctx) do
      [{:timer, :transfig, 4_000, %{position: from, yaw: BossKit.yaw_toward(from, to)}}]
    else
      _ -> :ok
    end
  end

  defp after_cast(@disco, _result, _ctx), do: [{:timer, :disco_pull, 100}, {:timer, :disco_hit, 4_000}]

  defp after_cast(@drones, _result, _ctx) do
    [
      {:spawn, @repair_drone, {:around, :self, 30.0}, tag: :repair_drones, count: 3, level: 50},
      {:timer, :repair_tick, @repair_tick_ms},
      {:timer, :repair_gone, @repair_ms}
    ]
  end

  defp after_cast(@barrage, _result, ctx) do
    Logger.info("[Script] Metal Maw Prime takes off", zone_id: ctx.world_id)

    {Enum.reject(
       [
         {:set_flags, :self, %{invulnerable: true}},
         BossKit.trigger(ctx, "Reckless Plasma Barrage (left hand)", @bomb_start_ms),
         BossKit.trigger(ctx, "Reckless Plasma Barrage (right hand)", @bomb_start_ms),
         {:timer, :crash, @bomb_start_ms + @bomb_ms}
       ],
       &is_nil/1
     ), %{state(ctx) | flight: :bombarding}}
  end

  # A missile of the barrage: it lands half a second after its circle is drawn.
  defp after_cast(@missile, result, _ctx), do: BossKit.strikes(result, 500)

  defp after_cast(_spell, _result, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------

  # The player a result aimed `spell` at (a view), or nil.
  defp aimed(result, spell, ctx) do
    target = result |> BossKit.actions_of() |> Enum.find_value(fn {:cast, _, ^spell, t} -> t; _ -> nil end)
    guid = if is_list(target), do: List.first(target), else: target
    if is_integer(guid), do: Context.player(ctx, guid)
  end

  # The point `distance` from `from` on the way to `to`.
  defp toward({fx, fy, fz}, {tx, _ty, tz}, distance) do
    d = :math.sqrt((tx - fx) * (tx - fx) + (tz - fz) * (tz - fz))
    if d == 0, do: {fx, fy, fz}, else: {fx + (tx - fx) / d * distance, fy, fz + (tz - fz) / d * distance}
  end

  # What to take away when the fight ends: the adds and the lines.
  defp gone(ctx) do
    {actions, _} = BossKit.clear_zones(state(ctx))

    [
      {:set_flags, :self, %{invulnerable: false}},
      {:despawn, {:spawned, :destructo}},
      {:despawn, {:spawned, :repair_drones}}
      | actions
    ]
  end

  defp reset(s), do: %{s | zones: %{}, flight: nil}
end
