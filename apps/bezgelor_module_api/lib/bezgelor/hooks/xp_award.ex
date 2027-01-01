defmodule Bezgelor.Hooks.XpAward do
  @moduledoc """
  Hook `xp_award` (filter, warm): experience about to be granted, before the entitlement bonus and the rested
  bonus. A filter returns the award with `amount` changed and its `{module_id, factor}` added to `modifiers`.

  `reason` is the client's ExpReason: 1 GM grant (never filtered), 2 kill, 3 quest, others by source. A module
  reads `source` instead:

  | `source` | What the experience is for |
  |---|---|
  | `:kill` | a creature; `creature_id` and `creature_level` say which |
  | `:quest` | a quest |
  | `:explore` | a place found |
  | `:event` | a public event in the open world or an instance |
  | `:match` | a match of the group finder or a battleground |
  | `:gm` | a Game Master's grant; never offered to a filter |
  | `:other` | everything else, such as a challenge or a path mission |

  `level` is the character's own level; `level_adjusted` is true where an instance plays them at another one. `place`
  is `:open`, `:instance` or `:pvp`. `near/1` lists the living characters within 100 m in the same place; it is worked out
  only when a module calls it.

  `rested` is true. A filter that sets it to false leaves the rested bonus out of this award and the pool as it is.
  """

  @enforce_keys [:amount, :reason]
  defstruct [
    :amount,
    :reason,
    :character_id,
    :level,
    :realm_id,
    :creature_id,
    :creature_level,
    :place,
    source: :other,
    level_adjusted: false,
    near: nil,
    rested: true,
    base: nil,
    modifiers: []
  ]

  @type source :: :kill | :quest | :explore | :event | :match | :gm | :other

  @type t :: %__MODULE__{
          amount: non_neg_integer(),
          base: non_neg_integer() | nil,
          reason: non_neg_integer(),
          source: source(),
          character_id: integer() | nil,
          level: pos_integer() | nil,
          level_adjusted: boolean(),
          creature_id: non_neg_integer() | nil,
          creature_level: pos_integer() | nil,
          place: :open | :instance | :pvp | nil,
          near: (-> [integer()]) | nil,
          rested: boolean(),
          realm_id: integer() | nil,
          modifiers: [{atom(), number()}]
        }

  @doc "A new award for `amount` XP; `base` keeps the amount core computed."
  @spec new(non_neg_integer(), non_neg_integer(), keyword()) :: t()
  def new(amount, reason, opts \\ []) do
    struct!(__MODULE__, [amount: amount, base: amount, reason: reason] ++ opts)
  end

  @doc "The ids of the other living characters within 100 m in the same place, worked out now (none where core cannot say)."
  @spec near(t()) :: [integer()]
  def near(%__MODULE__{near: fun}) when is_function(fun, 0), do: fun.()
  def near(%__MODULE__{}), do: []

  @doc "The bounds core enforces on a filter's result: XP stays a non-negative integer, `rested` a boolean."
  @spec sanitize(t()) :: t()
  def sanitize(%__MODULE__{rested: rested} = award) when not is_boolean(rested),
    do: sanitize(%{award | rested: true})

  def sanitize(%__MODULE__{amount: amount} = award) when is_integer(amount) and amount >= 0,
    do: award

  def sanitize(%__MODULE__{amount: amount} = award) when is_number(amount) and amount >= 0,
    do: %{award | amount: round(amount)}

  def sanitize(%__MODULE__{} = award), do: %{award | amount: 0}
end
