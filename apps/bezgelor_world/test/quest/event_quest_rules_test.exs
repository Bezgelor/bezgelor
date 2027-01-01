defmodule BezgelorWorld.Quest.EventQuestRulesTest do
  @moduledoc """
  Which CompleteEvent objectives the server stands in for with their map marker (#343): an event the server does not
  run, or a defined event whose entry level is above the quest's own ("a quest never waits for content its level
  cannot enter"), or an instance's event in a world that is none of the quest's (#2020). A quest at or above an
  open-world event's level waits for the event.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}

  defp event_objective(quest_id, event_id) do
    {:ok, info} = Info.get(quest_id)

    Enum.find(info.objectives, &(&1.type == 25 and &1.data == event_id)) ||
      flunk("quest #{quest_id} names no event #{event_id}")
  end

  describe "stood in by the marker" do
    # ("A Vigilant Defense", 6648, event 293, is a quest holdout now: `BezgelorWorld.Scripts.QuestHoldouts`)
    test "the Dominion levelling quests of #343 that still use the marker" do
      for {quest, event} <- [{6890, 313}] do
        o = event_objective(quest, event)
        assert o.locations != [], "quest #{quest}: a marker"

        assert ObjectiveRules.event_stand_in?(o),
               "quest #{quest}: event #{event} is stood in for by the marker"

        assert ObjectiveRules.location_objective?(o)
        refute ObjectiveRules.paired_event?(o)
      end
    end

    # Buzzbing Onslaught (5980, event 209, an arena's) and Hold the Line (4694, event 111, Crimelords of
    # Whitevale's) are no longer ones: their steps are run by `BezgelorWorld.Scripts.BuzzbingOnslaught`
    # (PR #2197) and `BezgelorWorld.Scripts.HoldTheLine`, so the marker does not stand in for them. Nor for Artemis
    # Pinned (6271, event 234), a quest holdout.
    test "other quests that name a step of an adventure, a dungeon or an arena above their level" do
      for {quest, event} <- [{6706, 300}, {5724, 173}] do
        assert ObjectiveRules.event_stand_in?(event_objective(quest, event)),
               "quest #{quest}, event #{event}"
      end
    end

    # The numbers are holdouts' and only happen to be open-world events of other worlds too.
    # (185 is Farside's Arm a Geddon; The Fall of the Ascendancy, 5826, is a quest of Whitevale.)
    test "an open-world event of another world: Here They Come, Bubble Blockade, Overlord - Delta, The Fall of the Ascendancy" do
      for {quest, event} <- [{5655, 163}, {8889, 548}, {9487, 593}, {5826, 185}] do
        assert BezgelorWorld.PublicEvent.Definitions.get(event).id == event
        o = event_objective(quest, event)
        assert ObjectiveRules.event_stand_in?(o), "quest #{quest}, event #{event}"
        assert ObjectiveRules.location_objective?(o)
        refute ObjectiveRules.paired_event?(o)
      end
    end

    test "an open-world event above the quest's level: Sample the Brew (38) names Aggregor the Dust Eater (45)" do
      assert BezgelorWorld.PublicEvent.Definitions.get(588).id == 588
      assert ObjectiveRules.event_stand_in?(event_objective(7913, 588))
    end
  end

  test "Dark Moodie Magic waits for its holdout, not the marker, one skeleton's death or Skullcano" do
    {:ok, info} = Info.get(5501)
    [tamper, fight] = info.objectives

    assert Info.optional?(tamper)
    assert %{id: 16_341, type: 25, data: 148, count: 1, locations: [17_531]} = fight
    refute ObjectiveRules.event_stand_in?(fight)
    refute ObjectiveRules.location_objective?(fight)
    refute ObjectiveRules.matches?(fight, {:kill, 23_775}, [7690])
    refute ObjectiveRules.matches?(fight, {:kill, 23_790}, [7690])

    quest = %{id: 5501, state: 1, flags: 0, objectives: [0, 0], reset: nil}
    refute QuestLog.waiting_for_event?(%QuestLog{quests: %{5501 => quest}}, 148)
  end

  describe "an instance's event in a world that is none of the quest's (#2020)" do
    test "is stood in for by the marker at any level: the run is in another world" do
      # Field Study (39) names an event of the Hycrest Insurrection (15); Overlord quests (50) the Ultimate Protogames (50); Heresy Cubed (45) a battleground.
      for {quest, event} <- [
            {7753, 419},
            {8075, 419},
            {9493, 594},
            {9494, 595},
            {5724, 165},
            {6919, 320},
            {7095, 340},
            {7426, 367}
          ] do
        o = event_objective(quest, event)
        assert o.locations != [], "quest #{quest}: a marker"
        assert ObjectiveRules.event_stand_in?(o), "quest #{quest}, event #{event}"

        assert ObjectiveRules.location_objective?(o),
               "quest #{quest}: being at the marker does it"
      end
    end

    # (100 is also Bloodfire Arena, an open-world event of Deradune)
    test "Breaking and Entering's defend step is a holdout's, not the marker's nor the Bloodfire Arena's" do
      o = event_objective(5078, 100)
      refute ObjectiveRules.event_stand_in?(o)
      refute ObjectiveRules.location_objective?(o)
      refute ObjectiveRules.paired_event?(o)
    end

    # (422 is also Leveling the Field, a step of the Hycrest Insurrection, world 1149)
    # (339 is also a step of an instance; the flare of Frozen Dinners starts the holdout of that number)
    test "In Too Deep's, Frozen Dinners' and Stop the Scouts' defend step is a holdout's, not the marker's nor the event's of the same number" do
      for {quest, event} <- [{7670, 422}, {8127, 451}, {7068, 339}, {7069, 339}, {7464, 369}, {7468, 370}] do
        o = event_objective(quest, event)
        refute ObjectiveRules.event_stand_in?(o), "quest #{quest}"
        refute ObjectiveRules.location_objective?(o), "quest #{quest}"
      end
    end
  end

  describe "waits for the run" do
    # (that step is a quest holdout, `BezgelorData.QuestHoldouts`: the rule is asked about it without its record)
    test "an open-world event of the quest's own world, at its level: 553 for Experiment Extermination (35)" do
      o = %{event_objective(8914, 553) | id: 0}
      assert BezgelorWorld.PublicEvent.Definitions.get(553).id == 553
      refute ObjectiveRules.event_stand_in?(o)
      refute ObjectiveRules.paired_event?(o)
    end
  end

  describe "a quest that waits for an event" do
    defp log(quest_id, event_id) do
      {:ok, info} = Info.get(quest_id)

      objectives =
        for o <- info.objectives,
            do: if(o.type == 25 and o.data == event_id, do: 0, else: Info.max_progress(o))

      %QuestLog{
        quests: %{
          quest_id => %{id: quest_id, state: 1, flags: 0, objectives: objectives, reset: nil}
        }
      }
    end

    test "waiting_for_event?/2 is true while the CompleteEvent objective is open" do
      assert QuestLog.waiting_for_event?(log(5323, 139), 139)
      refute QuestLog.waiting_for_event?(log(5323, 139), 553)
      refute QuestLog.waiting_for_event?(%QuestLog{}, 139)
      refute QuestLog.waiting_for_event?(nil, 139)
    end

    test "it is false once the objective is complete" do
      {:ok, info} = Info.get(5323)
      done = for o <- info.objectives, do: Info.max_progress(o)

      full = %QuestLog{
        quests: %{5323 => %{id: 5323, state: 1, flags: 0, objectives: done, reset: nil}}
      }

      refute QuestLog.waiting_for_event?(full, 139)
    end
  end
end
