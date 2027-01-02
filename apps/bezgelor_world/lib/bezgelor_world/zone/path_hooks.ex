defmodule BezgelorWorld.Zone.PathHooks do
  @moduledoc """
  What the zone instance does for the path mission systems that need more than
  one player's state - spawns, zone-wide improvements, the scanbot - one call
  per event (the instance holds no logic of its own, like
  `BezgelorWorld.Zone.ServiceHooks`). A player's mission progress itself is
  `BezgelorWorld.Zone.PlayerPaths`, reached through the instance's `effect`
  (`{:path_update, guid, fun}`, `{:path_mission, guid, mission_id, step}`).

    * Soldier: activating a holdout beacon starts the holdout script
      (`BezgelorWorld.Scripts.PathHoldout`, `{:path_holdout, mission_id}`) or
      joins it.
    * Scientist: the scanbot (a passive pet) and target scans
      (`BezgelorWorld.Path.Scientist`), datacubes, experimentation.
    * Explorer: nodes reached (client report and movement), cartography (the
      zone map revealed), scavenger hunts, the start of a TRACKING mission, doors (`BezgelorWorld.Path.Explorer`).
    * Settler: resource nodes, depots and improvements with their buffs,
      projects, civil service and public safety (`BezgelorWorld.Path.Settler`).

  Zone-wide state lives in `state.path_hooks` (`new/0`). Logging is tagged
  `[Path]`; telemetry is `[:bezgelor, :path, ...]`.
  """

  require Logger

  alias BezgelorCore.Entity
  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.Path.SettlerStructures
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World, as: W
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Path.{Explorer, LoreScans, Missions, Scientist, Settler, SettlerNodes}
  alias BezgelorWorld.Quest.ScanSteps
  alias BezgelorWorld.Scripts.{PathHoldout, PathTracking}
  alias BezgelorWorld.Zone.{Creatures, Pets, PlayerPaths, PlayerQuests, ScriptHooks}

  @tick_ms 1_000
  # CastResult InvalidPosition: the client's text "Invalid position" (Spell4CastResult 174).
  @invalid_position 0xAE
  @scanbot_spell 0
  @interact_range 15.0
  @scan_types [2, 14, 20, 23]

  @type effect :: (map(), tuple() -> map())

  @doc "The initial `state.path_hooks`."
  def new do
    %{
      next_tick: nil,
      scanbots: %{},
      scanned: %{},
      nodes: %{},
      hunts: %{},
      # Player => %{clue id => units sent as that clue's}, until it is solved.
      hunt_units: %{},
      datacubes: %{},
      experiments: %{},
      stacks: %{},
      # Explorer => {where they first moved inside a door (nil: not yet), the open door missions of that zone}.
      behind_door: %{},
      settler: %{
        spawned: MapSet.new(),
        resource_nodes: %{},
        respawns: [],
        improvements: %{},
        structures: %{},
        next_pulse: nil,
        projects: %{},
        project_nodes: %{}
      }
    }
  end

  defp hooks(state), do: Map.get(state, :path_hooks) || new()
  defp put(state, hooks), do: Map.put(state, :path_hooks, hooks)

  # ---------------------------------------------------------------------------
  # Players

  @doc """
  A player entered the zone or a WorldZone in it, or took up a path there, once the episode of that place is
  the current one: settler spawns, build status, and for an Explorer the open clues of the scavenger hunts it
  has started, the cartography whose map has nothing to reveal and the doors in whose inside zone the player is.
  """
  def entered(state, guid, effect) do
    with %{path: %{active: 1, episode: episode}} = info when is_integer(episode) <-
           state.player_info[guid] do
      state = spawn_settler(state, episode, info, effect)
      send_build_statuses(state, guid, episode, info)
      state
    else
      %{path: %{active: 3}} = info ->
        state |> resume_hunts(guid, info) |> explore(guid, info, effect) |> behind_door(guid, info, effect)

      _ ->
        state
    end
  end

  # The open door missions whose inside zone the player is in (`Explorer.door_inside?/2`): done now, or once they
  # have walked a little way in there (`Explorer.door_walk/1`, `through_door/4`).
  defp behind_door(state, guid, info, effect) do
    {later, now} =
      for {row, _} <- PlayerPaths.open_missions(info, [Explorer.door_type()]),
          Explorer.door_inside?(row, Map.get(info.path, :zone_id) || 0) do
        row.id
      end
      |> Enum.split_with(&(Explorer.door_walk(&1) > 0))

    state = Enum.reduce(now, state, &effect.(&2, {:path_mission, guid, &1, :complete}))
    known = Map.get(hooks(state), :behind_door, %{})

    case {later, known[guid]} do
      {[], nil} -> state
      {[], _} -> put_behind(state, Map.delete(known, guid))
      {_, {_from, ^later}} -> state
      _ -> put_behind(state, Map.put(known, guid, {nil, later}))
    end
  end

  defp put_behind(state, known), do: put(state, Map.put(hooks(state), :behind_door, known))

  # The player walks behind a door: from the first position there each mission is done at its own distance.
  defp through_door(state, guid, {x, _, z} = position, effect) do
    known = Map.get(hooks(state), :behind_door, %{})

    case known do
      %{^guid => {nil, missions}} ->
        put_behind(state, Map.put(known, guid, {position, missions}))

      %{^guid => {{fx, _, fz} = from, missions}} ->
        walked = :math.sqrt((x - fx) ** 2 + (z - fz) ** 2)

        case Enum.split_with(missions, &(walked >= Explorer.door_walk(&1))) do
          {[], _} ->
            state

          {done, left} ->
            known = if left == [], do: Map.delete(known, guid), else: Map.put(known, guid, {from, left})
            Enum.reduce(done, put_behind(state, known), &effect.(&2, {:path_mission, guid, &1, :complete}))
        end

      _ ->
        state
    end
  end

  # An open cartography mission whose map has nothing to reveal (`Explorer.explored_by_entering?/2`). Read
  # after the episode is set, so the subzone by which the player first enters the episode's zone counts.
  defp explore(state, guid, info, effect) do
    for {row, _} <- PlayerPaths.open_missions(info, [Explorer.explore_zone_type()]),
        Explorer.explored_by_entering?(row, Map.get(info.path, :zone_id) || 0),
        reduce: state do
      state -> effect.(state, {:path_mission, guid, row.id, :complete})
    end
  end

  @doc "A player left the zone: its scanbot and session state go."
  def left(state, guid) do
    h = hooks(state)

    put(state, %{
      h
      | scanbots: Map.delete(h.scanbots, guid),
        scanned: Map.delete(h.scanned, guid),
        nodes: Map.delete(h.nodes, guid),
        hunts: Map.delete(h.hunts, guid),
        hunt_units: Map.delete(h.hunt_units, guid),
        datacubes: Map.delete(h.datacubes, guid),
        experiments: Map.delete(h.experiments, guid),
        stacks: Map.delete(h.stacks, guid)
    })
    |> then(&put(&1, Map.put(hooks(&1), :behind_door, Map.delete(Map.get(hooks(&1), :behind_door, %{}), guid))))
  end

  @doc "The player moved: the door it has come through, explorer and scout nodes it reached."
  def moved(state, guid, position, effect) do
    state = through_door(state, guid, position, effect)

    case node_cache(state, guid) do
      {state, []} ->
        state

      {state, entries} ->
        {reached, kept} =
          Enum.split_with(entries, fn {_mission, _index, node} ->
            Explorer.at_node?(node, position)
          end)

        if reached == [] do
          state
        else
          h = hooks(state)

          state =
            put(state, %{h | nodes: Map.update!(h.nodes, guid, fn {ep, _} -> {ep, kept} end)})

          Enum.reduce(reached, state, fn {mission, index, _node}, state ->
            Logger.info("[Path] #{guid} reached node #{index} of mission #{mission}")

            :telemetry.execute([:bezgelor, :path, :explorer, :node], %{count: 1}, %{
              mission_id: mission
            })

            effect.(state, {:path_mission, guid, mission, {:bit, index}})
          end)
        end
    end
  end

  # The player's open node missions [{mission, index, node}], cached per episode.
  defp node_cache(state, guid) do
    h = hooks(state)
    info = state.player_info[guid]
    episode = get_in(info || %{}, [:path, :episode])

    case Map.get(h.nodes, guid) do
      {^episode, entries} ->
        {state, entries}

      _ when is_map(info) ->
        entries =
          for {row, progress} <- PlayerPaths.open_missions(info, Explorer.node_types()),
              {index, node} <- Explorer.nodes(row),
              not Missions.bit?(progress, index),
              do: {row.id, index, node}

        {put(state, %{h | nodes: Map.put(h.nodes, guid, {episode, entries})}), entries}

      _ ->
        {state, []}
    end
  end

  @doc "ClientZoneChange: the player's explorer nodes are looked up again (the episode may change)."
  def zone_entered(state, guid), do: forget_nodes(state, guid)

  @doc """
  The player's zone map `map_zone_id` is fully revealed (`BezgelorWorld.Progress`, when it
  becomes so and at each zone entry after): the open cartography (ExploreZone) missions of
  that map complete. The client's tracker shows such a mission as the revealed share of the
  MapZone its objectId names (`Explorer.map_zone/1`), so it is done when the map is.
  """
  def map_completed(state, guid, map_zone_id, effect) do
    case state.player_info[guid] do
      %{} = info ->
        info
        |> PlayerPaths.open_missions([Explorer.explore_zone_type()])
        |> Enum.filter(fn {row, _} -> Explorer.map_zone(row) == map_zone_id end)
        |> Enum.reduce(state, fn {row, _}, state ->
          effect.(state, {:path_mission, guid, row.id, :complete})
        end)

      _ ->
        state
    end
  end

  defp forget_nodes(state, guid),
    do: put(state, %{hooks(state) | nodes: Map.delete(hooks(state).nodes, guid)})

  @doc "A player took another path: who becomes an Explorer can start a TRACKING mission here."
  def path_changed(state, _guid, same, same, _effect), do: state

  def path_changed(state, guid, _old_path, _new_path, effect) do
    key = {:map, PathTracking, {:path_tracking, state.zone_id}}
    ScriptHooks.signal(state, key, {:path_tracking, :path_changed}, guid, effect)
  end

  @doc "A player's quest log changed: public safety (Sheriff) quests completed."
  def quests_changed(state, guid, old_log, new_log, effect) do
    completed = completed_quests(new_log) -- completed_quests(old_log)

    with [_ | _] <- completed, %{path: %{active: 1}} = info <- state.player_info[guid] do
      Enum.reduce(PlayerPaths.open_missions(info, [Settler.sheriff_type()]), state, fn {row, _},
                                                                                       state ->
        Enum.reduce(completed, state, fn quest, state ->
          case Settler.sheriff_bit(row, quest) do
            nil -> state
            bit -> effect.(state, {:path_mission, guid, row.id, {:bit, bit}})
          end
        end)
      end)
    else
      _ -> state
    end
  end

  # Quests whose state is Completed (3) in a quest log.
  defp completed_quests(%{quests: quests}),
    do: for({id, %{state: 3}} <- quests, do: id)

  defp completed_quests(%{completed: completed}) when is_list(completed), do: completed
  defp completed_quests(_), do: []

  # ---------------------------------------------------------------------------
  # Units: activation / interaction and kills

  @doc """
  The player activated or interacted with unit `unit_id` (Creature2
  `creature_id`): holdout beacons, settler resource nodes and depots, project
  resources and builders, datacubes, experiments, hunt starts and clues, doors.
  """
  def activated(state, guid, unit_id, creature_id, effect) when is_integer(creature_id) do
    case state.player_info[guid] do
      %{path: %{active: path}} = info ->
        state
        |> holdout_beacon(guid, info, unit_id, creature_id, effect)
        |> soldier_beacon(guid, info, unit_id, creature_id, effect)
        |> resource_node(guid, info, unit_id, creature_id, effect)
        |> settler_depot(guid, info, unit_id, creature_id, path)
        |> project_unit(guid, info, unit_id, creature_id, effect)
        |> datacube(guid, info, creature_id, effect)
        |> experiment(guid, info, unit_id, creature_id)
        |> hunt_unit(guid, info, unit_id, creature_id, :activate, effect)
        |> door(guid, info, creature_id, effect)

      _ ->
        state
    end
  end

  def activated(state, _guid, _unit_id, _creature_id, _effect), do: state

  @doc "The player got kill credit for `creature_id` (unit `unit_id`): hunt drop clues, doors."
  def killed(state, guid, unit_id, creature_id, effect) do
    case state.player_info[guid] do
      %{path: %{active: 3}} = info ->
        state
        |> hunt_unit(guid, info, unit_id, creature_id, :kill, effect)
        |> door(guid, info, creature_id, effect)

      _ ->
        state
    end
  end

  # -- Soldier holdouts ------------------------------------------------------------------

  defp holdout_beacon(state, guid, info, unit_id, creature_id, effect) do
    case PathData.holdout_for_beacon(creature_id) do
      mission when is_integer(mission) ->
        if Enum.any?(PlayerPaths.open_missions(info, [0]), fn {row, _} -> row.id == mission end) do
          start_holdout(state, guid, mission, unit_id, effect)
        else
          # Not silent: a beacon that does nothing is the first thing a tester reports.
          Logger.info("[Path] #{guid} used the beacon of holdout #{mission} (creature #{creature_id}), but the mission isn't open for them")

          state
        end

      _ ->
        state
    end
  end

  # The beacon of an Assassinate / Demolition / Rescue / SWAT mission
  # (Creature2.pathMissionIdSoldier; the client's "F - Activate Beacon",
  # LocalizedEnum ActivationPrompt_SoldierBeacon): the mission starts. Until
  # 2026-10-14 only holdout beacons did anything, so these were silent.
  defp soldier_beacon(state, guid, info, unit_id, creature_id, effect) do
    case PathData.soldier_mission_for_beacon(creature_id) do
      mission when is_integer(mission) ->
        if Enum.any?(PlayerPaths.open_missions(info, [4, 5, 6, 7]), fn {row, _} -> row.id == mission end) do
          effect.(state, {:path_update, guid, &PlayerPaths.start_mission(&1, mission, unit_id)})
        else
          Logger.info(
            "[Path] #{guid} used the beacon of Soldier mission #{mission} (creature #{creature_id}), but the mission isn't open for them"
          )

          state
        end

      _ ->
        state
    end
  end

  @doc """
  Start holdout `mission` for Soldier `guid` (beacon `beacon` or nil: at the
  mission's place), or join the one running. The nearby Soldiers with the
  mission open join at the start.
  """
  def start_holdout(state, guid, mission, beacon, effect) do
    key = {:path_holdout, mission}
    state = drop_unstarted(state, key)

    cond do
      ScriptHooks.running?(state, key) ->
        Logger.info("[Path] #{guid} joined holdout #{mission}")
        ScriptHooks.signal(state, key, {:join, guid}, nil, effect)

      plan = PathData.holdout(mission) ->
        position =
          case beacon && Creatures.get(state.zone_creatures, beacon, now()) do
            %{entity: %{position: p}} ->
              p

            _ ->
              if(plan.location, do: plan.location.position, else: state.entities[guid].position)
          end

        participants =
          for {g, %{path: %{active: 0}} = i} <- state.player_info,
              %Entity{position: p} <- [state.entities[g]],
              g == guid or distance(p, position) <= BezgelorWorld.Path.Holdout.join_range(),
              Enum.any?(PlayerPaths.open_missions(i, [0]), fn {row, _} -> row.id == mission end),
              do: g

        args = %{
          mission_id: mission,
          plan: plan,
          participants: Enum.uniq([guid | participants]),
          position: position,
          beacon: beacon
        }

        ScriptHooks.start(state, key, PathHoldout, args, beacon, effect)

      true ->
        Logger.warning("[Path] Holdout #{mission} has no plan; not started")
        state
    end
  end

  # A holdout whose start failed has no state, and nothing of it stands in the zone. It must not hold the mission's
  # place: everybody after would join a run that never began. (Its `on_unload` has nothing to end either.)
  defp drop_unstarted(state, key) do
    if ScriptHooks.running?(state, key) and ScriptHooks.run_state(state, key) == nil,
      do: Map.put(state, :scripts, BezgelorWorld.Zone.Scripts.remove(ScriptHooks.scripts(state), key)),
      else: state
  end

  # -- Settler ---------------------------------------------------------------------------

  # Resource nodes and project resources for the hubs and projects of a Settler's episode (once per zone).
  defp spawn_settler(state, episode, info, effect) do
    rows = PathData.episode_missions(episode, Map.get(info.character, :faction_id))
    spawned = hooks(state).settler.spawned

    # The depots of the hubs and projects still to place, found once for all of them: the creatures
    # of the zone are looked through once (and not at all when everything stands already), not once
    # for each hub.
    depot_ids =
      for row <- rows,
          not MapSet.member?(spawned, {row.pathMissionTypeEnum, row.objectId}),
          id <- depot_ids(row),
          do: id

    depots = if depot_ids == [], do: %{}, else: depot_positions(state, depot_ids)
    full = if depot_ids == [], do: MapSet.new(), else: full_sets(state)

    Enum.reduce(rows, state, fn row, state ->
      key = {row.pathMissionTypeEnum, row.objectId}

      cond do
        MapSet.member?(hooks(state).settler.spawned, key) ->
          state

        row.pathMissionTypeEnum == Settler.hub_type() ->
          state = mark_spawned(state, key)
          spawn_hub_nodes(state, row.objectId, effect, depots, full)

        row.pathMissionTypeEnum == Settler.infrastructure_type() ->
          state = mark_spawned(state, key)
          spawn_project_nodes(state, row, effect, depots)

        true ->
          state
      end
    end)
  end

  # The creature ids of the depots a hub's or a project's nodes are placed around.
  defp depot_ids(%{pathMissionTypeEnum: type, objectId: id} = row) do
    cond do
      type == Settler.hub_type() ->
        for group <- PathData.improvement_groups(id), do: group.creature2IdDepot

      type == Settler.infrastructure_type() ->
        case Settler.project(row) do
          %{depot: depot} -> [depot]
          _ -> []
        end

      true ->
        []
    end
  end

  defp mark_spawned(state, key) do
    h = hooks(state)
    put(state, %{h | settler: %{h.settler | spawned: MapSet.put(h.settler.spawned, key)}})
  end

  # The nodes of a hub's resources round its depots, but for those the world has enough of (`full_sets/1`).
  defp spawn_hub_nodes(state, hub_id, effect, depots, full) do
    case PathData.row(:settler_hub, hub_id) do
      %{} = hub ->
        height = &BezgelorData.Terrain.height_at(state.zone_id, &1, &2)
        supported = Settler.node_items(hub)

        missing = Enum.reject(Settler.resource_items(hub), &(&1 in supported))

        if missing != [] do
          Logger.warning(
            "[Path] Settler hub #{hub_id}: no gatherable resource-node creature for items #{inspect(missing)}"
          )
        end

        hub
        |> Settler.resource_items()
        |> Enum.with_index()
        |> Enum.filter(fn {item, _index} -> item in supported and {hub.worldZoneId, item} not in full end)
        |> Enum.reduce(state, fn {item, index}, state ->
          creature = PathData.resource_node(item)
          places = Settler.node_places(hub, depots, height, index)

          # Info, not debug: the test servers and production log from info up, and a client test ("F does
          # nothing", 2026-11-30) needs to see whether the zone made the nodes at all.
          Logger.info(
            "[Path] Settler hub #{hub_id}: #{length(places)} resource nodes of item #{item} (creature #{creature})"
          )

          Enum.reduce(
            places,
            state,
            &spawn_resource_node(&2, %{item: item, creature: creature, place: &1, hub_slot: {hub_id, index}}, effect)
          )
        end)

      _ ->
        state
    end
  end

  # A node round a hub's depot, at first and when it comes back.
  defp spawn_resource_node(state, %{hub_slot: _} = node, effect) do
    case spawn(state, node.creature, node.place, effect) do
      {state, nil} ->
        state

      {state, node_guid} ->
        put(state, put_in(hooks(state).settler.resource_nodes[node_guid], node))
    end
  end

  # A node of the captured world comes back by its own spawn row.
  defp spawn_resource_node(state, %{spawn: spawn_def}, effect),
    do: state |> spawn_unit(spawn_def, effect) |> elem(0)

  # A Settler's cast on a resource node is done, one the zone placed or one of the captured world: the node flies to the
  # player and goes, its resource is theirs, and it comes back later. Of two who finish together the second finds no unit
  # (`Zone.Instance` `path_unit/3`).
  defp resource_node(state, guid, info, unit_id, creature_id, effect) do
    with %{item: item, grade: grade} <- PathData.settler_node(creature_id),
         true <- SettlerNodes.may_gather?(creature_id, info),
         %{} = unit <- Creatures.get(state.zone_creatures, unit_id, now()) do
      h = hooks(state)
      {placed, nodes} = Map.pop(h.settler.resource_nodes, unit_id)

      {node, hub_slot, kind} =
        if placed do
          {placed, placed.hub_slot, :placed}
        else
          at = unit.entity.position

          {%{item: item, creature: creature_id, place: at, spawn: unit.spawn_def},
           SettlerNodes.hub_slot(state.zone_id, at, item, grade), :captured}
        end

      back = {now() + Settler.node_respawn_ms(kind), node}
      state = put(state, %{h | settler: %{h.settler | resource_nodes: nodes, respawns: [back | h.settler.respawns]}})

      count = SettlerNodes.count(hub_slot)
      Logger.info("[Path] #{guid} gathered #{count}x settler resource #{item} (#{kind} node #{creature_id})")
      :telemetry.execute([:bezgelor, :path, :settler, :resource], %{count: count}, %{item_id: item})

      send_to(info, PlayerQuests.flight(unit_id, guid, :static_item, item, count))

      state
      |> despawn(unit_id)
      |> effect.({:path_update, guid, &PlayerPaths.give_items(&1, [{item, count}])})
    else
      _ -> state
    end
  end

  # The resources of which the world has a full set of nodes by itself (`SettlerNodes.full_sets/2`): those that stand and those
  # gathered just now, without the ones placed for a hub. By the index of the creatures: none of the others is looked at.
  defp full_sets(state) do
    settler = hooks(state).settler
    units = Creatures.units_by_creature(state.zone_creatures)

    standing =
      for {creature_id, %{item: item}} <- PathData.settler_nodes(),
          guid <- Map.keys(Map.get(units, creature_id, %{})),
          not is_map_key(settler.resource_nodes, guid),
          do: {item, state.zone_creatures.creatures[guid].entity.position}

    gathered = for {_at, %{spawn: _} = node} <- settler.respawns, do: {node.item, node.place}
    SettlerNodes.full_sets(state.zone_id, standing ++ gathered)
  end

  # The positions of the creatures `ids` (depots) in this zone, by creature id, in the zone's order.
  # Only those are grouped: grouping all of the zone's creatures by creature id (28,000 in zone 51)
  # for each hub, project and pulse cost 11 to 74 ms each on a development host, about 100 ms in
  # production.
  defp depot_positions(state, ids) do
    wanted = MapSet.new(ids)

    state.zone_creatures
    |> Creatures.list()
    |> Enum.filter(&MapSet.member?(wanted, &1.entity.creature_id))
    |> Enum.group_by(& &1.entity.creature_id, & &1.entity.position)
  end

  defp settler_depot(state, guid, info, unit_id, creature_id, 1) do
    case PathData.improvement_groups_for_depot(creature_id) do
      [] ->
        state

      groups ->
        ids = for g <- groups, Settler.tier(g, 0), do: g.id
        h = hooks(state)

        put_in(state, [:player_info, guid, :settler_depot], unit_id)
        |> tap(fn _ ->
          # Every group's state first (built or not), so the window opens on it.
          for hub_id <- groups |> Enum.map(& &1.pathSettlerHubId) |> Enum.uniq(),
              do: send_to(info, status_list(h, hub_id))

          send_to(info, %W.ServerPathSettlerBuildInvoke{
            settler_hub_unit_id: unit_id,
            path_settler_improvement_group_ids: ids
          })

          for g <- groups,
              standing = h.settler.improvements[g.id],
              do: send_to(info, depot_info(unit_id, g, standing))
        end)
    end
  end

  defp settler_depot(state, _guid, _info, _unit_id, _creature_id, _path), do: state

  # A group that needs another standing first (Vendbot 9000 after the Invasion Point) is refused,
  # with its own result, until it does, and told which one: the client's window only closes on a result
  # (BuildMap.lua, SettlerBuildResult), whatever it says.
  defp outpost_ready(state, guid, info, group) do
    if Settler.outpost_ready?(group, hooks(state).settler.improvements, now()) do
      :ok
    else
      Logger.warning(
        "[Path] #{guid} build of group #{group.id} refused: needs group #{group.pathSettlerImprovementGroupIdOutpostRequired} first"
      )

      send_to(info, %W.ServerPathSettlerBuildResult{
        result: Settler.result_refused(),
        path_settler_improvement_group_id: group.id
      })

      send_to(info, ServerChat.system(outpost_line(group)))

      {:refused, state}
    end
  end

  defp outpost_line(group) do
    required =
      PathData.row(:improvement_group, group.pathSettlerImprovementGroupIdOutpostRequired)

    case {text(group.localizedTextIdName), required && text(required.localizedTextIdName)} do
      {name, first} when name != "" and first not in [nil, ""] ->
        "#{name} cannot be built yet: #{first} has to stand first."

      _ ->
        "This improvement cannot be built yet: another one has to stand first."
    end
  end

  @doc """
  ClientPathSettlerImprovementBuildTier: build `tier` of `group_id` at the
  depot the player opened (it must be within reach): costs (`Settler.price/5`)
  from the supply satchel and the bags,
  the improvement stands for a bundle, its spell is cast around the depot,
  the hub mission and civil service tasks advance.
  """
  def build(state, guid, group_id, tier, effect) do
    with %{} = info <- state.player_info[guid],
         %{path: %{active: 1}} <- info,
         depot when is_integer(depot) <- Map.get(info, :settler_depot),
         %{entity: %{position: depot_pos, creature_id: depot_creature}} <-
           Creatures.get(state.zone_creatures, depot, now()),
         %Entity{position: pos} <- state.entities[guid],
         true <- distance(pos, depot_pos) <= @interact_range * 2,
         %{} = group <- PathData.row(:improvement_group, group_id),
         true <- group.creature2IdDepot == depot_creature,
         :ok <- outpost_ready(state, guid, info, group),
         %{} = improvement <- Settler.tier(group, tier),
         %{} = hub <- PathData.row(:settler_hub, group.pathSettlerHubId) do
      # The tier the client was told stands: it keeps it until `settler_tick/3` says it ended.
      standing = with %{tier: t} <- hooks(state).settler.improvements[group.id], do: t
      set = if PlayerPaths.hub_done?(info, hub.id), do: :again, else: :first
      costs = Settler.price(hub, group, tier, standing, set)

      case PlayerPaths.take_items(info, costs) do
        {:ok, info, packets} ->
          state = put_in(state.player_info[guid], info)
          deliver(info, packets)
          built(state, guid, info, depot, depot_pos, group, tier, improvement, effect)

        {:error, reason} ->
          Logger.warning(
            "[Path] #{guid} build of group #{group_id} tier #{tier} refused: #{reason}"
          )

          send_to(info, %W.ServerPathSettlerBuildResult{
            result: Settler.result_refused(),
            path_settler_improvement_group_id: group_id
          })

          state
      end
    else
      {:refused, state} ->
        state

      _ ->
        Logger.warning(
          "[Path] #{guid} build of group #{group_id} tier #{tier} refused: not at its depot"
        )

        with %{} = info <- state.player_info[guid],
             do:
               send_to(info, %W.ServerPathSettlerBuildResult{
                 result: Settler.result_refused(),
                 path_settler_improvement_group_id: group_id
               })

        state
    end
  end

  defp built(state, guid, info, depot, depot_pos, group, tier, improvement, effect) do
    now = now()
    h = hooks(state)
    name = Map.get(info.character, :name) || "Settler"
    standing = Settler.built(h.settler.improvements[group.id], group, tier, now, name)

    state =
      put(state, %{
        h
        | settler: %{
            h.settler
            | improvements: Map.put(h.settler.improvements, group.id, standing)
          }
      })

    Logger.info(
      "[Path] #{guid} built settler improvement #{group.id} tier #{tier} (#{standing.bundles} bundle(s))"
    )

    :telemetry.execute([:bezgelor, :path, :settler, :build], %{count: 1}, %{
      group_id: group.id,
      tier: tier
    })

    send_to(info, %W.ServerPathSettlerBuildResult{
      result: Settler.result_ok(),
      path_settler_improvement_group_id: group.id
    })

    broadcast_status(state, group, standing)
    broadcast_near(state, depot_pos, depot_info(depot, group, standing))

    state = put_up_structure(state, group, tier, depot_pos, Map.get(info.character, :faction_id), effect)

    state = pulse_improvement(state, depot_pos, group, tier, improvement, effect)

    # The builder's hub mission, and civil service tasks at this depot.
    hub_missions =
      for {row, _} <- PlayerPaths.open_missions(info, [Settler.hub_type()]),
          row.objectId == group.pathSettlerHubId,
          do: row.id

    state =
      Enum.reduce(hub_missions, state, fn mission, state ->
        effect.(state, {:path_mission, guid, mission, {:add, Settler.contribution(group, tier)}})
      end)

    Enum.reduce(PlayerPaths.open_missions(info, [Settler.mayor_type()]), state, fn {row, _},
                                                                                   state ->
      Enum.reduce(Settler.mayor_bits(row, depot_pos), state, fn bit, state ->
        effect.(state, {:path_mission, guid, row.id, {:bit, bit}})
      end)
    end)
  end

  # The structure of an improvement beside its depot (`BezgelorWorld.Path.SettlerStructures`): put up
  # when built, replaced when another tier is built, taken down when the improvement ends.
  defp put_up_structure(state, group, tier, depot_pos, faction_id, effect) do
    structures = Map.get(hooks(state).settler, :structures, %{})

    case structures[group.id] do
      %{tier: ^tier} ->
        state

      _ ->
        state = take_down_structure(state, group.id)
        depot_groups = PathData.improvement_groups_for_depot(group.creature2IdDepot)

        {state, guids} =
          group
          |> SettlerStructures.stand(tier, faction_id, depot_groups, depot_pos, state.zone_id)
          |> Enum.reduce({state, []}, fn {creature, position, yaw}, {state, guids} ->
            case spawn(state, creature, position, effect, yaw) do
              {state, nil} -> {state, guids}
              {state, guid} -> {state, [guid | guids]}
            end
          end)

        if guids != [],
          do: Logger.info("[Path] Settler improvement #{group.id} tier #{tier} put up #{length(guids)} unit(s)")

        h = hooks(state)
        structures = Map.put(Map.get(h.settler, :structures, %{}), group.id, %{tier: tier, guids: guids})
        put(state, %{h | settler: Map.put(h.settler, :structures, structures)})
    end
  end

  defp take_down_structure(state, group_id) do
    h = hooks(state)
    structures = Map.get(h.settler, :structures, %{})

    case Map.pop(structures, group_id) do
      {nil, _} ->
        state

      {%{guids: guids}, rest} ->
        state = put(state, %{h | settler: Map.put(h.settler, :structures, rest)})
        Enum.reduce(guids, state, &despawn(&2, &1))
    end
  end

  # Cast an improvement's spell on the players near its depot (an "Aura Buff"). Not a station's, which the
  # station casts on who uses it (`SettlerStructures.cast_by_use?/2`).
  defp pulse_improvement(state, position, group, tier, improvement, effect) do
    spell = Map.get(improvement, :spell4IdDisplay, 0)

    if spell == 0 or SettlerStructures.cast_by_use?(group, tier) do
      state
    else
      cast_near(state, position, spell, effect)
    end
  end

  defp cast_near(state, position, spell, effect) do
    for(
      {g, _} <- state.player_info,
      %Entity{position: p, health: hp} <- [state.entities[g]],
      hp > 0,
      distance(p, position) <= Settler.buff_range(),
      do: g
    )
    |> Enum.reduce(state, fn g, state ->
      effect.(
        state,
        {:player_cast, g, %{spell4_id: spell, target_id: g, user_initiated: false}}
      )
    end)
  end

  defp depot_info(depot, group, standing) do
    %W.ServerPathSettlerAddImprovementInfoToUnit{
      unit_id: depot,
      path_settler_improvement_group_id: group.id,
      remaining_time: max(standing.expires_at - now(), 0),
      owners: Enum.map(standing.owners, &%{owner: &1}),
      improvements: [%{name: text(group.localizedTextIdName), tier: standing.tier}]
    }
  end

  # A group's state for the client. The client never sets a group's tier itself: its object
  # (WildStar64.exe 0x140492ef0, built at load) leaves the tier unset and only these messages
  # write it (0x140618400, 0x1406187e0). Its "none" is -1 (SettlerImprovement:GetImprovements,
  # 0x140681e58, 0x140682053), so a group with no improvement standing is sent as -1; else the
  # build window takes tier 0 as active and shows its button blank (no time left).
  @no_tier 0xFFFF_FFFF

  defp status(group, %{expires_at: at} = standing) do
    if at > now(),
      do: %{
        path_settler_improvement_group_id: group.id,
        tier: standing.tier,
        remaining_time_ms: at - now(),
        bundle_count: standing.bundles
      },
      else: status(group, nil)
  end

  defp status(group, _none),
    do: %{
      path_settler_improvement_group_id: group.id,
      tier: @no_tier,
      remaining_time_ms: 0,
      bundle_count: 0
    }

  # Every improvement group of a hub, built or not.
  defp status_list(h, hub_id) do
    %W.ServerPathSettlerBuildStatusList{
      path_settler_hub_id: hub_id,
      statuses:
        for(
          g <- PathData.improvement_groups(hub_id),
          do: status(g, h.settler.improvements[g.id])
        )
    }
  end

  defp broadcast_status(state, group, standing) do
    packet =
      struct(
        W.ServerPathSettlerBuildStatus,
        Map.put(status(group, standing), :path_settler_hub_id, group.pathSettlerHubId)
      )

    for {_g, %{path: %{active: 1}} = info} <- state.player_info, do: send_to(info, packet)
  end

  # A Settler entering: the standing improvements of its episode's hubs.
  defp send_build_statuses(state, guid, episode, info) do
    h = hooks(state)

    for row <- PathData.episode_missions(episode, Map.get(info.character, :faction_id)),
        row.pathMissionTypeEnum == Settler.hub_type(),
        PathData.improvement_groups(row.objectId) != [],
        do: send_to(state.player_info[guid], status_list(h, row.objectId))

    :ok
  end

  # -- Settler projects (Infrastructure) -------------------------------------------------

  defp spawn_project_nodes(state, row, effect, depots) do
    case Settler.project(row) do
      %{resources: resources, depot: depot} ->
        case Map.get(depots, depot, []) do
          [at | _] ->
            height = &BezgelorData.Terrain.height_at(state.zone_id, &1, &2)

            places =
              for {i, creature, _spell, _max} <- resources,
                  place <- Settler.project_places(depot, at, i, height),
                  do: {creature, {i, place}}

            Enum.reduce(places, state, fn {creature, {i, place}}, state ->
              case spawn(state, creature, place, effect) do
                {state, nil} ->
                  state

                {state, g} ->
                  h = hooks(state)

                  put(state, %{
                    h
                    | settler: %{
                        h.settler
                        | project_nodes: Map.put(h.settler.project_nodes, g, {row.id, i})
                      }
                  })
              end
            end)

          [] ->
            state
        end

      nil ->
        state
    end
  end

  defp project_unit(state, guid, info, unit_id, creature_id, effect) do
    h = hooks(state)

    cond do
      match?({_, _}, h.settler.project_nodes[unit_id]) ->
        {mission, index} = h.settler.project_nodes[unit_id]
        row = PathData.mission(mission)

        with %{resources: resources} <- Settler.project(row),
             {_, _, spell, max} <- Enum.find(resources, fn {i, _, _, _} -> i == index end) do
          stacks = get_in(h.stacks, [guid, mission]) || %{}
          stacks = Map.update(stacks, index, 1, &min(&1 + 1, max))

          state =
            put(state, %{
              h
              | stacks:
                  Map.update(h.stacks, guid, %{mission => stacks}, &Map.put(&1, mission, stacks))
            })

          if spell > 0,
            do:
              effect.(
                state,
                {:player_cast, guid, %{spell4_id: spell, target_id: guid, user_initiated: false}}
              ),
            else: state
        else
          _ -> state
        end

      true ->
        Enum.reduce(
          PlayerPaths.open_missions(info, [Settler.infrastructure_type()]),
          state,
          fn {row, _}, state ->
            case Settler.project(row) do
              %{depot: ^creature_id, count: count} -> turn_in(state, guid, row, count, effect)
              _ -> state
            end
          end
        )
    end
  end

  defp turn_in(state, guid, row, count, effect) do
    h = hooks(state)
    stacks = get_in(h.stacks, [guid, row.id]) || %{}
    delivered = stacks |> Map.values() |> Enum.sum()

    if delivered == 0 do
      state
    else
      done = min(Map.get(h.settler.projects, row.id, 0) + delivered, count)

      state =
        put(state, %{
          h
          | stacks: Map.update(h.stacks, guid, %{}, &Map.delete(&1, row.id)),
            settler: %{h.settler | projects: Map.put(h.settler.projects, row.id, done)}
        })

      percent = done / count

      packet = %W.ServerPathSettlerInfrastructureUpdated{
        path_mission_id: row.id,
        state: if(done >= count, do: 2, else: 1),
        percent_complete: percent
      }

      for {_g, %{path: %{active: 1}} = i} <- state.player_info, do: send_to(i, packet)

      Logger.info(
        "[Path] #{guid} delivered #{delivered} to project #{row.id} (#{round(percent * 100)}%)"
      )

      effect.(state, {:path_mission, guid, row.id, {:add, delivered}})
    end
  end

  # -- Scientist --------------------------------------------------------------------------

  @doc "ClientPathScientistRequestScanbot: summon the scanbot (a passive pet that follows)."
  def request_scanbot(state, guid, profile_id) do
    with %{path: %{active: 2}} = info <- state.player_info[guid],
         nil <- Pets.pet_of(state, guid, @scanbot_spell) do
      profile = Scientist.profile(profile_id)

      state =
        Pets.summon(state, guid, %{
          effect: %{dataBits00: profile.creature2Id, durationTime: 0, passive: true},
          spell4_id: @scanbot_spell
        })

      case Pets.pet_of(state, guid, @scanbot_spell) do
        nil ->
          state

        bot ->
          h = hooks(state)

          send_to(info, %W.ServerPathScientistScanbotState{
            scanbot_unit_id: bot,
            scanbot_cooldown_ms: 0
          })

          :telemetry.execute([:bezgelor, :path, :scientist, :scanbot], %{count: 1}, %{})

          state =
            put(state, %{
              h
              | scanbots:
                  Map.put(h.scanbots, guid, %{
                    unit: bot,
                    profile: profile,
                    scan: nil,
                    ready_at: nil,
                    settled: false,
                    marked: MapSet.new()
                  })
            })

          mark_scannables(state, guid, :all)
      end
    else
      # The path action with the scanbot out dismisses it (live: the same key toggles it).
      _ -> state
    end
  end

  @doc "ClientPathScientistDismissScanbot(PathAction): the scanbot goes."
  def dismiss_scanbot(state, guid) do
    state =
      case Map.get(hooks(state).scanbots, guid) do
        %{scan: %{}} = bot -> end_beam(state, guid, bot, false)
        _ -> state
      end

    h = hooks(state)
    state = put(state, %{h | scanbots: Map.delete(h.scanbots, guid)})

    case state.player_info[guid] do
      %{} = info ->
        send_to(info, %W.ServerPathScientistScanbotState{
          scanbot_unit_id: 0,
          scanbot_cooldown_ms: 0
        })

        Pets.dismiss_spell(state, guid, @scanbot_spell)

      _ ->
        state
    end
  end

  @doc "Unit `unit` has a new life. Its clients lost its scan info with the old one, so it is marked again."
  def respawned(state, unit) do
    h = hooks(state)

    scanbots =
      Map.new(h.scanbots, fn {guid, bot} ->
        {guid, %{bot | marked: MapSet.reject(bot.marked, fn {marked, _marker} -> marked == unit end)}}
      end)

    if scanbots == h.scanbots, do: state, else: put(state, %{h | scanbots: scanbots})
  end

  @doc """
  ClientPathScientistDismissScanbotPathAction (0x015F): the Scan button or key, which the client
  sends only while the scanbot is out (its path action sends the summon, 0x0180, otherwise). The
  bot starts scanning the player's target; only this starts a scan, targeting a unit does not. The
  conditions: in range, not scanned before, an open scan mission wants it, no scan running and the
  cooldown over. The bot stays; with none out, nothing happens.
  """
  def scan_with_scanbot(state, guid, effect) do
    case Map.get(hooks(state).scanbots, guid) do
      %{scan: nil} = bot ->
        if due?(bot.ready_at, now()),
          do: maybe_start_scan(state, guid, bot, now(), effect),
          else: state

      _ ->
        state
    end
  end

  # Tell the scientist which nearby units its open scan missions count (scannable markers), and
  # the lore targets (`Path.LoreScans`: no mission names them); not a unit this visit has scanned.
  # And the units an open quest step scans (`Quest.ScanSteps`), until the step has counted them.
  # The client keeps a unit's scan info only for a unit it has, and loses it with the unit (#1611:
  # handler case 0x1403edbae drops it when its unit lookup 0x3d90d0 fails). So at the summon
  # (`:all`) every unit in view range is marked, and at each tick (`:new`) a unit the player's client
  # has been sent (`CreatureViewers`) and was not marked since is: one that came into view, came
  # back into it, or that a mission opened since counts. A unit can carry several markers (a survey's
  # objective and a raw scan), so what was sent is kept as `{unit, marker}`.
  #
  # Each marked unit is then made scannable (ServerPathScientistUnitScanParameters: the client's
  # 0x1403ded30 sets the unit's scannable word +0x3754 and flags it for the activation rebuild). The
  # Scientist scan activation (entry 89 or 90, 0x140570c90 through 0x140573dc0 and 0x140574b70) needs
  # that word, and a unit whose Creature2 uiFlags has 0x80 with no AnimState prerequisite (the
  # Celestion totems, #1016) is skipped by the mouse pick (0x1403a2290 through 0x14046c6a0) unless
  # it has such a path activation: without it the player could not target it, and a scan takes the
  # target. It goes after the scan info, which the rebuild reads and whose handler rebuilds nothing.
  defp mark_scannables(state, guid, mode) do
    with %{connection: connection} = info <- state.player_info[guid],
         %Entity{position: pos} <- state.entities[guid],
         %{marked: marked} = bot <- Map.get(hooks(state).scanbots, guid) do
      known? = fn unit -> connection in BezgelorWorld.CreatureViewers.viewers(unit) end

      marked =
        if mode == :all, do: MapSet.new(), else: MapSet.filter(marked, &known?.(elem(&1, 0)))

      in_view = Creatures.in_range(state.zone_creatures, pos, 200.0, false, now())
      scannable = scannable_units(state, guid, info, in_view)

      # A unit no scan counts any more (its objective was done with another unit, the mission is
      # complete) is scannable no longer. One that is not among the living in view keeps its mark: a
      # corpse can be scanned.
      living = MapSet.new(in_view, & &1.entity.guid)
      wanted = MapSet.new(scannable)

      done =
        MapSet.filter(marked, fn {unit, _marker} = entry ->
          MapSet.member?(living, unit) and not MapSet.member?(wanted, entry)
        end)

      wanted = MapSet.new(scannable, &elem(&1, 0))

      for unit <- done |> MapSet.new(&elem(&1, 0)) |> MapSet.difference(wanted) do
        send_to(info, %W.ServerPathScientistUnitScanParameters{
          unit_id: unit,
          scan_reward_flags: 0,
          scannable: false
        })
      end

      marked = MapSet.difference(marked, done)

      to_mark =
        for {unit, _marker} = entry <- scannable,
            not MapSet.member?(marked, entry),
            mode == :all or known?.(unit),
            do: entry

      for {unit, marker} <- to_mark do
        send_to(info, marker_packet(unit, marker))

        send_to(info, %W.ServerPathScientistUnitScanParameters{
          unit_id: unit,
          scan_reward_flags: 0,
          scannable: true
        })
      end

      marked = Enum.into(to_mark, marked)
      h = hooks(state)
      put(state, %{h | scanbots: Map.put(h.scanbots, guid, %{bot | marked: marked})})
    else
      _ -> state
    end
  end

  defp marker_packet(unit, {:creature_info, id}),
    do: %W.ServerPathScientistAddCreatureInfoToCreature{
      unit_id: unit,
      path_scientist_creature_info_id: id
    }

  defp marker_packet(unit, {:field_study, id}),
    do: %W.ServerPathScientistAddFieldStudyToCreature{
      unit_id: unit,
      path_scientist_field_study_id: id
    }

  defp marker_packet(unit, {:specimen_survey, id, index}),
    do: %W.ServerPathScientistAddSpecimenSurveyToCreature{
      unit_id: unit,
      path_scientist_specimen_survey_id: id,
      objective_index: index
    }

  # `{unit, marker}` of the units `in_view` a scan would count (`Scientist.marker/2`). What a mission asks of
  # a creature is worked out once for all its units: each asks for the whole Creature2 row.
  defp scannable_units(state, guid, info, in_view) do
    scanned = Map.get(hooks(state).scanned, guid, MapSet.new())
    by_creature = Enum.group_by(in_view, & &1.entity.creature_id)

    missions =
      for {row, progress} <- PlayerPaths.open_missions(info, @scan_types),
          full? <- [Scientist.full?(row, progress)],
          creature_id <- Scientist.targets(row),
          units = Map.get(by_creature, creature_id, []),
          units != [],
          Scientist.open_creature?(row, progress, creature_id, full?),
          marker = Scientist.marker(row, creature_id),
          c <- units,
          Scientist.open_unit?(row, progress, checklist_bit(c), full?),
          not MapSet.member?(scanned, c.entity.guid),
          do: {c.entity.guid, marker}

    lore =
      for c <- in_view,
          %{creature_info: info_id} <- [LoreScans.target(state.zone_id, c.entity.creature_id)],
          not MapSet.member?(scanned, c.entity.guid),
          do: {c.entity.guid, {:creature_info, info_id}}

    quests =
      for c <- in_view,
          info_id = quest_scan(info, c),
          do: {c.entity.guid, {:creature_info, info_id}}

    Enum.uniq(missions ++ lore ++ quests)
  end

  defp settle(state, guid, effect) do
    state = settle_missions(state, guid, effect)
    h = hooks(state)

    case h.scanbots do
      %{^guid => bot} ->
        put(state, %{h | scanbots: Map.put(h.scanbots, guid, %{bot | settled: true})})

      _ ->
        state
    end
  end

  # Complete the player's missions that have all the units of their episode can give
  # (`Scientist.all_held?/3`). Looked at once after the scanbot came out and once after each scan.
  defp settle_missions(state, guid, effect) do
    case state.player_info[guid] do
      %{} = info ->
        for {row, progress} <- PlayerPaths.open_missions(info, Scientist.unit_bound_types()),
            progress.objective_flags != 0,
            Scientist.all_held?(row, progress, episode_units(state, row)),
            reduce: state do
          state ->
            Logger.info("[Path] #{guid} has every bit of mission #{row.id} the world holds")
            effect.(state, {:path_mission, guid, row.id, :complete})
        end

      _ ->
        state
    end
  end

  # The targets of mission `row` that stand in its episode, dead and hidden ones included: `{creature_id,
  # checklist index}`. A unit belongs to the episode of its zone, the one of its spawn or the interior the
  # server puts a player in at its place; one whose zone is not known counts.
  defp episode_units(state, row) do
    units = Creatures.units_by_creature(state.zone_creatures)

    row
    |> Scientist.targets()
    |> Stream.flat_map(fn creature_id ->
      for unit <- Map.keys(Map.get(units, creature_id, %{})),
          do: {creature_id, state.zone_creatures.creatures[unit]}
    end)
    |> Stream.filter(fn {_, c} -> c != nil and in_episode?(state.zone_id, c, row.pathEpisodeId) end)
    |> Stream.map(fn {creature_id, c} -> {creature_id, checklist_bit(c)} end)
    |> Enum.take(Scientist.units_asked(row))
  end

  defp in_episode?(world_id, creature, episode) do
    case Map.get(Map.get(creature, :spawn_def) || %{}, :area_id) do
      area when is_integer(area) and area > 0 ->
        zone_in_episode?(area, episode) or
          zone_in_episode?(interior(world_id, creature.entity.position), episode)

      _ ->
        true
    end
  end

  # (The interior is told from the zone of the client's map, which is not always the capture's area.)
  defp interior(world_id, position) do
    with {:ok, map_zone} <- BezgelorData.ZoneMap.zone_at(world_id, position),
         {:ok, zone} <- BezgelorProtocol.WorldZone.interior_at(world_id, position, map_zone) do
      zone
    else
      _ -> nil
    end
  end

  defp zone_in_episode?(zone, episode),
    do: match?(%{id: ^episode}, PathData.episode_for_zone(2, zone))

  # The scan info unit `creature` carries for an open quest step of the player that has not counted
  # it, or nil (the quest log says what is scanned: a quest taken again scans its units again).
  # A unit scanned with a bar has no bit: the quest's record of used units says that it was counted.
  defp quest_scan(info, %{entity: %{creature_id: creature_id}} = creature) do
    ScanSteps.unit?(creature_id) &&
      not (ScanSteps.bar(creature_id) != nil and
             PlayerQuests.unit_recorded?(info, Creatures.unit_ref(creature, creature_id))) &&
      ScanSteps.open_info(
        Map.get(info, :quests),
        creature_id,
        checklist_bit(creature) || 0
      )
  end

  # The unit's QuestChecklistIdx, as ServerEntityCreate sends it, or nil.
  defp checklist_bit(creature),
    do: Map.get(Map.get(creature, :spawn_def) || %{}, :quest_checklist_idx)

  # A scanbot's tick: mark scannables, start a running scan's beam, finish a scan.
  defp scanbot_tick(state, now, effect) do
    Enum.reduce(hooks(state).scanbots, state, fn {guid, bot}, state ->
      state = if bot.settled, do: state, else: settle(state, guid, effect)
      state = mark_scannables(state, guid, :new)
      bot = Map.get(hooks(state).scanbots, guid, bot)

      cond do
        bot.scan && bot.scan.done_at <= now -> finish_scan(state, guid, bot, now, effect)
        bot.scan && bot.scan.beam == nil -> maybe_start_beam(state, guid, bot, now, effect)
        # A scan starts only on the Scan key or button (`scan_with_scanbot/3`, 0x015F), as live.
        true -> state
      end
    end)
  end

  defp maybe_start_scan(state, guid, bot, now, effect) do
    with %{target: target} = info when is_integer(target) <- state.player_info[guid],
         %Entity{position: pos} <- state.entities[guid],
         %{entity: %{creature_id: creature_id, position: tpos}} = creature <-
           Creatures.get(state.zone_creatures, target, now),
         true <- distance(pos, tpos) <= Scientist.seek_distance(bot.profile),
         true <-
           is_integer(quest_scan(info, creature)) or first_scan?(state, guid, info, creature) do
      h = hooks(state)

      scan = %{
        target: target,
        creature: creature_id,
        bit: checklist_bit(creature),
        done_at: now + Scientist.scan_ms(bot.profile),
        beam: nil
      }

      Logger.debug("[Path] #{guid} scanbot scanning #{target} (creature #{creature_id})")
      bot = %{bot | scan: scan}
      state = put(state, %{h | scanbots: Map.put(h.scanbots, guid, bot)})

      # The bot flies to the unit it scans (retail: it hovers beside it while the beam plays)
      # and comes back when the scan ends (`end_beam/4`).
      state
      |> Pets.hold_spot(guid, bot.unit, Scientist.scan_spot(tpos, pos))
      |> maybe_start_beam(guid, bot, now, effect)
    else
      _ -> state
    end
  end

  # The scan's look (#1297): once the bot is within the profile's scanAOERange of the unit, it casts
  # the scanbot scan visual on it (`Scientist.scan_visual_spell/0`), sent as a cast with no effect
  # (ServerSpellStart) to the players near the bot. `end_beam/4` ends it (ServerSpellGo with the unit
  # as target, then ServerSpellFinish). Nothing of the scan's outcome depends on it.
  defp maybe_start_beam(state, guid, %{scan: %{beam: nil} = scan} = bot, now, effect) do
    with %{entity: %{position: bot_pos}} <- Creatures.get(state.zone_creatures, bot.unit, now),
         %{entity: %{position: tpos}} <- Creatures.get(state.zone_creatures, scan.target, now),
         true <- distance(bot_pos, tpos) <= Scientist.scan_reach(bot.profile) do
      id = rem(System.unique_integer([:positive, :monotonic]) - 1, 0xFFFFFFFF) + 1
      yaw = Scientist.yaw_towards(bot_pos, tpos)

      broadcast_near(state, bot_pos, %W.ServerSpellStart{
        server_unique_id: id,
        spell4_id: Scientist.scan_visual_spell(),
        caster_id: bot.unit,
        primary_target_id: scan.target,
        field_position: tpos,
        yaw: yaw,
        initial_positions: [%{unit_id: bot.unit, position: bot_pos, yaw: yaw}],
        telegraph_positions: [],
        user_initiated_spell_cast: false
      })

      h = hooks(state)
      bot = %{bot | scan: %{scan | beam: {id, bot_pos, tpos}}}

      state
      |> put(%{h | scanbots: Map.put(h.scanbots, guid, bot)})
      |> open_bar(guid, bot, now, effect)
    else
      _ -> state
    end
  end

  defp maybe_start_beam(state, _guid, _bot, _now, _effect), do: state

  # A unit whose scan is a bar (`ScanSteps.bar/1`): the player casts the unit's own activate spell on it as the beam
  # starts, and the beam lasts the scan's whole time from then on, so that it does not end before the bar.
  defp open_bar(state, guid, %{scan: scan} = bot, now, effect) do
    case ScanSteps.bar(scan.creature) do
      nil ->
        state

      spell ->
        h = hooks(state)
        bot = %{bot | scan: %{scan | done_at: now + Scientist.scan_ms(bot.profile)}}

        state
        |> put(%{h | scanbots: Map.put(h.scanbots, guid, bot)})
        |> effect.(
          {:player_cast, guid, %{spell4_id: spell, target_id: scan.target, user_initiated: false}}
        )
    end
  end

  # End the scan's look and send the bot back to its owner. `done?`: the scan ran to its end (the
  # cast goes off on the unit, its glow plays) rather than stopping (the bot dismissed).
  defp end_beam(state, guid, %{scan: scan} = bot, done?) do
    case scan do
      %{beam: {id, at, target_at}} ->
        if done?,
          do:
            broadcast_near(state, at, %W.ServerSpellGo{
              server_unique_id: id,
              primary_destination: target_at,
              target_infos: [
                %{
                  unit_id: scan.target,
                  target_flags: 0x6,
                  instance_count: 1,
                  combat_result: 2,
                  effects: []
                }
              ],
              initial_positions: [],
              telegraph_positions: []
            })

        broadcast_near(state, at, %W.ServerSpellFinish{server_unique_id: id})

      _ ->
        :ok
    end

    Pets.hold_spot(state, guid, bot.unit, nil)
  end

  # A unit this visit has not scanned that an open scan mission counts, or a lore target.
  defp first_scan?(
         state,
         guid,
         info,
         %{entity: %{guid: unit, creature_id: creature_id}} = creature
       ) do
    not MapSet.member?(Map.get(hooks(state).scanned, guid, MapSet.new()), unit) and
      (scan_missions(info, creature_id, checklist_bit(creature)) != [] or
         LoreScans.target?(state.zone_id, creature_id))
  end

  defp scan_missions(info, creature_id, unit_bit) do
    for {row, progress} <- PlayerPaths.open_missions(info, @scan_types),
        step = Scientist.scan_step(row, progress, creature_id, unit_bit),
        do: {row, step}
  end

  defp finish_scan(state, guid, bot, now, effect) do
    state = end_beam(state, guid, bot, true)
    h = hooks(state)
    lore = LoreScans.target(state.zone_id, bot.scan.creature)
    repeatable? = match?(%{repeatable: true}, lore)

    # A repeatable lore target (a raw scan that renews its buff) stays scannable.
    scanned =
      if repeatable?,
        do: h.scanned,
        else:
          Map.update(
            h.scanned,
            guid,
            MapSet.new([bot.scan.target]),
            &MapSet.put(&1, bot.scan.target)
          )

    cooldown = Scientist.cooldown_ms(bot.profile)

    # Scanned, it is no longer scannable: a later step that scans it marks it again.
    marked =
      if repeatable?,
        do: bot.marked,
        else: MapSet.reject(bot.marked, fn {unit, _marker} -> unit == bot.scan.target end)

    state =
      put(state, %{
        h
        | scanned: scanned,
          scanbots:
            Map.put(h.scanbots, guid, %{
              bot
              | scan: nil,
                ready_at: now + cooldown,
                settled: false,
                marked: marked
            })
      })

    case state.player_info[guid] do
      %{} = info ->
        send_to(info, %W.ServerPathScientistScanbotState{
          scanbot_unit_id: bot.unit,
          scanbot_cooldown_ms: cooldown
        })

        send_to(info, %W.ServerPathScientistUnitScanParameters{
          unit_id: bot.scan.target,
          scan_reward_flags: 0,
          scannable: repeatable?
        })

        Logger.info("[Path] #{guid} scanned #{bot.scan.target} (creature #{bot.scan.creature})")

        :telemetry.execute([:bezgelor, :path, :scientist, :scan], %{count: 1}, %{
          creature_id: bot.scan.creature
        })

        state =
          Enum.reduce(scan_missions(info, bot.scan.creature, bot.scan.bit), state, fn {row, step},
                                                                                      state ->
            state = effect.(state, {:path_mission, guid, row.id, step})

            case Scientist.scan_buff(row) do
              nil ->
                state

              spell ->
                {spell, target} = Scientist.buff_cast(spell, guid, bot.scan.target)

                effect.(
                  state,
                  {:player_cast, guid,
                   %{spell4_id: spell, target_id: target, user_initiated: false}}
                )
            end
          end)

        # A lore target's own scan info buff (PathScientistCreatureInfo.spell4IdBuff00: a raw scan's).
        state =
          case lore && Scientist.info_buff(lore.creature_info) do
            spell when is_integer(spell) ->
              {spell, target} = Scientist.buff_cast(spell, guid, bot.scan.target)

              effect.(
                state,
                {:player_cast, guid,
                 %{spell4_id: spell, target_id: target, user_initiated: false}}
              )

            _ ->
              state
          end

        # A scripted achievement the scan awards (`Progress.ScriptedAwards.for_scan/2`), then the scanned
        # unit's scripts (`on_activate(player, unit, :scan, ctx)`): a lore target's report.
        for id <- BezgelorWorld.Progress.ScriptedAwards.for_scan(state.zone_id, bot.scan.creature),
            %{character: %{id: cid}} <- [info],
            do: BezgelorWorld.Progress.publish(cid, {:scripted_grant, id})

        effect.(state, {:unit_scanned, guid, bot.scan.target})

      _ ->
        state
    end
  end

  defp datacube(state, guid, info, creature_id, effect) do
    case PathData.datacube_for_creature(creature_id) do
      nil ->
        state

      datacube ->
        h = hooks(state)
        found = Map.get(h.datacubes, guid, MapSet.new())

        state =
          Enum.reduce(
            PlayerPaths.open_missions(info, [Scientist.datacube_type()]),
            state,
            fn {row, _}, state ->
              case Scientist.datacube_step(row, creature_id, found) do
                nil -> state
                step -> effect.(state, {:path_mission, guid, row.id, step})
              end
            end
          )

        h = hooks(state)
        put(state, %{h | datacubes: Map.put(h.datacubes, guid, MapSet.put(found, datacube))})
    end
  end

  defp experiment(state, guid, info, unit_id, creature_id) do
    with experiment when is_integer(experiment) <-
           PathData.experimentation_for_creature(creature_id),
         [_ | _] <-
           for(
             {row, _} <- PlayerPaths.open_missions(info, [Scientist.experimentation_type()]),
             row.objectId == experiment,
             do: row
           ),
         [_ | _] = code <- Scientist.experiment_code(experiment) do
      h = hooks(state)

      send_to(info, %W.ServerPathScientistExperimentationInvoke{
        unit_id: unit_id,
        current_pattern: Scientist.code_bytes(code)
      })

      put(state, %{h | experiments: Map.put(h.experiments, guid, {experiment, code})})
    else
      _ -> state
    end
  end

  @doc """
  ClientPathMissionAttemptScientistExperimentation: the client sends it only when
  an attempt matches the whole code (0x140619220 scores attempts itself), so
  choices equal to the code the player was given complete the experiment; any
  other choices are refused.
  """
  def attempt_experiment(state, guid, choices, effect) do
    h = hooks(state)

    with {experiment, code} <- Map.get(h.experiments, guid),
         true <- choices == Scientist.code_bytes(code),
         %{} = info <- state.player_info[guid] do
      state = put(state, %{h | experiments: Map.delete(h.experiments, guid)})

      Enum.reduce(
        PlayerPaths.open_missions(info, [Scientist.experimentation_type()]),
        state,
        fn {row, _}, state ->
          if row.objectId == experiment,
            do: effect.(state, {:path_mission, guid, row.id, :complete}),
            else: state
        end
      )
    else
      false ->
        Logger.warning("[Path] #{guid} sent experiment choices that are not its code; refused")
        state

      _ ->
        state
    end
  end

  # -- Explorer -----------------------------------------------------------------------------

  @doc """
  ClientPathExplorerProgressReport: the player says it reached node `index` of
  `mission` (explorer areas, vistas, scout caches): checked against where it
  is. The client reports no other type (0x56fc9c and 0x57017e look for 3, 15
  and 27), so another mission's report does nothing.
  """
  def progress_report(state, guid, mission, index, effect) do
    with %{} = info <- state.player_info[guid],
         %Entity{position: pos} <- state.entities[guid],
         {row, progress} <-
           Enum.find(
             PlayerPaths.open_missions(info, Explorer.node_types()),
             fn {r, _} -> r.id == mission end
           ) do
      if index in Explorer.reached(row, progress, pos) do
        state = forget_nodes(state, guid)
        effect.(state, {:path_mission, guid, mission, {:bit, index}})
      else
        Logger.warning(
          "[Path] #{guid} reported node #{index} of mission #{mission} away from it; refused"
        )

        state
      end
    else
      _ ->
        Logger.warning(
          "[Path] #{guid} reported mission #{mission}, which it doesn't have open or which has no nodes; refused"
        )

        state
    end
  end

  @doc """
  ClientPathExplorerPowerMapProgress: the player pressed Start (or the path action key) at the start of a TRACKING
  mission. The run is the map's script (`BezgelorWorld.Scripts.PathTracking`), which checks the press. Only that
  script is told: a client can send this in any world, and many map scripts take no such signal.
  """
  def start_tracking(state, guid, power_map, effect) do
    key = {:map, PathTracking, {:path_tracking, state.zone_id}}
    ScriptHooks.signal(state, key, {:path_tracking, :start}, {guid, power_map}, effect)
  end

  # Scavenger hunts: the start creature, then clue units (activate or kill).
  defp hunt_unit(state, guid, info, _unit_id, creature_id, how, effect) do
    hunts = PlayerPaths.open_missions(info, [Explorer.hunt_type()])

    Enum.reduce(hunts, state, fn {row, progress}, state ->
      started? = Missions.hunt_started?(progress)
      hunt = Explorer.hunt(row)

      cond do
        (not started? and how == :activate and hunt) && hunt.creature2IdStart == creature_id ->
          Logger.info("[Path] #{guid} started scavenger hunt #{row.id}")

          state
          |> effect.({:path_mission, guid, row.id, :start})
          |> send_clues(guid, info, row, progress)

        started? ->
          case Enum.find(Explorer.clues(row), fn {i, clue} ->
                 not Missions.bit?(progress, i) and Explorer.clue_kind(clue) == how and
                   creature_id in Explorer.clue_creatures(clue)
               end) do
            {index, clue} -> solve_clue(state, guid, info, row, index, clue, effect)
            nil -> state
          end

        true ->
          state
      end
    end)
  end

  # The client keeps no clue between visits: the hunts started in an earlier one are sent again, once a visit.
  defp resume_hunts(state, guid, info) do
    sent = Map.get(hooks(state).hunts, guid, MapSet.new())

    for {row, progress} <- PlayerPaths.open_missions(info, [Explorer.hunt_type()]),
        Missions.hunt_started?(progress),
        not MapSet.member?(sent, row.id),
        reduce: state,
        do: (state -> send_clues(state, guid, info, row, progress))
  end

  defp send_clues(state, guid, info, row, progress) do
    h = hooks(state)

    sent =
      for {index, clue} <- Explorer.clues(row), not Missions.bit?(progress, index), reduce: %{} do
        sent ->
          case Explorer.clue_kind(clue) do
            :dig ->
              send_to(info, %W.ServerPathExplorerScavengerHuntClueAddWorldLocation{
                world_location2_id: Map.get(clue, :worldLocation2IdMiniMap, 0),
                path_explorer_scavenger_clue_id: clue.id
              })

              sent

            _ ->
              creatures = Explorer.clue_creatures(clue)

              units =
                for c <- Creatures.list(state.zone_creatures),
                    c.entity.creature_id in creatures,
                    do: c.entity.guid

              units = Enum.take(units, 64)

              send_to(info, %W.ServerPathExplorerScavengerHuntClueAddUnitList{
                path_explorer_scavenger_clue_id: clue.id,
                unit_ids: units
              })

              Map.put(sent, clue.id, units)
          end
      end

    put(state, %{
      h
      | hunts: Map.update(h.hunts, guid, MapSet.new([row.id]), &MapSet.put(&1, row.id)),
        hunt_units: Map.update(h.hunt_units, guid, sent, &Map.merge(&1, sent))
    })
  end

  @doc "The units sent to the player as clues of its started scavenger hunts (prerequisite 171)."
  def hunt_units(state, guid),
    do: hooks(state).hunt_units |> Map.get(guid, %{}) |> Map.values() |> Enum.concat() |> MapSet.new()

  defp solve_clue(state, guid, info, row, index, clue, effect) do
    Logger.info("[Path] #{guid} solved clue #{index} of scavenger hunt #{row.id}")

    send_to(info, %W.ServerPathExplorerScavengerHuntClueRemoveByClueId{
      path_explorer_scavenger_clue_id: clue.id
    })

    h = hooks(state)
    state = put(state, %{h | hunt_units: Map.replace_lazy(h.hunt_units, guid, &Map.delete(&1, clue.id))})

    effect.(state, {:path_mission, guid, row.id, {:bit, index}})
  end

  @doc """
  ClientCastPathExplorerSearching: digging for a clue where the player stands. The client names the clue; one dig solves
  one open clue. The client's dig is a cast of its Searching spell (`cast`: its cast id and radius band, nil when no
  client asked), so a dig that finds nothing is refused as a cast is, with the client's own line "Invalid position".
  """
  def search(state, guid, clue_id, cast, effect) do
    with %{} = info <- state.player_info[guid],
         %Entity{position: pos} <- state.entities[guid],
         [{row, index, clue} | _] <-
           for(
             {row, progress} <- PlayerPaths.open_missions(info, [Explorer.hunt_type()]),
             Missions.hunt_started?(progress),
             {index, clue} <- Explorer.clues(row),
             clue_id in [0, clue.id],
             Explorer.clue_kind(clue) == :dig,
             not Missions.bit?(progress, index),
             %{} = site <- [Explorer.dig_site(clue)],
             Explorer.at_dig?(site, pos),
             do: {row, index, clue}
           ) do
      solve_clue(state, guid, info, row, index, clue, effect)
    else
      _ ->
        refuse_search(state.player_info[guid], cast)
        state
    end
  end

  defp refuse_search(_info, nil), do: :ok

  defp refuse_search(info, {client_cast_id, band}) do
    send_to(info, %W.ServerSpellCastResult{
      client_spell_cast_unique_id: client_cast_id,
      spell4_id: Explorer.search_spell(band),
      cast_result: @invalid_position
    })
  end

  defp door(state, guid, info, creature_id, effect) do
    Enum.reduce(PlayerPaths.open_missions(info, [Explorer.door_type()]), state, fn {row, _},
                                                                                   state ->
      if creature_id in Explorer.door_creatures(row) and Explorer.door_by_entrance?(row, creature_id),
        do: effect.(state, {:path_mission, guid, row.id, :complete}),
        else: state
    end)
  end

  @doc """
  A path mission request from the player's client or a GM command
  (`BezgelorWorld.Zone.Instance.path_mission/3`): `{:progress_report, mission,
  index}`, `{:start_tracking, power_map}`, `{:search, clue_id, client_cast_id, radius_band}` (or
  `{:search, clue_id}`, a dig that is no cast of a client),
  `{:request_scanbot, profile}`, `:dismiss_scanbot`, `:scan_with_scanbot`, `{:attempt_experiment, choices}`,
  `{:build_tier, group, tier}`, `{:start_holdout, mission}`, `{:cancel_holdout, mission}`.
  """
  def client(state, guid, request, effect) do
    case request do
      {:progress_report, mission, index} ->
        progress_report(state, guid, mission, index, effect)

      {:start_tracking, power_map} ->
        start_tracking(state, guid, power_map, effect)

      {:search, clue_id} ->
        search(state, guid, clue_id, nil, effect)

      {:search, clue_id, client_cast_id, band} ->
        search(state, guid, clue_id, {client_cast_id, band}, effect)

      {:request_scanbot, profile} ->
        toggle_scanbot(state, guid, profile)

      :dismiss_scanbot ->
        dismiss_scanbot(state, guid)

      :scan_with_scanbot ->
        scan_with_scanbot(state, guid, effect)

      {:attempt_experiment, choices} ->
        attempt_experiment(state, guid, choices, effect)

      {:build_tier, group, tier} ->
        build(state, guid, group, tier, effect)

      {:start_holdout, mission} ->
        start_holdout(state, guid, mission, nil, effect)

      {:cancel_holdout, mission} ->
        ScriptHooks.signal(state, {:path_holdout, mission}, :cancel, nil, effect)

      other ->
        Logger.warning("[Path] Unknown path mission request #{inspect(other)}")
        state
    end
  end

  # The scanbot key toggles it.
  defp toggle_scanbot(state, guid, profile) do
    state = drop_lost_scanbots(state)

    if Map.has_key?(hooks(state).scanbots, guid),
      do: dismiss_scanbot(state, guid),
      else: request_scanbot(state, guid, profile)
  end

  # A scanbot whose unit is no longer one of its owner's pets (death dismisses them all, as does
  # any other way `Pets` removes it) goes, and the owner's client is told it has none.
  defp drop_lost_scanbots(state) do
    Enum.reduce(hooks(state).scanbots, state, fn {guid, bot}, state ->
      if Map.has_key?(get_in(state.player_info, [guid, :pets]) || %{}, bot.unit),
        do: state,
        else: dismiss_scanbot(state, guid)
    end)
  end

  # ---------------------------------------------------------------------------
  # The tick (every creature tick; works once a second)

  @doc "Scanbot scans, improvement expiry and buff pulses, resource node respawns."
  def tick(state, now, effect) do
    h = hooks(state)

    if not due?(h.next_tick, now) do
      state
    else
      state = put(state, %{h | next_tick: now + @tick_ms})

      state
      |> drop_lost_scanbots()
      |> scanbot_tick(now, effect)
      |> settler_tick(now, effect)
    end
  end

  defp settler_tick(state, now, effect) do
    h = hooks(state)
    s = h.settler

    {due, waiting} = Enum.split_with(s.respawns, fn {at, _} -> at <= now end)
    state = put(state, %{h | settler: %{s | respawns: waiting}})

    state =
      Enum.reduce(due, state, fn {_, node}, state ->
        spawn_resource_node(state, node, effect)
      end)

    h = hooks(state)

    {standing, expired} =
      Enum.split_with(h.settler.improvements, fn {_id, imp} -> imp.expires_at > now end)

    for {id, _} <- expired, do: Logger.info("[Path] Settler improvement #{id} expired")
    state = put(state, %{h | settler: %{h.settler | improvements: Map.new(standing)}})
    state = Enum.reduce(expired, state, fn {id, _}, state -> take_down_structure(state, id) end)

    # The client keeps a group's tier until told otherwise: an ended improvement is "none" again.
    for {id, _} <- expired,
        %{} = group <- [PathData.row(:improvement_group, id)],
        do: broadcast_status(state, group, nil)

    if due?(h.settler.next_pulse, now) and standing != [] do
      h = hooks(state)
      state = put(state, %{h | settler: %{h.settler | next_pulse: now + Settler.buff_pulse_ms()}})

      depots =
        depot_positions(state, for({id, _} <- standing, group = PathData.row(:improvement_group, id), do: group.creature2IdDepot))

      Enum.reduce(standing, state, fn {id, imp}, state ->
        with %{} = group <- PathData.row(:improvement_group, id),
             %{} = improvement <- Settler.tier(group, imp.tier),
             [pos | _] <- Map.get(depots, group.creature2IdDepot, []) do
          pulse_improvement(state, pos, group, imp.tier, improvement, effect)
        else
          _ -> state
        end
      end)
    else
      state
    end
  end

  # ---------------------------------------------------------------------------
  # Portal / GM view

  @doc "Zone-wide path state for the portal: standing improvements, projects, running holdouts."
  def summary(state) do
    h = hooks(state)
    now = now()

    %{
      improvements:
        for(
          {id, imp} <- h.settler.improvements,
          do: %{
            group_id: id,
            tier: imp.tier,
            bundles: imp.bundles,
            owners: imp.owners,
            remaining_ms: max(imp.expires_at - now, 0)
          }
        ),
      projects: h.settler.projects,
      resource_nodes: map_size(h.settler.resource_nodes),
      scanbots: map_size(h.scanbots),
      holdouts:
        for(
          %{key: {:path_holdout, m}} <- ScriptHooks.scripts(state).instances |> Map.values(),
          do: m
        )
    }
  end

  # ---------------------------------------------------------------------------

  defp spawn(state, creature_id, position, effect, yaw \\ 0.0)

  defp spawn(state, creature_id, {x, y, z}, effect, yaw) do
    spawn_unit(state, %{creature_id: creature_id, position: [x, y, z], rotation: {yaw, 0.0, 0.0}}, effect)
  end

  defp spawn_unit(state, spawn_def, effect) do
    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
      {{:ok, guid}, cs} ->
        state = effect.(%{state | zone_creatures: cs}, {:introduce_creature, guid})
        {state, guid}

      {{:error, reason}, _} ->
        Logger.warning("[Path] Spawn of #{spawn_def.creature_id} failed: #{inspect(reason)}")
        {state, nil}
    end
  end

  defp despawn(state, guid),
    do: %{
      state
      | zone_creatures: Creatures.remove(state.zone_creatures, guid),
        creature_casters: Map.delete(state.creature_casters, guid)
    }

  defp send_to(%{connection: connection}, %module{} = packet) when is_pid(connection) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
  end

  defp send_to(_info, _packet), do: :ok

  defp deliver(%{connection: connection}, packets) when is_pid(connection) do
    for %module{} = p <- packets do
      {:ok, writer} = module.write(p, PacketWriter.new())
      Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
    end
  end

  defp deliver(_info, _packets), do: :ok

  defp broadcast_near(state, position, packet) do
    for {g, info} <- state.player_info,
        %Entity{position: p} <- [state.entities[g]],
        distance(p, position) <= 200.0,
        do: send_to(info, packet)

    :ok
  end

  defp text(id) do
    case BezgelorData.get_text(id) do
      {:ok, t} -> t
      :error -> ""
    end
  rescue
    _ -> ""
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  defp now, do: System.monotonic_time(:millisecond)

  # Is a time (monotonic ms, possibly negative; nil: never set) due?
  defp due?(nil, _now), do: true
  defp due?(at, now), do: at <= now
end
