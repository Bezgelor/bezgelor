defmodule BezgelorWorld.Quest.EventAndReputationTest do
  @moduledoc """
  Reputation objectives (#94: "The Algoroc Accord", 8953) and CompleteEvent
  objectives (#95), with real client data.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  defp info(quests),
    do: %{character: %{id: nil, level: 8, race: 1, class: 1, faction_id: 167}, quests: QuestLog.new(quests)}

  defp quest(id, objectives), do: %{id: id, state: 1, flags: 2, objectives: objectives, reset: nil}

  defp progress(info, quest_id), do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == quest_id)) |> Map.fetch!(:objectives)

  describe "reputation objectives (#94)" do
    test "objective 16083 is the standing with the Algoroc Accord (260), not a place" do
      {:ok, q} = Info.get(8953)
      [o] = q.objectives
      assert o.reputation_faction == 260
      assert ObjectiveRules.reputation_objective?(o)
      refute ObjectiveRules.location_objective?(o)
    end

    test "other count-1000 objectives of the data are the Deradune Watch (609) and Celestion (533) quests" do
      {:ok, q} = Info.get(5600)
      assert Enum.any?(q.objectives, &(Map.get(&1, :reputation_faction) == 609))
      {:ok, q} = Info.get(8860)
      assert Enum.any?(q.objectives, &(Map.get(&1, :reputation_faction) == 533))
    end

    test "standing moves the objective; standing at the marker does not" do
      info = info([quest(8953, [0])])

      # Walking to the old marker (WorldLocation2 40074) no longer counts.
      {info, _} = PlayerQuests.moved(info, 51, {0.0, 0.0, 0.0})
      assert progress(info, 8953) == [0]

      {info, out} = PlayerQuests.reputation_standing(info, 260, 412.7)
      assert progress(info, 8953) == [412]
      assert Enum.any?(out, &match?({:player, :server_quest_objective_update, _}, &1))

      # Another faction's standing is ignored; a lower standing lowers it.
      {info, _} = PlayerQuests.reputation_standing(info, 533, 900)
      assert progress(info, 8953) == [412]

      # Capped at the count: the quest is Achieved.
      {info, out} = PlayerQuests.reputation_standing(info, 260, 5000)
      assert progress(info, 8953) == [1000]
      assert Enum.any?(out, &match?({:player, :server_quest_state_change, _}, &1))
    end

    test "accepting the quest asks the progression tracker for the standing" do
      # Publishing to a character without a tracker is dropped (nil id here), so
      # the request itself is checked through the engine.
      alias BezgelorWorld.Progress.Engine

      loaded = %{achievements: [], titles: [], active_title: 0, reputations: %{}}
      engine = Engine.new(1, "T", %{level: 8, race: 1, class: 1, faction_id: 167, active_path: 0, world_id: 51}, loaded)
      {_engine, effects} = Engine.handle(engine, {:reputation_sync, 260}, DateTime.utc_now())
      assert {:zone_reputation, 260, +0.0} in effects

      {engine, effects} = Engine.handle(engine, {:reputation_gain, 260, 300, :quest}, DateTime.utc_now())
      assert {:zone_reputation, 260, 300.0} in effects
      {_engine, effects} = Engine.handle(engine, {:reputation_sync, 260}, DateTime.utc_now())
      assert {:zone_reputation, 260, 300.0} in effects
    end
  end

  describe "CompleteEvent objectives (#95)" do
    test "an event the server doesn't run is stood in for by its map marker" do
      # "The Hybrid Synthesis": event 589 is not in PublicEvent.tbl; the marker is WorldLocation2 31048 (world 22).
      # ("Gallow's Departed" 4023, the quest of #95, is a holdout the server runs: `BezgelorData.QuestHoldouts`.)
      {:ok, q} = Info.get(7763)
      [o] = q.objectives
      assert o.type == 25 and o.data == 589
      assert ObjectiveRules.event_stand_in?(o)
      assert ObjectiveRules.location_objective?(o)

      info = info([quest(7763, [0])])
      {info, _} = PlayerQuests.moved(info, 22, {0.0, 0.0, 0.0})
      assert progress(info, 7763) == [0]

      {info, out} = PlayerQuests.moved(info, 22, {1639.9, -995.6, -3920.0})
      assert progress(info, 7763) == [1]
      assert Enum.any?(out, &match?({:player, :server_quest_state_change, _}, &1))
    end

    test "an instanced event pairs with the step before unless the quest is done in its world" do
      # Primal Extraction (Celestion, world 51): 338 is a Crimelords of Whitevale step (world 1323), 336 and 337 have no
      # row. Its defences are holdouts the server runs; without their records they would pair.
      {:ok, q} = Info.get(6995)
      events = Enum.filter(q.objectives, &(&1.type == 25))
      assert Enum.map(events, & &1.data) == [336, 337, 338]
      assert Enum.all?(events, &(&1.quest_worlds == [51]))
      refute Enum.any?(events, &ObjectiveRules.paired_event?/1)
      assert Enum.all?(events, &ObjectiveRules.paired_event?(%{&1 | id: 0}))

      # Event 157 is the Datascape run (world 1333): a quest done in that world is credited by the event,
      # one done elsewhere (or one that names no world) is not told apart from the run by the world.
      o = %{type: 25, data: 157, count: 1, locations: [], quest_worlds: [1333]}
      refute ObjectiveRules.paired_event?(o)
      assert ObjectiveRules.paired_event?(%{o | quest_worlds: [51]})
      refute ObjectiveRules.paired_event?(Map.delete(o, :quest_worlds))
    end

    test "a holdout without a marker is not done with the step before" do
      {:ok, q} = Info.get(5696)
      assert [_, %{id: 8494, type: 25, data: 172, locations: []} = holdout, _] = q.objectives
      refute ObjectiveRules.paired_event?(holdout)
      refute ObjectiveRules.event_stand_in?(holdout)
      # (without its record it would be, as before)
      assert ObjectiveRules.paired_event?(%{holdout | id: 0})
    end

    test "an event with a definition credits through the event, not the marker" do
      {:ok, q} = Info.get(8914)
      o = Enum.find(q.objectives, &(&1.data == 553))
      # (the step is a holdout now, `BezgelorData.QuestHoldouts`: asked about without its record)
      refute ObjectiveRules.event_stand_in?(%{o | id: 0})
      refute ObjectiveRules.location_objective?(o)
    end

    test "a CompleteEvent objective moves with the quest objective update the event sends" do
      info = info([quest(5655, [0, 0, 0, 0, 0])])
      {info, _} = PlayerQuests.objective(info, 25, 163, 1)
      assert [0, 1, 0, 0, 0] = progress(info, 5655)
    end
  end

  describe "ClientSideInteraction objectives (#96)" do
    test "activating a Marauder Cage of the TargetGroup counts for objective 6181 (type 28)" do
      # "Tremor Ridge Kidnappings" (4520): 6181 = type 28, data 217, TargetGroup 4578 = Marauder Cage 13677;
      # the objectives before it (the marker, the cage key) are done.
      info = info([quest(4520, [1, 1, 0, 0])])

      # A creature outside the group, a kill, and a talk don't count.
      {info, _} = PlayerQuests.activated(info, 11063)
      {info, _} = PlayerQuests.creature_killed(info, 13677)
      {info, _} = PlayerQuests.interacted(info, 13677)
      assert progress(info, 4520) == [1, 1, 0, 0]

      {info, out} = PlayerQuests.activated(info, 13677)
      assert progress(info, 4520) == [1, 1, 1, 0]
      assert Enum.any?(out, &match?({:player, :server_quest_objective_update, _}, &1))

      # The second cage (TargetGroup 7243 = Marauder Cage 20263) is objective 7381, in its own group.
      {info, _} = PlayerQuests.activated(info, 20263)
      assert progress(info, 4520) == [1, 1, 1, 1]
    end
  end
end
