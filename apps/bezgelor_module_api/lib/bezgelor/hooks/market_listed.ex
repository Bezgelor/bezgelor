defmodule Bezgelor.Hooks.MarketListed do
  @moduledoc """
  Hook `market_listed` (event, async): something was put up for sale. `kind` is `:auction` (a listing; `buyout`
  0 when it has none) or `:order` (a commodity sell order that rests on the book; `price` is per unit, `side`
  `:sell`). A buy order that rests is `side: :buy`. `character_id` is who listed it, a module character included.
  """

  @enforce_keys [:kind, :item_id]
  defstruct [
    :kind,
    :item_id,
    :character_id,
    :quantity,
    :price,
    :side,
    :order_id,
    :auction_id,
    :min_bid,
    buyout: 0
  ]

  @type t :: %__MODULE__{
          kind: :auction | :order,
          item_id: non_neg_integer(),
          character_id: integer() | nil,
          quantity: pos_integer() | nil,
          price: non_neg_integer() | nil,
          side: :buy | :sell | nil,
          order_id: integer() | nil,
          auction_id: integer() | nil,
          min_bid: non_neg_integer() | nil,
          buyout: non_neg_integer()
        }
end
