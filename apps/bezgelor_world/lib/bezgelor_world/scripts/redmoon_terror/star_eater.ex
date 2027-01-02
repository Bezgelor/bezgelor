defmodule BezgelorWorld.Scripts.RedmoonTerror.StarEater do
  @moduledoc """
  Star-Eater the Voracious (objective 4556; Creature2 72758): the encounter block in `redmoon-terror.json`
  plus the Chaos Orbs and the Supernova. Research: `docs/raids/redmoon-terror.md` ("5. Star-Eater the
  Voracious").

    * **Chaos Orbs** (reference: RaidCore `Octog.lua`; at 85 % of his health, then 80 s, then every 85 s): "Stay
      close! The feast be about to begin!" The k-th time k Chaos Orbs (73611) appear around him (as many as the
      time, at most six: the addon's "%d orbs spawning"); they stay 30 s (designed) and go, and nobody is hurt. The
      client's Chaos Nova (Spell4 85585) is the detonation of an orb that was not dealt with; it reaches the whole
      deck, and our orbs cannot be hurt, so nobody casts it until they can.
    * **Supernova** (reference: midphases at 65, 35 and 5 %; "Ye'll be helpless soon... and I'll be fed!"; wipe 25 s
      after the cast starts; the Astral Shield, Spell4 85679, "Immune to damage", with stacks, Spell4 85643): he
      casts Supernova (Spell4 85642, 25 s) and can't be hurt. Our reading is a guess: four Astral Shards (73661)
      stand around him and a player who touches one (within 2.5 m) takes a stack off the shield; with the last
      stack gone he is vulnerable and his interrupt armor is open, and an interrupt ends the cast. Completed, it
      kills the raid. "Defeat Star-Eater the Voracious while interrupting every Supernova in under 18 seconds"
      (5352) is lost by a Supernova that completes, or one interrupted after 18 s.
    * Hookshot, Flamethrower (his interrupt armor is 2: designed), Shred, the Squirglings and the Noxious Ink
      pools are the JSON's.

  The Tether Bombs (Spell4 75324-75327, 77716), the Jetpacks of the deck (85427-86807) and the Oxygen meter
  (4653) are not built.

  Script state for the simulator: `nova` (`%{n, started, shield}`), `novas`, `orb_events`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.RedmoonTerror.Fight

  @orb 73_611
  @shard 73_661
  @supernova 85_642
  @chaos_orb_spell 85_578
  @armor 2

  @orb_first_after_ms 80_000
  @orb_every_ms 85_000
  @orb_stay_ms 30_000
  @orb_max 6
  @orb_radius 22.0
  @shards 4
  @shard_radius 14.0
  @shard_touch 2.5
  @check_ms 500
  @wipe_ms 25_000
  @interrupt_ms 18_000

  @orbs_line "Stay close! The feast be about to begin!"
  @nova_line "Ye'll be helpless soon... and I'll be fed!"

  @doc "How many orbs the k-th orb event brings."
  def orbs_for(k), do: min(k, @orb_max)

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.merge(state(ctx), fresh())} end)

  defp fresh, do: %{nova: nil, novas: 0, orb_events: 0, orbs_until: nil}

  # -- the orbs ----------------------------------------------------------------------------------

  @impl true
  def on_signal("orbs", _data, ctx) do
    {actions, s} = orbs(ctx, state(ctx))
    {actions ++ [{:signal, :self, :phase, 2}, {:timer, :orbs_again, @orb_first_after_ms}], s}
  end

  # -- the Supernova ------------------------------------------------------------------------------

  def on_signal("supernova", _data, ctx) do
    s = state(ctx)

    if s.nova != nil do
      :ok
    else
      n = s.novas + 1
      Logger.info("[Script] Star-Eater: Supernova #{n}", zone_id: ctx.world_id)
      Fight.mechanic(ctx, "Star-Eater the Voracious", "supernova", "started_#{n}")
      at = Context.owner(ctx).position
      shards = for p <- Fight.ring(at, @shards, @shard_radius), do: {:spawn, @shard, p, %{tag: :shards, faction: 219, level: 50}}

      {[
         {:yell, :self, @nova_line},
         {:set_flags, :self, %{invulnerable: true}},
         {:cast, :self, @supernova, :self},
         {:timer, :shard_flags, 300},
         {:timer, :shard_check, @check_ms},
         {:timer, :nova_wipe, @wipe_ms}
       ] ++ shards, %{s | nova: %{n: n, started: now(ctx), shield: @shards}, novas: n}}
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer(:shard_flags, _data, _ctx),
    do: [{:set_flags, {:spawned, :shards}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:spawned, :shards}, false}]

  def on_timer(:orb_flags, _data, _ctx),
    do: [{:set_flags, {:spawned, :orbs}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:spawned, :orbs}, false}]

  # A player at a shard takes a stack off the Astral Shield.
  def on_timer(:shard_check, _data, ctx) do
    s = state(ctx)

    if s.nova == nil or s.nova.shield == 0 do
      :ok
    else
      touched =
        for g <- Context.spawned(ctx, :shards),
            shard = Context.creature(ctx, g),
            shard != nil,
            Context.players_in_range(ctx, shard.position, @shard_touch) != [],
            do: g

      shield = max(s.nova.shield - length(touched), 0)

      broken =
        if shield == 0 do
          Logger.info("[Script] Star-Eater: the Astral Shield is down, he can be interrupted", zone_id: ctx.world_id)
          Fight.mechanic(ctx, "Star-Eater the Voracious", "astral_shield", "broken")
          [{:set_flags, :self, %{invulnerable: false}}, {:set_interrupt_armor, :self, 0}]
        else
          [{:timer, :shard_check, @check_ms}]
        end

      {Enum.map(touched, &{:despawn, &1}) ++ broken, %{s | nova: %{s.nova | shield: shield}}}
    end
  end

  # Twenty-five seconds on: the Supernova is complete.
  def on_timer(:nova_wipe, _data, ctx) do
    s = state(ctx)

    if s.nova == nil do
      :ok
    else
      Logger.info("[Script] Star-Eater: the Supernova completes", zone_id: ctx.world_id)
      Fight.mechanic(ctx, "Star-Eater the Voracious", "supernova", "completed")

      {[Fight.fail(Fight.objective("star_eater", "supernova"), "a Supernova was not interrupted")] ++ for(p <- Context.players(ctx), p.alive?, do: Fight.lethal(p)) ++ end_nova(s),
       %{s | nova: nil}}
    end
  end

  def on_timer(:orbs_again, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil ->
        :ok

      s.nova != nil ->
        [{:timer, :orbs_again, 5_000}]

      true ->
        {actions, s} = orbs(ctx, s)
        {actions ++ [{:timer, :orbs_again, @orb_every_ms}], s}
    end
  end

  # The orbs go. (They hurt nobody: the client draws nothing round them that would tell a player to step away.)
  def on_timer(:orbs_end, _data, ctx),
    do: {[{:despawn, {:spawned, :orbs}}], %{state(ctx) | orbs_until: nil}}

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # An interrupt got through: the Supernova is over.
  @impl true
  def on_interrupted(spells, ctx) do
    s = state(ctx)

    if @supernova in spells and s.nova != nil do
      late? = now(ctx) - s.nova.started > @interrupt_ms
      Logger.info("[Script] Star-Eater: Supernova #{s.nova.n} interrupted after #{div(now(ctx) - s.nova.started, 1000)} s", zone_id: ctx.world_id)
      Fight.mechanic(ctx, "Star-Eater the Voracious", "supernova", if(late?, do: "interrupted_late", else: "interrupted"))
      {end_nova(s) ++ if(late?, do: [Fight.fail(Fight.objective("star_eater", "supernova"), "a Supernova was interrupted after 18 s")], else: []), %{s | nova: nil}}
    else
      :ok
    end
  end

  # (the cast ran to its end: the wipe timer has it)
  @impl true
  def on_cast_completed(@supernova, _hit, ctx) do
    s = state(ctx)
    if s.nova != nil, do: on_timer(:nova_wipe, nil, ctx), else: :ok
  end

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  defp end_nova(s) do
    [
      {:cancel_timer, :shard_check},
      {:cancel_timer, :nova_wipe},
      {:despawn, {:spawned, :shards}},
      {:set_flags, :self, %{invulnerable: false}},
      {:set_interrupt_armor, :self, @armor},
      {:signal, :self, :phase, 2 + s.nova.n}
    ]
  end

  defp orbs(ctx, s) do
    k = s.orb_events + 1
    n = orbs_for(k)
    at = Context.owner(ctx).position
    Logger.info("[Script] Star-Eater: #{n} Chaos Orbs (event #{k})", zone_id: ctx.world_id)
    Fight.mechanic(ctx, "Star-Eater the Voracious", "chaos_orbs", "#{n}_spawned")

    spawns = for p <- Fight.ring(at, n, @orb_radius), do: {:spawn, @orb, p, %{tag: :orbs, faction: 1209, level: 50}}

    {[{:yell, :self, @orbs_line}, {:cast, :self, @chaos_orb_spell, :self}] ++ spawns ++ [{:timer, :orb_flags, 300}, {:timer, :orbs_end, @orb_stay_ms}],
     %{s | orb_events: k, orbs_until: now(ctx) + @orb_stay_ms}}
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:despawn, {:spawned, :shards}}, {:despawn, {:spawned, :orbs}}, {:despawn, {:spawned, :squirglings}}, {:set_flags, :self, %{invulnerable: false}}],
       Map.merge(state(ctx), fresh())}
    end)
  end
end
