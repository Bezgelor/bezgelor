defmodule BezgelorProtocol.Packets.World.ServerVendorItemsUpdated do
  @moduledoc """
  ServerVendorItemsUpdated (0x090B): opens a vendor window with its stock
  (NexusForever `VendorInfo.Build`, sent on ClientEntityInteract Vendor).

  Layout (NexusForever's, with the multipliers in the client's order):
  ```
  Guid u32, Categories count u32, Category[] {Index u32, LocalisedTextId u32},
  Items count u32, Item[] {Index u32, Unknown1 4, ItemId u32, Unknown3 u32,
    Unknown4 u32, PrerequisiteId 17, Unknown6 u32, CategoryIndex u32, Unknown8 u32,
    Unknown9 u64, UnknownA u32,
    ExtraCost1/2 {ExtraCostType 3, Quantity u32, ItemOrCurrencyId u32}},
  BuyPriceMultiplier f32, SellPriceMultiplier f32, Unknown2 bool,
  Unknown3 bool, Unknown4 bool
  ```

  The two multipliers go buy first, then sell (NexusForever names them the other way round).
  The client's unpack (WildStar64 0x140097ca0) stores the first at struct +0x20 and the
  second at +0x24; its handler (0x1403db9a0) copies them to the vendor at +0x36dc and +0x36e0.
  The vendor list it builds for each item (0x14047aba0) and `Item:GetBuyPrice` (0x14041bf80)
  multiply the item's credit price by +0x36dc; `Item:GetSellPrice` (0x14041bcc0) and
  0x140675763 multiply the item's sell value by +0x36e0. Read from the disassembly (the method
  names from the client's Lua tables); The Genesis Prime's schema (Jim Daily) has the same order.

  The 17-bit field (NexusForever's Unknown5) is a Prerequisite row id. The client's
  vendor window checks it for each good (`bMeetsPreq` of the item in `Vendor.lua`):
  a good whose requirement the player does not meet is shown in red and cannot be
  bought. A reputation vendor's goods ask for a standing with it (`:prerequisite_id`); a path vendor's
  unlocks name the path level they need. The client keeps the id at +0xec of its vendor item
  (0x14047aba0) and hands it to the window as `idPrereq` (0x14065a67d, 0x14065a954); the tooltip shows
  the row's failure text (ToolTips.lua, `GetPrereqInfo`).

  A category is a heading of the window by its LocalizedText id; the client puts a
  good whose `category_index` no category has under "General".

  Items are `%{index, item_id, category_index}` with optional `:prerequisite_id`, `:extra_cost1`
  and `:extra_cost2` (`%{type, quantity, item_or_currency_id}`); the unknown
  fields are 0 as in NexusForever. NexusForever sends Unknown2 = Unknown3 =
  true, Unknown4 = false.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct guid: 0,
            categories: [],
            items: [],
            sell_price_multiplier: 1.0,
            buy_price_multiplier: 1.0,
            unknown2: true,
            unknown3: true,
            unknown4: false

  @impl true
  def opcode, do: :server_vendor_items_updated

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_uint32(p.guid)
      |> PacketWriter.write_uint32(length(p.categories))

    writer =
      Enum.reduce(p.categories, writer, fn c, w ->
        w |> PacketWriter.write_uint32(c.index) |> PacketWriter.write_uint32(c.localised_text_id)
      end)

    writer = PacketWriter.write_uint32(writer, length(p.items))
    writer = Enum.reduce(p.items, writer, &write_item(&2, &1))

    writer =
      writer
      |> PacketWriter.write_float32(p.buy_price_multiplier / 1)
      |> PacketWriter.write_float32(p.sell_price_multiplier / 1)
      |> PacketWriter.write_bits(bit(p.unknown2), 1)
      |> PacketWriter.write_bits(bit(p.unknown3), 1)
      |> PacketWriter.write_bits(bit(p.unknown4), 1)

    {:ok, writer}
  end

  defp write_item(w, item) do
    w
    |> PacketWriter.write_uint32(item.index)
    |> PacketWriter.write_bits(0, 4)
    |> PacketWriter.write_uint32(item.item_id)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_bits(Map.get(item, :prerequisite_id, 0), 17)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_uint32(item.category_index)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_uint64(0)
    |> PacketWriter.write_uint32(0)
    |> write_extra_cost(Map.get(item, :extra_cost1))
    |> write_extra_cost(Map.get(item, :extra_cost2))
  end

  defp write_extra_cost(w, nil),
    do: write_extra_cost(w, %{type: 0, quantity: 0, item_or_currency_id: 0})

  defp write_extra_cost(w, cost) do
    w
    |> PacketWriter.write_bits(cost.type, 3)
    |> PacketWriter.write_uint32(cost.quantity)
    |> PacketWriter.write_uint32(cost.item_or_currency_id)
  end

  defp bit(true), do: 1
  defp bit(_), do: 0
end
