defmodule BezgelorWorld.Scripts.Kraggar do
  @moduledoc """
  Kraggar the Earth-Render (Creature2 26732; world boss, public event 169): the
  encounter block in `world-bosses.json` (phases, ability rotation, tuning) plus
  the mechanics his Spell4 rows imply (Level 2). Research:
  `docs/world-bosses/kraggar.md`, `docs/research/2026-10-12-kraggar.md`. Every
  cadence, threshold and armor value is a **guess** (no guide publishes them)
  unless it says otherwise; the spells, cast times, telegraphs, damage
  coefficients and Moments of Opportunity are **derived** from the client's
  tables.

    * **Interrupt armor.** Infinite, except while he casts Boulder Collapse
      (83021): the client gave it its own Moment of Opportunity spell ("MoO -
      4s - Ignore CC - Collapse" 83048, derived), so his armor is 5 for its
      bar (guess; a 20-player group has the interrupts to break it).
      Interrupted: his Moment of Opportunity (the 50% damage window of the
      combat rules) and the cast stops. Completed: the Collapse goes off.
    * **Earthquake** (Spell4 66694 / 83056 / 83057 / 83058, one per phase).
      Cannot be interrupted: a recording of the raid (2018-04-07) shows the
      padlock of infinite armor on his target frame through all four quakes'
      bars (reference). The client also has "MoO - 5s - Ignore CC -
      Earthquake" (83016), which nothing casts: a recording from 2015 shows an
      earlier version, a 30 s quake with armor 8. A quake shakes everyone
      within its range (30 m, Spell4 range) on its channel's pulses, from 3 s
      and once a second to the end of its bar (7, 8, 9 or 10 s, derived; the
      bar lengths match the recording), 1.2 x assault power a pulse
      (Spell4Effects, derived). The spell has no telegraph, so the spell
      pipeline would hit nobody (a creature's telegraph-less spell hits its
      target; he casts it on himself): designed, the script deals the pulses
      itself, with the players' armor.
    * **Rending Tremor** (83030, "Raid Dmg"): the Collapse's proxy, range 200,
      3.5 x assault power. Designed as above: when a Collapse completes, every
      player in the zone takes it once, with their armor. The Collapse's own
      cones are the spell pipeline's (they hit through their telegraphs).
    * **Seized Earth** (83070, "Rock Toss Field", derived): where a Rock Toss
      lands a field of 4 m radius stays for 45 s, damaging (2.0 x assault power
      every 0.5 s, derived) and snaring whoever stands in it. Built: an
      invisible creature (26762, "Kraggar Cloud") casts the spell once where the
      rock lands (the telegraph circle the client draws for 45 s, and the first
      hit), and this script damages the players inside every 0.5 s until it
      ends (with their armor). Designed: the snare is only the first cast's
      (GitHub enhancement for ticks that re-evaluate the telegraph).

  Not built (GitHub enhancements): Seismic Wave (66691 / 83033), Landslide adds
  (72079), the Data Cache summon (75 Progenitor Access Particles).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit
  alias BezgelorWorld.Spell.CastMethod

  @quakes [66_694, 83_056, 83_057, 83_058]
  @quake_range 30.0
  @quake_power 1.2
  @collapse 83_021
  @tremor_power 3.5
  @tremor_range 200.0
  @moo_collapse 83_048
  # Spell4 castTime: Collapse's 8.1 s bar.
  @collapse_cast_ms 8_100
  # Safety net only: a cast that runs to its end is heard as `on_cast_completed`, which cancels the timer. This much
  # after the bar the timer stands in for a cast that never started or was dropped.
  @net_ms 1_000
  # Interrupt armor while the Collapse is cast (guess).
  @collapse_armor 5

  @rock_toss [64_967, 83_052]
  @field_spell 83_070
  # "Kraggar Cloud - Invisible Creature - Flavor" (26762): hostile, level 50, invisible; casts the field spell.
  @field_unit 26_762
  @field_faction 1_264
  @field_ms 45_000
  @field_tick_ms 500
  @field_radius 4.0
  # Seized Earth's damage row: 2.0 x assault power per tick (Spell4Effects of 83070).
  @field_power {83_070, 2.0}
  # The Rock Toss proxy lands 1.2 s after the cast starts (Spell4 64993's cast time).
  @field_delay_ms 1_300

  @doc "His interrupt armor while he casts Boulder Collapse (guess)."
  def armor(:collapse), do: @collapse_armor

  @doc """
  When a quake's pulses land, in ms after its cast starts: the spell's own
  channel (`Spell.CastMethod.schedule/2`), the first after channelInitialDelay
  (3 s), then one each channelPulseTime (1 s) to channelMaxTime, where the
  client's cast bar ends (7, 8, 9 or 10 s).
  """
  def quake_pulses(spell4_id) do
    case BezgelorData.Store.get(:spells, spell4_id) do
      {:ok, spell4} -> spell4 |> CastMethod.schedule(0) |> Map.fetch!(:steps) |> Enum.map(& &1.at)
      _ -> []
    end
  end

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:set_interrupt_armor, :self, -1}], Map.merge(state(ctx), %{casting: nil, cast_spell: nil, hazards: %{}, next_hazard: 1})}
    end)
  end

  # The generic runner casts the ability; this adds what the cast implies.
  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    result = super(name, data, ctx)
    ability = Enum.at(args(ctx).abilities, index)

    case ability && Enum.find(List.wrap(result_actions(result)), &match?({:cast, :self, _, _}, &1)) do
      {:cast, :self, spell, target} -> Encounter.chain(result, ctx, fn ctx -> after_cast(spell, target, ctx) end)
      _ -> result
    end
  end

  # The cast bar ran out: it was not interrupted (`on_cast_completed`).
  def on_timer(:armor_off, _data, ctx) do
    s = state(ctx)

    case s.casting do
      nil ->
        :ok

      kind ->
        mechanic(kind, "completed")
        {[{:set_interrupt_armor, :self, -1}] ++ completed(kind, s.cast_spell, ctx), %{s | casting: nil, cast_spell: nil}}
    end
  end

  def on_timer({:quake_pulse, _at}, _data, ctx), do: quake_pulse(ctx)
  def on_timer({:field_start, id}, _data, ctx), do: field_start(id, ctx)
  def on_timer({:field_tick, id}, _data, ctx), do: field_tick(id, ctx)
  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_cast_completed(@collapse, _hit, ctx), do: Encounter.chain([{:cancel_timer, :armor_off}], ctx, &on_timer(:armor_off, nil, &1))
  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    if state(ctx).casting == :collapse and @collapse in spell4_ids,
      do: moment(:collapse, @moo_collapse, ctx),
      else: :ok
  end

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, &fields_gone/1)

  @impl true
  def on_death(killer, ctx), do: Encounter.chain(super(killer, ctx), ctx, &fields_gone/1)

  # -- casts -------------------------------------------------------------------------

  # A quake cannot be interrupted (his armor stays infinite): its pulses follow its channel.
  defp after_cast(spell, _target, _ctx) when spell in @quakes, do: for(at <- quake_pulses(spell), do: {:timer, {:quake_pulse, at}, at})
  defp after_cast(@collapse, _target, ctx), do: armor_on(:collapse, @collapse, @collapse_armor, @collapse_cast_ms, ctx)

  defp after_cast(spell, target, ctx) when spell in @rock_toss and is_integer(target) do
    case Context.player(ctx, target) do
      %{position: position} ->
        s = state(ctx)
        id = s.next_hazard

        {[{:timer, {:field_start, id}, @field_delay_ms}],
         %{s | next_hazard: id + 1, hazards: Map.put(s.hazards, id, %{position: position, radius: @field_radius, tag: :"field_#{id}"})}}

      _ ->
        :ok
    end
  end

  defp after_cast(_spell, _target, _ctx), do: :ok

  defp armor_on(kind, spell, armor, cast_ms, ctx) do
    {[{:set_interrupt_armor, :self, armor}, {:timer, :armor_off, cast_ms + @net_ms}], %{state(ctx) | casting: kind, cast_spell: spell}}
  end

  defp moment(kind, moo, ctx) do
    mechanic(kind, "interrupted")
    Logger.info("[Script] Kraggar: #{kind} interrupted", zone_id: ctx.world_id)

    {[{:cancel_timer, :armor_off}, {:set_interrupt_armor, :self, -1}, {:cast, :self, moo, :self}], %{state(ctx) | casting: nil, cast_spell: nil}}
  end

  defp mechanic(kind, outcome) do
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Kraggar", mechanic: Atom.to_string(kind), outcome: outcome})
  end

  # What a completed Collapse does: its Rending Tremor hits everyone.
  defp completed(:collapse, _spell, ctx) do
    Logger.info("[Script] Kraggar: Rending Tremor", zone_id: ctx.world_id)
    hurt_players(ctx, @tremor_range, @tremor_power)
  end

  # -- Earthquake -------------------------------------------------------------------

  defp quake_pulse(ctx) do
    if state(ctx).phase == nil, do: :ok, else: hurt_players(ctx, @quake_range, @quake_power)
  end

  # -- Seized Earth -----------------------------------------------------------------

  defp field_start(id, ctx) do
    s = state(ctx)

    case s.hazards[id] do
      nil ->
        :ok

      field ->
        tag = field.tag
        field = Map.put(field, :ends_at, now(ctx) + @field_ms)
        Logger.debug("[Script] Kraggar: Seized Earth #{id} at #{inspect(field.position)}", zone_id: ctx.world_id)
        mechanic(:seized_earth, "formed")

        {[
           {:spawn, @field_unit, field.position, tag: tag, count: 1, level: 50, faction: @field_faction},
           # A cloud, not a fight: nothing to attack, nothing that attacks.
           {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
           {:auto_attack, {:spawned, tag}, false},
           {:cast, {:spawned, tag}, @field_spell, {:spawned, tag}},
           {:timer, {:field_tick, id}, @field_tick_ms}
         ], %{s | hazards: Map.put(s.hazards, id, field)}}
    end
  end

  defp field_tick(id, ctx) do
    s = state(ctx)

    case s.hazards[id] do
      %{ends_at: ends_at} = field ->
        if now(ctx) >= ends_at do
          {[{:despawn, {:spawned, field.tag}}], %{s | hazards: Map.delete(s.hazards, id)}}
        else
          hurt_at(ctx, field.position, @field_radius, @field_power) ++ [{:timer, {:field_tick, id}, @field_tick_ms}]
        end

      _ ->
        :ok
    end
  end

  defp fields_gone(ctx) do
    s = state(ctx)
    {for(f <- Map.values(s.hazards), do: {:despawn, {:spawned, f.tag}}), %{s | hazards: %{}, casting: nil, cast_spell: nil}}
  end

  # -- damage -----------------------------------------------------------------------

  # (the shared rule is BossKit's: `power` x his assault power x his damage scale, after the player's armor)
  defp hurt_players(ctx, range, power), do: BossKit.hurt_around_owner(ctx, range, power, BossKit.physical())
  defp hurt_at(ctx, position, range, power), do: BossKit.hurt_at(ctx, position, range, power, BossKit.physical())

  defp result_actions({actions, _state}) when is_list(actions), do: actions
  defp result_actions(actions) when is_list(actions), do: actions
  defp result_actions(_), do: []
end
