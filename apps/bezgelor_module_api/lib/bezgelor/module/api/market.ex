defmodule Bezgelor.Module.Api.Market do
  @moduledoc """
  The commodity exchange and the auction house, as a module character. Each call is the transaction a player's
  request is (`BezgelorDb.Marketplace`), so fees, mail, expiry, the `market.*` events and the admin pages work
  unchanged. A refusal is `{:error, reason}` with the reason the database gives (`:not_enough_cash`,
  `:too_many_orders`, `:not_found`, ...); `{:error, :cap}` is a daily mint cap.

  Selling mints the item: a sell order or a listing is the only place a module's item exists, and it counts
  against `mint_items_per_day`. A buyer pays from its own credits, which a module gets from
  `Bezgelor.Module.Api.mint/3`. A listing fee is paid from the character's credits like a player's.
  """

  alias Bezgelor.Module.Api

  @doc """
  A commodity order. `%{side: :buy | :sell, item_id: id, count: n, price: copper_per_unit}`; a sell order mints
  the `n` items.
  """
  @spec place_order(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  def place_order(ctx, who, order), do: Api.call(:place_order, [ctx, who, order])

  @doc """
  An auction listing. `%{item_id: id, count: n, min_bid: copper, buyout: copper}` (`buyout` 0 for none); mints the
  items.
  """
  @spec post_auction(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  def post_auction(ctx, who, listing), do: Api.call(:post_auction, [ctx, who, listing])

  @doc "Buy an auction out: `%{auction_id: id, buyout: copper}` (what the listing event carries)."
  @spec buy(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  def buy(ctx, who, listing), do: Api.call(:buy, [ctx, who, listing])

  @doc "Bid on an auction: `%{auction_id: id, amount: copper}`."
  @spec bid(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  def bid(ctx, who, bid), do: Api.call(:bid, [ctx, who, bid])

  @doc "An item's value in copper, the price a vendor and the market's fees work from (0 for an unknown item)."
  @spec item_value(Api.ctx(), non_neg_integer()) :: non_neg_integer() | {:error, term()}
  def item_value(ctx, item_id), do: Api.call(:item_value, [ctx, item_id])

  @doc "How many units of a commodity the character has resting on the book as sell orders."
  @spec open_quantity(Api.ctx(), Api.character(), non_neg_integer()) ::
          non_neg_integer() | {:error, term()}
  def open_quantity(ctx, who, item_id), do: Api.call(:open_quantity, [ctx, who, item_id])
end
