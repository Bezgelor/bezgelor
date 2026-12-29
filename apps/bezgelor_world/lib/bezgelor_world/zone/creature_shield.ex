defmodule BezgelorWorld.Zone.CreatureShield do
  @moduledoc """
  A creature's shield, as pure functions on its zone state (`Zone.Creatures`).

  The maximum is the creature's ShieldCapacityMax (property 41, `BezgelorWorld.CreatureProperties`): the level's
  row x archetype x difficulty x tier, or the creature's own Creature2OverrideProperties value. Most archetypes
  multiply it by 0, so most creatures have no shield. The Shield stat (20) of the retail spawn captures is this
  value, see docs/research/2026-12-22-creature-shields.md.

  The rest follows the player's shield (`Zone.PlayerResources`), with the creature's own values of the same
  properties, from the last CreatureLevel row: ShieldMitigationMax (175) 0.5 of a hit and of its Multi-Hit goes to the shield, and
  ShieldRebootTime (178) 10 s after the last hit ShieldRegenPct (176) 0.05 of the maximum comes back every
  ShieldTickTime (177) 500 ms.

  State keys: `:max_shield`, set at the spawn of a creature that has a shield; `:shield`, what is left (absent: full);
  `:shield_hit_at`, the last hit. An aura that changes ShieldCapacityMax does not change a creature's maximum.
  """

  alias BezgelorWorld.CreatureProperties

  @shield_capacity_max 41
  @shield_regen_pct 176
  @shield_tick_time 177
  @shield_reboot_time 178

  # EntityTypes with a shield: NonPlayer and the turret, the two the captures hold a Shield stat for.
  # A node, a door or a mailbox has none.
  @shielded_types [nil, 0, 13]

  @doc "The state of a creature just spawned, with its `:max_shield` when it has a shield."
  @spec spawned(map()) :: map()
  def spawned(%{entity: entity, spawn_def: spawn_def} = c) do
    with true <- spawn_def[:entity_type] in @shielded_types,
         max when max >= 1 <-
           CreatureProperties.property(entity.creature_id, entity.level, @shield_capacity_max) do
      Map.put(c, :max_shield, trunc(max))
    else
      _ -> c
    end
  end

  @doc "The shield left and its maximum; `{0, 0}` for a creature without one."
  @spec values(map()) :: {non_neg_integer(), non_neg_integer()}
  def values(%{max_shield: max} = c), do: {Map.get(c, :shield, max), max}
  def values(_c), do: {0, 0}

  @doc "The shield after a hit took `amount` of it at `now`."
  @spec consume(map(), non_neg_integer(), integer()) :: map()
  def consume(%{max_shield: _} = c, amount, now) do
    {shield, _max} = values(c)
    c |> Map.put(:shield, max(shield - amount, 0)) |> Map.put(:shield_hit_at, now)
  end

  def consume(c, _amount, _now), do: c

  @doc "A hit landed at `now`: the reboot time counts from it, also when the shield took no part of it."
  @spec damaged(map(), integer()) :: map()
  def damaged(%{shield: _} = c, now), do: Map.put(c, :shield_hit_at, now)
  def damaged(c, _now), do: c

  @doc "The shield after `amount` was restored to it."
  @spec heal(map(), non_neg_integer()) :: map()
  def heal(%{shield: shield, max_shield: max} = c, amount) do
    if shield + amount >= max, do: reset(c), else: %{c | shield: shield + amount}
  end

  def heal(c, _amount), do: c

  @doc "Regeneration over `ms` at `now`, once the reboot time has passed since the last hit."
  @spec regen(map(), integer(), non_neg_integer()) :: map()
  def regen(%{shield: _, shield_hit_at: hit_at, max_shield: max} = c, now, ms) do
    if now - hit_at >= property(c, @shield_reboot_time) do
      tick = max(property(c, @shield_tick_time), 1.0)
      heal(c, ceil(max * property(c, @shield_regen_pct) * ms / tick))
    else
      c
    end
  end

  def regen(c, _now, _ms), do: c

  @doc "Full again (it respawned or came home)."
  @spec reset(map()) :: map()
  def reset(c), do: Map.drop(c, [:shield, :shield_hit_at])

  @doc "Has it lost some of its shield?"
  @spec down?(map()) :: boolean()
  def down?(c), do: is_map_key(c, :shield)

  defp property(%{entity: entity}, id),
    do: CreatureProperties.property(entity.creature_id, entity.level, id)
end
