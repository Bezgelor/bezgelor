defmodule BezgelorWorld.Quest.XenophobiaTest do
  @moduledoc """
  "Xenophobia" (8040 Exile, objective 14538; 7896 Dominion, objective 14171), Southern Grimvault,
  Corrupted Installation (GitHub 1262): "Collect $m(vitem=1073) from Spineridge Agents and minions".

  Both objectives are VirtualCollect (32) whose only unit link is TargetGroup 7090, of type 9. The
  archived Jabbithole page of the quest lists the five units the client marked for it ("NPCs
  involved", each with the target frame's active-quest icon): Ridgepaw Sniffer 56489, Spineridge
  Agent 38079, Spineridge Operative 38083, Ridgepaw Hunter 56490 and Spineridge Watcher 38082, all
  spawned in the Corrupted Installation (WorldZone 2127) and Spineridge Nest (2128). A kill of any of them can
  leave samples. The group's own members do not count: among them are Trooper Spinel 50303 and Trooper Jens 50304,
  Exiles at Camp Quick in Western Grimvault, whose deaths gave a Dominion player samples (GitHub 3493).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Info, KillDrops, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @spineridge_agent 38_079
  @spineridge_operative 38_083
  @spineridge_watcher 38_082
  @ridgepaw_sniffer 56_489
  @ridgepaw_hunter 56_490
  @marked [
    @spineridge_agent,
    @spineridge_operative,
    @spineridge_watcher,
    @ridgepaw_sniffer,
    @ridgepaw_hunter
  ]
  # The members TargetGroup 7090 lists: a Dominion Scientist, a Turbine Engine and the troopers of quest 8945.
  @listed [50_243, 50_302, 50_303, 50_304, 50_305]
  @grimvault 1061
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
      character: %{id: nil, level: 50},
      quests: QuestLog.new([%{id: quest_id, state: @accepted, objectives: [0]}]),
      guid: 1
    }

    # What the kill leaves for a collecting step is a draw and can be nothing: asked for a fixed number of times.
    bags =
      Enum.find_value(1..200, [], fn _ ->
        with [] <- PlayerQuests.kill_drops(player, creature_id, nil), do: nil
      end)

    {player, _out} = PlayerQuests.creature_killed(player, creature_id)

    player =
      Enum.reduce(bags, player, fn {item, pieces}, player ->
        player |> PlayerQuests.virtual_looted(item, pieces, :kill) |> elem(0)
      end)

    %{objectives: progress} = Enum.find(QuestLog.active(player.quests), &(&1.id == quest_id))
    progress
  end

  test "Exile Xenophobia: a kill of each marked unit advances objective 14538" do
    objective = objective(8040, 14_538)
    for creature_id <- @marked, do: assert(matches?(objective, creature_id), "#{creature_id}")
  end

  test "Dominion Xenophobia: a kill of each marked unit advances objective 14171" do
    objective = objective(7896, 14_171)
    for creature_id <- @marked, do: assert(matches?(objective, creature_id), "#{creature_id}")
  end

  test "a kill of a unit the group lists advances neither quest and leaves no samples" do
    for {quest_id, objective_id} <- [{8040, 14_538}, {7896, 14_171}], creature_id <- @listed do
      refute matches?(objective(quest_id, objective_id), creature_id), "#{creature_id}"
      assert kill(quest_id, creature_id) == [0], "#{quest_id}: #{creature_id}"
    end
  end

  test "each quest's marked area holds more units than its samples, and none the group lists" do
    {:ok, %{creature_spawns: captured}} = BezgelorData.Store.get_creature_spawns(@grimvault)
    spawns = captured ++ DesignedSpawns.for_world(@grimvault)

    for {quest_id, objective_id} <- [{8040, 14_538}, {7896, 14_171}] do
      objective = objective(quest_id, objective_id)
      {:ok, marker} = BezgelorData.get_world_location(hd(objective.locations))
      assert marker.worldId == @grimvault

      inside =
        for %{creature_id: id, position: [x, _y, z]} <- spawns,
            id in @marked or id in @listed,
            :math.sqrt(:math.pow(x - marker.position0, 2) + :math.pow(z - marker.position2, 2)) <=
              marker.radius,
            do: id

      assert length(inside) >= objective.count
      assert Enum.all?(inside, &(&1 in @marked))
    end
  end

  test "each marked unit leaves one sample, whatever is drawn" do
    for {quest_id, objective_id} <- [{8040, 14_538}, {7896, 14_171}],
        creature_id <- @marked,
        random <- [0.0, 0.5, 0.99] do
      assert KillDrops.bags(objective(quest_id, objective_id), creature_id, fn -> random end) == [
               1
             ]
    end
  end

  test "a kill of a Spineridge Agent progresses Xenophobia" do
    assert [n] = kill(8040, @spineridge_agent)
    assert n > 0
    assert [n] = kill(7896, @spineridge_agent)
    assert n > 0
  end
end
