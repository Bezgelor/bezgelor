defmodule BezgelorProtocol.Packets.World.ServerVendorItemsUpdatedTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerVendorItemsUpdated

  # The client multiplies a vendor's buy prices by the first multiplier and sell values by the
  # second (the moduledoc; the oracle test reads them back from the client's struct).
  test "the buy multiplier is written before the sell multiplier" do
    packet = %ServerVendorItemsUpdated{
      guid: 7,
      categories: [],
      items: [],
      buy_price_multiplier: 1.0,
      sell_price_multiplier: 0.25
    }

    {:ok, w} = ServerVendorItemsUpdated.write(packet, PacketWriter.new())

    assert <<7::little-32, 0::little-32, 0::little-32, 1.0::little-float-32,
             0.25::little-float-32, _flags::binary>> = PacketWriter.to_binary(w)
  end

  # The client reads the 17 bits after the stock fields as the good's Prerequisite row (the moduledoc).
  test "a good's requirement is its 17-bit field, 0 without one" do
    for {extra, id} <- [{%{prerequisite_id: 26_218}, 26_218}, {%{}, 0}] do
      item = Map.merge(%{index: 1, item_id: 21_915, category_index: 2}, extra)

      {:ok, w} =
        ServerVendorItemsUpdated.write(%ServerVendorItemsUpdated{guid: 7, items: [item]}, PacketWriter.new())

      # guid, no categories, one item: index 32, 4 bits, item id 32, two words, then the requirement
      <<_head::binary-size(12), bits::binary>> = PacketWriter.to_binary(w)
      number = :binary.decode_unsigned(bits, :little)
      assert number |> Bitwise.bsr(32 + 4 + 32 * 3) |> Bitwise.band(0x1FFFF) == id
      assert number |> Bitwise.bsr(32 + 4 + 32 * 3 + 17 + 32) |> Bitwise.band(0xFFFFFFFF) == 2
    end
  end
end
