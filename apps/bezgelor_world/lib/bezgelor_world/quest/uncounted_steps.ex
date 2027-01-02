defmodule BezgelorWorld.Quest.UncountedSteps do
  @moduledoc """
  Quests with a required step that nothing counts: a new one is not handed out (`Quest.QuestLog.accept/3` answers
  `:step_not_counted`), since it would sit in the quest log without an end. A quest already in the log is left alone
  and can be abandoned.

  A step is one of these when its row names nothing the server could count (`ObjectiveRules.names_nothing?/1`: an
  ActivateEntity with no unit, group or place, or an EnterArea with no place) and none of the rules that count a
  step without a place does it (`counted?/1`). Order of Snowflakes 8607 is one: "Collect samples from the
  microscopes" (15367) names no unit, and no place on the map.

  In a content quest (Quest2 type 7: "Expedition: Prime ...", "World Story: ...") the unit such a row names is no
  help either: all of them name Stormtalon 33406 or Axiom 32326, whatever the content is, so there the row names
  nothing too, and only a rule for the content's end counts it. The World Stories (10576 to 10579) have none.

  There is no list of quests. The answer comes from the rules that count the steps, so a quest is offered again as
  soon as one of them does its step: a designed place or unit, a `Quest.ContentSteps` entry, a script that owns the
  step (`objectives:`, `BezgelorWorld.Script`). A script that credits a step of this kind must own it.

  ## Worlds that hold only what we placed

  In Arcterra (world 3335) nothing is captured, so our own data says what stands: `DesignedSpawns` and the units its
  public events spawn. (The world boss script brings one quest unit more, Tower-Engineer Renhakul 70445, who is not asked
  for: his quest, Tundra Tyrants 10059 and 10060, has another of its bosses from an event.) A quest that takes the player
  there is not handed out either while a required step names units and too few of them stand, or while nobody who takes
  the quest stands (`unplaced/2`). "The Secret of Shiverskull Tower" (10433, 10440) is one: the console 72286 and its
  receivers stand nowhere. Such a quest comes back by itself, too, once its units have a place.

  The Techno-Core (world 1982) is such a world too, and nothing stands in it yet: "Breaching the Core" (8356) and "With
  Great Power" (8357) of Western Grimvault are handed in there. "Rotten to the Core" (8355) is not, and stays offered.

  "Journey into OMNICore-1" (9716, 9729) has its steps in Western Grimvault, but the people it names, Belle Walker 67337
  and Axis Pheydra 67338, stand in no world. (Those who take it, 62807 and 62809, do not either, but it is handed in over
  the datachron.) For these two quests what stands is asked of all worlds (`@asked_of_all_worlds`), and they come back
  once their people have a place.

  Not asked for any other world or quest: elsewhere a script, a spell or an instance's document may bring the units, and a missing
  unit is a fault to repair. `Quest.UnservedDailies` lists the rotating dailies whose units or receivers do not stand.
  Designed (docs/design/designed-values.md, Quests).
  """

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Challenge.QuestCredit
  alias BezgelorWorld.{DesignedSpawns, Escorts, Script, Tutorial}
  alias BezgelorWorld.PublicEvent.Definitions

  alias BezgelorWorld.Quest.{
    Abilities,
    ContentSteps,
    Info,
    ObjectiveRules,
    PrimalLifeEnergy,
    Relations,
    ZoneAbilities
  }

  alias BezgelorWorld.Scripts.OpeningDoors

  @doc "Can the quest be handed out: can each step it requires be done, as far as this module asks?"
  @spec offered?(Info.t()) :: boolean()
  def offered?(%Info{} = info), do: uncounted(info) == [] and unplaced(info) == []

  @doc "`offered?/1` by quest id; a quest the game does not know is not this module's to refuse."
  @spec offerable?(non_neg_integer()) :: boolean()
  def offerable?(quest_id) do
    case Info.get(quest_id) do
      {:ok, info} -> offered?(info)
      _ -> true
    end
  end

  @doc "The quest's required steps that nothing counts."
  @spec uncounted(Info.t()) :: [map()]
  def uncounted(%Info{objectives: objectives} = info) do
    for {o, index} <- Enum.with_index(objectives),
        ObjectiveRules.names_nothing?(o) or placeholder_unit?(info, o),
        not Info.optional?(o),
        not Info.undriven?(o),
        not Abilities.advances?(info.id, index),
        not counted?(o),
        do: o
  end

  @activate_entity 5
  @content_quest 7

  defp placeholder_unit?(info, %{type: @activate_entity} = o) do
    Info.field(info, :type) == @content_quest and Map.get(o, :target_group, 0) in [0, nil] and
      Map.get(o, :locations, []) == []
  end

  defp placeholder_unit?(_info, _objective), do: false

  @doc "Does a rule count this step though its row names nothing to count?"
  @spec counted?(map()) :: boolean()
  def counted?(%{id: id} = o) do
    Script.Registry.owned_objective?(id) or
      ObjectiveRules.follows_previous?(o) or
      ObjectiveRules.store_stand_in?(o) or
      ObjectiveRules.equip_item(o) != nil or
      ObjectiveRules.scripted_purchase(o) != nil or
      ObjectiveRules.emote_objective?(o) or
      ObjectiveRules.anim_tied?(o) or
      ObjectiveRules.designed_credit_objective?(id) or
      Map.has_key?(ObjectiveRules.event_success_objectives(), id) or
      Map.has_key?(ObjectiveRules.prime_event_success_objectives(), id) or
      ContentSteps.step?(id) or
      QuestCredit.step?(id) or
      Abilities.spell_advanced?(id) or
      ZoneAbilities.spell_for(id) != nil or
      PrimalLifeEnergy.objective?(id) or
      Escorts.on_arrival?(id) or
      Tutorial.unit_objective?(id) or
      OpeningDoors.scripted_objective?(id)
  end

  # Arcterra and the Techno-Core. The Halon Ring (1068) is as empty, but no player can get there.
  @placed_worlds [3335, 1982]

  # Journey into OMNICore-1 (Exile, Dominion): the people it names stand in no world.
  @asked_of_all_worlds [9716, 9729]

  @doc """
  What a quest of a world that holds only what we placed is waiting for: its required steps whose units do not stand
  there, and `:receiver` when nobody who takes it does. For the quests of `@asked_of_all_worlds` the same of every world.
  Empty for any other quest.

  `standing` says how many of each creature stand in a world, or in `:all` of them.
  """
  @spec unplaced(Info.t(), (non_neg_integer() | :all -> %{non_neg_integer() => pos_integer()})) ::
          [map() | :receiver]
  def unplaced(%Info{objectives: objectives} = info, standing \\ &standing/1) do
    receiver_world = world_of(Info.field(info, :WorldLocation2IdReceiver))
    worlds = [receiver_world | Enum.map(objectives, &step_world/1)]

    if info.id in @asked_of_all_worlds do
      missing(info, objectives, true, standing.(:all))
    else
      case Enum.find(@placed_worlds, &(&1 in worlds)) do
        nil ->
          []

        world ->
          there = Enum.filter(objectives, &(step_world(&1) in [nil, world]))
          missing(info, there, receiver_world == world, standing.(world))
      end
    end
  end

  defp missing(info, objectives, receiver?, standing) do
    steps =
      for o <- objectives,
          not Info.optional?(o),
          not Info.undriven?(o),
          # A step that something else does wants no unit ("Complete the challenge Diabolic Drift Dash", 21134).
          not counted?(o),
          not enough_stand?(o, units(o), standing),
          do: o

    if receiver? and not taken_back?(info, standing),
      do: steps ++ [:receiver],
      else: steps
  end

  # A checklist step ("Access the Holo-Scroll Terminals", 4 of them) counts each unit once.
  defp enough_stand?(_objective, [], _standing), do: true

  defp enough_stand?(objective, units, standing) do
    count = units |> Enum.map(&Map.get(standing, &1, 0)) |> Enum.sum()
    needed = if Info.checklist?(objective), do: objective.count, else: 1
    count >= needed
  end

  defp taken_back?(info, standing) do
    Info.auto_complete?(info) or Info.communicator_received?(info) or Info.call_turn_in?(info) or
      Enum.any?(Relations.receivers(info.id), &is_map_key(standing, &1))
  end

  # How many of each creature stand in the world: the placed ones, and the ones its public events spawn.
  defp standing(:all) do
    placed = Enum.flat_map(Map.keys(DesignedSpawns.all()), &DesignedSpawns.for_world/1)
    count_standing(placed, Map.values(Definitions.all()))
  end

  defp standing(world),
    do: count_standing(DesignedSpawns.for_world(world), Definitions.for_world(world))

  defp count_standing(placed, definitions) do
    from_events =
      for definition <- definitions,
          specs <- [
            definition.spawns
            | Map.values(definition.objective_spawns) ++ Map.values(definition.phase_spawns)
          ],
          spec <- specs,
          creature <- List.duplicate(spec.creature_id, spec.count),
          do: creature

    Enum.frequencies(Enum.map(placed, & &1.creature_id) ++ from_events)
  end

  # QuestObjectiveTypes whose `data` is a creature (KillCreature, TalkTo, ActivateEntity, SucceedCSI), and those whose
  # `data` is a TargetGroup (KillTargetGroups, ActivateTargetGroupChecklist, KillTargetGroup, TalkToTargetGroup). Those
  # and VirtualCollect (32) may name a TargetGroup beside it. No other type wants a unit.
  @of_creature [2, 3, 5, 12]
  @of_group [8, 14, 16, 18]
  @virtual_collect 32

  defp units(%{type: type, data: data} = objective)
       when type in @of_creature or type in @of_group or type == @virtual_collect do
    named =
      cond do
        type in @of_group -> Paths.target_group_creatures(data)
        type in @of_creature and data not in [0, nil] -> [data]
        true -> []
      end

    Enum.uniq(named ++ Paths.target_group_creatures(Map.get(objective, :target_group, 0)))
  end

  defp units(_objective), do: []

  defp step_world(%{locations: [location | _]}), do: world_of(location)
  defp step_world(_objective), do: nil

  defp world_of(location) do
    case Store.get_world_location(location) do
      {:ok, %{worldId: world}} -> world
      _ -> nil
    end
  end
end
