defmodule BezgelorWorld.Quest.CommunicatorCallsTest do
  @moduledoc """
  The communicator calls of the 2026-10-14 client finding (character "Tester",
  Exile Warrior level 14 in Thayd): ClientCommunicatorAction packets that
  arrive before ClientEnteredWorld (`EarlyCalls`), a server-started call that
  rang again at every ClientZoneChange (2099 "Professor Earp", delivering
  4985), and answering a missed call (a Mentioned quest) without a quest giver
  (10457, "Crafting for the Exiles in Thayd", delivered by call 7906).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{ClientActivation, Communicator, EarlyCalls, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  # The tester's id lies far above any database character's: the calls save quest state under it in the shared test
  # quest store, and a low id (1, 4) is a real test character's in a fresh database (quest_command_handler_test).
  @character_id 7_000_001

  @exile 167
  # World 51 (the Exile continent); WorldZone 1088 is inside 993 inside 29, the
  # WorldZone call 2099 is tied to.
  @world 51

  defp tester_info(overrides \\ %{}) do
    character = %{id: @character_id, level: 14, race: 1, class: 1, faction_id: @exile}
    Map.merge(%{character: character, quests: QuestLog.new()}, overrides)
  end

  defp calls(out) do
    for {:player, opcode, data} <- out, opcode == :server_communicator_message do
      {:ok, id, r} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)
      {:ok, check, _} = BezgelorProtocol.PacketReader.read_bit(r)
      {id, check}
    end
  end

  describe "EarlyCalls" do
    test "records actions, the last one per quest wins" do
      pending =
        []
        |> EarlyCalls.record(9083, true)
        |> EarlyCalls.record(9160, true)
        |> EarlyCalls.record(9083, false)

      assert pending == [{9160, true}, {9083, false}]
    end

    test "is bounded" do
      pending = Enum.reduce(1..100, [], &EarlyCalls.record(&2, &1, true))
      assert length(pending) == 32
      assert List.last(pending) == {100, true}
    end

    test "applies Mentioned and withdrawn offers to the loaded log" do
      log = QuestLog.new([%{id: 3480, state: 5}])

      # 3479 and 3480 are quests a call offers; 3667 is not.
      {log, events} = EarlyCalls.apply_to(log, [{3479, true}, {3667, true}, {3480, false}])

      assert QuestLog.quest_state(log, 3479) == 5
      assert QuestLog.quest_state(log, 3667) == nil
      assert QuestLog.quest_state(log, 3480) == nil

      assert [
               {:send, %{quest_id: 3479, state: 5}},
               {:save, %{id: 3479, state: 5}},
               {:delete, 3480}
             ] = events
    end

    test "leaves a quest the player already has alone, and skips an unknown quest" do
      log = QuestLog.new([%{id: 3480, state: 1, flags: 2, objectives: [0, 0]}])
      {log, events} = EarlyCalls.apply_to(log, [{3480, true}, {32_000, true}])

      assert QuestLog.quest_state(log, 3480) == 1
      assert events == []
    end

    test "the Mentioned quests are in the ServerQuestInit" do
      {log, _} = EarlyCalls.apply_to(QuestLog.new(), [{3480, true}])
      assert %{inactive: [%{quest_id: 3480, state: 5}], active: [], completed: []} = QuestLog.init_packet(log)
    end
  end

  describe "server-started calls" do
    test "call 2099 (delivering 4985) rings once per stay, not at every zone change" do
      info = tester_info()

      {info, out} = PlayerQuests.zone_entered(info, @world, 1088)
      assert {2099, 1} in calls(out)

      {info, out} = PlayerQuests.zone_entered(info, @world, 1089)
      refute Enum.any?(calls(out), &match?({2099, _}, &1))

      {_info, out} = PlayerQuests.zone_entered(info, @world, 1088)
      assert calls(out) == []

      # A new stay (another zone instance, a new login) rings it again.
      {_info, out} = PlayerQuests.zone_entered(tester_info(), @world, 1088)
      assert {2099, 1} in calls(out)
    end

    test "a call whose quest is Mentioned does not ring" do
      info = tester_info(%{quests: QuestLog.new([%{id: 4985, state: 5}])})
      {_info, out} = PlayerQuests.zone_entered(info, @world, 1088)
      refute Enum.any?(calls(out), &match?({2099, _}, &1))
    end

    test "the packet is ServerCommunicatorMessage with CheckConditions" do
      {_info, out} = PlayerQuests.zone_entered(tester_info(), @world, 1088)
      assert Enum.any?(out, &match?({:player, :server_communicator_message, _}, &1))
    end
  end

  describe "calls that wait on a quest in progress (Levian Bay, call 2624 delivering 5960)" do
    @dominion 166
    # 5959's chain, done.
    @before_5959 [5855, 5856, 5857, 5868, 6789, 5859, 5860]

    defp dominion_info(quests) do
      character = %{id: @character_id + 3, level: 6, race: 1, class: 1, faction_id: @dominion}
      %{character: character, quests: QuestLog.new(quests)}
    end

    defp done(ids), do: for(id <- ids, do: %{id: id, state: 3})

    defp row(id), do: Enum.find(BezgelorData.Store.list(:communicator_messages), &(&1.id == id))

    test "the quest condition is the client's (0x14043d870), not a QuestState" do
      in_progress = QuestLog.new([%{id: 5959, state: 1, objectives: [1, 0, 0, 0]}])
      untouched = QuestLog.new([%{id: 5959, state: 1, objectives: [0, 0, 0, 0]}])
      completed = QuestLog.new(done([5959]))

      # 5: objective 0 complete, 14: objective 0 not complete; only while the quest is in progress.
      assert Communicator.quest_condition?(in_progress, 5959, 5)
      refute Communicator.quest_condition?(untouched, 5959, 5)
      refute Communicator.quest_condition?(completed, 5959, 5)
      assert Communicator.quest_condition?(untouched, 5959, 14)
      refute Communicator.quest_condition?(completed, 5959, 14)
      # 12: Accepted or Achieved; 13: Achieved or Completed; 11: can be taken.
      assert Communicator.quest_condition?(untouched, 5959, 12)
      refute Communicator.quest_condition?(completed, 5959, 12)
      assert Communicator.quest_condition?(completed, 5959, 13)
      assert Communicator.quest_condition?(QuestLog.new(), 5959, 11)
      refute Communicator.quest_condition?(completed, 5959, 11)
      # Otherwise the state itself; Mentioned reads as 0 (not in the log).
      assert Communicator.quest_condition?(completed, 5959, 3)
      assert Communicator.quest_condition?(QuestLog.new([%{id: 5959, state: 5}]), 5959, 0)
      assert Communicator.quest_condition?(completed, 0, 7)
    end

    test "2624 meets the player only while objective 0 of 5959 is done and 5959 not turned in" do
      m = row(2624)
      assert %{quest00: 5959, state00: 5, questIdDelivered: 5960} = m
      player = fn log -> %{level: 6, race: 1, class: 1, faction: @dominion, log: log, meets_prerequisite: fn _ -> true end} end

      assert Communicator.meets?(m, player.(QuestLog.new(done(@before_5959) ++ [%{id: 5959, state: 2, objectives: [1, 1, 1, 1]}])))
      refute Communicator.meets?(m, player.(QuestLog.new(done(@before_5959 ++ [5959]))))
    end

    test "a 5959 completed without its steps would have rung 2624: prep mentions 5960" do
      info = dominion_info(done(@before_5959 ++ [5959]))

      {info, out, mentioned} = PlayerQuests.mention_missed_calls(info, 5959)
      assert mentioned == [5960]
      assert QuestLog.quest_state(info.quests, 5960) == 5
      assert Enum.any?(out, &match?({:player, :server_quest_state_change, _}, &1))

      # The ServerQuestInit of a relog carries it (inactive, Mentioned).
      assert %{quest_id: 5960, state: 5} in QuestLog.init_packet(info.quests).inactive

      # Once Mentioned (or in the log at all) there is nothing more to hear.
      assert {_, [], []} = PlayerQuests.mention_missed_calls(info, 5959)
    end

    test "a player who does not meet the delivered quest's conditions hears nothing" do
      # An Exile character: 5960 is Dominion only, so call 2624 would not have offered it.
      info = %{dominion_info(done(@before_5959 ++ [5959])) | character: %{id: @character_id, level: 6, race: 1, class: 1, faction_id: @exile}}
      assert {_, [], []} = PlayerQuests.mention_missed_calls(info, 5959)
    end

    test "the giver offers a flag-0x400 quest only once it is Mentioned (ClientActivation)" do
      quests = Map.new(@before_5959 ++ [5959], &{&1, {3, []}})
      refute {:new, 5960} in ClientActivation.dialog(26_071, quests)
      assert {:new, 5960} in ClientActivation.dialog(26_071, Map.put(quests, 5960, {5, []}))
      # 5861 has no flag 0x400: its giver offers it once 5959 is done.
      assert {:new, 5861} in ClientActivation.dialog(26_071, quests)
    end
  end

  describe "flag-0x400 quests that no call delivers (docs/research/2026-10-10-quest-objectives.md)" do
    # {quest, its Creature2 giver, its prerequisite quests}. 8944 "Ability Training 101" (Northern
    # Wilds) was off before launch: our client's CommunicatorMessages has no call for it, and the
    # designed one 1.2.1 rang was taken out with issue 986 (designed_calls_test.exs). 7016, 3618 and
    # 3664 have no text in the client and look cut. Nothing in the client but a call,
    # ServerQuestStateChange or ServerQuestInit makes a quest Mentioned.
    @undelivered [
      {8944, 54_658, []},
      {7016, 24_627, []},
      {3618, 11_921, [3617]},
      {3664, 11_921, [3504]}
    ]

    test "each carries flag 0x400 and has a giver, and no CommunicatorMessages row delivers it" do
      for {quest, giver, _} <- @undelivered do
        assert {:ok, info} = BezgelorWorld.Quest.Info.get(quest)
        assert BezgelorWorld.Quest.Info.needs_mention?(info), "#{quest}"
        assert quest in BezgelorWorld.Quest.Relations.given_by(giver), "#{quest}"
        refute Communicator.delivered?(quest), "#{quest}"
      end
    end

    test "their giver offers nothing until something makes them inactive (ClientActivation)" do
      for {quest, giver, before} <- @undelivered do
        quests = Map.new(before, &{&1, {3, []}})
        refute {:new, quest} in ClientActivation.dialog(giver, quests), "#{quest}"
        mentioned = Map.put(quests, quest, {5, []})
        assert {:new, quest} in ClientActivation.dialog(giver, mentioned), "#{quest}"
      end
    end

    test "9018, 9034 and 9166, the other three Ability Training 101 quests, each have a call" do
      for quest <- [9018, 9034, 9166], do: assert(Communicator.delivered?(quest), "#{quest}")
    end
  end

  describe "ignoring a call (ClientQuestSetIgnore: the red X in Recent Calls)" do
    test "ClientQuestSetIgnore has a handler" do
      registrations = BezgelorWorld.HandlerRegistration.registrations()
      assert {:client_quest_set_ignore, BezgelorWorld.Handler.QuestHandler.SetIgnore} in registrations
    end
  end

  # 4969, 7118, 7376 and 8909 come by a call; each was dismissed and then asked for from the quest log.
  describe "a dismissed call: the quest log's button calls the contact back" do
    @dismissed [{4969, 3}, {7118, 10}, {7376, 42}, {8909, 45}]

    test "an Ignored quest is taken with no giver in view, and is Accepted or Achieved" do
      for {quest_id, _level} <- @dismissed do
        assert {:ok, log, _events} = QuestLog.accept(dismissed(quest_id), quest_id, far(50)), "#{quest_id}"
        assert QuestLog.quest_state(log, quest_id) in [1, 2], "#{quest_id}"
      end
    end

    test "a failed one too" do
      assert {:ok, _log, _events} = QuestLog.accept(held(4969, 4), 4969, far(50))
    end

    test "the usual checks stay: level, faction, earlier quest, the quest's condition, a full log" do
      for {quest_id, level} <- @dismissed do
        assert {:error, :prerequisites} =
                 QuestLog.accept(dismissed(quest_id), quest_id, far(level - 1)),
               "#{quest_id}"
      end

      # 7376 waits for 7375.
      assert {:error, :prerequisites} = QuestLog.accept(held(7376, 7), 7376, far(50))

      unmet = %{far(50) | meets_prerequisite: fn _ -> false end}
      assert {:error, :prerequisites} = QuestLog.accept(dismissed(4969), 4969, unmet)

      full =
        Enum.reduce(1..QuestLog.max_active(), dismissed(4969), fn n, log ->
          active = %{id: 1_000_000 + n, state: 1, flags: 2, objectives: [], reset: nil}
          %{log | quests: Map.put(log.quests, active.id, active)}
        end)

      assert {:error, :prerequisites} = QuestLog.accept(full, 4969, far(50))
    end

    test "dismissing a quest that no call delivers does not let it be taken from afar" do
      refute Communicator.delivered?(3667)
      assert {:error, :no_quest_giver} = QuestLog.accept(held(3667, 7), 3667, far(50))
    end

    # "Assemble Your Crew" (9318) is a daily that a call delivers.
    test "a finished daily is taken again after its reset, not before" do
      daily = &QuestLog.new([%{quest(9318, 3) | reset: &1}])

      assert {:ok, _log, _events} =
               QuestLog.accept(daily.(~U[2026-12-20 10:00:00Z]), 9318, far(50))

      assert {:error, :not_reset} =
               QuestLog.accept(daily.(~U[2026-12-21 10:00:00Z]), 9318, far(50))

      assert {:error, :already_completed} = QuestLog.accept(held(4969, 3), 4969, far(50))
    end

    # 9201 has no step and pays a choice of Legendary gauntlets; Quest2 flag 0x20 lets it be taken again at once,
    # but its call asks for "not completed". Run over and over from afar it would be a farm.
    test "a finished quest with no period is not offered again by its call" do
      log = QuestLog.new([quest(9201, 3), quest(10_607, 3)])
      assert {:error, :no_call} = QuestLog.accept(log, 9201, far(50))

      dismissed = QuestLog.new([quest(9201, 7), quest(10_607, 3)])
      assert {:ok, _log, _events} = QuestLog.accept(dismissed, 9201, far(50))
    end

    test "a quest not in the log names what keeps its call away" do
      new = QuestLog.new()
      assert {:error, :prerequisites} = QuestLog.accept(new, 4969, far(2))
      # Nothing does: its giver is not near, or it has none (7620).
      assert {:error, :no_quest_giver} = QuestLog.accept(new, 4969, far(50))
      assert {:error, :no_call} = QuestLog.accept(new, 7620, far(50))
    end

    defp dismissed(7376), do: QuestLog.new([quest(7376, 7), quest(7375, 3)])
    defp dismissed(quest_id), do: held(quest_id, 7)

    defp held(quest_id, state), do: QuestLog.new([quest(quest_id, state)])
    defp quest(id, state), do: %{id: id, state: state, flags: 0, objectives: [], reset: nil}

    # Nobody in view, and no call open (as for a quest that is in the log).
    defp far(level) do
      %{
        visible_creatures: MapSet.new(),
        level: level,
        race: 1,
        class: 1,
        faction: @exile,
        meets_prerequisite: fn _ -> true end,
        communicator_offers?: fn _ -> false end,
        item: nil,
        now: ~U[2026-12-20 12:00:00Z]
      }
    end
  end

  describe "answering a missed call (a Mentioned quest)" do
    test "10457 is delivered by call 7906 and accepted from the call, without a quest giver" do
      assert Communicator.delivered?(10_457)

      ctx = %{
        visible_creatures: MapSet.new(),
        level: 14,
        race: 1,
        class: 1,
        faction: @exile,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: ~U[2026-10-14 22:00:00Z]
      }

      log = QuestLog.new([%{id: 10_457, state: 5}])
      assert {:ok, log, _events} = QuestLog.accept(log, 10_457, ctx)
      # It has no objectives (the crafting ones come from the tradeskill), so it
      # is Achieved at once and waits for its receiver.
      assert QuestLog.quest_state(log, 10_457) == 2
    end

    # GitHub #4164: call 2175 rings in Windward Notch (1037), and "Check on Windward Notch" (5136) asks for a player who
    # is there or has done "Calling the Arkship" (Prerequisite 7228). Answered from Windy Hollow (974), the quest was refused.
    test "5136 is taken from its call after the player has left the zone where the call rang" do
      assert Communicator.zones_rung(5136) == [1037]
      ctx = %{visible_creatures: [], unit: %{world_zone_id: 974}, now: ~U[2026-12-29 12:00:00Z]}
      character = %{id: @character_id + 1, level: 20, race: 1, class: 1, faction_id: @exile}
      on_exit(fn -> BezgelorWorld.Quest.MemoryStore.reset(character.id) end)

      called = tester_info(%{character: character, quests: QuestLog.new([%{id: 5136, state: 5}])})
      {called, _out} = PlayerQuests.accept(called, 5136, PlayerQuests.no_item(), ctx)
      assert QuestLog.quest_state(called.quests, 5136) == 1

      # Without a call the place still counts.
      uncalled = tester_info(%{character: character})
      {uncalled, _out} = PlayerQuests.accept(uncalled, 5136, PlayerQuests.no_item(), ctx)
      assert QuestLog.quest_state(uncalled.quests, 5136) == nil
    end

    # Only a quest a call delivers is Mentioned; any other is taken at its giver.
    test "a quest no call delivers is not Mentioned, and is taken at its giver" do
      # 3667 has Prerequisite 3560 (a quest state) and no call delivers it.
      refute BezgelorWorld.Quest.Communicator.delivered?(3667)
      assert {:error, :not_offered} = QuestLog.mention(QuestLog.new(), 3667)
      log = QuestLog.new([%{id: 3667, state: 5}])

      ctx = %{
        visible_creatures: MapSet.new(),
        level: 4,
        race: 1,
        class: 1,
        faction: @exile,
        meets_prerequisite: fn _ -> false end,
        item: nil,
        now: ~U[2026-12-10 12:00:00Z]
      }

      assert {:error, :no_quest_giver} = QuestLog.accept(log, 3667, ctx)
    end

    # 4939 is delivered by a call and carries a path and achievement Prerequisite (5962): answering
    # its call still needs that Prerequisite met.
    test "a call quest with a real path or achievement Prerequisite stays blocked while it is unmet" do
      assert BezgelorWorld.Quest.Communicator.delivered?(4939)
      log = QuestLog.new([%{id: 4939, state: 5}])

      ctx = %{
        visible_creatures: MapSet.new(),
        level: 4,
        race: 1,
        class: 1,
        faction: @exile,
        item: nil,
        now: ~U[2026-12-10 12:00:00Z]
      }

      assert {:error, :prerequisites} =
               QuestLog.accept(log, 4939, Map.put(ctx, :meets_prerequisite, fn _ -> false end))

      assert {:ok, _log, _events} =
               QuestLog.accept(log, 4939, Map.put(ctx, :meets_prerequisite, fn _ -> true end))
    end
  end
end
