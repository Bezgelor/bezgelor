defmodule Bezgelor.Hooks.QuestCompleted do
  @moduledoc """
  Hook `quest_completed` (event): a character has completed a quest and its rewards are given. A quest that can be
  repeated is sent each time.
  """

  @enforce_keys [:character_id, :quest_id]
  defstruct [:character_id, :realm_id, :level, :quest_id]

  @type t :: %__MODULE__{
          character_id: integer(),
          realm_id: integer() | nil,
          level: pos_integer() | nil,
          quest_id: pos_integer()
        }
end
