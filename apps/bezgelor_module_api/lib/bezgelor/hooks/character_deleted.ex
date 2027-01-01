defmodule Bezgelor.Hooks.CharacterDeleted do
  @moduledoc """
  Hook `character_deleted` (event): a character was deleted, by its player or by an administrator. Sent once the
  deletion is stored. The character's row stays in the database, marked as deleted, and its name is free again.
  """

  @enforce_keys [:character_id]
  defstruct [:character_id, :account_id, :realm_id, :name, :level]

  @type t :: %__MODULE__{
          character_id: integer(),
          account_id: integer() | nil,
          realm_id: integer() | nil,
          name: String.t() | nil,
          level: pos_integer() | nil
        }
end
