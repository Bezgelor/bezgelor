defmodule BezgelorWorld.Script do
  @moduledoc """
  Zone scripting (master plan F3): modules that react to what happens in a
  zone instance and answer with actions. The design follows NexusForever's
  `NexusForever.Script` (script types per target, filters binding a script to
  an owner id or creature id, the same hooks), done the Elixir way:

    * a script is a module with `use BezgelorWorld.Script, <binding>`;
    * it runs **inside the zone process**, as pure callbacks: each hook gets its
      arguments and a `BezgelorWorld.Script.Context` (the script's own state,
      its owner, read-only queries on the zone) and returns actions
      (`BezgelorWorld.Script.Actions`), which the zone carries out;
    * timers are zone timers (`{:timer, name, ms}`), keyed per script instance
      and cancelled when it unloads;
    * a crash in a script is caught, logged (`[Script]`), counted and shown in the
      portal; it never takes the zone down. A script that keeps failing is
      disabled until the next reload;
    * every hook call emits `[:bezgelor, :script, :hook]` telemetry with its
      duration.

  ## Bindings (NF `ScriptFilterOwnerId` / `ScriptFilterCreatureId`)

      use BezgelorWorld.Script, map: 426                # a world (NF IMapScript)
      use BezgelorWorld.Script, map: 3460, kind: :instanced_map
      use BezgelorWorld.Script, creature: [26732]       # each creature of these Creature2 ids
      use BezgelorWorld.Script, creature: 17160, range: 30.0   # with enter/exit range checks
      use BezgelorWorld.Script, quest: 3480             # NF IQuestScript
      use BezgelorWorld.Script, spell: 38751            # NF ISpellScript
      use BezgelorWorld.Script, public_event: 169       # NF IPublicEventScript
      use BezgelorWorld.Script, player: :all            # NF IPlayerScript

  A creature script's range is a sphere about the unit's position, looked at every creature tick
  (250 ms). `range_height: h` puts the sphere's centre `h` m above the unit's position, for a unit
  whose model is drawn above its origin (a floating crystal). `sweep: true` also fires
  `on_enter_range` for a player whose movement between two position updates passed through the
  sphere (`BezgelorWorld.Zone.SpeedPads.crossed_sphere?/4`), so a player who flies through a small
  unit between two ticks still touches it; the player then leaves the range at the next tick.
  `challenges: [494]` keeps the range to the players who run one of these challenges, for units that
  mean nothing to anyone else: another player is in no such range and costs no distance check, and a
  player who starts the challenge while inside enters the range at the next tick.

  A script that does quest objectives itself names them: `objectives: [6583, 7525]` beside its
  binding. The general rules (`BezgelorWorld.Quest.ObjectiveRules`: a use, a talk or a kill of the
  step's unit, a walk into its marker) do not do those objectives
  (`Registry.owned_objective?/1`): the script's `{:advance_objective, ...}` does, and an optional one is
  also completed once the quest's required ones are done. For a step retail's server script ran in its
  own order (Show and Tell's illusions, return and epilogue).

  A script that turns a quest's foes itself, after a scene of theirs, names the creatures: `turns: [20_305, 20_306]`.
  `BezgelorWorld.Quest.Foes` then does not turn them as the kill step opens (`Registry.scripted_turn?/1`): the script's
  `{:turn_foes, ...}` does.

  Scripts are found at boot among the world app's modules
  (`BezgelorWorld.Script.Registry`); data-driven encounters come from the
  instance JSON (`BezgelorWorld.Script.Encounter`).

  ## Return values

  Every hook returns one of:

    * `:ok` or `nil` - nothing to do;
    * a list of actions - the state is unchanged;
    * `{actions, new_state}`.

  A player's guid can be another one when they come back to the zone (`BezgelorCore.EntityId`). The zone
  renames it in a script's state, timers and spawn tags (`BezgelorWorld.Zone.ReturningPlayer`); a function
  that closed over it keeps the old one, so a script must not hold a guid in a closure over an absence.

  ## Hooks

  All are optional; the zone calls only those a module defines. `ctx` is the
  last argument of each. Entities passed to hooks are plain maps
  (`%{guid, type, creature_id, name, position, level, faction}`).

  Every type: `on_load(ctx)` (the initial state comes from its return),
  `on_unload(ctx)`, `on_timer(name, data, ctx)`, `on_signal(name, data, ctx)`
  (from another script's `{:signal, ...}` or the portal's "trigger hook"),
  `update(elapsed_ms, ctx)` (each zone tick, 250 ms; prefer timers).

  Map (NF IMapScript, IInstancedMapScript, IContentMapScript, IContentPvpMapScript):
  `on_add_to_map(entity, ctx)` (players, and creatures spawned by scripts),
  `on_remove_from_map(entity, ctx)`, `on_enter_zone(player, world_zone_id, ctx)`
  (NF IWorldEntityScript.OnEnterZone), `on_wake(player, ctx)` (a dead player is alive again: what a script gave them
  while they were dead did not land; not in NF), `on_cinematic_end(player_guid, cinematic, ctx)` (the
  client reported the player's cinematic `cinematic` Ended; not in NF),
  `on_exit_portal(player_guid, creature_id, ctx)` (the player uses an exit portal of the instance; a script that
  answers with actions keeps them in and lets them out itself with `{:leave_instance, player}`, after a cinematic
  say; not in NF),
  `on_objective_teleport(player_guid, objective_id, ctx)` (the player did a quest step that moves them,
  `BezgelorWorld.ObjectiveTeleports`; a script that answers with actions keeps them here and sends them on itself
  with `{:objective_teleport, player, objective_id}`, after a cinematic say; not in NF), `on_unit_death(unit, killer_guid, ctx)`
  (for a creature that a hit killed, `unit.credited` are the players who take quest credit for it),
  `on_unit_yield(unit, attacker_guid, ctx)` (a hit made a creature spawned with `yields_at:` give up instead of dying;
  `unit.credited` are the players its kill would have given quest credit to),
  `on_unit_evade(creature, ctx)` (a creature lost its targets or was leashed and resets: a wipe),
  `on_public_event_finish(event_id, result, ctx)`, `on_public_event_objective(event_id,
  objective_id, status, count, ctx)` (an objective of any event of the zone became `:active`, progressed or
  became `:succeeded` / `:failed`: an adventure's director hears its sub-events), `on_public_event_vote(event_id,
  vote_id, winner, ctx)` (a vote ended; `winner` is the option index), `on_match_finish(ctx)`,
  `on_pvp_match_state(state, ctx)`, `on_pvp_match_finish(winner, reason, ctx)`,
  `on_creature_spell(caster, spell4_id, hit_guids, ctx)` (any creature's spell
  executed: dungeon challenges such as "nobody hit by Lightning Strike"),
  `on_creature_cast_completed(caster, spell4_id, hit_guids, ctx)` (any creature's cast ran to its end,
  not interrupted: a creature's own `on_cast_completed`, for the map).

  Creature (NF INonPlayerScript / IUnitScript / IGridEntityScript, and the hook
  points of NF's `CombatAI`): `on_add_to_map(ctx)` (spawned),
  `on_enter_combat(target_guid, ctx)`, `on_threat_add(guid, ctx)`,
  `on_threat_remove(guid, ctx)`, `on_damaged(attacker_guid, amount, ctx)`,
  `on_evade(ctx)` (it lost its targets or was leashed: a wipe or a reset
  starts), `on_reset(ctx)` (back home at full health), `on_death(killer_guid, ctx)`,
  `on_enter_range(player, ctx)` / `on_exit_range(player, ctx)` (with `range:`),
  `on_spell_hit(spell4_id, hit_guids, ctx)` (one of its spells executed, with
  the units it hit: every execution, so every pulse of a channel and every phase of
  a Multiphase spell, the first of which runs the moment the cast starts),
  `on_cast_completed(spell4_id, hit_guids, ctx)` (its cast ran to its end and nothing
  interrupted it: the single execution of a normal cast, the last pulse of a channel,
  the last phase of a Multiphase spell; `hit_guids` are the units that last execution
  hit), `on_interrupted(spell4_ids, ctx)` (its cast was interrupted through its
  interrupt armor), `on_ravel_signal(spell4_id, signals, ctx)` (an execution of one of its spells reached
  units with its RavelSignal rows: `signals` are `{unit_guid, signal}`; a row runs only in the phases it
  names, so this is the hook for "the phase that hurts", not the telegraph's). A mechanic that is "the cast
  bar ran out" (Power Surge, Rupture) belongs on `on_cast_completed` / `on_interrupted`, not on `on_spell_hit`.

  Player (NF IPlayerScript): `on_login(player, ctx)`, `on_logout(player, ctx)`,
  `on_enter_zone(player, world_zone_id, ctx)`, `on_death(player, killer_guid, ctx)`.

  Quest (NF IQuestScript): `on_quest_state_change(player, quest_id, new, old, ctx)`
  (QuestState numbers, nil when not in the log), `on_objective_update(player,
  quest_id, index, progress, ctx)`.

  Map and creature (an extension of NF): `on_activate(player, unit, kind, ctx)`
  when a player activates (`:activate` cast, `:plain`), interacts with
  (`:interact`) or has the scanbot scan (`:scan`) a creature unit (the unit's own
  scripts, and the map's for all but a scan). `on_interaction_failed(player, unit, spell4_id, ctx)`
  when the client answers that a player's ClientSideInteraction window on the unit failed (a missed
  timing or tap, its time limit: `BezgelorWorld.Zone.ClientSideInteractions`; the unit's own scripts):
  a minigame whose failure does something, Dump Diving's garbage piles.
  Map scripts may also define the quest hooks below: they hear every quest of
  the zone's players (the tutorials).

  Map and spell (an extension of NF): `on_interaction_answer(player_guid, spell4_id, answer, ctx)` when a player
  answered the window a castMethod 5 spell opened (`BezgelorWorld.Zone.ClientSideInteractions`): `:succeeded`
  (a yes), `:failed` (a no, or the window's time limit) or `:cancelled`. `on_cast` hears only a yes.

  Spell (NF ISpellScript, which has no hooks yet): `on_cast(caster_guid,
  spell4_id, target_guids, ctx)` when a player's cast of the spell executes. For a
  quest's zone ability (`BezgelorWorld.Quest.ZoneAbilities`) whose cast found its unit,
  `target_guids` is that unit, and the script uses it (`{:use_unit, ...}`) when its
  sequence says; otherwise they are the units the cast hit.
  `on_area_signal(caster_guid, spell4_id, signals, ctx)`: for a player's cast of a spell that has no telegraph, and whose
  RavelSignal rows are for the units of its AoE target constraints, a cone or a circle at the caster (`Spell.AoeTargets.signalled/4`). `signals` are
  `{unit_guid, signal}`, the units in the spell's order, those of the moment of the cast; they come after the row's
  delay, and not at all when the caster has died, left or changed their ride since.

  Public event (NF IPublicEventScript): `on_public_event_status(status, ctx)`,
  `on_public_event_phase(phase, ctx)`, `on_objective_status(objective_id,
  progress, ctx)`, `on_vote_finished(vote_id, winner, ctx)`,
  `on_match_state(state, ctx)`, `on_add_to_map(entity, ctx)`,
  `on_remove_from_map(entity, ctx)`.
  """

  alias BezgelorWorld.Script.Context

  @type action :: tuple()
  @type result :: :ok | nil | [action()] | {[action()], term()}
  @type entity :: map()

  @callback on_load(Context.t()) :: result()
  @callback on_unload(Context.t()) :: result()
  @callback on_timer(term(), term(), Context.t()) :: result()
  @callback on_signal(term(), term(), Context.t()) :: result()
  @callback update(non_neg_integer(), Context.t()) :: result()

  @callback on_add_to_map(entity(), Context.t()) :: result()
  @callback on_remove_from_map(entity(), Context.t()) :: result()
  @callback on_enter_zone(entity(), non_neg_integer(), Context.t()) :: result()
  @callback on_cinematic_end(non_neg_integer(), module(), Context.t()) :: result()
  @callback on_exit_portal(non_neg_integer(), non_neg_integer(), Context.t()) :: result()
  @callback on_objective_teleport(non_neg_integer(), non_neg_integer(), Context.t()) :: result()
  @callback on_unit_death(entity(), non_neg_integer() | nil, Context.t()) :: result()
  @callback on_unit_yield(entity(), non_neg_integer() | nil, Context.t()) :: result()
  @callback on_unit_evade(entity(), Context.t()) :: result()
  @callback on_public_event_finish(non_neg_integer(), term(), Context.t()) :: result()
  @callback on_public_event_objective(
              non_neg_integer(),
              non_neg_integer(),
              atom(),
              non_neg_integer(),
              Context.t()
            ) :: result()
  @callback on_public_event_vote(
              non_neg_integer(),
              non_neg_integer(),
              non_neg_integer(),
              Context.t()
            ) :: result()
  @callback on_match_finish(Context.t()) :: result()
  @callback on_pvp_match_state(term(), Context.t()) :: result()
  @callback on_pvp_match_finish(term(), term(), Context.t()) :: result()

  @callback on_add_to_map(Context.t()) :: result()
  @callback on_enter_combat(non_neg_integer(), Context.t()) :: result()
  @callback on_threat_add(non_neg_integer(), Context.t()) :: result()
  @callback on_threat_remove(non_neg_integer(), Context.t()) :: result()
  @callback on_damaged(non_neg_integer(), non_neg_integer(), Context.t()) :: result()
  @callback on_evade(Context.t()) :: result()
  @callback on_reset(Context.t()) :: result()
  @callback on_death(non_neg_integer() | nil, Context.t()) :: result()
  @callback on_enter_range(entity(), Context.t()) :: result()
  @callback on_exit_range(entity(), Context.t()) :: result()
  @callback on_spell_hit(non_neg_integer(), [non_neg_integer()], Context.t()) :: result()
  @callback on_cast_completed(non_neg_integer(), [non_neg_integer()], Context.t()) :: result()
  @callback on_ravel_signal(
              non_neg_integer(),
              [{non_neg_integer(), non_neg_integer()}],
              Context.t()
            ) ::
              result()
  @callback on_interrupted([non_neg_integer()], Context.t()) :: result()
  @callback on_creature_cast_completed(
              entity(),
              non_neg_integer(),
              [non_neg_integer()],
              Context.t()
            ) :: result()

  @callback on_creature_spell(entity(), non_neg_integer(), [non_neg_integer()], Context.t()) ::
              result()

  @callback on_wake(entity(), Context.t()) :: result()
  @callback on_login(entity(), Context.t()) :: result()
  @callback on_logout(entity(), Context.t()) :: result()
  @callback on_death(entity(), non_neg_integer() | nil, Context.t()) :: result()

  @callback on_quest_state_change(
              entity(),
              non_neg_integer(),
              integer() | nil,
              integer() | nil,
              Context.t()
            ) ::
              result()
  @callback on_objective_update(
              entity(),
              non_neg_integer(),
              non_neg_integer(),
              non_neg_integer(),
              Context.t()
            ) ::
              result()

  @callback on_cast(non_neg_integer(), non_neg_integer(), [non_neg_integer()], Context.t()) ::
              result()

  @callback on_area_signal(
              non_neg_integer(),
              non_neg_integer(),
              [{non_neg_integer(), non_neg_integer()}],
              Context.t()
            ) ::
              result()

  @callback on_interaction_answer(
              non_neg_integer(),
              non_neg_integer(),
              :succeeded | :failed | :cancelled,
              Context.t()
            ) :: result()

  @callback on_activate(entity(), entity(), :activate | :plain | :interact, Context.t()) ::
              result()

  @callback on_interaction_failed(entity(), entity(), non_neg_integer(), Context.t()) :: result()

  @callback on_public_event_status(term(), Context.t()) :: result()
  @callback on_public_event_phase(non_neg_integer(), Context.t()) :: result()
  @callback on_objective_status(non_neg_integer(), non_neg_integer(), Context.t()) :: result()
  @callback on_vote_finished(non_neg_integer(), non_neg_integer(), Context.t()) :: result()
  @callback on_match_state(term(), Context.t()) :: result()

  @optional_callbacks on_load: 1,
                      on_unload: 1,
                      on_timer: 3,
                      on_signal: 3,
                      update: 2,
                      on_add_to_map: 2,
                      on_remove_from_map: 2,
                      on_enter_zone: 3,
                      on_cinematic_end: 3,
                      on_exit_portal: 3,
                      on_objective_teleport: 3,
                      on_unit_death: 3,
                      on_unit_yield: 3,
                      on_unit_evade: 2,
                      on_public_event_finish: 3,
                      on_public_event_objective: 5,
                      on_public_event_vote: 4,
                      on_match_finish: 1,
                      on_pvp_match_state: 2,
                      on_pvp_match_finish: 3,
                      on_add_to_map: 1,
                      on_enter_combat: 2,
                      on_threat_add: 2,
                      on_threat_remove: 2,
                      on_damaged: 3,
                      on_evade: 1,
                      on_reset: 1,
                      on_death: 2,
                      on_enter_range: 2,
                      on_exit_range: 2,
                      on_spell_hit: 3,
                      on_cast_completed: 3,
                      on_interrupted: 2,
                      on_creature_spell: 4,
                      on_wake: 2,
                      on_creature_cast_completed: 4,
                      on_login: 2,
                      on_logout: 2,
                      on_death: 3,
                      on_quest_state_change: 5,
                      on_objective_update: 5,
                      on_cast: 4,
                      on_area_signal: 4,
                      on_activate: 4,
                      on_interaction_failed: 4,
                      on_ravel_signal: 3,
                      on_interaction_answer: 4,
                      on_public_event_status: 2,
                      on_public_event_phase: 2,
                      on_objective_status: 3,
                      on_vote_finished: 3,
                      on_match_state: 2

  @types [:map, :creature, :quest, :spell, :public_event, :player]

  @doc "Script types (binding keys)."
  def types, do: @types

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      @behaviour BezgelorWorld.Script
      import BezgelorWorld.Script.Context,
        only: [state: 1, owner: 1, args: 1, now: 1, players: 1, player: 2, quest_state: 3]

      @script_binding BezgelorWorld.Script.binding!(opts, __MODULE__)

      @doc false
      def __script__, do: @script_binding
    end
  end

  @doc false
  # The binding from `use` options:
  # %{type, ids, kind, range, range_height, sweep, challenges, name, objectives, turns}.
  def binding!(opts, module) do
    {type, ids} =
      case Enum.filter(opts, fn {k, _} -> k in @types end) do
        [{:player, _}] ->
          {:player, [:all]}

        [{type, ids}] ->
          {type, List.wrap(ids)}

        [] ->
          {nil, []}

        more ->
          raise ArgumentError, "#{inspect(module)}: one binding per script, got #{inspect(more)}"
      end

    %{
      type: type,
      ids: ids,
      kind: Keyword.get(opts, :kind, type),
      range: Keyword.get(opts, :range),
      range_height: Keyword.get(opts, :range_height, 0.0) / 1,
      sweep: Keyword.get(opts, :sweep, false) == true,
      challenges: opts |> Keyword.get(:challenges, []) |> List.wrap(),
      name: Keyword.get(opts, :name, module |> Module.split() |> List.last()),
      objectives: List.wrap(Keyword.get(opts, :objectives, [])),
      turns: List.wrap(Keyword.get(opts, :turns, []))
    }
  end
end
