defmodule BezgelorWorld.Quest.EnemyAtTheGatesTest do
  @moduledoc """
  "Enemy at the Gates" (6373, Dominion) and its Exile twin (6175), Wilderrun, GitHub #2104 and #3312: "Challenge and
  Defeat Deathbringer Kala" (9774 / 9618) and "Listen to Deathbringer Kala at the Everpool Sanctum" (17957 / 17953) are
  her scene's (`Scripts.DeathbringerKala`, `test/bezgelor_world/scripts/deathbringer_kala_test.exs`), so no general rule
  does them, and the sword she gives shows once both are done.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @kala 28_167

  defp player(quest, objectives) do
    %{
      character: %{id: nil, level: 45},
      quests: QuestLog.new([%{id: quest, state: 1, objectives: objectives}]),
      guid: 1
    }
  end

  defp quest(player, id), do: Enum.find(QuestLog.active(player.quests), &(&1.id == id))

  test "a kill of Kala does neither step by itself, for both sides" do
    for {quest, before} <- [
          {6373, [1, 1, 1, 0, 0]},
          {6175, [1, 1, 0, 0]},
          {6373, [1, 1, 1, 1, 0]}
        ] do
      {after_kill, _out} = PlayerQuests.creature_killed(player(quest, before), @kala)
      assert %{state: 1, objectives: ^before} = quest(after_kill, quest)
    end
  end

  test "both steps done end the quest" do
    for {quest, before, index} <- [{6373, [1, 1, 1, 1, 0], 4}, {6175, [1, 1, 1, 0], 3}] do
      log = player(quest, before).quests
      listen = if quest == 6373, do: 17_957, else: 17_953

      {:ok, log, _events} =
        QuestLog.objective_update_matching(log, fn id, o -> id == quest and o.id == listen end, 1)

      assert QuestLog.objective_progress(log, quest, index) == 1
      assert QuestLog.quest_state(log, quest) == QuestLog.state(:achieved)
    end
  end
end
