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

  test "relay continues the client's commands at bit 71 of ServerEntityCommand" do
    payload = movement_payload({10.0, 20.0, 30.0}, {0.5, 0.0, 0.0})
    {:ok, packet} = ClientEntityCommand.read(payload)

    relayed =
      BezgelorProtocol.Handler.EntityCommandHandler.build_server_entity_command(
        0x2000_0001,
        packet,
        payload
      )

    # Bits are LSB-first within each byte; expand to a bit stream to slice at bit 71
    # (Guid 32 + Time 32 + TimeReset 1 + ServerControlled 1 + CommandCount 5).
    bits = fn bin ->
      for <<byte <- bin>>, i <- 0..7, into: <<>>, do: <<Bitwise.band(Bitwise.bsr(byte, i), 1)::1>>
    end

    client_commands = bits.(binary_part(payload, 8, byte_size(payload) - 8))
    server_stream = bits.(relayed)
    <<_header::bitstring-size(71), relayed_commands::bitstring>> = server_stream

    assert binary_part_bits(relayed_commands, bit_size(client_commands)) == client_commands
  end

  defp binary_part_bits(bits, n) do
    <<head::bitstring-size(n), _::bitstring>> = bits
    head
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
