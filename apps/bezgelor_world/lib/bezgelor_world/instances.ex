defmodule BezgelorWorld.Instances do
  @moduledoc """
  Instanced maps (foundation F4): which zone instance of an instanced world a
  player enters, map locks and lockouts, resets, leaving.

  The connection-side API (it runs in the player's connection process, like
  `BezgelorProtocol.Teleport`); the realm-wide state is kept by
  `BezgelorWorld.Instances.Manager` and the rules are `Instances.Rules`. Open
  worlds have one zone instance (instance 1) and need none of this.

  ## Entering

  Every way in goes through `BezgelorProtocol.Teleport.teleport_to/2`, which
  asks `destination/2` for the zone instance: an instance portal
  (`portal_interact/2` and the game mode dialog, `set_settings/2`), the GM
  command `/c instance enter`, the admin portal, a script. The Manager picks or
  creates the instance for the player's group or the player (NF
  `ContentInstancedMap.GetMapLock`), and the player's open-world position
  becomes its return location (`characters`' `character_instance_returns`).
  Logging in inside an instance puts the player back in it while it exists
  and they may enter it (`login_spawn/2`), else at the return location.

  ## Leaving

  The exit portal, `/c instance leave`, a reset by a GM, or the end of a pending
  removal (no longer in the instance's group) teleport the player to the
  return location (`exit_instance/2`). Logging out keeps the player's place
  for `Rules.relog_grace_ms/0`; an empty instance unloads after
  `Rules.empty_unload_ms/0`.
  """

  @compile {:no_warn_undefined, [BezgelorProtocol.Teleport]}

  alias BezgelorData.Store
  alias BezgelorWorld.Housing.PlotReturn
  alias BezgelorWorld.Instances.{Manager, Rules}
  alias BezgelorWorld.{LevelScaling, LiveEvents}
  alias BezgelorWorld.LiveEvents.SafeSpots

  alias BezgelorProtocol.Packets.World.{
    ServerGenericError,
    ServerHideInstanceGameModeDialog,
    ServerInstanceResetResult,
    ServerPendingWorldRemovalCancel,
    ServerRaidInfoResponse,
    ServerShowInstanceGameModeDialog
  }

  require Logger

  @open_world 1

  # InteractionType.InstancePortal (NexusForever InteractionType 0x24).
  @interaction_instance_portal 0x24

  # InstancePortal.tbl instancePortalTypeEnum: 0 opens the game mode dialog
  # (dungeons, adventures); 1 transports straight in; 2 and 3 lead out.
  @portal_dialog 0
  @portal_exits [2, 3]

  @errors %{
    instance_not_found: 0x58,
    limit_exceeded: 0x6E,
    encounter_in_progress: 0x73,
    full: 0x74,
    not_in_group: 0x81,
    different_saved_instance: 0x82,
    in_use: 0x83,
    wrong_level: 0x85,
    # A closed live event's world (BezgelorWorld.LiveEvents): the client's "instance not found".
    event_closed: 0x58
  }

  @doc "InteractionType.InstancePortal."
  def interaction_type, do: @interaction_instance_portal

  @doc "Is `world_id` instanced?"
  defdelegate instanced?(world_id), to: Rules

  @doc "The GenericError code for an entry refusal, or nil."
  @spec error_code(atom()) :: non_neg_integer() | nil
  def error_code(reason), do: Map.get(@errors, reason)

  # -- occupancy ---------------------------------------------------------------------

  @doc """
  The player on `connection` is now in zone instance `zone_key` (world entry).
  """
  @spec entered({non_neg_integer(), non_neg_integer()}, non_neg_integer(), pid()) :: :ok
  def entered({_world_id, @open_world}, _character_id, _connection), do: :ok

  def entered(zone_key, character_id, connection),
    do: Manager.cast({:entered, zone_key, character_id, connection})

  @doc "The player left zone instance `zone_key` (teleport, logout, disconnect)."
  @spec left({non_neg_integer(), non_neg_integer()} | nil, non_neg_integer() | nil, atom()) :: :ok
  def left(nil, _character_id, _reason), do: :ok
  def left(_zone_key, nil, _reason), do: :ok
  def left({_world_id, @open_world}, _character_id, _reason), do: :ok

  def left(zone_key, character_id, reason),
    do: Manager.cast({:left, zone_key, character_id, reason})

  @doc """
  The run of zone instance `zone_key` has ended (an expedition of a housing plot, won or lost): players in it stay as long as
  they like, and once it is empty the owner's next entry makes a new instance, which counts to the creation limit.
  """
  @spec finished({non_neg_integer(), non_neg_integer()}) :: :ok
  def finished({_world_id, @open_world}), do: :ok
  def finished(zone_key), do: Manager.cast({:finished, zone_key})

  @doc "Release the old connection's place on a login in another zone."
  @spec replaced({non_neg_integer(), non_neg_integer()}, non_neg_integer(), pid()) :: :ok
  def replaced({_world_id, @open_world}, _character_id, _connection), do: :ok

  def replaced(zone_key, character_id, connection),
    do: Manager.cast({:replaced, zone_key, character_id, connection})

  @doc """
  Make sure the zone process of a known instance runs (world entry): `{:ok,
  pid}`, or `{:error, :instance_not_found}` when the Manager doesn't know it.
  """
  @spec ensure_running({non_neg_integer(), non_neg_integer()}) :: {:ok, pid()} | {:error, atom()}
  def ensure_running(zone_key) do
    case BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone_key) do
      pid when is_pid(pid) -> {:ok, pid}
      nil -> Manager.call({:ensure, zone_key})
    end
  end

  @doc """
  The player logs out (connection process, `Connection.leave_world/1`): inside
  an instance its place is remembered for a relog.
  """
  @spec logged_out(map()) :: :ok
  def logged_out(session) do
    # A reload has removed the unit but kept its place in the same instance.
    zone = session[:zone_key] || get_in(session, [:pending_teleport, :held_zone])

    with {_world_id, instance_id} = key when instance_id != @open_world <- zone,
         cid when is_integer(cid) <- session[:character_id] do
      safe_db(fn -> BezgelorDb.Instances.mark_logout(cid, key) end)
      left(key, cid, :logout)
    end

    :ok
  end

  # -- entering ----------------------------------------------------------------------

  @doc """
  The zone instance a teleport to `location` goes to (in the connection
  process). `location` may carry `:instance` options: `difficulty`,
  `prime_level`, `rally`, `instance_id` (a GM's choice), `bypass_limit`,
  `fresh` (a new instance even when the owner has one of the world running, or
  is in it: a tester starting over), `defeated` (the encounters a new instance
  starts without), and `position: :entrance` for the instance's start. Returns the location with
  `:instance_id` and `:instance` (the settings for ServerInstanceSettings),
  or `{:error, reason}`.
  """
  @spec destination(map(), map()) :: {:ok, map()} | {:error, atom()}
  def destination(session, location) do
    world_id = location.world_id
    opts = Map.get(location, :instance) || %{}

    cond do
      not Rules.instanced?(world_id) ->
        # Off a place the live events' decoration takes up (LiveEvents.SafeSpots).
        {:ok, location |> Map.merge(%{instance_id: @open_world, instance: nil}) |> SafeSpots.arrival()}

      # A live event's own world while the event is off.
      not LiveEvents.world_open?(world_id) ->
        {:error, :event_closed}

      # A teleport within the instance the player is in (a spell, a GM
      # moving them): the same instance. An entrance asked for by the player (`!instance enter` again after
      # a log in back into the run) is resolved to that instance's start, not left unresolved, which was
      # refused with instance_invalid_destination and no move. A destination that names an owner (a
      # residence: a visit to another house, Take me home) is another instance, even in the same world.
      session[:world_id] == world_id and (session[:instance_id] || 1) != @open_world and
        not Map.has_key?(opts, :instance_id) and not Map.has_key?(opts, :owner) and
          not Map.get(opts, :fresh, false) ->
        if location[:position] == :entrance do
          enter(session, location, Map.put(opts, :instance_id, session[:instance_id]))
        else
          {:ok, Map.merge(location, %{instance_id: session[:instance_id], instance: session[:instance_settings]})}
        end

      true ->
        enter(session, location, opts)
    end
  end

  defp enter(session, location, opts) do
    cid = session[:character_id]
    world_id = location.world_id
    difficulty = Rules.difficulty(Map.get(opts, :difficulty, 0))
    kind = Rules.kind(world_id)
    # A tutorial, and any instance of one player (a Wurm Tunnel), is the player's own, grouped or not.
    group_id = if Rules.solo?(world_id), do: nil, else: BezgelorWorld.Group.Manager.group_id(cid)

    req = %{
      character_id: cid,
      group_id: group_id,
      world_id: world_id,
      kind: kind,
      difficulty: difficulty,
      prime_level: Map.get(opts, :prime_level, 0),
      rally: Map.get(opts, :rally, false) or LevelScaling.expedition_rally?(kind, difficulty, world_id),
      max_players: Rules.max_players(world_id),
      lockout: Rules.lockout_period(world_id),
      instance_id: Map.get(opts, :instance_id),
      bypass_limit: Map.get(opts, :bypass_limit, false),
      fresh: Map.get(opts, :fresh, false),
      defeated: Map.get(opts, :defeated),
      # (an expedition of a housing plot: at its players' level, `Housing.Expeditions`)
      level: run_level(world_id, cid, group_id),
      saved: saved(cid, world_id, difficulty)
    }

    # A residence's instance is keyed by the residence (BezgelorWorld.Housing).
    req = BezgelorWorld.Housing.instance_request(req, opts)

    case Manager.call({:resolve, req}) do
      {:ok, instance} ->
        {:ok, located(location, instance)}

      {:error, _} = error ->
        error
    end
  end

  defp run_level(world_id, cid, group_id) do
    if Rules.party_levels(world_id) do
      members = if group_id, do: Enum.uniq([cid | BezgelorWorld.Group.Manager.members(cid)]), else: [cid]

      levels =
        for id <- members,
            %{level: level} when is_integer(level) <- [safe_db(fn -> BezgelorDb.Characters.get_character(id) end)],
            do: level

      BezgelorWorld.Housing.Expeditions.run_level(world_id, levels)
    end
  end

  defp saved(cid, world_id, difficulty) do
    case safe_db(fn -> BezgelorDb.Instances.lockout(cid, world_id, difficulty) end) do
      %{instance_id: id, encounters: encounters} -> %{instance_id: id, encounters: encounters}
      _ -> nil
    end
  end

  # The instance's start position when the caller asked for its entrance.
  defp located(location, instance) do
    location =
      if location[:position] == :entrance do
        # A PvP map has a start per team (opts.team 0 Red, 1 Blue; NF map_entrance);
        # a map with several rooms has a start per entry portal (the Combat
        # Training Room's teleporters).
        opts = if is_map(location[:instance]), do: location[:instance], else: %{}
        doc = BezgelorData.Instances.for_world(instance.world_id)

        start =
          case opts do
            %{team: team} when not is_nil(team) -> BezgelorData.Instances.team_start(doc, team)
            _ -> BezgelorData.Instances.start(doc, Map.get(opts, :entry_portal))
          end

        case start do
          %{position: position, yaw: yaw} = start ->
            # (a start on a platform that has since flown: the same place on it, so a late player arrives aboard)
            {position, yaw} =
              case start[:on_platform] do
                cid when is_integer(cid) ->
                  case BezgelorWorld.Zone.Instance.carried_point({instance.world_id, instance.instance_id}, cid, position) do
                    {:ok, carried, turned} -> {carried, yaw + turned}
                    :error -> {position, yaw}
                  end

                _ ->
                  {position, yaw}
              end

            %{location | position: position}
            |> Map.put(:rotation, {yaw, 0.0, 0.0})
            |> put_start_zone(start)

          nil ->
            %{location | position: fallback_entrance(instance.world_id)}
        end
      else
        location
      end

    Map.merge(location, %{instance_id: instance.instance_id, instance: Rules.settings(instance)})
  end

  # The zone of the start's WorldLocation2 (worldZoneId): the zone the player arrives in, which the
  # instances' worlds have no zone map to work out (Fragment Zero's start 48725 is in zone 4619, inside
  # the expedition's 4618). Kept when the location names a zone of its own.
  defp put_start_zone(location, %{world_location_id: wl_id})
       when is_integer(wl_id) and wl_id > 0 do
    with zone when zone in [nil, 0] <- location[:zone_id],
         {:ok, %{worldZoneId: zone_id}} when is_integer(zone_id) and zone_id > 0 <-
           BezgelorData.get_world_location(wl_id) do
      Map.put(location, :zone_id, zone_id)
    else
      _ -> location
    end
  end

  defp put_start_zone(location, _start), do: location

  # No start in the instance data: the world's first WorldLocation2 (guess).
  defp fallback_entrance(world_id) do
    case world_id |> Store.get_world_locations_for_world() |> Enum.sort_by(&Map.get(&1, :ID, Map.get(&1, :id))) do
      [wl | _] -> {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1}
      [] -> {0.0, 0.0, 0.0}
    end
  rescue
    _ -> {0.0, 0.0, 0.0}
  end

  @doc """
  The session changes a teleport from the player's current place to
  `destination` makes to the return location: entering an instance from the
  open world remembers where the player was (`from`, `%{world_id, zone_id,
  position, rotation}`); going back to the open world forgets it. A residence
  left for an expedition of its plot is kept beside it (`BezgelorWorld.Housing.PlotReturn`).
  """
  @spec track_return(map(), map() | nil, map()) :: map()
  def track_return(session, from, destination) do
    session = PlotReturn.track(session, from, destination)
    cid = session[:character_id]
    entering? = destination[:instance_id] not in [nil, @open_world]
    from_open? = (session[:instance_id] || 1) == @open_world

    cond do
      entering? and from_open? and from != nil ->
        safe_db(fn -> BezgelorDb.Instances.put_return(cid, from) end)
        Map.put(session, :instance_return, from)

      # Instance to instance: the return location stays.
      entering? ->
        session

      # Open world to open world: nothing to forget.
      from_open? ->
        session

      # Back in the open world.
      true ->
        safe_db(fn -> BezgelorDb.Instances.clear_return(cid) end)
        Map.delete(session, :instance_return)
    end
  end

  @doc """
  Where a character logging in appears (connection process, character
  select): its saved place, unless that is in an instanced world. Then the
  instance it logged out in, if it still runs, the character may enter it
  and the relog is within `Rules.relog_grace_ms/0`; otherwise its return
  location. In the open world, off a place the live events' decoration takes up
  (`BezgelorWorld.LiveEvents.SafeSpots`). Returns `{spawn, session_changes}`.
  """
  @spec login_spawn(map(), map()) :: {map(), map()}
  def login_spawn(character, spawn) do
    {spawn, changes} = saved_spawn(character, spawn)
    {SafeSpots.arrival(spawn), changes}
  end

  defp saved_spawn(character, spawn) do
    cond do
      # A residence: back into it, or the character's own (BezgelorWorld.Housing).
      Rules.kind(spawn.world_id) == :residence -> BezgelorWorld.Housing.login_spawn(character, spawn)
      Rules.instanced?(spawn.world_id) -> content_login_spawn(character, spawn)
      true -> {spawn, %{}}
    end
  end

  defp content_login_spawn(character, spawn) do
    if Rules.instanced?(spawn.world_id) do
      ret = safe_db(fn -> BezgelorDb.Instances.get_return(character.id) end)
      return_location = return_location(ret)

      case login_instance(character, spawn, ret) do
        {:ok, instance} ->
          Logger.info("[Instance] #{character.name} logs back into #{inspect(instance.key)}")
          {Map.merge(spawn, %{instance_id: instance.instance_id, instance: Rules.settings(instance)}),
           login_changes(character, spawn, return_location)}

        {:error, reason} ->
          if Rules.tutorial?(spawn.world_id),
            do: tutorial_login(character, spawn, reason),
            else: PlotReturn.login(character, spawn) || leave_on_login(character, spawn, return_location, reason)
      end
    else
      {spawn, %{}}
    end
  end

  # (back in an expedition of a housing plot: the plot it leads back to as well)
  defp login_changes(character, spawn, return_location) do
    plot = BezgelorWorld.Housing.Expeditions.for_world(spawn.world_id) && PlotReturn.stored(character.id)
    if plot, do: %{instance_return: return_location, plot_return: plot}, else: %{instance_return: return_location}
  end

  # A player logging into a tutorial whose instance has gone gets a new one
  # where they stood: the tutorial's progress is the quest log.
  defp tutorial_login(character, spawn, reason) do
    case enter(%{character_id: character.id}, spawn, %{}) do
      {:ok, located} ->
        Logger.info("[Instance] #{character.name} logs into a new tutorial instance of world #{spawn.world_id} (#{reason})")
        {located, %{}}

      {:error, error} ->
        leave_on_login(character, spawn, nil, error)
    end
  end

  defp leave_on_login(character, spawn, return_location, reason) do
    location = return_location || default_return(spawn.world_id, character)
    Logger.info("[Instance] #{character.name} logs in out of world #{spawn.world_id} (#{reason})")
    # A previous connection can still be inside. It keeps its return and
    # can log out there until the new login actually takes the visit.
    {Map.merge(location, %{instance_id: @open_world, instance: nil, clear_return: true}), %{}}
  end

  @doc """
  Does the player of this session wait for a match (`Matching.Manager.waiting?/1`)? Yes when the queue does not answer:
  the one who asks would log them out for doing nothing (`BezgelorProtocol.Inactivity`).
  """
  def waiting_for_match?(session) do
    case session[:character_id] || get_in(session, [:character, Access.key(:id)]) do
      nil -> false
      cid -> BezgelorWorld.Matching.Manager.waiting?(cid) != false
    end
  end

  @doc "Forget the instance return once a login at the return point has succeeded."
  def login_admitted(%{spawn_location: %{clear_return: true}, character_id: id}) do
    safe_db(fn -> BezgelorDb.Instances.clear_return(id) end)
    :ok
  end

  def login_admitted(_session), do: :ok

  defp login_instance(character, spawn, ret) do
    grace? =
      case ret do
        %{logged_out_at: %DateTime{} = at} -> DateTime.diff(DateTime.utc_now(), at, :millisecond) <= Rules.relog_grace_ms()
        _ -> false
      end

    cond do
      not LiveEvents.world_open?(spawn.world_id) ->
        {:error, :event_closed}

      not match?(%{instance_world_id: w, instance_id: id} when w == spawn.world_id and is_integer(id), ret) ->
        {:error, :no_instance}

      not grace? ->
        {:error, :relog_too_late}

      true ->
        group_id = BezgelorWorld.Group.Manager.group_id(character.id)
        Manager.call({:login, character.id, group_id, {ret.instance_world_id, ret.instance_id}})
    end
  end

  defp return_location(%{world_id: w, position: [x, y, z], rotation: [rx, ry, rz]} = ret),
    do: %{world_id: w, zone_id: ret.world_zone_id || 0, position: {x, y, z}, rotation: {rx, ry, rz}}

  defp return_location(_), do: nil

  @doc """
  Where a player leaving an instanced world goes when it has no return
  location: the instance's open-world entrance (instance data), else its bind
  point, else its faction's starting location.
  """
  @spec default_return(non_neg_integer(), map()) :: map()
  def default_return(world_id, character) do
    if Rules.kind(world_id) == :residence do
      # A residence has no open-world entrance: bind point, else the capital.
      BezgelorWorld.Housing.Exit.fallback(character)
    else
      content_default_return(world_id, character)
    end
  end

  # The continent each faction's open-world entrances stand on, where an instance has entrances on both
  # (derived): Olyssia (22) for the Dominion, Alizar (51) for the Exiles. The client's Creature2 descriptions
  # of those entrances say whose they are: the Supermall's 68653 "Illium" and 68654 "Thayd", Infestation's
  # 36831 "(DOMINION)" and 22988 "(EXILE)", Outpost M-13's 23765 "(Dominion)" and 36642 "(Exile)", Fragment
  # Zero's Deradune and Ellevar (22) and Algoroc and Celestion (51) transports, the Combat Training Room's
  # 71122 "Dominion" and 71123 and 71124 "Exile" teleporters.
  @faction_continent %{166 => 22, 167 => 51}

  defp content_default_return(world_id, character) do
    entrances = BezgelorData.Instances.open_world_entrances(BezgelorData.Instances.for_world(world_id))
    entrance = entrance_for(entrances, Map.get(character, :faction_id))
    bind = BezgelorWorld.BindPoint.get(Map.get(character, :bind_point_id) || 0)

    cond do
      entrance && entrance.world_id ->
        %{world_id: entrance.world_id, zone_id: 0, position: entrance.position, rotation: {entrance.yaw, 0.0, 0.0}}

      bind ->
        BezgelorWorld.BindPoint.arrival(bind)

      true ->
        BezgelorCore.Zone.default_spawn(Map.get(character, :faction_id))
    end
  end

  # Entrances on one world: the first positioned one. Entrances on more than one: the first on the character's
  # faction's continent, so nobody is sent to the other faction's; with none there, nil (the bind point, then the
  # faction's start, follow). With no faction known, the first. An entrance that names its faction (the transports
  # to Space Station Venture, both in Farside) is for that faction only.
  defp entrance_for(entrances, faction_id) do
    entrances = Enum.filter(entrances, &(is_nil(faction_id) or &1[:faction_id] in [nil, faction_id]))
    worlds = entrances |> Enum.map(& &1.world_id) |> Enum.uniq()
    continent = Map.get(@faction_continent, faction_id)

    cond do
      length(worlds) <= 1 or is_nil(continent) -> List.first(entrances)
      true -> Enum.find(entrances, &(&1.world_id == continent))
    end
  end

  @doc "The return location of the connection's player (session, database, default)."
  @spec exit_location(map()) :: map()
  def exit_location(session) do
    session[:instance_return] ||
      return_location(safe_db(fn -> BezgelorDb.Instances.get_return(session[:character_id]) end)) ||
      default_return(session[:world_id], session[:character] || %{})
  end

  @doc """
  Teleport the connection's player out of its instance to its return location
  (exit portal, GM, reset, pending removal); out of an expedition of a housing
  plot, to that plot (`BezgelorWorld.Housing.PlotReturn`), and to the return
  location when the plot does not take it. For `Connection`'s `{:run, ...}`
  and handlers: returns `{result, packets, state}`.
  """
  @spec exit_instance(map(), atom()) :: {:ok | {:error, atom()}, list(), map()}
  def exit_instance(state, reason) do
    session = state.session_data

    if (session[:instance_id] || 1) == @open_world do
      {{:error, :not_in_instance}, [], state}
    else
      Logger.info("[Instance] #{session[:character_name]} leaves #{inspect(session[:zone_key])} (#{reason})")

      result =
        case PlotReturn.location(session) do
          nil ->
            :no_plot

          plot ->
            leave_to(state, plot, reason)
        end

      # (a plot that is full, or whose residence does not start, says why; nothing of it is sent)
      result =
        case result do
          {:ok, _packets, _state} -> result
          {:error, why, _packets, _state} when why in [:pending, :dead, :not_in_world, :on_taxi] -> result
          _ -> leave_to(state, Map.take(exit_location(session), [:world_id, :zone_id, :position, :rotation]), reason)
        end

      case result do
        # A removal warning the client may be showing ends with the instance: the cancel goes ahead of the
        # world change, while the client is still in the instance. The server's side of it is dropped when the
        # player leaves (`Directory.left/4`); without this the countdown and its Leave button stayed on screen
        # outside, where the button does nothing.
        {:ok, packets, state} -> {:ok, [encode(%ServerPendingWorldRemovalCancel{}) | packets], state}
        {:error, why, packets, state} -> {{:error, why}, packets, state}
      end
    end
  end

  defp leave_to(state, location, reason) do
    location = Map.put(location, :source, :instance)

    location =
      if reason == :entry_failed, do: Map.put(location, :failed_entry, state.session_data.map_entry_ref), else: location

    BezgelorProtocol.Teleport.teleport_to(state, location)
  end

  # -- portals and the game mode dialog ----------------------------------------------

  @doc """
  The player used an instance portal unit (ClientEntityInteract with
  InteractionType.InstancePortal). An exit portal takes it out; an entrance
  either opens the game mode dialog (portal type 0: dungeons, adventures,
  raids) or takes it in. Returns `{packets, state}`.
  """
  @spec portal_interact(map(), non_neg_integer()) :: {list(), map()}
  def portal_interact(state, unit_id) do
    session = state.session_data

    with {:ok, unit} <- BezgelorWorld.Interaction.unit(session, unit_id),
         true <-
           (portal_in_reach?(session, unit) or
              BezgelorWorld.Zone.OreWurms.rope_in_reach?(session, unit)) || {:error, :too_far},
         {:ok, portal} <- portal_or_exit_unit(unit.creature_id) do
      use_portal(state, unit_id, portal)
    else
      {:error, reason} ->
        Logger.warning("[Instance] #{session[:character_name]} portal #{unit_id} refused: #{reason}")
        {[error_packet(:instance_not_found)], state}

      _ ->
        Logger.warning("[Instance] #{session[:character_name]} portal #{unit_id}: no such unit")
        {[], state}
    end
  end

  # A portal is used from where it stands or, one that is walked into away from its unit
  # (`PortalPads.triggers_of/1`), from there: the unit of the Sanctuary of the Swordmaiden's portal
  # hangs 19 m above the floor its players walk in on, so at the edge of the portal they are more
  # than the service reach from it.
  defp portal_in_reach?(session, unit) do
    triggers =
      for t <- BezgelorWorld.Zone.PortalPads.triggers_of(unit.creature_id), do: t.position

    Enum.any?([unit.position | triggers], &BezgelorWorld.Interaction.in_range?(session, &1))
  end

  @doc """
  The portal a Creature2 is: `%{creature_id, instance_portal_id, type, levels,
  direction, world_id}` (`world_id` the destination of an entrance, from the
  instance data), or `{:error, reason}`. A transport ship
  (`BezgelorWorld.TransportShips`) is `direction: :travel` with its open-world
  destination `to`; so is the portal of a housing Biome plug (`TransportShips.biome_portal/1`), with a row or
  without one, which has `levels` too and may have `to_by_faction` instead of `to`.
  """
  @spec portal(non_neg_integer()) :: {:ok, map()} | {:error, atom()}
  def portal(creature_id) do
    portal_id =
      case Store.get_creature_full(creature_id) do
        {:ok, %{instancePortalId: id}} when is_integer(id) and id > 0 -> id
        _ -> nil
      end

    type =
      case portal_id && Store.get_instance_portal(portal_id) do
        {:ok, %{instancePortalTypeEnum: t}} -> t
        _ -> nil
      end

    known = BezgelorData.Instances.portals()[creature_id]

    walk_in = is_nil(known) && BezgelorWorld.TransportShips.walk_in(creature_id)
    biome = is_nil(known) && BezgelorWorld.TransportShips.biome_portal(creature_id)

    cond do
      biome ->
        {:ok,
         Map.merge(biome, %{
           creature_id: creature_id,
           instance_portal_id: portal_id,
           type: type,
           direction: :travel,
           levels: Rules.travel_levels(portal_id, creature_id)
         })}

      is_nil(portal_id) and is_nil(known) ->
        {:error, :not_a_portal}

      # A walk-in portal between two places of the open world (an exit row among them: Morek Throg's Lair Out).
      walk_in ->
        {:ok,
         %{creature_id: creature_id, instance_portal_id: portal_id, type: type, direction: :travel, to: walk_in.to}}

      type in @portal_exits or match?(%{direction: :exit}, known) ->
        {:ok, %{creature_id: creature_id, instance_portal_id: portal_id, type: type, direction: :exit}}

      known ->
        {:ok,
         %{
           creature_id: creature_id,
           instance_portal_id: portal_id || known.instance_portal_id,
           type: type,
           dialog: Map.get(known, :dialog, true),
           direction: :enter,
           world_id: known.world_id,
           levels: Rules.entrance_levels(portal_id || known.instance_portal_id, creature_id)
         }}

      ship = BezgelorWorld.TransportShips.get(creature_id) ->
        {:ok,
         %{creature_id: creature_id, instance_portal_id: portal_id, type: type, direction: :travel, to: ship.to}
         |> Map.merge(Map.take(ship, [:faction]))}

      true ->
        {:error, :unknown_destination}
    end
  end

  # A portal row that names no world, with an exit unit of objective_teleports.json for anyone: the exit
  # unit's landing, not "instance not found".
  defp portal_or_exit_unit(creature_id) do
    case portal(creature_id) do
      {:error, :unknown_destination} = refused ->
        case BezgelorWorld.ObjectiveTeleports.exit_unit(creature_id, nil) do
          %{quest: nil, to: to} -> {:ok, %{creature_id: creature_id, direction: :exit_unit, to: to}}
          _ -> refused
        end

      # A door the client offers no press for, walked into (Zone.PortalPads, "Doors without a press").
      {:error, :not_a_portal} = refused ->
        if BezgelorWorld.Zone.PortalPads.walk_in_door?(creature_id) do
          %{to: to} = BezgelorWorld.ObjectiveTeleports.exit_unit(creature_id, nil)
          {:ok, %{creature_id: creature_id, direction: :exit_unit, to: to}}
        else
          refused
        end

      result ->
        result
    end
  end

  # Does a map script of the instance keep the player for now (a departure cinematic, `on_exit_portal`)?
  # Without an answer from the zone the portal takes them out.
  defp held_by_script?(session, creature_id) do
    with {_world_id, instance_id} = key when instance_id != @open_world <- session[:zone_key],
         guid when is_integer(guid) <- session[:entity_guid] do
      BezgelorWorld.Zone.Instance.scripts(key, {:exit_portal, guid, creature_id}) == :held
    else
      _ -> false
    end
  catch
    :exit, _ -> false
  end

  defp use_portal(state, _unit_id, %{direction: :exit_unit, to: to}) do
    send(self(), {:teleport_to, Map.put(to, :source, :objective)})
    {[], state}
  end

  defp use_portal(state, _unit_id, %{direction: :exit} = portal) do
    if held_by_script?(state.session_data, portal.creature_id) do
      {[], state}
    else
      {_result, packets, state} = exit_instance(state, :exit_portal)
      {packets, state}
    end
  end

  # A transport ship, or a housing Biome plug's portal: to its place in the open world.
  defp use_portal(state, _unit_id, %{direction: :travel} = portal) do
    faction_id = get_in(state.session_data, [:character, Access.key(:faction_id)])
    level = get_in(state.session_data, [:character, Access.key(:level)]) || 1
    to = BezgelorWorld.TransportShips.destination_for(portal, faction_id)

    cond do
      is_nil(to) or not BezgelorWorld.TransportShips.allowed?(portal, faction_id) ->
        Logger.info(
          "[Portal] #{state.session_data[:character_name]} (faction #{faction_id}) cannot use ship #{portal.creature_id}: other faction's"
        )

        {[], state}

      not Rules.level_ok?(portal[:levels], level) ->
        Logger.info(
          "[Portal] #{state.session_data[:character_name]} (level #{level}) too low for portal #{portal.creature_id}"
        )

        {[error_packet(:wrong_level)], state}

      true ->
        Logger.info(
          "[Portal] #{state.session_data[:character_name]} takes transport ship #{portal.creature_id}"
        )

        case BezgelorProtocol.Teleport.teleport_to(state, Map.put(to, :source, :portal)) do
          {:ok, packets, state} -> {packets, state}
          {:error, _why, packets, state} -> {packets, state}
        end
    end
  end

  defp use_portal(state, unit_id, portal) do
    session = state.session_data
    level = get_in(session, [:character, Access.key(:level)]) || 1

    cond do
      not Rules.level_ok?(portal.levels, level) ->
        Logger.warning("[Instance] #{session[:character_name]} (level #{level}) too low for portal #{portal.instance_portal_id}")
        {[error_packet(:wrong_level)], state}

      portal.type == @portal_dialog and Map.get(portal, :dialog, true) ->
        existing = existing_instance(session, portal.world_id)

        dialog =
          struct(
            ServerShowInstanceGameModeDialog,
            Rules.game_mode_dialog(unit_id, portal.world_id, existing, Rules.scaling_level(portal.world_id))
          )

        session = Map.put(session, :instance_portal, %{unit_id: unit_id, world_id: portal.world_id})
        {[encode(dialog)], %{state | session_data: session}}

      true ->
        # `entry_portal`: which of the instance's starts to arrive at.
        teleport_in(state, portal.world_id, %{entry_portal: portal.creature_id})
    end
  end

  defp existing_instance(session, world_id) do
    cid = session[:character_id]

    case Manager.call({:existing, cid, BezgelorWorld.Group.Manager.group_id(cid), world_id}) do
      %{difficulty: _} = instance -> instance
      _ -> nil
    end
  end

  @doc """
  ClientSetInstanceSettings: the player chose a difficulty (and prime level,
  rally) in the game mode dialog and pressed Enter.
  """
  @spec set_settings(map(), map()) :: {list(), map()}
  def set_settings(state, %{instance_portal_unit_id: unit_id} = settings) do
    session = state.session_data

    case session[:instance_portal] do
      %{unit_id: ^unit_id, world_id: world_id} ->
        opts = %{
          difficulty: Rules.difficulty(settings.difficulty),
          prime_level: min(settings.prime_level, Rules.max_prime_level(world_id)),
          rally: settings.rally != 0
        }

        state = %{state | session_data: Map.delete(session, :instance_portal)}
        teleport_in(state, world_id, opts)

      _ ->
        Logger.warning("[Instance] #{session[:character_name]} set instance settings for portal #{unit_id} without its dialog")
        {[encode(%ServerHideInstanceGameModeDialog{})], state}
    end
  end

  @doc "ClientClosedInstanceSettings: the dialog was closed."
  @spec closed_settings(map()) :: map()
  def closed_settings(state), do: %{state | session_data: Map.delete(state.session_data, :instance_portal)}

  @doc """
  Teleport the connection's player into an instance of `world_id` at its
  entrance (portal, GM, admin portal), or at `opts.at` (`{position, yaw}`: a
  tester put somewhere inside). Returns `{packets, state}`; a refusal is a
  ServerGenericError (and closes the dialog).
  """
  @spec teleport_in(map(), non_neg_integer(), map()) :: {list(), map()}
  def teleport_in(state, world_id, opts) do
    {at, opts} = Map.pop(opts, :at)
    location = %{world_id: world_id, position: :entrance, instance: opts, source: :instance}

    location =
      case at do
        {{_, _, _} = position, yaw} -> Map.merge(location, %{position: position, rotation: {yaw / 1, 0.0, 0.0}})
        nil -> location
      end

    case BezgelorProtocol.Teleport.teleport_to(state, location) do
      {:ok, packets, state} ->
        {packets, state}

      {:error, reason, packets, state} ->
        error = if error_code(reason), do: [error_packet(reason)], else: []
        {packets ++ error ++ [encode(%ServerHideInstanceGameModeDialog{})], state}
    end
  end

  # -- resets, raid info, pending removal --------------------------------------------

  @doc """
  ClientResetInstances (`scope` :all, the group frame's "Reset instances") or
  ClientResetSingleInstance (the dialog's reset, `scope` the portal's world):
  reset the player's (or, as leader, the group's) instances nobody is in.
  Returns the packets: ServerInstanceResetResult (success when every bound
  instance was reset).
  """
  @spec reset(map(), :all | {:portal, non_neg_integer()}) :: list()
  def reset(state, scope) do
    session = state.session_data

    world_scope =
      case scope do
        :all -> :all
        {:portal, unit_id} -> portal_world(session, unit_id)
      end

    case world_scope && reset_bound(session[:character_id], world_scope) do
      {:ok, results} ->
        ok? = Enum.all?(results, &(elem(&1, 1) == :reset))
        world = if is_integer(world_scope), do: world_scope, else: 0
        [encode(%ServerInstanceResetResult{world_id: world, success: ok?})]

      {:error, reason} ->
        Logger.warning("[Instance] #{session[:character_name]} reset refused: #{reason}")
        [encode(%BezgelorProtocol.Packets.World.ServerInstanceResetFailed{})]

      nil ->
        [encode(%BezgelorProtocol.Packets.World.ServerInstanceResetFailed{})]
    end
  end

  @doc """
  The GM reset (`/c instance reset`): as `reset/2` (the player's or, as leader,
  the group's instances nobody is in), and the character's saves to those
  worlds go too, so the next entry makes a fresh instance. No client packets:
  the portal dialog's reset result is for the dialog only (the client reads it
  through the dialog's window). Returns `{:ok, %{reset: worlds, in_use: worlds,
  saves: worlds}}` or `{:error, reason}` (`:not_leader`, `:unavailable`).
  """
  @spec gm_reset(map(), :all | non_neg_integer()) ::
          {:ok, %{reset: [integer()], in_use: [integer()], saves: [integer()]}} | {:error, atom()}
  def gm_reset(state, scope) do
    cid = state.session_data[:character_id]

    with {:ok, results} <- reset_bound(cid, scope) do
      worlds = fn result -> for({w, ^result} <- results, uniq: true, do: w) |> Enum.sort() end
      in_use = worlds.(:in_use)

      saved =
        for l <- safe_db(fn -> BezgelorDb.Instances.lockouts(cid) end) || [],
            scope == :all or l.world_id == scope,
            l.world_id not in in_use,
            uniq: true,
            do: l.world_id

      saves =
        for world_id <- Enum.sort(saved),
            (safe_db(fn -> BezgelorDb.Instances.delete_lockout(cid, world_id) end) || 0) > 0,
            do: world_id

      if saves != [], do: Logger.info("[Instance] GM reset by #{cid}: saves to worlds #{inspect(saves)} cleared")
      {:ok, %{reset: worlds.(:reset), in_use: in_use, saves: saves}}
    end
  end

  # The player's (or, as its leader, the group's) bound instances in `scope`.
  defp reset_bound(cid, scope) do
    group_id = BezgelorWorld.Group.Manager.group_id(cid)
    leader? = group_leader(group_id) in [nil, cid]
    Manager.call({:reset, cid, group_id, leader?, scope})
  end

  defp portal_world(session, unit_id) do
    case session[:instance_portal] do
      %{unit_id: ^unit_id, world_id: world_id} -> world_id
      _ -> nil
    end
  end

  defp group_leader(nil), do: nil

  defp group_leader(group_id) do
    case BezgelorWorld.Group.Manager.loot_settings(group_id) do
      %{leader: leader} -> leader
      _ -> nil
    end
  end

  @doc "ClientRaidInfoRequest: the character's lockouts (ServerRaidInfoResponse)."
  @spec raid_info(non_neg_integer()) :: list()
  def raid_info(character_id) do
    now = DateTime.utc_now()

    raids =
      for l <- safe_db(fn -> BezgelorDb.Instances.lockouts(character_id, now) end) || [] do
        %{
          saved_instance_id: l.instance_id,
          world_id: l.world_id,
          date_expire_utc: DateTime.to_unix(l.expires_at),
          days_until_expire: Rules.days_until(l.expires_at, now),
          prime_level: l.prime_level
        }
      end

    [encode(%ServerRaidInfoResponse{raids: raids})]
  end

  @doc "ClientLeavePendingRemovalInstance: leave now instead of at the end of the countdown."
  @spec leave_pending(non_neg_integer()) :: :ok | {:error, atom()}
  def leave_pending(character_id), do: Manager.call({:leave_now, character_id})

  # -- admin -------------------------------------------------------------------------

  @doc "Running instances (portal, GM): the Directory's instance maps."
  @spec list() :: [map()]
  def list do
    case Manager.call(:list) do
      list when is_list(list) -> list
      _ -> []
    end
  end

  @doc "Reset one instance (GM, portal): its players go to their return locations."
  @spec force_reset({non_neg_integer(), non_neg_integer()}, keyword()) :: :ok | {:error, atom()}
  def force_reset(key, opts \\ []), do: Manager.call({:force_reset, key, opts})

  # -- helpers -----------------------------------------------------------------------

  defp error_packet(reason), do: encode(%ServerGenericError{error: error_code(reason)})

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, BezgelorProtocol.PacketWriter.new())
    {module.opcode(), BezgelorProtocol.PacketWriter.to_binary(writer)}
  end

  defp safe_db(fun) do
    fun.()
  rescue
    error ->
      Logger.warning("[Instance] database: #{Exception.message(error)}")
      nil
  catch
    :exit, reason ->
      Logger.warning("[Instance] database: #{inspect(reason, limit: 5)}")
      nil
  end
end
