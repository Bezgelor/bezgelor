defmodule BezgelorWorld.Quest.PeriodicLimit do
  @moduledoc """
  How many quests of a rotating group a player may take in a period: PeriodicQuestGroup `maxPeriodicQuestsAllowed`.

  The four Weekly Elder Gem bonuses (group 37) are all on offer and a player picks one a week. The client counts a
  group's quests that are Accepted, Achieved, or Completed in a period that is not over, and offers no more of them at
  the maximum (0x1404886f0 reads the column; 0x140489aa0 counts again on a new day). NexusForever refuses the accept
  the same way (`QuestManager.ValidatePeriodicQuest`, 4e99e69e).

  Only the groups whose maximum is below what they offer are listed; they all offer every quest they hold, so the
  day's draw plays no part. In the other groups the offer itself is the limit.
  """

  # PeriodicQuestGroup => maxPeriodicQuestsAllowed (client table, build 16042).
  @max %{12 => 1, 29 => 1, 30 => 2, 31 => 1, 32 => 1, 37 => 1, 64 => 1, 65 => 1, 66 => 1}

  # QuestState Accepted, Achieved, Completed.
  @in_progress [1, 2]
  @completed 3

  @doc "Has the player with these `quests` (id => log entry) taken all that the group of `quest_id` allows at `now`?"
  @spec reached?(non_neg_integer(), map(), DateTime.t()) :: boolean()
  def reached?(quest_id, quests, %DateTime{} = now) do
    case group_of(quest_id) do
      %{id: group, max: max} ->
        taken = Enum.count(quests, fn {id, quest} -> id != quest_id and counts?(quest, now) and in_group?(id, group) end)
        taken >= max

      nil ->
        false
    end
  end

  @doc "The groups with a maximum below their offer, and it."
  @spec limits() :: %{non_neg_integer() => pos_integer()}
  def limits, do: @max

  defp counts?(%{state: state}, _now) when state in @in_progress, do: true
  defp counts?(%{state: @completed, reset: %DateTime{} = reset}, now), do: DateTime.compare(now, reset) == :lt
  defp counts?(_quest, _now), do: false

  defp in_group?(quest_id, group), do: match?(%{id: ^group}, group_of(quest_id))

  defp group_of(quest_id) do
    with {:ok, %{} = row} <- BezgelorData.Store.get(:quests, quest_id),
         group = Map.get(row, :periodicQuestGroupId),
         max when is_integer(max) <- Map.get(@max, group) do
      %{id: group, max: max}
    else
      _ -> nil
    end
  end
end
