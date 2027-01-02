defmodule BezgelorWorld.Scripts.MetalMaw do
  @moduledoc """
  Metal Maw (Creature2 24740; world boss, public event 150, Deradune): the encounter
  block in `world-bosses.json` (the ability rotation, tuning) plus the mechanics his
  Spell4 rows imply, Level 2. Research: `docs/world-bosses/metal-maw.md`,
  `docs/research/2026-10-13-world-bosses-level-2.md`.

  The kit is the one the Reloaded patch (2015-09-29) left him: "no longer uses breath
  attacks" (Caustic Belch and Afterburner are not in the rotation), "laser field now lasts
  longer, casts twice in a row, and is more frequent", "leap attack now triggers an
  additional damage AE that can be avoided by jumping", "foot stomps now targets 5
  players with a grenade that spawns an add" (reference). The spells, cast times,
  telegraphs and damage coefficients are **derived** from the client's tables; every
  cadence is a **guess** (no guide gives one).

    * **Thrust Blitz** (40797): a 12 m circle round him with a knockback, and its proxy
      Shockwave (80142), a ring 10 to 40 m. Both are the spell pipeline's. The patch calls the
      extra damage avoidable by jumping; in the client's rows only the ring's push asks for it
      (211742, target prerequisite 12848, `Zone.Jump`), and the server does not push players yet
      (#274). Its damage (211744) has no condition and lands on a player in a jump too.
    * **Foot Stomp** (80143 right hand, then 80144 left hand) and **Drone Missile**
      (80146): five players each get a 5 m circle that follows them for 3 s; where it lands
      it hurts (the pipeline: Proxy 80156) and an add comes out. The script spawns the add
      (the pipeline has no SummonCreature handler): a Defender Drone (56918).
    * **Plasma Beam** (41304): a 105 m line from him toward a player. The pipeline draws the
      telegraph; the burning is a **zone** (`BossKit`): for 12 s (Laser Move's lasting Fluff) the
      players inside the line are burned by Plasma Burns (40793), a tech DoT of 1.5 x
      assault power every 2 s for 10 s (the spell's own). He casts it twice in a row.
    * **Release Drones** (63374): two groups of three Defender Drones (10 s each), left
      and right of him at 1.0 s and 4.8 s into the cast, where the spell's small circles are.
    * **Reckless Bombardment** (40907): he takes off (untargetable: the nameplate spell
      63560 hides him; designed as invulnerable), fires missiles from both hands for 15 s
      (40911 / 40992: a 3 m circle under a random player each second) and crashes down
      (41024: a 16 m circle at a player and a ring 15 to 70 m).

  Not built (GitHub enhancements): the pushes on players (#274), a warning before the instant
  missiles (#273: the pipeline ignores NpcExecutionDelay), the Data Cache summon (#181), a simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @stomp_rh 80_143
  @stomp_lh 80_144
  @drone_missile 80_146
  @beam 41_304
  # TelegraphDamage of the base cast: rect[9, 10, 105] offset (0, 5).
  @beam_shape 15_105
  @plasma_burns 40_793
  @beam_zone_ms 12_000
  @beam_tick_ms 1_900
  @beam_cast_ms 1_500
  @beam_again_ms 3_200
  @release_drones 63_374
  @bombardment 40_907
  @missile_lh 40_911
  @missile_rh 40_992
  @crash 41_024
  @defender_drone 56_918
  @drone_ms 10_000
  # The adds hit as hard as the boss's tuning (the encounter's damage scale: 1.0, the retail formula).
  # (his damage value: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(24_740)
  # The 2.3 s cast, then the channel's 15 s.
  @bomb_start_ms 2_400
  @bomb_ms 15_500
  # The Crash's 3.0 s cast.
  @crash_ms 3_100

  # Where the Release Drones come out, as the spell's small telegraph circles have them (x to the side, z ahead).
  @left_drones [{-23.0, 0.0}, {-14.0, -14.0}, {-14.0, 14.0}]
  @right_drones [{23.0, 0.0}, {14.0, -14.0}, {14.0, 14.0}]

  # What he may do while he is in the air.
  @flight_spells [@missile_lh, @missile_rh, @crash]

  @boss_name "Metal Maw"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{40_797 => "thrust_blitz", 80_143 => "foot_stomp", 41_304 => "laser_field", 63_374 => "release_drones", 40_907 => "bombardment"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{zones: %{}, next_zone: 1, second_beam: false, flight: nil})}
    end)
  end

  # The generic runner casts the ability; this adds what the cast implies.
  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    ability = Enum.at(args(ctx).abilities, index)

    if ability && state(ctx).flight && ability.spell4_id not in @flight_spells do
      # In the air he does nothing else; the timer asks again.
      [{:timer, name, 2_000}]
    else
      follow(super(name, data, ctx), ability, ctx)
    end
  end

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:zone, id}, _data, ctx), do: BossKit.tick_zone(id, ctx, state(ctx))

  def on_timer(:beam_again, _data, ctx) do
    s = state(ctx)

    if s.phase != nil and s.second_beam do
      target = Encounter.resolve_target(:random_player, ctx)
      {actions, s} = beam(target, %{s | second_beam: false}, ctx)
      {[{:cast, :self, @beam, target}] ++ actions, s}
    else
      :ok
    end
  end

  def on_timer({:drones, group}, _data, ctx) do
    with true <- state(ctx).phase != nil,
         %{position: position} = boss <- Context.owner(ctx) do
      yaw = facing(boss, ctx)
      offsets = if group == :left, do: @left_drones, else: @right_drones

      for({x, z} <- offsets, do: {:spawn, @defender_drone, BossKit.offset(position, yaw, x, z), tag: :drones, count: 1, aggro: true, level: 50}) ++
        [{:set_damage_scale, {:spawned, :drones}, @add_scale}, {:timer, :drones_gone, @drone_ms}]
    else
      _ -> :ok
    end
  end

  # A grenade has landed where `position` is: an add comes out of it.
  def on_timer({:drone_here, _n}, position, ctx) do
    if state(ctx).phase != nil,
      do: [
        {:spawn, @defender_drone, position, tag: :drones, count: 1, aggro: true, level: 50},
        {:set_damage_scale, {:spawned, :drones}, @add_scale},
        {:timer, :drones_gone, @drone_ms}
      ],
      else: :ok
  end

  # (the adds live `dur10000` after the last of them came out: designed, one timer for all)
  def on_timer(:drones_gone, _data, _ctx), do: [{:despawn, {:spawned, :drones}}]

  def on_timer(:crash, _data, ctx) do
    s = state(ctx)

    if s.flight == :bombarding do
      {[BossKit.trigger(ctx, @crash, 0), {:timer, :landed, @crash_ms}], %{s | flight: :crashing}}
    else
      :ok
    end
  end

  def on_timer(:landed, _data, ctx) do
    s = state(ctx)
    Logger.info("[Script] Metal Maw lands", zone_id: ctx.world_id)
    BossKit.mechanic(@boss_name, "bombardment", "landed")
    {[{:set_flags, :self, %{invulnerable: false}}], %{s | flight: nil}}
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

  # The right-hand stomp: the left hand follows, then the grenades.
  defp after_cast(@stomp_rh, _result, ctx),
    do: Enum.reject([BossKit.trigger(ctx, @stomp_lh, 2_600), BossKit.trigger(ctx, @drone_missile, 5_600)], &is_nil/1)

  # A grenade lands 3 s after it is aimed (the tracking circle), and an add comes out of it.
  defp after_cast(@drone_missile, result, _ctx) do
    for position <- BossKit.spawn_positions(result),
        do: {:timer, {:drone_here, System.unique_integer([:positive])}, 3_000, position}
  end

  defp after_cast(@beam, result, ctx) do
    s = state(ctx)
    target = result |> BossKit.actions_of() |> Enum.find_value(fn {:cast, _, @beam, t} -> t; _ -> nil end)
    {actions, s} = beam(target, %{s | second_beam: true}, ctx)
    {actions ++ [{:timer, :beam_again, @beam_again_ms}], s}
  end

  defp after_cast(@release_drones, _result, _ctx),
    do: [{:timer, {:drones, :left}, 1_000}, {:timer, {:drones, :right}, 4_800}]

  defp after_cast(@bombardment, _result, ctx) do
    Logger.info("[Script] Metal Maw takes off", zone_id: ctx.world_id)

    {Enum.reject(
       [
         {:set_flags, :self, %{invulnerable: true}},
         BossKit.trigger(ctx, @missile_lh, @bomb_start_ms),
         BossKit.trigger(ctx, @missile_rh, @bomb_start_ms),
         {:timer, :crash, @bomb_start_ms + @bomb_ms}
       ],
       &is_nil/1
     ), %{state(ctx) | flight: :bombarding}}
  end

  defp after_cast(_spell, _result, _ctx), do: :ok

  # -- the laser field -----------------------------------------------------------------

  # A line from him toward `target`, burning for @beam_zone_ms once the cast has drawn it.
  defp beam(target, s, ctx) do
    with %{position: from} <- Context.owner(ctx),
         guid when is_integer(guid) <- if(is_list(target), do: List.first(target), else: target),
         %{position: to} <- Context.player(ctx, guid) do
      {s, _id, actions} =
        BossKit.add_zone(
          s,
          %{
            kind: :laser,
            position: from,
            yaw: BossKit.yaw_toward(from, to),
            shapes: [@beam_shape],
            delay_ms: @beam_cast_ms,
            ms: @beam_zone_ms,
            tick_ms: @beam_tick_ms,
            aura: @plasma_burns,
            aura_every_ms: 9_000
          },
          ctx
        )

      {actions, s}
    else
      _ -> {[], s}
    end
  end

  # -- helpers -------------------------------------------------------------------------

  defp facing(%{position: position, target: target}, ctx) do
    case is_integer(target) && Context.unit(ctx, target) do
      %{position: to} -> BossKit.yaw_toward(position, to)
      _ -> 0.0
    end
  end

  # What to take away when the fight ends: the adds and the burning line.
  defp gone(ctx) do
    {actions, _} = BossKit.clear_zones(state(ctx))
    [{:set_flags, :self, %{invulnerable: false}}, {:despawn, {:spawned, :drones}} | actions]
  end

  defp reset(s), do: %{s | zones: %{}, flight: nil, second_beam: false}
end
