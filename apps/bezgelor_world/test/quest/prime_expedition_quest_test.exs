defmodule BezgelorWorld.Quest.PrimeExpeditionQuestTest do
  @moduledoc """
  "Expedition: Prime They Came from Fragment Zero!" (9909 Exile, 9912 Dominion) is done by finishing the expedition
  on Prime (veteran) difficulty. Report 2517: a Dominion player held 9912 with its one objective, 18926 "Head to
  Fragment Zero and find the lost freighter", at 0/1 after the expedition.

  The client tables: Quest2 9912 is of type 7, in WorldZone 4618 (Fragment Zero), the WorldZone of PublicEvent 680
  (type 19, the expedition's event, world 3180). Its objective 18926 is an ActivateEntity with no TargetGroup and no
  marker whose `data` is 33406, Creature2 "[STL] e314 - Stormtalon - Veteran": a unit of Stormtalon's Lair, not of
  any expedition, which no run can use. All sixteen "Expedition: Prime" quests have that shape (the Prime dungeon quests 9843 and 9844 kill that very creature, "on Prime difficulty").
  Nothing credited the step, so the quest could not be done. MatchingGameType 82 "PRIME Expeditions - Level 50+" and
  88 "PRIME 0 Scaled Expeditions" run these maps at veteran difficulty (`Matching.Data.difficulty/1`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}

  @character 7701
  @prime_fragment_zero 9912
  @fragment_zero 10_126
  @event 680

  describe "the table" do
    test "the sixteen Prime expedition steps and the event that does each" do
      assert ObjectiveRules.prime_event_success_objectives() == %{
               18_922 => 680,
               18_926 => 680,
               18_932 => 108,
               18_933 => 108,
               18_934 => 95,
               18_935 => 95,
               18_936 => 214,
               18_937 => 214,
               18_938 => 390,
               18_939 => 390,
               18_940 => 447,
               18_941 => 447,
               18_942 => 446,
               18_943 => 446,
               19_326 => 781,
               19_327 => 781
             }
    end

    test "a Prime step is not a normal-mode step" do
      for step <- [18_926, 18_932, 18_933, 18_936, 18_937],
          do: refute(Map.has_key?(ObjectiveRules.event_success_objectives(), step))
    end

    test "the finder runs Outpost M-13 and Rage Logic on Prime difficulty too" do
      prime = for m <- BezgelorWorld.Matching.Data.maps(), m.veteran?, uniq: true, do: m.world_id
      assert 1319 in prime
      assert 1627 in prime
    end
  end

  describe "report 2517: the expedition's event in a zone" do
    setup do
      MemoryStore.reset(@character)

      MemoryStore.save_quest(@character, %{
        id: @prime_fragment_zero,
        state: 1,
        flags: 0,
        objectives: [0],
        reset: nil
      })

      on_exit(fn -> MemoryStore.reset(@character) end)
      :ok
    end

    test "finishing it on veteran (Prime) difficulty does 9912's step" do
      finish_event(%{kind: :expedition, difficulty: 1, prime_level: 0})
      assert progress_sent() == [{@prime_fragment_zero, 0, 1}]
    end

    test "finishing it on normal difficulty does not" do
      finish_event(%{kind: :expedition, difficulty: 0, prime_level: 0})
      refute Enum.any?(progress_sent(), &(elem(&1, 0) == @prime_fragment_zero))
    end

    test "the normal quest (10126) is still done by the normal run" do
      MemoryStore.save_quest(@character, %{
        id: @fragment_zero,
        state: 1,
        flags: 0,
        objectives: [0],
        reset: nil
      })

      finish_event(%{kind: :expedition, difficulty: 0, prime_level: 0})
      assert {@fragment_zero, 0, 1} in progress_sent()
    end
  end

  # The daily was refused though the expedition can be finished on Prime difficulty.
  describe "the two expeditions whose quests are in another zone than their event" do
    test "Outpost M-13 and Rage Logic on Prime difficulty do their quests' steps, on normal they do not" do
      for {quest, event} <- [{9915, 108}, {9916, 108}, {9919, 214}, {9920, 214}],
          difficulty <- [0, 1] do
        MemoryStore.reset(@character)
        held = %{id: quest, state: 1, flags: 0, objectives: [0], reset: nil}
        MemoryStore.save_quest(@character, held)

        finish_event(%{kind: :expedition, difficulty: difficulty, prime_level: 0}, event)

        assert {quest, difficulty, {quest, 0, 1} in progress_sent()} ==
                 {quest, difficulty, difficulty == 1}
      end

      MemoryStore.reset(@character)
    end

    test "one win does the one daily that names its expedition, not the others in the log" do
      MemoryStore.reset(@character)
      on_exit(fn -> MemoryStore.reset(@character) end)

      for quest <- [9915, 9917, 9919] do
        held = %{id: quest, state: 1, flags: 0, objectives: [0], reset: nil}
        MemoryStore.save_quest(@character, held)
      end

      finish_event(%{kind: :expedition, difficulty: 1, prime_level: 0}, 108)
      assert progress_sent() == [{9915, 0, 1}]
    end
  end

  # A zone whose only event is 680 (or `event_id`), which the player is in when it succeeds.
  defp finish_event(instance, event_id \\ @event) do
    event = %{
      "id" => event_id,
      "start" => %{"kind" => "script"},
      "anchor" => [0.0, 0.0, 0.0],
      "radius" => 40
    }

    zone =
      start_zone(
        public_events: Map.values(Definitions.parse(%{"events" => [event]})),
        instance: instance
      )

    enter(zone, connection(), position: {1.0, 0.0, 1.0})
    assert :ok = activity(zone, {:start, event_id, :gm})
    await_packet(:server_public_event_start, 3_000)
    assert :ok = activity(zone, {:stop, event_id, :success})
    await_packet(:server_public_event_end)
  end

  # The ServerQuestObjectiveUpdate packets sent in the next moment: {quest, index, progress}.
  defp progress_sent(acc \\ []) do
    receive do
      {:sent, :server_quest_objective_update, data, _} ->
        {:ok, quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
        {:ok, index, r} = PacketReader.read_uint32(r)
        {:ok, progress, _} = PacketReader.read_uint32(r)
        progress_sent([{quest, index, progress} | acc])
    after
      1_500 -> Enum.reverse(acc)
    end
  end
end
