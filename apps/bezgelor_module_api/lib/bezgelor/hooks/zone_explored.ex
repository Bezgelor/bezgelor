defmodule Bezgelor.Hooks.ZoneExplored do
  @moduledoc """
  Hook `zone_explored` (event): a character has uncovered the last piece of a zone's map. `map_zone_id` is the client's
  MapZone.
  """

  @enforce_keys [:character_id, :map_zone_id]
  defstruct [:character_id, :realm_id, :level, :map_zone_id]

  @type t :: %__MODULE__{
          character_id: integer(),
          realm_id: integer() | nil,
          level: pos_integer() | nil,
          map_zone_id: pos_integer()
        }
end
