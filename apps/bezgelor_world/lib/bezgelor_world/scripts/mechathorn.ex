defmodule BezgelorWorld.Scripts.Mechathorn do
  @moduledoc """
  Mechathorn (Creature2 44195; world boss, public event 586, Fatalis Fields on Farside), formerly the
  Defensive Protocol Unit: the encounter block in `world-bosses.json` plus the mechanics his Spell4 rows imply,
  Level 2. Research: `docs/world-bosses/mechathorn.md`, `docs/research/2026-10-13-world-bosses-level-2b.md`.

  **What the public record says** (reference): the Gaiscioch world boss thread calls him "an augmented
  stemdragon"; the unit was bugged at launch and had the title The Defiant (Dulfy, 2014-07-24); the
  patch of 2014-09-11 stopped it despawning a minute after it spawned; Jabbithole's page (Drop 5, level 35)
  lists Lashing Jaw, Whipping Bite and Reverse Polarity. The rest is read from the client's tables
  (**derived**) and every cadence is a **guess**.

    * The **pressure plates** (PublicEventObjective 2654, "Stand on all 6 pressure plates to bypass") are the
      WorldBoss script's: with a player on every plate the arrival wait is over (`WorldBoss`, designed).
    * **Seismic Disturbance** (82962: an 11.2 s cast of a 100 m line), **Asteroid Smash** (83112: three
      squares turned 120 degrees apart under a player, a knockdown) and **Reverse Polarity** (66733) are the
      spell pipeline's. Reverse Polarity's pull (ForcedMove) is not applied (#274).
    * **Singularity** (66731): a 10 s raid-wide cast that follows Reverse Polarity (5.5 s after it starts).
    * **Deploy Field Generator** (65457): a 15 m impact where the player stood, and a Field Generator (54017)
      there. **Designed**: generators make Compression Fields (68798: grounded, snared, physical damage every
      second) and Inversion Fields (59225: the gravity is turned over, snared) in turn, 15 m round the generator for
      30 s once its 2 s delay (NpcExecutionDelay) has run. A field is an aura held on whoever stands in it
      (applied when he enters, removed when he leaves): the auras last 30 s in the tables, which would outlast the field.
    * **Emergency Beacon** (66640): a 16 s cast that calls four Protocol SubUnits (58574). **Designed**: each one
      starts Explosion (66645: 3 s, a 7 m circle) on itself 5 s after it arrives, and is gone with it.

  Not built: the Accelerite Dust crystal buff (66446; the Emitter Focus Crystal 72018 has no place), the
  ranged auto-attack Electrowhip (83111), the pull and the float (ForcedMove, #274), a warning before
  instant casts (#273), a simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @deploy 65_457
  @reverse_polarity 66_733
  @singularity 66_731
  @emergency_beacon 66_640

  @generator 54_017
  @compression 68_798
  @inversion 59_225
  @field_radius 15.0
  @field_delay_ms 2_000
  @field_ms 30_000
  @field_tick_ms 1_000
  @deploy_cast_ms 1_000

  @singularity_after_ms 5_500
  @probe 58_574
  @beacon_cast_ms 16_200
  @probe_fuse_ms 5_000
  @explosion 66_645
  @explosion_ms 3_300

  @boss_faction 239
  # The adds hit as hard as the boss's tuning (the encounter's damage scale: 1.0, the retail formula).
  # (his damage value: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(44_195)

  @boss_name "Mechathorn"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{
    82_962 => "seismic_disturbance",
    83_112 => "asteroid_smash",
    65_457 => "deploy_field_generator",
    66_733 => "reverse_polarity",
    66_731 => "singularity",
    66_640 => "emergency_beacon"
  }

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{fields: %{}, next_field: 1, deployed: 0})}
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  # A Field Generator is set down where the player stood; its field follows 2 s later.
  def on_timer(:generator, position, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      id = s.next_field
      kind = if rem(s.deployed, 2) == 0, do: :compression, else: :inversion
      tag = :"generator_#{id}"
      aura = if kind == :compression, do: @compression, else: @inversion
      field = %{kind: kind, aura: aura, position: position, tag: tag, ends_at: Context.now(ctx) + @field_delay_ms + field_ms(ctx), affected: MapSet.new()}

      BossKit.mechanic(@boss_name, "field", Atom.to_string(kind))
      Logger.info("[Script] Mechathorn's generator makes a #{kind} field at #{inspect(position)}", zone_id: ctx.world_id)

      {[
         {:spawn, @generator, position, tag: tag, count: 1, level: 50, faction: @boss_faction},
         {:set_flags, {:spawned, tag}, %{passive: true, stationary: true}},
         {:auto_attack, {:spawned, tag}, false},
         {:timer, {:field, id}, @field_delay_ms}
       ], %{s | fields: Map.put(s.fields, id, field), next_field: id + 1, deployed: s.deployed + 1}}
    end
  end

  # Once a second the field catches whoever has come in and lets go of whoever has left.
  def on_timer({:field, id}, _data, ctx) do
    s = state(ctx)

    case s.fields[id] do
      nil ->
        :ok

      field ->
        if Context.now(ctx) >= field.ends_at do
          {for(guid <- field.affected, do: {:remove_aura, guid, field.aura}) ++ [{:despawn, {:spawned, field.tag}}], %{s | fields: Map.delete(s.fields, id)}}
        else
          inside = MapSet.new(Context.on_foot(ctx, Context.players_in_range(ctx, field.position, @field_radius)), & &1.guid)
          entered = MapSet.difference(inside, field.affected)
          left = MapSet.difference(field.affected, inside)

          actions =
            for(guid <- entered, do: {:apply_aura, guid, field.aura, :self}) ++
              for(guid <- left, do: {:remove_aura, guid, field.aura}) ++ [{:timer, {:field, id}, @field_tick_ms}]

          {actions, put_in(s.fields[id].affected, inside)}
        end
    end
  end

  # Emergency Beacon: the SubUnits arrive.
  def on_timer(:probes, _data, ctx) do
    if state(ctx).phase == nil do
      :ok
    else
      [
        {:spawn, @probe, {:around, :self, 20.0}, tag: :probes, count: 4, level: 50, faction: @boss_faction, aggro: true},
        {:set_damage_scale, {:spawned, :probes}, @add_scale},
        {:timer, :probe_blast, @probe_fuse_ms}
      ]
    end
  end

  # ... and start their Explosion where they stand.
  def on_timer(:probe_blast, _data, ctx) do
    if state(ctx).phase == nil do
      :ok
    else
      [{:cast, {:spawned, :probes}, @explosion, :self}, {:timer, :probes_gone, @explosion_ms}]
    end
  end

  def on_timer(:probes_gone, _data, _ctx), do: [{:despawn, {:spawned, :probes}}]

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

  # The generator comes down where the player stood, when the 1 s cast has run.
  defp after_cast(@deploy, result, ctx) do
    case aimed(result, @deploy, ctx) do
      %{position: position} -> [{:timer, :generator, @deploy_cast_ms, position}]
      _ -> :ok
    end
  end

  # The pull, then the Singularity.
  defp after_cast(@reverse_polarity, _result, ctx),
    do: Enum.reject([BossKit.trigger(ctx, @singularity, @singularity_after_ms)], &is_nil/1)

  defp after_cast(@emergency_beacon, _result, _ctx), do: [{:timer, :probes, @beacon_cast_ms}]
  defp after_cast(_spell, _result, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------

  # The player a result aimed `spell` at (a view), or nil.
  defp aimed(result, spell, ctx) do
    target = result |> BossKit.actions_of() |> Enum.find_value(fn {:cast, _, ^spell, t} -> t; _ -> nil end)
    guid = if is_list(target), do: List.first(target), else: target
    if is_integer(guid), do: Context.player(ctx, guid)
  end

  # (`extra.field_ms` shortens a field: for tests)
  defp field_ms(ctx) do
    extra = args(ctx).extra
    Map.get(extra, :field_ms) || Map.get(extra, "field_ms") || @field_ms
  end

  # What to take away when the fight ends: the generators, the fields' auras and the SubUnits.
  defp gone(ctx) do
    fields = Map.values(state(ctx).fields)

    for(f <- fields, guid <- f.affected, do: {:remove_aura, guid, f.aura}) ++
      for(f <- fields, do: {:despawn, {:spawned, f.tag}}) ++ [{:despawn, {:spawned, :probes}}]
  end

  defp reset(s), do: %{s | fields: %{}, deployed: 0}
end
