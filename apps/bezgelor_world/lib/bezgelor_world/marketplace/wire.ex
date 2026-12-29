defmodule BezgelorWorld.Marketplace.Wire do
  @moduledoc """
  Database rows as the maps the marketplace packets write
  (`BezgelorProtocol.Packets.World.MarketplaceWire`). Pure.
  """

  alias BezgelorDb.Schema.{MarketAuction, MarketOrder}
  alias BezgelorProtocol.Packets.World.NetworkItem

  @doc """
  A commodity order. `quantity` is what is left to fill unless given; an order
  that did not rest (filled at once, refused) has id 0.
  """
  @spec order(MarketOrder.t() | map(), keyword()) :: map()
  def order(%{} = o, opts \\ []) do
    quantity = Keyword.get(opts, :quantity, o.remaining)

    %{
      order_id: Keyword.get(opts, :order_id, o.id),
      item_id: o.item_id,
      quantity: quantity,
      price_per_unit: o.unit_price,
      price: quantity * o.unit_price,
      buy?: o.side == :buy,
      force_immediate?: Keyword.get(opts, :immediate?, false),
      listed_at: o.listed_at,
      expires_at: o.expires_at
    }
  end

  @doc "The order a client asked for, as it echoes in a refusal (id 0, nothing listed)."
  @spec requested_order(map(), DateTime.t()) :: map()
  def requested_order(req, now) do
    %{
      order_id: 0,
      item_id: req.item_id,
      quantity: req.quantity,
      price_per_unit: req.price_per_unit,
      price: min(req.quantity * req.price_per_unit, 0xFFFF_FFFF_FFFF_FFFF),
      buy?: req.buy?,
      force_immediate?: req.force_immediate?,
      listed_at: now,
      expires_at: now
    }
  end

  @doc "An auction with the seconds left to `now` and its item's circuit and rune slots."
  @spec auction(MarketAuction.t(), DateTime.t()) :: map()
  def auction(%MarketAuction{} = a, now) do
    %{
      auction_id: a.id,
      owner_id: a.seller_id,
      min_bid: a.min_bid,
      buyout: a.buyout,
      current_bid: a.current_bid,
      top_bidder_id: a.top_bidder_id || 0,
      seconds_left: max(DateTime.diff(a.expires_at, now, :second), 0),
      item_id: a.item_id,
      quantity: a.quantity
    }
    # (By the item's own fields: an auction's `item_level` and `item_quality` are what a search goes by.)
    |> Map.merge(a |> MarketAuction.attachment() |> NetworkItem.state_fields())
  end

  @doc "The auction of a request that matched none (the packets still carry one)."
  @spec blank_auction(non_neg_integer(), non_neg_integer()) :: map()
  def blank_auction(item_id, auction_id \\ 0), do: %{auction_id: auction_id, item_id: item_id}
end
