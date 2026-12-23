defmodule BezgelorWorld.Path.Explorer do
  @moduledoc """
  Explorer missions (and the Settler's Scout caches, which share them), the
  rules (pure). NexusForever has none of it.

  From the client: a Vista / Surveillance / Area / Scout mission's places are
  the PathExplorerNode rows of its PathExplorerArea (objectId), each a
  WorldLocation2 with a radius; the objective bit is the node's index (the
  client's GetNumNeeded is the node count). The client reports a reached node
  with ClientPathExplorerProgressReport (mission, node index) after the path
  action there. A scavenger hunt (PathExplorerScavengerHunt) is a list of
  clues (PathExplorerScavengerClue: CreatureDrop 0, ActivateCreature 1, Dig 2,
  with a creature / target group or a minimap place and an active radius);
  bit = clue index. A power map (PathExplorerPowerMap) collects
  collectQuantity orbs. A door (PathExplorerDoor) is an entrance creature
  to activate and targets inside.

  Designed (docs/design/designed-values.md, "Paths"):

    * a node counts when the player is within the place's radius plus #{10}
      units (horizontal; #{25} vertical), checked on the client's report and
      also as the player moves (in case the report never comes);
    * Cartography (ExploreZone 16): the client computes its percent from its
      own map; the server completes it on the client's report or when the
      player has entered #{75}% of the episode zone's subzones (one bit per
      subzone kept in the flags, which the client doesn't read for this type);
    * a scavenger hunt starts when its start creature is activated and stays
      started (`Missions.hunt_started?/1`, saved with the mission); an
      ActivateCreature clue is solved by activating one of its units, a
      CreatureDrop clue by killing one, a Dig clue by searching inside its
      place's circle, where the client offers the search (`at_dig?/2`);
    * a power map counts each ClientPathExplorerPowerMapProgress;
    * a door completes when one of its targets is activated or killed, or its
      surface entrance is activated.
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
  @subzone_share 0.75

  def node_types, do: [@area, @vista, @scout]
  def hunt_type, do: @hunt
  def explore_zone_type, do: @explore_zone
  def power_map_type, do: @power_map
  def door_type, do: @door

  @doc """
  The nodes of a node mission, `[{index, %{position, radius, world}}]`: the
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
          [%{position: {wl.position0, wl.position1, wl.position2}, radius: r, world: wl.worldId}]

        _ ->
          []
      end
    end)
    |> Enum.with_index()
    |> Enum.map(fn {node, index} -> {index, node} end)
  end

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

  @doc "The subzones of an ExploreZone mission's episode zone, sorted (at most 32)."
  @spec subzones(map()) :: [non_neg_integer()]
  def subzones(%{pathEpisodeId: episode_id}) do
    with %{worldZoneId: zone} <- PathData.episode(episode_id) do
      zone
      |> Store.get_subzone_ids()
      |> Enum.sort()
      |> Enum.take(32)
    else
      _ -> []
    end
  end

  @doc "How many subzones complete an ExploreZone mission (the share of its episode zone's subzones)."
  @spec subzones_needed(map()) :: non_neg_integer()
  def subzones_needed(row), do: row |> subzones() |> length() |> Kernel.*(@subzone_share) |> Float.ceil() |> trunc()

  @doc """
  The step entering subzone `zone_id` makes on an ExploreZone mission: a bit
  for the subzone, `:complete` once #{round(@subzone_share * 100)}% are visited.
  """
  @spec explore_step(map(), map(), non_neg_integer()) ::
          {:flags, non_neg_integer()} | :complete | nil
  def explore_step(row, progress, zone_id) do
    subzones = subzones(row)

    case Enum.find_index(subzones, &(&1 == zone_id)) do
      nil ->
        nil

      index ->
        flags = bor(progress.objective_flags, bsl(1, index))
        visited = flags |> Integer.digits(2) |> Enum.sum()

        cond do
          visited >= Float.ceil(length(subzones) * @subzone_share) -> :complete
          flags != progress.objective_flags -> {:flags, flags}
          true -> nil
        end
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
  The server credits any of them (`door_creatures/1`) whichever way it is used; the groups say how the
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

  defp ids(list), do: list |> Enum.reject(&(&1 == 0)) |> Enum.uniq()

  @doc "Creature2 ids that complete a door mission (its targets and surface entrances)."
  def door_creatures(row) do
    %{activate: a, kill: k, entrance: e} = door_targets(row)
    Enum.uniq(a ++ k ++ e)
  end
end
