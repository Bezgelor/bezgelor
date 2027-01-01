defmodule Bezgelor.Hooks.MarketTraded do
  @moduledoc """
  Hook `market_traded` (event, async): a commodity trade or an auction sale happened. `kind` is `:trade` or
  `:auction`; `amount` is the total in copper, `quantity` the units, `fee` what the market destroyed.
  """

  @enforce_keys [:kind, :item_id]
  defstruct [:kind, :item_id, :quantity, :amount, :fee, :buyer_character_id, :seller_character_id]

  @type t :: %__MODULE__{
          kind: :trade | :auction,
          item_id: non_neg_integer(),
          quantity: pos_integer() | nil,
          amount: non_neg_integer() | nil,
          fee: non_neg_integer() | nil,
          buyer_character_id: integer() | nil,
          seller_character_id: integer() | nil
        }
end
