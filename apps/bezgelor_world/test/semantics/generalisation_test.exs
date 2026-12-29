defmodule BezgelorWorld.Semantics.GeneralisationTest do
  @moduledoc """
  The semantic registry's generalisation test (docs/design/semantic-registry.md):
  can the implementation handle data rows it was never explicitly shown?

  Every QuestObjective row and every Prerequisite condition is run through our
  implementation, without a zone or a player:

    * a quest objective is *handled generically* when one of our generic routes
      could complete it: an event `BezgelorWorld.Quest.ObjectiveRules.matches?/3`
      accepts for `data` or a member of its TargetGroups, a map marker that
      exists, a reputation threshold, a public event (run, stood in or paired),
      the item / quest / zone / spell / schematic hooks with an existing target,
      a designed zone of an EnterArea (`Quest.DesignedAreas`), a QuestAdvanceObjective spell effect that names it (a quest id and the
      index of the objective in it), a purchase from a vendor of its TargetGroup
      (a VirtualCollect for the item that is the virtual item's twin), or the
      undriven-hidden rule;
    * a prerequisite condition is handled when
      `BezgelorWorld.Spell.Prerequisite.trace/2` evaluates it to true or false
      for a unit that carries every key the evaluator reads (not `:unhandled`);
    * a spell effect is handled when `BezgelorWorld.Spell.Caster.run_effect/6`
      does something with it (see `spell_effect_route/3`);
    * a public event objective is handled generically when the pure event engine
      (`BezgelorWorld.PublicEvent`, on the real template and definition of its
      event) progresses it from a game event or the clock using only the row's
      own data: a creature of its TargetGroup killed, activated or talked to, a
      depot used, members in its area, its timer running out, an event unit its
      definition spawns killed. An objective that only a content script names (a
      registered special case) is *scripted*; the rest is not handled.

  The counts are the registry's coverage (`apps/bezgelor_data/priv/semantics/coverage.json`).
  The test fails when the computed numbers differ from the committed file
  (regenerate with `SEMANTICS_WRITE=1 mix test test/semantics/generalisation_test.exs`,
  then `python3 -I tools/semantics/report.py`), and when a row of a type the
  registry calls established or probable raises.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.PublicEvents, as: EventData
  alias BezgelorData.Store
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{Info, Relations}
  alias BezgelorWorld.Spell.{AuraEffects, Caster, EffectCoverage, Prerequisite}

  @semantics Path.expand("../../../bezgelor_data/priv/semantics", __DIR__)
  @coverage Path.join(@semantics, "coverage.json")
  @sample 25

  # QuestObjectiveType values with a non-event route (see the moduledoc).

  setup_all do
    Relations.warm()
    :ok
  end

  defp registry(name), do: @semantics |> Path.join(name) |> File.read!() |> Jason.decode!()

  # -- quest objectives ----------------------------------------------------------

  defp objectives do
    # Through the quests that hold them (Info adds the reputation faction); rows
    # no quest holds are built the same way without it.
    by_quest =
      for quest <- Store.list(:quests), {:ok, info} <- [Info.get(quest.id)], o <- info.objectives, into: %{}, do: {o.id, o}

    for row <- Store.list(:quest_objectives) do
      Map.get_lazy(by_quest, row.id, fn ->
        %{
          id: row.id,
          type: Map.get(row, :type, 0),
          data: Map.get(row, :data, 0),
          count: Map.get(row, :count, 0),
          flags: Map.get(row, :flags, 0),
          target_group: Map.get(row, :targetGroupIdRewardPane, 0),
          locations:
            for(i <- 0..3, l = Map.get(row, :"worldLocationsIdIndicator0#{i}", 0), l != 0, do: l)
        }
      end)
    end
  end

  alias BezgelorWorld.Sweep.Semantics, as: Sem
  defp group_members, do: Sem.group_members()
  defp route(o, ctx), do: Sem.route(o, ctx)
  defp full_unit, do: Sem.full_unit()
  defp exists?(table, id), do: Sem.exists?(table, id)

  defp objective_coverage do
    ctx = %{
      members: group_members(),
      effects: Sem.advanced_by_spell_effects(),
      events: BezgelorWorld.PublicEvent.Definitions.all()
    }

    objectives()
    |> Enum.group_by(& &1.type)
    |> Map.new(fn {type, rows} ->
      results =
        for o <- rows do
          try do
            {o.id, route(o, ctx)}
          rescue
            e -> {o.id, {:error, Exception.message(e)}}
          end
        end

      {Integer.to_string(type), summarise(results)}
    end)
  end

  defp summarise(results) do
    errors = for {id, {:error, msg}} <- results, do: %{"id" => id, "error" => msg}
    unhandled = for({id, nil} <- results, do: id) |> Enum.sort()

    routes =
      results
      |> Enum.flat_map(fn
        {_id, r} when is_atom(r) and not is_nil(r) -> [Atom.to_string(r)]
        _ -> []
      end)
      |> Enum.frequencies()

    %{
      "rows" => length(results),
      "handled" => Enum.sum(Map.values(routes)),
      "routes" => routes,
      "unhandled_count" => length(unhandled),
      "unhandled_sample" => Enum.take(unhandled, @sample),
      "errors" => errors
    }
  end

  # -- prerequisites --------------------------------------------------------------

  defp prerequisite_coverage do
    unit = full_unit()

    Store.list(:prerequisites)
    |> Enum.flat_map(fn row ->
      # The trace follows table slot order but may replace a numeric type with an evaluator alias.
      types = for i <- 0..2, type = Map.get(row, :"prerequisiteTypeId#{i}", 0), type != 0, do: type

      try do
        case Prerequisite.trace(row.id, unit) do
          {:ok, _flags, conditions} ->
            Enum.zip_with(types, conditions, fn type, {_condition, result} ->
              {type, {row.id, if(result == :unhandled, do: nil, else: :evaluated)}}
            end)

          :error ->
            []
        end
      rescue
        e -> Enum.map(types, &{&1, {row.id, {:error, Exception.message(e)}}})
      end
    end)
    |> Enum.group_by(&type_id(elem(&1, 0)), &elem(&1, 1))
    |> Map.new(fn {type, results} -> {Integer.to_string(type), summarise(results)} end)
  end

  # `Prerequisite.trace/2` names a condition checked only for some prerequisites by an atom (IsCreature, 38,
  # for `@checked_is_creature`); its row counts under the type's number.
  defp type_id(:is_creature), do: 38
  defp type_id(type), do: type

  # -- spell effects --------------------------------------------------------------

  @caster_guid 1
  @hostile_faction 171

  defp spell_unit(guid, type, faction, extra \\ %{}) do
    Map.merge(
      full_unit(),
      %{
        guid: guid,
        type: type,
        entity_type: if(type == :player, do: 20, else: 0),
        position: {0.0, 0.0, 0.0},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: faction,
        level: 50,
        health: 20_000,
        max_health: 25_000,
        shield: 1_000,
        max_shield: 2_000,
        properties: %{35 => 2_000.0, 36 => 2_000.0},
        alive?: true,
        cc_states: [],
        spells: %{}
      }
    )
    |> Map.merge(extra)
  end

  # The caster (target flag 0x01), the primary target (0x02) and a unit in a
  # telegraph (0x04): a player casting at hostile creatures, then at friendly players; then a
  # creature casting at players, for the rows a creature's own spell runs on itself (DespawnUnit
  # on the caster: a mine that went off, "Despawn Self").
  defp scenarios(player_overrides \\ %{}) do
    player = spell_unit(@caster_guid, :player, 166, player_overrides)
    creature = spell_unit(@caster_guid, :creature, @hostile_faction)

    for {caster, primary, other} <- [
          {player, spell_unit(2, :creature, @hostile_faction), spell_unit(3, :creature, @hostile_faction)},
          {player, spell_unit(4, :player, 166, %{health: 10_000}), spell_unit(5, :player, 166, %{health: 10_000})},
          {creature, spell_unit(6, :player, 166, %{health: 10_000}), spell_unit(7, :player, 166, %{health: 10_000})}
        ] do
      {caster, [%{flags: 0x01, unit: caster, effects: []}, %{flags: 0x02, unit: primary, effects: []}, %{flags: 0x04, unit: other, effects: []}]}
    end
  end

  defp spell_effect_route(effect, scenarios, world) do
    spell4 =
      case Store.get(:spells, Map.get(effect, :spellId, 0)) do
        {:ok, s} -> s
        :error -> %{id: Map.get(effect, :spellId, 0), duration: 0}
      end

    routes =
      for {caster, targets} <- scenarios do
        # RapidTransport travels to the cast's TaxiNode (node 1 here). Every cast has an id, which the
        # message that sets off a delayed launch names (the XAS cannon's rows 108600 and 108601).
        {after_targets, actions, proxies} =
          Caster.run_effect(effect, spell4, caster, {targets, [], []}, world, %{taxi_node: 1, cast_id: 1})

        cond do
          actions != [] -> :action
          proxies != [] -> :proxy
          after_targets != targets -> :listed
          true -> nil
        end
      end

    Enum.find(routes, & &1) || timed(effect) ||
      if EffectCoverage.outcome(effect) != :unhandled and gated?(effect), do: :gated
  end

  # NpcExecutionDelay holds the creature casting it (CastMethod.stand_ms/1) rather than
  # running at execution: a row with a duration is the cast's timing.
  defp timed(%{effectType: 0x23} = effect), do: if((Map.get(effect, :durationTime) || 0) > 0, do: :timed)
  defp timed(_effect), do: nil

  # A caster, target, proxy or persistence prerequisite our synthetic units don't meet:
  # the route exists, the row's own gate stopped it.
  defp gated?(effect) do
    Map.get(effect, :prerequisiteIdCasterApply, 0) != 0 or Map.get(effect, :prerequisiteIdTargetApply, 0) != 0 or
      (Map.get(effect, :effectType) == 0x1A and Map.get(effect, :dataBits06, 0) != 0) or
      AuraEffects.force_remove_prerequisite(effect) != nil or
      handled_persistence_gate?(effect)
  end

  # These supported lasting effects check their caster persistence on application.
  defp handled_persistence_gate?(
         %{effectType: type, prerequisiteIdCasterPersistence: id} = effect
       )
       when type in [0x18, 0x49] and is_integer(id) and id > 0,
       do: AuraEffects.handles?(effect)

  defp handled_persistence_gate?(_effect), do: false

  test "cooldown coverage counts the instant change even when the aura is gated" do
    world = %{effect_id: fn -> 1 end}

    # A set-to duration can lengthen a timer, so it only changes running timers.
    assert {:ok, reset} = Store.get(:spell4_effects, 179_382)
    refute AuraEffects.handles?(reset)
    assert spell_effect_route(reset, scenarios(), world) == :action
    assert spell_effect_route(reset, scenarios(%{in_combat?: true}), world) == :action

    # Power Strike's reduction persists only above 250 Kinetic Energy.
    assert {:ok, reduction} = Store.get(:spell4_effects, 128_560)
    assert {:ok, spell} = Store.get(:spells, reduction.spellId)

    for energy <- [250, 251] do
      units = scenarios(%{vitals: %{6 => energy}})
      assert spell_effect_route(reduction, units, world) == :action
      [{caster, targets} | _] = units
      {_, actions, _} = Caster.run_effect(reduction, spell, caster, {targets, [], []}, world, %{})
      held? = Enum.any?(actions, &match?({:apply_aura, @caster_guid, %{effect_id: 128_560}}, &1))
      assert held? == (energy > 250)
    end
  end

  test "Kinetic Rage stack removal counts as handled when a synthetic caster fails its gate" do
    assert {:ok, effect} = Store.get(:spell4_effects, 217_947)
    assert spell_effect_route(effect, scenarios(), %{effect_id: fn -> 1 end}) == :gated
  end

  defp spell_effect_coverage do
    scenarios = scenarios()
    world = %{effect_id: fn -> 1 end, random: fn low, _high -> low end}

    Store.list(:spell4_effects)
    |> Enum.group_by(&Map.get(&1, :effectType, 0))
    |> Map.new(fn {type, rows} ->
      results =
        for e <- rows do
          try do
            {e.id, spell_effect_route(e, scenarios, world)}
          rescue
            ex -> {e.id, {:error, Exception.message(ex)}}
          end
        end

      static = Enum.count(rows, &(EffectCoverage.outcome(&1) != :unhandled))
      {Integer.to_string(type), Map.put(summarise(results), "static_handled", static)}
    end)
  end

  # -- public event objectives -----------------------------------------------------

  @event_now 10_000
  @unit_guid 0x1000_0001
  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 3}

  @kill_group_types [:kill_target_group, :kill_cluster_target_group]
  @unit_types [
    :kill_event_unit,
    :kill_event_objective_unit,
    :kill_cluster_event_unit,
    :kill_cluster_event_objective_unit,
    :exterminate,
    :defend_objective_unit
  ]
  @event_level_unit_types [:kill_event_unit, :kill_cluster_event_unit, :exterminate]
  @activate_types [:activate_target_group, :activate_target_group_checklist]
  @talk_types [:talk_to, :talk_to_checklist]
  @script_types [:script, :script_without_count, :script_without_max]

  # The definition files in the order a group is decided (Definitions loads them all).
  @definition_files [
    {"open_world", "public_event_definitions.json"},
    {"open_world", "public_event_open_world.json"},
    {"expedition", "public_event_expeditions.json"},
    {"dungeon", "public_event_dungeons.json"},
    {"battleground_arena", "public_event_pvp.json"}
  ]

  defp event_groups do
    for {group, file} <- @definition_files,
        {:ok, body} <- [File.read(Path.join(:code.priv_dir(:bezgelor_data), "data/" <> file))],
        %{"events" => events} <- [Jason.decode!(body)],
        %{"id" => id} <- events,
        reduce: %{} do
      acc -> Map.put_new(acc, id, group)
    end
  end

  # Objective ids a content script names: the special cases of the registry (the lint
  # in tools/semantics/report.py keeps the list complete).
  defp scripted_ids do
    for {_type, entry} <- registry("public_event_objectives.json")["values"],
        special <- entry["special_cases"],
        id <- special["ids"] || [],
        into: MapSet.new(),
        do: id
  end

  defp creature_ids do
    for creature <- Store.list(:creatures_full),
        id = Map.get(creature, :ID) || Map.get(creature, :id),
        into: MapSet.new(),
        do: id
  end

  defp credit_ids(event, objective_id, kind),
    do: event.definition |> Map.get(:credit, %{}) |> Map.get(objective_id, %{}) |> Map.get(kind, [])

  # Did the objective react (its count moved, or it left :active)?
  defp reacted?({event, _out}, id) do
    case event.objectives[id] do
      %{count: count, status: status} -> count > 0 or status != :active
      _ -> false
    end
  end

  defp killed?(event, creature, id) do
    event
    |> PublicEvent.unit_killed(@unit_guid, creature, Relations.target_groups(creature), @player.guid, @event_now)
    |> reacted?(id)
  end

  defp credited?(event, what, id),
    do: event |> PublicEvent.credit(@player.guid, what, @event_now) |> reacted?(id)

  # Creatures of the objective's TargetGroup, then the creatures its definition lists for `kind`.
  defp candidates(event, d, kind, ctx),
    do: Enum.uniq(Map.get(ctx.members, d.object_id, []) ++ credit_ids(event, d.id, kind))

  # The units the definition makes event units of, for this objective (or for the event).
  defp unit_sources(event, d) do
    definition = event.definition
    objective = d.id

    own = for %{objective: ^objective, creature_ids: ids} <- Map.get(definition, :units, []), id <- ids, do: {objective, id}

    spawned =
      for spec <- Map.get(Map.get(definition, :objective_spawns, %{}), objective, []), spec.creature_id, do: {objective, spec.creature_id}

    event_level =
      if d.type in @event_level_unit_types do
        for(%{objective: nil, creature_ids: ids} <- Map.get(definition, :units, []), id <- ids, do: {nil, id}) ++
          for spec <- Map.get(definition, :spawns, []), spec.creature_id, do: {nil, spec.creature_id}
      else
        []
      end

    own ++ spawned ++ event_level
  end

  defp stimulus(type, d, event, ctx) when type in @kill_group_types do
    if Enum.any?(candidates(event, d, :kill, ctx), &killed?(event, &1, d.id)), do: :kill_group
  end

  defp stimulus(type, d, event, _ctx) when type in @unit_types do
    reacts? = fn {objective, creature} ->
      {event, _} = PublicEvent.add_unit(event, @unit_guid, objective, %{creature_id: creature})
      killed?(event, creature, d.id)
    end

    if Enum.any?(unit_sources(event, d), reacts?), do: :event_unit
  end

  defp stimulus(type, d, event, ctx) when type in @activate_types do
    reacts? = &credited?(event, {:activate, &1, Relations.target_groups(&1)}, d.id)
    if Enum.any?(candidates(event, d, :activate, ctx), reacts?), do: :activate
  end

  defp stimulus(type, d, event, ctx) when type in @talk_types do
    named = Enum.filter([d.object_id], &MapSet.member?(ctx.creatures, &1))
    reacts? = &credited?(event, {:interact, &1, Relations.target_groups(&1)}, d.id)
    if Enum.any?(Enum.uniq(named ++ candidates(event, d, :interact, ctx)), reacts?), do: :interact
  end

  # CollectItem (2): a creature of the objective's TargetGroup looted (the group is `objectId`).
  defp stimulus(:collect_item, d, event, ctx) do
    reacts? = fn creature ->
      credited?(event, {:loot, 0, creature, Relations.target_groups(creature), 1}, d.id)
    end

    if Enum.any?(
         Enum.uniq(Map.get(ctx.members, d.object_id, []) ++ credit_ids(event, d.id, :collect)),
         reacts?
       ),
       do: :loot
  end

  # VirtualCollect (22): a unit yields the objective's virtual item, and picking it up counts.
  defp stimulus(:virtual_collect, d, event, ctx) do
    react =
      fn creature ->
        yields = PublicEvent.virtual_yields(event, creature, Relations.target_groups(creature))
        Enum.any?(yields, &credited?(event, {:virtual_item, &1, 1}, d.id))
      end

    candidates =
      Enum.uniq(
        Map.get(ctx.members, d.target_group, []) ++
          credit_ids(event, d.id, :kill) ++ PublicEvent.virtual_source_units(d)
      )

    if Enum.any?(candidates, react), do: :virtual_item
  end

  # VirtualItemDeposit (28): a unit yields the depot's item, the player picks it up and deposits it.
  defp stimulus(:virtual_item_deposit, d, event, ctx) do
    react =
      fn creature ->
        for item <- PublicEvent.virtual_yields(event, creature, Relations.target_groups(creature)),
            reduce: false do
          acc ->
            {held, _} =
              PublicEvent.credit(event, @player.guid, {:virtual_item, item, 1}, @event_now)

            acc or credited?(held, {:virtual_deposit, d.object_id}, d.id)
        end
      end

    candidates =
      Enum.uniq(
        Map.get(ctx.members, d.target_group, []) ++
          credit_ids(event, d.id, :kill) ++ PublicEvent.virtual_source_units(d)
      )

    if Enum.any?(candidates, react), do: :virtual_deposit
  end

  defp stimulus(:interact_depot, d, event, ctx) do
    depot_creature = Map.get(ctx.depots, d.object_id)

    if depot_creature && MapSet.member?(ctx.creatures, depot_creature) and credited?(event, {:depot, d.object_id}, d.id),
      do: :depot
  end

  # The objective's area: the client row's WorldLocation2, else the definition's `locations` (an area
  # the client table leaves out, PublicEvent.new/3 puts it on the objective).
  defp area(d, event), do: event.objectives[d.id].def.location

  # Members in the objective's WorldLocation2 area (Zone.PublicEvents.presence/2 needs the row).
  defp stimulus(:participants_in_trigger_volume, d, event, _ctx) do
    if exists?(:world_locations, area(d, event)) do
      {event, _} = PublicEvent.join(event, @player, 0)
      if event |> PublicEvent.tick(1_000, %{d.id => max(d.count, 1)}) |> reacted?(d.id), do: :presence
    end
  end

  defp stimulus(:timed_win, %{failure_ms: ms} = d, event, _ctx) when ms > 0 do
    {event, _} = PublicEvent.tick(event, ms + 1, %{})
    if event.objectives[d.id].status == :succeeded, do: :timer
  end

  # The rookie challenge (`PublicEvent.rookie_objective?/1`): a member who never finished the
  # event with one who has, and the event succeeds.
  defp stimulus(type, d, event, _ctx) when type in @script_types do
    if PublicEvent.rookie_objective?(d) do
      {event, _} = PublicEvent.join(event, Map.put(@player, :rookie, false), 0)
      {event, _} = PublicEvent.join(event, %{@player | guid: @player.guid + 1, character_id: 2} |> Map.put(:rookie, true), 0)
      {event, _} = PublicEvent.finish(event, :success, 1_000)
      if event.objectives[d.id].status == :succeeded, do: :rookie
    else
      script_enter(d, event)
    end
  end

  # A Turnstile ("Get to the Meatlocker"): a definition completes it by standing in its area too.
  defp stimulus(:turnstile, d, event, _ctx), do: script_enter(d, event)

  defp stimulus(_type, _d, _event, _ctx), do: nil

  # A script objective, or a Turnstile, a definition completes by standing in its area
  # (`enter`: PublicEvent.tick/3 reads it whatever the type).
  defp script_enter(d, event) do
    if d.id in Map.get(event.definition, :enter, []) and exists?(:world_locations, area(d, event)) do
      {event, _} = PublicEvent.join(event, @player, 0)
      {event, _} = PublicEvent.tick(event, 1_000, %{d.id => 1})
      if event.objectives[d.id].status == :succeeded, do: :enter
    end
  end

  # The route a generic rule moves the objective by, nil when none does, and :no_event when the
  # row's event is not in the client table (the row cannot run). The objective is tried on its
  # own (one objective in the template), so a sibling's timer or failure cannot end the event first.
  defp event_objective_route(row, ctx) do
    case EventData.template(row.publicEventId) do
      nil ->
        :no_event

      template ->
        definition = Map.get(ctx.defs, template.id, %{id: template.id})
        d = Enum.find(template.objectives, &(&1.id == row.id))
        {event, _} = PublicEvent.new(%{template | objectives: [d]}, definition, 0)
        {event, _} = PublicEvent.activate(event, row.id, 0)
        stimulus(d.type, d, event, ctx)
    end
  end

  defp summarise_events(results, scripted) do
    handled = for {id, route} <- results, is_atom(route), route not in [nil, :no_event], do: {id, route}
    errors = for {id, {:error, msg}} <- results, do: %{"id" => id, "error" => msg}
    scripted_only = for {id, nil} <- results, MapSet.member?(scripted, id), do: id
    unhandled = for({id, nil} <- results, not MapSet.member?(scripted, id), do: id) |> Enum.sort()

    %{
      "rows" => length(results),
      "handled" => length(handled),
      "routes" => handled |> Enum.map(&Atom.to_string(elem(&1, 1))) |> Enum.frequencies(),
      "scripted" => length(scripted_only),
      "also_scripted" => Enum.count(handled, fn {id, _} -> MapSet.member?(scripted, id) end),
      "no_event" => Enum.count(results, &match?({_, :no_event}, &1)),
      "unhandled_count" => length(unhandled),
      "unhandled_sample" => Enum.take(unhandled, @sample),
      "errors" => errors
    }
  end

  defp public_event_coverage do
    ctx = %{
      members: group_members(),
      creatures: creature_ids(),
      defs: Definitions.all(),
      depots: Map.new(Store.list(:public_event_depots), &{&1.id, &1.creature2Id})
    }

    scripted = scripted_ids()
    groups = event_groups()

    results =
      for row <- Store.list(:public_event_objectives) do
        route =
          try do
            event_objective_route(row, ctx)
          rescue
            e -> {:error, Exception.message(e)}
          end

        group = if EventData.template(row.publicEventId) == nil, do: "no_event_row", else: Map.get(groups, row.publicEventId, "no_definition")
        {row.id, Map.get(row, :publicEventObjectiveTypeEnum, 0), group, row.publicEventId, route}
      end

    by_type =
      results
      |> Enum.group_by(&elem(&1, 1), fn {id, _type, _group, _event, route} -> {id, route} end)
      |> Map.new(fn {type, rs} -> {Integer.to_string(type), summarise_events(rs, scripted)} end)

    by_group =
      results
      |> Enum.group_by(&elem(&1, 2))
      |> Map.new(fn {group, rs} ->
        s = summarise_events(Enum.map(rs, fn {id, _type, _group, _event, route} -> {id, route} end), scripted)

        {group,
         %{
           "events" => rs |> Enum.map(&elem(&1, 3)) |> Enum.uniq() |> length(),
           "rows" => s["rows"],
           "handled" => s["handled"],
           "scripted" => s["scripted"],
           "no_event" => s["no_event"],
           "unhandled" => s["unhandled_count"]
         }}
      end)

    {by_type, by_group}
  end

  # -- the test -------------------------------------------------------------------------

  defp ordered(%{} = map),
    do: map |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(fn {k, v} -> {k, ordered(v)} end) |> Jason.OrderedObject.new()

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(other), do: other

  defp coverage_entries(coverage) do
    for {section, types} <- coverage, is_map(types), {type, entry} <- types, into: %{},
        do: {"#{section}[#{type}]", entry}
  end

  # Different client exports can change the input counts even with identical handlers.
  defp coverage_changes(committed, generated) do
    old = coverage_entries(committed)
    new = coverage_entries(generated)

    Map.keys(Map.merge(old, new))
    |> Enum.filter(&(old[&1] != new[&1]))
    |> Enum.sort()
    |> Enum.take(10)
    |> Enum.map_join(", ", fn key ->
      if old[key]["rows"] == new[key]["rows"],
        do: key,
        else: "#{key} rows #{inspect(old[key]["rows"])} -> #{inspect(new[key]["rows"])}"
    end)
  end

  test "every data row runs through our implementation; coverage.json is current" do
    {event_objectives, event_groups} = public_event_coverage()

    computed = %{
      "_comment" =>
        "Generated by apps/bezgelor_world/test/semantics/generalisation_test.exs (SEMANTICS_WRITE=1); read by tools/semantics/report.py. Do not edit.",
      "quest_objectives" => objective_coverage(),
      "prerequisites" => prerequisite_coverage(),
      "spell_effects" => spell_effect_coverage(),
      "public_event_objectives" => event_objectives,
      "public_event_objective_groups" => event_groups
    }

    # No row of a type the registry calls established or probable may raise.
    for {subsystem, file} <- [
          {"quest_objectives", "quest_objectives.json"},
          {"prerequisites", "prerequisites.json"},
          {"spell_effects", "spell_effects.json"},
          {"public_event_objectives", "public_event_objectives.json"}
        ],
        {type, entry} <- registry(file)["values"],
        entry["status"] in ["established", "probable"],
        cov = get_in(computed, [subsystem, type]) do
      assert cov["errors"] == [], "#{subsystem} type #{type}: rows raise: #{inspect(Enum.take(cov["errors"], 3))}"
    end

    json = Jason.encode!(ordered(computed), pretty: true) <> "\n"

    if System.get_env("SEMANTICS_WRITE") == "1" do
      File.write!(@coverage, json)
    else
      committed = if File.exists?(@coverage), do: Jason.decode!(File.read!(@coverage)), else: %{}

      generated = Jason.decode!(json)

      assert committed == generated,
             "apps/bezgelor_data/priv/semantics/coverage.json is stale. " <>
               "First differences (committed -> generated): #{coverage_changes(committed, generated)}. " <>
               "Check the client export before regenerating. Run " <>
               "`SEMANTICS_WRITE=1 mix test test/semantics/generalisation_test.exs` in apps/bezgelor_world, " <>
               "then `python3 -I tools/semantics/report.py`"
    end
  end
end
