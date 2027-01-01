defmodule BezgelorDb.Schema.GuildBankItem do
  @moduledoc """
  An item in a guild bank tab, stored as a snapshot of the inventory row it
  came from (an item in the bank belongs to no character), like a mail
  attachment. The client names it by a guid; `guid/1` keeps these apart from
  inventory item guids.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  # Bank item guids sit far above the database ids of inventory items, which
  # the client keys its items by too (2^40).
  @guid_base 1_099_511_627_776

  schema "guild_bank_items" do
    field :guild_id, :integer
    field :tab, :integer
    field :slot, :integer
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

    # The copy's own level, quality and Prime tier (BezgelorData.ScaledItems); nil: its Item2 row's
    field :item_level, :integer
    field :item_quality, :integer
    field :prime_tier, :integer

    # The character that crafted it, as in `inventory_items`
    field :crafted_by, :integer
  end

  @doc "The guid the client sees for a bank item (a row or its id)."
  def guid(%__MODULE__{id: id}), do: @guid_base + id
  def guid(id) when is_integer(id), do: @guid_base + id

  @doc "The row id of a bank item guid, or `nil` when it is not one."
  def id_of(guid) when is_integer(guid) and guid > @guid_base, do: guid - @guid_base
  def id_of(_), do: nil

  @doc false
  def changeset(item, attrs) do
    item
    |> cast(attrs, [
      :guild_id,
      :tab,
      :slot,
      :item_id,
      :quantity,
      :max_stack,
      :durability,
      :max_durability,
      :bound,
      :charges,
      :random_seed,
      :enchant_id,
      :gem_ids,
      :circuit,
      :runes,
      :imbuement_progress,
      :item_level,
      :item_quality,
      :prime_tier,
      :crafted_by
    ])
    |> validate_required([:guild_id, :tab, :slot, :item_id])
    |> validate_number(:quantity, greater_than: 0)
    |> unique_constraint([:guild_id, :tab, :slot])
  end
end
