defmodule BezgelorProtocol.ClientOracle.ClientEntityCommandPacketsTest do
  @moduledoc """
  ClientEntityCommand (0x0637) against the client's own reader for that message (unpack
  function 0x1400b06f0; 0x0637 is registered in both directions). Each command kind the server
  only steps over, and the velocity's and the default state's, is followed by a SetPosition and a SetState: the client must read the whole
  payload, every bit, and our reader must find the position after the command.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.{ClientOracle, ClientPackets, PacketWriter}
  alias BezgelorProtocol.Packets.World.ClientEntityCommand

  defp payload(command) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(1)
    |> PacketWriter.write_uint32(3)
    |> command.()
    |> PacketWriter.write_bits(2, 5)
    |> PacketWriter.write_float32(11.0)
    |> PacketWriter.write_float32(-22.5)
    |> PacketWriter.write_float32(33.25)
    |> PacketWriter.write_bits(0, 1)
    |> PacketWriter.write_bits(24, 5)
    |> PacketWriter.write_uint32(0x02)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  for kind <- [4, 5, 6, 7, 8, 10, 16, 17, 20, 23, 26, 28] do
    test "kind #{kind}: the client reads it at our width, and our reader finds the position after it" do
      payload = payload(&ClientPackets.movement_command(&1, unquote(kind)))

      assert :ok = ClientOracle.accepts?(:client_entity_command, payload)

      assert {:ok, packet} = ClientEntityCommand.read(payload)
      assert packet.complete
      assert ClientEntityCommand.position(packet) == {11.0, -22.5, 33.25}
    end
  end

  test "the check can fail: kind 23 with 32-bit scales is not what the client reads" do
    wrong = fn w ->
      w
      |> PacketWriter.write_bits(23, 5)
      |> PacketWriter.write_bits(2, 8)
      |> PacketWriter.write_uint32(100)
      |> PacketWriter.write_uint32(200)
      |> PacketWriter.write_uint32(0x3C00)
      |> PacketWriter.write_uint32(0x3C00)
      |> PacketWriter.write_bits(0, 2)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 1)
    end

    assert {:error, _} = ClientOracle.accepts?(:client_entity_command, payload(wrong))
  end
end
