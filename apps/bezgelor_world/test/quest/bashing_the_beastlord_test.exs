defmodule BezgelorWorld.Quest.BashingTheBeastlordTest do
  @moduledoc """
  "WANTED: Bashing the Beastlord" (8110), Wilderrun, GitHub #1926: "Kill Beastlord Renkel and his pets"
  (14657, KillTargetGroup 5232, count 1) names Renkel 40736 and his pets Pain 40737 and Suffering 40738.
  In a retail recording both pets die and the quest stays open until Renkel dies.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.Info
  alias BezgelorWorld.Quest.ObjectiveRules
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 8110
  @renkel 40_736
  @pets [40_737, 40_738]

  defp player do
    %{
      character: %{id: nil, level: 38},
      quests: QuestLog.new([%{id: @quest, state: 1, objectives: [0]}]),
      guid: 1
    }
  end

  defp kill(player, creature_id),
    do: player |> PlayerQuests.creature_killed(creature_id) |> elem(0)

  defp quest(player), do: Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))

  test "the pets' deaths leave the quest open and Renkel's completes it, as in the recording" do
    after_pets = Enum.reduce(@pets, player(), &kill(&2, &1))
    assert %{state: 1, objectives: [0]} = quest(after_pets)
    assert %{state: 2, objectives: [1]} = quest(kill(after_pets, @renkel))
  end

  test "Renkel's death completes the quest with his pets alive" do
    assert %{state: 2, objectives: [1]} = quest(kill(player(), @renkel))
  end

  test "Renkel and his pets stay kill targets" do
    for id <- [@renkel | @pets], do: assert(Faction.kill_target?(id))
  end

  # Two steps of which one unit's death counts: this quest's, and "Eliminate the Purifiers" (6883) of Breaching Security,
  # which Purifier Mark II 21571 ends and Mark I 21009 does not.
  test "the others of the group are fought without credit, the one that counts is not among them" do
    for {quest, step, credited, others} <- [
          {@quest, 14_657, @renkel, @pets},
          {4828, 6883, 21_571, [21_009]}
        ] do
      {:ok, info} = Info.get(quest)
      objective = Enum.find(info.objectives, &(&1.id == step))

      for id <- others do
        groups = Relations.target_groups(id)

        assert ObjectiveRules.fought_without_credit?(objective, id, groups),
               "#{id} is not fought with #{step}"

        refute ObjectiveRules.matches?(objective, {:kill, id}, groups), "#{id} counts for #{step}"
      end

      groups = Relations.target_groups(credited)

      assert ObjectiveRules.matches?(objective, {:kill, credited}, groups),
             "#{credited} does not count for #{step}"

      refute ObjectiveRules.fought_without_credit?(objective, credited, groups),
             "#{credited} is told as one of the others"
    end
  end
end
