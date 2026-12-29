defmodule BezgelorWorld.Quest.ToxinFeedersTest do
  @moduledoc """
  "Toxin Feeders" (5347, objective 7898, KillTargetGroups of TargetGroup 2351) and "Neurotoxin
  Samples" (5348, objective 7911, VirtualCollect with reward-pane TargetGroup 6209), Whitevale,
  Abandoned XAS Research Caves (GitHub 1021).

  Both groups are of type 9 and list Blackfrost Security 22680 and Blackfrost Analyst 22681, units of
  the Black Hoods quests several hundred metres away. The objectives name Toxic Fraz 23301 and Toxic
  Frizlet 23302: 7898's text "Kill $m(creature=23301) and $m(creature=23302)", 7911's "from Toxic
  Fraz and Frizlets", and group 2351's own label "q5345 - Toxic Fraz". The archived Jabbithole pages
  of both quests list Toxic Fraz and Toxic Frizlet as the units involved, each with the target
  frame's active-quest icon, and the pages of Blackfrost Security and Blackfrost Analyst list other
  quests only.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @toxic_fraz 23_301
  @toxic_frizlet 23_302
  @blackfrost_security 22_680
  @blackfrost_analyst 22_681
  @accepted 1

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp matches?(objective, creature_id),
    do:
      ObjectiveRules.matches?(
        objective,
        {:kill, creature_id},
        Relations.target_groups(creature_id)
      )

  defp kill(quest_id, creature_id) do
    player = %{
      character: %{id: nil, level: 25},
      quests: QuestLog.new([%{id: quest_id, state: @accepted, objectives: [0]}]),
      guid: 1
    }

    # What the kill leaves for a collecting step is a draw and can be nothing: asked for a fixed number of times.
    bags = Enum.find_value(1..200, [], fn _ -> with [] <- PlayerQuests.kill_drops(player, creature_id, nil), do: nil end)
    {player, _out} = PlayerQuests.creature_killed(player, creature_id)

    player =
      Enum.reduce(bags, player, fn {item, pieces}, player ->
        player |> PlayerQuests.virtual_looted(item, pieces, :kill) |> elem(0)
      end)

    %{objectives: [progress]} = Enum.find(QuestLog.active(player.quests), &(&1.id == quest_id))
    progress
  end

  for {quest_id, objective_id} <- [{5347, 7898}, {5348, 7911}] do
    test "a kill of a Toxic Fraz or a Toxic Frizlet advances objective #{objective_id}" do
      objective = objective(unquote(quest_id), unquote(objective_id))

      for creature_id <- [@toxic_fraz, @toxic_frizlet] do
        assert matches?(objective, creature_id), "#{creature_id}"
        assert kill(unquote(quest_id), creature_id) > 0, "#{creature_id}"
      end
    end

    test "a kill of Blackfrost Security or a Blackfrost Analyst does not advance objective #{objective_id}" do
      objective = objective(unquote(quest_id), unquote(objective_id))

      for creature_id <- [@blackfrost_security, @blackfrost_analyst] do
        refute matches?(objective, creature_id), "#{creature_id}"
        assert kill(unquote(quest_id), creature_id) == 0, "#{creature_id}"
      end
    end
  end
end
