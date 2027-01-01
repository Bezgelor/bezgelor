defmodule BezgelorWorld.Scripts.GoldenJabbit do
  @moduledoc """
  The Golden Jabbits (Creature2 52465) of "Clean Room" (Quest2 8993, Exile) and "Science Without Bounds" (9003,
  Dominion) in Blighthaven: "Follow the Golden Jabbit" counts a player who comes up to one.

  The client offers no use of a jabbit during that step. It shows a use only while the unit's `prerequisiteIdAnimState`
  holds (`BezgelorWorld.Why.Target`), and that of the jabbit (23996: any of 22839, 23995 and 29779) names the steps
  "Find" (index 1), "Catch" (3) and "Defend" (4) of both quests, not "Follow" (2). So the step could not be done by a
  press (#4061). The quests' five stations have a captured unit each that nobody is shown (52475), with the checklist
  indices 0 to 4, and a jabbit stands on each: a player who reaches one has followed it there.

  Looked at each tick, not `on_enter_range`: the player who has just found the first jabbit stands beside it as the step
  opens. A jabbit counts once, by its own bit of the step. Derived: that being there does the step. Designed: the range
  (docs/design/designed-values.md, "The Golden Jabbits").
  """
  use BezgelorWorld.Script, creature: [52_465]

  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Script.Context

  # Quest => the index of its step "Follow the Golden Jabbit" (QuestObjective 16257, 16514).
  @follow %{8993 => 2, 9003 => 2}
  @reach 5.0

  @doc "How close a player comes to have followed a jabbit (m)."
  def reach, do: @reach

  @impl true
  def update(_elapsed_ms, ctx) do
    case Context.owner(ctx) do
      %{guid: jabbit, position: position, checklist_idx: bit} ->
        for %{guid: player} <- Context.players_in_range(ctx, position, @reach),
            follows?(Context.quest_log(ctx, player), bit),
            do: {:use_unit, player, jabbit}

      _ ->
        :ok
    end
  end

  # Is the step open, and this jabbit not counted for it yet?
  defp follows?(%QuestLog{quests: quests} = log, bit) do
    Enum.any?(@follow, fn {quest_id, index} ->
      QuestLog.objective_active?(log, quest_id, index) and not counted?(quests[quest_id], index, bit)
    end)
  end

  defp follows?(_log, _bit), do: false

  defp counted?(quest, index, bit) do
    {:ok, info} = Info.get(quest.id)
    QuestLog.checklist_bit?(quest, Enum.at(info.objectives, index), index, bit)
  end
end
