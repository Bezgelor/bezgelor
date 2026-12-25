defmodule BezgelorWorld.Quest.ResidenceSteps do
  @moduledoc """
  Quest steps done at a home: "sing jingles at $m(creature=72513) on different housing sky
  plots" (Commercial Caroling, Dominion 10459, Exile 10460) and "collect candy from
  $m(creature=66088) on different housing sky plots" (Trick or Treat, 9732 and 9772).

  Such a step is an ActivateTargetGroupChecklist (QuestObjectiveType 14) whose every unit is
  usable decor of a residence (HousingDecorInfo `creature2IdActiveProp`, which
  `BezgelorWorld.Housing.Props` maps to the creature that stands where the decor is placed;
  the caroling microphone is item 85112 / decor 2464 / creature 72513). It is not credited by
  using the prop (`BezgelorWorld.Quest.ObjectiveRules.matches?/3` leaves it out): it is
  credited by the home the prop stands in (`BezgelorWorld.Zone.PlayerQuests.residence_acted/3`),
  once per home, and not at the player's own home ("around the properties of your fellows").

  The client reads the step as a bitmask, one bit per home (`QuestLog.wire_progress/3`), and a
  home's prop carries that home's bit as its QuestChecklistIdx (`BezgelorWorld.Zone.HousingProps`),
  so the client can tell the home that has been sung in from the ones that have not: the
  microphone's `prerequisiteIdAnimState` 40285 is a QuestChecklistBit on objective 0 of 10459
  or 10460, which holds once the player sang there, and the client retires that microphone.

  A home's bit is its residence id modulo 32 (`bit/1`), a designed value
  (docs/design/designed-values.md, Quests): the id is a database sequence, so consecutive homes
  have different bits, the same home has the same bit after a relog or a restart, and two homes
  32 apart share one. The server counts both, but the client takes the microphones of the second
  for used. Six homes taken at random hold such a pair in about 39 of 100 cases, and the player
  then needs a seventh home (`BezgelorWorld.Zone.HousingMicrophone` says so on entry).
  """

  alias BezgelorData.Paths
  alias BezgelorWorld.Housing.Props

  @activate_target_group_checklist 14
  @bits 32

  @doc "How many bits a checklist step of this kind has (`QuestLog.checklist_mask/2`)."
  @spec bits() :: pos_integer()
  def bits, do: @bits

  @doc "Is `objective` a step done at homes (a checklist whose units are all usable decor)?"
  @spec housing_step?(map()) :: boolean()
  def housing_step?(%{type: @activate_target_group_checklist, data: group} = objective)
      when is_integer(group) and group > 0 do
    not BezgelorWorld.Script.Registry.owned_objective?(Map.get(objective, :id)) and
      housing_group?(group)
  end

  def housing_step?(_objective), do: false

  @doc "Is `group` the TargetGroup of a step done at homes: every unit of it is usable decor?"
  @spec housing_group?(non_neg_integer()) :: boolean()
  def housing_group?(group) when is_integer(group) and group > 0 do
    key = {__MODULE__, :group, group}

    case :persistent_term.get(key, :unknown) do
      :unknown ->
        answer = group_units(group) != [] and Enum.all?(group_units(group), &prop?/1)
        :persistent_term.put(key, answer)
        answer

      answer ->
        answer
    end
  end

  def housing_group?(_group), do: false

  @doc "Is `creature_id` the creature of usable decor (a residence's placed prop)?"
  @spec prop?(term()) :: boolean()
  def prop?(creature_id) when is_integer(creature_id), do: Props.display_info(creature_id) != nil
  def prop?(_creature_id), do: false

  @doc "The home's bit in a housing step's mask: its residence id modulo 32 (see the moduledoc)."
  @spec bit(integer() | nil) :: non_neg_integer() | nil
  def bit(residence_id) when is_integer(residence_id) and residence_id >= 0,
    do: rem(residence_id, @bits)

  def bit(_residence_id), do: nil

  @doc "Drop the cached groups (after reloading static data)."
  @spec reset() :: :ok
  def reset do
    for {{__MODULE__, :group, group}, _answer} <- :persistent_term.get(),
        do: :persistent_term.erase({__MODULE__, :group, group})

    :ok
  end

  defp group_units(group), do: Paths.target_group_creatures(group)
end
