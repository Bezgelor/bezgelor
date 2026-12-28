defmodule BezgelorWorld.Quest.ExpeditionQuestOnEventTest do
  @moduledoc """
  "Expedition: They Came from Fragment Zero!" (10126) is done by finishing the expedition, not by walking past a transport
  in Deradune. Reports 1511, 1513, 1543 ("Finishing Expedition Fragment Zero does not complete the quest", "I managed to do
  the entire expedition yet I received no credit", "The Expedition cannot be completed/turned in": 19344 at 0 by the ship)
  and 756 ("Expedition completes instantly on start").

  The client tables: Quest2 10126 is of type 11, in WorldZone 4618 (Fragment Zero), the WorldZone of PublicEvent 680 (type
  19, the expedition's event, world 3180); Freight Supervisor Lola's instance version (71762) gives it and receives it at the
  arrival (WorldLocation2IdReceiver 50722), and its completed summary tells the whole run, down to the Life-Overseer and
  Captain Hugo. Its one objective, 19344 "Find out what happened to Lola's crew", is an ActivateEntity with no data and no
  TargetGroup whose only marker, WorldLocation2 49362, is in world 22 (Bloodfire Village, Deradune: the transport that
  "Expedition: Lost in the Ring" 9837 sends players to). The server read that marker as the place that does the step: a
  player who took the quest inside the instance and finished the run got nothing, and one who walked past the Deradune
  transport had it done without going in. Production (read only, 2026-12-08): 127 characters hold 10126 at 0.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @complete_event 25
  # WorldLocation2 49362 (world 22, WorldZone 484 Bloodfire Village): 19344's marker.
  @deradune_transport {-5663.07, -978.71, -851.95}

  defp info(quest_id, objectives),
    do: %{
      character: %{id: nil, level: 8, race: 1, class: 1, faction_id: 166},
      quests: QuestLog.new([%{id: quest_id, state: 1, flags: 2, objectives: objectives, reset: nil}])
    }

  defp progress(info, quest_id),
    do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == quest_id)) |> Map.fetch!(:objectives)

  defp objective(quest_id, id) do
    {:ok, q} = Info.get(quest_id)
    Enum.find(q.objectives, &(&1.id == id))
  end

  describe "reports 1511, 1513, 1543, 756: Expedition: They Came from Fragment Zero! (10126)" do
    test "the expedition's event succeeding does the quest's step" do
      {info, _out} = PlayerQuests.objective(info(10_126, [0]), @complete_event, 680)
      assert progress(info, 10_126) == [1]
    end

    test "walking past the Deradune transport (its marker in another world) does not" do
      refute ObjectiveRules.location_objective?(objective(10_126, 19_344))
      {info, _} = PlayerQuests.moved(info(10_126, [0]), 22, @deradune_transport)
      assert progress(info, 10_126) == [0]
    end

    test "blast radius: the in-instance expedition quests whose step has no place in the event's world" do
      # Infestation (10127, event 95: marker 16586 in world 51) and Space Madness (10128, event 390: no marker) are the
      # same shape; Deep Space Exploration's steps (10130, 10131) have markers in the instance's world 2188 and stay places.
      # Rage Logic (6837, 12547) and Evil from the Ether (10114, 19332) are found by their title.
      assert ObjectiveRules.event_success_objectives() == %{
               19_343 => 108,
               12_547 => 214,
               19_332 => 781,
               19_344 => 680,
               19_346 => 95,
               19_348 => 390
             }
    end
  end

  # "Expedition: Outpost M-13" (10125) did not move when the run was won: its WorldZone 1184 lies inside 2014, inside
  # 1582 (Asteroid Surface), event 108's, so the zones never matched. Its one step, 19343 "Save Outpost M-13", is an
  # ActivateEntity with no data and markers only in Deradune (world 22: 22151, 41092), the same shape as 19344.
  describe "Expedition: Outpost M-13 (10125)" do
    test "event 108 succeeding does 19343" do
      {info, _out} = PlayerQuests.objective(info(10_125, [0]), @complete_event, 108)
      assert progress(info, 10_125) == [1]
    end

    test "another expedition's success does not" do
      {info, _out} = PlayerQuests.objective(info(10_125, [0]), @complete_event, 680)
      assert progress(info, 10_125) == [0]
    end
  end

  # The quests of WorldZone 203, whose step names Axiom (Creature2 32326), Rage Logic's normal boss.
  describe "Expedition: Evil from the Ether! (10114) and Expedition: Rage Logic (6837)" do
    test "each is done by the event that ends its own expedition, and by no other" do
      for {quest, own, others} <- [{10_114, 781, [213, 214, 680]}, {6837, 214, [213, 781, 680]}] do
        {info, _out} = PlayerQuests.objective(info(quest, [0]), @complete_event, own)
        assert progress(info, quest) == [1]

        for other <- others do
          {info, _out} = PlayerQuests.objective(info(quest, [0]), @complete_event, other)
          assert progress(info, quest) == [0], "#{quest} by event #{other}"
        end
      end
    end

    test "Axiom's death does not do 10114" do
      for axiom <- [32_326, 69_099] do
        groups = MapSet.new(Relations.target_groups(axiom))
        refute ObjectiveRules.matches?(objective(10_114, 19_332), {:kill, axiom}, groups)
      end
    end
  end

  # Review 8: Infestation's event (95) has never succeeded in production (6 runs, all reset), and the walk past its
  # marker is the only route that ever completed 10127 (5 completions, 8 holders at 0). Until a success is shown, its
  # step keeps the marker as well as the event's success, so no holder is worse off.
  describe "review 8: Infestation (10127) keeps its walk-past" do
    # WorldLocation2 16586 (world 51, WorldZone 984): 19346's marker, beside the giver Tolben.
    @infestation_marker {5827.19, -861.4, -2292.88}

    test "walking past 16586 still does 19346" do
      assert ObjectiveRules.location_objective?(objective(10_127, 19_346))
      {info, _} = PlayerQuests.moved(info(10_127, [0]), 51, @infestation_marker)
      assert progress(info, 10_127) == [1]
    end

    test "and event 95's success does it too" do
      {info, _} = PlayerQuests.objective(info(10_127, [0]), @complete_event, 95)
      assert progress(info, 10_127) == [1]
    end
  end

  describe "controls" do
    test "another event's success does not do it" do
      {info, _} = PlayerQuests.objective(info(10_126, [0]), @complete_event, 95)
      assert progress(info, 10_126) == [0]
    end

    test "a CompleteEvent objective is still done by the event with its number (Here They Come 5655, event 163)" do
      {:ok, q} = Info.get(5655)
      start = for o <- q.objectives, do: if(o.type == @complete_event and o.data == 163, do: 0, else: Info.max_progress(o))
      index = Enum.find_index(q.objectives, &(&1.type == @complete_event and &1.data == 163))
      {info, _} = PlayerQuests.objective(info(5655, start), @complete_event, 163)
      assert Enum.at(progress(info, 5655), index) == 1
    end

    test "Deep Space Exploration's first step keeps its place in the instance" do
      assert ObjectiveRules.location_objective?(objective(10_130, 19_351))
    end
  end
end
