defmodule BezgelorProtocol.Packets.World.AuctionInfoTest do
  @moduledoc """
  The fields of a listed item, in the order the client reads them (WildStar64 `0x140099c90`). Its auction window
  (`0x1406a1530`) works the item's stats out of them: the 18 bits after the quantity are the power core and the
  counted words the multipliers of its circuit.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  defp read(auction, widths) do
    reader =
      PacketWriter.new()
      |> MarketplaceWire.write_auction(auction)
      |> PacketWriter.to_binary()
      |> PacketReader.new()

    {values, _reader} =
      Enum.map_reduce(widths, reader, fn width, reader ->
        case PacketReader.read_bits(reader, width) do
          {:ok, value, reader} -> {value, reader}
          {:error, _} -> {:end, reader}
        end
      end)

    values
  end

  # auction, owner, minimum bid, buyout, current bid, top bidder and time left: seven u64
  @header List.duplicate(32, 14)

  test "a listed item: power core, multipliers, circuit, slot types" do
    auction = %{
      auction_id: 1,
      item_id: 81_698,
      quantity: 2,
      core_item_id: 82_657,
      microchips: [11, 12, 13, 14, 15],
      random_circuit_data: 0x0100_0000_0000_2123,
      random_glyph_data: 0x0D14,
      threshold_data: 5,
      unknown: 6
    }

    widths = @header ++ [18, 32, 18, 3] ++ List.duplicate(32, 5) ++ List.duplicate(32, 6)

    assert auction |> read(widths) |> Enum.drop(14) ==
             [81_698, 2, 82_657, 5, 11, 12, 13, 14, 15, 0x2123, 0x0100_0000, 0x0D14, 5, 0, 6]
  end

  test "an item without a circuit or rune slots: all of them 0" do
    widths = @header ++ [18, 32, 18, 3] ++ List.duplicate(32, 6)

    assert %{item_id: 50_873} |> read(widths) |> Enum.drop(14) ==
             [50_873, 1, 0, 0, 0, 0, 0, 0, 0, 0]
  end
end
