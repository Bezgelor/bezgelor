defmodule BezgelorWorld.Quest.ContractRenownTest do
  @moduledoc """
  "Earn 1500 Renown", the contract World Renowned (9935): Renown that an event, a challenge or a quest pays counts, as
  Renown for a group's kill does (`Zone.GroupRenownTest`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @contract 9935
  @credits 1
  @renown 2

  # Adventure: Veteran War of the Wilds pays 500 Renown.
  @quest 9865
  @receiver 69_049

  defp player do
    {:ok, info} = Info.get(@quest)
    done = for o <- info.objectives, do: Info.max_progress(o)

    %{
      character: %{id: nil, level: 50, race: 1, class: 1, faction_id: 167},
      quests:
        QuestLog.new([
          %{id: @contract, state: 1, flags: 2, objectives: [0], reset: nil},
          %{id: @quest, state: 2, flags: 2, objectives: done, reset: nil}
        ])
    }
  end

  defp progress(player), do: hd(player.quests.quests[@contract].objectives)

  test "an event's or a challenge's Renown counts by its amount, its credits do not" do
    {player, _out} =
      PlayerQuests.reward(player(), [{:currency, @credits, 900}, {:currency, @renown, 40}])

    assert progress(player) == 40

    {player, out} = PlayerQuests.reward(player, [{:currency, @renown, 1_460}])
    assert progress(player) == 1_500
    assert QuestLog.quest_state(player.quests, @contract) == QuestLog.state(:achieved)
    assert Enum.any?(out, &match?({:player, :server_quest_objective_update, _}, &1))
  end

  test "a quest's Renown counts when the quest is handed in, not before" do
    player = player()
    {player, _} = PlayerQuests.complete(player, @quest, 0, false, %{visible_creatures: []})
    assert progress(player) == 0

    {player, _} =
      PlayerQuests.complete(player, @quest, 0, false, %{visible_creatures: [@receiver]})

    assert QuestLog.quest_state(player.quests, @quest) == QuestLog.state(:completed)
    assert progress(player) == 500
  end
end
