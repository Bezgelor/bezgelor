defmodule BezgelorWorld.Quest.LastOneInEventPlaceTest do
  @moduledoc """
  Last One In, Shut the Door (4853), "Defeat Exo-Lab security measures" (QuestObjective 6751): reports 284, 1097,
  1632, 1699, 1787, 1789 ("nothing spawns" after the first security console). The objective names PublicEvent 97, which
  is not in PublicEvent.tbl. Its map marker, WorldLocation2 37190, is the Exo-Lab's entrance, about 175 m from the
  console room where the players stand. Its QuestDirection (86) says where the event happens: entry 123, WorldZone 19
  (Annihilator Control 14A), WorldLocation2 13337 (4943.1, -1224.4, -4257.6), radius 5, beside the console the step
  before is done on (Creature2 18341, spawned at (4945.7, -1222.4, -4260.9)).

  The second defence, QuestObjective 6852 (report 1998, stuck at 6852 after the second console), names PublicEvent 98,
  which is in the table but on another map (world 1260, "Defend the Generator!"), so it cannot run in Algoroc either.
  Its QuestDirection (87) starts at entry 124, WorldZone 19, WorldLocation2 13338 (4939.3, -1224.4, -4192.5), beside
  the second console (Creature2 18342).

  Neither place completes a defence any more, nor does a console: each is a holdout at its console
  (`BezgelorData.QuestHoldouts`), done when its second wave is dead (quest_holdouts_test.exs). The places stay on the objectives (the quest tracker points there).
  """
  # Not async: one test sets the application switch.
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 4853
  @world 51
  # Beside the first console (Creature2 18341's spawn), where the reporters stand after using it.
  @first_console {4945.7, -1222.4, -4260.9}
  # Beside the second console (Creature2 18342's spawn).
  @second_console {4940.7, -1222.7, -4188.2}
  # WorldLocation2 37190, the quest's map marker at the lab's entrance.
  @entrance {4872.07, -1063.54, -4228.96}

  defp info(objectives),
    do: %{
      character: %{id: nil, level: 13, race: 1, class: 1, faction_id: 166},
      quests:
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}])
    }

  defp progress(info),
    do:
      info.quests |> QuestLog.active() |> Enum.find(&(&1.id == @quest)) |> Map.fetch!(:objectives)

  defp objective(quest, id) do
    {:ok, q} = Info.get(quest)
    Enum.find(q.objectives, &(&1.id == id)) || flunk("quest #{quest} has no objective #{id}")
  end

  test "6751 is placed at its QuestDirection's first entry as well as its marker; the waves stand in for it" do
    o = objective(@quest, 6751)
    assert o.type == 25 and o.data == 97
    refute ObjectiveRules.event_stand_in?(o)
    assert 13_337 in o.locations, "the console room (QuestDirection 86, entry 123)"
    assert 37_190 in o.locations, "the entrance marker still counts"
  end

  test "standing at the first console does not complete the defence: its waves do" do
    {info, _out} = PlayerQuests.moved(info([1, 1, 0, 0, 0]), @world, @first_console)
    assert progress(info) == [1, 1, 0, 0, 0]
  end

  test "using the first console credits only the console" do
    {info, out} = PlayerQuests.activated(info([1, 0, 0, 0, 0]), 18_341)
    assert progress(info) == [1, 1, 0, 0, 0]
    assert Enum.any?(out, &match?({:player, :server_quest_objective_update, _}, &1))
  end

  test "6852 (event 98, on another map) is placed at its QuestDirection's first entry as well as its marker" do
    o = objective(@quest, 6852)
    assert o.type == 25 and o.data == 98
    refute ObjectiveRules.event_stand_in?(o)
    assert 13_338 in o.locations, "the second console (QuestDirection 87, entry 124)"
    assert 37_190 in o.locations, "the entrance marker still counts"
  end

  test "standing at the second console does not complete the second defence: its waves do" do
    {info, _out} = PlayerQuests.moved(info([1, 1, 1, 1, 0]), @world, @second_console)
    assert progress(info) == [1, 1, 1, 1, 0]
  end

  test "using the second console credits only the console" do
    {info, out} = PlayerQuests.activated(info([1, 1, 1, 0, 0]), 18_342)
    assert progress(info) == [1, 1, 1, 1, 0]
    assert Enum.any?(out, &match?({:player, :server_quest_objective_update, _}, &1))
  end

  describe "controls" do
    test "the second console cannot skip the first defence" do
      {info, _} = PlayerQuests.activated(info([1, 1, 0, 0, 0]), 18_342)
      assert progress(info) == [1, 1, 0, 0, 0]
    end

    test "the entrance marker no longer completes either defence" do
      {first, _} = PlayerQuests.moved(info([1, 1, 0, 0, 0]), @world, @entrance)
      {second, _} = PlayerQuests.moved(info([1, 1, 1, 1, 0]), @world, @entrance)
      assert progress(first) == [1, 1, 0, 0, 0]
      assert progress(second) == [1, 1, 1, 1, 0]
    end

    test "an event in the table on the marker's own world keeps only its marker" do
      # 13973 (Come Out and Play 7681, event 397 in world 1061, the marker's world): direction entry 681 is
      # WorldZone 2081, WorldLocation2 30061, but the event is the map's own.
      assert objective(7681, 13_973).locations == [32_779]
    end

    test "event stand-ins whose direction starts at the marker, or that have no direction, keep their markers" do
      # 8882 (Dominion, event 184 in the table): direction entry = marker 19532. 4023 (event 92): no direction.
      assert objective(5905, 8882).locations == [19_532]
      assert objective(4023, objective_id(4023)).locations == [13_150]
    end

    test "nobody away from both places completes it" do
      {info, _} = PlayerQuests.moved(info([1, 1, 0, 0, 0]), @world, {4900.0, -1224.4, -4257.6})
      assert progress(info) == [1, 1, 0, 0, 0]
    end
  end

  defp objective_id(quest) do
    {:ok, q} = Info.get(quest)
    [o] = q.objectives
    o.id
  end
end
