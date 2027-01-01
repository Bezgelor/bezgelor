defmodule BezgelorDb.Schema.MarketAuction do
  @moduledoc """
  An auction house listing. The row is the escrow: it holds the item (a
  snapshot of the inventory row it came from) and the leading bid's credits
  (`current_bid`, owned by `top_bidder_id`) until the auction ends.

  `status`: `"open"`, `"sold"` (a buyer won or bought it out), `"expired"` (no
  bid by the end) or `"cancelled"`. `buyout` 0 means no buyout.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias BezgelorDb.Schema.Character

  @type t :: %__MODULE__{}

  schema "market_auctions" do
    belongs_to :seller, Character

    field :item_id, :integer
    field :quantity, :integer, default: 1
    field :max_stack, :integer, default: 1
    field :durability, :integer, default: 100
    field :max_durability, :integer, default: 100
    field :bound, :boolean, default: false
    field :charges, :integer
    field :random_seed, :integer
    field :enchant_id, :integer
    field :gem_ids, {:array, :integer}, default: []
    field :circuit, :map
    field :runes, :map
    field :imbuement_progress, :integer, default: 0

    # The copy's own level, quality and Prime tier (BezgelorData.ScaledItems); nil: its Item2 row's.
    # `item_level` and `item_quality` below are the search fields of the listing.
    field :copy_level, :integer
    field :copy_quality, :integer
    field :prime_tier, :integer

    # The character that crafted it, as in `inventory_items`
    field :crafted_by, :integer

    field :item_family, :integer, default: 0
    field :item_category, :integer, default: 0
    field :item_type, :integer, default: 0
    field :item_quality, :integer, default: 0
    field :item_level, :integer, default: 0

    field :min_bid, :integer
    field :buyout, :integer, default: 0
    field :current_bid, :integer, default: 0
    field :top_bidder_id, :integer
    field :bid_count, :integer, default: 0
    field :fee_paid, :integer, default: 0

    field :status, Ecto.Enum, values: [:open, :sold, :expired, :cancelled], default: :open
    field :listed_at, :utc_datetime_usec
    field :expires_at, :utc_datetime_usec
    field :closed_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  @fields [
    :seller_id, :item_id, :quantity, :max_stack, :durability, :max_durability, :bound, :charges,
    :random_seed, :enchant_id, :gem_ids, :circuit, :runes, :imbuement_progress,
    :copy_level, :copy_quality, :prime_tier, :crafted_by, :item_family, :item_category, :item_type, :item_quality,
    :item_level, :min_bid, :buyout, :current_bid, :top_bidder_id, :bid_count, :fee_paid, :status,
    :listed_at, :expires_at, :closed_at
  ]

  @doc false
  def changeset(auction, attrs) do
    auction
    |> cast(attrs, @fields)
    |> validate_required([:seller_id, :item_id, :quantity, :min_bid, :listed_at, :expires_at])
    |> validate_number(:min_bid, greater_than: 0)
    |> validate_number(:quantity, greater_than: 0)
    |> foreign_key_constraint(:seller_id)
  end

  @doc "The item fields of an auction, as a mail attachment."
  @spec attachment(t()) :: map()
  def attachment(%__MODULE__{} = a) do
    %{
      item_id: a.item_id,
      quantity: a.quantity,
      max_stack: a.max_stack,
      durability: a.durability,
      max_durability: a.max_durability,
      bound: a.bound,
      charges: a.charges,
      random_seed: a.random_seed,
      enchant_id: a.enchant_id,
      gem_ids: a.gem_ids || [],
      circuit: a.circuit,
      runes: a.runes,
      imbuement_progress: a.imbuement_progress,
      item_level: a.copy_level,
      item_quality: a.copy_quality,
      prime_tier: a.prime_tier,
      crafted_by: a.crafted_by
    }
  end
end
