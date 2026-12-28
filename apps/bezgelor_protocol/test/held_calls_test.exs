defmodule BezgelorProtocol.HeldCallsTest do
  @moduledoc """
  Communicator calls after an in-world teleport wait for the client's zone report
  (`BezgelorProtocol.HeldCalls`; players' reports 297, 403, 517, 518: "Automated Repairs" never offered).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{HeldCalls, PacketWriter}
  alias BezgelorProtocol.Handler.ZoneChangeHandler
  alias BezgelorProtocol.Packets.World.{ServerQuestObjectiveUpdate, ServerQuestStateChange}

  @moduletag :no_client_data

  @call {:server_communicator_message, <<0x24, 0x8A>>}
  @other {:server_chat, <<1, 2, 3>>}

  defp hold(session, {opcode, payload}, now), do: HeldCalls.hold(session, opcode, payload, now)

  test "without a teleport nothing is held" do
    assert hold(%{zone_id: 1310}, @call, 0) == :send
    refute HeldCalls.holding?(%{}, 0)
  end

  test "after a teleport calls are held, in order, and only calls" do
    session = HeldCalls.start(%{zone_id: 1310}, 1_000)
    assert HeldCalls.holding?(session, 1_000)
    assert hold(session, @other, 1_001) == :send

    assert {:hold, session, true} = hold(session, @call, 1_001)
    second = {:server_communicator_message, <<0x25, 0x8A>>}
    assert {:hold, session, false} = hold(session, second, 1_002)

    assert {[@call, ^second], released} = HeldCalls.zone_reported(session, 1310)
    refute HeldCalls.holding?(released, 1_003)
    assert hold(released, @call, 1_003) == :send
  end

  test "a report of another zone than the session's (the zone it left, ignored by the server) keeps them" do
    session = HeldCalls.start(%{zone_id: 1310}, 0)
    {:hold, session, true} = hold(session, @call, 1)
    assert {[], ^session} = HeldCalls.zone_reported(session, 2601)
    assert {[], ^session} = HeldCalls.zone_reported(session, 0)
    assert {[@call], _} = HeldCalls.zone_reported(session, 1310)
  end

  test "a report with nothing held ends the hold" do
    session = HeldCalls.start(%{zone_id: 1310}, 0)
    assert {[], released} = HeldCalls.zone_reported(session, 1310)
    refute Map.has_key?(released, :calls_held_until)
  end

  test "the hold runs out after hold_ms: calls are sent and the timer releases the held ones" do
    ms = HeldCalls.hold_ms()
    session = HeldCalls.start(%{zone_id: 1310}, 0)
    {:hold, session, true} = hold(session, @call, 1)

    assert {:later, left} = HeldCalls.timer(session, 10)
    assert left == ms - 10

    assert hold(session, @call, ms) == :send
    assert {[@call], released} = HeldCalls.timer(session, ms)
    assert released == %{zone_id: 1310}
  end

  test "a second teleport extends the hold the timer sees" do
    session = HeldCalls.start(%{zone_id: 1310}, 0)
    {:hold, session, true} = hold(session, @call, 1)
    session = HeldCalls.start(session, 3_000)
    assert {:later, _} = HeldCalls.timer(session, HeldCalls.hold_ms())
  end

  # A designed call (`BezgelorWorld.Quest.DesignedCalls`) has no row the client can play: the server makes
  # the quest Mentioned directly (ServerQuestStateChange, state 5). Rung while a teleport moves the player
  # into the zone (a GM `/c tp npc`, "Ability Training 101" 8944 at the M.A.C. in Settler's Reach), it
  # reaches the client before the client is there, as a call does.
  defp quest_state(quest_id, state) do
    {:ok, writer} = ServerQuestStateChange.write(%ServerQuestStateChange{quest_id: quest_id, state: state}, PacketWriter.new())
    {:server_quest_state_change, PacketWriter.to_binary(writer)}
  end

  test "a Mentioned quest (a designed call) after a teleport waits for the zone report with the calls" do
    mentioned = quest_state(8944, 5)
    session = HeldCalls.start(%{zone_id: 595}, 1_000)

    assert {:hold, session, true} = hold(session, mentioned, 1_001)
    assert {:hold, session, false} = hold(session, @call, 1_002)
    assert {[^mentioned, @call], released} = HeldCalls.zone_reported(session, 595)
    assert hold(released, mentioned, 1_003) == :send
  end

  test "a quest state other than Mentioned is not held, and a Mentioned one is sent when nothing is held" do
    session = HeldCalls.start(%{zone_id: 595}, 1_000)
    for state <- [1, 2, 3, 4, 6, 7], do: assert(hold(session, quest_state(1234, state), 1_001) == :send)
    assert hold(%{zone_id: 595}, quest_state(8944, 5), 1_001) == :send
  end

  # Since the call starts the quest (Accepted, Achieved: the client cannot offer 8944), the packet that
  # reaches a client still loading is the start, not the Mention.
  test "a designed call's quest being started waits for the zone report too, other quests' states do not" do
    HeldCalls.put_designed_quests([8944])
    on_exit(fn -> HeldCalls.put_designed_quests([]) end)

    session = HeldCalls.start(%{zone_id: 595}, 1_000)
    started = quest_state(8944, 1)
    achieved = quest_state(8944, 2)
    assert {:hold, session, true} = hold(session, started, 1_001)
    assert {:hold, session, false} = hold(session, achieved, 1_002)
    assert hold(session, quest_state(1234, 1), 1_003) == :send
    assert hold(session, quest_state(8944, 3), 1_003) == :send
    assert {[^started, ^achieved], _} = HeldCalls.zone_reported(session, 595)
  end

  defp quest_objective(quest_id) do
    {:ok, writer} =
      ServerQuestObjectiveUpdate.write(
        %ServerQuestObjectiveUpdate{quest_id: quest_id, completed: 1},
        PacketWriter.new()
      )

    {:server_quest_objective_update, PacketWriter.to_binary(writer)}
  end

  # What the client gets, in order, when the connection is asked to send `packets` within one hold and the
  # client then reports its zone (as `Connection` does it).
  defp received(packets) do
    {sent, session} =
      Enum.reduce(packets, {[], HeldCalls.start(%{zone_id: 271}, 1_000)}, fn {opcode, payload} =
                                                                               packet,
                                                                             {sent, session} ->
        case hold(session, packet, 1_001) do
          {:hold, session, _first?} ->
            {sent, session}

          :send ->
            {earlier, session} = HeldCalls.earlier(session, opcode, payload)
            {sent ++ earlier ++ [packet], session}
        end
      end)

    {released, _session} = HeldCalls.zone_reported(session, 271)
    sent ++ released
  end

  # GitHub #2408: a quest taken while its Mentioned state is held reached the client as Accepted, then
  # Mentioned, and the client had no such active quest when the last boss counted for it.
  test "a quest's held states go before anything newer about it, and the calls stay held" do
    mentioned = quest_state(9733, 5)
    other = quest_state(9798, 5)
    session = HeldCalls.start(%{zone_id: 271}, 1_000)
    assert {:hold, session, true} = hold(session, @call, 1_001)
    assert {:hold, session, false} = hold(session, mentioned, 1_002)
    assert {:hold, session, false} = hold(session, other, 1_003)

    {:server_quest_state_change, accepted} = quest_state(9733, 1)
    assert HeldCalls.hold(session, :server_quest_state_change, accepted, 1_004) == :send
    assert {[^mentioned], rest} = HeldCalls.earlier(session, :server_quest_state_change, accepted)
    assert {[], ^rest} = HeldCalls.earlier(rest, :server_quest_state_change, accepted)
    assert {[@call, ^other], _} = HeldCalls.zone_reported(rest, 271)

    {:server_quest_objective_update, objective} = quest_objective(9733)

    assert {[^mentioned], ^rest} =
             HeldCalls.earlier(session, :server_quest_objective_update, objective)

    {opcode, payload} = @other
    assert {[], ^session} = HeldCalls.earlier(session, opcode, payload)
  end

  test "whatever the quest does next, its held Mentioned state goes first" do
    mentioned = quest_state(9733, 5)
    {:hold, session, true} = hold(HeldCalls.start(%{zone_id: 271}, 1_000), mentioned, 1_001)

    # Accepted, Achieved, Completed, Botched, Abandoned, Ignored.
    for state <- [1, 2, 3, 4, 6, 7] do
      {opcode, payload} = quest_state(9733, state)
      assert HeldCalls.hold(session, opcode, payload, 1_002) == :send
      assert {[^mentioned], %{held_calls: []}} = HeldCalls.earlier(session, opcode, payload)
    end
  end

  test "two calls' quests taken within one hold: each one's held state goes with it, the other's waits" do
    first = quest_state(9733, 5)
    second = quest_state(9798, 5)
    session = HeldCalls.start(%{zone_id: 271}, 1_000)
    {:hold, session, true} = hold(session, first, 1_001)
    {:hold, session, false} = hold(session, second, 1_002)

    {opcode, payload} = quest_state(9798, 1)
    assert {[^second], session} = HeldCalls.earlier(session, opcode, payload)
    {opcode, payload} = quest_state(9733, 1)
    assert {[^first], session} = HeldCalls.earlier(session, opcode, payload)
    assert {[], _} = HeldCalls.zone_reported(session, 271)
  end

  test "a quest's messages within one hold reach the client in the order they were sent" do
    [accepted, achieved, completed, mentioned, ignored] =
      for s <- [1, 2, 3, 5, 7], do: quest_state(9733, s)

    for packets <- [
          [mentioned, accepted, achieved, completed],
          [mentioned, quest_objective(9733)],
          [mentioned, ignored],
          # Abandoned: a call's quest goes back to Mentioned (`QuestLog.abandon/2`), held again.
          [mentioned, accepted, mentioned],
          [mentioned, accepted, mentioned, accepted]
        ] do
      assert received(packets) == packets
    end
  end

  test "two quests and two calls in one hold: each quest in its own order, the calls last" do
    [m1, a1] = for s <- [5, 1], do: quest_state(9733, s)
    [m2, a2] = for s <- [5, 1], do: quest_state(9798, s)
    call2 = {:server_communicator_message, <<0x25, 0x8A>>}

    assert received([@call, m1, call2, m2, a2, a1, quest_objective(9733)]) ==
             [m2, a2, m1, a1, quest_objective(9733), @call, call2]
  end

  # As casts to the connection they went behind what already waited there, such as the quest's Accepted.
  test "the client's zone report is answered with the held calls, not with messages to the connection" do
    mentioned = quest_state(9733, 5)
    session = HeldCalls.start(%{zone_id: 271})
    {opcode, payload} = mentioned
    {:hold, session, true} = HeldCalls.hold(session, opcode, payload)
    {opcode, payload} = @call
    {:hold, session, false} = HeldCalls.hold(session, opcode, payload)

    report =
      PacketWriter.new()
      |> PacketWriter.write_bits(271, 15)
      |> PacketWriter.write_bits(271, 15)
      |> PacketWriter.to_binary()

    assert {:reply_multi, [^mentioned, @call], state} =
             ZoneChangeHandler.handle(report, %{session_data: session})

    refute HeldCalls.holding?(state.session_data)
    refute_received {:"$gen_cast", _}
    assert {:ok, _} = ZoneChangeHandler.handle(report, state)
  end

  test "the timer is armed once, also when all that was held has gone" do
    session = HeldCalls.start(%{zone_id: 271}, 1_000)
    assert {:hold, session, true} = hold(session, quest_state(9733, 5), 1_001)
    {:server_quest_state_change, accepted} = quest_state(9733, 1)
    assert {[_], session} = HeldCalls.earlier(session, :server_quest_state_change, accepted)
    assert {:hold, session, false} = hold(session, @call, 1_002)
    assert {[@call], _} = HeldCalls.timer(session, 1_000 + HeldCalls.hold_ms())
  end
end
