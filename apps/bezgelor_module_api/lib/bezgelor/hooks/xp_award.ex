defmodule Bezgelor.Hooks.XpAward do
  @moduledoc """
  Hook `xp_award` (filter, warm): experience about to be granted, before the entitlement bonus and the rested
  bonus. A filter returns the award with `amount` changed and its `{module_id, factor}` added to `modifiers`.

  `reason` is the client's ExpReason: 1 GM grant (never filtered), 2 kill, 3 quest, others by source.
  """

  @enforce_keys [:amount, :reason]
  defstruct [:amount, :reason, :character_id, :level, :realm_id, base: nil, modifiers: []]

  @type t :: %__MODULE__{
          amount: non_neg_integer(),
          base: non_neg_integer() | nil,
          reason: non_neg_integer(),
          character_id: integer() | nil,
          level: pos_integer() | nil,
          realm_id: integer() | nil,
          modifiers: [{atom(), number()}]
        }

  @doc "A new award for `amount` XP; `base` keeps the amount core computed."
  @spec new(non_neg_integer(), non_neg_integer(), keyword()) :: t()
  def new(amount, reason, opts \\ []) do
    struct!(__MODULE__, [amount: amount, base: amount, reason: reason] ++ opts)
  end

  @doc "The bounds core enforces on a filter's result: XP stays a non-negative integer."
  @spec sanitize(t()) :: t()
  def sanitize(%__MODULE__{amount: amount} = award) when is_integer(amount) and amount >= 0,
    do: award

  def sanitize(%__MODULE__{amount: amount} = award) when is_number(amount) and amount >= 0,
    do: %{award | amount: round(amount)}

  def sanitize(%__MODULE__{} = award), do: %{award | amount: 0}
end
