defmodule Bezgelor.Hooks.ReputationChanged do
  @moduledoc """
  Hook `reputation_changed` (event): a character's reputation with a faction is another one now. `amount` is the new
  amount and `standing` the client's level for it, from 0 (Reviled) to 10 (Beloved); `from` is the standing before.
  """

  @enforce_keys [:character_id, :faction_id, :amount, :standing]
  defstruct [:character_id, :realm_id, :faction_id, :amount, :standing, :from]

  @type t :: %__MODULE__{
          character_id: integer(),
          realm_id: integer() | nil,
          faction_id: pos_integer(),
          amount: number(),
          standing: 0..10,
          from: 0..10 | nil
        }
end
