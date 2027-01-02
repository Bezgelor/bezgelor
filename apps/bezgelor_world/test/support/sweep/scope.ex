defmodule BezgelorWorld.Sweep.Scope do
  @moduledoc """
  What the coverage sweep covers: the first release's zones for levels 1-15, in one place
  (`zones/0`), and the quests, path missions and quest items inside them.

  A zone is a name, the WorldZone ids it is made of (`roots`: the client's zone tree below them
  counts too), and the factions that play it. A quest belongs to the first zone that

    1. holds the quest's own `worldZoneId` (Quest2),
    2. else holds the spawn of one of its givers or receivers (a spawn's `area_id` is the WorldZone it
       stands in), or
    3. for the tutorial: has a giver or receiver spawned in the New Player Experience's world (3460).

  Quests whose zone is none of these are out of scope (other zones, contracts, dailies, tradeskill).
  `quest_hubs` (Quest hub rows: a name and a WorldLocation2) give each zone its hub positions, where the
  dynamic sweep starts a character for a zone.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Quest.{Info, Relations}

  @max_level 15

  # key, display name, WorldZone roots, factions that play it, spawn worlds the zone is in.
  @zones [
    %{key: "tutorial", name: "Tutorial (New Player Experience)", roots: [], factions: [:exile, :dominion], worlds: [3460]},
    %{key: "northern_wilds", name: "Northern Wilds", roots: [35], factions: [:exile], worlds: []},
    %{key: "everstar_grove", name: "Everstar Grove", roots: [1414, 662], factions: [:exile], worlds: []},
    %{key: "crimson_isle", name: "Crimson Isle", roots: [622], factions: [:dominion], worlds: []},
    %{key: "levian_bay", name: "Levian Bay", roots: [1304], factions: [:dominion], worlds: []},
    %{key: "algoroc", name: "Algoroc", roots: [13], factions: [:exile], worlds: []},
    %{key: "celestion", name: "Celestion", roots: [248], factions: [:exile], worlds: []},
    %{key: "deradune", name: "Deradune", roots: [483], factions: [:dominion], worlds: []},
    %{key: "ellevar", name: "Ellevar", roots: [37], factions: [:dominion], worlds: []},
    %{key: "galeras", name: "Galeras (to level 15)", roots: [29], factions: [:exile], worlds: []},
    %{key: "auroria", name: "Auroria (to level 15)", roots: [36], factions: [:dominion], worlds: []},
    %{key: "thayd", name: "Thayd", roots: [122], factions: [:exile], worlds: []},
    %{key: "illium", name: "Illium", roots: [2191], factions: [:dominion], worlds: []}
  ]

  # Faction2 ids of the two player factions (Exile, Dominion) and Quest2.questPlayerFactionEnum
  # (0 Exile, 1 Dominion, 2 both), as the day-one bot's readiness check reads it.
  @faction_ids %{exile: 167, dominion: 166}

  def max_level, do: @max_level
  def zones, do: @zones
  def zone(key), do: Enum.find(@zones, &(&1.key == key))
  def faction_id(faction), do: Map.fetch!(@faction_ids, faction)

  @doc "Zone names/keys from the SWEEP_ZONE variable (comma list), or all."
  def selected_zones do
    case System.get_env("SWEEP_ZONE") do
      v when v in [nil, ""] -> @zones
      v -> keys = v |> String.split(",", trim: true) |> Enum.map(&String.trim/1); Enum.filter(@zones, &(&1.key in keys))
    end
  end

  # -- the zone tree ----------------------------------------------------------------

  @doc "Every WorldZone id inside (or equal to) the zone's roots."
  def zone_ids(%{roots: roots, key: key}) do
    cached({:zone_ids, key}, fn ->
      parents = parents()
      all = Map.keys(parents)
      roots_set = MapSet.new(roots)

      inside =
        for id <- all, under?(id, roots_set, parents, 0), into: MapSet.new(roots), do: id

      inside
    end)
  end

  defp parents do
    cached(:parents, fn ->
      for z <- Store.list(:zones), into: %{}, do: {z.id, z.parent_zone_id}
    end)
  end

  defp under?(_id, _roots, _parents, depth) when depth > 12, do: false
  defp under?(nil, _roots, _parents, _depth), do: false
  defp under?(0, _roots, _parents, _depth), do: false

  defp under?(id, roots, parents, depth) do
    MapSet.member?(roots, id) or under?(Map.get(parents, id), roots, parents, depth + 1)
  end

  @doc "The zone key a WorldZone id belongs to, or nil."
  def zone_key_of_area(area_id) when area_id in [nil, 0], do: nil

  def zone_key_of_area(area_id) do
    Enum.find_value(@zones, fn z -> if MapSet.member?(zone_ids(z), area_id), do: z.key end)
  end

  @doc "Display name of a WorldZone."
  def zone_name(zone_id) do
    with {:ok, z} <- Store.get(:zones, zone_id), t when is_binary(t) <- Knowledge.text(z.name_text_id), do: t, else: (_ -> nil)
  end

  # -- hubs ---------------------------------------------------------------------------

  @doc """
  The quest hubs of a zone: `[%{id, name, world_id, zone_id, position}]` (Quest hub rows whose
  WorldLocation2 lies in the zone).
  """
  def hubs(zone) do
    inside = zone_ids(zone)

    for h <- Store.list(:quest_hubs),
        {:ok, l} <- [Store.get_world_location(h.worldLocation2Id)],
        MapSet.member?(inside, l.worldZoneId) or l.worldId in zone.worlds,
        do: %{
          id: h.id,
          name: Knowledge.text(h.localizedTextIdName),
          world_id: l.worldId,
          zone_id: l.worldZoneId,
          position: {l.position0 * 1.0, l.position1 * 1.0, l.position2 * 1.0}
        }
  end

  # -- spawns -------------------------------------------------------------------------

  @doc "Every world with spawns."
  def worlds do
    cached(:worlds, fn ->
      (Enum.map(Store.get_all_spawn_zones(), & &1.world_id) ++
         Enum.map(BezgelorData.Instances.all(), & &1["world_id"]) ++ [3460])
      |> Enum.uniq()
    end)
  end

  @doc "Where a creature is spawned the server makes (live spawns): `[%{world, area_id, position}]`."
  def spawn_places do
    cached(:spawn_places, fn ->
      for w <- worlds(),
          {cid, spawns} <- Knowledge.spawns(w),
          sp <- spawns,
          sp.live,
          reduce: %{} do
        acc -> Map.update(acc, cid, [%{world: w, area_id: sp.area_id, position: sp.position}], &[%{world: w, area_id: sp.area_id, position: sp.position} | &1])
      end
    end)
  end

  def spawned?(creature_id), do: places(creature_id) != []
  def spawned_any?(ids), do: Enum.any?(ids, &spawned?/1)

  def places(creature_id) do
    scene = BezgelorWorld.Scripts.HostileNegotiations
    hold_line = BezgelorWorld.Scripts.HoldTheLine
    caller = BezgelorWorld.Scripts.RavagerDrum.caller(creature_id)

    cond do
      caller != nil -> places(caller)
      creature_id in scene.attackers() -> [scene.site()]
      creature_id in hold_line.attackers() -> hold_line.sites()
      (sites = holdout_sites(creature_id)) != [] -> sites
      true -> Map.get(spawn_places(), creature_id, [])
    end
  end

  # Where a quest step's holdout sends the creature.
  defp holdout_sites(creature_id) do
    for h <- BezgelorData.QuestHoldouts.all(),
        Enum.any?(h.waves, &List.keymember?(&1.spawns, creature_id, 0)),
        do: %{world: h.world, area_id: nil, position: h.position}
  end

  # -- quests ------------------------------------------------------------------------

  @doc """
  The quests in scope: `[%{id, title, level, zone, zone_name, factions, info}]`, sorted by zone order,
  level and id. Filters as the day-one readiness check does: level up to 15, no tradeskill quest (type 5),
  daily/weekly, contract, and none that only the previous release's retired prerequisite blocks.
  """
  def quests do
    cached(:quests, fn ->
      order = Map.new(Enum.with_index(@zones), fn {z, i} -> {z.key, i} end)

      for quest <- Store.list(:quests),
          {:ok, info} <- [Info.get(quest.id)],
          level = Info.field(info, :conLevel),
          level <= @max_level,
          Info.field(info, :type) != 5,
          Info.field(info, :questRepeatPeriodEnum) == 0,
          not Info.contract?(info),
          zone_key = quest_zone(info),
          zone_key != nil,
          factions = quest_factions(info, zone_key),
          factions != [] do
        %{
          id: quest.id,
          title: Knowledge.title(quest.id),
          level: level,
          zone: zone_key,
          zone_name: zone(zone_key).name,
          factions: factions,
          info: info
        }
      end
      |> Enum.sort_by(&{order[&1.zone], &1.level, &1.id})
    end)
  end

  @doc "Quests selected by SWEEP_ZONE / SWEEP_QUEST."
  def selected_quests do
    zones = MapSet.new(selected_zones(), & &1.key)

    ids =
      case System.get_env("SWEEP_QUEST") do
        v when v in [nil, ""] -> nil
        v -> v |> String.split(",", trim: true) |> Enum.map(&(&1 |> String.trim() |> String.to_integer())) |> MapSet.new()
      end

    Enum.filter(quests(), fn q -> MapSet.member?(zones, q.zone) and (ids == nil or MapSet.member?(ids, q.id)) end)
  end

  defp quest_zone(info) do
    own = zone_key_of_area(Info.field(info, :worldZoneId))

    own ||
      info.id
      |> npc_places()
      |> Enum.find_value(fn p ->
        cond do
          (key = zone_key_of_area(p.area_id)) != nil -> key
          p.world == 3460 -> "tutorial"
          true -> nil
        end
      end)
  end

  # Where the quest's givers and receivers stand.
  defp npc_places(quest_id) do
    for cid <- Relations.givers(quest_id) ++ Relations.receivers(quest_id), p <- places(cid), do: p
  end

  # Factions a quest is for (Quest2.questPlayerFactionEnum) and its zone is for.
  defp quest_factions(info, zone_key) do
    wanted =
      case Info.field(info, :questPlayerFactionEnum) do
        0 -> [:exile]
        1 -> [:dominion]
        _ -> [:exile, :dominion]
      end

    Enum.filter(wanted, &(&1 in zone(zone_key).factions))
  end

  # -- cache --------------------------------------------------------------------------

  defp cached(key, fun) do
    k = {__MODULE__, key}

    case :persistent_term.get(k, :none) do
      :none ->
        v = fun.()
        :persistent_term.put(k, v)
        v

      v ->
        v
    end
  end
end
