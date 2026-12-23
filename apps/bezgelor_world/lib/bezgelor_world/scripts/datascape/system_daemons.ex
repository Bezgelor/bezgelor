defmodule BezgelorWorld.Scripts.Datascape.SystemDaemons do
  @moduledoc """
  The System Daemons (Datascape, objective 385): the Null System Daemon (30495,
  "South", the encounter) and the Binary System Daemon (30496, "North", a unit),
  one module for both. Research: `docs/raids/datascape.md` ("1. System Daemons");
  the Purge rotation is the JSON's, everything else is here.

    * **Pulling** (designed): the other Daemon joins when one is engaged.
    * **Synchronization** (reference: spells 43338 Syncing / 43339 Synchronized,
      "Daemons < 62-67 m apart"): while they stand closer than 65 m the raid takes
      damage every 2 s (3 % of health, designed; 43339 is cast for the telegraph).
      **System Restore** (43002): a Daemon more than 5 % below the other is healed
      to 4 % below it (designed: the direction of the heal is not in a source). This
      script is the only source of the heal. The spell has a Heal row too (1 % of the
      caster's maximum health a second for 20 s), so it is cast `visual_only`: with both,
      the healed Daemon passes the other, which is healed in turn, up to full health.
    * **Disconnect** (43377, cast 5.2 s; RaidCore: first 41 s, then 60 s, 85 s after
      an enhancement phase): the top-threat player is sent to the lower generator
      room (34196, derived) where add waves come at 15 s and 50 s (Defragmentation
      and Radiation Dispersion Units, reference); killing them, or 70 s (designed),
      brings the player back; Memory Wipe (43370, 4.5 s) then resets both
      Daemons' threat.
    * **Power Surge** (43011, cast 3 s, each Daemon in turn): interruptible only
      during the cast; completed it raises the Firewall by 10 % (objective 1465);
      interrupted the caster's top threat takes Overload (43012). The Black IC
      adds (43024, every 30 s) walk to the Firewall; one that is alive after 25 s
      raises it by 3 % (designed). At 100 % ("Fully Charged Firewall", 70430) the
      raid is lost. The first rise loses the challenge "Avatus's Wi-Fi Password
      is 1234" (2503).
    * **Enhancement sequences at 70 % and 30 %** ("COMMENCING ENHANCEMENT
      SEQUENCE"): both Daemons can't be hurt; pillar sets of Enhancement Modules
      (43504; N1-N3 and S1-S3, then four each: RaidCore, N1 and S1 exact, the
      rest on a 10 m line, guess) stand on the pillar line; the Daemons gain an
      Enhancement stack every 5 s (4 % damage each, designed); a pillar's death is a
      Meltdown (43583, r16) that removes 5 stacks; a Laser (43889) crosses the line
      every 15 s. With the last pillar down (or after 75 s, designed) Upload /
      Download (43478 / 43477) end the sequence and they can be hurt again.

  Script state for the simulator: `phase`, `firewall`, `pillars`, `stacks`,
  `downstairs`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @null 30_495
  @binary 30_496
  @core_adds [43_024, 43_036]
  @pillar 43_504
  @caster 43_081
  @black_ic 43_024

  @disconnect 43_377
  @memory_wipe 43_370
  @surge 43_011
  @overload 43_012
  @synchronized 43_339
  @restore 43_002
  @meltdown 43_583
  @laser 43_889
  @upload 43_478
  @download 43_477
  @charged 70_430

  @firewall_objective 1465
  @event 157
  @core {87.0, -336.0, 211.0}
  @firewall_at {133.2, -225.9, -100.0}
  @binary_end {133.2, -225.9, -215.0}
  @pillar_x 133.2
  @pillar_y -225.9
  @north_z -207.7
  @south_z -141.0
  @pillar_gap 10.0

  @disconnect_first 41_000
  @disconnect_every 60_000
  @disconnect_after_enhancement 85_000
  @wave1 15_000
  @wave2 50_000
  @return_after 70_000
  @surge_first %{@null => 20_000, @binary => 30_000}
  @surge_every 40_000
  @ic_every 30_000
  @ic_walk 25_000
  @ic_health 400_000
  @ic_rise 3
  @surge_rise 10
  # Disconnect's bar (Spell4 castTime), where its second phase sends the target down (SpellPhase, phaseFlags 2); a
  # third phase follows 0.5 s later, so the end of the cast would be too late.
  @disconnect_ms 5_200
  # Memory Wipe's bar. `:wipe` is a safety net: a cast that runs to its end is heard as `on_cast_completed`, which
  # cancels it; this much after the bar it stands in for a cast that never started or was dropped.
  @memory_wipe_ms 4_500
  @net_ms 1_000
  # The cast is 3.0 s; the window is a safety net for a cast that never started (see :surge_over).
  @surge_window_ms 5_000
  @sync_every 2_000
  @sync_distance 65.0
  @sync_pct 0.03
  @gap 5.0
  @pillar_health 1_500_000
  @stack_every 5_000
  @stack_scale 0.04
  @max_stacks 20
  @pillar_timeout 75_000
  @laser_every 15_000
  @meltdown_stacks 5

  @doc "The pillar positions of a set: `{north, south}` lists (N1.. and S1..), `count` each side."
  def pillar_positions(count) do
    north = for k <- 0..(count - 1), do: {@pillar_x, @pillar_y, @north_z + k * @pillar_gap}
    south = for k <- 0..(count - 1), do: {@pillar_x, @pillar_y, @south_z - k * @pillar_gap}
    {north, south}
  end

  defp primary?(ctx), do: args(ctx).creature_id == @null
  defp other_id(ctx), do: if(primary?(ctx), do: @binary, else: @null)

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[],
       Map.merge(state(ctx), %{
         firewall: 0,
         wave: 0,
         pillars: %{},
         stacks: 0,
         surge: false,
         downstairs: nil,
         adds: 0,
         ics: %{},
         base_scale: 1.0,
         in_pillars: false,
         since_disconnect: nil
       })}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      id = args(ctx).creature_id

      common = [{:timer, :surge, @surge_first[id]}, {:signal, {:creature_id, other_id(ctx)}, :pull, target}]

      mine =
        if primary?(ctx),
          do: [{:timer, :disconnect, @disconnect_first}, {:timer, :black_ic, @ic_every}, {:timer, :sync, @sync_every}],
          else: []

      {common ++ mine, %{state(ctx) | base_scale: base_scale(ctx)}}
    end)
  end

  # The other Daemon joins the fight (designed).
  @impl true
  def on_signal(:pull, target, ctx) do
    # Joins the fight (designed): the fixate gets it moving, and its own encounter starts (a fixate alone does not enter combat).
    if state(ctx).phase == nil and is_integer(target) do
      Encounter.chain(on_enter_combat(target, ctx), ctx, fn _ctx -> [{:fixate, :self, target, 2_000}] end)
    else
      :ok
    end
  end

  def on_signal(:firewall, {amount, why}, ctx), do: bump_firewall(ctx, amount, why)

  def on_signal("pillars", _data, ctx), do: begin_pillars(ctx)
  def on_signal(:pillars_begin, wave, ctx), do: local_pillars(ctx, wave)
  def on_signal(:pillars_end, next, ctx), do: end_local(ctx, next)

  def on_signal(:pillar_down, %{guid: guid, position: position}, ctx) do
    s = state(ctx)

    if primary?(ctx) and s.in_pillars do
      stacks = max(s.stacks - @meltdown_stacks, 0)
      n = map_size(s.pillars)
      tag = {:meltdown, n}
      pos = position || {@pillar_x, @pillar_y, @north_z}
      left = pillars_left(ctx, guid)

      Logger.info("[Script] System Daemons: a pillar is down (#{left} left), Meltdown", zone_id: ctx.world_id)
      mechanic(ctx, "pillar", "meltdown")

      acts = [
        {:spawn, @caster, pos, %{tag: tag, faction: 1209, level: 50}},
        {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
        {:auto_attack, {:spawned, tag}, false},
        {:cast, {:spawned, tag}, @meltdown, {:spawned, tag}},
        {:timer, {:clean, tag}, 4_500}
      ]

      s = %{s | stacks: stacks, pillars: Map.put(s.pillars, n, true)}

      if left == 0,
        do: {acts ++ end_actions(ctx, s), %{s | in_pillars: false}},
        else: {acts ++ scale_actions(ctx, stacks), s}
    else
      :ok
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  # -- timers ----------------------------------------------------------------------------------

  @impl true
  def on_timer(:surge, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil ->
        :ok

      s.in_pillars ->
        [{:timer, :surge, 2_000}]

      true ->
        {[
           {:set_interrupt_armor, :self, 0},
           {:cast, :self, @surge, :self},
           {:timer, :surge_over, @surge_window_ms},
           {:timer, :surge, @surge_every}
         ], %{s | surge: true}}
    end
  end

  # Safety net only: the cast completed or was interrupted long before this (`on_cast_completed`,
  # `on_interrupted` clear `surge`). It still runs when the cast never started (the Daemon was
  # busy or crowd controlled), so the interrupt window does not stay open until the next surge.
  def on_timer(:surge_over, _data, ctx) do
    s = state(ctx)
    if s.surge, do: {[{:set_interrupt_armor, :self, -1}], %{s | surge: false}}, else: :ok
  end

  def on_timer(:disconnect, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil ->
        :ok

      s.in_pillars or s.downstairs != nil ->
        [{:timer, :disconnect, 5_000}]

      true ->
        Logger.info("[Script] System Daemons: INVALID SIGNAL. DISCONNECTING", zone_id: ctx.world_id)
        {[{:yell, :self, "INVALID SIGNAL. DISCONNECTING."}, {:cast, :self, @disconnect, :target}, {:timer, :disconnect_exec, @disconnect_ms}], s}
    end
  end

  def on_timer(:disconnect_exec, _data, ctx) do
    s = state(ctx)

    case top_player(ctx) do
      nil ->
        [{:timer, :disconnect, @disconnect_every}]

      guid ->
        mechanic(ctx, "disconnect", "tank_sent_down")
        {cx, cy, cz} = @core

        {[
           {:push, guid, @core},
           {:timer, :wave1, @wave1},
           {:timer, :wave2, @wave2},
           {:timer, :return, @return_after},
           {:spawn, hd(@core_adds), {cx + 3.0, cy, cz + 3.0}, %{tag: :core_add, faction: 1209, level: 50}},
           {:timer, :core_flags, 300}
         ], %{s | downstairs: guid, adds: 1, since_disconnect: now(ctx)}}
    end
  end

  def on_timer(:wave1, _data, ctx), do: wave(ctx, 1)
  def on_timer(:wave2, _data, ctx), do: wave(ctx, 2)

  def on_timer(:core_flags, _data, _ctx),
    do: [{:set_max_health, {:spawned, :core_add}, @ic_health}, {:set_max_health, {:spawned, :core_wave}, @ic_health}]

  def on_timer(:return, _data, ctx) do
    s = state(ctx)

    if s.downstairs do
      Logger.info("[Script] System Daemons: the disconnected player is back (Memory Wipe)", zone_id: ctx.world_id)
      mechanic(ctx, "disconnect", "returned")
      {x, y, z} = if(owner = Context.owner(ctx), do: owner.position, else: @firewall_at)

      {[
         {:push, s.downstairs, {x, y, z + 4.0}},
         {:remove_aura, s.downstairs, @overload},
         {:despawn, {:spawned, :core_add}},
         {:despawn, {:spawned, :core_wave}},
         {:cast, :self, @memory_wipe, :self},
         {:timer, :wipe, @memory_wipe_ms + @net_ms},
         {:timer, :disconnect, if(s.wave > 0, do: @disconnect_after_enhancement, else: @disconnect_every)}
       ], %{s | downstairs: nil, adds: 0}}
    else
      :ok
    end
  end

  def on_timer(:wipe, _data, _ctx),
    do: [{:threat_reset, :self}, {:threat_reset, {:creature_id, @binary}}]

  def on_timer(:black_ic, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil ->
        :ok

      s.in_pillars ->
        [{:timer, :black_ic, 3_000}]

      true ->
        n = map_size(s.ics) + 1
        tag = {:ic, n}

        {[
           {:spawn, @black_ic, @binary_end, %{tag: tag, faction: 1209, level: 50}},
           {:timer, {:ic_setup, tag}, 300},
           {:timer, {:ic_check, tag}, @ic_walk},
           {:timer, :black_ic, @ic_every}
         ], %{s | ics: Map.put(s.ics, n, tag)}}
    end
  end

  def on_timer({:ic_setup, tag}, _data, _ctx) do
    [
      {:set_flags, {:spawned, tag}, %{passive: true}},
      {:set_max_health, {:spawned, tag}, @ic_health},
      {:move_to, {:spawned, tag}, @firewall_at, 6.0}
    ]
  end

  # A Black IC still alive after its walk reached the Firewall.
  def on_timer({:ic_check, tag}, _data, ctx) do
    case Context.spawned(ctx, tag) do
      [] ->
        :ok

      ics ->
        alive = Enum.filter(ics, &(match?(%{alive?: true}, Context.creature(ctx, &1))))

        if alive == [] do
          :ok
        else
          {acts, s} = bump_firewall_state(ctx, @ic_rise, "a Black IC reached the Firewall")
          {[{:despawn, {:spawned, tag}}] ++ acts, s}
        end
    end
  end

  def on_timer({:clean, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer(:sync, _data, ctx) do
    me = Context.owner(ctx)

    case {me, Context.creatures(ctx, @binary)} do
      {%{alive?: true} = me, [%{alive?: true} = bin | _]} ->
        near? = Context.distance(me.position, bin.position) < @sync_distance
        gap = abs(me.health_pct - bin.health_pct)
        {lower, higher} = if me.health_pct < bin.health_pct, do: {me, bin}, else: {bin, me}
        s = state(ctx)

        sync =
          if near? and not s.in_pillars do
            [{:cast, :self, @synchronized, :self}] ++
              for p <- Context.players(ctx), p.alive?, do: {:hurt, p.guid, round((p.max_health || 1) * @sync_pct), nil}
          else
            []
          end

        restore =
          if gap > @gap and not s.in_pillars do
            mechanic(ctx, "system_restore", "healed")
            [{:cast, lower.guid, @restore, lower.guid, visual_only: true}, {:set_health, lower.guid, {:pct, max(higher.health_pct - 4.0, 1.0)}}]
          else
            []
          end

        [{:timer, :sync, @sync_every}] ++ sync ++ restore

      _ ->
        [{:timer, :sync, @sync_every}]
    end
  end

  # Enhancement stacks and Lasers while the pillars stand.
  def on_timer(:enhance, _data, ctx) do
    s = state(ctx)

    if s.in_pillars do
      stacks = min(s.stacks + 1, @max_stacks)
      {[{:timer, :enhance, @stack_every}] ++ scale_actions(ctx, stacks), %{s | stacks: stacks}}
    else
      :ok
    end
  end

  def on_timer(:laser, _data, ctx) do
    s = state(ctx)

    case Context.spawned(ctx, :pillar) do
      [] ->
        :ok

      pillars when s.in_pillars ->
        pillar = Enum.random(pillars)
        [{:cast, pillar, @laser, pillar}, {:timer, :laser, @laser_every}]

      _ ->
        :ok
    end
  end

  def on_timer(:pillar_flags, _data, _ctx) do
    [
      {:set_flags, {:spawned, :pillar}, %{passive: true, stationary: true}},
      {:auto_attack, {:spawned, :pillar}, false},
      {:set_max_health, {:spawned, :pillar}, @pillar_health}
    ]
  end

  def on_timer(:pillars_timeout, _data, ctx) do
    s = state(ctx)

    if s.in_pillars do
      Logger.info("[Script] System Daemons: the pillars overload (timeout)", zone_id: ctx.world_id)
      mechanic(ctx, "pillars", "timeout")
      raid = for p <- Context.players(ctx), p.alive?, do: {:hurt, p.guid, round((p.max_health || 1) * 0.3), nil}
      {raid ++ end_actions(ctx, s), %{s | in_pillars: false}}
    else
      :ok
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # -- hooks -------------------------------------------------------------------------------------

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    s = state(ctx)

    if s.surge and @surge in spell4_ids do
      mechanic(ctx, "power_surge", "interrupted")
      target = top_player(ctx)

      {[{:set_interrupt_armor, :self, -1}] ++ if(target, do: [{:apply_aura, target, @overload}], else: []), %{s | surge: false}}
    else
      :ok
    end
  end

  # Power Surge completed (its cast ran to its end, last phase included): the Firewall rises. Not on
  # `on_spell_hit`: 43011 is a Multiphase spell (seven phases 0.5 s apart, the first at 0 ms), so
  # its first hit comes the moment the cast starts, long before the interrupt window has closed.
  @impl true
  def on_cast_completed(@surge, _hit, ctx) do
    s = state(ctx)

    if s.surge do
      mechanic(ctx, "power_surge", "completed")
      {acts, s} = bump_firewall_state(%{ctx | state: %{s | surge: false}}, @surge_rise, "Power Surge completed")
      {[{:set_interrupt_armor, :self, -1} | acts], s}
    else
      :ok
    end
  end

  # Memory Wipe's bar ran out: the threat goes.
  def on_cast_completed(@memory_wipe, _hit, ctx), do: Encounter.chain([{:cancel_timer, :wipe}], ctx, &on_timer(:wipe, nil, &1))

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      s = state(ctx)

      cleanup =
        [:core_add, :core_wave, :pillar] |> Enum.map(&{:despawn, {:spawned, &1}}) |> Kernel.++(Enum.map(Map.values(s.ics), &{:despawn, {:spawned, &1}}))

      back = if s.downstairs, do: [{:push, s.downstairs, @firewall_at}], else: []
      {cleanup ++ back ++ [{:set_flags, :self, %{invulnerable: false}}, {:set_interrupt_armor, :self, -1}], reset(s)}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      s = state(ctx)
      # They die together (designed): the other is not left alone to restore.
      cleanup = [:core_add, :core_wave, :pillar] |> Enum.map(&{:despawn, {:spawned, &1}})
      {[{:kill, {:creature_id, other_id(ctx)}}] ++ cleanup, reset(s)}
    end)
  end

  defp reset(s), do: %{s | firewall: 0, wave: 0, pillars: %{}, stacks: 0, surge: false, downstairs: nil, adds: 0, ics: %{}, in_pillars: false}

  # -- the enhancement sequence --------------------------------------------------------------------

  # Primary: the phase entry signalled "pillars" (70 % or 30 %).
  defp begin_pillars(ctx) do
    s = state(ctx)

    if primary?(ctx) and not s.in_pillars do
      wave = s.wave + 1
      count = if wave == 1, do: 3, else: 4
      {north, south} = pillar_positions(count)
      Logger.info("[Script] System Daemons: COMMENCING ENHANCEMENT SEQUENCE #{wave}", zone_id: ctx.world_id)
      mechanic(ctx, "enhancement", "wave_#{wave}")

      spawns = for pos <- north ++ south, do: {:spawn, @pillar, pos, %{tag: :pillar, faction: 1209, level: 50}}

      {[{:yell, :self, "COMMENCING ENHANCEMENT SEQUENCE."}, {:set_flags, :self, %{invulnerable: true}}, {:signal, {:creature_id, @binary}, :pillars_begin, wave}] ++
         spawns ++
         [{:timer, :pillar_flags, 300}, {:timer, :enhance, @stack_every}, {:timer, :laser, @laser_every}, {:timer, :pillars_timeout, @pillar_timeout}],
       %{s | in_pillars: true, wave: wave, stacks: 0, pillars: %{}, downstairs: s.downstairs}}
    else
      :ok
    end
  end

  # The Binary Daemon: can't be hurt either.
  defp local_pillars(ctx, wave) do
    {[{:set_flags, :self, %{invulnerable: true}}, {:signal, :self, :phase, if(wave == 1, do: "pillars1", else: "pillars2")}],
     %{state(ctx) | in_pillars: true, wave: wave}}
  end

  defp end_local(ctx, next) do
    {[{:set_flags, :self, %{invulnerable: false}}, {:signal, :self, :phase, next}], %{state(ctx) | in_pillars: false}}
  end

  defp end_actions(ctx, s) do
    next = if s.wave == 1, do: 2, else: 3
    Logger.info("[Script] System Daemons: the enhancement sequence ends (phase #{next})", zone_id: ctx.world_id)

    [
      {:cast, :self, @upload, :self},
      {:cast, {:creature_id, @binary}, @download, :self},
      {:despawn, {:spawned, :pillar}},
      {:cancel_timer, :enhance},
      {:cancel_timer, :laser},
      {:cancel_timer, :pillars_timeout},
      {:set_flags, :self, %{invulnerable: false}},
      {:set_damage_scale, :self, s.base_scale},
      {:signal, {:creature_id, @binary}, :pillars_end, next},
      {:signal, :self, :phase, next},
      {:timer, :disconnect, @disconnect_after_enhancement}
    ]
  end

  defp scale_actions(ctx, stacks) do
    s = state(ctx)
    [{:set_damage_scale, :self, s.base_scale * (1.0 + @stack_scale * stacks)}]
  end

  # The pillars still standing, not counting the one that just fell.
  defp pillars_left(ctx, fallen) do
    Context.spawned(ctx, :pillar) |> Enum.count(&(&1 != fallen and match?(%{alive?: true}, Context.creature(ctx, &1))))
  end

  # -- the Firewall ----------------------------------------------------------------------------------

  defp bump_firewall(ctx, amount, why) do
    if primary?(ctx) do
      {acts, s} = bump_firewall_state(ctx, amount, why)
      {acts, s}
    else
      [{:signal, {:creature_id, @null}, :firewall, {amount, why}}]
    end
  end

  # The primary keeps the Firewall; the secondary forwards.
  defp bump_firewall_state(ctx, amount, why) do
    if primary?(ctx) do
      s = state(ctx)
      power = min(s.firewall + amount, 100)
      Logger.info("[Script] System Daemons: Firewall Power #{power} % (#{why})", zone_id: ctx.world_id)
      mechanic(ctx, "firewall", "#{power}")

      lose =
        if s.firewall == 0,
          do: [{:signal, :map, :challenge_failed, %{objective: 2503, why: "Firewall gained power: " <> why}}],
          else: []

      wipe =
        if power >= 100 do
          [{:yell, :self, "FULLY CHARGED FIREWALL."}, {:cast, :self, @charged, :self}, {:hurt, :players, 100_000_000, nil}]
        else
          []
        end

      {[{:public_event, :set, @event, {@firewall_objective, power}}] ++ lose ++ wipe, %{s | firewall: power}}
    else
      {[{:signal, {:creature_id, @null}, :firewall, {amount, why}}], state(ctx)}
    end
  end

  # -- helpers ---------------------------------------------------------------------------------------

  defp wave(ctx, n) do
    s = state(ctx)

    if s.downstairs do
      {cx, cy, cz} = @core

      spawns =
        for k <- 1..2 do
          id = Enum.at(@core_adds, rem(k + n, 2))
          {:spawn, id, {cx + 4.0 * k, cy, cz - 4.0}, %{tag: :core_wave, faction: 1209, level: 50, aggro: true}}
        end

      {spawns ++ [{:timer, :core_flags, 300}], %{s | adds: s.adds + 2}}
    else
      :ok
    end
  end

  defp top_player(ctx) do
    players = MapSet.new(for p <- Context.players(ctx), p.alive?, do: p.guid)
    Context.threat(ctx) |> Enum.map(&elem(&1, 0)) |> Enum.find(&MapSet.member?(players, &1))
  end

  defp base_scale(ctx) do
    case args(ctx).tuning[Encounter.difficulty(ctx)] do
      %{damage_scale: x} when is_number(x) -> x * 1.0
      _ -> 1.0
    end
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "System Daemons", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end

  @doc false
  def firewall_objective, do: @firewall_objective
  @doc false
  def pillar_id, do: @pillar
end

defmodule BezgelorWorld.Scripts.Datascape.EnhancementModule do
  @moduledoc """
  An Enhancement Module (Creature2 43504, the System Daemons' pillar): its death
  tells the Null System Daemon, which casts the Meltdown at its place. See
  `BezgelorWorld.Scripts.Datascape.SystemDaemons`.
  """
  use BezgelorWorld.Script, creature: [43_504]

  alias BezgelorWorld.Script.Context

  @impl true
  def on_death(_killer, ctx) do
    position =
      case Context.owner(ctx) do
        %{position: p} -> p
        _ -> nil
      end

    [{:signal, {:creature_id, 30_495}, :pillar_down, %{guid: ctx.owner, position: position}}]
  end
end
