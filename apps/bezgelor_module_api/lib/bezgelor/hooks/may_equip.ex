defmodule Bezgelor.Hooks.MayEquip do
  @moduledoc """
  Hook `may_equip` (check, warm): an item is about to be worn, from the bags or the bank, or as the other half of a
  swap. A module answers `:ok` or `{:deny, text}`; the text is told to the player and the item stays where it is.
  Bags are never asked about, and neither is the gear a new character starts with. What is already worn stays on.

  `quality` is the item's own where its copy has one (gear that scales with the level), else the one in the client's
  item table; `family_id`, `category_id` and `type_id` say what kind of item it is. `slot` is the equipment slot, and
  `runes` how many runes are in the item.
  """

  @enforce_keys [:character_id, :item_id]
  defstruct [
    :character_id,
    :level,
    :realm_id,
    :item_id,
    :slot,
    :quality,
    :family_id,
    :category_id,
    :type_id,
    runes: 0
  ]

  @type t :: %__MODULE__{
          character_id: integer(),
          level: pos_integer() | nil,
          realm_id: integer() | nil,
          item_id: non_neg_integer(),
          slot: non_neg_integer() | nil,
          quality: non_neg_integer() | nil,
          family_id: non_neg_integer() | nil,
          category_id: non_neg_integer() | nil,
          type_id: non_neg_integer() | nil,
          runes: non_neg_integer()
        }
end
