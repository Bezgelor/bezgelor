defmodule BezgelorData.Paths do
  @moduledoc """
  Static path data (client tables PathLevel, PathEpisode, PathMission,
  PathReward and the mission target tables), as the server uses it.

  Paths: 0 Soldier, 1 Settler, 2 Scientist, 3 Explorer.
  PathMission.pathMissionFactionEnum: 0 both factions, 1 Exile, 2 Dominion.
  PathReward.pathRewardTypeEnum: 0 level reward (objectId = PathLevel id),
  2 episode reward (objectId = PathEpisode id); 1 is unknown (mixed objects).
  """

  alias BezgelorData.Store

  @max_level 30

  # Faction2 ids of the player factions
  @faction_exile 167
  @faction_dominion 166

  @reward_level 0
  @reward_episode 2

  @doc "Highest path level (NexusForever MaxPathLevel)."
  def max_level, do: @max_level

  @doc "PathLevel rows of a path, by level."
  @spec levels(0..3) :: [map()]
  def levels(path) do
    cached({:levels, path}, fn ->
      :path_levels
      |> Store.list()
      |> Enum.filter(&(&1.pathTypeEnum == path))
      |> Enum.sort_by(& &1.pathLevel)
    end)
  end

  @doc "The path level reached with `total_xp` (1 without data)."
  @spec level_for_xp(0..3, non_neg_integer()) :: pos_integer()
  def level_for_xp(path, total_xp) do
    path
    |> levels()
    |> Enum.filter(&(&1.pathXP <= total_xp))
    |> List.last()
    |> case do
      nil -> 1
      row -> row.pathLevel
    end
  end

  @doc "Total XP needed for `level` (nil past the last level)."
  @spec xp_for_level(0..3, pos_integer()) :: non_neg_integer() | nil
  def xp_for_level(path, level) do
    case Enum.find(levels(path), &(&1.pathLevel == level)) do
      nil -> nil
      row -> row.pathXP
    end
  end

  @doc """
  PathReward rows for reaching `level` on `path` (type 0 whose objectId is the
  PathLevel row's id), with flags 0 as NexusForever grants them.
  """
  @spec level_rewards(0..3, pos_integer()) :: [map()]
  def level_rewards(path, level) do
    case Enum.find(levels(path), &(&1.pathLevel == level)) do
      nil -> []
      row -> rewards(@reward_level, row.id)
    end
  end

  @doc "PathReward rows for completing an episode (type 2, objectId = episode id)."
  @spec episode_rewards(non_neg_integer()) :: [map()]
  def episode_rewards(episode_id), do: rewards(@reward_episode, episode_id)

  defp rewards(type, object_id) do
    cached({:rewards, type, object_id}, fn ->
      :path_rewards
      |> Store.list()
      |> Enum.filter(
        &(&1.pathRewardTypeEnum == type and &1.objectId == object_id and &1.pathRewardFlags == 0)
      )
      |> Enum.sort_by(& &1.id)
    end)
  end

  @doc """
  The Spell4 ids a path grants up to `level` (its path abilities: level reward
  spells without a prerequisite).
  """
  @spec ability_spells(0..3, pos_integer()) :: [non_neg_integer()]
  def ability_spells(path, level) do
    for l <- 1..max(level, 1),
        reward <- level_rewards(path, l),
        reward.spell4Id > 0,
        reward.prerequisiteId == 0,
        do: reward.spell4Id
  end

  @doc """
  The tier each path ability is held at on `path` at `level`: Spell4Base id => the highest tier its
  level rewards have granted. A path ability is granted again at a higher tier as the path levels up
  (the Soldier's Back into the Fray, Spell4Base 46781: 69661 at level 4, 69664 at 14, 69665 at 27, its
  cooldown 10, 6 and 3 minutes).
  """
  @spec ability_tiers(0..3, pos_integer()) :: %{non_neg_integer() => pos_integer()}
  def ability_tiers(path, level) do
    cached({:ability_tiers, path, level}, fn ->
      for spell4_id <- ability_spells(path, level),
          {:ok, %{base_spell_id: base, tier_index: tier}} <- [Store.get(:spells, spell4_id)],
          reduce: %{} do
        tiers -> Map.update(tiers, base, tier, &max(&1, tier))
      end
    end)
  end

  @doc "A PathMission row."
  @spec mission(non_neg_integer()) :: map() | nil
  def mission(id) do
    case Store.get(:path_missions, id) do
      {:ok, row} -> row
      :error -> nil
    end
  end

  @doc "A PathEpisode row."
  @spec episode(non_neg_integer()) :: map() | nil
  def episode(id) do
    case Store.get(:path_episodes, id) do
      {:ok, row} -> row
      :error -> nil
    end
  end

  @doc """
  The episode of `path` for a WorldZone: the zone's own, else its parent's
  (subzones such as Northern Wilds' 647 belong to the top zone's episode).
  """
  @spec episode_for_zone(0..3, non_neg_integer() | nil) :: map() | nil
  def episode_for_zone(_path, zone_id) when zone_id in [nil, 0], do: nil

  def episode_for_zone(path, zone_id) do
    by_zone =
      cached({:episodes_by_zone, path}, fn ->
        :path_episodes
        |> Store.list()
        |> Enum.filter(&(&1.pathTypeEnum == path))
        |> Enum.sort_by(& &1.id)
        |> Enum.reduce(%{}, fn ep, acc -> Map.put_new(acc, ep.worldZoneId, ep) end)
      end)

    find_up(by_zone, zone_id, 0)
  end

  defp find_up(_by_zone, _zone_id, depth) when depth > 16, do: nil

  defp find_up(by_zone, zone_id, depth) do
    case Map.get(by_zone, zone_id) do
      nil ->
        case Store.get(:zones, zone_id) do
          {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
            find_up(by_zone, parent, depth + 1)

          _ ->
            nil
        end

      episode ->
        episode
    end
  end

  @doc """
  The missions of an episode a player of `faction_id` (Faction2 id) can do, by
  id. Only the first of missions sharing a (type, objectId) is kept: the
  client stops reading an episode's mission list at such a duplicate
  (`0x14056da50`; episodes 134 and 283 have them).
  """
  @spec episode_missions(non_neg_integer(), non_neg_integer() | nil) :: [map()]
  def episode_missions(episode_id, faction_id) do
    allowed = [0 | List.wrap(faction_enum(faction_id))]

    episode_id
    |> Store.get_path_missions_for_episode()
    |> Enum.filter(&(&1.pathMissionFactionEnum in allowed))
    |> Enum.sort_by(& &1.id)
    |> Enum.uniq_by(&{&1.pathMissionTypeEnum, &1.objectId})
  end

  @doc "PathMission faction enum for a Faction2 id (nil: unknown, only both-faction missions)."
  def faction_enum(@faction_exile), do: 1
  def faction_enum(@faction_dominion), do: 2
  def faction_enum(_), do: nil

  @doc """
  The target row of a kill/activate mission (by PathMission type), or nil:
  4 Assassinate -> PathSoldierAssassinate, 7 SWAT -> PathSoldierSWAT,
  5 Demolition / 6 Rescue -> PathSoldierActivate, 17 ActivateChecklist ->
  PathExplorerActivate (client PathMission GetNumNeeded `0x14056d330`).
  """
  @spec target(map()) :: map() | nil
  def target(%{pathMissionTypeEnum: type, objectId: object_id}) do
    table =
      case type do
        4 -> :path_soldier_assassinates
        7 -> :path_soldier_swats
        t when t in [5, 6] -> :path_soldier_activates
        17 -> :path_explorer_activates
        _ -> nil
      end

    with table when not is_nil(table) <- table,
         {:ok, row} <- Store.get(table, object_id) do
      row
    else
      _ -> nil
    end
  end

  def target(_), do: nil

  @doc """
  Creature2 ids of a TargetGroup, in order: type 1 (CreatureIdGroup) and type 9
  (a creature list too: 51 quest objectives use one, e.g. the Fieldrunner Vermin 1221
  of 3795) list creature ids in data0..data6; types 10 and 11 list other target groups
  (NexusForever OtherTargetGroup / Unknown11 - path missions use 11, e.g.
  SWAT 11 -> 1984 -> groups 10654, 10655), followed here. Other types
  (factions, races, ...) give none.
  """
  @spec target_group_creatures(non_neg_integer()) :: [non_neg_integer()]
  def target_group_creatures(id), do: id |> group_creatures(0) |> Enum.uniq()

  defp group_creatures(0, _depth), do: []
  defp group_creatures(_id, depth) when depth > 4, do: []

  defp group_creatures(id, depth) do
    case Store.get(:target_groups, id) do
      {:ok, %{type: 1} = group} ->
        group_data(group)

      {:ok, %{type: 9} = group} ->
        BezgelorData.UnitNameGroups.units(group)

      {:ok, %{type: type} = group} when type in [10, 11] ->
        Enum.flat_map(group_data(group), &group_creatures(&1, depth + 1))

      _ ->
        []
    end
  end

  defp group_data(group), do: for(i <- 0..6, v = Map.get(group, :"data#{i}", 0), v > 0, do: v)

  # ---------------------------------------------------------------------------
  # The other mission tables (PathMission objectId -> a row of these)

  @tables %{
    soldier_event: :path_soldier_events,
    soldier_event_wave: :path_soldier_event_waves,
    soldier_tower_defense: :path_soldier_tower_defenses,
    explorer_area: :path_explorer_areas,
    explorer_node: :path_explorer_nodes,
    scavenger_hunt: :path_explorer_scavenger_hunts,
    scavenger_clue: :path_explorer_scavenger_clues,
    power_map: :path_explorer_power_maps,
    explorer_door: :path_explorer_doors,
    explorer_door_entrance: :path_explorer_door_entrances,
    scientist_creature_info: :path_scientist_creature_infos,
    scanbot_profile: :path_scientist_scanbot_profiles,
    datacube_discovery: :path_scientist_datacube_discoveries,
    field_study: :path_scientist_field_studies,
    specimen_survey: :path_scientist_specimen_surveys,
    experimentation: :path_scientist_experimentations,
    experimentation_pattern: :path_scientist_experimentation_patterns,
    settler_hub: :path_settler_hubs,
    improvement_group: :path_settler_improvement_groups,
    improvement: :path_settler_improvements,
    infrastructure: :path_settler_infrastructures,
    mayor: :path_settler_mayors,
    sheriff: :path_settler_sheriffs
  }

  @doc """
  A row of one of the mission tables by kind (`:soldier_event`,
  `:explorer_area`, `:settler_hub`, ... see `@tables`), or nil.
  """
  @spec row(atom(), non_neg_integer()) :: map() | nil
  def row(kind, id) when is_integer(id) do
    case Store.get(Map.fetch!(@tables, kind), id) do
      {:ok, row} -> row
      :error -> nil
    end
  end

  def row(_kind, _id), do: nil

  @doc "All rows of a mission table by kind."
  @spec rows(atom()) :: [map()]
  def rows(kind),
    do: kind |> then(&Map.fetch!(@tables, &1)) |> Store.list() |> Enum.sort_by(& &1.id)

  @doc """
  PathExplorerNode rows of a PathExplorerArea, by id: the places a Vista,
  Area or Settler Scout mission sends the player (the client's GetNumNeeded
  for those types is this count; objective bit = the node's index here).
  """
  @spec area_nodes(non_neg_integer()) :: [map()]
  def area_nodes(area_id), do: Map.get(grouped(:explorer_node, :pathExplorerAreaId), area_id, [])

  @doc "PathScientistExperimentationPattern rows of an experiment, by id."
  @spec experimentation_patterns(non_neg_integer()) :: [map()]
  def experimentation_patterns(experiment_id),
    do:
      Map.get(
        grouped(:experimentation_pattern, :pathScientistExperimentationId),
        experiment_id,
        []
      )

  @doc "PathSoldierEventWave rows of a holdout event, by wave index."
  @spec event_waves(non_neg_integer()) :: [map()]
  def event_waves(event_id) do
    :soldier_event_wave
    |> grouped(:pathSoldierEventId)
    |> Map.get(event_id, [])
    |> Enum.sort_by(&{&1.waveIndex, &1.id})
  end

  # PathMission type 19, a Settler hub's own mission.
  @hub_mission 19

  @doc "The PathMission rows of a settler hub (type 19, objectId = the hub), of either faction."
  @spec hub_missions(non_neg_integer()) :: [map()]
  def hub_missions(hub_id) do
    cached(:hub_missions, fn ->
      :path_missions
      |> Store.list()
      |> Enum.filter(&(&1.pathMissionTypeEnum == @hub_mission))
      |> Enum.group_by(& &1.objectId)
    end)
    |> Map.get(hub_id, [])
  end

  @doc "PathSettlerImprovementGroup rows of a settler hub, by id."
  @spec improvement_groups(non_neg_integer()) :: [map()]
  def improvement_groups(hub_id),
    do: Map.get(grouped(:improvement_group, :pathSettlerHubId), hub_id, [])

  @doc "Is this Spell4 the display spell (spell4IdDisplay) of a Settler improvement?"
  @spec improvement_spell?(non_neg_integer()) :: boolean()
  def improvement_spell?(spell4_id) do
    :improvement_spells
    |> cached(fn ->
      for row <- rows(:improvement),
          spell = Map.get(row, :spell4IdDisplay) || 0,
          spell > 0,
          into: %{},
          do: {spell, true}
    end)
    |> Map.has_key?(spell4_id)
  end

  @doc "PathSettlerImprovementGroup rows whose depot is this creature."
  @spec improvement_groups_for_depot(non_neg_integer()) :: [map()]
  def improvement_groups_for_depot(creature_id),
    do: Map.get(grouped(:improvement_group, :creature2IdDepot), creature_id, [])

  # ---------------------------------------------------------------------------
  # Derived mission targets (priv/data/path_mission_targets.json, written by
  # tools/tbl_extractor/path_mission_targets.py; each entry says its basis)

  @doc """
  The holdout plan of a Soldier holdout mission: `%{event, type, location,
  beacons, defend, objects, boss, waves: [%{wave, boss, spawns: [{creature, n}], one_of}],
  max_time_between_waves, max_event_time, initial_spawn_time}`, or nil. `one_of` holds the client's point the wave comes in
  at, where the data has one, `defend_places` those of the people it defends (in the order of `defend`), `clear_pause_ms`
  the measured pause after a wave is dead (nil: designed), `factions` the faction of an attacker that had another one than
  its row's on the live servers, by creature, and `grounds` the ground that opens under a player: the unit
  that casts it and the spell (`mark`) the player has for `mark_ms` before (nil: none).
  `items` are what its thieves carry off (`places`, `thieves`, the spell `carry`, the `exits`; nil: none known), `burrows` what its
  attackers come out of (`places`, the spell `cast`, `hatch_ms`, the `flare`; nil: none), with `draw` in a wave, how many for each
  player; `stands` who only stands there, `panel` the text shown to who begins it, `body_ms` how long its dead lie there,
  `beacon_goes?` whether the winners see the beacon go. A wave's `from` has the points each attacker can come in at, `late_ms` how
  long after the first.
  """
  @spec holdout(non_neg_integer()) :: map() | nil
  def holdout(mission_id), do: get_in(targets(), [:holdouts, mission_id])

  @doc "The holdout mission whose beacon is this creature, or nil."
  @spec holdout_for_beacon(non_neg_integer()) :: non_neg_integer() | nil
  def holdout_for_beacon(creature_id), do: Map.get(targets().beacons, creature_id)

  @doc "Every creature a Soldier holdout sends at the player: its waves' creatures and its bosses."
  @spec holdout_attackers() :: MapSet.t(non_neg_integer())
  def holdout_attackers do
    for {_mission, h} <- targets().holdouts,
        creature <-
          (h.boss || []) ++
            Enum.flat_map(h.waves || [], fn w -> Enum.map(w.spawns, &elem(&1, 0)) end),
        into: MapSet.new(),
        do: creature
  end

  @doc """
  Every creature a Soldier Assassinate or SWAT mission asks the player to kill (the target row's
  `creature2Id` and the creatures of its target group): the Canimid Burrows of "SWAT: Fire in the
  Hole" are one, though their faction is Friendly To All.
  """
  @spec soldier_kill_targets() :: MapSet.t(non_neg_integer())
  def soldier_kill_targets do
    for table <- [:path_soldier_swats, :path_soldier_assassinates],
        row <- Store.list(table),
        creature <- [
          Map.get(row, :creature2Id, 0) | target_group_creatures(Map.get(row, :targetGroupId, 0))
        ],
        creature > 0,
        into: MapSet.new(),
        do: creature
  end

  @doc "Every creature a Soldier holdout spawns for the player to protect."
  @spec holdout_defenders() :: MapSet.t(non_neg_integer())
  def holdout_defenders do
    for {_mission, h} <- targets().holdouts,
        creature <- h.defend || [],
        into: MapSet.new(),
        do: creature
  end

  @doc """
  Creature2 ids the generator (`tools/tbl_extractor/path_mission_targets.py`) lists for a scan-type
  mission. A SpecimenSurvey does not read them: it counts the creatures of `survey_objectives/1`. The
  list holds the creatures the client's table tags with the mission (eight have their list by hand,
  `SCAN_TARGETS`); with no tag, the ones Jabbithole recorded for it (`scan_targets_reference.json`,
  `tools/ground_truth/jabbithole_scan_targets.py`) exactly, when enough of them stand near the mission;
  otherwise a name guess. A tagged or guessed list gains the recorded ones.
  """
  @spec scan_targets(non_neg_integer()) :: [non_neg_integer()]
  def scan_targets(mission_id), do: get_in(targets(), [:scans, mission_id, :creatures]) || []

  @doc "The creatures Jabbithole recorded for a scan mission (reference), or `[]`."
  @spec scan_reference(non_neg_integer()) :: [non_neg_integer()]
  def scan_reference(mission_id), do: Map.get(scan_references(), mission_id, [])

  @doc """
  The creatures of each objective of a Specimen Survey mission, one list per objective in the order of
  its texts (`specimen_survey_objectives.json`: the client's tables link no creature to an objective), or
  nil for a mission the file does not hold.
  """
  @spec survey_objectives(non_neg_integer()) :: [[non_neg_integer()]] | nil
  def survey_objectives(mission_id), do: Map.get(survey_objective_lists(), mission_id)

  @doc """
  How a scan mission's targets were found: `reference (Jabbithole archive)` (the archived list, see
  `scan_targets/1`), `derived`, `derived (list by hand)`, or `guess (name holds 'X')` (the tables link no creature to a scan
  mission, see `tools/tbl_extractor/path_mission_targets.py`), or nil.
  """
  @spec scan_basis(non_neg_integer()) :: String.t() | nil
  def scan_basis(mission_id), do: get_in(targets(), [:scans, mission_id, :basis])

  @doc "The settler resource node creature of a resource item, or nil."
  @spec resource_node(non_neg_integer()) :: non_neg_integer() | nil
  def resource_node(item_id), do: Map.get(targets().resource_nodes, item_id)

  @doc "The resource item a settler resource node creature gives, or nil."
  @spec resource_item(non_neg_integer()) :: non_neg_integer() | nil
  def resource_item(creature_id), do: Map.get(targets().resource_items, creature_id)

  @doc """
  The creatures that give a Settler project's (PathSettlerInfrastructure) resources:
  `%{resource slot => [creature ids]}`, by the client's own links (`path_mission_targets.py`).
  """
  @spec project_resources(non_neg_integer()) :: %{(0..2) => [non_neg_integer(), ...]}
  def project_resources(project_id), do: Map.get(targets().project_resources, project_id, %{})

  @doc "The Datacube id a creature holds (Creature2.datacubeId), or nil."
  @spec datacube_for_creature(non_neg_integer()) :: non_neg_integer() | nil
  def datacube_for_creature(creature_id), do: Map.get(targets().datacubes, creature_id)

  @doc "Every `{creature_id, datacube_id}` (Creature2.datacubeId)."
  @spec datacube_creatures() :: [{non_neg_integer(), non_neg_integer()}]
  def datacube_creatures, do: Map.to_list(targets().datacubes)

  @doc "The PathScientistExperimentation id of a creature, or nil."
  @spec experimentation_for_creature(non_neg_integer()) :: non_neg_integer() | nil
  def experimentation_for_creature(creature_id), do: Map.get(targets().experiments, creature_id)

  @doc "Every `{creature_id, PathScientistExperimentation id}`."
  @spec experimentation_creatures() :: [{non_neg_integer(), non_neg_integer()}]
  def experimentation_creatures, do: Map.to_list(targets().experiments)

  @doc """
  A non-holdout Soldier mission (Assassinate, Demolition, Rescue, SWAT):
  `%{type, type_name, name, beacons, spell, other_spells, provenance, basis}` -
  its name (from the mission's `name_text_id` in the client's text), its
  beacons (Creature2.pathMissionIdSoldier) and its tool spell (derived from the
  Spell4 tagged with the mission; nil when there is none), or nil.
  """
  @spec soldier_mission(non_neg_integer()) :: map() | nil
  def soldier_mission(mission_id), do: Map.get(targets().soldier, mission_id)

  @doc "Is this Spell4 the tool spell of a Soldier SWAT mission (the grenade, the launcher)?"
  @spec swat_tool_spell?(non_neg_integer()) :: boolean()
  def swat_tool_spell?(spell4_id),
    do:
      Enum.any?(targets().soldier, fn {_id, m} ->
        m.type_name == "SWAT" and m.spell == spell4_id
      end)

  @doc """
  The creatures the SWAT missions of this tool spell count: the `creature2Id` and the target group of
  each mission's PathSoldierSWAT row. Empty for a spell that is no SWAT tool.
  """
  @spec swat_tool_targets(non_neg_integer()) :: MapSet.t(non_neg_integer())
  def swat_tool_targets(spell4_id) do
    :swat_tool_targets
    |> cached(fn ->
      for {mission_id, %{type_name: "SWAT", spell: spell}} when is_integer(spell) <-
            targets().soldier,
          {:ok, mission} <- [Store.get(:path_missions, mission_id)],
          row = target(mission),
          creature <- [
            Map.get(row, :creature2Id, 0)
            | target_group_creatures(Map.get(row, :targetGroupId, 0))
          ],
          creature > 0,
          reduce: %{} do
        acc -> Map.update(acc, spell, MapSet.new([creature]), &MapSet.put(&1, creature))
      end
    end)
    |> Map.get(spell4_id, MapSet.new())
  end

  # The client's SpellEffectType PathMissionIncrement: `dataBits00` the PathMission, `dataBits01` how many.
  @path_mission_increment 119

  @doc """
  The SWAT missions that count what their tool lands on, not kills: `%{mission => tool Spell4}`. The client's data says
  which: a spell of the mission's other than its tool adds one to it (effect 119). "SWAT: Eyes and Ears Everywhere" (2424)
  is the one: 42373 "Spied Upon" adds one for a unit that is not under the tool 42385 yet (its prerequisite 16276).
  """
  @spec counted_by_tool() :: %{non_neg_integer() => non_neg_integer()}
  def counted_by_tool do
    cached(:counted_by_tool, fn ->
      for {id, %{type_name: "SWAT", spell: tool, other_spells: others}} when is_integer(tool) <-
            targets().soldier,
          Enum.any?(others, &increments?(&1, id)),
          into: %{},
          do: {id, tool}
    end)
  end

  @doc "Is this Spell4 the tool of a SWAT mission that counts what it lands on (`counted_by_tool/0`)?"
  @spec counting_tool?(non_neg_integer()) :: boolean()
  def counting_tool?(spell4_id), do: spell4_id in Map.values(counted_by_tool())

  defp increments?(spell4_id, mission_id) do
    Enum.any?(
      Store.get_spell4_effects(spell4_id),
      &(Map.get(&1, :effectType) == @path_mission_increment and
          Map.get(&1, :dataBits00) == mission_id)
    )
  end

  @doc "The non-holdout Soldier mission whose beacon is this creature, or nil."
  @spec soldier_mission_for_beacon(non_neg_integer()) :: non_neg_integer() | nil
  def soldier_mission_for_beacon(creature_id), do: Map.get(targets().soldier_beacons, creature_id)

  @doc """
  Is this creature a path mission unit: a holdout's beacon, attacker, boss or
  defend unit, a Soldier mission's beacon, a scan target, a datacube, an
  experiment, a settler resource node?
  """
  @spec path_unit?(non_neg_integer()) :: boolean()
  def path_unit?(creature_id), do: MapSet.member?(targets().path_units, creature_id)

  defp targets do
    cached(:targets, fn ->
      path = Application.app_dir(:bezgelor_data, "priv/data/path_mission_targets.json")

      with {:ok, json} <- File.read(path),
           {:ok, data} <- Jason.decode(json) do
        holdouts =
          Map.new(data["holdouts"], fn {k, v} -> {String.to_integer(k), holdout_entry(v)} end)

        nodes = int_map(data["settler_resource_nodes"])

        soldier =
          Map.new(data["soldier_missions"] || %{}, fn {k, v} ->
            {String.to_integer(k),
             %{
               type: v["type"],
               type_name: v["type_name"],
               name: BezgelorData.Names.text(v["name_text_id"]) || "",
               beacons: v["beacons"] || [],
               spell: v["spell"],
               other_spells: v["other_spells"] || [],
               provenance: v["provenance"],
               basis: v["basis"]
             }}
          end)

        %{
          holdouts: holdouts,
          beacons: for({mid, h} <- holdouts, b <- h.beacons, into: %{}, do: {b, mid}),
          scans:
            Map.new(data["scans"], fn {k, v} ->
              id = String.to_integer(k)

              {id,
               %{
                 type: v["type"],
                 object: v["object"],
                 creatures: v["creatures"],
                 basis: v["basis"]
               }}
            end),
          resource_nodes: nodes,
          resource_items: Map.new(nodes, fn {item, creature} -> {creature, item} end),
          project_resources:
            Map.new(data["settler_project_resources"] || %{}, fn {k, v} ->
              {String.to_integer(k), int_map(v["creatures"])}
            end),
          datacubes: int_map(data["datacube_creatures"]),
          experiments: int_map(data["experimentation_creatures"]),
          soldier: soldier,
          soldier_beacons: for({mid, m} <- soldier, b <- m.beacons, into: %{}, do: {b, mid})
        }
        |> then(fn t ->
          units =
            Enum.flat_map(
              Map.values(t.holdouts),
              &(&1.beacons ++ &1.defend ++ &1.objects ++ &1.boss)
            ) ++
              Enum.flat_map(Map.values(t.scans), & &1.creatures) ++
              Map.keys(t.soldier_beacons) ++
              Map.keys(t.datacubes) ++
              Map.keys(t.experiments) ++
              Map.values(t.resource_nodes) ++
              (t.project_resources
               |> Map.values()
               |> Enum.flat_map(&Map.values/1)
               |> List.flatten())

          Map.put(t, :path_units, MapSet.new(units))
        end)
      else
        _ ->
          %{
            holdouts: %{},
            beacons: %{},
            scans: %{},
            resource_nodes: %{},
            resource_items: %{},
            project_resources: %{},
            datacubes: %{},
            experiments: %{},
            soldier: %{},
            soldier_beacons: %{},
            path_units: MapSet.new()
          }
      end
    end)
  end

  # Scan targets Jabbithole recorded (priv/data/scan_targets_reference.json): %{mission => [creature]}.
  defp scan_references do
    cached(:scan_references, fn ->
      path = Application.app_dir(:bezgelor_data, "priv/data/scan_targets_reference.json")

      with {:ok, json} <- File.read(path),
           {:ok, %{"missions" => missions}} <- Jason.decode(json) do
        Map.new(missions, fn {k, v} -> {String.to_integer(k), v["creatures"] || []} end)
      else
        _ -> %{}
      end
    end)
  end

  # priv/data/specimen_survey_objectives.json: %{mission => [[creature]]}.
  defp survey_objective_lists do
    cached(:survey_objectives, fn ->
      path = Application.app_dir(:bezgelor_data, "priv/data/specimen_survey_objectives.json")

      with {:ok, json} <- File.read(path),
           {:ok, %{"missions" => missions}} <- Jason.decode(json) do
        Map.new(missions, fn {k, v} -> {String.to_integer(k), v["objectives"] || []} end)
      else
        _ -> %{}
      end
    end)
  end

  defp int_map(map), do: Map.new(map || %{}, fn {k, v} -> {String.to_integer(k), v} end)

  defp holdout_entry(v) do
    location =
      case v["location"] do
        %{"world" => world, "position" => [x, y, z], "radius" => r, "id" => id} ->
          %{id: id, world: world, position: {x / 1, y / 1, z / 1}, radius: r / 1}

        _ ->
          nil
      end

    %{
      event: v["event"],
      type: v["type"],
      type_name: v["type_name"],
      max_time_between_waves: v["max_time_between_waves"],
      max_event_time: v["max_event_time"],
      initial_spawn_time: v["initial_spawn_time"],
      location: location,
      beacons: v["beacons"],
      defend: v["defend"],
      objects: v["objects"],
      boss: v["boss"],
      defend_places: Enum.map(v["defend_places"] || [], &point/1),
      clear_pause_ms: v["clear_pause_ms"],
      factions: int_map(v["factions"]),
      items: items(v["items"]),
      burrows: burrows(v["burrows"]),
      stands: for(s <- v["stands"] || [], do: %{creature_id: s["creature_id"], at: point(s["at"]), yaw: radians(s["yaw"])}),
      panel: v["panel"] && %{text_id: v["panel"]["text_id"], ms: v["panel"]["ms"]},
      body_ms: v["body_ms"],
      beacon_goes?: v["beacon_goes"] == true,
      grounds: grounds(v["grounds"]),
      waves:
        Enum.map(v["waves"], fn w ->
          %{
            wave: w["wave"],
            boss: w["boss"],
            spawns: Enum.map(w["spawns"], fn [c, n] -> {c, n} end),
            one_of: if(w["at"], do: [point(w["at"])], else: []),
            from: from(w),
            late_ms: w["late_ms"] || [],
            draw: w["draw"]
          }
        end)
    }
  end

  defp point([x, y, z]), do: {x / 1, y / 1, z / 1}

  # Each attacker comes in at one of the wave's points (`from`), no two at the same one while there are enough.
  defp from(%{"from" => [_ | _] = points, "spawns" => spawns}) do
    any = {:any, Enum.map(points, &point/1)}
    for [_creature, n] <- spawns, _ <- 1..n//1, do: any
  end

  defp from(_wave), do: []

  # In the shape of a quest's (`BezgelorData.QuestHoldouts`), but with several ways out.
  defp items(nil), do: nil

  defp items(i) do
    %{
      creature_id: i["creature_id"],
      places: for({at, yaw} <- Enum.zip(i["at"], i["yaws"]), do: %{at: point(at), yaw: radians(yaw)}),
      thieves: i["thieves"],
      carry: i["carry"],
      exit: nil,
      exits: Enum.map(i["exits"] || [], &point/1)
    }
  end

  defp burrows(nil), do: nil

  defp burrows(b),
    do: %{
      creature_id: b["creature_id"],
      places: Enum.map(b["at"], &point/1),
      cast: b["cast"],
      hatch_ms: b["hatch_ms"],
      flare: b["flare"],
      flare_effect: b["flare_effect"]
    }

  defp radians(degrees), do: degrees * :math.pi() / 180

  defp grounds(%{"unit" => unit, "mark" => mark, "mark_ms" => ms}),
    do: %{unit: unit, mark: mark, mark_ms: ms}

  defp grounds(nil), do: nil

  defp grouped(kind, field) do
    cached({:grouped, kind, field}, fn ->
      kind |> rows() |> Enum.group_by(&Map.get(&1, field))
    end)
  end

  @doc "Drop the caches (after reloading static data)."
  def reset do
    for {{__MODULE__, _} = key, _} <- :persistent_term.get(), do: :persistent_term.erase(key)
    :ok
  end

  defp cached(key, build) do
    case :persistent_term.get({__MODULE__, key}, :none) do
      :none ->
        value = build.()
        # Static data not loaded yet: don't cache an empty answer.
        if value not in [[], %{}], do: :persistent_term.put({__MODULE__, key}, value)
        value

      value ->
        value
    end
  end
end
