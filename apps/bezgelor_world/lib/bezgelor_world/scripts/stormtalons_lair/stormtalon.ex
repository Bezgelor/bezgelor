defmodule BezgelorWorld.Scripts.StormtalonsLair.Stormtalon do
  @moduledoc """
  Stormtalon (objective 314; Creature2 17163 / 33406): the encounter block in
  `stormtalons-lair.json` plus Static Wave, Static Charge and the Eye of the
  Storm. Research: `docs/dungeons/stormtalons-lair.md`.

    * **Main kit**: Swipe and Chomp (39579 / 39580, his auto-attacks),
      Lightning Strike on a player other than the tank (40647 -> 39596).
    * **Static Charge** (39613 normal / 63127 veteran) stacks on him with each
      cast; at 5 he casts Lightning Storm (39825 -> pools 39826) at a player and
      the stacks go (derived: 39825 SpellForceRemove 39613; reference [ST]).
    * **Static Wave every ~35 s from ~14 s, the whole fight** (a timer in the
      JSON, from retail combat logs on wildstarlogs.com; the guides' 87% / 61%
      are where the first two fell): Thunder
      Call (39633: knockback, stun, knockdown), then 1.5 s later Static Wave (39681, a
      10 s cast whose ring closes in, derived) with interrupt armor 2 normal / 4
      veteran: 3 / 5 interrupts (reference [ST], [DU]; Spell4 40016 "Sets
      Interrupt Armor to 3 for 16 seconds" gives 3 / 5, read as the interrupts
      needed, docs/design/designed-values.md). Interrupted: a Moment of
      Opportunity. Completed: the explosion
      (40014, a 70 m PBAE, derived) wipes the group (reference [ST]).
    * **Eye of the Storm at 50%** ([ST]; 55/30/5% veteran per [DU]): he stops
      auto-attacking; Lightning Rod (39793) marks a player: everyone more than
      14 m from them takes damage (39796, ring 14-100 m around the target,
      derived), and from 6 s to 13 s a strike a second (39891 -> 39641)
      falls where the rod stood when they were set off; on veteran the rod's
      player is disoriented for 15 s (63801, derived; [DU]). A rod follows the Eye's
      own Thunder Call and each Thunder Call after it by 5 s (retail combat
      logs: 4-7 s). In the Eye the timed call is the Eye's Thunder Call
      (39800: damage and a 1.5 s knockdown, no wave, derived), not 39633 and
      Static Wave: "Static Wave is replaced by Eye of the Storm" ([DU]).
    * Outside Static Wave his interrupt armor is infinite (reference [ST]).

  Script state for the simulator: `rod_target` (the player the Lightning Rod
  marks), `wave` (a Static Wave is being cast).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Encounter, HeldHazards}

  @thunder_call 39_633
  @thunder_call_eye 39_800
  @static_wave 39_681
  @static_wave_explosion 40_014
  @static_wave_ms 10_000
  @thunder_call_ms 2_600
  # Thunder Call's row for Static Wave: 1.5 s after the call goes off (Spell4Effects delayTime).
  @wave_after_call_ms 1_500
  @wave_armor %{"normal" => 2, "veteran" => 4}
  @static_charge [39_613, 63_127]
  @lightning_storm 39_825
  @lightning_rod 39_793
  # "(V) Lightning Rod - Proxy Disorient": Disorient (CCState 11) for 15 s on a player (derived); no client table
  # links it, so the encounter casts it with each veteran rod ([DU]: "That player will be disoriented").
  @rod_disorient 63_801
  @rod_ms 15_000
  @rod_after_call_ms 5_000
  @stacks_for_storm 5

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:set_interrupt_armor, :self, -1}] ++ rod_flags(ctx),
       Map.merge(state(ctx), %{stacks: 0, wave: false, rod_target: nil, eye: false})}
    end)
  end

  # From the JSON: "static_wave" (the Thunder Call timer), "eye_of_the_storm" (50%).
  @impl true
  def on_signal("static_wave", _data, ctx) do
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
        # the window opens @wave_after_call_ms after it goes off (on_spell_hit), as the
        # wave starts, or after @thunder_call_ms if it didn't (then the wave is cast directly).
        {[{:cast, :self, @thunder_call, :self}, {:timer, :wave_start, @thunder_call_ms}],
         %{s | wave: :calling}}
    end
  end

  def on_signal("eye_of_the_storm", _data, ctx) do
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

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer(:wave_start, _data, ctx) do
    if state(ctx).wave == :calling,
      do: {[{:cast, :self, @static_wave, :self} | wave_window(ctx)], %{state(ctx) | wave: true}},
      else: :ok
  end

  def on_timer(:wave_window, _data, ctx) do
    if state(ctx).wave == :calling, do: {wave_window(ctx), %{state(ctx) | wave: true}}, else: :ok
  end

  def on_timer(:wave_end, _data, ctx) do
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

      # Reference: a completed Static Wave wipes the group (40014's own coefficient is 4.0 normal).
      {[
         {:set_interrupt_armor, :self, -1},
         {:cast, :self, @static_wave_explosion, :self},
         {:hurt, {:players_in_range, 70.0}, 10_000_000, :self}
       ], %{state(ctx) | wave: false}}
    else
      :ok
    end
  end

  def on_timer(:rod, _data, ctx) do
    if state(ctx).eye do
      target = Encounter.resolve_target(:random_other, ctx)

      ring =
        if Encounter.difficulty(ctx) == "normal" and is_integer(target),
          do: [{:cast, :self, 39_796, target, follow_target: true}],
          else: []

      [{:cast, :self, @lightning_rod, target}] ++ ring ++ rod_disorient(target, ctx)
    else
      :ok
    end
  end

  def on_timer(:rod_over, _data, ctx), do: {[], %{state(ctx) | rod_target: nil}}

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_interrupted(spell4_ids, ctx) do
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
  defp rod_flags(ctx) do
    if Encounter.difficulty(ctx) == "normal",
      do: [{:set_flags, :self, %{scripted_proxies: [39_796]}}],
      else: []
  end

  defp rod_disorient(target, ctx) when is_integer(target),
    do:
      if(Encounter.difficulty(ctx) == "veteran",
        do: [{:cast, :self, @rod_disorient, target}],
        else: []
      )

  defp rod_disorient(_target, _ctx), do: []

  # Static Wave's interrupt window: its interrupt armor, and the explosion if it runs out.
  defp wave_window(ctx),
    do: [
      {:set_interrupt_armor, :self, @wave_armor[Encounter.difficulty(ctx)]},
      {:timer, :wave_end, @static_wave_ms + 300}
    ]

  # Thunder Call went off (its Static Wave is on its way); Static Charge stacks;
  # Lightning Rod's target (for the group to stack on).
  @impl true
  def on_spell_hit(spell4_id, hit, ctx) do
    s = state(ctx)

    cond do
      spell4_id == @thunder_call and s.wave == :calling ->
        [{:cancel_timer, :wave_start}, {:timer, :wave_window, @wave_after_call_ms}]

      spell4_id == 39_613 and Encounter.difficulty(ctx) == "normal" and s.stacks < 5 ->
        stacks = s.stacks + 1

        storm =
          if stacks == 5,
            do: [{:cast, :self, @lightning_storm, Encounter.resolve_target(:random_player, ctx)}],
            else: []

        {charge_bonus(stacks) ++ storm, %{s | stacks: stacks}}

      spell4_id == 39_613 and Encounter.difficulty(ctx) == "normal" ->
        :ok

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

  defp charge_bonus(stacks),
    do: [{:set_damage_scale, :self, (1 + stacks * 0.05) * HeldHazards.place(382, "normal")}]

  @impl true
  def on_cast_completed(@lightning_storm, _, %{state: %{stacks: 5}} = ctx),
    do: {charge_bonus(0), %{state(ctx) | stacks: 0}}

  def on_cast_completed(_, _, _), do: :ok

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      scale =
        if Encounter.difficulty(ctx) == "normal" and state(ctx).stacks > 0,
          do: charge_bonus(0),
          else: []

      {[{:set_interrupt_armor, :self, -1}] ++ scale ++ rod_flags(ctx),
       Map.merge(state(ctx), %{stacks: 0, wave: false, rod_target: nil, eye: false})}
    end)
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
