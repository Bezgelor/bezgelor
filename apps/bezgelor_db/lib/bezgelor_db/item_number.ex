defmodule BezgelorDb.ItemNumber do
  @moduledoc """
  An item's number, which its random stats follow from (`BezgelorData.RandomStats`).

  It is the item's `random_seed`, drawn when the item is made (`BezgelorData.RandomStats.new_item/2`),
  or, for an item made without one, the id of its row. A row keeps its id for as long as it exists:
  moving, wearing and trading an item keep the row. A mail, an auction, a guild bank and a vendor's
  buyback make another one, so they store the number with the item (`kept/1`), and it has the same
  stats wherever it goes. Nothing is rolled, and nothing written, when an item is looked at.

  **Never change how the number follows from the id**: the items players own would get other stats.
  """

  # `random_seed` is a 4-byte integer in `inventory_items`.
  @seeds 2_147_483_648

  @doc "How many different numbers an item can have: 0 to one below this."
  @spec seeds() :: pos_integer()
  def seeds, do: @seeds

  @doc "The number of a stored item (or of a copy of one), or nil for an item with neither a number nor a row."
  @spec of(map()) :: non_neg_integer() | nil
  def of(item) do
    case {Map.get(item, :random_seed), Map.get(item, :id)} do
      {seed, _id} when is_integer(seed) -> seed
      {_none, id} when is_integer(id) -> rem(id, @seeds)
      _ -> nil
    end
  end

  @doc """
  The `random_seed` that another row of this item stores: its number, for an item that does not stack
  (`max_stack` 1). A stack keeps what it has, none: items with random stats do not stack.
  """
  @spec kept(map()) :: non_neg_integer() | nil
  def kept(%{max_stack: 1} = item), do: of(item)
  def kept(item), do: Map.get(item, :random_seed)
end
