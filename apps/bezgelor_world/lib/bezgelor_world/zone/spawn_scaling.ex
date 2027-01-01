defmodule BezgelorWorld.Zone.SpawnScaling do
  @moduledoc """
  Hook `creature_spawn_stats` at its call site (`Zone.Creatures`, when a creature is created from a spawn
  definition), and what a creature keeps of it.

  `stats/4` offers the creature to the modules on the hook and returns its maximum health and the damage-dealt
  properties (141 to 143, `Spell.DamageCalculator`) as they come out, plus `scaling`, the multipliers applied.
  The creature keeps `scaling` so a script that sets the creature's health or damage later (an encounter's
  `tuning`: `{:set_max_health, ...}`, `{:set_damage_scale, ...}`) still composes with it (`max_health/2`,
  `damage_scale/2`). With no module on the hook this is one `:persistent_term` read.
  """

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.SpawnStats
  alias BezgelorWorld.CreatureProperties

  @damage_properties [141, 142, 143]

  @doc """
  `{max_health, properties, scaling}` for a creature of `level` whose health core computed as `max_health`.
  `properties` is nil and `scaling` is nil when nothing changed.
  """
  @spec stats(map(), non_neg_integer(), non_neg_integer(), pos_integer()) ::
          {pos_integer(), map() | nil, map() | nil}
  def stats(spawn_def, creature_id, level, max_health) do
    if Hooks.any?(:creature_spawn_stats) do
      %SpawnStats{health_mult: health, damage_mult: damage} =
        Hooks.filter(
          :creature_spawn_stats,
          %SpawnStats{creature_id: creature_id, level: level, instance: spawn_def[:instance]},
          %{}
        )

      if health == 1.0 and damage == 1.0 do
        {max_health, nil, nil}
      else
        {max(round(max_health * health), 1), damage_properties(creature_id, level, damage),
         %{health: health, damage: damage}}
      end
    else
      {max_health, nil, nil}
    end
  end

  defp damage_properties(_creature_id, _level, 1.0), do: nil

  defp damage_properties(creature_id, level, mult) do
    base = CreatureProperties.properties(creature_id, level || 1)
    Map.new(@damage_properties, fn p -> {p, (base[p] || 1.0) * mult} end)
  end

  @doc "A script's maximum health for a creature, times the health scale the creature was spawned with."
  @spec max_health(map(), pos_integer()) :: pos_integer()
  def max_health(%{scaling: %{health: x}}, value), do: max(round(value * x), 1)
  def max_health(_creature, value), do: value

  @doc "A script's damage scale for a creature, times the damage scale the creature was spawned with."
  @spec damage_scale(map(), number()) :: number()
  def damage_scale(%{scaling: %{damage: x}}, scale), do: scale * x
  def damage_scale(_creature, scale), do: scale
end
