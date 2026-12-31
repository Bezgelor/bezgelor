defmodule BezgelorWorld.BindPoint do
  @moduledoc """
  Bind points: the Transmat Terminals a player can bind their recall point to,
  and where each one is.

  ## Where the data comes from

  BindPoint.tbl (62 rows) holds only a faction restriction and a name per
  bind point (`bindPointFactionEnum`: 0 anyone, 1 Exile, 2 Dominion;
  `localizedTextId`). A bind point's place comes from the world: a creature
  whose Creature2 has `bindPointId` set, spawned as an entity of type BindPoint
  (19) in NexusForever's world database. The 44 spawns we have cover 42 bind
  points; the others (mostly dungeon and event terminals) have no known place
  and can't be bound to or recalled to.

  ## Rules

    * Binding needs the terminal within reach (`BezgelorWorld.Interaction`)
      and the player's faction to fit the bind point's.
    * The character stores only the bind point's id (`characters.bind_point_id`;
      ServerPlayerCreate carries it, ServerBindPoint updates it in play).
    * Recall arrives at the terminal's arrival spot (`arrival/1`): the
      WorldLocation2 row beside it when there is one, else next to the
      terminal, raised onto its platform.

  Pure lookups over client data; the effects are `BezgelorWorld.Recall`.
  """

  alias BezgelorData.Store

  # EntityType.BindPoint
  @entity_type 19
  # Exile / Dominion faction ids (Faction2) and BindPoint.bindPointFactionEnum
  @exile 167
  @dominion 166
  # How far in front of the terminal a recall arrives when no arrival spot lies
  # beside it (the terminal is a collidable model; standing in it would trap the
  # player). Designed.
  @arrival_distance 3.0
  # A terminal's spawn position is the foot of its model, about 1 m below the top
  # of the platform it stands on: the arrival spots beside 30 of the 44 terminals
  # are 0.77 to 1.44 m (median 1.0) above it. Without a spot the player is put this
  # far above the terminal's origin and drops the rest (docs/research/
  # 2026-10-14-teleport-arrival-and-welcome.md). Designed.
  @platform_lift 1.5
  # Above a height-only spot (a row on the terminal itself), as a margin. Designed.
  @spot_margin 0.5
  # The arrival spot: a WorldLocation2 row of the terminal's world, of radius at
  # most 3, 1.5 to 7 m from the terminal across the ground and 0.5 to 2 m above its
  # origin; the one nearest 4 m. A row of that height closer than 1.5 m (on the
  # terminal itself) gives only the height. Derived from the rows.
  @spot_min 1.5
  @spot_max 7.0
  @spot_distance 4.0
  @spot_max_radius 3.0
  @spot_min_dy 0.5
  @spot_max_dy 2.0
  # A row close by may stand a little higher: Touchdown Site Bravo's (23043) is 3.9 m from its terminal, 2.4 m over it.
  @spot_close 5.0
  @spot_close_dy 2.5

  @type t :: %{
          id: pos_integer(),
          creature_id: pos_integer(),
          world_id: pos_integer(),
          zone_id: non_neg_integer(),
          position: {float(), float(), float()},
          yaw: float(),
          name: String.t(),
          faction: 0..2,
          spot: spot()
        }

  @typedoc "The arrival spot: a WorldLocation2 row beside the terminal, or only the height of one on it."
  @type spot ::
          nil
          | %{
              kind: :location,
              id: pos_integer(),
              position: {float(), float(), float()},
              rotation: {float(), float(), float()} | nil,
              zone_id: non_neg_integer()
            }
          | %{kind: :height, id: pos_integer(), y: float()}

  @doc "EntityType.BindPoint."
  def entity_type, do: @entity_type

  @doc "All bind points that have a known place, by id."
  @spec all() :: %{pos_integer() => t()}
  def all do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        index = build()
        :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  @doc "A bind point by BindPoint.tbl id, or nil when it has no known place."
  @spec get(non_neg_integer()) :: t() | nil
  def get(id), do: Map.get(all(), id)

  @doc "The BindPoint.tbl id of a creature (Creature2.bindPointId), or nil."
  @spec for_creature(non_neg_integer() | nil) :: pos_integer() | nil
  def for_creature(creature_id) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{bindPointId: id}} when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  def for_creature(_), do: nil

  @doc "Can a player of this faction (Faction2 id) bind to the bind point?"
  @spec faction_allowed?(t(), non_neg_integer()) :: boolean()
  def faction_allowed?(%{faction: 0}, _faction_id), do: true
  def faction_allowed?(%{faction: 1}, faction_id), do: faction_id == @exile
  def faction_allowed?(%{faction: 2}, faction_id), do: faction_id == @dominion
  def faction_allowed?(_bind_point, _faction_id), do: false

  @doc """
  Where a recall to the bind point arrives, as a `BezgelorProtocol.Teleport`
  location (`%{world_id, zone_id, position, rotation}`). Used by Recall,
  `/c teleport transmat`, `/c stuck`, the Holo-Crypt at a terminal and the housing
  exit.

  The terminal's own position is the foot of its model, about a metre below the
  platform it stands on, and the client does not lift a teleported player out
  of the ground: arriving there left the player half inside the platform. So:

    * with an arrival spot beside the terminal (`spot/3`): that WorldLocation2
      row's position and facing (the terminal's facing when the row has none);
    * with only the height of a row on the terminal itself: `@arrival_distance`
      in front of the terminal, `@spot_margin` above that height;
    * with neither: `@arrival_distance` in front of the terminal, `@platform_lift`
      above its origin.
  """
  @spec arrival(t()) :: map()
  def arrival(%{position: {x, y, z}, yaw: yaw} = bind_point) do
    base = %{world_id: bind_point.world_id, zone_id: bind_point.zone_id, rotation: {yaw, 0.0, 0.0}}
    # WildStar's yaw 0 faces +Z... the exact axis is unverified; the player is
    # at most `@arrival_distance` from the terminal either way.
    fx = x + :math.sin(yaw) * @arrival_distance
    fz = z + :math.cos(yaw) * @arrival_distance

    case Map.get(bind_point, :spot) do
      %{kind: :location, position: position, rotation: rotation, zone_id: zone_id} ->
        base
        |> Map.put(:position, position)
        |> Map.put(:rotation, rotation || base.rotation)
        |> Map.put(:zone_id, if(zone_id > 0, do: zone_id, else: base.zone_id))

      %{kind: :height, y: spot_y} ->
        Map.put(base, :position, {fx, spot_y + @spot_margin, fz})

      _ ->
        Map.put(base, :position, {fx, y + @platform_lift, fz})
    end
  end

  @doc """
  The arrival spot beside a terminal at `position` in `world_id`, from the
  WorldLocation2 rows (`rows`, default the world's), or nil. The rows name no bind
  point; 34 of the 48 located terminals have one (5 more only one on the
  terminal itself), 0.77 to 2.4 m above the
  terminal, most about 4 m from it (WorldLocation2 1731 beside Skywatch's).
  """
  @spec spot(non_neg_integer(), {number(), number(), number()}, [map()] | nil) :: spot()
  def spot(world_id, {x, y, z}, rows \\ nil) do
    rows = rows || Store.get_world_locations_for_world(world_id)

    near =
      for wl <- rows,
          wl.worldId == world_id,
          (wl.radius || 0) <= @spot_max_radius,
          dy = wl.position1 - y,
          dy >= @spot_min_dy,
          d = :math.sqrt(:math.pow(wl.position0 - x, 2) + :math.pow(wl.position2 - z, 2)),
          d <= @spot_max,
          dy <= if(d <= @spot_close, do: @spot_close_dy, else: @spot_max_dy),
          do: {d, wl}

    case Enum.filter(near, fn {d, _} -> d >= @spot_min end) do
      [_ | _] = beside ->
        {_, wl} = Enum.min_by(beside, fn {d, wl} -> {abs(d - @spot_distance), wl.id} end)

        %{
          kind: :location,
          id: wl.id,
          position: {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1},
          rotation: facing(wl),
          zone_id: wl.worldZoneId || 0
        }

      [] when near == [] ->
        nil

      [] ->
        {_, wl} = Enum.min_by(near, fn {d, wl} -> {d, wl.id} end)
        %{kind: :height, id: wl.id, y: wl.position1 / 1}
    end
  end

  # A row without a facing (the identity quaternion) faces nowhere in particular.
  defp facing(%{facing0: a, facing1: b, facing2: c, facing3: d}) do
    if a == 0 and b == 0 and c == 0 and d == 1,
      do: nil,
      else: BezgelorProtocol.Teleport.to_euler({a, b, c, d})
  end

  @doc """
  Find terminals by `name` among `terminals`, case-insensitively: an exact name
  first, then a name prefix, then a substring. Within the first tier that has
  any match, terminals the faction may use are preferred.

  Returns `{:ok, bind_point}` for one match, `{:several, bind_points}` (by id)
  when more than one remains, or `:none`.
  """
  @spec match_by_name([t()], String.t(), non_neg_integer() | nil) ::
          {:ok, t()} | {:several, [t()]} | :none
  def match_by_name(terminals, name, faction_id) do
    target = name |> Kernel.to_string() |> String.trim() |> String.downcase()
    terminals = Enum.filter(terminals, &is_binary(&1.name))

    tiers = [
      fn terminal -> String.downcase(terminal.name) == target end,
      fn terminal -> String.starts_with?(String.downcase(terminal.name), target) end,
      fn terminal -> String.contains?(String.downcase(terminal.name), target) end
    ]

    Enum.find_value(tiers, :none, fn tier ->
      case terminals |> Enum.filter(tier) |> prefer_faction(faction_id) do
        [] -> nil
        [terminal] -> {:ok, terminal}
        terminals -> {:several, Enum.sort_by(terminals, & &1.id)}
      end
    end)
  end

  @doc "Find a terminal by name among all located bind points (`match_by_name/3`)."
  @spec find_by_name(String.t(), non_neg_integer() | nil) ::
          {:ok, t()} | {:several, [t()]} | :none
  def find_by_name(name, faction_id), do: match_by_name(Map.values(all()), name, faction_id)

  defp prefer_faction(terminals, faction_id) do
    case Enum.filter(terminals, &faction_allowed?(&1, faction_id)) do
      [] -> terminals
      allowed -> allowed
    end
  end

  @doc "The bind point's name (BindPoint.localizedTextId), or `\"Transmat Terminal\"`."
  @spec name(non_neg_integer()) :: String.t()
  def name(id) do
    with {:ok, %{localizedTextId: text_id}} when text_id > 0 <- Store.get_bind_point(id),
         {:ok, text} <- BezgelorData.get_text(text_id) do
      text
    else
      _ -> "Transmat Terminal"
    end
  end

  @doc "Every BindPoint.tbl row with whether its place is known: for the portal."
  @spec rows() :: [map()]
  def rows do
    index = all()

    Store.list(:bind_points)
    |> Enum.sort_by(& &1.id)
    |> Enum.map(fn row ->
      id = row.id

      case Map.get(index, id) do
        nil ->
          %{id: id, name: name(id), faction: row.bindPointFactionEnum, located?: false}

        bind_point ->
          Map.put(bind_point, :located?, true)
      end
    end)
  end

  defp build do
    located = located()

    rows =
      located
      |> Map.values()
      |> Enum.map(& &1.world_id)
      |> Enum.uniq()
      |> Map.new(&{&1, Store.get_world_locations_for_world(&1)})

    Map.new(located, fn {id, bp} ->
      {id, Map.put(bp, :spot, spot(bp.world_id, bp.position, Map.fetch!(rows, bp.world_id)))}
    end)
  end

  defp located do
    for zone <- Store.get_all_spawn_zones(),
        spawn <- Map.get(zone, :object_spawns, []),
        Map.get(spawn, :entity_type) == @entity_type,
        id = for_creature(spawn.creature_id),
        id != nil,
        into: %{} do
      [x, y, z] = spawn.position
      yaw = spawn |> Map.get(:rotation, [0.0]) |> List.first() |> Kernel.||(0.0)

      {id,
       %{
         id: id,
         creature_id: spawn.creature_id,
         world_id: zone.world_id,
         zone_id: Map.get(spawn, :area_id) || nearest_zone(zone, x, z),
         position: {x / 1, y / 1, z / 1},
         yaw: yaw / 1,
         name: name(id),
         faction: faction_enum(id)
       }}
    end
  end

  # Object spawns don't keep their NexusForever Area (the WorldZone id), so a
  # bind point takes the Area of the closest creature spawn of its world.
  defp nearest_zone(zone, x, z) do
    zone
    |> Map.get(:creature_spawns, [])
    |> Enum.min_by(
      fn %{position: [sx, _sy, sz]} -> (sx - x) * (sx - x) + (sz - z) * (sz - z) end,
      fn -> nil end
    )
    |> case do
      %{area_id: area} when is_integer(area) -> area
      _ -> 0
    end
  end

  defp faction_enum(id) do
    case Store.get_bind_point(id) do
      {:ok, %{bindPointFactionEnum: enum}} when enum in 0..2 -> enum
      _ -> 0
    end
  end
end
