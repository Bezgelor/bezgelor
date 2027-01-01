defmodule BezgelorWorld.TransportShips do
  @moduledoc """
  Transport ships: InstancePortal units that carry the player to a place in the open world
  (`apps/bezgelor_data/priv/data/transport_ships.json`).

  The capitals' ship terminals (Creature2 67494 is one) are
  InstancePortal objects whose InstancePortal row is of type 1, so the client offers the click,
  but the row names no map and the unit's activate spells have an Activate effect only: nothing
  in the client data says where the ship goes. Without an entry here the click is refused with
  GenericError InstanceNotFound.

  An entry gives the unit's Creature2 (`creature`) and its destination (`to`): a WorldLocation2
  (`world_location`) or an explicit world, zone, position and yaw. `BezgelorWorld.Instances.portal/1`
  reads it; the player is moved by `BezgelorProtocol.Teleport`.

  The file's `portals` are InstancePortal units the client offers no click for, walked into
  (`BezgelorWorld.Zone.PortalPads`): Morek Throg's Lair In and Out, between the hidden chamber of
  First Strike Mine and the lair under it, both in the open world.

  An entry may carry `faction` (166 Dominion, 167 Exile): only that faction's players can use the unit
  (`allowed?/2`); the click of the other faction does nothing.

  An entry may carry `world_change: true`: the player is moved by the full world change even within the
  world it is in. Thayd's ship to Whitevale (67490) and its way back (46185), both in world 51, carry it
  (designed-values "Transport ships").

  The file's `biome_portals` are the portals of the housing Biome plugs (`BezgelorWorld.Housing.Plugs`
  stands them on the plot), to the place the plug is made after. One rule for all of them: a portal lands
  where the game already sends a player of that faction on the trip to that place, which is the arrival of
  the capital's ship there (`to: {"ship": creature}`), else that of the client's own travel spell, else the
  place its job posting or travel quest names. `to_by_faction` gives a portal both factions share an
  arrival for each. Their use has the portal's level (`Instances.portal/1`), which the ships' has not.

  Designed (docs/design/designed-values.md, "Transport ships"); every entry says how its
  destination was found. Missing file: no entries.
  """

  require Logger

  alias BezgelorProtocol.Teleport

  @file_name "transport_ships.json"

  @type entry :: %{creature: non_neg_integer(), to: map()}

  @doc "The destination entry of the ship, walk-in or biome portal of Creature2 `creature_id`, or nil."
  @spec get(non_neg_integer()) :: entry() | nil
  def get(creature_id),
    do: Map.get(all(), creature_id) || walk_in(creature_id) || biome_portal(creature_id)

  @doc """
  The entry of the housing Biome plug's portal (`biome_portals`) of Creature2 `creature_id`, or nil: its
  destination `to`, or `to_by_faction` (`%{faction_id => destination}`) for one both factions use.
  """
  @spec biome_portal(non_neg_integer()) :: map() | nil
  def biome_portal(creature_id), do: Map.get(tables().biome_portals, creature_id)

  @doc "The biome portals: `%{creature_id => entry}`."
  @spec biome_portals() :: %{non_neg_integer() => map()}
  def biome_portals, do: tables().biome_portals

  @doc "Where `entry` takes a player of `faction_id`, or nil when it leads nowhere for that faction."
  @spec destination_for(map(), term()) :: map() | nil
  def destination_for(%{to_by_faction: by_faction}, faction_id),
    do: Map.get(by_faction, faction_id)

  def destination_for(%{to: to}, _faction_id), do: to

  @doc "The destination entry of the walk-in portal (`portals`) of Creature2 `creature_id`, or nil."
  @spec walk_in(non_neg_integer()) :: entry() | nil
  def walk_in(creature_id), do: Map.get(tables().portals, creature_id)

  @doc "The ships: `%{creature_id => entry}`."
  @spec all() :: %{non_neg_integer() => entry()}
  def all, do: tables().ships

  defp tables do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        tables = load()
        :persistent_term.put({__MODULE__, :all}, tables)
        tables

      tables ->
        tables
    end
  end

  @doc false
  def parse(%{"ships" => list}) when is_list(list) do
    for %{"creature" => creature} = e <- list,
        is_integer(creature),
        to = destination(e["to"]),
        to != nil,
        into: %{},
        do:
          {creature,
           %{creature: creature, to: with_world_change(to, e["world_change"])}
           |> with_faction(e["faction"])
           |> with_trigger_radius(e["trigger_radius"])
           |> with_wide_trigger_radius(e["wide_trigger_radius"])
           |> with_triggers(e["triggers"])}
  end

  def parse(_), do: %{}

  # `world_change: true`: the move takes the full world change (ServerChangeWorld, world entry) even where the
  # landing is in the world the player is in, instead of the in-world relocate (`Teleport.in_world?/2`).
  defp with_world_change(to, true), do: Map.put(to, :world_change, true)
  defp with_world_change(to, _), do: to

  # An optional `faction` (166 Dominion, 167 Exile) limits the ship to that faction's players: the derived
  # returns of the one-way ships (tools/transport_returns/generate.py) carry the faction that made the trip.
  defp with_faction(entry, faction) when is_integer(faction),
    do: Map.put(entry, :faction, faction)

  defp with_faction(entry, _), do: entry

  # An optional `trigger_radius` (metres) on a walk-in portal: the size of the trigger round its centre, where the
  # portal drawn is wider than half its unit's hit radius (`BezgelorWorld.Zone.PortalPads.radius_of/1`).
  defp with_trigger_radius(entry, r) when is_number(r) and r > 0,
    do: Map.put(entry, :trigger_radius, r / 1)

  defp with_trigger_radius(entry, _), do: entry

  # An optional `wide_trigger_radius` (metres): a designed trigger taken instead of `trigger_radius`:
  # Morek Throg's Lair Out (17855, report 1809), where players walked through 2.6-3.6 m from the centre (`PortalPads.radius_of/1`).
  defp with_wide_trigger_radius(entry, r) when is_number(r) and r > 0,
    do: Map.put(entry, :wide_trigger_radius, r / 1)

  defp with_wide_trigger_radius(entry, _), do: entry

  # Optional further `triggers` (`position`, `radius`): places away from the unit where players walk into the portal
  # (`PortalPads.triggers_of/1`).
  defp with_triggers(entry, list) when is_list(list) do
    triggers =
      for %{"position" => [x, y, z], "radius" => r} <- list,
          is_number(r) and r > 0,
          do: %{position: {x / 1, y / 1, z / 1}, radius: r / 1}

    if triggers == [], do: entry, else: Map.put(entry, :triggers, triggers)
  end

  defp with_triggers(entry, _), do: entry

  @doc false
  def parse_biome_portals(list, ships) when is_list(list) do
    for %{"creature" => creature} = e <- list,
        is_integer(creature),
        place = biome_place(e, ships),
        place != nil,
        into: %{},
        do: {creature, with_faction(Map.put(place, :creature, creature), e["faction"])}
  end

  def parse_biome_portals(_list, _ships), do: %{}

  defp biome_place(%{"to_by_faction" => %{} = by_faction}, ships) do
    places =
      for {id, to} <- by_faction,
          place = ship_or_place(to, ships),
          into: %{},
          do: {String.to_integer(id), place}

    if map_size(places) == map_size(by_faction), do: %{to_by_faction: places}
  end

  defp biome_place(%{"to" => to}, ships),
    do: with(%{} = place <- ship_or_place(to, ships), do: %{to: place})

  defp biome_place(_entry, _ships), do: nil

  # A ship's arrival, or a place of its own. (The trip from the home changes worlds: the ship's
  # `world_change` says nothing here.)
  defp ship_or_place(%{"ship" => ship}, ships) do
    with %{to: to} <- Map.get(ships, ship), do: Map.delete(to, :world_change)
  end

  defp ship_or_place(to, _ships), do: destination(to)

  @doc "True when a player of `faction_id` may use `entry` (an entry without a faction is for everyone)."
  @spec allowed?(map(), term()) :: boolean()
  def allowed?(%{faction: faction}, faction_id), do: faction == faction_id
  def allowed?(_entry, _faction_id), do: true

  defp destination(%{"world_location" => id}) when is_integer(id) do
    case Teleport.world_location(id) do
      {:ok, location} -> location
      :error -> nil
    end
  end

  defp destination(%{"world_id" => world, "position" => [x, y, z]} = to) do
    %{
      world_id: world,
      zone_id: to["zone_id"] || 0,
      position: {x / 1, y / 1, z / 1},
      rotation: {(to["yaw"] || 0) * :math.pi() / 180, 0.0, 0.0}
    }
  end

  defp destination(_), do: nil

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      ships = parse(json)

      %{
        ships: ships,
        portals: parse(%{"ships" => json["portals"] || []}),
        biome_portals: parse_biome_portals(json["biome_portals"] || [], ships)
      }
    else
      error ->
        Logger.warning("[Portal] No transport ships (#{path}): #{inspect(error)}")
        %{ships: %{}, portals: %{}, biome_portals: %{}}
    end
  end
end
