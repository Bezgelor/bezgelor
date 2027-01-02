defmodule BezgelorWorld.Group.QuestShareTest do
  # Uses the application's Group.Manager (membership comes from its ETS table) and the
  # client's Quest2 table (questShareEnum). An invite looks up the sender's shadow mute, which reads
  # the account from the database.
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.{ServerQuestShared, ServerQuestShareResult}
  alias BezgelorWorld.Group.{Manager, QuestShare}
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{QuestLog, UncountedSteps, UnservedDailies}

  @a 9_200_001
  @b 9_200_002
  @c 9_200_003

  @now 1_000_000

  defp online(cid, name) do
    Manager.player_online(cid, %{
      name: name,
      faction: 167,
      race: 1,
      class: 1,
      sex: 0,
      level: 3,
      path: 0,
      guid: EntityId.player(cid),
      connection: self(),
      world_id: 426,
      world_zone_id: 647,
      instance_id: 1,
      position: {0.0, 0.0, 0.0},
      health: 600,
      health_max: 600
    })
  end

  setup_all do
    quests = Store.list(:quests)
    # (a quest that is no longer handed out is not shared either: Quest.UncountedSteps, Quest.UnservedDailies)
    shareable =
      Enum.find(
        quests,
        &(Map.get(&1, :questShareEnum, 0) != 0 and UncountedSteps.offerable?(&1.id) and
            not UnservedDailies.unserved?(&1.id) and not UnservedDailies.unserved_story?(&1.id))
      )

    unshareable = Enum.find(quests, &(Map.get(&1, :questShareEnum, 0) == 0))
    {:ok, quest: shareable.id, unshareable: unshareable.id}
  end

  setup do
    online(@a, "ShareA")
    online(@b, "ShareB")
    online(@c, "ShareC")
    Manager.request(:invite, [@a, "ShareB", System.monotonic_time(:millisecond)])
    Manager.sync()
    Manager.request(:invite_response, [@b, Manager.group_id(@a), true])
    Manager.sync()

    on_exit(fn ->
      for cid <- [@a, @b, @c], do: Manager.player_offline(cid)
      Manager.request(:leave, [@a, Manager.group_id(@a) || 0, true])
      Manager.sync()
    end)

    :ok
  end

  defp guid(cid), do: EntityId.player(cid)

  # A zone state: each player's quest log as `[{quest_id, state}]` (1 accepted, 3 completed).
  defp zone(players) do
    %{
      player_info:
        Map.new(players, fn {cid, quests, extra} ->
          log =
            QuestLog.new(
              for {id, state} <- quests, do: %{id: id, state: state, flags: 0, reset: nil}
            )

          {guid(cid), Map.merge(%{character: %{id: cid}, quests: log}, extra)}
        end)
    }
  end

  defp result(quest, result, unit),
    do: %ServerQuestShareResult{quest_id: quest, audience: 1, result: result, unit_id: unit}

  test "a group member without the quest is offered it, and the sharer is told", %{quest: q} do
    state = zone([{@a, [{q, 1}], %{}}, {@b, [], %{}}])
    {state, out} = QuestShare.share(state, guid(@a), q, @now)

    assert {guid(@b), %ServerQuestShared{sharer_unit_id: guid(@a), quest_id: q}} in out
    assert {guid(@a), result(q, 26, guid(@b))} in out
    assert length(out) == 2
    assert {_, _} = state.quest_shares[guid(@b)][q]
  end

  test "a member who has the quest active or completed is not offered it", %{quest: q} do
    for {held, told} <- [{1, 23}, {2, 23}, {3, 24}] do
      state = zone([{@a, [{q, 1}], %{}}, {@b, [{q, held}], %{}}])
      {state, out} = QuestShare.share(state, guid(@a), q, @now)

      assert out == [{guid(@a), result(q, told, guid(@b))}]
      assert Map.get(state, :quest_shares, %{}) == %{}
    end
  end

  test "a member whose quest is set aside is on it, and is not offered it", %{quest: q} do
    {:ok, log, _} =
      [%{id: q, state: 1, flags: 0, reset: nil}] |> QuestLog.new() |> QuestLog.set_aside(q)

    state = zone([{@a, [{q, 1}], %{}}, {@b, [], %{quests: log}}])
    {state, out} = QuestShare.share(state, guid(@a), q, @now)

    assert out == [{guid(@a), result(q, 23, guid(@b))}]
    assert Map.get(state, :quest_shares, %{}) == %{}
  end

  test "not grouped: the targeted player is offered it, nobody targeted is a 20", %{quest: q} do
    {_, out} = QuestShare.share(zone([{@c, [{q, 1}], %{}}, {@a, [], %{}}]), guid(@c), q, @now)
    assert out == [{guid(@c), result(q, 20, 0)}]

    state = zone([{@c, [{q, 1}], %{target: guid(@a)}}, {@a, [], %{}}])
    {_, out} = QuestShare.share(state, guid(@c), q, @now)
    assert {guid(@a), %ServerQuestShared{sharer_unit_id: guid(@c), quest_id: q}} in out
    assert {guid(@c), result(q, 26, guid(@a))} in out
  end

  test "a quest that cannot be shared is a 25; one not in the log is nothing",
       %{quest: q, unshareable: u} do
    {state, out} = QuestShare.share(zone([{@a, [{u, 1}], %{}}, {@b, [], %{}}]), guid(@a), u, @now)
    assert out == [{guid(@a), result(u, 25, 0)}]
    assert Map.get(state, :quest_shares, %{}) == %{}

    assert {_, []} = QuestShare.share(zone([{@a, [], %{}}, {@b, [], %{}}]), guid(@a), q, @now)
  end

  test "a live event's quest is shared only while the event is on" do
    before = Application.fetch_env(:bezgelor_world, :live_event_overrides)

    on_exit(fn ->
      case before do
        {:ok, overrides} -> Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
        :error -> Application.delete_env(:bezgelor_world, :live_event_overrides)
      end
    end)

    # Plushie Panic (10414), a Winterfest daily with a questShareEnum.
    held = zone([{@a, [{10_414, 1}], %{}}, {@b, [], %{}}])

    LiveEvents.override("winterfest", :off)
    {state, out} = QuestShare.share(held, guid(@a), 10_414, @now)
    assert out == [{guid(@a), result(10_414, 25, 0)}]
    assert Map.get(state, :quest_shares, %{}) == %{}

    LiveEvents.override("winterfest", :on)
    {_, out} = QuestShare.share(held, guid(@a), 10_414, @now)
    assert {guid(@b), %ServerQuestShared{sharer_unit_id: guid(@a), quest_id: 10_414}} in out
  end

  # Issue 3001: "Torine Battlecall" is withdrawn, as no creature receives it (`Info.unreceived?/1`). Its row says it can
  # be shared, and a shared quest needs no giver, so a player who still holds it could have passed it on.
  test "the withdrawn Torine Battlecall (6558) is a 25, whatever its questShareEnum" do
    quest = 6558
    assert {:ok, %{questShareEnum: 1}} = Store.get_quest(quest)

    for held <- [1, 2, 3] do
      refute QuestShare.can_share?(
               QuestLog.new([%{id: quest, state: held, flags: 0, reset: nil}]),
               quest
             )

      state = zone([{@a, [{quest, held}], %{}}, {@b, [], %{}}])
      {state, out} = QuestShare.share(state, guid(@a), quest, @now)
      assert out == [{guid(@a), result(quest, 25, 0)}]
      assert Map.get(state, :quest_shares, %{}) == %{}
    end
  end

  test "a quest that is no longer handed out is a 25: a step of it is counted by nothing" do
    snowflakes = 8607
    refute UncountedSteps.offerable?(snowflakes)
    state = zone([{@a, [{snowflakes, 1}], %{}}, {@b, [], %{}}])
    {state, out} = QuestShare.share(state, guid(@a), snowflakes, @now)
    assert out == [{guid(@a), result(snowflakes, 25, 0)}]
    assert Map.get(state, :quest_shares, %{}) == %{}
  end

  # "OPERATION: White Storm" (10471): a task whose receiver stands nowhere (`Quest.TaskHandIn`). The other player's
  # accept would be refused.
  test "a task that nobody would take back is a 25, whatever its questShareEnum" do
    quest = 10_471
    assert {:ok, %{questShareEnum: 1}} = Store.get_quest(quest)

    state = zone([{@a, [{quest, 1}], %{}}, {@b, [], %{}}])
    {state, out} = QuestShare.share(state, guid(@a), quest, @now)
    assert out == [{guid(@a), result(quest, 25, 0)}]
    assert Map.get(state, :quest_shares, %{}) == %{}
  end

  # "Following the Elder Voices" (5119) and the rotating dailies of `Quest.UnservedDailies`: the other player's accept
  # would be refused.
  test "a quest that has no end here is a 25, whatever its questShareEnum" do
    dailies =
      for {id, _} <- UnservedDailies.all(),
          match?({:ok, %{questShareEnum: 1}}, Store.get_quest(id)),
          do: id

    assert dailies != []
    assert {:ok, %{questShareEnum: 1}} = Store.get_quest(5119)

    for quest <- [5119 | dailies] do
      state = zone([{@a, [{quest, 1}], %{}}, {@b, [], %{}}])
      {state, out} = QuestShare.share(state, guid(@a), quest, @now)
      assert out == [{guid(@a), result(quest, 25, 0)}]
      assert Map.get(state, :quest_shares, %{}) == %{}
    end
  end

  describe "answers" do
    setup %{quest: q} do
      {state, _} = QuestShare.share(zone([{@a, [{q, 1}], %{}}, {@b, [], %{}}]), guid(@a), q, @now)
      {:ok, offered: state}
    end

    test "a decline is a 27 to the sharer", %{quest: q, offered: state} do
      assert {:reject, ^q, sharer, state} = QuestShare.answer(state, guid(@b), q, false, @now + 1)
      assert sharer == guid(@a)
      assert state.quest_shares == %{}

      assert QuestShare.rejected(state, sharer, guid(@b), q) == [
               {guid(@a), result(q, 27, guid(@b))}
             ]
    end

    test "an accept is a 28 once the quest is in the recipient's log", %{quest: q, offered: state} do
      assert {:accept, ^q, sharer, state} = QuestShare.answer(state, guid(@b), q, true, @now + 1)
      assert sharer == guid(@a)
      # The accept failed (prerequisites): the sharer hears nothing.
      assert QuestShare.accepted(state, sharer, guid(@b), q) == []

      state =
        put_in(
          state.player_info[guid(@b)].quests,
          QuestLog.new([%{id: q, state: 1, flags: 0, reset: nil}])
        )

      assert QuestShare.accepted(state, sharer, guid(@b), q) == [
               {guid(@a), result(q, 28, guid(@b))}
             ]
    end

    test "an answer to no offer, or to one that ran out, is ignored", %{quest: q, offered: state} do
      assert {:ignore, _} = QuestShare.answer(state, guid(@c), q, true, @now + 1)
      assert {:ignore, state} = QuestShare.answer(state, guid(@b), q, true, @now + 6 * 60 * 1000)
      assert state.quest_shares == %{}
    end
  end

  # The client fills in the sharer's own name for a unit it does not have (#3714).
  describe "a friend out of view" do
    alias BezgelorProtocol.Packets.World.Chat.ServerChat
    alias BezgelorWorld.Zone.PlayerViews

    setup %{quest: q} do
      {:ok, %{title: title}} = BezgelorData.get_quest_with_title(q)
      {:ok, title: title}
    end

    defp pair(held, views) do
      [
        {@a, [{held[:quest], 1}], %{character: %{id: @a, name: "ShareA"}}},
        {@b, held[:friend], friend()}
      ]
      |> zone()
      |> Map.put(:player_views, views)
    end

    defp friend, do: %{character: %{id: @b, name: "ShareB"}}

    defp lines(out, cid),
      do: for({to, %ServerChat{} = chat} <- out, to == guid(cid), do: text(chat))

    defp text(chat), do: chat |> Map.from_struct() |> Map.fetch!(:text)

    test "is named in every line the sharer reads", %{quest: q, title: title} do
      {state, out} = QuestShare.share(pair([quest: q, friend: []], %{}), guid(@a), q, @now)

      assert {guid(@b), %ServerQuestShared{sharer_unit_id: guid(@a), quest_id: q}} in out
      assert lines(out, @a) == ["ShareB was offered the quest #{title}."]
      refute Enum.any?(out, &match?({_, %ServerQuestShareResult{}}, &1))

      assert lines(QuestShare.rejected(state, guid(@a), guid(@b), q), @a) == [
               "ShareB rejects your quest."
             ]

      taken = pair([quest: q, friend: [{q, 1}]], %{})

      assert lines(QuestShare.accepted(taken, guid(@a), guid(@b), q), @a) == [
               "ShareB accepts your quest."
             ]

      {_, out} = QuestShare.share(taken, guid(@a), q, @now)
      assert lines(out, @a) == ["ShareB is currently on this quest."]

      {_, out} = QuestShare.share(pair([quest: q, friend: [{q, 3}]], %{}), guid(@a), q, @now)
      assert lines(out, @a) == ["ShareB has completed this quest."]
    end

    test "in view it stays the client's own result", %{quest: q} do
      views = PlayerViews.link(%{}, guid(@a), guid(@b))
      {_, out} = QuestShare.share(pair([quest: q, friend: []], views), guid(@a), q, @now)

      assert {guid(@a), result(q, 26, guid(@b))} in out
      assert lines(out, @a) == []
    end
  end

  # The real client answers a ServerQuestShared with ClientQuestShareResult QuestId 0 (captured
  # 2026-12-06), so quest 0 answers the recipient's latest offer; an answer naming a quest still
  # answers that one.
  describe "quest 0 answers the latest offer" do
    @zero_recipient 101
    @zero_sharer 202
    @zero_now 1_000_000

    # Two standing offers: quest 4847 offered first, quest 3480 later (it expires last).
    defp offers(
           offers \\ %{
             4847 => {@zero_sharer, @zero_now + 60_000},
             3480 => {@zero_sharer, @zero_now + 120_000}
           }
         ),
         do: %{quest_shares: %{@zero_recipient => offers}}

    test "quest 0 accepts the latest offer and leaves the other standing" do
      assert {:accept, 3480, @zero_sharer, state} =
               QuestShare.answer(offers(), @zero_recipient, 0, true, @zero_now)

      assert state.quest_shares == %{@zero_recipient => %{4847 => {@zero_sharer, @zero_now + 60_000}}}
    end

    test "quest 0 declined removes only the latest offer" do
      assert {:reject, 3480, @zero_sharer, state} =
               QuestShare.answer(offers(), @zero_recipient, 0, false, @zero_now)

      assert state.quest_shares == %{@zero_recipient => %{4847 => {@zero_sharer, @zero_now + 60_000}}}
    end

    test "the last offer answered clears the recipient's entry" do
      one = offers(%{4847 => {@zero_sharer, @zero_now + 60_000}})
      assert {:accept, 4847, _, state} = QuestShare.answer(one, @zero_recipient, 0, true, @zero_now)
      assert state.quest_shares == %{}
    end

    test "an answer naming a quest answers that offer" do
      assert {:accept, 4847, _, state} = QuestShare.answer(offers(), @zero_recipient, 4847, true, @zero_now)
      assert Map.keys(state.quest_shares[@zero_recipient]) == [3480]
    end

    test "an expired offer accepted with quest 0 is dropped, not accepted" do
      old = offers(%{4847 => {@zero_sharer, @zero_now - 1}})
      assert {:ignore, state} = QuestShare.answer(old, @zero_recipient, 0, true, @zero_now)
      assert state.quest_shares == %{}
    end

    test "quest 0 with no offer standing is ignored" do
      assert {:ignore, state} = QuestShare.answer(%{}, @zero_recipient, 0, true, @zero_now)
      assert state == %{}
    end
  end
end
