defmodule Bezgelor.Hooks.AchievementCompleted do
  @moduledoc """
  Hook `achievement_completed` (event, async): a character completed an achievement by play, a GM grant or a
  portal grant. A completion that a module's own `progress_loaded` grants gave is not announced again.

  `at` is the completion time stored on the row.
  """

  @enforce_keys [:character_id, :achievement_id]
  defstruct [:character_id, :account_id, :achievement_id, :at]

  @type t :: %__MODULE__{
          character_id: integer(),
          account_id: integer() | nil,
          achievement_id: non_neg_integer(),
          at: DateTime.t() | nil
        }
end
