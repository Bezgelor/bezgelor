defmodule BezgelorWorld.Quest.HostileGeomorphsTest do
  @moduledoc """
  "Hostile Geomorphs" (3904) in Auroria's Mozyk Quarry: objective 5090 "Destroy Mozyk Rumblers" (type 8,
  target group 3041: 13728, 27311, 62037, 62045, 62047, 26574, count 6) and objective 8973 "Destroy Biting
  Boulder" (type 2, creature 26189, count 10). A player report said neither gave credit.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 3904

  defp progress(creature_id, times) do
    {:ok, info} = Info.get(@quest)

    player = %{
      character: %{id: nil, level: 16},
      quests:
        QuestLog.new([
          %{id: @quest, state: 1, objectives: Enum.map(info.objectives, fn _ -> 0 end)}
        ]),
      guid: 1
    }

    player =
      Enum.reduce(1..times, player, fn _, player ->
        {player, _out} = PlayerQuests.creature_killed(player, creature_id)
        player
      end)

    quest = Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))

    info.objectives
    |> Enum.zip(quest.objectives)
    |> Map.new(fn {objective, value} -> {objective.id, {value, Info.max_progress(objective)}} end)
  end

  test "Biting Boulder kills count towards objective 8973" do
    # A Grunt, half of one of the count (`Quest.KillCredit`).
    assert %{8973 => {done, done}} = progress(26_189, 20)
  end

  test "Mozyk Rumbler kills count towards objective 5090" do
    assert %{5090 => {done, done}} = progress(13_728, 6)
  end

  # 27311 is the group member that spawns in the quarry beside the Biting Boulders (creature_spawns.json).
  test "the quarry's Mozyk Rumbler soldiers count towards objective 5090" do
    assert %{5090 => {done, done}} = progress(27_311, 6)
  end
end
