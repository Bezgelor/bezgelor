defmodule Bezgelor.Hooks.SpawnStats do
  @moduledoc """
  Hook `creature_spawn_stats` (filter, warm): a creature is being created from a spawn definition. A filter
  multiplies `health_mult` (the creature's maximum and current health) and `damage_mult` (its damage-dealt
  multipliers); both are 1.0 as core hands them over and are kept between 0.05 and 10.

  `instance` is nil in the open world; inside an instanced map it is `%{world_id, kind, scale}` where `scale` is
  what a module set when the instance was created (`Bezgelor.Hooks.InstanceCreated`), or nil.
  """

  @enforce_keys [:creature_id]
  defstruct [:creature_id, :level, :instance, health_mult: 1.0, damage_mult: 1.0]

  @type t :: %__MODULE__{
          creature_id: non_neg_integer(),
          level: non_neg_integer() | nil,
          instance: map() | nil,
          health_mult: float(),
          damage_mult: float()
        }

  @min 0.05
  @max 10.0

  @doc "The bounds core enforces on a filter's result."
  @spec sanitize(t()) :: t()
  def sanitize(%__MODULE__{} = s),
    do: %{s | health_mult: clamp(s.health_mult), damage_mult: clamp(s.damage_mult)}

  defp clamp(x) when is_number(x), do: x |> max(@min) |> min(@max) |> Kernel.*(1.0)
  defp clamp(_), do: 1.0
end
