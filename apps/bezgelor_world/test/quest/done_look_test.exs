defmodule BezgelorWorld.Quest.DoneLookTest do
  @moduledoc """
  A used quest unit stays in view when the client itself shows it done (#1434, #1861).

  The client reads two things in the unit's Creature2 row: whether it still offers the unit (its
  gate `prerequisiteIdAnimState`, or the quest step `questAnimStateId`/`questAnimObjectiveIndex`),
  and which look it draws (the animation priorities, under conditions on the quest log). A unit it
  no longer offers and draws another way once its step is done is not taken from the player's view.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  # {the player's info with `quest` in `state`, the steps in `done` (index => progress) done}
  defp info(quest, state, done \\ %{}) do
    {:ok, row} = Info.get(quest)
    objectives = for i <- 0..(length(row.objectives) - 1)//1, do: Map.get(done, i, 0)

    %{
      quests:
        QuestLog.new([
          %{
            id: quest,
            state: QuestLog.state(state),
            flags: 0,
            objectives: objectives,
            reset: nil
          }
        ])
    }
  end

  describe "the client shows the unit done" do
    test "the Shadeleaf Weaver of 5796 lies wounded once interrogated; the row names the step, no gate" do
      refute PlayerQuests.done_look_shown?(info(5796, :accepted), 10_137)
      assert PlayerQuests.done_look_shown?(info(5796, :achieved, %{0 => 1}), 10_137)
      assert PlayerQuests.done_look_shown?(info(5796, :completed, %{0 => 1}), 10_137)
      refute PlayerQuests.done_look_shown?(%{}, 10_137)
    end

    test "Kendra's Prison Cage of 4799 has its look for the step that is not done, and its default for done" do
      refute PlayerQuests.done_look_shown?(info(4799, :accepted, %{0 => 10}), 17_917)
      assert PlayerQuests.done_look_shown?(info(4799, :accepted, %{0 => 10, 1 => 1}), 17_917)
    end

    test "a Soulcore Propaganda Machine of 5850 waits for the fifth: its look is the whole step's" do
      refute PlayerQuests.done_look_shown?(info(5850, :accepted), 26_168)
      assert PlayerQuests.done_look_shown?(info(5850, :achieved, %{0 => 0b11111}), 26_168)
    end

    test "a Turret Control Board of 8574 has a look for the active step (IsObjectiveActive)" do
      quest = 8574
      index = step_of(quest, 43_428)
      before = Map.new(0..index//1, &{&1, if(&1 < index, do: 1_000, else: 0)})

      refute PlayerQuests.done_look_shown?(info(quest, :accepted, before), 43_428)

      assert PlayerQuests.done_look_shown?(
               info(quest, :accepted, Map.put(before, index, 1_000)),
               43_428
             )
    end
  end

  describe "the client does not" do
    test "a Strange Panel of 6878: a done look, but the client goes on offering it" do
      refute PlayerQuests.done_look_shown?(info(6878, :accepted, %{2 => 0b11111}), 32_742)
    end

    test "a Trapped Scanbot of 5697: its look reads its checklist bit alone" do
      refute PlayerQuests.done_look_shown?(info(5697, :achieved, %{0 => 0b11111}), 25_036)
    end

    test "the Stinger of 4767: the player leaves in it" do
      refute PlayerQuests.done_look_shown?(info(4767, :achieved, %{0 => 1}), 20_169)
    end

    test "a unit without a second look" do
      # The Marauder Mine of Sweep and Clear (#999) has gone off.
      refute PlayerQuests.done_look_shown?(info(5796, :achieved, %{0 => 1}), 16_718)
    end
  end

  test "the interrogated Weaver stays in the player's view" do
    id = 64_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone = start_zone(world_id: 22, instance_id: 742_000 + System.unique_integer([:positive]))
    weaver_at = {-5607.229, -978.717, -611.17}
    assert [%{entity: %{guid: unit}}] = creatures_of(zone, 10_137, weaver_at, 0.5)

    guid =
      enter(zone, connection(),
        id: id,
        position: {-5605.5, -978.7, -611.0},
        character: [level: 7, faction_id: 166]
      )

    {:ok, _} = Instance.quest_command(zone, guid, {:add, 5796})
    :ok = Instance.activate_unit(zone, guid, unit)

    assert eventually(
             fn ->
               {w, i} = zone
               info = :sys.get_state(Instance.via_tuple(w, i)).player_info[guid]
               match?(%{objectives: [1 | _]}, info.quests.quests[5796])
             end,
             6_000
           ),
           "the interrogation did not count"

    refute_receive {:connection_message, {:hide_creature, ^unit}}, 3_000
    refute MapSet.member?(Instance.hidden_units(zone, guid), unit)
  end

  defp step_of(quest, creature_id) do
    {:ok, row} = Info.get(quest)
    Enum.find_index(row.objectives, &(&1.data == creature_id))
  end
end
