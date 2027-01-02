defmodule BezgelorWorld.Script.Encounter do
  @moduledoc """
  A data-driven boss: a creature script that runs an encounter spec
  (`BezgelorWorld.Script.EncounterSpec`) - phases at health thresholds, timed
  abilities, enrage, wipe and reset - so that encounters are written mostly as
  data. Bound by `BezgelorWorld.Script.Registry` to the spec's creature id
  (the spec is the script's `args`).

  ## How a boss takes over its creature

  `BezgelorWorld.Zone.CreatureCombat` stays the creature's AI: threat, target
  selection (top of the threat list, as NF `CombatAI.SelectTarget`), chase,
  leash and evade. The encounter adds to it:

    * on spawn it sets the creature's leash range, interrupt armor and flags
      (`stationary` bosses never chase, `aggressive` ones open fire on players
      their own faction is at peace with), replaces or disables its
      auto-attacks (`auto_attack`) and casts its `passives` on itself; it
      casts them again when it is back home after a reset (an evade strips
      its auras);
    * on aggro it enters phase 1 and starts a zone timer per ability; each
      timer casts the ability's spell through the normal spell pipeline
      (`{:cast, :self, spell4_id, target}`: ServerSpellStart with the spell's
      telegraphs placed at the start of the cast, the effects at execution) and
      starts again. While a cast is in progress the creature stands and faces
      its target instead of swinging or moving (`casting_until`), and while
      crowd control stops it acting (a stun, a Moment of Opportunity) its
      timers wait;
    * damage that takes it to a phase's `health_below` enters that phase once:
      the old phase's abilities stop, the new phase's start, its `on_enter`
      actions run (`[:bezgelor, :script, :encounter, :phase]`);
    * `enrage.after_ms` after the pull its enrage actions run;
    * when it evades (everyone dead or out of its leash: a wipe) every timer
      stops, the damage scale its script set in the fight (an enrage's) ends
      and `on_reset` runs, and it walks home and heals; with
      `despawn_on_reset` it despawns instead (its map script brings it back);
    * on death its timers and that damage scale stop and `on_death` runs. Kill credit (quests,
      experience, achievements) is the zone's usual kill path; every player on
      its threat list shares it.

  Timers are named `{:ability, index}` and `:enrage`; an ability whose timer
  fires while the boss is casting tries again after `@busy_retry_ms`.

  An ability with a `hazard` (see `EncounterSpec`) is cast by a creature
  spawned on the chosen player's position, tagged `{:"hazard_<index>", n}` (its own timer `{:hazard, tag}` despawns it),
  because a spell's telegraph is placed where its caster stands; with
  `cast_at: "player"` the creature casts at that player instead.

  ## Game events (F12)

  `encounter.phase`, `encounter.enrage`, `encounter.reset` and
  `encounter.defeated` go through `Bezgelor.Events.emit/2`, each with the
  boss (`name`, `creature_id`), where (`world_id`, `instance_id`) and, for the
  fight, `phase`, `health_pct`, `fight_ms` and `players` (those in the zone).
  """

  use BezgelorWorld.Script

  alias BezgelorWorld.Script.{Context, EncounterSpec}

  require Logger

  @busy_retry_ms 500
  # (`abilities_on_swing`: the swing an ability replaces is held this little past its time, so the creature tick cannot
  # swing first)
  @swing_slack_ms 150
  # The fight is over: an enrage's damage scale, or any other its script set in it, is gone (Zone.ScriptHooks).
  @calm {:set_damage_scale, :self, :at_rest}

  @impl true
  def on_load(ctx) do
    spec = args(ctx)
    {tuning(spec, ctx), %{phase: nil, engaged_at: nil, entered: MapSet.new()}} |> with_setup(spec, ctx)
  end

  @doc """
  The instance's difficulty for this encounter: `"normal"` or `"veteran"`
  (an open-world encounter is normal).
  """
  def difficulty(ctx) do
    case Context.instance(ctx) do
      %{difficulty: d} -> d |> BezgelorWorld.Instances.Rules.difficulty_name() |> Atom.to_string()
      _ -> "normal"
    end
  end

  # The spec's `tuning` at the instance's difficulty: maximum health and damage scale.
  defp tuning(spec, ctx) do
    case Map.get(spec, :tuning, %{})[difficulty(ctx)] do
      %{} = t ->
        if(is_integer(t.health) and t.health > 0, do: [{:set_max_health, :self, t.health}], else: []) ++
          if(is_number(t.damage_scale) and t.damage_scale != 1, do: [{:set_damage_scale, :self, t.damage_scale}], else: [])

      _ ->
        []
    end
  end

  @doc """
  For an encounter module with bespoke mechanics (bound by `script.module` in
  the instance JSON): `use BezgelorWorld.Script.Encounter` makes every hook of
  the generic runner the module's own (overridable; call `super` for the
  runner's part and `chain/3` to add to it).

  A boss of the open world that is no world boss has no instance JSON: its module names its creature
  (`use BezgelorWorld.Script.Encounter, creature: 52_295`) and gives its spec in `encounter/0`
  (`EncounterSpec.parse_encounter/1` of Elixir data), which the registry passes as the args.
  """
  defmacro __using__(opts) do
    quote do
      use BezgelorWorld.Script, unquote(opts)

      alias BezgelorWorld.Script.Encounter

      @impl true
      def on_load(ctx), do: Encounter.on_load(ctx)
      @impl true
      def on_enter_combat(target, ctx), do: Encounter.on_enter_combat(target, ctx)
      @impl true
      def on_damaged(attacker, amount, ctx), do: Encounter.on_damaged(attacker, amount, ctx)
      @impl true
      def on_timer(name, data, ctx), do: Encounter.on_timer(name, data, ctx)
      @impl true
      def on_evade(ctx), do: Encounter.on_evade(ctx)
      @impl true
      def on_death(killer, ctx), do: Encounter.on_death(killer, ctx)
      @impl true
      def on_signal(name, data, ctx), do: Encounter.on_signal(name, data, ctx)
      @impl true
      def on_reset(ctx), do: Encounter.on_reset(ctx)
      @impl true
      def on_interrupted(spell4_ids, ctx), do: Encounter.on_interrupted(spell4_ids, ctx)

      defoverridable on_load: 1,
                     on_enter_combat: 2,
                     on_damaged: 3,
                     on_timer: 3,
                     on_evade: 1,
                     on_death: 2,
                     on_signal: 3,
                     on_reset: 1,
                     on_interrupted: 2
    end
  end

  @doc """
  Run `fun` after a hook's `result`, with the state it left: the two results
  combined (`{actions, state}`). For encounter modules adding to the runner.
  """
  def chain(result, ctx, fun) do
    {actions, state} = normalize(result, ctx.state)
    {more, state} = normalize(fun.(%{ctx | state: state}), state)
    {actions ++ more, state}
  end

  defp normalize(nil, state), do: {[], state}
  defp normalize(:ok, state), do: {[], state}
  defp normalize(actions, state) when is_list(actions), do: {actions, state}
  defp normalize({actions, state}, _old) when is_list(actions), do: {actions, state}

  defp with_setup({actions, state}, spec, ctx) do
    {actions ++ setup_actions(spec, setup_flags(spec, ctx)) ++ passive_casts(spec) ++ spec.on_spawn, state}
  end

  defp setup_flags(spec, ctx) do
    # (`difficulty`: 0 normal, 1 veteran, for the Difficulty prerequisite of its own spells' rows: Spell.Prerequisite.
    # The run's: a creature that is the same one on both difficulties has a script that says "normal", Skullcano's
    # Colossal Mushroom 33071. A creature written for veteran is veteran wherever it stands.)
    veteran? = "veteran" in [Map.get(spec, :difficulty), difficulty(ctx)]

    %{stationary: spec.stationary, difficulty: if(veteran?, do: 1, else: 0)}
    |> then(&if(spec.aggro_range, do: Map.put(&1, :aggro_range, spec.aggro_range), else: &1))
    |> then(&if(Map.get(spec, :aggressive), do: Map.put(&1, :aggressive, true), else: &1))
    |> then(&if(Map.get(spec, :fixed_facing), do: Map.put(&1, :fixed_facing, true), else: &1))
    # (`helpers_inherit`: the units it spawns take its difficulty and offensive stats, Zone.ScriptHooks)
    |> then(&if(Map.get(spec, :helpers_inherit), do: Map.put(&1, :helpers_inherit, true), else: &1))
    |> then(&if(Map.get(spec, :interrupt_armor_recharge) == false, do: Map.put(&1, :armor_recharge, false), else: &1))
    |> then(&if(Map.get(spec, :cc_immune), do: Map.put(&1, :cc_immune, true), else: &1))
    # (`combat_prerequisites`: its spells' InCombat prerequisites see that it fights, Spell.Unit)
    |> then(&if(Map.get(spec, :combat_prerequisites), do: Map.put(&1, :combat_prerequisites, true), else: &1))
    # (`no_despawn_unit`: a spell it casts on itself that sends its chosen target away leaves it standing)
    |> then(&if(EncounterSpec.outlives_own_spell?(spec), do: Map.put(&1, :no_despawn_unit, true), else: &1))
    |> then(&if((range = EncounterSpec.cast_range(spec)) > 0, do: Map.put(&1, :cast_range, range), else: &1))
    |> then(&if(range = EncounterSpec.engage_range(spec), do: Map.put(&1, :engage_range, range), else: &1))
    |> then(&if(range = EncounterSpec.standoff_range(spec), do: Map.put(&1, :standoff_range, range), else: &1))
  end

  # Its passives: spells it casts on itself (an immunity it is meant to carry).
  defp passive_casts(spec), do: for(id <- Map.get(spec, :passives, []), do: {:cast, :self, id, :self})

  defp setup_actions(spec, flags) do
    [
      {:set_flags, :self, flags},
      {:set_leash, :self, spec.leash_range},
      {:auto_attack, :self, spec.auto_attack}
    ] ++
      if(Map.get(spec, :run_speed), do: [{:set_run_speed, :self, spec.run_speed}], else: []) ++
      if(spec.interrupt_armor, do: [{:set_interrupt_armor, :self, spec.interrupt_armor}], else: []) ++
      if(spec.moo_spell, do: [{:set_flags, :self, %{moo_spell: spec.moo_spell}}], else: [])
  end

  @impl true
  def on_enter_combat(_target, ctx) do
    spec = args(ctx)
    state = %{state(ctx) | engaged_at: now(ctx), entered: MapSet.new()}
    first = hd(spec.phases)

    {phase_actions, state} = enter_phase(first, spec, state, ctx)
    Logger.info("[Script] #{spec.name} engaged", zone_id: ctx.world_id)
    emit(:encounter_engaged, %{ctx | state: state}, %{difficulty: difficulty(ctx)})

    enrage =
      case spec.enrage do
        %{after_ms: ms} when is_integer(ms) -> [{:timer, :enrage, ms}]
        _ -> []
      end

    {spec.on_aggro ++ phase_actions ++ enrage, state}
  end

  @impl true
  def on_damaged(_attacker, _amount, ctx) do
    spec = args(ctx)
    state = state(ctx)

    case {state.phase, owner(ctx)} do
      {nil, _} ->
        :ok

      {_, %{health_pct: pct, alive?: true}} ->
        # The deepest phase whose threshold the health has reached, if new.
        next =
          spec.phases
          |> Enum.filter(&(pct <= &1.health_below and not MapSet.member?(state.entered, &1.id)))
          |> List.last()

        if next, do: enter_phase(next, spec, state, ctx), else: :ok

      _ ->
        :ok
    end
  end

  @impl true
  def on_timer({:ability, index}, _data, ctx) do
    spec = args(ctx)
    state = ctx |> state() |> cut_short(ctx)
    ability = Enum.at(spec.abilities, index)

    cond do
      state.phase == nil or ability == nil or not active_in?(ability, state.phase) ->
        :ok

      Map.get(ability, :while_casting, false) ->
        fire(ability, ctx)

      busy?(ctx) ->
        {[{:timer, {:ability, index}, @busy_retry_ms}], state}

      true ->
        case spaced(state, ctx) do
          {:wait, ms} ->
            {[{:timer, {:ability, index}, min(max(ms, 50), @busy_retry_ms)}], state}

          :free ->
            case swing_due(spec, ctx) do
              due when due > 0 ->
                {[{:hold, :self, due + @swing_slack_ms}, {:timer, {:ability_beat, index}, due}], state}

              _ ->
                actions = fire(ability, ctx)
                {actions, spacing(spec, state, actions, ctx)}
            end
        end
    end
  end

  # (`abilities_on_swing`) The swing an ability waits for is due: it goes off in its place, unless he was stopped since
  # (crowd control), when it tries again as it would have.
  def on_timer({:ability_beat, index}, _data, ctx) do
    spec = args(ctx)
    state = state(ctx)
    ability = Enum.at(spec.abilities, index)

    cond do
      state.phase == nil or ability == nil or not active_in?(ability, state.phase) ->
        :ok

      incapacitated?(ctx) ->
        {[{:timer, {:ability, index}, @busy_retry_ms}], state}

      true ->
        actions = fire(ability, ctx)
        {actions, spacing(spec, state, actions, ctx)}
    end
  end

  # The rest of a burst (a spell cast again `count - 1` times, `every_ms` apart).
  def on_timer({:burst, index, _n}, _data, ctx) do
    spec = args(ctx)
    state = state(ctx)
    ability = Enum.at(spec.abilities, index)

    if state.phase != nil and ability != nil and active_in?(ability, state.phase),
      do: cast_actions(ability, ctx),
      else: :ok
  end

  # An ability's `after_cast` actions: its cast is done (nothing if the fight ended or the phase moved on).
  def on_timer({:after_cast, index}, _data, ctx) do
    state = state(ctx)
    ability = Enum.at(args(ctx).abilities, index)

    case ability do
      %{after_cast: %{actions: actions}} when state.phase != nil ->
        if active_in?(ability, state.phase),
          do: resolve_actions(actions, :random_player, ctx),
          else: :ok

      _ ->
        :ok
    end
  end

  # A step of an ability's `turn`: the boss turns where it stands (a quick turn, so each step reads as one).
  def on_timer({:turn, index, _n}, _data, ctx) do
    with %{phase: phase} when phase != nil <- state(ctx),
         %{turn: %{step_radians: radians, every_ms: every}} <- Enum.at(args(ctx).abilities, index) do
      [{:turn, :self, radians, min(every, 200)}]
    else
      _ -> :ok
    end
  end

  def on_timer(:enrage, _data, ctx) do
    if state(ctx).phase do
      Logger.info("[Script] #{args(ctx).name} enrages", zone_id: ctx.world_id)
      emit(:encounter_enrage, ctx)
      resolve_actions(args(ctx).enrage.actions, :target, ctx)
    end
  end

  # A timed phase (`set_phase_after` in a phase's actions: an interlude that ends by itself).
  def on_timer({:enter_phase, id}, _data, ctx) do
    spec = args(ctx)
    state = state(ctx)

    with phase when phase != nil <- Enum.find(spec.phases, &(&1.id == id)),
         true <- state.phase != nil and not MapSet.member?(state.entered, id) do
      enter_phase(phase, spec, state, ctx)
    else
      _ -> :ok
    end
  end

  # What a thrown attack leaves lying (`leaves` of its hazard): one cast held on until its unit goes, whose every repeat strikes who is in it then.
  def on_timer({:hazard_leaves, tag, leaves}, _data, _ctx),
    do: [{:cast, {:spawned, tag}, leaves.spell4_id, :self, [repeat_ms: leaves.every_ms, quiet_repeats: true]}]

  # The hazard creature has had its cast: it goes.
  def on_timer({:hazard, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_evade(ctx) do
    spec = args(ctx)

    if state(ctx).phase do
      Logger.info("[Script] #{spec.name} reset (wipe or leash)", zone_id: ctx.world_id)
      emit(:encounter_reset, ctx)

      despawn = if spec.despawn_on_reset, do: [{:despawn, :self}], else: []
      # Back to how it spawned: a phase may have made it invulnerable, passive
      # or silent (an encounter module's shield phase).
      restore = [{:set_flags, :self, %{invulnerable: false, passive: false}}, {:hold, :self, 0} | setup_actions(spec, setup_flags(spec, ctx))]
      {[{:cancel_timers}] ++ hazards_gone(spec, ctx) ++ [@calm | restore] ++ spec.on_reset ++ despawn, reset_state(state(ctx))}
    end
  end

  @doc """
  Back home after a reset, at full health: the evade took its auras, so it
  casts its `passives` again.
  """
  @impl true
  def on_reset(ctx) do
    held = held_spells(ctx)

    case Enum.reject(passive_casts(args(ctx)), fn {:cast, _who, id, _target} -> id in held end) do
      [] -> :ok
      casts -> casts
    end
  end

  # The Spell4 ids of the auras the owner holds now, so that no passive is cast on top of itself. (A
  # creature that gives up its fight has lost them, also one that never left its place: `Zone.Creatures`.)
  defp held_spells(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{auras: auras} -> for {_id, %{spell4_id: id}} <- auras, do: id
      _ -> []
    end
  end

  @impl true
  def on_death(_killer, ctx) do
    spec = args(ctx)
    Logger.info("[Script] #{spec.name} defeated", zone_id: ctx.world_id)
    emit(:encounter_defeated, ctx)
    # (one that respawns keeps its script and its state: its next life is not enraged)
    {[{:cancel_timers}, @calm] ++ hazards_gone(spec, ctx) ++ spec.on_death, reset_state(state(ctx))}
  end

  @impl true
  def on_signal(:phase, id, ctx) do
    spec = args(ctx)

    case Enum.find(spec.phases, &(&1.id == id)) do
      nil -> :ok
      phase -> enter_phase(phase, spec, state(ctx), ctx)
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp reset_state(state), do: Map.put(%{state | phase: nil, engaged_at: nil, entered: MapSet.new()}, :spacing, nil)

  # Leave the current phase (its abilities' timers stop) and enter `phase`.
  defp enter_phase(phase, spec, state, ctx) do
    stop =
      for a <- spec.abilities, state.phase != nil, active_in?(a, state.phase), not active_in?(a, phase.id),
          do: {:cancel_timer, {:ability, a.index}}

    start =
      for a <- spec.abilities,
          active_in?(a, phase.id),
          state.phase == nil or not active_in?(a, state.phase),
          do: {:timer, {:ability, a.index}, delay(first_in(a, state.phase), a.jitter_ms)}

    if state.phase != nil do
      Logger.info("[Script] #{spec.name} enters phase #{phase.id} (from #{state.phase})")
      emit(:encounter_phase, ctx, %{phase: phase.id, from_phase: state.phase})
    end

    {stop ++ start ++ resolve_actions(phase.on_enter, :target, ctx),
     %{state | phase: phase.id, entered: MapSet.put(state.entered, phase.id)}}
  end

  # (its first delay at the pull; `resume_ms` when it comes back in a later phase, after an interlude without it)
  defp first_in(a, nil), do: a.first_ms
  defp first_in(a, _from), do: Map.get(a, :resume_ms) || a.first_ms

  defp active_in?(%{phases: nil}, _phase), do: true
  defp active_in?(%{phases: phases}, phase), do: phase in phases

  defp burst_timers(%{burst: %{count: count, every_ms: every}, index: index}) when count > 1,
    do: for(n <- 1..(count - 1), do: {:timer, {:burst, index, n}, n * every})

  defp burst_timers(_ability), do: []

  # An ability's `turn`: a timer for each step of the turn (`on_timer({:turn, ...})`).
  defp turn_timers(%{turn: %{after_ms: after_ms, steps: steps, every_ms: every}, index: index}),
    do: for(n <- 0..(steps - 1), do: {:timer, {:turn, index, n}, after_ms + n * every})

  defp turn_timers(_ability), do: []

  # An ability's `stand_ms`: the boss stands that long for the cast (the cast's `stand_ms:`).
  defp stand_opts(ms) when is_integer(ms) and ms > 0, do: [stand_ms: ms]
  defp stand_opts(_), do: []

  # A hazard's faction: a Faction2 id, or "owner" (its boss's): a hazard on the boss's side spares the
  # boss and its adds. The invisible casters' faction 691 is not friendly to the boss, so Seek-N-Slaughter's
  # Homing Missile hit him as well as the players (Protogames Academy playtest, 2026-12-09).
  defp hazard_faction("owner", ctx), do: (Context.owner(ctx) || %{})[:faction]
  defp hazard_faction(faction, _ctx), do: faction

  # A hazard is never of a lower level than the boss that throws it: the expeditions' documents name the normal
  # run's level alone, and a veteran boss (level 50) threw hazards of level 6 to 42, which hit for theirs.
  defp hazard_level(level, ctx) do
    case (Context.owner(ctx) || %{})[:level] do
      boss when is_integer(boss) and is_integer(level) -> max(level, boss)
      _ -> level
    end
  end

  # What an ability does when its timer fires: the cast, then its own actions (adds that
  # come with it, a fixate on the player it was aimed at).
  # (an ability with no spell only does its actions: cages that come back, a wave of adds)
  defp cast_actions(%{hazard: nil, spell4_id: nil} = ability, ctx),
    do: extra(ability, resolve_target(ability.target, ctx, pick_range(ability)), ctx)

  defp cast_actions(%{hazard: nil} = ability, ctx) do
    target = resolve_target(ability.target, ctx, pick_range(ability))
    # A spell with a veteran row of its own (Thunder Cross 38786 / 63231).
    spell = if ability[:veteran_spell4_id] && difficulty(ctx) == "veteran", do: ability.veteran_spell4_id, else: ability.spell4_id
    at = if is_list(target), do: :target, else: target
    # (an ability that follows its target through the cast, `tracks_target`; one he stands through to its last phase,
    # `stands_through_phases`; one that hurts round the boss, `around_m`; one whose telegraphs the client is not to draw,
    # `draw_telegraphs: false`)
    opts =
      if(Map.get(ability, :tracks_target, false), do: [track: true], else: []) ++
        if(Map.get(ability, :stands_through_phases, false), do: [stand: :phases], else: []) ++
        if(is_number(r = Map.get(ability, :around_m)), do: [around: r / 1], else: []) ++
        if(Map.get(ability, :draw_telegraphs, true), do: [], else: [draw_telegraphs: false])

    # (one that holds its facing through the cast, `hold_facing`; a field that repeats at its telegraphs, `field`; one that
    # holds its target to a unit of its own, `anchor`; one he stands still for, `stand_ms`)
    opts =
      opts ++
        if(Map.get(ability, :hold_facing, false), do: [hold_facing: true], else: []) ++
        if(Map.get(ability, :field, false), do: [field: true], else: []) ++
        if(Map.get(ability, :anchor, false), do: [place_tether_anchor: true], else: []) ++
        stand_opts(Map.get(ability, :stand_ms))

    cast = if opts == [], do: {:cast, :self, spell, at}, else: {:cast, :self, spell, at, opts}

    [cast] ++ turn_timers(ability) ++ extra(ability, target, ctx) ++ after_cast_timer(ability)
  end

  defp cast_actions(%{hazard: hazard} = ability, ctx) do
    targets = ability.target |> resolve_target(ctx, pick_range(ability)) |> List.wrap()

    aimed =
      for guid <- targets, is_integer(guid), %{position: position} <- [Context.player(ctx, guid)], do: {guid, position}

    # (a hazard that casts at its player: one, the first picked)
    aimed = if Map.get(hazard, :cast_at) == :player, do: Enum.take(aimed, 1), else: aimed
    {positions, facing} = hazard_places(hazard, aimed, ctx)

    opts =
      [inherit_stats: true, inherit_difficulty: true] ++
        facing ++
        if(hazard.level,
          do: [level: hazard_level(hazard.level, ctx)],
          else: []
        ) ++
        if(hazard.faction, do: [faction: hazard_faction(hazard.faction, ctx)], else: [])

    # Each hazard unit has a tag of its own, so it casts at itself and goes on its own timer (with one tag per
    # ability, every unit still standing recast each new one's spell at the oldest, and each cast re-armed one
    # shared despawn: Trogun's Fissures piled up).
    hazards =
      Enum.flat_map(positions, fn position ->
        tag = {hazard_tag(ability), System.unique_integer([:positive])}

        # (on itself, or at its player: a telegraph the client places on the cast's primary target goes with them)
        at = if Map.get(hazard, :cast_at) == :player, do: elem(hd(aimed), 0), else: {:spawned, tag}

        [
          {:spawn, hazard.creature, position, [tag: tag, count: 1] ++ opts},
          # A portal explodes; it does not fight (no aggro, no swings, nothing to kill).
          {:set_flags, {:spawned, tag}, hazard_flags(Map.get(hazard, :moves))},
          {:auto_attack, {:spawned, tag}, false}
        ] ++
          hazard_scale(hazard, tag) ++
          hazard_moves(Map.get(hazard, :moves), tag, position, facing) ++
          [
            hazard_cast(tag, ability.spell4_id, at, Map.get(hazard, :leaves)),
            # (its `linger_ms` outlasts the spell's landing: a unit despawned first hit nothing; Homing Barrage and
            # Snap Trap stayed only as long as their spell and never landed)
            {:timer, {:hazard, tag}, hazard.linger_ms}
          ] ++ hazard_leaves(tag, Map.get(hazard, :leaves))
      end)

    # Nobody to aim at: nothing explodes.
    if hazards == [], do: [], else: hazards ++ extra(ability, List.first(targets), ctx)
  end

  # Where a hazard's units stand and how they face: on whom the ability picked, or (`at: "self"`) where the boss stands,
  # facing as he does, so that what a spell draws ahead of its caster stays there when he turns. One that `moves` begins
  # `behind_m` behind him.
  defp hazard_places(%{at: :self} = hazard, _aimed, ctx) do
    case Context.owner(ctx) do
      %{position: position, rotation: {yaw, _, _}} when is_number(yaw) ->
        behind = (Map.get(hazard, :moves) || %{})[:behind_m] || 0.0
        {[along(position, yaw, -behind)], [yaw: yaw]}

      _ ->
        {[], []}
    end
  end

  defp hazard_places(_hazard, aimed, _ctx), do: {for({_guid, position} <- aimed, do: position), []}

  defp along({x, y, z}, yaw, metres), do: {x - :math.sin(yaw) * metres, y, z - :math.cos(yaw) * metres}

  # (one that moves goes by its script: the ForcedMove and DespawnUnit rows of its spell would put it at the end at once)
  defp hazard_flags(nil), do: %{passive: true, stationary: true, invulnerable: true}

  defp hazard_flags(%{spell4_id: spell}),
    do: %{passive: true, invulnerable: true, untargetable: true, scripted_moves: [spell], no_despawn_unit: true}

  defp hazard_moves(%{metres: metres, ms: ms}, tag, position, yaw: yaw),
    do: [{:move_to, {:spawned, tag}, along(position, yaw, metres), metres * 1000 / ms}]

  defp hazard_moves(_moves, _tag, _position, _facing), do: []

  # (opt-in `after_cast`: the actions that come when the cast is done)
  defp after_cast_timer(%{after_cast: %{after_ms: ms}, index: index}) when is_integer(ms),
    do: [{:timer, {:after_cast, index}, ms}]

  defp after_cast_timer(_ability), do: []

  # A hazard's own damage scale (opt-in: `hazard.damage_scale`), so a boss's attack from a unit on the player is
  # tuned like the boss's own.
  # (what it leaves is a spell the attack casts too, by a Proxy row: the script casts that one, and once)
  defp hazard_cast(tag, spell, at, nil), do: {:cast, {:spawned, tag}, spell, at}
  defp hazard_cast(tag, spell, at, leaves), do: {:cast, {:spawned, tag}, spell, at, [skip_proxies: [leaves.spell4_id]]}

  defp hazard_leaves(_tag, nil), do: []
  defp hazard_leaves(tag, leaves), do: [{:timer, {:hazard_leaves, tag, leaves}, leaves.after_ms}]

  defp hazard_scale(%{damage_scale: x}, tag) when is_number(x) and x != 1, do: [{:set_damage_scale, {:spawned, tag}, x}]
  defp hazard_scale(_hazard, _tag), do: []

  # An ability's own actions; `:ability_target` / `:random_player` in a fixate are the player it was aimed at / any.
  defp extra(%{actions: actions}, target, ctx), do: resolve_actions(actions, target, ctx)

  @picked [:random_player, :random_other, :nearest, :farthest, :all_players]

  # The targets the spec names by kind (a phase's `on_enter`, an ability's or the enrage's actions): a cast or a
  # fixate at `:random_player` and the like gets its player when the action runs, as an ability's own cast does
  # (the zone resolves units, not kinds: unresolved, Drokk's Reorient cast and his chasers' fixate failed).
  defp resolve_actions(actions, ability_target, ctx) do
    Enum.map(actions, fn
      {:fixate, who, :ability_target, ms} -> {:fixate, who, aimed(ability_target, ctx), ms}
      {:fixate, who, kind, ms} when kind in @picked -> {:fixate, who, aimed(resolve_target(kind, ctx), ctx), ms}
      {:cast, who, spell, kind} when kind in @picked -> {:cast, who, spell, cast_target(resolve_target(kind, ctx))}
      other -> other
    end)
  end

  defp cast_target(target) when is_list(target), do: :target
  defp cast_target(target), do: target

  defp aimed(guid, _ctx) when is_integer(guid), do: guid
  defp aimed([guid | _], _ctx) when is_integer(guid), do: guid
  defp aimed(_other, _ctx), do: :target

  defp hazard_tag(ability), do: :"hazard_#{ability.index}"

  # Every hazard unit still standing (each has its own `{hazard_tag, n}` tag).
  defp hazards_gone(spec, ctx) do
    tags = for a <- spec.abilities, a.hazard != nil, into: MapSet.new(), do: hazard_tag(a)
    for {{name, _n} = tag, [_ | _]} <- ctx.spawned, MapSet.member?(tags, name), do: {:despawn, {:spawned, tag}}
  end

  # F12: the fight's events. The fields are the same for every type.
  defp emit(type, ctx, extra \\ %{}) do
    spec = args(ctx)
    state = state(ctx)
    {_, instance_id} = Context.zone(ctx)
    owner = Context.owner(ctx)

    attrs =
      %{
        character_id: nil,
        name: spec.name,
        creature_id: spec.creature_id,
        world_id: ctx.world_id,
        instance_id: instance_id,
        phase: state.phase,
        health_pct: owner && owner.health_pct,
        fight_ms: state.engaged_at && max(now(ctx) - state.engaged_at, 0),
        players: length(Context.players(ctx))
      }
      |> Map.merge(extra)

    if spec.events, do: Bezgelor.Events.emit(type, attrs)
  end

  # An ability goes off: its cast, its next time, the rest of a burst.
  defp fire(ability, ctx) do
    again = if ability.every_ms, do: [{:timer, {:ability, ability.index}, delay(ability.every_ms, ability.jitter_ms)}], else: []

    if helpers_full?(ability, ctx),
      do: again,
      else: cast_actions(ability, ctx) ++ again ++ burst_timers(ability)
  end

  # (`at_most`) Do so many of what it calls stand already that this call would bring more of a kind than there may be?
  defp helpers_full?(%{at_most: most, actions: actions}, ctx) when is_integer(most) do
    standing =
      for {_tag, guids} <- ctx.spawned, guid <- guids, %{alive?: true, creature_id: id} <- [Context.creature(ctx, guid)], do: id

    Enum.any?(actions, fn
      {:spawn, id, _where, opts} -> Enum.count(standing, &(&1 == id)) + Keyword.get(opts, :count, 1) > most
      _ -> false
    end)
  end

  defp helpers_full?(_ability, _ctx), do: false

  # (`ability_gap_ms`) An ability cast: the next waits until it has played out (`cast_end`: its cast bar; `free_at`: its
  # last telegraph, when one outlasts the bar, and the gap).
  defp spacing(spec, state, actions, ctx) do
    with gap when is_integer(gap) <- Map.get(spec, :ability_gap_ms),
         spell when is_integer(spell) <- Enum.find_value(actions, &cast_spell/1) do
      {stand, run} = run_ms(spell)
      Map.put(state, :spacing, %{cast_end: now(ctx) + stand, run_end: now(ctx) + run, free_at: now(ctx) + run + gap})
    else
      _ -> state
    end
  end

  defp cast_spell({:cast, :self, spell, _}), do: spell
  defp cast_spell({:cast, :self, spell, _, _}), do: spell
  defp cast_spell(_), do: nil

  @doc """
  Its cast was interrupted: with `ability_gap_ms`, the next ability counts its gap from now, not from the end of the
  cast's bar (the Moment of Opportunity that follows runs inside it).
  """
  @impl true
  def on_interrupted(_spell4_ids, ctx) do
    state = state(ctx)
    now = now(ctx)

    case Map.get(state, :spacing) do
      %{cast_end: cast_end} = spacing when now < cast_end ->
        {[], Map.put(state, :spacing, stopped(spacing, now))}

      _ ->
        :ok
    end
  end

  @doc """
  Is the last ability (with `ability_gap_ms`) still playing out: its cast bar, or a telegraph that outlasts it (Flame
  Breath's cones)? A cast that stopped early is over. Not the gap after it.
  """
  def playing?(ctx) do
    now = now(ctx)

    case Map.get(state(ctx), :spacing) do
      %{cast_end: cast_end, run_end: run_end} -> now < run_end and (now >= cast_end or casting?(ctx))
      _ -> false
    end
  end

  # (a cast that stopped at `now`: nothing of it plays on, and the gap counts from then)
  defp stopped(%{cast_end: cast_end, free_at: free_at} = spacing, now),
    do: Map.merge(spacing, %{cast_end: now, run_end: now, free_at: now + free_at - cast_end})

  # (a cast that stopped before its bar ran out, an interrupt, counts from when it stopped: seen on the first look after,
  # even while he is held, so the Moment of Opportunity that follows an interrupt runs inside the gap)
  defp cut_short(state, ctx) do
    now = now(ctx)

    case Map.get(state, :spacing) do
      %{cast_end: cast_end} = spacing when now < cast_end ->
        if casting?(ctx), do: state, else: Map.put(state, :spacing, stopped(spacing, now))

      _ ->
        state
    end
  end

  # (he is free of the last ability, or waits `ms`)
  defp spaced(state, ctx) do
    case Map.get(state, :spacing) do
      %{free_at: free_at} -> if now(ctx) < free_at, do: {:wait, free_at - now(ctx)}, else: :free
      _ -> :free
    end
  end

  # How long a spell keeps him: its cast bar (`stand`), and until its last telegraph ends (`run`, at least the bar).
  defp run_ms(spell4_id) do
    stand =
      case BezgelorData.Store.get(:spells, spell4_id) do
        {:ok, spell} -> BezgelorWorld.Spell.CastMethod.stand_ms(spell)
        _ -> 0
      end

    ends = for td <- BezgelorData.Store.get_spell4_telegraphs(spell4_id), do: Map.get(td, :telegraphTimeEndMs) || 0
    {stand, Enum.max([stand | ends])}
  end

  # (`abilities_on_swing`) How long until his next auto-attack, or 0: with the option off, no swings, or one overdue.
  defp swing_due(spec, ctx) do
    with true <- Map.get(spec, :abilities_on_swing, false),
         %{next_attack_at: at} when is_integer(at) <- ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      max(at - now(ctx), 0)
    else
      _ -> 0
    end
  end

  defp incapacitated?(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{} = c -> BezgelorWorld.Zone.CreatureCombat.incapacitated?(c, now(ctx))
      _ -> false
    end
  end

  # Casting, or under crowd control that stops it acting.
  defp busy?(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{} = c -> casting?(ctx) or BezgelorWorld.Zone.CreatureCombat.incapacitated?(c, now(ctx))
      _ -> false
    end
  end

  defp casting?(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{casting_until: until} when is_integer(until) -> until > now(ctx)
      _ -> false
    end
  end

  # How far from the boss a player may stand to be the ability's random (or nearest, farthest) pick: the default, or
  # with `target_range: :spell` its Spell4's own maxRange (Seek-N-Slaughter's Homing Missile, 60 m), or a number.
  defp pick_range(%{target_range: :spell, spell4_id: id}) when is_integer(id) do
    case BezgelorData.Store.get(:spells, id) do
      {:ok, %{max_range: r}} when is_number(r) and r > 0 -> r / 1
      _ -> EncounterSpec.random_player_range()
    end
  end

  defp pick_range(%{target_range: r}) when is_number(r), do: r / 1
  defp pick_range(_ability), do: EncounterSpec.random_player_range()

  defp delay(ms, 0), do: max(ms, 0)
  defp delay(ms, jitter) when is_integer(jitter) and jitter > 0, do: max(ms - jitter + :rand.uniform(2 * jitter + 1) - 1, 0)
  defp delay(ms, _), do: max(ms, 0)

  def resolve_target(kind, ctx), do: resolve_target(kind, ctx, EncounterSpec.random_player_range())

  def resolve_target(:self, _ctx, _range), do: :self
  def resolve_target(:target, _ctx, _range), do: :target

  # (`range`: how far from the owner a player may stand to be picked)
  def resolve_target(:all_players, ctx, range) do
    case owner(ctx) do
      %{position: position} ->
        for p <- Context.on_foot(ctx, Context.players_in_range(ctx, position, range)), do: p.guid

      nil ->
        []
    end
  end

  # The most wounded live creature of its own faction within `range`, itself included (by health
  # share); itself when no one is hurt.
  def resolve_target(:wounded_ally, ctx, range) do
    case owner(ctx) do
      %{position: position, faction: faction} = me ->
        ctx
        |> Context.creatures_in_range(position, range)
        |> Enum.filter(&(&1.alive? and &1.faction == faction and &1.health_pct < 100))
        |> Enum.min_by(& &1.health_pct, fn -> me end)
        |> then(&if(&1.guid == me.guid, do: :self, else: &1.guid))

      _ ->
        :self
    end
  end

  def resolve_target(kind, ctx, range) when kind in [:random_player, :random_other, :nearest, :farthest] do
    case owner(ctx) do
      %{position: position} ->
        # (nobody on a taxi in flight, and nobody in the Void while someone else is there)
        players = Context.within_reach(ctx, Context.on_foot(ctx, Context.players_in_range(ctx, position, range)))
        tank = Context.tank(ctx)

        pick =
          case {kind, players} do
            {_, []} -> nil
            {:random_player, ps} -> Enum.random(ps)
            # Anyone but the tank, when there is someone else.
            {:random_other, ps} -> Enum.random(Enum.reject(ps, &(&1.guid == tank)) |> then(&if(&1 == [], do: ps, else: &1)))
            {:nearest, ps} -> Enum.min_by(ps, &Context.distance(&1.position, position))
            {:farthest, ps} -> Enum.max_by(ps, &Context.distance(&1.position, position))
          end

        if pick, do: pick.guid, else: :target

      nil ->
        :target
    end
  end
end
