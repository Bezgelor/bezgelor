defmodule BezgelorWorld.Quest.TruthboundKillCreditTest do
  @moduledoc """
  "Kill Truthbound cultists" (Purging the Truth(bound) 5397, objective 7941): KillTargetGroups (type 8)
  over TargetGroup 2362 (type 9), which stands for the Truthbound cultists, with a count of 12. The progress
  the bot reads as "0/1000" is per mille (a dynamic objective, `Info.max_progress/1` = 1000): each kill
  adds by the creature's rank (`BezgelorWorld.Quest.KillCredit`), so a Truthbound Convert, a Fodder, 62. Drill 20261105T120747-03194d17 showed no kills, because
  the group's own seven members were read as the targets then, and none stands near the objective's marker
  (docs/design/quest-blockers-20-25.md, decision 2).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @truthbound_group 2362
  # A Truthbound Convert and the Sentinel, spawned at the objective's marker in world 51.
  @cultist 22_456
  @sentinel 23_519

  defp info(quests),
    do: %{character: %{id: nil, level: 23}, quests: QuestLog.new(quests), guid: 1}

  test "the units the group stands for list it" do
    assert @truthbound_group in Relations.target_groups(@cultist)
    assert @truthbound_group in Relations.target_groups(@sentinel)
  end

  test "each kill of a Convert adds 62 per mille, and the seventeenth completes the objective" do
    {:ok, quest} = Info.get(5397)
    index = Enum.find_index(quest.objectives, &(&1.id == 7941))
    objective = Enum.at(quest.objectives, index)
    assert objective.type == 8
    assert objective.data == @truthbound_group
    assert Info.max_progress(objective) == 1000

    info = info([%{id: 5397, state: 1, objectives: List.duplicate(0, length(quest.objectives))}])

    # The progress after each kill, per mille.
    progress =
      Enum.map_reduce(1..17, info, fn _kill, info ->
        {info, _out} = PlayerQuests.creature_killed(info, @cultist)
        [%{objectives: objectives}] = QuestLog.active(info.quests)
        {Enum.at(objectives, index), info}
      end)
      |> elem(0)

    assert Enum.at(progress, 0) == 62
    assert Enum.at(progress, 15) == 992
    assert List.last(progress) == 1000
  end
end
