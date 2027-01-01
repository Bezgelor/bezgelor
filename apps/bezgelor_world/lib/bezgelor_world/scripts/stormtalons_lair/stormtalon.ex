defmodule BezgelorWorld.Scripts.StormtalonsLair.Stormtalon do
  @moduledoc """
  Stormtalon (objective 314; Creature2 17163 / 33406). The encounter spec
  schedules Strike, Charge and the early Thunder Calls. A committed Wave can
  finish after the Eye threshold. Later Calls carry a 15 s moving Eye, with
  ordinary attacks between Eyes (WildStar Logs NpKavJF6G1WVgqxY fight 3,
  7Fbvt6f3QpJBAxkR fight 17). See `docs/dungeons/stormtalons-lair.md`.

  Normal only. Veteran and Prime retain their earlier rotation.
  `wave` tracks the approach, Call and interrupt window. `eye` selects the
  late rotation; `rod_target` is set only while the Eye is active.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter, EncounterSpec}

  # WL28732: first Call at logged XZ 6020,25731 in KxFvVqThg61zN8n7 #13,
  # NpKavJF6G1WVgqxY #3 and x4C3VhqHrNy9pvGZ #43. Later positions vary.
  @first_call {60.208538, -11.479619, 257.313171}
  # Encounter's busy retry, also used while waiting for CC to clear.
  @retry_ms 500
  @thunder_call 39_633
  @wave_bolts 39_640
  @static_wave 39_681
  # Spell4Effects 87440
  @wave_delay_ms 1_500
  # 40016: release a dropped cast without exploding
  @armor_limit_ms 16_000
  @lightning_storm 39_825
  @rod_ms 15_000
  # Normal Calls 106.1, 136.1, 167.1 s in NpK #3.
  @eye_interval_ms 30_000

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, &reset/1)

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, %{state: %{normal: true}} = ctx),
    do: Encounter.chain(super(killer, ctx), ctx, &clear/1)

  def on_death(killer, ctx), do: super(killer, ctx)

  defp reset(ctx) do
    {_, s} = clear(ctx)

    scale =
      if s.normal and Map.get(state(ctx), :stacks, 0) > 0, do: charge_bonus(ctx, 0), else: []

    # Caster waits for the delays of 87440, 87234/40/41 and 202103.
    # Place the moving annulus explicitly so only it follows its target.
    flags =
      if s.normal,
        do: [{:set_flags, :self, %{scripted_proxies: [39_796]}}],
        else: []

    {[{:set_interrupt_armor, :self, -1} | scale] ++ flags, s}
  end

  defp clear(ctx) do
    {[],
     Map.merge(state(ctx), %{
       normal: Encounter.difficulty(ctx) == "normal",
       stacks: 0,
       wave: false,
       first_call: true,
       eye: false,
       rod_target: nil,
       eye_pending: false
     })}
  end

  @impl true
  def on_signal(name, data, %{state: %{normal: false}} = ctx), do: veteran_signal(name, data, ctx)

  def on_signal("static_wave", _, ctx) do
    s = state(ctx)

    cond do
      is_nil(s.phase) or s.eye or s.wave != false ->
        :ok

      s.first_call ->
        {[{:auto_attack, :self, false}, {:move_to, :self, @first_call}, {:timer, :at_center, 0}],
         %{s | first_call: false, wave: :moving}}

      true ->
        call(ctx)
    end
  end

  def on_signal("eye_of_the_storm", _, ctx) do
    s = state(ctx)

    if s.phase && !s.eye do
      try_eye(%{ctx | state: %{s | eye: true, eye_pending: true}})
    else
      :ok
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  defp call(ctx) do
    # 39633 owns the delayed 39681. A second, scripted cast would duplicate
    # the rings. The separate 39640 holder selects 39641 / 39639 by difficulty.
    {[
       {:auto_attack, :self, false},
       {:timer, :wave_guard, @armor_limit_ms},
       {:cast, :self, @thunder_call, :self},
       {:cast, :self, @wave_bolts, :self}
     ], %{state(ctx) | wave: :calling}}
  end

  @impl true
  def on_timer(name, data, %{state: %{normal: false}} = ctx), do: veteran_timer(name, data, ctx)

  def on_timer(:at_center, _, %{state: %{wave: :moving}} = ctx) do
    until = ctx.z.zone_creatures.creatures[ctx.owner][:script_move_until] || now(ctx)
    if until > now(ctx), do: [{:timer, :at_center, until - now(ctx)}], else: call(ctx)
  end

  def on_timer(:wave_start, _, %{state: %{wave: :arming}} = ctx) do
    {[{:set_interrupt_armor, :self, 2}], %{state(ctx) | wave: true}}
  end

  def on_timer(:wave_guard, _, %{state: %{wave: wave}} = ctx)
      when wave in [:calling, :arming, true],
      do: finish_wave(ctx, "cancelled")

  def on_timer(:eye_due, _, %{state: %{eye: true, rod_target: nil}} = ctx),
    do: try_eye(%{ctx | state: %{state(ctx) | eye_pending: true}})

  def on_timer(:rod_over, _, %{state: %{rod_target: target}} = ctx) when is_integer(target),
    do: {[{:auto_attack, :self, args(ctx).auto_attack}], %{state(ctx) | rod_target: nil}}

  # Keep the runner's pending ability and its difficulty-specific selection.
  # A timer due during a special retries just like one due during a stun.
  def on_timer({:ability, _} = name, data, ctx) do
    s = state(ctx)

    if s.wave != false or s.eye_pending or is_integer(s.rod_target),
      do: [{:timer, name, @retry_ms}],
      else: super(name, data, ctx)
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  defp try_eye(ctx) do
    cond do
      state(ctx).wave != false ->
        {[], state(ctx)}

      Context.held(ctx, ctx.owner) == :incapacitated or Context.casting?(ctx, ctx.owner) ->
        {[{:timer, :eye_due, @retry_ms}], state(ctx)}

      true ->
        # June 2014 patch: any player, never pets. 1hn #12 marks the Chomp
        # recipient. Do not fall back to the creature's possibly non-player target.
        case Context.random_player(ctx, EncounterSpec.random_player_range()) do
          nil -> {[{:timer, :eye_due, @retry_ms}], state(ctx)}
          %{guid: target} -> mark(ctx, target)
        end
    end
  end

  defp mark(ctx, target) do
    mechanic("eye_of_the_storm", "started")

    # 39793 selects 39796 (14 m) and 39891 pursuit. TD2295 includes its own five-second ramp.
    {[
       {:auto_attack, :self, false},
       {:timer, :rod_over, @rod_ms},
       {:timer, :eye_due, @eye_interval_ms},
       {:cast, :self, 39_793, target},
       {:cast, :self, 39_796, target, follow_target: true},
       {:cast, :self, 39_800, :self}
     ], %{state(ctx) | rod_target: target, eye_pending: false}}
  end

  @impl true
  def on_spell_hit(id, hit, %{state: %{normal: false}} = ctx), do: veteran_hit(id, hit, ctx)

  def on_spell_hit(@thunder_call, _, %{state: %{wave: :calling}} = ctx),
    do: {[{:timer, :wave_start, @wave_delay_ms}], %{state(ctx) | wave: :arming}}

  def on_spell_hit(39_613, _, ctx) do
    s = state(ctx)

    if s.phase && s.stacks < 5 do
      stacks = s.stacks + 1

      storm =
        if stacks == 5,
          do: [{:cast, :self, @lightning_storm, Encounter.resolve_target(:random_player, ctx)}],
          else: []

      {charge_bonus(ctx, stacks) ++ storm, %{s | stacks: stacks}}
    else
      :ok
    end
  end

  def on_spell_hit(_, _, _), do: :ok

  # Reloaded: +5% per stack. Normal 39613 lacks 63127's property rows
  # 158126-8. Leave Veteran's persistent aura to the spell engine.
  defp charge_bonus(ctx, stacks) do
    base = get_in(args(ctx), [:tuning, "normal", :damage_scale]) || 1.0
    [{:set_damage_scale, :self, base * (1 + stacks * 0.05)}]
  end

  @impl true
  def on_cast_completed(_, _, %{state: %{normal: false}}), do: :ok

  def on_cast_completed(@lightning_storm, _, %{state: %{stacks: 5}} = ctx),
    do: {charge_bonus(ctx, 0), %{state(ctx) | stacks: 0}}

  # A completed Wave can be survived (x4C #43, KxF #13). Only the actual
  # last phase can trigger 40014, even when the ring hit nobody.
  def on_cast_completed(@static_wave, _, %{state: %{wave: true}} = ctx),
    do: finish_wave(ctx, "completed")

  def on_cast_completed(_, _, _), do: :ok

  @impl true
  def on_interrupted(ids, %{state: %{normal: false}} = ctx), do: veteran_interrupted(ids, ctx)

  def on_interrupted(ids, ctx) do
    if state(ctx).wave in [:arming, true] and @static_wave in ids,
      do: finish_wave(ctx, "interrupted"),
      else: :ok
  end

  defp finish_wave(ctx, outcome) do
    mechanic("static_wave", outcome)
    s = state(ctx)
    burst = if outcome == "completed", do: [{:cast, :self, 40_014, :self}], else: []
    # Allow the zone to apply the interrupt's MoO or begin the burst before
    # checking whether the queued Eye can run.
    resume =
      if s.eye_pending,
        do: [{:timer, :eye_due, @retry_ms}],
        else: [{:auto_attack, :self, args(ctx).auto_attack}]

    {[
       {:cancel_timer, :wave_start},
       {:cancel_timer, :wave_guard},
       {:set_interrupt_armor, :self, -1}
     ] ++ burst ++ resume, %{s | wave: false}}
  end

  defp mechanic(name, outcome) do
    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: "Stormtalon",
      mechanic: name,
      outcome: outcome
    })
  end

  # Preserve the Veteran / Prime rotation independently of the Normal changes.
  @thunder_call_eye 39_800
  @static_wave_explosion 40_014
  @static_wave_ms 10_000
  @thunder_call_ms 2_600
  @static_charge [39_613, 63_127]
  @lightning_rod 39_793
  @rod_disorient 63_801
  @rod_after_call_ms 5_000
  @stacks_for_storm 5

  defp veteran_signal("static_wave", _data, ctx) do
    s = state(ctx)

    cond do
      s.wave != false ->
        :ok

      # In the Eye, Static Wave is replaced ([DU]): the call is the Eye's own Thunder
      # Call (39800: damage, 1.5 s knockdown, no wave; derived), then a Lightning Rod.
      s.eye ->
        Logger.info("[Script] Stormtalon: Thunder Call (Eye of the Storm)", zone_id: ctx.world_id)
        [{:cast, :self, @thunder_call_eye, :self}, {:timer, :rod, @rod_after_call_ms}]

      true ->
        Logger.info("[Script] Stormtalon: Static Wave", zone_id: ctx.world_id)
        # Thunder Call proxies Static Wave itself (Spell4 39633 -> 39681, derived):
        # the window opens @wave_delay_ms after it goes off (on_spell_hit), as the
        # wave starts, or after @thunder_call_ms if it didn't (then the wave is cast directly).
        {[{:cast, :self, @thunder_call, :self}, {:timer, :wave_start, @thunder_call_ms}],
         %{s | wave: :calling}}
    end
  end

  defp veteran_signal("eye_of_the_storm", _data, ctx) do
    Logger.info("[Script] Stormtalon: Eye of the Storm", zone_id: ctx.world_id)

    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: "Stormtalon",
      mechanic: "eye_of_the_storm",
      outcome: "started"
    })

    {[
       {:auto_attack, :self, false},
       {:cast, :self, @thunder_call_eye, :self},
       {:timer, :rod, @rod_after_call_ms}
     ], %{state(ctx) | eye: true}}
  end

  defp veteran_signal(name, data, ctx), do: Encounter.on_signal(name, data, ctx)

  defp veteran_timer(:wave_start, _data, ctx) do
    if state(ctx).wave == :calling,
      do: {[{:cast, :self, @static_wave, :self} | wave_window(ctx)], %{state(ctx) | wave: true}},
      else: :ok
  end

  defp veteran_timer(:wave_window, _data, ctx) do
    if state(ctx).wave == :calling, do: {wave_window(ctx), %{state(ctx) | wave: true}}, else: :ok
  end

  defp veteran_timer(:wave_end, _data, ctx) do
    if state(ctx).wave == true do
      Logger.info("[Script] Stormtalon: Static Wave completed: the explosion",
        zone_id: ctx.world_id
      )

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Stormtalon",
        mechanic: "static_wave",
        outcome: "completed"
      })

      # Existing Veteran penalty, pending a separate review.
      {[
         {:set_interrupt_armor, :self, -1},
         {:cast, :self, @static_wave_explosion, :self},
         {:hurt, {:players_in_range, 70.0}, 10_000_000, :self}
       ], %{state(ctx) | wave: false}}
    else
      :ok
    end
  end

  defp veteran_timer(:rod, _data, ctx) do
    if state(ctx).eye do
      target = Encounter.resolve_target(:random_other, ctx)
      [{:cast, :self, @lightning_rod, target} | rod_disorient(target, ctx)]
    else
      :ok
    end
  end

  defp veteran_timer(:rod_over, _data, ctx), do: {[], %{state(ctx) | rod_target: nil}}

  defp veteran_timer(name, data, ctx), do: Encounter.on_timer(name, data, ctx)

  defp veteran_interrupted(spell4_ids, ctx) do
    if state(ctx).wave == true and @static_wave in spell4_ids do
      Logger.info("[Script] Stormtalon: Static Wave interrupted", zone_id: ctx.world_id)

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Stormtalon",
        mechanic: "static_wave",
        outcome: "interrupted"
      })

      {[{:cancel_timer, :wave_end}, {:set_interrupt_armor, :self, -1}],
       %{state(ctx) | wave: false}}
    else
      :ok
    end
  end

  # Veteran only: the rod's player is disoriented for the rod's 15 s.
  defp rod_disorient(target, _ctx) when is_integer(target),
    do: [{:cast, :self, @rod_disorient, target}]

  defp rod_disorient(_target, _ctx), do: []

  # Static Wave's interrupt window: its interrupt armor, and the explosion if it runs out.
  defp wave_window(_ctx),
    do: [{:set_interrupt_armor, :self, 4}, {:timer, :wave_end, @static_wave_ms + 300}]

  # Thunder Call went off (its Static Wave is on its way); Static Charge stacks;
  # Lightning Rod's target (for the group to stack on).
  defp veteran_hit(spell4_id, hit, ctx) do
    s = state(ctx)

    cond do
      spell4_id == @thunder_call and s.wave == :calling ->
        [{:cancel_timer, :wave_start}, {:timer, :wave_window, @wave_delay_ms}]

      spell4_id in @static_charge and s.stacks + 1 >= @stacks_for_storm ->
        {[{:cast, :self, @lightning_storm, Encounter.resolve_target(:random_player, ctx)}],
         %{s | stacks: 0}}

      spell4_id in @static_charge ->
        {[], %{s | stacks: s.stacks + 1}}

      spell4_id == @lightning_rod ->
        target = Enum.find(hit, &(&1 != ctx.owner))
        {[{:timer, :rod_over, @rod_ms}], %{s | rod_target: target}}

      true ->
        :ok
    end
  end
end

defmodule BezgelorWorld.Scripts.StormtalonsLair.ArenaTrigger do
  @moduledoc """
  The incubator arena's volume (objective 540: WorldLocation2 12736, radius 25,
  derived), on the "Invis Unit for Facility" (Creature2 36707) at its centre: a
  player entering tells the map script, which summons Stormtalon once Aethros
  is dead.
  """
  use BezgelorWorld.Script, creature: [36_707], range: 25.0

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{invulnerable: true, passive: true, stationary: true}},
       {:auto_attack, :self, false}
     ], %{}}
  end

  @impl true
  def on_enter_range(player, _ctx), do: [{:signal, :map, :arena_entered, player.guid}]
end
