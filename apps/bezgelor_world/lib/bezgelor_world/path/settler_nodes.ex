defmodule BezgelorWorld.Path.SettlerNodes do
  @moduledoc """
  The resource nodes of Settlers, the rules (pure): who may take one, how much it gives, and where the world has enough
  nodes of its own.

  A node is told by its creature (`BezgelorData.Paths.settler_node/1`: its item and its grade), so the captured ones of the
  world and those placed round a hub's depots (`Path.Settler.node_places/4`) go the same way.

    * **Who:** the unit's own condition, Creature2 `prerequisiteIdAnimState`, which the client reads before it offers the
      node: the Settler path and a level, by zone (`may_gather?/2`).
    * **How much:** a hub names up to three resources, and its improvements cost about ten of the first, five of the second
      and two of the third. The node of a hub's first resource gives the most (`yield/2`). The captured node of an uncommon
      or rare creature is the second or third by that; a common one is what its item is to the nearest depot
      (`hub_slot/4`), since all captured nodes of Farside are of the common creature, whatever their item is there.
    * **Where enough stand:** `full_sets/2`.

  The ranges are read from recordings of the live game, as far as one shows the zone and the resource; the numbers and what
  is our choice are in docs/design/designed-values.md, "Settler resource nodes".
  """

  alias BezgelorData.{SettlerPlaces, Store}
  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.Path.Settler
  alias BezgelorWorld.Spell.Prerequisite

  # How many a node gives, by the zone of the hub's episode and the resource's place among the hub's three (0..2).
  @farside 936
  @galeras 29
  # Northern Wilds, Crimson Isle, Levian Bay and Everstar Grove.
  @starting_zones [35, 622, 1_304, 1_414]
  @yields Map.merge(
            %{
              @farside => %{0 => 3..7, 1 => 2..4, 2 => 1..3},
              @galeras => %{0 => 2..5, 1 => 1..3}
            },
            Map.new(@starting_zones, &{&1, %{0 => 1..2}})
          )

  # So many captured nodes of a resource for each depot of a zone make a full set (our number).
  @full_set 5

  @typedoc "A hub and the place of a resource among its three."
  @type hub_slot :: {hub_id :: pos_integer(), slot :: 0..2}

  @typedoc "Where a node stands."
  @type position :: {number(), number(), number()}

  @doc "May the player (`info`, a zone's player) take the node `creature_id`?"
  @spec may_gather?(non_neg_integer(), map()) :: boolean()
  def may_gather?(creature_id, %{path: %{active: path}, character: character}) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        Prerequisite.met?(Map.get(creature, :prerequisiteIdAnimState, 0), %{
          path: path,
          level: Map.get(character, :level, 1)
        })

      _ ->
        false
    end
  end

  @doc """
  The hub of the nearest depot of world `world_id` that uses `item`, with the place of the item among its resources. A `grade`
  of 2 or 3 is that place itself. nil when no depot of the world uses the item.
  """
  @spec hub_slot(non_neg_integer(), position(), pos_integer(), 1..3) :: hub_slot() | nil
  def hub_slot(world_id, position, item, grade) do
    with %{hub: hub, slots: %{^item => slot}} <- nearest_depot(world_id, position, item),
         do: {hub, if(grade > 1, do: grade - 1, else: slot)}
  end

  @doc "How many a node of resource `slot` of hub `hub_id` gives, or nil where no recording shows it."
  @spec yield(pos_integer(), 0..2) :: Range.t() | nil
  def yield(hub_id, slot) do
    Enum.find_value(PathData.hub_missions(hub_id), fn mission ->
      with %{worldZoneId: zone} <- PathData.episode(mission.pathEpisodeId),
           do: get_in(@yields, [zone, slot])
    end)
  end

  @doc "How many a node gives this time: one of its `yield/2`, each as likely as the others, else `Settler.resource_count/1`."
  @spec count(hub_slot() | nil) :: pos_integer()
  def count({hub_id, slot}) do
    case yield(hub_id, slot) do
      nil -> Settler.resource_count()
      range -> Enum.random(range)
    end
  end

  def count(nil), do: Settler.resource_count()

  @doc """
  The resources a zone has enough of on its own: `{WorldZone id of the hub, item}` of every one with #{@full_set} nodes or more
  for each depot of that zone's hubs that uses it. `nodes` are the captured nodes of world `world_id`, `{item, position}`; each
  counts for the nearest depot that uses its item. The hubs of both factions in one zone count together: a node is for either.
  """
  @spec full_sets(non_neg_integer(), [{pos_integer(), position()}]) ::
          MapSet.t({pos_integer(), pos_integer()})
  def full_sets(world_id, nodes) do
    found =
      Enum.frequencies_by(nodes, fn {item, position} ->
        with %{zone: zone} <- nearest_depot(world_id, position, item), do: {zone, item}
      end)

    for {{zone, item} = key, count} <- found,
        depots = Enum.count(depots(world_id), &(&1.zone == zone and is_map_key(&1.slots, item))),
        count >= @full_set * depots,
        into: MapSet.new(),
        do: key
  end

  defp nearest_depot(world_id, {x, _, z}, item) do
    world_id
    |> depots()
    |> Enum.filter(&is_map_key(&1.slots, item))
    |> Enum.min_by(
      fn %{at: {dx, _, dz}} -> (dx - x) * (dx - x) + (dz - z) * (dz - z) end,
      fn -> nil end
    )
  end

  # The depots of a world's hubs: where each stands, its hub, the hub's zone and the place of each of its items.
  defp depots(world_id) do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        depots = all_depots()
        # (not before the tables are loaded)
        if depots != %{}, do: :persistent_term.put(__MODULE__, depots)
        Map.get(depots, world_id, [])

      depots ->
        Map.get(depots, world_id, [])
    end
  end

  defp all_depots do
    rows =
      for {creature_id, stands} <- SettlerPlaces.depots(),
          hub_id <-
            creature_id
            |> PathData.improvement_groups_for_depot()
            |> Enum.map(& &1.pathSettlerHubId)
            |> Enum.uniq(),
          %{} = hub <- [PathData.row(:settler_hub, hub_id)],
          world_id when is_integer(world_id) <- [world_of(hub_id)],
          {at, _places} <- stands do
        slots = hub |> Settler.resource_items() |> Enum.with_index() |> Map.new()
        {world_id, %{at: at, hub: hub_id, zone: hub.worldZoneId, slots: slots}}
      end

    Enum.group_by(rows, &elem(&1, 0), &elem(&1, 1))
  end

  defp world_of(hub_id) do
    Enum.find_value(PathData.hub_missions(hub_id), fn mission ->
      with %{worldId: world_id} <- PathData.episode(mission.pathEpisodeId), do: world_id
    end)
  end
end
