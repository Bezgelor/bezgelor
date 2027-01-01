defmodule BezgelorWorld.Quest.SideTwin do
  @moduledoc """
  A quest both sides can take whose story goes on for one side only, and the twin that goes on for the other.

  "Forgotten Fragment" is two quests, 10607 and 10608, each started by a Weathered Eldan Gauntlet of its own (items
  33018 and 38030), and each shuts the other out (Quest2 `questIdExclusionPreq0`). After 10607 the Caretaker calls an
  Exile (CommunicatorMessages 8181) or a Dominion character (8182). After 10608 only the Dominion's call is there
  (8183): an Exile who finished it heard nothing more, and could not take 10607 either (GitHub #4875).

  Nothing is listed here: the calls, the sides of the quests they offer and the exclusions are the client's tables.

    * `twin/2`: calls wait on the quest, every one offers a quest this character can never take, and a quest that it
      shuts out goes on for them. Its starter item does not drop for them (`Zone.PlayerQuests.quest_drops/3`).
    * `settle/2`: who finished such a quest has finished its twin too, so that the twin's call rings. The client checks
      the call and the quest it offers against its own list of completed quests, so it has to be told of the twin.
      Nothing is stored: the log is settled each time it is loaded, and at the hand-in.
  """

  alias BezgelorWorld.Quest.{Communicator, Info, QuestLog}

  # Calls wait on the quest, and every one of them offers a quest `character` can never take.
  defp dead_end?(quest_id, character) do
    next = Communicator.next_quests(quest_id)
    # (A character record without a side, a test's, has no wrong one.)
    next != [] and Map.get(character, :faction_id) != nil and
      not Enum.any?(next, &takes?(&1, character))
  end

  @doc "The quest that goes on for `character` where `quest_id` does not: each shuts the other out. nil without one."
  @spec twin(non_neg_integer(), map()) :: non_neg_integer() | nil
  def twin(quest_id, character) do
    if dead_end?(quest_id, character) do
      Enum.find(exclusions(quest_id), fn other ->
        quest_id in exclusions(other) and takes?(other, character) and
          Enum.any?(Communicator.next_quests(other), &takes?(&1, character))
      end)
    end
  end

  @doc "The log with the twin of every finished dead end completed too, and the twins that were added."
  @spec settle(QuestLog.t(), map()) :: {QuestLog.t(), [non_neg_integer()]}
  def settle(log, character) do
    completed = QuestLog.state(:completed)

    twins =
      for {quest_id, %{state: ^completed}} <- log.quests,
          twin <- List.wrap(twin(quest_id, character)),
          open?(log, twin),
          do: twin

    done =
      Map.new(twins, &{&1, %{id: &1, state: completed, flags: 0, objectives: [], reset: nil}})

    {%{log | quests: Map.merge(log.quests, done)}, twins}
  end

  # Neither in progress nor done, and not one whose save could not be read.
  defp open?(log, quest_id) do
    taken = for state <- [:accepted, :achieved, :completed], do: QuestLog.state(state)
    QuestLog.loaded?(log, quest_id) and QuestLog.quest_state(log, quest_id) not in taken
  end

  defp takes?(quest_id, character) do
    case Info.get(quest_id) do
      {:ok, info} ->
        QuestLog.suits?(info, %{
          faction: Map.get(character, :faction_id),
          race: Map.get(character, :race),
          class: Map.get(character, :class),
          level: 100
        })

      :error ->
        false
    end
  end

  defp exclusions(quest_id) do
    case Info.get(quest_id) do
      {:ok, info} -> Info.exclusions(info)
      :error -> []
    end
  end
end
