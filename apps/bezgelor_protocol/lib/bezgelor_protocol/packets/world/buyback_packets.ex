defmodule BezgelorProtocol.Packets.World.BuybackItem do
  @moduledoc """
  NexusForever shared `BuybackItem` (items sold to a vendor that can be bought
  back):

  ```
  UniqueId u32, ItemId 18, Quantity u32, CircuitData u64, GlyphData u32,
  ThresholdData u64, Unk6 u64, PowerCoreItem2Id 18, Microchip u32[5],
  Glyph u32[8], CurrencyAmount[2] u64, CurrencyTypeId[2] 4 bits, UnkE u32
  ```

  The item fields are NexusForever's Unk3, 4, 5, 7, 8 and 9: the client's
  handler (WildStar64 `0x1403b8a60`) stores them as an item's circuit, slots,
  threshold data, core, multipliers and runes, and counts the runes up to the
  last one that is not 0. They are the fields `NetworkItem.state_fields/1` gives.

  A buyback item is `%{unique_id, item_id, quantity, currencies}` where
  `currencies` is up to two `{currency_type_id, amount}` (the price paid when
  sold, charged again on buyback), and `stored`, when it has one, is the state
  of the item that was sold.
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.NetworkItem

  @spec write(PacketWriter.t(), map()) :: PacketWriter.t()
  def write(writer, item) do
    currencies = Enum.take(item.currencies ++ [{0, 0}, {0, 0}], 2)

    state =
      %{circuit: nil, runes: nil}
      |> Map.merge(Map.get(item, :stored) || %{})
      |> Map.put(:item_id, item.item_id)
      |> NetworkItem.state_fields()

    writer =
      writer
      |> PacketWriter.write_uint32(item.unique_id)
      |> PacketWriter.write_bits(item.item_id, 18)
      |> PacketWriter.write_uint32(item.quantity)
      |> PacketWriter.write_uint64(Map.get(state, :random_circuit_data, 0))
      |> PacketWriter.write_uint32(Map.get(state, :random_glyph_data, 0))
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_bits(Map.get(state, :core_item_id, 0), 18)
      |> write_words(Map.get(state, :microchips, []), 5)
      |> write_words(Map.get(state, :glyphs, []), 8)

    writer =
      Enum.reduce(currencies, writer, fn {_type, amount}, w ->
        PacketWriter.write_uint64(w, amount)
      end)

    writer =
      Enum.reduce(currencies, writer, fn {type, _amount}, w ->
        PacketWriter.write_bits(w, type, 4)
      end)

    PacketWriter.write_uint32(writer, 0)
  end

  defp write_words(writer, words, count) do
    (words ++ List.duplicate(0, count))
    |> Enum.take(count)
    |> Enum.reduce(writer, &PacketWriter.write_uint32(&2, &1))
  end
end

defmodule BezgelorProtocol.Packets.World.ServerBuybackItems do
  @moduledoc "ServerBuybackItems (0x00BC): the whole buyback list (`Count u32, BuybackItem[]`)."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.BuybackItem

  defstruct items: []

  @impl true
  def opcode, do: :server_buyback_items

  @impl true
  def write(%__MODULE__{items: items}, writer) do
    writer = PacketWriter.write_uint32(writer, length(items))
    {:ok, Enum.reduce(items, writer, &BuybackItem.write(&2, &1))}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerBuybackItemUpdated do
  @moduledoc "ServerBuybackItemUpdated (0x00BA): an item sold to a vendor (`BuybackItem`)."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.Packets.World.BuybackItem

  defstruct [:item]

  @impl true
  def opcode, do: :server_buyback_item_updated

  @impl true
  def write(%__MODULE__{item: item}, writer), do: {:ok, BuybackItem.write(writer, item)}
end

defmodule BezgelorProtocol.Packets.World.ServerBuybackItemRemoved do
  @moduledoc "ServerBuybackItemRemoved (0x00BD): bought back or expired (`UniqueId u32`)."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct [:unique_id]

  @impl true
  def opcode, do: :server_buyback_item_removed

  @impl true
  def write(%__MODULE__{unique_id: id}, writer), do: {:ok, PacketWriter.write_uint32(writer, id)}
end
