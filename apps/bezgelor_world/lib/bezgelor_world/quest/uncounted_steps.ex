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

  Not asked here: whether the step's units stand anywhere. `Quest.UnservedDailies` lists the rotating dailies whose
  units or receivers do not. Designed (docs/design/designed-values.md, Quests).
  """

  alias BezgelorWorld.Challenge.QuestCredit
  alias BezgelorWorld.{Escorts, Script, Tutorial}

  alias BezgelorWorld.Quest.{
    Abilities,
    ContentSteps,
    Info,
    ObjectiveRules,
    PrimalLifeEnergy,
    ZoneAbilities
  }

  alias BezgelorWorld.Scripts.OpeningDoors

  @doc "Can the quest be handed out: does something count each step it requires?"
  @spec offered?(Info.t()) :: boolean()
  def offered?(%Info{} = info), do: uncounted(info) == []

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
end
