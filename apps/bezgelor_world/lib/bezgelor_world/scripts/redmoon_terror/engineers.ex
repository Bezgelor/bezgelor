defmodule BezgelorWorld.Scripts.RedmoonTerror.Engineers do
  @moduledoc """
  The Redmoon Engineers (objective 4550): Chief Engineer Wilbargh (65758, the hammer, the "Warrior") and Head
  Engineer Orvulgh (65759, the gun, the "Engineer"); both run this module, the Warrior also runs the engine.
  Research: `docs/raids/redmoon-terror.md` ("3. Redmoon Engineers").

    * **The platforms and the cores** (reference: RaidCore `Engineers.lua`): four engine cores stand on four
      platforms (Spark Plug 66050, Fusion Core 73111, Cooling Turbine 73112, Lubricant Nozzle 73113), the
      Warrior starts on the Spark Plug and the Engineer on the Cooling Turbine; the cores begin at about 30 %
      of their health and are critical at 15 %. Three platforms are WorldLocation2 anchors (51418-51420,
      derived); the fourth is a guess. Every 40 s (designed) an Engineer makes a Rocket Jump (Spell4 83783) to
      the next platform.
    * **Engine Heat** (objective 5269, a 600-point meter; reference: "Engine Heat increases over time based on
      the health of the engine cores"): our rule is designed: every 3 s it grows by 0.6 points a second times the
      cores' mean health over 30 % (so a mean of 30 % is 600 points in 1000 s, and the flat 60 % of challenge
      5350 is 360 points); twice as fast while a core is under 15 %. 360 points loses "Defeat the Engineers
      without letting the Engine Heat reach 60 %" (5350). 600 is a meltdown: the raid dies.
    * **Revving** (Spell4 83805, "Rev Up", a heal): each Engineer heals the core on its platform by 0.5 %
      every 3 s (designed), so the cores stay up unless the raid keeps them down.
    * **Supercharger** (Spell4 84153, designed use): when one Engineer dies the other casts it and hits twice as
      hard. An Engineer whose partner died before a wipe does so at the pull.

  The 20 s fire orbs (Discharged Plasma), Ion Clash, the platform rotation buff and the cores' own spells
  (Spell4 83888-84105) are not built.

  Script state for the simulator: `platform`, `heat`, `cores` (primary only).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.RedmoonTerror.Fight

  @event 705
  @warrior 65_758
  @engineer 65_759

  # platform positions (derived 51418, 51419, 51420; the fourth a guess) and the core standing on each
  @platforms [
    {267.3, -212.7, -830.8},
    {311.9, -212.7, -786.8},
    {311.9, -212.7, -1000.8},
    {267.3, -212.7, -956.8}
  ]
  @cores [66_050, 73_111, 73_112, 73_113]
  @core_offset 6.0

  @core_start_pct 30.0
  @core_critical_pct 15.0
  @heat_max 600.0
  @heat_challenge 360.0
  @heat_per_s 0.6
  @heat_step_ms 3_000
  # 30,000 of a core's 6,000,000: "A limit of ours asks for 60,000 damage a second at most" (docs/design/designed-values.md).
  @rev_pct 0.5
  @jump_ms 40_000
  @jump_speed 40.0
  @supercharger 84_153
  @rocket_jump 83_783

  def platforms, do: @platforms
  def cores, do: @cores

  @doc "Where a core stands (on the platform, offset)."
  def core_position(i) do
    {x, y, z} = Enum.at(@platforms, i)
    {x + @core_offset, y, z}
  end

  @doc "The points Engine Heat grows by in one step, from the cores' health percentages."
  def heat_step(pcts) when pcts != [] do
    mean = Enum.sum(pcts) / length(pcts)
    critical = if Enum.any?(pcts, &(&1 < @core_critical_pct)), do: 2.0, else: 1.0
    @heat_per_s * @heat_step_ms / 1000 * (mean / 30.0) * critical
  end

  def heat_step([]), do: 0.0

  defp primary?(ctx), do: match?(%{creature_id: @warrior}, Context.owner(ctx))

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      primary = primary?(ctx)
      start = if match?(%{creature_id: @engineer}, Context.owner(ctx)), do: 2, else: 0

      cores =
        if primary,
          do: (for {id, i} <- Enum.with_index(@cores), do: {:spawn, id, core_position(i), %{tag: {:core, i}, faction: 1209, level: 50}}) ++ [{:timer, :cores_ready, 400}],
          else: []

      {cores, Map.merge(state(ctx), %{platform: start, heat: 0.0, heat_lost: false, melted: false, partner_down: false})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      heat = if primary?(ctx), do: [{:timer, :heat, @heat_step_ms}], else: []

      {charge, s} =
        if Context.standing(ctx, [@warrior, @engineer]) == [],
          do: supercharge(ctx, state(ctx)),
          else: {[], state(ctx)}

      {heat ++ [{:timer, :rev, @heat_step_ms}, {:timer, :jump, @jump_ms}] ++ charge, s}
    end)
  end

  @impl true
  def on_timer(:cores_ready, _data, _ctx) do
    for i <- 0..3, a <- [{:set_flags, {:spawned, {:core, i}}, %{passive: true, stationary: true}}, {:auto_attack, {:spawned, {:core, i}}, false}, {:set_health, {:spawned, {:core, i}}, {:pct, @core_start_pct}}],
        do: a
  end

  # The engine: the heat meter.
  # (`data` may carry `%{heat: points}`, the meter's value before the step, for the simulator and the tests)
  def on_timer(:heat, data, ctx) do
    s = state(ctx)

    if s.phase == nil or s.melted do
      :ok
    else
      before = if is_map(data) and is_number(data[:heat]), do: data.heat, else: s.heat
      heat = min(before + heat_step(core_pcts(ctx)), @heat_max)
      meter = {:public_event, :set, @event, {Fight.objective("engineers", "engine_heat"), round(heat)}}

      cond do
        heat >= @heat_max ->
          Logger.info("[Script] Engineers: the engine melts down", zone_id: ctx.world_id)
          Fight.mechanic(ctx, "Redmoon Engineers", "meltdown", "wipe")
          {[meter, Fight.fail(Fight.objective("engineers", "heat"), "the Engine Heat reached 100 %")] ++ for(p <- Context.players(ctx), p.alive?, do: Fight.lethal(p)), %{s | heat: heat, melted: true, heat_lost: true}}

        heat >= @heat_challenge and not s.heat_lost ->
          Logger.info("[Script] Engineers: the Engine Heat is over 60 %", zone_id: ctx.world_id)
          {[meter, Fight.fail(Fight.objective("engineers", "heat"), "the Engine Heat reached 60 %"), {:timer, :heat, @heat_step_ms}], %{s | heat: heat, heat_lost: true}}

        true ->
          {[meter, {:timer, :heat, @heat_step_ms}], %{s | heat: heat}}
      end
    end
  end

  # Rev Up: the core on this platform is healed a little.
  def on_timer(:rev, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      heal =
        with %{position: me} <- Context.owner(ctx),
             [_ | _] = near <- for(id <- @cores, c <- Context.creatures(ctx, id), Fight.dist2d(c.position, me) <= 14.0, do: c),
             core = Enum.min_by(near, &Fight.dist2d(&1.position, me)),
             true <- core.health_pct < 100.0 do
          [{:set_health, core.guid, {:pct, min(core.health_pct + @rev_pct, 100.0)}}]
        else
          _ -> []
        end

      heal ++ [{:timer, :rev, @heat_step_ms}]
    end
  end

  # Rocket Jump to the next platform.
  def on_timer(:jump, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      next = rem(s.platform + 1, length(@platforms))
      Logger.info("[Script] Engineers: #{inspect(Context.owner(ctx)[:name])} rocket jumps to platform #{next + 1}", zone_id: ctx.world_id)
      Fight.mechanic(ctx, "Redmoon Engineers", "rocket_jump", "platform_#{next + 1}")
      {[{:cast, :self, @rocket_jump, :self}, {:move_to, :self, Enum.at(@platforms, next), @jump_speed}, {:timer, :jump, @jump_ms}], %{s | platform: next}}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  defp core_pcts(ctx), do: for(id <- @cores, c <- Context.creatures(ctx, id), do: c.health_pct)

  # One Engineer fell: the other is supercharged (twice the damage).
  @impl true
  def on_signal("partner_down", _data, ctx) do
    s = state(ctx)

    if s.partner_down or s.phase == nil, do: :ok, else: supercharge(ctx, s)
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  defp supercharge(ctx, s) do
    Logger.info("[Script] Engineers: the partner is down, supercharged", zone_id: ctx.world_id)
    Fight.mechanic(ctx, "Redmoon Engineers", "supercharger", "partner_down")

    base = get_in(args(ctx), [:tuning, Encounter.difficulty(ctx), :damage_scale]) || 1.0

    {[{:cast, :self, @supercharger, :self}, {:set_damage_scale, :self, 2.0 * base}],
     %{s | partner_down: true}}
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      other = if primary?(ctx), do: @engineer, else: @warrior
      cores = if primary?(ctx), do: for(i <- 0..3, do: {:despawn, {:spawned, {:core, i}}}), else: []
      {[{:signal, {:creature_id, other}, "partner_down", %{}}] ++ cores, state(ctx)}
    end)
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      start = if match?(%{creature_id: @engineer}, Context.owner(ctx)), do: 2, else: 0

      reset =
        if primary?(ctx),
          do: (for i <- 0..3, do: {:set_health, {:spawned, {:core, i}}, {:pct, @core_start_pct}}) ++ [{:public_event, :set, @event, {Fight.objective("engineers", "engine_heat"), 0}}],
          else: []

      {reset ++ [{:move_to, :self, Enum.at(@platforms, start), @jump_speed}],
       %{state(ctx) | platform: start, heat: 0.0, heat_lost: false, melted: false, partner_down: false}}
    end)
  end
end
