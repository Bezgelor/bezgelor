defmodule Bezgelor.Module.Caller do
  @moduledoc """
  Who typed a module's chat command (`command/3` of `Bezgelor.Module`).

  `level` is the character's own, also where an instance plays it at another one. `in_world?` is false while the character
  is between two places; `dead?`, `in_combat?` and `level` are only certain when it is true. `group` has the ids of the
  character's group with its own, or nobody. What costs more to find out is asked for: `worn/1` and `can?/2`.
  """

  @enforce_keys [:character_id]
  defstruct [
    :character_id,
    :account_id,
    :realm_id,
    :name,
    :level,
    :worn,
    :can?,
    in_world?: false,
    dead?: false,
    in_combat?: false,
    group: []
  ]

  @type item :: %{
          item_id: pos_integer(),
          slot: non_neg_integer(),
          quality: non_neg_integer() | nil,
          family_id: non_neg_integer() | nil,
          category_id: non_neg_integer() | nil,
          type_id: non_neg_integer() | nil,
          runes: non_neg_integer()
        }

  @type t :: %__MODULE__{
          character_id: integer(),
          account_id: integer() | nil,
          realm_id: integer() | nil,
          name: String.t() | nil,
          level: pos_integer() | nil,
          worn: (-> [item()]) | nil,
          can?: (String.t() -> boolean()) | nil,
          in_world?: boolean(),
          dead?: boolean(),
          in_combat?: boolean(),
          group: [integer()]
        }

  @doc "What the character wears now, bags left out, with the same facts as `Bezgelor.Hooks.MayEquip`."
  @spec worn(t()) :: [item()]
  def worn(%__MODULE__{worn: fun}) when is_function(fun, 0), do: fun.()
  def worn(%__MODULE__{}), do: []

  @doc """
  May the caller's account use the permission `key` (`characters.revive`)? For the forms of a command that are not for
  every player. The answer is written to the admin audit log with the line that was typed, so ask only for a form that
  needs it.
  """
  @spec can?(t(), String.t()) :: boolean()
  def can?(%__MODULE__{can?: fun}, key) when is_function(fun, 1), do: fun.(key) == true
  def can?(%__MODULE__{}, _key), do: false
end
