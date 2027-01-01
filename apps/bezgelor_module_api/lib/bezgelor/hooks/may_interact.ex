defmodule Bezgelor.Hooks.MayInteract do
  @moduledoc """
  Hook `may_interact` (check, warm): a character is about to deal with other players. A module answers `:ok` or
  `{:deny, text}`; the text is told to the character who asked, so it has to make sense to either side.

  | `kind` | Asked when | `other_character_id` |
  |---|---|---|
  | `:trade` | a trade is offered | the one it is offered to |
  | `:group` | someone is invited, asks to join or is let in | every character of the group, one at a time |
  | `:mail` | a mail with credits, items or cash on delivery is sent (letters always go) | the one it is sent to |
  | `:market` | a market window is opened (auction house, commodity exchange) | nil |
  | `:group_finder` | the group finder is joined, and as it puts a team together | nil, then each pair of a team |

  For `:group`, `character_id` is the one who would join. Core asks once per pair, not once per side: a module that binds only one of the two has to look at both ids.
  """

  @enforce_keys [:kind, :character_id]
  defstruct [
    :kind,
    :character_id,
    :name,
    :level,
    :other_character_id,
    :other_name,
    :other_level,
    :realm_id
  ]

  @type kind :: :trade | :group | :mail | :market | :group_finder

  @type t :: %__MODULE__{
          kind: kind(),
          character_id: integer(),
          name: String.t() | nil,
          level: pos_integer() | nil,
          other_character_id: integer() | nil,
          other_name: String.t() | nil,
          other_level: pos_integer() | nil,
          realm_id: integer() | nil
        }
end
