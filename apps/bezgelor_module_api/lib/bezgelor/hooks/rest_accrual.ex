defmodule Bezgelor.Hooks.RestAccrual do
  @moduledoc """
  Hook `rest_accrual` (filter, warm): rested experience is about to be added to a character's pool. A filter returns
  the accrual with a smaller `amount`; 0 gives none, and more than core computed is not given. What the pool holds already stays.

  `source` is `:offline` (the time since the character was last played, at character select), `:housing` (a rest tick
  at home) or `:item` (a flask or another effect that gives rested experience).
  """

  @enforce_keys [:amount, :source]
  defstruct [:amount, :source, :character_id, :level, :realm_id]

  @type t :: %__MODULE__{
          amount: non_neg_integer(),
          source: :offline | :housing | :item,
          character_id: integer() | nil,
          level: pos_integer() | nil,
          realm_id: integer() | nil
        }

  @doc "Core's bounds: a whole amount, never negative; only the amount can be changed."
  @spec sanitize(t(), t()) :: t()
  def sanitize(%__MODULE__{amount: amount}, %__MODULE__{} = before)
      when is_number(amount) and amount >= 0,
      do: %{before | amount: round(amount)}

  def sanitize(%__MODULE__{}, %__MODULE__{} = before), do: %{before | amount: 0}
end
