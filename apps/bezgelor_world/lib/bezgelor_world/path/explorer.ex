defmodule BezgelorWorld.Path.Explorer do
  @moduledoc """
  Explorer missions (and the Settler's Scout caches, which share them), the
  rules (pure). NexusForever has none of it.

  From the client: a Vista / Surveillance / Area / Scout mission's places are
  the PathExplorerNode rows of its PathExplorerArea (objectId), each a
  WorldLocation2 with a radius; the objective bit is the node's index (the
  client's GetNumNeeded is the node count). The client reports a reached node
  with ClientPathExplorerProgressReport (mission, node index) when the player
  presses the path action there ("Place"), which it offers within a quarter of
  the place's radius (`0x14056fbe0`, for areas, vistas and caches alike; the
  Settler's action `0x1405700f0` does the same). A scavenger hunt (PathExplorerScavengerHunt) is a list of
  clues (PathExplorerScavengerClue: CreatureDrop 0, ActivateCreature 1, Dig 2,
  with a creature / target group or a minimap place and an active radius);
  bit = clue index. A power map (PathExplorerPowerMap, the TRACKING missions) is
  `BezgelorWorld.Path.Tracking`. A door (PathExplorerDoor) is an entrance creature
  to activate, the zone inside (worldZoneIdInsideMicro) and, for some, targets there. A door without
  targets is done once the Explorer is in that zone (1304 some steps later, `door_walk/1`): in a retail recording of "Dark Mysteries" (1304,
  youtu.be/kHUNJJkbwxg, 1:43 to 1:50) the use of the entrance does not complete it, the room does. Every
  destination the server has for such a door's entrance lies in its inside zone (`door_inside?/2`).

  Designed (docs/design/designed-values.md, "Paths"):

    * a node counts on the client's report, when the player is within the
      place's radius plus #{10} units (horizontal; #{25} vertical);
    * a node with no proven way near enough for the client to offer the press
      counts when the player comes that near (`on_arrival?/1`), so no mission is
      left without an end;
    * Cartography (ExploreZone 16): the mission is the zone map its objectId
      names (`map_zone/1`; the client's tracker shows the revealed share of that
      MapZone); the server completes it when the player has revealed the whole
      map; a map with nothing to reveal (Halon Ring) by entering a subzone of
      the episode's zone (`explored_by_entering?/2`);
    * a scavenger hunt starts when its start creature is activated and stays
      started (`Missions.hunt_started?/1`, saved with the mission); an
      ActivateCreature clue is solved by activating one of its units, a
      CreatureDrop clue by killing one, a Dig clue by searching inside its
      place's circle, where the client offers the search (`at_dig?/2`);
    * a door with targets completes when one of them is activated or killed, or its surface entrance is
      activated; one without completes in its inside zone, and at its entrance only when the server has
      nowhere to take the player from there (`door_by_entrance?/2`: a floor that opens in place).
  """

  import Bitwise

  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store

  @area 3
  @door 12
  @hunt 13
  @vista 15
  @explore_zone 16
  @power_map 18
  @scout 27

  @slack 10.0
  @vertical 25.0

  # The client offers the press within this share of a place's radius (its constant at 0xC4B1E8 is 1 - share).
  @press_share 0.25
  # A press must be within this many units at least, or the spot is too small to find and stand on. Five more places
  # have less: the vistas 15807, 15808 and 20055 (0.75) and the scout places 29484 (0.9) and 43014 (0.25).
  @smallest_press 1.0

  # WorldLocation2 ids of the places no way is proven to, as `tools/placement_check/explorer_places.py` prints them
  # (the client's own ground, props and buildings, with double jumps). Whoever builds the way to one takes it out.
  @no_way ~w(
    8912 9050 9051 18270 22306 22555 23066 23414 23416 25718 25719 25720 26901 26902 27620 27625 27627 27768 28883
    31330 31520 31989 31990 31996 32555 32868 34299 37642 37643 37817 39954 42105 43011 43668 44570 45728 48829 49098
  ) |> MapSet.new(&String.to_integer/1)

  # Three the tool finds a way to that may not hold: the second vista of the Northern Wilds (36), whose rocks players
  # fall through as at the first (8912), a moving dock of Whitevale (883) and a place of Halon Ring (3322).
  @doubtful MapSet.new([9286, 18_267, 31_336])

  def node_types, do: [@area, @vista, @scout]
  def hunt_type, do: @hunt
  def explore_zone_type, do: @explore_zone
  def power_map_type, do: @power_map
  def door_type, do: @door

  @doc """
  The nodes of a node mission, `[{index, %{id, position, radius, world}}]`: the
  PathExplorerNode rows of its area whose WorldLocation2 exists and has a
  radius, indexed in that order - as the client's area cache builds them
  (nodes without a usable place aren't counted there either).
  """
  @spec nodes(map()) :: [{non_neg_integer(), map()}]
  def nodes(%{objectId: area}) do
    area
    |> PathData.area_nodes()
    |> Enum.flat_map(fn node ->
      case Store.get(:world_locations, node.worldLocation2Id) do
        {:ok, %{radius: r} = wl} when r > 1.0e-5 ->
          [
            %{
              id: node.worldLocation2Id,
              position: {wl.position0, wl.position1, wl.position2},
              radius: r,
              world: wl.worldId
            }
          ]

        _ ->
          []
      end
    end)
    |> Enum.with_index()
    |> Enum.map(fn {node, index} -> {index, node} end)
  end

  @doc """
  Does node `node` count when the player arrives? Only where the player may not get near enough for the client to
  offer the press; every other node waits for the client's report.
  """
  @spec on_arrival?(map()) :: boolean()
  def on_arrival?(%{id: id, radius: r}),
    do:
      r * @press_share < @smallest_press or MapSet.member?(@no_way, id) or
        MapSet.member?(@doubtful, id)

  @doc "Is `position` at node `node`?"
  def at_node?(%{position: {nx, ny, nz}, radius: r}, {x, y, z}) do
    reach = max(r, 3.0) + @slack
    dx = x - nx
    dz = z - nz
    dx * dx + dz * dz <= reach * reach and abs(y - ny) <= max(r, 3.0) + @vertical
  end

  @doc "Indexes of the not-yet-reached nodes of a mission that `position` is at."
  @spec reached(map(), map(), {number(), number(), number()}) :: [non_neg_integer()]
  def reached(row, progress, position) do
    for {index, node} <- nodes(row),
        band(progress.objective_flags, bsl(1, index)) == 0,
        at_node?(node, position),
        do: index
  end

  # -- Cartography -------------------------------------------------------------------

  @doc """
  The zone map (MapZone) an ExploreZone mission is: its objectId. The client's
  tracker shows the mission as the revealed share of that map (`GetNumCompleted`,
  `0x14056d0d0`: the map's revealed hexes over its hexes), so the mission is
  done when the map is (`BezgelorWorld.Zone.PathHooks.map_completed/4`).
  """
  @spec map_zone(map()) :: non_neg_integer()
  def map_zone(%{objectId: map_zone_id}), do: map_zone_id

  @doc """
  Does entering world zone `zone_id` complete an ExploreZone mission? Only where the
  mission's map has no hex groups (Halon Ring, MapZone 48), so that nothing can be
  revealed: entering a subzone of the episode's zone completes it (designed).
  """
  @spec explored_by_entering?(map(), non_neg_integer()) :: boolean()
  def explored_by_entering?(row, zone_id) do
    BezgelorData.Lore.hex_groups(map_zone(row)) == %{} and
      case PathData.episode(row.pathEpisodeId) do
        %{worldZoneId: zone} -> zone_id in Store.get_subzone_ids(zone)
        _ -> false
      end
  end

  # -- Scavenger hunts ------------------------------------------------------------------

  @doc "The hunt row of a mission."
  def hunt(%{objectId: id}), do: PathData.row(:scavenger_hunt, id)

  @doc "The clues of a hunt mission, `[{index, clue_row}]`."
  def clues(row) do
    row.objectId
    |> BezgelorWorld.Path.Missions.clues()
    |> Enum.with_index()
    |> Enum.flat_map(fn {id, index} ->
      case PathData.row(:scavenger_clue, id),
        do: (
          nil -> []
          clue -> [{index, clue}]
        )
    end)
  end

  # ActivateCreature clues whose row names neither a creature nor a target group, and the unit made for them that stands
  # at their place: `clue => Creature2`. Read from the unit's name or description, its place and the clue's own text; for
  # 713, 796 and 880 an archived page of Jabbithole names the hunt as what the unit is for (designed-values.md).
  # The first five are usable for nothing else: the client only offers them while the server has sent them as a clue
  # (their AnimState prerequisite 14638 is type 171). Only 21180, 22310, 28194 and 58706 have an activate spell; the client
  # offers any unit sent as a clue all the same (WildStar64.exe `0x140571850`, interaction 0x23) and reports a press
  # without one as a plain ClientActivateUnit (`0x14039d4a0`).
  @clue_units %{
    # 787 "check the buzzbing honeycombs": Buzzbing Honey, "Galeras - Explorer - Scavenger"
    31 => 21_180,
    # 796 "The security crates throughout the encampment": Security Crate, "m796 - Explorer Scavenger Hunt"
    38 => 21_253,
    # 880 "stored in a lockbox, now hidden somewhere in Sunderstone Hold": Dominion Lockbox, "m880"
    68 => 23_136,
    # 1483 "under the roots of a Bingberry Sapling": Bingberry Sapling, "Explorer Scavenger Hunt Target"
    214 => 28_194,
    # 2082: Chompacabra Mound, "m2082 - Scavenger Hunt"
    295 => 58_706,
    # 815 "The Darkspur Cartel might have already secured a piece in a crate": Secured Crate, "Scavenger Hunt Creature"
    46 => 21_530,
    # 831: Excavator's Lockbox, "Scavenger Hunt Creature"
    51 => 21_930,
    # 2311 "they use drum near big fire forge": Ancient War Drum, "m2311 - Scavenger Hunt"
    342 => 39_637,
    # 713: Slush Crate, "Explorer Mission 713"
    15 => 22_310
  }

  @doc "The clues whose unit the client's row leaves out, `%{clue => Creature2}`."
  def clue_units, do: @clue_units

  @doc "Creature2 ids that solve a clue: the row's creature and target group, or the unit made for it (`clue_units/0`)."
  def clue_creatures(clue) do
    named =
      [
        Map.get(clue, :creature2Id, 0)
        | PathData.target_group_creatures(Map.get(clue, :targetGroupId, 0))
      ]
      |> Enum.reject(&(&1 == 0))
      |> Enum.uniq()

    if named == [], do: @clue_units |> Map.get(Map.get(clue, :id)) |> List.wrap(), else: named
  end

  @doc """
  Clue kinds (PathMission.ExplorerScavengerClueType, as the client registers them for Lua at
  `0x14067b41b`: CreatureDrop 0, ActivateCreature 1, Dig 2).
  """
  def clue_kind(%{explorerScavengerClueTypeEnum: 0}), do: :kill
  def clue_kind(%{explorerScavengerClueTypeEnum: 1}), do: :activate
  def clue_kind(%{explorerScavengerClueTypeEnum: 2}), do: :dig
  def clue_kind(_), do: :activate

  @doc """
  The place of a Dig clue `%{position, radius}`, or nil: its minimap location and that location's own radius, or the
  clue's activeRadius where that is larger (one clue, 67).
  """
  def dig_site(clue) do
    case Store.get(:world_locations, Map.get(clue, :worldLocation2IdMiniMap, 0)) do
      {:ok, wl} ->
        %{
          position: {wl.position0, wl.position1, wl.position2},
          radius: max(wl.radius, Map.get(clue, :activeRadius, 0)) / 1
        }

      _ ->
        nil
    end
  end

  @doc """
  Is `position` at a dig site? The client shows the dig button (PathExplorerMissions.lua, a clue's ratio above 0) inside
  the location's radius, measured in three dimensions (GetExplorerClueRatio, WildStar64.exe `0x140571c60`: 1 -
  distance / radius). The same here, with the slack of the other Explorer places for a player who is moving.
  """
  def at_dig?(%{position: {nx, ny, nz}, radius: r}, {x, y, z}) do
    {dx, dy, dz} = {x - nx, y - ny, z - nz}
    dx * dx + dy * dy + dz * dz <= (r + @slack) * (r + @slack)
  end

  @doc """
  The Spell4 the client casts for a dig of radius band 0 (outside the circle), 1 (inside) or 2 (further in): GameFormula
  1012, "Searching - Global - Explorer Path Spell". The bands (`0x14056ff88`) and the constants (`0x14039bf20`) are the
  client's own (WildStar64.exe).
  """
  def search_spell(band) do
    spells =
      case Store.get_game_formula(1012) do
        {:ok, row} -> [row.dataint0, row.dataint01, row.dataint02]
        :error -> [27_712, 27_713, 27_714]
      end

    Enum.at(spells, band, 0)
  end

  # -- Doors ----------------------------------------------------------------------------

  @doc """
  The creature2 ids that complete a door mission, by how: `%{activate: [...], kill: [...], entrance: [...]}`
  (the door's activate and kill target groups, and the surface entrances of its PathExplorerDoorEntrance rows).
  The server credits any of them (`door_creatures/1`, but see `door_by_entrance?/2`) whichever way it is used; the groups say how the
  client means each to be.
  """
  @spec door_targets(map()) :: %{activate: [non_neg_integer()], kill: [non_neg_integer()], entrance: [non_neg_integer()]}
  def door_targets(%{objectId: id}) do
    case PathData.row(:explorer_door, id) do
      nil ->
        %{activate: [], kill: [], entrance: []}

      door ->
        %{
          activate: ids(PathData.target_group_creatures(door.targetGroupIdActivate)),
          kill: ids(PathData.target_group_creatures(door.targetGroupIdKill)),
          entrance:
            ids(
              for e <- PathData.rows(:explorer_door_entrance),
                  e.pathExplorerDoorId == id,
                  do: e.creature2IdSurface
            )
        }
    end
  end

  # How far an Explorer walks behind the door before the mission is done (m). Only where a recording shows it: "Dark
  # Mysteries" (1304) is done 1.4 s after the first step off the arrival pad, 8 to 12 m from its middle, not at the
  # arrival 4 s before, though the client is in the inside zone on the pad already. The other rooms were not measured,
  # and some may be too small for it: their missions are done at the arrival.
  @door_walk %{1304 => 8.0}

  @doc "How far behind its door mission `id` is done, from where the player came in (m); 0.0 at the arrival."
  @spec door_walk(non_neg_integer()) :: float()
  def door_walk(id), do: Map.get(@door_walk, id, 0.0)

  # WorldZone flag of the caves, caches and rooms a door leads into (of the 24 inside zones of doors with no target, 18).
  @micro_zone 0x8

  @doc """
  Is a player in WorldZone `zone_id` inside the door of mission `row`: a door with no targets, and its inside zone
  (PathExplorerDoor.worldZoneIdInsideMicro) or a zone in that one? Never when that zone is the open country the door
  stands in (the Warp Pipe's Silverscale Station 1339, Harehollow 1759, the Wormhole's Apex-9 2299): being there says nothing
  about the door.
  """
  @spec door_inside?(map(), non_neg_integer()) :: boolean()
  def door_inside?(%{objectId: id}, zone_id) do
    case PathData.row(:explorer_door, id) do
      %{targetGroupIdActivate: 0, targetGroupIdKill: 0, worldZoneIdInsideMicro: inside} when inside > 0 ->
        in_zone?(zone_id, inside, 8) and behind_door?(id, inside)

      _ ->
        false
    end
  end

  # Not a zone the door itself stands in, by the row's surface marker; a cave's own zone (`@micro_zone`) is one all the same.
  defp behind_door?(id, inside) do
    micro? = match?({:ok, %{flags: flags}} when band(flags, @micro_zone) != 0, Store.get(:zones, inside))

    micro? or
      not Enum.any?(PathData.rows(:explorer_door_entrance), fn e ->
        e.pathExplorerDoorId == id and
          case Store.get(:world_locations, e.worldLocation2IdSurfaceRevealed) do
            {:ok, %{worldZoneId: zone}} -> in_zone?(zone, inside, 8)
            _ -> false
          end
      end)
  end

  defp in_zone?(zone, zone, _depth), do: true

  defp in_zone?(zone, inside, depth) when is_integer(zone) and zone > 0 and depth > 0 do
    case Store.get(:zones, zone) do
      {:ok, row} -> in_zone?(Map.get(row, :parent_zone_id), inside, depth - 1)
      _ -> false
    end
  end

  defp in_zone?(_zone, _inside, _depth), do: false

  @doc """
  Does the use of entrance `creature_id` complete door mission `row`? Not when the door has no targets and the
  entrance takes the player inside (`BezgelorWorld.ObjectiveTeleports`): then the zone inside does.
  """
  @spec door_by_entrance?(map(), non_neg_integer()) :: boolean()
  def door_by_entrance?(row, creature_id) do
    %{activate: a, kill: k, entrance: e} = door_targets(row)

    creature_id not in e or a != [] or k != [] or
      BezgelorWorld.ObjectiveTeleports.exit_unit(creature_id, nil) == nil
  end

  @doc "Is Creature2 `creature_id` the outer or the inner unit of an Explorer door (PathExplorerDoorEntrance)?"
  @spec entrance?(non_neg_integer()) :: boolean()
  def entrance?(creature_id) when creature_id > 0,
    do: Enum.any?(PathData.rows(:explorer_door_entrance), &(creature_id in [&1.creature2IdSurface, &1.creature2IdMicro]))

  def entrance?(_creature_id), do: false

  defp ids(list), do: list |> Enum.reject(&(&1 == 0)) |> Enum.uniq()

  @doc "Creature2 ids that complete a door mission (its targets and surface entrances)."
  def door_creatures(row) do
    %{activate: a, kill: k, entrance: e} = door_targets(row)
    Enum.uniq(a ++ k ++ e)
  end
end
