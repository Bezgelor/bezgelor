defmodule BezgelorProtocol.BuybackItemStateTest do
  @moduledoc """
  An entry of the vendor's buyback list carries the state of the item that was sold: its circuit,
  power core, multipliers, rune slots and runes, as the bags showed them.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{BuybackItem, NetworkItem}

  # Armour with rune slots.
  @armour 1_137

  @circuit %{
    "props" => [34, 29, 0, 0, 0],
    "mults" => [1.0625, 0.875],
    "apsp" => 1,
    "apsp_max" => 5,
    "core" => 13_940
  }
  @runes %{"slots" => [1, 4, 6], "installed" => [22_000, 0, 22_001]}

  defp entry(extra),
    do: Map.merge(%{unique_id: 3, item_id: @armour, quantity: 1, currencies: [{1, 78}]}, extra)

  # The item fields of the entry, in the order of the client's record.
  defp read(entry) do
    reader =
      PacketWriter.new()
      |> BuybackItem.write(entry)
      |> PacketWriter.to_binary()
      |> PacketReader.new()

    {:ok, 3, reader} = PacketReader.read_uint32(reader)
    {:ok, @armour, reader} = PacketReader.read_bits(reader, 18)
    {:ok, 1, reader} = PacketReader.read_uint32(reader)
    {:ok, circuit, reader} = PacketReader.read_uint64(reader)
    {:ok, slots, reader} = PacketReader.read_uint32(reader)
    {:ok, 0, reader} = PacketReader.read_uint64(reader)
    {:ok, 0, reader} = PacketReader.read_uint64(reader)
    {:ok, core, reader} = PacketReader.read_bits(reader, 18)
    {multipliers, reader} = words(reader, 5)
    {runes, reader} = words(reader, 8)
    {:ok, price, _} = PacketReader.read_uint64(reader)

    %{
      circuit: circuit,
      slots: slots,
      core: core,
      multipliers: multipliers,
      runes: runes,
      price: price
    }
  end

  defp words(reader, count) do
    Enum.map_reduce(1..count, reader, fn _, reader ->
      {:ok, word, reader} = PacketReader.read_uint32(reader)
      {word, reader}
    end)
  end

  test "a crafted item with runes is listed as the bags showed it" do
    owned =
      NetworkItem.from_db(%{
        id: 9,
        item_id: @armour,
        container_type: :bag,
        slot: 1,
        quantity: 1,
        charges: 0,
        durability: 100,
        circuit: @circuit,
        runes: @runes
      })

    assert owned.random_circuit_data != 0
    assert owned.random_glyph_data != 0

    assert read(entry(%{stored: %{circuit: @circuit, runes: @runes}})) == %{
             circuit: owned.random_circuit_data,
             slots: owned.random_glyph_data,
             core: 13_940,
             multipliers: owned.microchips,
             runes: [22_000, 0, 22_001, 0, 0, 0, 0, 0],
             price: 78
           }
  end

  test "an entry without a stored state is listed with none" do
    assert read(entry(%{})) == %{
             circuit: 0,
             slots: 0,
             core: 0,
             multipliers: [0, 0, 0, 0, 0],
             runes: [0, 0, 0, 0, 0, 0, 0, 0],
             price: 78
           }
  end
end
