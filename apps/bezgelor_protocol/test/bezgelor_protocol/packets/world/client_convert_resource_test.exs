defmodule BezgelorProtocol.Packets.World.ClientConvertResourceTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{ClientMessages, Opcode, PacketReader, RateLimit}
  alias BezgelorProtocol.Packets.World.ClientConvertResource

  # WildStar64.exe 0x1400890c0 writes 14, 32 and 64 bits, least significant bit first and unaligned:
  # conversion 18, 5 source units, no item.
  test "conversion 14 bits, amount u32, item guid u64" do
    payload = <<18 + Bitwise.bsl(5, 14)::little-112>>
    assert ClientMessages.convert_resource(18, 5) == payload

    assert {:ok, %ClientConvertResource{conversion_id: 18, amount: 5, item_guid: 0}, _} =
             ClientConvertResource.read(PacketReader.new(payload))
  end

  test "the widest values keep to their fields" do
    for {id, amount, guid} <- [
          {0x3FFF, 0, 0},
          {0, 0xFFFF_FFFF, 0},
          {0, 0, 0xFFFF_FFFF_FFFF_FFFF},
          {60, 1, 0x7000_0000_0001}
        ] do
      assert {:ok, %ClientConvertResource{conversion_id: ^id, amount: ^amount, item_guid: ^guid},
              _} =
               ClientConvertResource.read(
                 PacketReader.new(ClientMessages.convert_resource(id, amount, guid))
               )
    end
  end

  test "a truncated message is an error" do
    assert {:error, _} = ClientConvertResource.read(PacketReader.new(<<18, 0, 0, 0, 0>>))
  end

  test "it is 0x00D7 and counts as an interaction" do
    assert {:ok, 0x00D7} = Opcode.fetch(ClientConvertResource.opcode())
    assert RateLimit.family(ClientConvertResource.opcode()) == :interaction
  end
end
