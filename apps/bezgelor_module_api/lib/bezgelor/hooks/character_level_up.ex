defmodule Bezgelor.Hooks.CharacterLevelUp do
  @moduledoc """
  Hook `character_level_up` (event): a character has reached a higher level, by play or by a Game Master. `from` is the
  level before; one award can give several levels, which is one event.
  """

  @enforce_keys [:character_id, :level]
  defstruct [:character_id, :realm_id, :name, :from, :level]

  @type t :: %__MODULE__{
          character_id: integer(),
          realm_id: integer() | nil,
          name: String.t() | nil,
          from: pos_integer() | nil,
          level: pos_integer()
        }
end
