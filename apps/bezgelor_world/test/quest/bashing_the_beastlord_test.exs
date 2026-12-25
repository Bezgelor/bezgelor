defmodule BezgelorWorld.Quest.BashingTheBeastlordTest do
  @moduledoc """
  "WANTED: Bashing the Beastlord" (8110), Wilderrun, GitHub #1926: "Kill Beastlord Renkel and his pets"
  (14657, KillTargetGroup 5232, count 1) names Renkel 40736 and his pets Pain 40737 and Suffering 40738.
  In a retail recording both pets die and the quest stays open until Renkel dies.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.QuestLog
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
end
