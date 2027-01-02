defmodule BezgelorWorld.Zone.LateSteps do
  @moduledoc """
  Quest steps a cast has done and that count only at their row's own time: a QuestAdvanceObjective row (0x2A) whose
  Spell4Effects `delayTime` is later than its spell's earliest row (`BezgelorWorld.Spell.Caster`,
  `{:quest_advance_later, ms, advance}`). Belle's Recording Consoles (Spell4 40566, quest 7635) do their step 1.5 s after
  the cast, as in two recordings of the quest.

  The zone keeps them with the player (`info.late_steps`), and no step is lost: one is counted at its time whether the
  player lives or not, and one still waiting is counted as the player leaves the zone. None counts twice: the use of the unit,
  which would count the same step at once, leaves it out while it waits (`pending?/4`), and a unit counts once for a step
  however many casts of it wait. A step belongs to the quest as it was when the unit was used: a quest given up, failed or
  handed in takes its steps along (`drop/2`), so that none counts for the same quest taken again.
  """

  alias BezgelorWorld.Quest.Info

  @typedoc "`key` and `bit`: the unit the step counts, as `PlayerQuests.objective_advanced/6` takes them (nil: none)."
  @type step :: %{
          quest: non_neg_integer(),
          index: non_neg_integer(),
          amount: pos_integer(),
          unit: non_neg_integer() | nil,
          key: term(),
          bit: non_neg_integer() | nil
        }

  @spec put(map(), reference(), step()) :: map()
  def put(info, ref, step), do: Map.put(info, :late_steps, Map.put(all(info), ref, step))

  @doc "Takes the step out: `{step, info}`, nil for one that has been counted."
  @spec pop(map(), reference()) :: {step() | nil, map()}
  def pop(info, ref) do
    {step, left} = Map.pop(all(info), ref)
    {step, Map.put(info, :late_steps, left)}
  end

  @doc "The steps still waiting, by their references."
  @spec all(map()) :: %{reference() => step()}
  def all(info), do: Map.get(info, :late_steps) || %{}

  @doc "Takes out the waiting steps of a quest that is no longer open."
  @spec drop(map(), non_neg_integer()) :: map()
  def drop(info, quest_id) do
    case Map.reject(all(info), fn {_ref, step} -> step.quest == quest_id end) do
      left when left == %{} and not is_map_key(info, :late_steps) -> info
      left -> Map.put(info, :late_steps, left)
    end
  end

  @doc "Does a step of the player's wait that counts the unit of `key` for this objective?"
  @spec pending?(map(), non_neg_integer(), non_neg_integer(), term()) :: boolean()
  def pending?(info, quest_id, objective_id, key) do
    Enum.any?(all(info), fn {_ref, step} ->
      step.quest == quest_id and step.key == key and objective(step) == objective_id
    end)
  end

  defp objective(step) do
    with {:ok, quest} <- Info.get(step.quest),
         %{id: id} <- Enum.at(quest.objectives, step.index),
         do: id,
         else: (_ -> nil)
  end
end
