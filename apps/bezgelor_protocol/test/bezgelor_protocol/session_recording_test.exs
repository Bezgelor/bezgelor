defmodule BezgelorProtocol.SessionRecordingTest do
  @moduledoc """
  The short recording a player may turn on for a bug report (`BezgelorProtocol.SessionRecording`): nothing without
  it, two minutes and a fixed number of rows with it, and readable lines without names.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketWriter, RateLimit, SessionRecording}

  alias BezgelorProtocol.Packets.World.{
    ServerCombatLog,
    ServerEntityDeathState,
    ServerEntityDestroy,
    ServerQuestObjectiveUpdate,
    ServerQuestStateChange,
    ServerSpellCastResult,
    ServerSpellStart,
    ServerUnitEnteredCombat
  }

  @me 0x2000_0007
  @yeti 0x4000_1C28

  defmodule Handler do
    @moduledoc false
    def handle(_payload, state), do: {:ok, state}
  end

  defp payload(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp sent(%module{} = packet, at),
    do: SessionRecording.sent(module.opcode(), payload(packet), at)

  test "nothing is kept for a player who did not ask" do
    sent(%ServerQuestStateChange{quest_id: 3480, state: 2}, 0)
    SessionRecording.moved({1.0, 2.0, 3.0}, 0)
    SessionRecording.hold(0)

    refute SessionRecording.on?()
    assert SessionRecording.lines(@me, now: 0) == nil
    assert SessionRecording.lines(@me, now: 0, held?: true) == nil
  end

  test "a fight and a quest step read as lines, oldest first, with the seconds before the report" do
    SessionRecording.start()

    sent(%ServerSpellStart{spell4_id: 53_478, caster_id: @me, primary_target_id: @yeti}, 1_000)
    sent(%ServerUnitEnteredCombat{unit_id: @yeti, in_combat: true}, 1_500)

    cast = %{caster_id: @me, target_id: @yeti, spell4_id: 53_478, combat_result: 1}

    hit = %{
      mitigated_damage: 420,
      shield: 30,
      absorption: 5,
      killed: true,
      effect_type: 9,
      cast_data: cast
    }

    sent(%ServerCombatLog{entry: {:damage, hit}}, 2_000)
    sent(%ServerCombatLog{entry: {:heal, %{amount: 77, overheal: 7, cast_data: cast}}}, 2_100)
    sent(%ServerCombatLog{entry: {:falling_damage, %{caster_id: @me, damage: 12}}}, 2_200)
    sent(%ServerEntityDeathState{unit_id: @yeti, dead: true}, 2_500)
    sent(%ServerQuestObjectiveUpdate{quest_id: 3480, objective_index: 1, completed: 4}, 3_000)
    sent(%ServerQuestStateChange{quest_id: 3480, state: 2}, 3_500)
    sent(%ServerSpellCastResult{spell4_id: 53_478, cast_result: 23}, 4_000)
    sent(%ServerEntityDestroy{guid: @yeti}, 5_000)
    SessionRecording.moved({10.04, -20.0, 30}, 5_500)

    assert SessionRecording.lines(@me, now: 6_000) == [
             "-5.0 s  the player casts spell 53478 at unit #{@yeti}",
             "-4.5 s  unit #{@yeti} enters combat",
             "-4.0 s  the player hits unit #{@yeti} with spell 53478 for 420 (shield 30, absorbed 5), a kill",
             "-3.9 s  the player heals unit #{@yeti} with spell 53478 for 77 (7 too much)",
             "-3.8 s  the player takes 12 from a fall",
             "-3.5 s  unit #{@yeti} dies",
             "-3.0 s  quest 3480: objective 1 is at 4",
             "-2.5 s  quest 3480: achieved",
             "-2.0 s  the player's cast of spell 53478 is answered with result 23",
             "-1.0 s  unit #{@yeti} disappears",
             "-0.5 s  the player is at 10.0 -20.0 30.0"
           ]
  end

  # The start of ServerEntityCreate: guid 32, type 6, then the creature's id 18 or a player's own fields.
  test "a creature that appears is named by its creature, a player only as a player" do
    SessionRecording.start()

    create = fn fields ->
      Enum.reduce(fields, PacketWriter.new(), fn {v, n}, w -> PacketWriter.write_bits(w, v, n) end)
    end

    for fields <- [[{@yeti, 32}, {0, 6}, {21_001, 18}], [{9, 32}, {20, 6}, {4242, 64}]],
        do:
          SessionRecording.sent(:server_entity_create, PacketWriter.to_binary(create.(fields)), 0)

    assert ["-0.0 s  unit #{@yeti} appears: creature 21001", "-0.0 s  unit 9 appears: a player"] ==
             SessionRecording.lines(@me, now: 0)
  end

  test "a client message is recorded where it is dispatched; chat is not" do
    SessionRecording.start()
    state = %{session_data: %{}}

    RateLimit.dispatch(state, :client_entity_select, <<@yeti::little-32>>, Handler)
    RateLimit.dispatch(state, :client_chat, <<1, 2, 3, 4, 5, 6, 7, 8>>, Handler)

    assert [line] = SessionRecording.lines(@me)
    assert line =~ "the player targets unit #{@yeti}"
  end

  test "two minutes are kept, and no more than 1,500 rows" do
    SessionRecording.start()
    for at <- 0..200_000//1_000, do: SessionRecording.moved({at / 1000, 0, 0}, at)
    lines = SessionRecording.lines(@me, now: 200_000)
    assert length(lines) == 121
    assert hd(lines) == "-120.0 s  the player is at 80.0 0.0 0.0"

    for _ <- 1..5_000, do: sent(%ServerEntityDestroy{guid: @yeti}, 200_000)
    {_rows, count, _} = Process.get(:bezgelor_session_recording)
    assert count == 1_500
    assert length(SessionRecording.lines(@me, now: 200_000)) == 1_000
  end

  test "one position a second, however often the client sends one" do
    SessionRecording.start()
    for at <- 0..2_900//100, do: SessionRecording.moved({at, 0, 0}, at)
    assert length(SessionRecording.lines(@me, now: 3_000)) == 3
  end

  test "a message cut short does not stop the report" do
    SessionRecording.start()
    SessionRecording.sent(:server_combat_log, <<3>>, 0)

    assert SessionRecording.lines(@me, now: 0) == [
             "-0.0 s  server_combat_log (too short to read)"
           ]
  end
end
