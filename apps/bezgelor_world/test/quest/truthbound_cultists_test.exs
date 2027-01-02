defmodule BezgelorWorld.Quest.TruthboundCultistsTest do
  @moduledoc """
  "Purging the Truth(bound)" (5397, Dominion, Whitevale), objective 7941 "Kill Truthbound cultists in the
  Truthbound Encampment" (GitHub 1034): KillTargetGroups (8), count 12, over TargetGroup 2362, of type 9.

  The group's seven members are not the cultists: a Settler Depot (23051), a Gallow Miner (22890), a
  Soldier holdout beacon of Deradune (22807), a Moodie (22809) and three deleted creatures. The cultists
  that stand in the encampment (the objective's marker, WorldLocation2 16347 in world 51) are other
  creatures, so no kill there counted. The archived Jabbithole page of the quest
  (purging-the-truthbound-5397, snapshot 2016-04-09) lists the units the client marked for it with the
  target frame's active-quest icon; those in Whitevale are the Truthbound Sentinel, Evocator, Vindicator
  and Convert, whose open-world Creature2 rows are spawned in the encampment.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 5397
  @objective 7941
  @marker 16_347
  @world 51

  # Truthbound Convert (three bodies), Evocator (two), Vindicator (two) and Sentinel, Whitevale Tract 2.
  @cultists [22_456, 23_656, 23_657, 22_458, 23_658, 22_460, 23_660, 23_519]
  @accepted 1

  defp objective do
    {:ok, info} = Info.get(@quest)
    Enum.find(info.objectives, &(&1.id == @objective))
  end

  defp matches?(objective, creature_id),
    do:
      ObjectiveRules.matches?(
        objective,
        {:kill, creature_id},
        Relations.target_groups(creature_id)
      )

  defp xz(%{position: {x, _y, z}}), do: {x, z}
  defp xz(%{position: [x, _y, z]}), do: {x, z}
  defp xz(%{position: %{x: x, z: z}}), do: {x, z}

  test "a kill of each Truthbound cultist advances objective 7941" do
    objective = objective()
    assert objective.type == 8

    for creature_id <- @cultists,
        do: assert(matches?(objective, creature_id), "#{creature_id}")
  end

  test "a kill of a unit the group lists does not advance objective 7941" do
    for creature_id <- [23_051, 22_890, 22_807, 22_809],
        do: refute(matches?(objective(), creature_id), "#{creature_id}")
  end

  test "cultists stand inside the objective's marker in the captured world data" do
    {:ok, marker} = BezgelorData.get_world_location(@marker)
    assert marker.worldId == @world
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@world)

    inside =
      for %{creature_id: id} = spawn <- spawns,
          id in @cultists,
          {x, z} = xz(spawn),
          :math.sqrt(:math.pow(x - marker.position0, 2) + :math.pow(z - marker.position2, 2)) <=
            marker.radius,
          do: id

    assert length(inside) >= 12
  end

  # (Converts are Fodder, 2% each, and the others Grunts, 5%: `Quest.KillCredit`.)
  test "twenty-seven cultist kills, of every kind in turn, complete the objective" do
    {:ok, quest} = Info.get(@quest)
    index = Enum.find_index(quest.objectives, &(&1.id == @objective))

    player = %{
      character: %{id: nil, level: 23},
      quests:
        QuestLog.new([
          %{id: @quest, state: @accepted, objectives: List.duplicate(0, length(quest.objectives))}
        ]),
      guid: 1
    }

    player =
      Enum.reduce(1..27, player, fn n, player ->
        {player, _out} =
          PlayerQuests.creature_killed(player, Enum.at(@cultists, rem(n, length(@cultists))))

        player
      end)

    assert QuestLog.objective_progress(player.quests, @quest, index) == 1000
  end
end
