defmodule Bezgelor.Hooks.InstanceCreated do
  @moduledoc """
  Hook `instance_created` (filter, cold): an instanced map has just been created for a group or a player, before
  anyone is in it. A filter may change:

    * `capacity`: how many players the instance admits (1 to 40; core's value is the map's usual size);
    * `scale`: `%{health: x, damage: y}`, multipliers (0.05 to 10) for the health and damage of the instance's
      creatures, applied as each spawns;
    * `forces_level_scaling`: the instance scales its players' level, as a rallied normal run does.

  `group_size` is the number of members of the creating group (every member, in the instance or not), or 1.
  What a filter returns is fixed for the life of the instance: core never asks again, so nothing rescales
  mid-run and a player who joins the group later finds an instance for N full.
  """

  @enforce_keys [:world_id, :kind, :group_size, :capacity]
  defstruct [
    :world_id,
    :instance_id,
    :kind,
    :group_size,
    :capacity,
    difficulty: 0,
    scale: nil,
    forces_level_scaling: false
  ]

  @type scale :: %{health: float(), damage: float()}

  @type t :: %__MODULE__{
          world_id: non_neg_integer(),
          instance_id: non_neg_integer() | nil,
          kind: atom(),
          group_size: pos_integer(),
          capacity: pos_integer(),
          difficulty: 0 | 1,
          scale: scale() | nil,
          forces_level_scaling: boolean()
        }

  @min_scale 0.05
  @max_scale 10.0
  @max_capacity 40

  @doc "The bounds core enforces on a filter's result; a value that is not of the right type is what core had."
  @spec sanitize(t(), t()) :: t()
  def sanitize(%__MODULE__{} = p, %__MODULE__{} = before) do
    %{p | scale: scale(p.scale), forces_level_scaling: p.forces_level_scaling == true}
    |> capacity(before)
  end

  @doc false
  def sanitize(%__MODULE__{} = p), do: sanitize(p, p)

  defp capacity(%{capacity: c} = p, _before) when is_number(c),
    do: %{p | capacity: c |> round() |> max(1) |> min(@max_capacity)}

  defp capacity(p, before), do: %{p | capacity: before.capacity}

  defp scale(%{health: h, damage: d}) when is_number(h) and is_number(d),
    do: %{health: clamp(h), damage: clamp(d)}

  defp scale(_), do: nil

  defp clamp(x), do: x |> max(@min_scale) |> min(@max_scale) |> Kernel.*(1.0)
end
