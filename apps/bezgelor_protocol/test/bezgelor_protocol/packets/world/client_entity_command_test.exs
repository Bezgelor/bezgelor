defmodule BezgelorProtocol.Packets.World.ClientEntityCommandTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ClientEntityCommand

  defp vec3(w, {x, y, z}),
    do:
      w
      |> PacketWriter.write_float32(x)
      |> PacketWriter.write_float32(y)
      |> PacketWriter.write_float32(z)

  # A typical client movement packet, encoded per NexusForever's Set*Command layouts.
  defp movement_payload(position, rotation) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(123_456)
    |> PacketWriter.write_uint32(6)
    # SetTime
    |> PacketWriter.write_bits(0, 5)
    |> PacketWriter.write_uint32(123_456)
    # SetVelocity (packed vec3 + blend)
    |> PacketWriter.write_bits(8, 5)
    |> PacketWriter.write_packed_vector3({1.0, 0.0, 2.0})
    |> PacketWriter.write_bits(0, 1)
    # SetPosition
    |> PacketWriter.write_bits(2, 5)
    |> vec3(position)
    |> PacketWriter.write_bits(1, 1)
    # SetMove (packed vec3 + blend)
    |> PacketWriter.write_bits(11, 5)
    |> PacketWriter.write_packed_vector3({0.0, 0.0, 1.0})
    |> PacketWriter.write_bits(0, 1)
    # SetRotation
    |> PacketWriter.write_bits(14, 5)
    |> vec3(rotation)
    |> PacketWriter.write_bits(0, 1)
    # SetState
    |> PacketWriter.write_bits(24, 5)
    |> PacketWriter.write_uint32(0x02)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  test "decodes position and rotation from a bit-packed command list" do
    {:ok, packet} =
      ClientEntityCommand.read(movement_payload({29.5, -853.75, -560.25}, {-2.75, 0.0, 0.0}))

    assert packet.time == 123_456
    assert packet.complete
    assert length(packet.commands) == 6
    assert ClientEntityCommand.position(packet) == {29.5, -853.75, -560.25}
    assert ClientEntityCommand.rotation(packet) == {-2.75, 0.0, 0.0}
    assert ClientEntityCommand.velocity(packet) == {1.0, 0.0, 2.0}
    assert ClientEntityCommand.state(packet) == 0x02
  end

  # {command, how it is written}: the velocity and the state it leaves.
  test "velocity and state: the last of each, none without one, a velocity that is no number" do
    read = fn commands ->
      {:ok, packet} =
        PacketWriter.new()
        |> PacketWriter.write_uint32(1)
        |> PacketWriter.write_uint32(length(commands))
        |> then(&Enum.reduce(commands, &1, fn write, w -> write.(w) end))
        |> PacketWriter.flush_bits()
        |> PacketWriter.to_binary()
        |> ClientEntityCommand.read()

      assert packet.complete
      {ClientEntityCommand.velocity(packet), ClientEntityCommand.state(packet)}
    end

    velocity = fn v -> &(&1 |> PacketWriter.write_bits(8, 5) |> PacketWriter.write_packed_vector3(v) |> PacketWriter.write_bits(0, 1)) end
    no_number = &(&1 |> PacketWriter.write_bits(8, 5) |> PacketWriter.write_bits(0, 16) |> PacketWriter.write_bits(0x7C00, 16) |> PacketWriter.write_bits(0, 17))
    state = fn flags -> &(&1 |> PacketWriter.write_bits(24, 5) |> PacketWriter.write_uint32(flags)) end
    default = fn id -> &(&1 |> PacketWriter.write_bits(id, 5) |> PacketWriter.write_bits(0, 1)) end

    assert read.([velocity.({0.5, -26.5, -1.0}), state.(0x16)]) == {{0.5, -26.5, -1.0}, 0x16}
    assert read.([velocity.({0.0, -26.5, 0.0}), velocity.({0.0, -27.0, 0.0})]) == {{0.0, -27.0, 0.0}, nil}
    assert read.([velocity.({0.0, -26.5, 0.0}), default.(10), default.(26)]) == {{0.0, 0.0, 0.0}, 0}
    assert read.([no_number, state.(0x101)]) == {nil, 0x101}
  end

  test "returns what it decoded before an unknown command kind" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_uint32(2)
      |> PacketWriter.write_bits(2, 5)
      |> vec3({1.0, 2.0, 3.0})
      |> PacketWriter.write_bits(0, 1)
      # Kind 30 does not exist in the client's reader
      |> PacketWriter.write_bits(30, 5)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {:ok, packet} = ClientEntityCommand.read(payload)
    refute packet.complete
    assert ClientEntityCommand.position(packet) == {1.0, 2.0, 3.0}
  end

  # Each kind the server only steps over, then a SetPosition and a SetState: both must
  # still be read, so the command's width is right (the client's own reader agrees, in
  # test/client_oracle/client_entity_command_packets_test.exs).
  for kind <- [4, 5, 6, 7, 16, 17, 20, 23, 28] do
    test "a position after a command of kind #{kind} is still read" do
      payload =
        PacketWriter.new()
        |> PacketWriter.write_uint32(1)
        |> PacketWriter.write_uint32(3)
        |> BezgelorProtocol.ClientPackets.movement_command(unquote(kind))
        |> PacketWriter.write_bits(2, 5)
        |> vec3({11.0, -22.5, 33.25})
        |> PacketWriter.write_bits(0, 1)
        |> PacketWriter.write_bits(24, 5)
        |> PacketWriter.write_uint32(0x02)
        |> PacketWriter.flush_bits()
        |> PacketWriter.to_binary()

      {:ok, packet} = ClientEntityCommand.read(payload)
      assert packet.complete
      assert length(packet.commands) == 3
      assert ClientEntityCommand.position(packet) == {11.0, -22.5, 33.25}
    end
  end

  # Turning on the spot: the client's queue drops the unchanged SetPosition
  # (WildStar64.exe 0x140799e80), so the packet is SetTime + SetRotation, 26 bytes
  # (8 + ceil((37 + 102) / 8)) - the size seen in the dev log right before the misses
  # of bez-vnq.
  defp turn_payload(rotation) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(77)
    |> PacketWriter.write_uint32(2)
    |> PacketWriter.write_bits(0, 5)
    |> PacketWriter.write_uint32(77)
    |> PacketWriter.write_bits(14, 5)
    |> vec3(rotation)
    |> PacketWriter.write_bits(0, 1)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  test "a turn on the spot carries a facing and no position" do
    payload = turn_payload({1.25, 0.0, 0.0})
    assert byte_size(payload) == 26

    {:ok, packet} = ClientEntityCommand.read(payload)
    assert packet.complete
    assert ClientEntityCommand.position(packet) == nil
    assert ClientEntityCommand.rotation(packet) == {1.25, 0.0, 0.0}
    assert ClientEntityCommand.facing(packet) == {:rotation, {1.25, 0.0, 0.0}}
  end

  test "SetState carries the movement state flags; without one there is no state" do
    {:ok, packet} = ClientEntityCommand.read(movement_payload({1.0, 2.0, 3.0}, {0.0, 0.0, 0.0}))
    assert ClientEntityCommand.state(packet) == 0x02

    {:ok, turn} = ClientEntityCommand.read(turn_payload({1.25, 0.0, 0.0}))
    assert ClientEntityCommand.state(turn) == nil
  end

  test "SetState with the jump bit, SetStateDefault (no flag) and the position after them" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(9)
      |> PacketWriter.write_uint32(3)
      |> PacketWriter.write_bits(24, 5)
      |> PacketWriter.write_uint32(0x42)
      # SetStateDefault (one bit), which clears it
      |> PacketWriter.write_bits(26, 5)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_bits(2, 5)
      |> vec3({4.0, 5.5, -6.0})
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {:ok, packet} = ClientEntityCommand.read(payload)
    assert packet.complete
    assert packet.commands == [{:set_state, 0x42}, {:set_state, 0}, {:set_position, {4.0, 5.5, -6.0}}]
    assert ClientEntityCommand.state(packet) == 0
  end

  test "SetPlatform names the unit the player stands on; the position after it is relative" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(9)
      |> PacketWriter.write_uint32(3)
      |> PacketWriter.write_bits(1, 5)
      |> PacketWriter.write_uint32(0x4000_0456)
      |> PacketWriter.write_bits(2, 5)
      |> vec3({0.5, 0.25, -1.0})
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.write_bits(24, 5)
      |> PacketWriter.write_uint32(0x02)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {:ok, packet} = ClientEntityCommand.read(payload)
    assert packet.complete
    assert ClientEntityCommand.platform(packet) == 0x4000_0456
    assert ClientEntityCommand.position(packet) == {0.5, 0.25, -1.0}

    # Stepping off: SetPlatform 0, and a packet without one says nothing about the platform.
    off =
      PacketWriter.new()
      |> PacketWriter.write_uint32(9)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(1, 5)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {:ok, packet} = ClientEntityCommand.read(off)
    assert ClientEntityCommand.platform(packet) == 0

    {:ok, packet} = ClientEntityCommand.read(movement_payload({1.0, 2.0, 3.0}, {0.0, 0.0, 0.0}))
    assert ClientEntityCommand.platform(packet) == nil
  end

  test "SetRotationFaceUnit and SetRotationFacePosition decode, and the last facing holds" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(5)
      |> PacketWriter.write_uint32(3)
      # SetRotation, then SetRotationFaceUnit (unit id, blend)
      |> PacketWriter.write_bits(14, 5)
      |> vec3({0.5, 0.0, 0.0})
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.write_bits(18, 5)
      |> PacketWriter.write_uint32(0x4000_0123)
      |> PacketWriter.write_bits(1, 1)
      # SetState after it still decodes (the face-unit model is 33 bits)
      |> PacketWriter.write_bits(24, 5)
      |> PacketWriter.write_uint32(0x02)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {:ok, packet} = ClientEntityCommand.read(payload)
    assert packet.complete
    assert ClientEntityCommand.facing(packet) == {:face_unit, 0x4000_0123}

    face_position =
      PacketWriter.new()
      |> PacketWriter.write_uint32(5)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(19, 5)
      |> vec3({10.0, 2.0, -30.0})
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {:ok, packet} = ClientEntityCommand.read(face_position)
    assert packet.complete
    assert ClientEntityCommand.facing(packet) == {:face_position, {10.0, 2.0, -30.0}}
  end

  describe "relay to the players who watch the mover" do
    alias BezgelorCore.MoverClock
    alias BezgelorProtocol.Handler.EntityCommandHandler

    @unit 0x2000_0013
    # Guid 32 + Time 32 + TimeReset 1 + ServerControlled 1 + CommandCount 5
    @relay_header 71

    # What the watchers are sent for `payload`, when the mover's clock is `offset` ms behind the entity clock.
    defp relay(payload, offset) do
      {:ok, packet} = ClientEntityCommand.read(payload)
      assert packet.complete
      clock = MoverClock.measure(nil, 0, offset)
      EntityCommandHandler.build_server_entity_command(@unit, packet, payload, clock)
    end

    # The stream as a number, first bit lowest, and a field of it.
    defp stream(binary), do: :binary.decode_unsigned(binary, :little)

    defp field(stream, at, bits),
      do: stream |> Bitwise.bsr(at) |> Bitwise.band(Bitwise.bsl(1, bits) - 1)

    defp payload(time, commands) do
      writer =
        PacketWriter.new()
        |> PacketWriter.write_uint32(time)
        |> PacketWriter.write_uint32(length(commands))

      commands |> Enum.reduce(writer, & &1.(&2)) |> PacketWriter.to_binary()
    end

    defp set_time(time),
      do: &(&1 |> PacketWriter.write_bits(0, 5) |> PacketWriter.write_uint32(time))

    defp set_position(p),
      do: &(&1 |> PacketWriter.write_bits(2, 5) |> vec3(p) |> PacketWriter.write_bits(1, 1))

    # A keys command: the count, the times, `value_bits` per key (all ones: a time read at the wrong
    # place shows), and the tail with a time offset of 77, a duration.
    defp keys(kind, times, count_bits, value_bits, type_and_blend?) do
      fn w ->
        w =
          w
          |> PacketWriter.write_bits(kind, 5)
          |> PacketWriter.write_bits(length(times), count_bits)

        w = Enum.reduce(times, w, &PacketWriter.write_uint32(&2, &1))

        w =
          PacketWriter.write_bits(
            w,
            Bitwise.bsl(1, length(times) * value_bits) - 1,
            length(times) * value_bits
          )

        w = if type_and_blend?, do: PacketWriter.write_bits(w, 0, 2), else: w
        w = PacketWriter.write_uint32(w, 77)
        if type_and_blend?, do: PacketWriter.write_bits(w, 1, 1), else: w
      end
    end

    test "the commands continue at bit 71, and nothing but the times changes" do
      payload = movement_payload({10.0, 20.0, 30.0}, {0.5, 0.0, 0.0})
      sent = stream(relay(payload, 1_000))
      <<_::binary-size(8), commands::binary>> = payload
      commands = stream(commands)

      assert field(sent, 0, 32) == @unit
      assert field(sent, 32, 32) == 123_456 + 1_000
      assert field(sent, 64, 2) == 0
      assert field(sent, 66, 5) == 6
      # SetTime: its kind, its time; then everything after it.
      assert field(sent, @relay_header, 5) == 0
      assert field(sent, @relay_header + 5, 32) == 123_456 + 1_000
      assert Bitwise.bsr(sent, @relay_header + 37) == Bitwise.bsr(commands, 37)
    end

    # The movement of a jumping player as the server relayed it (34 bytes, its last one a zero after the
    # last command; the client's own payload is its commands with their padding).
    test "a captured movement is relayed without the padding of the client's last byte" do
      captured =
        Base.decode16!("13000020D7303A000C701CA30320C8AC9E874888A988331A898BA301CA4662568D00")

      commands = captured |> stream() |> field(@relay_header, 193)
      payload = <<3_813_591::little-32, 3::little-32, commands::little-200>>

      assert relay(payload, 0) == binary_part(captured, 0, 33)

      sent = stream(relay(payload, 44_000_000))
      assert field(sent, 32, 32) == 47_813_591
      assert field(sent, @relay_header + 5, 32) == 47_813_831
    end

    # {kind, bits of the count, bits of a value, whether type and blend surround the time offset}
    for {name, kind, count_bits, value_bits, type_and_blend?} <- [
          {"SetPositionKeys", 3, 10, 96, true},
          {"SetVelocityKeys", 9, 10, 48, true},
          {"SetMoveKeys", 12, 10, 48, true},
          {"SetRotationKeys", 15, 10, 96, true},
          {"SetScaleKeys", 23, 8, 16, true},
          {"SetStateKeys", 25, 8, 32, false},
          {"SetModeKeys", 28, 8, 32, false}
        ] do
      test "#{name}: every key's time goes on the entity clock, its values and time offset stay" do
        command = fn times ->
          keys(
            unquote(kind),
            times,
            unquote(count_bits),
            unquote(value_bits),
            unquote(type_and_blend?)
          )
        end

        moved = fn time, times ->
          payload(time, [
            set_time(time + 250),
            command.(times),
            set_position({1.0, 2.0, 3.0}),
            set_time(time + 900)
          ])
        end

        <<_::binary-size(8), expected::binary>> =
          moved.(9_000_000, [9_000_250, 9_000_500, 9_000_750])

        sent = stream(relay(moved.(1_000, [1_250, 1_500, 1_750]), 8_999_000))

        assert field(sent, 32, 32) == 9_000_000
        assert Bitwise.bsr(sent, @relay_header) == stream(expected)
      end
    end

    test "a time that passes 2^32 wraps, and the commands beside it stay" do
      relayed =
        relay(
          payload(4_294_967_000, [set_time(4_294_967_250), set_position({1.0, 2.0, 3.0})]),
          1_000
        )

      <<_::binary-size(8), expected::binary>> =
        payload(704, [set_time(954), set_position({1.0, 2.0, 3.0})])

      assert field(stream(relayed), 32, 32) == 704
      assert Bitwise.bsr(stream(relayed), @relay_header) == stream(expected)
    end
  end

  describe "movement mode" do
    defp mode_payload(commands) do
      writer =
        PacketWriter.new()
        |> PacketWriter.write_uint32(1)
        |> PacketWriter.write_uint32(length(commands))

      commands
      |> Enum.reduce(writer, fn
        {:mode, m}, w ->
          w |> PacketWriter.write_bits(27, 5) |> PacketWriter.write_bits(m, 32)

        :default, w ->
          w |> PacketWriter.write_bits(29, 5) |> PacketWriter.write_bits(0, 1)

        {:position, p}, w ->
          w |> PacketWriter.write_bits(2, 5) |> vec3(p) |> PacketWriter.write_bits(0, 1)
      end)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()
    end

    test "SetMode gives the mode, and the commands after it still decode" do
      {:ok, packet} =
        ClientEntityCommand.read(mode_payload([{:mode, 1}, {:position, {1.0, 2.0, 3.0}}]))

      assert packet.complete
      assert ClientEntityCommand.mode(packet) == 1
      assert ClientEntityCommand.position(packet) == {1.0, 2.0, 3.0}
    end

    test "SetModeDefault is Walk, and the last mode of a packet holds" do
      {:ok, packet} = ClientEntityCommand.read(mode_payload([{:mode, 1}, :default]))
      assert ClientEntityCommand.mode(packet) == 0
      {:ok, packet} = ClientEntityCommand.read(mode_payload([:default, {:mode, 1}]))
      assert ClientEntityCommand.mode(packet) == 1
    end

    test "a packet with no mode command has no mode" do
      {:ok, packet} = ClientEntityCommand.read(mode_payload([{:position, {1.0, 2.0, 3.0}}]))
      assert ClientEntityCommand.mode(packet) == nil
    end
  end
end
