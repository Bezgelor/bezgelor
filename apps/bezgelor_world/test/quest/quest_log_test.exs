defmodule BezgelorWorld.Quest.QuestLogTest do
  @moduledoc """
  The NexusForever QuestManager port against real client data: "Reporting for
  Duty" (3480), the first Exile quest in Northern Wilds. Commander Durek (11061)
  gives it; Deadeye Brightland (11063) receives it. Objectives: free 3 Trapped
  Survivors (SucceedCSI 12, creature 11070) and kill 8 yetis (KillTargetGroups 8,
  TargetGroup 1463).
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorProtocol.Packets.World.{ServerQuestObjectiveUpdate, ServerQuestStateChange}
  alias BezgelorWorld.Quest.{Communicator, Experience, Info, QuestLog, Relations}

  @quest 3480
  @durek 11061
  @brightland 11063
  @exile 167
  @dominion 166

  defp ctx(overrides \\ %{}) do
    Map.merge(
      %{
        visible_creatures: MapSet.new([@durek]),
        level: 1,
        race: 1,
        class: 1,
        faction: @exile,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: ~U[2026-10-10 12:00:00Z]
      },
      overrides
    )
  end

  defp accepted do
    {:ok, log, _} = QuestLog.accept(QuestLog.new(), @quest, ctx())
    log
  end

  defp sent(events), do: for({:send, packet} <- events, do: packet)

  test "quest data: givers, receivers, target groups and rewards" do
    assert @durek in Relations.givers(@quest)
    assert @brightland in Relations.receivers(@quest)
    # Yeti Snowstalker (11945) is in the yeti target group.
    assert 1463 in Relations.target_groups(11945)

    {:ok, info} = Info.get(@quest)

    assert [%{type: 12, data: 11070, count: 3}, %{type: 8, data: 1463, count: 8}] =
             info.objectives

    # Quest2Difficulty 3 (x1.0) * XpPerLevel[3].BaseQuestXpPerLevel 152
    assert Info.reward_experience(info) == 152
    # 3 ^ GameFormula[530] 1.93 * CashRewardMultiplier 10
    assert Info.reward_money(info) == 83
  end

  test "money is paid to the nearest credit, as the retail servers' chat has it" do
    # 25 ^ 1.93 = 498.912: x15 is 7483.68 (retail: 74 silver, 84 copper), x10 is 4989.12 (49 silver, 89 copper).
    # 7155 is 3552.49976 in single precision (its archived amount is 3552) and would be 3553 in double precision.
    for {quest, money} <- [{5588, 7484}, {5587, 7484}, {5544, 4989}, {7155, 3552}] do
      {:ok, info} = Info.get(quest)
      assert {quest, Info.reward_money(info)} == {quest, money}
    end
  end

  describe "accept (QuestAdd)" do
    test "a conversation quest needs a visible quest giver" do
      # 3486 is a type 0 quest with a giver; @quest itself is a task (type 11),
      # which the client offers from its zone list and never needs one (below).
      assert {:error, :no_quest_giver} =
               QuestLog.accept(
                 QuestLog.new(),
                 3486,
                 ctx(%{visible_creatures: MapSet.new(), level: 3})
               )
    end

    test "no contract from the Contract Board is handed out yet, and the refusal is not about a giver" do
      contracts =
        for %{type: 13} = row <- BezgelorData.Store.list(:quests),
            do: Map.get(row, :id) || Map.get(row, :ID)

      assert length(contracts) == 55

      for id <- contracts do
        assert {:error, :contracts_not_available} =
                 QuestLog.accept(QuestLog.new(), id, ctx(%{level: 50})),
               "#{id}"
      end
    end

    test "a task quest (type 11) needs no giver: the client offers it itself (8928, bez-996)" do
      # "The Dominion Legions" (Mondo's Beachhead): no Creature2 gives it and
      # no communicator call delivers it; the client's zone task list shows
      # it and the player accepts directly.
      assert {:ok, info} = Info.get(8928)
      assert [] = Relations.givers(8928)
      assert false == Communicator.delivered?(8928)

      assert {:ok, log, _} =
               QuestLog.accept(
                 QuestLog.new(),
                 8928,
                 ctx(%{visible_creatures: MapSet.new(), faction: @dominion, level: 3})
               )

      assert QuestLog.quest_state(log, 8928) in [
               QuestLog.state(:accepted),
               QuestLog.state(:achieved)
             ]
    end

    test "checks the faction prerequisite" do
      assert {:error, :prerequisites} =
               QuestLog.accept(QuestLog.new(), @quest, ctx(%{faction: @dominion}))
    end

    test "tracks the quest, sets it Accepted and saves it" do
      {:ok, log, events} = QuestLog.accept(QuestLog.new(), @quest, ctx())

      assert [%ServerQuestStateChange{quest_id: @quest, state: 1, quest_objective_id: 0}] =
               sent(events)

      assert [{:save, %{id: @quest, state: 1, flags: 0x02, objectives: [0, 0]}}] =
               for({:save, _} = e <- events, do: e)

      assert QuestLog.quest_state(log, @quest) == 1
    end

    test "refuses a quest already in progress or completed" do
      log = accepted()
      assert {:error, :already_in_progress} = QuestLog.accept(log, @quest, ctx())

      completed = put_in(log.quests[@quest].state, 3)
      assert {:error, :already_completed} = QuestLog.accept(completed, @quest, ctx())
    end
  end

  describe "objectives" do
    test "yeti kills progress the dynamic objective in per mille" do
      {:ok, log, events} = QuestLog.objective_update(accepted(), 8, 1463, 1)

      assert [%ServerQuestObjectiveUpdate{quest_id: @quest, objective_index: 1, completed: 125}] =
               sent(events)

      log =
        Enum.reduce(2..8, log, fn n, log ->
          {:ok, log, events} = QuestLog.objective_update(log, 8, 1463, 1)
          assert [%ServerQuestObjectiveUpdate{completed: completed}] = sent(events)
          assert completed == n * 125
          log
        end)

      # Complete, but the survivors aren't freed yet.
      assert log.quests[@quest].objectives == [0, 1000]
      assert QuestLog.quest_state(log, @quest) == 1
      {:ok, ^log, []} = QuestLog.objective_update(log, 8, 1463, 1)
    end

    test "unrelated objectives and quests don't progress" do
      log = accepted()
      assert {:ok, ^log, []} = QuestLog.objective_update(log, 2, 11945, 1)
      assert {:ok, ^log, []} = QuestLog.objective_update(log, 8, 9999, 1)
    end

    test "all objectives done: Achieved" do
      {:ok, log, _} = QuestLog.objective_update(accepted(), 8, 1463, 8)
      {:ok, log, _} = QuestLog.objective_update(log, 12, 11070, 2)
      {:ok, _log, events} = QuestLog.objective_update(log, 12, 11070, 1)

      assert [
               %ServerQuestObjectiveUpdate{objective_index: 0, completed: 3},
               %ServerQuestStateChange{quest_id: @quest, state: 2}
             ] = sent(events)

      assert {:save, %{state: 2}} = List.last(events)
    end

    # Deviation from NexusForever (which reaches 999 and never completes).
    test "a 3-kill dynamic objective completes on the third kill" do
      # 4969 "A Hidden Threat": kill 3 of TargetGroup 1895 (Stonefists).
      log = QuestLog.new([%{id: 4969, state: 1, flags: 2, objectives: [0]}])

      progress =
        for _ <- 1..3, reduce: {log, []} do
          {log, acc} ->
            {:ok, log, events} = QuestLog.objective_update(log, 8, 1895, 1)
            [%ServerQuestObjectiveUpdate{completed: c} | _] = sent(events)
            {log, acc ++ [c]}
        end

      assert {log, [333, 666, 1000]} = progress
      assert QuestLog.quest_state(log, 4969) == 2
    end
  end

  describe "complete (QuestComplete)" do
    defp achieved do
      {:ok, log, _} = QuestLog.objective_update(accepted(), 8, 1463, 8)
      {:ok, log, _} = QuestLog.objective_update(log, 12, 11070, 3)
      log
    end

    test "needs Achieved and a visible receiver" do
      receiver = ctx(%{visible_creatures: MapSet.new([@brightland])})
      assert {:error, :not_achieved} = QuestLog.complete(accepted(), @quest, 0, false, receiver)
      assert {:error, :no_quest_receiver} = QuestLog.complete(achieved(), @quest, 0, false, ctx())
      # 3480 can't be completed from the communicator (no flag 0x08).
      assert {:error, :no_communicator} = QuestLog.complete(achieved(), @quest, 0, true, ctx())
    end

    test "a quest closed by its own call is handed in by communicator (Quest2 flag 0x10000)" do
      # 3673 "Contact with Thayd" (call 1281), 5604 "Tactical Demolitions" (call 4501) and 6650
      # "Scientific Method" (call 3168) have flag 0x10000, not 0x08: the client's hand-in button on the
      # call sends ClientQuestComplete with the communicator bit, and it was refused.
      for quest_id <- [3673, 5604, 6650] do
        {:ok, info} = Info.get(quest_id)
        assert Info.call_turn_in?(info)
        refute Info.communicator_received?(info)

        log =
          QuestLog.new([
            %{
              id: quest_id,
              state: 2,
              flags: 0,
              objectives: List.duplicate(0, length(info.objectives))
            }
          ])

        assert {:ok, log, _events} = QuestLog.complete(log, quest_id, 0, true, ctx())
        assert QuestLog.quest_state(log, quest_id) == 3
      end
    end

    test "a quest with no call to close it is still refused by communicator" do
      # 3480 has neither flag; only the 31 quests with flag 0x10000 are handed in from a call.
      {:ok, info} = Info.get(@quest)
      refute Info.call_turn_in?(info)
    end

    test "rewards experience and credits, then Completed" do
      receiver = ctx(%{visible_creatures: MapSet.new([@brightland])})
      {:ok, log, events} = QuestLog.complete(achieved(), @quest, 0, false, receiver)

      assert [
               {:xp, 152, 3},
               {:currency, 1, 83},
               {:send, %ServerQuestStateChange{quest_id: @quest, state: 3}},
               {:complete, %{id: @quest, state: 3, reset: nil}}
             ] = events

      assert QuestLog.quest_state(log, @quest) == 3
      assert {:error, :already_completed} = QuestLog.accept(log, @quest, ctx())
    end

    test "a Completed quest with flag 0x20 can be taken again, as the client offers it" do
      # "Mining Opportunity" (5284, flags 0x21: auto-complete and 0x20, no repeat period), given
      # by "Loftite" Pike (21146) in Algoroc. The client's FUN_140552490 lets a Completed quest
      # with flag 0x20 through, so Pike shows it again; the server refused the accept with
      # "You have already finished this quest" (report 603).
      {:ok, info} = Info.get(5284)
      assert Info.retakeable?(info) and Info.repeat_period(info) == 0
      assert Info.auto_complete?(info)

      pike = ctx(%{visible_creatures: MapSet.new([21146]), level: 9})
      {:ok, log, _} = QuestLog.complete(QuestLog.new(), 5284, 0, false, pike)
      assert QuestLog.quest_state(log, 5284) == 3

      assert {:ok, log, events} = QuestLog.accept(log, 5284, pike)
      assert [%ServerQuestStateChange{quest_id: 5284, state: 1} | _] = sent(events)
      assert {:ok, log, _} = QuestLog.complete(log, 5284, 0, false, pike)
      assert QuestLog.quest_state(log, 5284) == 3

      # 3480 has neither flag 0x20 nor a period: still refused once done.
      {:ok, plain} = Info.get(@quest)
      refute Info.take_again?(plain)
    end

    test "a quest that is only a click is completed again by each click, and pays nothing" do
      # "Mining Opportunity" (5284, flags 0x21): the client sends every click on "Loftite" Pike's answer as
      # ClientQuestComplete, also once the quest is Completed (vm1, 2026-12-10), and on film each one is
      # "Quest Completed: Mining Opportunity" and starts Pikefall Expedition again.
      {:ok, info} = Info.get(5284)
      assert Info.one_click?(info)

      pike = ctx(%{visible_creatures: MapSet.new([21146]), level: 9})
      {:ok, log, _} = QuestLog.complete(QuestLog.new(), 5284, 0, false, pike)
      assert QuestLog.quest_state(log, 5284) == 3

      assert {:ok, again, events} = QuestLog.complete(log, 5284, 0, false, pike)
      assert QuestLog.quest_state(again, 5284) == 3
      # (what the zone's scripts hear of it by)
      assert QuestLog.completed_again?(log.quests[5284], again.quests[5284])
      refute QuestLog.completed_again?(again.quests[5284], again.quests[5284])
      # Told as Completed only: no "Quest Accepted" line.
      assert for(%ServerQuestStateChange{state: s} <- sent(events), do: s) == [3]
      refute Enum.any?(events, &(elem(&1, 0) in [:xp, :currency, :item, :reputation]))
    end

    test "the other quests that are only a click are read the same way" do
      # The two that are refused to the members of events 222 and 224.
      for id <- [6967, 7044] do
        {:ok, info} = Info.get(id)
        assert Info.one_click?(info), "#{id}"
      end

      # The scrap exchanges of creature 29830 take an item: another turn-in is refused.
      for id <- [6565, 6569, 6570] do
        {:ok, info} = Info.get(id)
        refute Info.one_click?(info), "#{id}"
        done = QuestLog.new([%{id: id, state: 3, flags: 0, objectives: []}])
        giver = ctx(%{visible_creatures: MapSet.new([29_830]), level: 50})
        assert {:error, :already_completed} = QuestLog.complete(done, id, 0, false, giver)
      end

      # 7044 "What is going on here?", completed twice in a row.
      giver =
        ctx(%{
          visible_creatures: MapSet.new(Relations.receivers(7044) ++ Relations.givers(7044)),
          level: 50
        })

      {:ok, log, _} = QuestLog.complete(QuestLog.new(), 7044, 0, false, giver)
      assert {:ok, again, _} = QuestLog.complete(log, 7044, 0, false, giver)
      assert QuestLog.completed_again?(log.quests[7044], again.quests[7044])
    end

    test "a turn-in of any other Completed quest does not take it again" do
      # 8961 pays, and a turn-in that took it again would pay each time.
      {:ok, info} = Info.get(8961)
      assert Info.auto_complete?(info)
      refute Info.one_click?(info)

      nooks = ctx(%{visible_creatures: MapSet.new([50974])})
      {:ok, log, _} = QuestLog.complete(QuestLog.new(), 8961, 0, false, nooks)
      assert {:error, :already_completed} = QuestLog.complete(log, 8961, 0, false, nooks)
    end

    test "an auto-complete quest is completed straight from the giver" do
      # 8961 "Wreckage Refuge": auto-complete (flag 0x01), no objectives, given
      # and received by Nooks Barkbiter (50974).
      nooks = ctx(%{visible_creatures: MapSet.new([50974])})
      {:ok, log, events} = QuestLog.complete(QuestLog.new(), 8961, 0, false, nooks)

      assert [1, 2, 3] = for(%ServerQuestStateChange{state: s} <- sent(events), do: s)
      # Quest2Difficulty 2 (x0.5) * 152; 3 ^ 1.93 * 2.5 = 20.83
      assert {:xp, 76, 3} in events
      assert {:currency, 1, 21} in events
      assert QuestLog.quest_state(log, 8961) == 3
    end

    test "only a choice counts as the chosen reward" do
      # 6837: one of four items to choose from (flags 3), and 4 of item 71833 for everybody (flags 0).
      {:ok, info} = Info.get(6837)
      log = QuestLog.new([%{id: 6837, state: 2, flags: 0, objectives: List.duplicate(0, length(info.objectives))}])

      items = fn reward ->
        {:ok, _log, events} = QuestLog.complete(log, 6837, reward, false, ctx(%{scripted: true}))
        for {:item, item_id, count} <- events, do: {item_id, count}
      end

      assert items.(4896) == [{71_833, 4}, {26_333, 1}]
      assert items.(6984) == [{71_833, 4}]
      assert items.(0) == [{71_833, 4}]
    end

    test "rejects an unknown reward choice" do
      receiver = ctx(%{visible_creatures: MapSet.new([@brightland])})
      assert {:error, :invalid_reward} = QuestLog.complete(achieved(), @quest, 1, false, receiver)
    end
  end

  test "abandon: Abandoned, deleted, and can be accepted again" do
    # "The Tower" (3667): no communicator call delivers it.
    log = QuestLog.new([%{id: 3667, state: 1, flags: 2, objectives: [0]}])
    {:ok, log, events} = QuestLog.abandon(log, 3667)
    assert [%ServerQuestStateChange{quest_id: 3667, state: 6}] = sent(events)
    assert {:delete, 3667} in events
    assert QuestLog.quest_state(log, 3667) == nil
    assert {:error, :not_found} = QuestLog.abandon(log, 3667)
  end

  test "abandon takes back the items the quest pushed (they would fill the bags for good)" do
    # 3484 pushes item 6476 on accept.
    {:ok, info} = Info.get(3484)
    assert [{6476, 1}] = Info.pushed_items(info)
    {:ok, log, _} = QuestLog.add(QuestLog.new(), info)
    {:ok, _log, events} = QuestLog.abandon(log, 3484)
    assert {:take_item, 6476, 1} in events
  end

  test "abandoning a quest that was only mentioned takes no items back" do
    log = QuestLog.new([%{id: 3484, state: 5, flags: 0, objectives: [0]}])
    {:ok, _log, events} = QuestLog.abandon(log, 3484)
    refute Enum.any?(events, &match?({:take_item, _, _}, &1))
  end

  test "abandon a quest a communicator call delivers: back to Mentioned, accepted again" do
    # Calls 1293 / 7057 deliver "Reporting for Duty" (NexusForever QuestAbandon).
    {:ok, log, events} = QuestLog.abandon(accepted(), @quest)
    assert [%ServerQuestStateChange{quest_id: @quest, state: 5}] = sent(events)
    assert [{:save, %{state: 5, objectives: [0, 0]}}] = for({:save, _} = e <- events, do: e)
    assert QuestLog.quest_state(log, @quest) == 5
    # Mentioned: accepted without a quest giver in sight.
    assert {:ok, log, _} = QuestLog.accept(log, @quest, ctx(%{visible_creatures: MapSet.new()}))
    assert QuestLog.quest_state(log, @quest) == 1
  end

  describe "set_ignored (ClientQuestSetIgnore: the red X on a call)" do
    test "a Mentioned quest becomes Ignored, is saved, and the client is told" do
      log = QuestLog.new([%{id: @quest, state: 5, flags: 0, objectives: [0, 0]}])
      {:ok, log, events} = QuestLog.set_ignored(log, @quest, true)

      assert [%ServerQuestStateChange{quest_id: @quest, state: 7}] = sent(events)
      assert [{:save, %{id: @quest, state: 7}}] = for({:save, _} = e <- events, do: e)
      assert QuestLog.quest_state(log, @quest) == 7
      assert %{inactive: [%{quest_id: @quest, state: 7}]} = QuestLog.init_packet(log)
    end

    test "a quest the player does not have (the client's Abandoned) can be hidden too" do
      {:ok, log, events} = QuestLog.set_ignored(QuestLog.new(), @quest, true)
      assert [%ServerQuestStateChange{quest_id: @quest, state: 7}] = sent(events)
      assert QuestLog.quest_state(log, @quest) == 7
    end

    test "Unignore makes it Mentioned again, so the call can be answered" do
      log = QuestLog.new([%{id: @quest, state: 7, flags: 0, objectives: [0, 0]}])
      {:ok, log, events} = QuestLog.set_ignored(log, @quest, false)

      assert [%ServerQuestStateChange{quest_id: @quest, state: 5}] = sent(events)
      assert {:ok, _, _} = QuestLog.accept(log, @quest, ctx(%{visible_creatures: MapSet.new()}))
    end

    test "nothing to do when the state is already the one asked for" do
      ignored = QuestLog.new([%{id: @quest, state: 7, flags: 0, objectives: [0, 0]}])
      assert {:ok, ^ignored, []} = QuestLog.set_ignored(ignored, @quest, true)
      mentioned = QuestLog.new([%{id: @quest, state: 5, flags: 0, objectives: [0, 0]}])
      assert {:ok, ^mentioned, []} = QuestLog.set_ignored(mentioned, @quest, false)
    end

    # 3667 "The Tower" has a quest giver (Deadeye Brightland) and no call delivers it.
    test "unhiding returns a quest to the state it had before: one no call offers is Abandoned again" do
      refute Communicator.delivered?(3667)
      assert @brightland in Relations.givers(3667)
      done = [%{id: 3479, state: 3, reset: nil}, %{id: 3480, state: 3, reset: nil}]
      far = ctx(%{visible_creatures: MapSet.new()})

      assert {:error, :not_offered} = QuestLog.mention(QuestLog.new(done), 3667)

      # Hidden after it was abandoned (the client keeps it in the log as Abandoned), then unhidden: it
      # goes back to Abandoned, not Mentioned.
      {:ok, hidden, _} = QuestLog.set_ignored(QuestLog.new(done), 3667, true)
      assert QuestLog.quest_state(hidden, 3667) == 7
      {:ok, log, events} = QuestLog.set_ignored(hidden, 3667, false)
      assert [%ServerQuestStateChange{quest_id: 3667, state: 6}] = sent(events)
      assert {:delete, 3667} in events
      assert QuestLog.quest_state(log, 3667) == nil
      assert {:error, :no_quest_giver} = QuestLog.accept(log, 3667, far)

      # Mentioned counts only for a quest a call offers.
      mentioned = QuestLog.new(done ++ [%{id: 3667, state: 5, flags: 0, objectives: [0]}])
      assert {:error, :no_quest_giver} = QuestLog.accept(mentioned, 3667, far)

      # At the giver it is accepted as before.
      near = ctx(%{visible_creatures: MapSet.new([@brightland])})
      assert {:ok, _, _} = QuestLog.accept(log, 3667, near)
    end

    test "a quest in progress or Completed is left alone" do
      assert {:error, :not_found} = QuestLog.set_ignored(accepted(), @quest, true)
      done = QuestLog.new([%{id: @quest, state: 3, reset: nil}])
      assert {:error, :not_found} = QuestLog.set_ignored(done, @quest, true)
      assert {:error, :not_found} = QuestLog.set_ignored(QuestLog.new(), @quest, false)
    end
  end

  test "track toggles QuestStateFlags Tracked" do
    {:ok, log, [{:save, %{flags: 0}}]} = QuestLog.track(accepted(), @quest, false)
    {:ok, _log, [{:save, %{flags: 2}}]} = QuestLog.track(log, @quest, true)
  end

  test "prerequisite quests" do
    # 3667 "The Tower" needs both 3479 and 3480 completed (Deadeye Brightland gives it).
    ctx = ctx(%{visible_creatures: MapSet.new([@brightland])})
    assert {:error, :prerequisites} = QuestLog.accept(QuestLog.new(), 3667, ctx)

    log = QuestLog.new([%{id: 3479, state: 3}, %{id: 3480, state: 3}])
    assert {:ok, _, _} = QuestLog.accept(log, 3667, ctx)
  end

  test "ServerQuestInit lists completed, inactive and active quests" do
    log =
      QuestLog.new([
        %{id: 3479, state: 3, reset: nil},
        %{id: 3480, state: 1, flags: 2, objectives: [1, 375]},
        %{id: 3670, state: 4}
      ])

    packet = QuestLog.init_packet(log)
    assert packet.completed == [%{quest_id: 3479, completed_today: false}]
    assert packet.inactive == [%{quest_id: 3670, state: 4}]

    assert packet.active == [
             %{
               quest_id: 3480,
               state: 1,
               quest_objective_id: 0,
               flags: 2,
               objectives: [1, 375],
               timer: 0
             }
           ]
  end

  test "ServerQuestInit flags carry an ObjectiveNComplete bit for each objective that is done" do
    # Report 33: after a relog the client took Flags as the objectives' completion mask, so a
    # done kill objective (full progress, bit clear) kept its targets' quest marker.
    flags = fn objectives ->
      [%{flags: flags}] =
        QuestLog.init_packet(
          QuestLog.new([%{id: 3480, state: 1, flags: 2, objectives: objectives}])
        ).active

      flags
    end

    assert flags.([1, 375]) == 0x02
    assert flags.([3, 375]) == (0x02 ||| 0x04)
    assert flags.([1, 1000]) == (0x02 ||| 0x08)
    assert flags.([3, 1000]) == (0x02 ||| 0x04 ||| 0x08)

    [%{flags: achieved}] =
      QuestLog.init_packet(QuestLog.new([%{id: 3480, state: 2, flags: 0, objectives: [3, 1000]}])).active

    assert achieved == (0x04 ||| 0x08)
  end

  test "ServerQuestInit carries a seed that is new with each quest day, so the rotating quests change" do
    seed = fn now -> QuestLog.init_packet(QuestLog.new(), now).daily_random_seed end

    # One quest day runs from 10:00 UTC to 10:00 UTC.
    assert seed.(~U[2026-10-10 10:00:00Z]) == seed.(~U[2026-10-11 09:59:59Z])
    refute seed.(~U[2026-10-11 09:59:59Z]) == seed.(~U[2026-10-11 10:00:00Z])

    # The client draws a group from its id plus the seed: no two days may be as close as two group ids, or a group
    # would repeat its neighbour's draw of the day before.
    seeds = for day <- 0..364, do: seed.(DateTime.add(~U[2026-10-10 12:00:00Z], day, :day))
    assert Enum.all?(seeds, &(&1 in 1..0xFFFF_FFFF))
    gaps = seeds |> Enum.zip(tl(seeds)) |> Enum.map(fn {a, b} -> abs(a - b) end)
    assert Enum.min(gaps) > 100
  end

  test "the number the client got at login stays the log's, past the reset and through changes" do
    login = QuestLog.daily_seed(~U[2026-10-10 12:00:00Z])
    later = ~U[2026-10-11 12:00:00Z]
    log = %{QuestLog.new() | seed: login}

    refute QuestLog.daily_seed(later) == login
    assert QuestLog.seed(log, later) == login
    assert QuestLog.init_packet(log, later).daily_random_seed == login

    {:ok, log, _} = QuestLog.accept(log, @quest, ctx())
    assert QuestLog.seed(log, later) == login

    # Without one, the day's; 0 is a number like any other.
    assert QuestLog.seed(QuestLog.new(), later) == QuestLog.daily_seed(later)
    assert QuestLog.seed(%{log | seed: 0}, later) == 0
  end

  test "daily and weekly resets at 10:00 UTC" do
    assert QuestLog.next_reset(1, ~U[2026-10-10 09:00:00Z]) == ~U[2026-10-10 10:00:00Z]
    assert QuestLog.next_reset(1, ~U[2026-10-10 12:00:00Z]) == ~U[2026-10-11 10:00:00Z]
    # 2026-10-10 is a Saturday; the next Wednesday is the 14th.
    assert QuestLog.next_reset(2, ~U[2026-10-10 12:00:00Z]) == ~U[2026-10-14 10:00:00Z]
    assert QuestLog.next_reset(2, ~U[2026-10-14 09:59:59Z]) == ~U[2026-10-14 10:00:00Z]
    assert QuestLog.next_reset(2, ~U[2026-10-14 10:00:00Z]) == ~U[2026-10-21 10:00:00Z]
    assert QuestLog.next_reset(0, ~U[2026-10-10 12:00:00Z]) == nil
  end

  test "monthly resets on the 1st and yearly resets on 1 January, at 10:00 UTC" do
    assert QuestLog.next_reset(3, ~U[2026-10-10 12:00:00Z]) == ~U[2026-11-01 10:00:00Z]
    assert QuestLog.next_reset(3, ~U[2026-11-01 09:59:59Z]) == ~U[2026-11-01 10:00:00Z]
    assert QuestLog.next_reset(3, ~U[2026-11-01 10:00:00Z]) == ~U[2026-12-01 10:00:00Z]
    assert QuestLog.next_reset(3, ~U[2026-12-31 23:00:00Z]) == ~U[2027-01-01 10:00:00Z]

    assert QuestLog.next_reset(4, ~U[2026-10-10 12:00:00Z]) == ~U[2027-01-01 10:00:00Z]
    assert QuestLog.next_reset(4, ~U[2027-01-01 09:00:00Z]) == ~U[2027-01-01 10:00:00Z]
    assert QuestLog.next_reset(4, ~U[2027-01-01 10:00:00Z]) == ~U[2028-01-01 10:00:00Z]
  end

  test "every repeat period of the client's quests has a reset" do
    periods = for q <- BezgelorData.Store.list(:quests), do: Map.get(q, :questRepeatPeriodEnum, 0)

    for period <- periods |> Enum.uniq() |> Enum.reject(&(&1 == 0)) do
      assert %DateTime{} = QuestLog.next_reset(period, ~U[2026-10-10 12:00:00Z])
    end
  end

  describe "Experience.grant (XpManager.GrantXp)" do
    test "quest experience without bonuses" do
      assert %{packet: packet, level: 1, total_xp: 152, levels_gained: []} =
               Experience.grant(1, 0, 152, 3)

      assert packet.total_xp_gained == 152 and packet.rest_xp_amount == 0 and packet.reason == 3
    end

    test "levels up at XpPerLevel.MinXpForLevel, possibly several times" do
      # Level 2 at 655, level 3 at 1710.
      assert %{level: 2, levels_gained: [2]} = Experience.grant(1, 600, 100, 3)
      assert %{level: 3, levels_gained: [2, 3], total_xp: 2000} = Experience.grant(1, 0, 2000, 3)
    end

    test "creature kills get the 50% rest bonus out of the rested pool; level 50 gets nothing" do
      assert %{packet: %{total_xp_gained: 150, rest_xp_amount: 50}} =
               Experience.grant(1, 0, 100, 2, 1_000)

      assert %{packet: %{total_xp_gained: 100, rest_xp_amount: 0}} =
               Experience.grant(1, 0, 100, 2)

      assert %{packet: nil} = Experience.grant(50, 0, 100, 3)
    end
  end
end
