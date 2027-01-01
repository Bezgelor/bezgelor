defmodule BezgelorProtocol.Packets.World.MarketplaceWire do
  @moduledoc """
  The two structures every marketplace message is built from, and the result
  codes, in the client's layout (its unpack functions, read by the real client
  parser through the oracle: `test/client_oracle/marketplace_packets_test.exs`;
  `docs/community/protocol/families/marketplace.md`). Bit-packed, no byte
  alignment.

  ## CommodityOrder (372 bits)

  ```
  OrderId u64, Item2Id 18, Quantity u32, PricePerUnit u64, Price u64,
  IsBuyOrder 1, ForceImmediate 1, ListTime u64, ExpirationTime u64
  ```

  `ListTime` and `ExpirationTime` are Windows FILETIMEs (100 ns ticks since
  1601; the client turns them into seconds since 1970 for `GetListTime` and
  `GetExpirationTime`). A map with `:order_id, :item_id, :quantity,
  :price_per_unit, :price, :buy?, :force_immediate?` and `:listed_at` /
  `:expires_at` as `DateTime`s (or already FILETIMEs).

  ## AuctionInfo (the client's `Struct_140099c90`)

  ```
  AuctionId u64, OwnerCharacterId u64, MinimumBid u64, BuyoutPrice u64,
  CurrentBid u64, TopBidderCharacterId u64, ExpirationTime u64 (seconds left),
  Item2Id 18, Quantity u32, CoreItem2Id 18,
  MicrochipCount 3 + MicrochipCount x u32, RandomCircuitData u64,
  RandomGlyphData u32, ThresholdData u64, Unknown u32
  ```

  The client compares `ExpirationTime` with the thresholds of GameFormula 1056
  (300, 1800, 7200, 43200) in **seconds**, so it is the time left, not a date.
  The item's circuit and rune slots are the fields `NetworkItem.state_fields/1` gives:
  the auction window (`0x1406a1530`) hands them to the item stat calculation, the
  18 bits after the quantity as the power core and the counted words as the
  circuit's multipliers. The runes in the slots have no place here, so a listing
  shows the slots empty. ThresholdData is not modelled and sent as zero, and so is the
  last word, which the auction window does not read.
  """

  alias BezgelorProtocol.PacketWriter

  # GenericError values the marketplace replies carry (Lua `MarketplaceLib.AuctionPostResult`
  # maps these to its strings; NexusForever `GenericError`).
  @codes %{
    ok: 0x00,
    db_failure: 0x05,
    item_bad_id: 0x06,
    not_enough_to_fill_quantity: 0x13,
    not_enough_cash: 0x14,
    item_inventory_full: 0x1B,
    not_ready: 0x59,
    cannot_fill_order: 0x5A,
    too_many_orders: 0x5E,
    order_too_big: 0x5F,
    not_found: 0x60,
    bid_too_low: 0x61,
    own_item: 0x62,
    bid_too_high: 0x63,
    already_has_bid: 0x64,
    item_auction_disabled: 0x7B,
    commodity_disabled: 0x7C,
    missing_entitlement: 0x7E,
    too_many_bids: 0x92
  }

  # Seconds from 1601-01-01 to 1970-01-01.
  @filetime_epoch 11_644_473_600

  @doc "The GenericError value of a result atom (or an integer as is)."
  @spec code(atom() | non_neg_integer()) :: non_neg_integer()
  def code(code) when is_integer(code), do: code
  def code(atom), do: Map.fetch!(@codes, atom)

  @doc "All result atoms."
  def atoms, do: Map.keys(@codes)

  @doc "A `DateTime` (or Unix microseconds) as a FILETIME."
  @spec filetime(DateTime.t() | non_neg_integer() | nil) :: non_neg_integer()
  def filetime(nil), do: 0
  def filetime(%DateTime{} = at), do: (DateTime.to_unix(at, :second) + @filetime_epoch) * 10_000_000
  def filetime(ticks) when is_integer(ticks), do: ticks

  @doc "Seconds of a Unix time as a FILETIME to `DateTime` (tests)."
  @spec from_filetime(non_neg_integer()) :: DateTime.t()
  def from_filetime(ticks), do: DateTime.from_unix!(div(ticks, 10_000_000) - @filetime_epoch)

  @doc "Write a CommodityOrder (372 bits)."
  @spec write_order(PacketWriter.t(), map()) :: PacketWriter.t()
  def write_order(writer, order) do
    writer
    |> PacketWriter.write_uint64(Map.get(order, :order_id, 0))
    |> PacketWriter.write_bits(order.item_id, 18)
    |> PacketWriter.write_uint32(order.quantity)
    |> PacketWriter.write_uint64(order.price_per_unit)
    |> PacketWriter.write_uint64(Map.get(order, :price, order.price_per_unit * order.quantity))
    |> PacketWriter.write_bits(if(Map.get(order, :buy?, false), do: 1, else: 0), 1)
    |> PacketWriter.write_bits(if(Map.get(order, :force_immediate?, false), do: 1, else: 0), 1)
    |> PacketWriter.write_uint64(filetime(Map.get(order, :listed_at)))
    |> PacketWriter.write_uint64(filetime(Map.get(order, :expires_at)))
  end

  @doc "Write an AuctionInfo."
  @spec write_auction(PacketWriter.t(), map()) :: PacketWriter.t()
  def write_auction(writer, a) do
    microchips = Map.get(a, :microchips, [])

    writer
    |> PacketWriter.write_uint64(Map.get(a, :auction_id, 0))
    |> PacketWriter.write_uint64(Map.get(a, :owner_id, 0))
    |> PacketWriter.write_uint64(Map.get(a, :min_bid, 0))
    |> PacketWriter.write_uint64(Map.get(a, :buyout, 0))
    |> PacketWriter.write_uint64(Map.get(a, :current_bid, 0))
    |> PacketWriter.write_uint64(Map.get(a, :top_bidder_id, 0))
    |> PacketWriter.write_uint64(Map.get(a, :seconds_left, 0))
    |> PacketWriter.write_bits(a.item_id, 18)
    |> PacketWriter.write_uint32(Map.get(a, :quantity, 1))
    |> PacketWriter.write_bits(Map.get(a, :core_item_id, 0), 18)
    |> PacketWriter.write_bits(length(microchips), 3)
    |> then(fn w -> Enum.reduce(microchips, w, &PacketWriter.write_uint32(&2, &1)) end)
    |> PacketWriter.write_uint64(Map.get(a, :random_circuit_data, 0))
    |> PacketWriter.write_uint32(Map.get(a, :random_glyph_data, 0))
    |> PacketWriter.write_uint64(Map.get(a, :threshold_data, 0))
    |> PacketWriter.write_uint32(Map.get(a, :unknown, 0))
  end
end

defmodule BezgelorProtocol.Packets.World.ServerCommodityInfoResults do
  @moduledoc """
  ServerCommodityInfoResults (0x024C): the answer to `ClientRequestCommodityInfo`,
  once per requested item (the Commodity window hides a row until it arrives).

  ```
  Item2Id 18, BuyOrderCount u32, BuyPrices u64[3], SellOrderCount u32,
  SellPrices u64[3], OrdersCount u32, CommodityOrder[OrdersCount]
  ```

  The client's `tStats`: the counts are the units on each side
  (`nBuyOrderCount`, `nSellOrderCount`, shown as "available" in Buy Now);
  `BuyPrices` / `SellPrices` are the average price of the best 1, 10 and 50
  units (`Top1`, `Top10`, `Top50`); 0 shows as "no data". `orders` lists open
  orders (the client's `arOrders`, unused by the shipped addon).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  defstruct item_id: 0, buy_count: 0, buy_prices: [0, 0, 0], sell_count: 0, sell_prices: [0, 0, 0], orders: []

  @impl true
  def opcode, do: :server_commodity_info_results

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(p.item_id, 18)
      |> PacketWriter.write_uint32(p.buy_count)
      |> then(fn w -> Enum.reduce(prices(p.buy_prices), w, &PacketWriter.write_uint64(&2, &1)) end)
      |> PacketWriter.write_uint32(p.sell_count)
      |> then(fn w -> Enum.reduce(prices(p.sell_prices), w, &PacketWriter.write_uint64(&2, &1)) end)
      |> PacketWriter.write_uint32(length(p.orders))

    {:ok, Enum.reduce(p.orders, writer, &MarketplaceWire.write_order(&2, &1))}
  end

  defp prices(list), do: Enum.take(list ++ [0, 0, 0], 3)
end

defmodule BezgelorProtocol.Packets.World.ServerCommodityOrderResult do
  @moduledoc """
  ServerCommodityOrderResult (0x06DB): the outcome of posting a buy or sell
  order (the client's `PostCommodityOrderResult(result, order, cost)`).

  ```
  Result 8 (GenericError), CommodityOrder, CostToPostOrder u64
  ```

  `order` echoes what was posted (the resting order with its id when part of it
  rests, id 0 when it filled at once or was refused). `cost` is the fee charged
  to post it (the buy tax).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  defstruct result: :ok, order: nil, cost: 0

  @impl true
  def opcode, do: :server_commodity_order_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(MarketplaceWire.code(p.result), 8)
      |> MarketplaceWire.write_order(p.order)
      |> PacketWriter.write_uint64(p.cost)

    {:ok, writer}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerCommodityAuctionRemoved do
  @moduledoc """
  ServerCommodityAuctionRemoved (0x024B): an order left the exchange (the
  client's `CommodityAuctionRemoved(type, order)`).

  ```
  CommodityOrder, Type 32 (AuctionEventType: 2 Fill, 3 Expire, 4 Cancel)
  ```
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  @types %{post: 0, bid: 1, fill: 2, expire: 3, cancel: 4}

  defstruct order: nil, type: :fill

  @doc "AuctionEventType values."
  def type_code(type) when is_atom(type), do: Map.fetch!(@types, type)
  def type_code(type) when is_integer(type), do: type

  @impl true
  def opcode, do: :server_commodity_auction_removed

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> MarketplaceWire.write_order(p.order)
     |> PacketWriter.write_bits(type_code(p.type), 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerCommodityAuctionFilledPartial do
  @moduledoc """
  ServerCommodityAuctionFilledPartial (0x024A): part of an order was filled by
  another player's order (the client's `CommodityAuctionFilledPartial`).
  Same layout as `ServerCommodityAuctionRemoved`: the order as it stands now
  (`quantity` is what is left), then the event type (Fill, 2).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{MarketplaceWire, ServerCommodityAuctionRemoved}

  defstruct order: nil, type: :fill

  @impl true
  def opcode, do: :server_commodity_auction_filled_partial

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> MarketplaceWire.write_order(p.order)
     |> PacketWriter.write_bits(ServerCommodityAuctionRemoved.type_code(p.type), 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerOwnedCommodityOrders do
  @moduledoc """
  ServerOwnedCommodityOrders (0x064C): the player's open orders, the answer to
  `ClientRequestOwnedCommodityOrders` (`OwnedCommodityOrders(orders)`; the
  window counts the buy and sell orders against the order limit).

  ```
  OrdersCount u32, CommodityOrder[OrdersCount]
  ```
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  defstruct orders: []

  @impl true
  def opcode, do: :server_owned_commodity_orders

  @impl true
  def write(%__MODULE__{orders: orders}, writer) do
    writer = PacketWriter.write_uint32(writer, length(orders))
    {:ok, Enum.reduce(orders, writer, &MarketplaceWire.write_order(&2, &1))}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerAuctionSearchResults do
  @moduledoc """
  ServerAuctionSearchResults (0x0563): a page of an auction search
  (`ItemAuctionSearchResults(page, total, auctions)`). The window's wait screen
  only clears when this arrives, so every search is answered, with zero
  results too.

  ```
  TotalResultCount u32, CurrentPage u32, AuctionsCount u32, AuctionInfo[AuctionsCount]
  ```
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  defstruct total: 0, page: 0, auctions: []

  @impl true
  def opcode, do: :server_auction_search_results

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_uint32(p.total)
      |> PacketWriter.write_uint32(p.page)
      |> PacketWriter.write_uint32(length(p.auctions))

    {:ok, Enum.reduce(p.auctions, writer, &MarketplaceWire.write_auction(&2, &1))}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerOwnedItemAuctions do
  @moduledoc """
  ServerOwnedItemAuctions (0x064D): the player's open auctions and the ones
  they lead (`OwnedItemAuctions(auctions)`).

  ```
  AuctionsCount u32, AuctionInfo[AuctionsCount]
  ```
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  defstruct auctions: []

  @impl true
  def opcode, do: :server_owned_item_auctions

  @impl true
  def write(%__MODULE__{auctions: auctions}, writer) do
    writer = PacketWriter.write_uint32(writer, length(auctions))
    {:ok, Enum.reduce(auctions, writer, &MarketplaceWire.write_auction(&2, &1))}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerAuctionPostResult do
  @moduledoc """
  ServerAuctionPostResult (0x06DD): the outcome of listing an item
  (`PostItemAuctionResult(result, auction)`).

  ```
  Result 8 (GenericError), AuctionInfo
  ```
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  defstruct result: :ok, auction: nil

  @impl true
  def opcode, do: :server_auction_post_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(MarketplaceWire.code(p.result), 8)
     |> MarketplaceWire.write_auction(p.auction)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerAuctionBidResult do
  @moduledoc """
  ServerAuctionBidResult (0x0560): the outcome of a bid or a buyout
  (`ItemAuctionBidResult(result, auction)`). Same layout as
  `ServerAuctionPostResult`. `Ok` and `NotFound` make the window repeat its
  last search.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  defstruct result: :ok, auction: nil

  @impl true
  def opcode, do: :server_auction_bid_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(MarketplaceWire.code(p.result), 8)
     |> MarketplaceWire.write_auction(p.auction)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerAuctionCancelResult do
  @moduledoc """
  ServerAuctionCancelResult (0x0565): the outcome of cancelling a listing
  (`ItemCancelResult(result, auction)`).

  ```
  AuctionInfo, Result 8 (GenericError)
  ```

  Cancelling a listing that has a bid is refused with `already_has_bid`
  (the window has a message for it).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MarketplaceWire

  defstruct result: :ok, auction: nil

  @impl true
  def opcode, do: :server_auction_cancel_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer = MarketplaceWire.write_auction(writer, p.auction)
    {:ok, PacketWriter.write_bits(writer, MarketplaceWire.code(p.result), 8)}
  end
end

for {module, op, doc} <- [
      {ServerAuctionBidPosted, :server_auction_bid_posted,
       "ServerAuctionBidPosted (0x055F): someone bid on an item the player listed (`ItemAuctionBidPosted`)."},
      {ServerAuctionOutbid, :server_auction_outbid,
       "ServerAuctionOutbid (0x0562): someone outbid the player, or bought the item out (`ItemAuctionOutbid`)."},
      {ServerAuctionWon, :server_auction_won,
       "ServerAuctionWon (0x0564): an auction ended with a buyer. Sent to the buyer and the seller; the window picks the \"sold\" or \"won\" text by whether the player owns the auction (`ItemAuctionWon`)."},
      {ServerAuctionExpired, :server_auction_expired,
       "ServerAuctionExpired (0x0561): a listing ended with no bid (`ItemAuctionExpired`)."}
    ] do
  defmodule Module.concat(BezgelorProtocol.Packets.World, module) do
    @moduledoc doc <> "\n\nLayout: one AuctionInfo.\n"
    @behaviour BezgelorProtocol.Packet.Writable

    alias BezgelorProtocol.Packets.World.MarketplaceWire

    @opcode op
    defstruct auction: nil

    @impl true
    def opcode, do: @opcode

    @impl true
    def write(%__MODULE__{auction: auction}, writer),
      do: {:ok, MarketplaceWire.write_auction(writer, auction)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMarketplaceStatus do
  @moduledoc """
  ServerMarketplaceStatus (0x0640): the exchanges are enabled or disabled
  (`CommodityAuctionsDisabled`, `ItemAuctionsDisabled`) and the open window
  closes.

  ```
  Status 32 (flags: 1 auctions disabled, 2 commodities disabled)
  ```
  """
  @behaviour BezgelorProtocol.Packet.Writable

  import Bitwise

  alias BezgelorProtocol.PacketWriter

  defstruct auctions_disabled: false, commodities_disabled: false

  @impl true
  def opcode, do: :server_marketplace_status

  @impl true
  def write(%__MODULE__{} = p, writer) do
    status = if(p.auctions_disabled, do: 1, else: 0) ||| if(p.commodities_disabled, do: 2, else: 0)
    {:ok, PacketWriter.write_bits(writer, status, 32)}
  end
end
