defmodule Bezgelor.Hooks.PlayerLogin do
  @moduledoc """
  Hook `player_login` (event): a character has entered the world with a new client connection. Sent once per
  connection, when the character stands in the world and can read its chat; not for a teleport or a change of zone.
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
