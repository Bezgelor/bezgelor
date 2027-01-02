defmodule BezgelorProtocol.Packets.World.ServerElderPointsTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.{Opcode, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerElderPoints, ServerElderPointsLimitReached}

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {Opcode.to_integer(module.opcode()), PacketWriter.to_binary(writer)}
  end

  # The order the client's handler reads them in (WildStar64.exe 0x1403c9070).
  test "the gain, the two new balances, then the rested and Signature parts" do
    packet = %ServerElderPoints{
      gained: 1,
      points: 2,
      weekly: 3,
      rest_amount: 4,
      signature_amount: 5
    }

    assert encode(packet) ==
             {0x01A4, <<1::little-32, 2::little-32, 3::little-32, 4::little-32, 5::little-32>>}
  end

  test "the weekly limit's message has no payload" do
    assert encode(%ServerElderPointsLimitReached{}) == {0x00EE, <<>>}
  end
end
