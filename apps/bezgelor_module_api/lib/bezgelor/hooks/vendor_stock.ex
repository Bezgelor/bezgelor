defmodule Bezgelor.Hooks.VendorStock do
  @moduledoc """
  Hook `vendor_stock` (filter, warm): the items a vendor offers, as it opens, before they reach the client. A
  filter returns the payload with `items` changed: it may add entries (`%{item_id: id}` is enough) or remove them.

  Core renumbers the list afterwards (`index` is the position, 1-based), drops an item the client's tables do
  not have or that is retired, drops a repeat, and keeps at most `max_items()` entries. Prices stay the
  client's; a filter cannot change them.
  """

  @max_items 200

  @enforce_keys [:creature_id]
  defstruct [:creature_id, :realm_id, items: []]

  @type entry :: %{
          required(:item_id) => pos_integer(),
          optional(:index) => pos_integer(),
          optional(:category_index) => non_neg_integer()
        }
  @type t :: %__MODULE__{
          creature_id: non_neg_integer(),
          realm_id: integer() | nil,
          items: [entry()]
        }

  @doc "The most entries a shop keeps."
  @spec max_items() :: pos_integer()
  def max_items, do: @max_items

  @doc "The shape core relies on: a list of entries with a positive integer `item_id`; anything else is dropped."
  @spec sanitize(t()) :: t()
  def sanitize(%__MODULE__{items: items} = payload) when is_list(items) do
    %{payload | items: for(%{item_id: id} = entry <- items, is_integer(id) and id > 0, do: entry)}
  end

  def sanitize(%__MODULE__{} = payload), do: %{payload | items: []}
end
