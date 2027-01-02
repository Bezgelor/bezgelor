defmodule BezgelorWorld.CreatureManager do
  @moduledoc """
  Creature API for code outside a zone instance.

  Creatures are owned by their zone instance (`BezgelorWorld.Zone.Instance`,
  state in `BezgelorWorld.Zone.Creatures`); this module finds that instance and
  asks it. A world id means the world's open-world instance (1); instanced
  worlds' instances are given as `{world_id, instance_id}`. Lookups by guid
  alone ask every running instance.

  Never call this from inside a zone instance: the instance would be calling
  itself.
  """

  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # A bare world id: the open world's instance.
  @instance_id 1

  @typep destination :: non_neg_integer() | {non_neg_integer(), non_neg_integer()} | pid()

  @doc "The zone instance that owns a world's (or a zone instance's) creatures."
  @spec zone(destination()) :: {non_neg_integer(), non_neg_integer()} | pid()
  def zone(pid) when is_pid(pid), do: pid
  def zone({_world_id, _instance_id} = zone), do: zone
  def zone(world_id), do: {world_id, @instance_id}

  @doc "Spawn a creature from a CreatureTemplate at a position in a world."
  @spec spawn_creature(non_neg_integer(), {float(), float(), float()}, non_neg_integer()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def spawn_creature(template_id, position, world_id) do
    Instance.spawn_creature(zone(world_id), template_id, position)
  end

  @doc """
  Live creatures in a world within range of a position, as a player's view needs them
  (`Zone.Creatures.view_state/1`: without their patrols' waypoint lists). With
  `include_dead: true`, corpses too (player views keep them until respawn).
  """
  @spec get_creatures_in_range(destination(), {float(), float(), float()}, float(), keyword()) ::
          [map()]
  def get_creatures_in_range(world_id, position, range, opts \\ []) do
    Instance.creatures_in_view(
      zone(world_id),
      position,
      range,
      Keyword.get(opts, :include_dead, false)
    )
  end

  @doc """
  What changes in a player's view at `position` in a world (or zone instance), given the guids the player has
  (`known`) and those kept from them (`hidden`): `Zone.Creatures.view_diff/7`.
  The viewer's guid selects their private units and keeps their current vehicle in view.
  Without a guid, only public units enter view. With a `limit`, no more than that many enter, the nearest ones.
  """
  @spec view_diff(
          non_neg_integer() | {non_neg_integer(), non_neg_integer()},
          {float(), float(), float()},
          float(),
          float(),
          MapSet.t(),
          MapSet.t(),
          non_neg_integer() | nil,
          pos_integer() | nil
        ) :: {[{non_neg_integer(), map()}], [non_neg_integer()]}
  def view_diff(
        world_id,
        position,
        view_range,
        forget_range,
        known,
        hidden,
        viewer \\ nil,
        limit \\ nil
      ),
      do:
        Instance.view_diff(
          zone(world_id),
          position,
          view_range,
          forget_range,
          known,
          hidden,
          viewer,
          limit
        )

  @doc """
  The units a player does not see in a world (or zone instance): those their quest state does
  not show (`BezgelorWorld.Zone.VisibilityGates`) and those they used up.
  """
  @spec hidden_units(destination(), non_neg_integer()) :: MapSet.t()
  def hidden_units(world_id, player_guid), do: Instance.hidden_units(zone(world_id), player_guid)

  @doc "The player's client has been sent these units (`Zone.Instance.units_shown/3`)."
  @spec units_shown(destination(), non_neg_integer(), [non_neg_integer()]) :: :ok
  def units_shown(world_id, player_guid, guids), do: Instance.units_shown(zone(world_id), player_guid, guids)

  @doc "A unit of any zone as a handler reads it (`Zone.Instance.get_unit/2`), or nil."
  @spec get_unit(non_neg_integer()) :: map() | nil
  def get_unit(guid) do
    Enum.find_value(zones(), fn zone -> Instance.get_unit(zone, guid) end)
  end

  @doc "A creature by guid, from whichever zone instance has it, or nil."
  @spec get_creature(non_neg_integer()) :: map() | nil
  def get_creature(guid) do
    Enum.find_value(zones(), fn zone -> Instance.get_creature(zone, guid) end)
  end

  @doc "Damage a creature in a world (threat, combat, death)."
  @spec damage_creature(non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {:ok, :damaged | :killed, map()} | {:error, term()}
  def damage_creature(world_id, creature_guid, attacker_guid, damage) do
    Instance.damage_creature(zone(world_id), creature_guid, attacker_guid, damage)
  end

  @doc "Put a creature in a world in combat with a target."
  @spec creature_enter_combat(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: :ok
  def creature_enter_combat(world_id, creature_guid, target_guid) do
    Instance.creature_enter_combat(zone(world_id), creature_guid, target_guid)
  end

  @doc "Is the creature alive and targetable (any zone)?"
  @spec creature_targetable?(non_neg_integer()) :: boolean()
  def creature_targetable?(guid) do
    case get_unit(guid) do
      %{ai: ai} -> BezgelorCore.AI.targetable?(ai)
      nil -> false
    end
  end

  defp zones do
    for {zone_id, instance_id, _pid} <- InstanceSupervisor.list_instances(),
        do: {zone_id, instance_id}
  end
end
