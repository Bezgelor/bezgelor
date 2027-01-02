defmodule BezgelorWorld.Sweep.Semantics do
  @moduledoc """
  The semantic registry's routing of quest objectives and its full prerequisite unit, shared by the
  generalisation test (which counts them) and the coverage sweep (which names the quests they block).
  `route/2` answers: is there a generic route by which a player action could complete this objective?
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}

  @collect [4, 38]
  @complete_quest 24
  @enter_zone 17
  @spell_success [11, 13, 35, 36]
  @craft_schematic 33
  @learn_tradeskill 37
  @complete_event 25
  @effect_quest_advance_objective 0x2A

  @doc "The context `route/2` needs: group members, QuestAdvanceObjective-named objectives, event definitions."
  def context do
    %{
      members: group_members(),
      effects: advanced_by_spell_effects(),
      events: BezgelorWorld.PublicEvent.Definitions.all()
    }
  end

  def group_members do
    for creature <- Store.list(:creatures_full),
        id = Map.get(creature, :ID) || Map.get(creature, :id),
        group <- Relations.target_groups(id),
        reduce: %{} do
      acc -> Map.update(acc, group, [id], &[id | &1])
    end
  end

  # QuestAdvanceObjective: dataBits00 the Quest2, dataBits01 the objective's index in it.
  def advanced_by_spell_effects do
    for e <- Store.list(:spell4_effects),
        Map.get(e, :effectType) == @effect_quest_advance_objective,
        quest_id = Map.get(e, :dataBits00, 0),
        quest_id != 0,
        {:ok, info} <- [Info.get(quest_id)],
        %{id: id} <- [Enum.at(info.objectives, Map.get(e, :dataBits01, 0))],
        into: MapSet.new(),
        do: id
  end

  # A vendor of the objective's TargetGroup sells the item that is the virtual item's twin.
  defp purchasable?(%{type: 32, target_group: tg} = o, ctx) when tg != 0 do
    Enum.any?(Map.get(ctx.members, tg, []), fn creature_id ->
      case vendor_stock(creature_id) do
        {:ok, %{items: items}} ->
          groups = Relations.target_groups(creature_id)
          Enum.any?(items, &ObjectiveRules.purchase_matches?(o, &1.item_id, groups))

        _ ->
          false
      end
    end)
  end

  defp purchasable?(o, _ctx) do
    with {creature_id, item_id} <- ObjectiveRules.scripted_purchase(o),
         {:ok, %{items: items}} <- vendor_stock(creature_id) do
      Enum.any?(items, &(&1.item_id == item_id))
    else
      _ -> false
    end
  end

  defp vendor_stock(creature_id) do
    with :error <- Store.get_entity_vendor(creature_id),
         do: BezgelorWorld.Vendor.stock(creature_id)
  end

  def exists?(table, id), do: id != 0 and match?({:ok, _}, Store.get(table, id))

  def route(o, ctx) do
    cond do
      Info.undriven?(o) ->
        :undriven

      # Designed stand-ins (docs/design/quest-objective-coverage.md): a `follow_up` step completes with the
      # one before it; a `store` objective when its item is taken from the account inventory.
      ObjectiveRules.follow_up_stand_in?(o) or ObjectiveRules.hidden_follow_up?(o) ->
        :follows_previous

      ObjectiveRules.store_stand_in?(o) ->
        :redeem

      # A holdout does its step itself, also where a spell names it: the "holdout victory" spells (41289, 41905) are cast
      # by nobody.
      BezgelorData.QuestHoldouts.about(o.id) != nil ->
        :quest_script

      MapSet.member?(ctx.effects, o.id) ->
        :spell_effect

      ObjectiveRules.reputation_objective?(o) ->
        :reputation

      # An escort or a watch: its unit walks a route and the objective is done when it arrives
      # (BezgelorWorld.Escorts; nothing else counts it).
      match?({:ok, _}, BezgelorWorld.Escorts.route(o.id)) ->
        :escort

      # A ride: done when its quest vehicle's route sets the rider down.
      (vehicle = BezgelorWorld.Escorts.ride_vehicle(o.id)) &&
          match?({:ok, _}, Store.get_vehicle_route(vehicle)) ->
        :ride

      projection?(o) ->
        :quest_script

      BezgelorWorld.Scripts.OpeningDoors.scripted_objective?(o.id) ->
        :quest_script

      # A step its script names as its own (`use BezgelorWorld.Script, objectives: [...]`): the rules below do not do it.
      BezgelorWorld.Script.Registry.owned_objective?(o.id) ->
        :quest_script

      o.type == @complete_event and BezgelorWorld.Scripts.HostileNegotiations.handles?(o.id) ->
        :quest_script

      o.type == @complete_event and BezgelorWorld.Scripts.StrangeIdol.handles?(o.id) ->
        :quest_script

      o.type == @complete_event and BezgelorWorld.Scripts.BuzzbingOnslaught.handles?(o.id) ->
        :quest_script

      o.type == @complete_event and BezgelorWorld.Scripts.HoldTheLine.handles?(o.id) ->
        :quest_script

      o.type == @complete_event and
          (Map.has_key?(ctx.events, o.data) or ObjectiveRules.event_stand_in?(o) or
             ObjectiveRules.paired_event?(o)) ->
        :public_event

      # A virtual item its unit throws out as loot: picking it up is the step (Zone.Loot.virtual_dropped/4).
      ObjectiveRules.looted?(o) and Enum.any?(ObjectiveRules.anim_stand_ins(), fn {_, ids} -> o.id in ids end) ->
        :loot

      ObjectiveRules.location_objective?(o) and
          Enum.any?(o.locations, &exists?(:world_locations, &1)) ->
        :location

      # "Equip the $(item=12631)": done when the item its text names is equipped (ObjectiveRules.equip_item/1).
      (item = ObjectiveRules.equip_item(o)) && exists?(:items, item) ->
        :equip

      o.type == 22 and Enum.any?(Map.get(o, :zones, []), &exists?(:zones, &1)) ->
        :zone_area

      purchasable?(o, ctx) ->
        :purchase

      o.type in @collect or Map.has_key?(o, :set_items) ->
        if Enum.any?(Info.collect_items(o), &exists?(:items, &1)), do: :item

      o.type == @complete_quest ->
        if exists?(:quests, o.data), do: :quest

      o.type == @enter_zone ->
        if exists?(:zones, o.data), do: :zone

      o.type in @spell_success ->
        if exists?(:spells, o.data), do: :spell

      # A quest ability the zone calls for (BezgelorWorld.Quest.ZoneAbilities): its cast uses
      # the objective's nearest unit.
      exists?(:spells, BezgelorWorld.Quest.ZoneAbilities.spell_for(o.id) || 0) ->
        :quest_ability

      o.type == @craft_schematic ->
        if BezgelorData.Tradeskills.schematic(o.data), do: :craft

      o.type == @learn_tradeskill ->
        :learn

      # "Jump on the Airshroom": done by the launch of a pad (`BezgelorWorld.Zone.SpeedPads`).
      ObjectiveRules.launch_step?(o, o.data) ->
        :launch

      true ->
        event_route(o, ctx) || script_route(o)
    end
  end

  # A step a map script does itself (`BezgelorWorld.Script`, its option `objectives:`): "Remain in the circle until the
  # ritual is complete" (8994, `BezgelorWorld.Scripts.CalmwaterRitual`).
  defp script_route(o),
    do: if(BezgelorWorld.Script.Registry.owned_objective?(o.id), do: :quest_script)

  # The probe's bar activates a soldier through the script even if the soldier has no interaction prompt.
  # The normal activation rule still awards credit, so this is not a script-owned objective.
  defp projection?(o) do
    with soldier when is_integer(soldier) <- BezgelorWorld.Scripts.DominionReserves.projection_target(o),
         vehicle when is_integer(vehicle) <- BezgelorWorld.Quest.RemoteProbes.for_quest(o.quest_id),
         true <- ObjectiveRules.matches?(o, {:activate, soldier}, Relations.target_groups(soldier)) do
      Enum.any?(BezgelorWorld.Zone.Mounts.bar_spells(%{creature_id: vehicle}), fn spell ->
        List.keymember?(BezgelorWorld.Script.Registry.lookup(:spell, spell), BezgelorWorld.Scripts.DominionReserves, 0)
      end)
    else
      _ -> false
    end
  end

  defp event_route(o, ctx) do
    # A kill objective (8, 16) may name a FactionIdGroup: the creatures of its factions
    # (Relations.faction_group_creatures/1; "Unfortunate Force" 6577, group 3513, the Stormseeker Pell).
    faction_members =
      if o.type in [8, 16], do: Relations.faction_group_creatures(o.data), else: []

    candidates =
      ([o.data] ++
         Map.get(ctx.members, o.data, []) ++
         Map.get(ctx.members, Map.get(o, :target_group, 0), []) ++
         ObjectiveRules.virtual_collect_text_units(o) ++
         (o |> ObjectiveRules.virtual_collect_reference() |> Map.values() |> Enum.concat()) ++
         faction_members ++
         BezgelorWorld.Quest.KillClusters.units(o) ++
         ObjectiveRules.event_use_units(o) ++
         ObjectiveRules.designed_use_units(o.id) ++
         List.wrap(ObjectiveRules.ride_steps()[o.id]))
      |> Enum.reject(&(&1 == 0))
      |> Enum.uniq()

    if Enum.any?(candidates, fn c ->
         groups = Relations.target_groups(c)

         Enum.any?(
           [:kill, :activate, :interact],
           &(possible?(&1, c) and ObjectiveRules.matches?(o, {&1, c}, groups))
         )
       end),
       do: :event
  end

  # Whether a player can cause the event on the creature. An inert unit (no activate spell, no
  # activation prompt, not a datacube or a vehicle to board, no auto attack:
  # `ObjectiveRules.inert_scenery?/1`) has nothing to press or
  # cast at, so it is activated only by passing through it, when an objective says so
  # (`ObjectiveRules.pass_through_unit?/1`) or its pad record does (`activates`,
  # `BezgelorWorld.Zone.SpeedPads`), or, a harvest node (Creature2 CreationTypeEnum 5), by
  # gathering it (`BezgelorWorld.Zone.Harvest`). Before bez-ie6 the zone credited every inert unit
  # a player came near, and this counted all of them.
  @harvest_node 5

  defp possible?(:activate, c) do
    not ObjectiveRules.inert_scenery?(c) or ObjectiveRules.pass_through_unit?(c) or
      ObjectiveRules.touch_collectable?(c) or ObjectiveRules.press_collectable?(c) or
      match?(%{activates: true}, BezgelorWorld.Zone.SpeedPads.record(c)) or
      match?({:ok, %{CreationTypeEnum: @harvest_node}}, Store.get_creature_full(c))
  end

  defp possible?(_kind, _c), do: true

  # A unit with every key the evaluator reads.
  def full_unit do
    %{
      type: :player,
      level: 20,
      race: 1,
      class: 1,
      faction: 167,
      path: 0,
      world_id: 426,
      world_zone_id: 1,
      items: MapSet.new(),
      random_roll: 1,
      quests: QuestLog.new(),
      achievements: [],
      titles: [],
      abilities: [],
      action_set: [],
      auras: [],
      amps: [],
      health: 5_000,
      max_health: 10_000,
      properties: %{},
      vitals: %{},
      tradeskills: %{},
      in_combat?: false,
      stealthed?: false,
      creature_difficulty: nil,
      public_events: MapSet.new(),
      public_event_objectives: %{},
      item: %{family_id: 0, category_id: 0, type_id: 0, power_level: 0},
      challenges_activated: MapSet.new(),
      challenges_unlocked: MapSet.new(),
      pet_flairs: [],
      reputation: %{},
      unlocked_amp_ids: [],
      known_dye_ramps: MapSet.new(),
      costume_unlocks: [],
      path_level: 1,
      path_missions: %{},
      path_episode: 0,
      path_completed: MapSet.new(),
      path_faction: nil,
      sex: 0,
      position: {0.0, 0.0, 0.0},
      equipped_items: MapSet.new(),
      item_counts: %{},
      challenges_on_cooldown: MapSet.new(),
      achievement_data: %{},
      public_event_objective_counts: %{},
      creature_near?: fn _id, _position, _range -> false end
    }
  end
end
