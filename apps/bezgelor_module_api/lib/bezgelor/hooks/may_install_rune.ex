defmodule Bezgelor.Hooks.MayInstallRune do
  @moduledoc """
  Hook `may_install_rune` (check, cold): new runes are about to go into an item, worn or in the bags. A module answers
  `:ok` or `{:deny, text}`; the text is told to the player, no rune is used and the item stays as it was. Taking a
  rune out, adding a slot and rerolling one are not asked about.
  """

  @enforce_keys [:character_id, :item_id]
  defstruct [:character_id, :level, :realm_id, :item_id, rune_item_ids: [], equipped?: false]

  @type t :: %__MODULE__{
          character_id: integer(),
          level: pos_integer() | nil,
          realm_id: integer() | nil,
          item_id: non_neg_integer(),
          rune_item_ids: [pos_integer()],
          equipped?: boolean()
        }
end
