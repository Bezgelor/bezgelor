defmodule BezgelorProtocol.Teleport do
  @moduledoc """
  Moving the connection's player to another position or world (NexusForever
  `Player.TeleportTo`).

  NexusForever flow, ported:

    1. `CanTeleport`: a teleport already pending is refused with
       ServerGenericError(InstanceTransferPending).
    2. `SetControl(null)`: ServerMovementControlRemove.
    3. `MapManager.AddToMap` -> `BaseMap.CanEnter`: a position off the map grid
       fails (`OnTeleportToFailed`): ServerGenericError(InstanceInvalidDestination)
       and control is given back (ServerMovementControl).
    4. The player is removed from its map - also for a teleport within the same
       world (`BaseMap.EnqueueAdd` removes an entity that is on a map before
       adding it again): the other players get ServerEntityDestroy. The
       player's own client isn't sent destroys; ServerChangeWorld resets it.
    5. `OnAddToMap` at the destination: the full add-to-map sequence again
       (`BezgelorProtocol.MapEntry`, starting with ServerChangeWorld).
    6. The client loads and sends ClientEnteredWorld; world entry
       (`BezgelorProtocol.Handler.WorldEntryHandler`) joins the destination zone
       instance, sends what's around and ServerPlayerEnteredWorld, and clears
       the pending teleport (`OnEnteredWorld`).

  **Within the open world the player is in** (`in_world?/2`) the player is not
  removed: NexusForever re-adds it (steps 4 to 6); the client has a move within a
  world without the teardown of ServerChangeWorld. The server takes control, sends the
  unit the player controls (a rider's is the mount) an entity command that puts it at the destination,
  ServerLoadingScreen (the client's loading screen for the world it is in, without
  the world change), and gives control back (`relocate/2`). A location with
  `loading_screen: false` goes without ServerLoadingScreen (an entry of
  `BezgelorWorld.ObjectiveTeleports` can ask for it), and with `turn_camera: true` the camera still goes behind the
  player (a script that has made the screen black). The client's movement is
  then ignored until it acknowledges that control (0x0635,
  `BezgelorProtocol.Handler.MovementControlAckHandler`): what it sent before came from
  where it stood. Instanced worlds and a mounted player keep the full world change; over a
  teleporter pad the player's own mount is moved in place, with the player on it.

  A world change after login sends the map entry **without ServerPlayerCreate**
  (as NexusForever, which sends it when there is no previous map): the client keeps the character across
  ServerChangeWorld, and fires `CharacterCreated` on every ServerPlayerCreate, which
  opened the Welcome window after every world change; retail showed it at login only
  (`BezgelorProtocol.MapEntry.add_to_map/5`).
  (docs/research/2026-10-14-teleport-arrival-and-welcome.md)

  A world change gives the player's unit **another id** (`BezgelorCore.EntityId.next_player/1`): the
  client's player frame takes a unit of the same id for the one it had, and showed no buff icon in
  the new world. A move in place (`relocate/2`) keeps the unit and its id.

  Locations are `%{world_id, position, rotation, zone_id}`; `rotation` nil keeps
  the player's current facing (NexusForever only sets `Rotation` before
  teleporting to a WorldLocation2), `zone_id` nil keeps the current WorldZone
  within the same world and is 0 (unknown) in another one. A destination zone given
  as information (`world_zone`) is the arrival zone of a world change into a world
  the server has no zone map for.

  **A quest step's move right after another teleport waits** (`wait_ms/1`): a teleport that
  lands inside a walk-in step's area completes the step on arrival, and the step's move sent
  then reached a client still behind the first loading screen, with movement still coming from
  where the first teleport put it: the move was not kept and the step was spent.

  Instanced worlds (dungeons, expeditions, raids: `BezgelorWorld.Instances`)
  have one zone instance per group or player: `BezgelorWorld.Instances.destination/2`
  picks it (or refuses with a GenericError: full, saved to another instance,
  instance limit, ...). A location may carry `instance: %{difficulty,
  prime_level, rally, instance_id}` and `position: :entrance` (the instance's
  start). Entering from the open world remembers the return location;
  teleporting back to the open world forgets it.

  Runs in the connection process.
  """

  @compile {:no_warn_undefined, [BezgelorWorld.Zone.Instance, BezgelorWorld.Instances]}

  alias BezgelorData.Store
  alias BezgelorDb.Characters

  alias BezgelorProtocol.{
    Connection,
    CreatureMovement,
    CreatureView,
    HeldCalls,
    MapEntry,
    PacketWriter,
    WorldZone
  }

  alias BezgelorProtocol.Handler.MovementHandler

  alias BezgelorProtocol.Packets.World.{
    ServerGameCameraRotation,
    ServerGenericError,
    ServerLoadingScreen,
    ServerMovementControl,
    ServerMovementControlRemove,
    ServerPublicEventLeave
  }

  require Logger

  # MapDefines: GridSize 512 * WorldGridCount 128 / 2 (BaseMap.IsValidPosition).
  @map_radius 512 * 128 / 2
  # How far the camera looks down on an in-world arrival (radians). Our choice.
  @arrival_pitch -0.2
  # BezgelorWorld.Instances: the open world's instance id.
  @open_world 1

  @type location :: %{
          required(:world_id) => non_neg_integer(),
          required(:position) => {float(), float(), float()},
          optional(:rotation) => {float(), float(), float()} | nil,
          optional(:zone_id) => non_neg_integer() | nil,
          optional(:keep_mount) => boolean()
        }

  @type packets :: [{atom(), binary()}]

  @doc """
  Teleport the player. Returns the packets to send and the new state:
  `{:ok, packets, state}` when the teleport started, `{:error, reason, packets,
  state}` when it was refused (`:not_in_world`, `:dead`, `:pending`,
  `:invalid_world`, `:invalid_destination`, `:on_taxi`).
  """
  @spec teleport_to(map(), location()) ::
          {:ok, packets(), map()} | {:error, atom(), packets(), map()}
  def teleport_to(state, location) do
    Connection.with_world_lock(state.session_data, fn -> teleport_to_locked(state, location) end)
  end

  @doc "Start travel inside a purchase that already holds the account's world lock."
  @spec teleport_to_locked(map(), location()) ::
          {:ok, packets(), map()} | {:error, atom(), packets(), map()}
  def teleport_to_locked(state, location) do
    session = state.session_data

    cond do
      is_nil(session[:character]) or not Map.get(session, :in_world, false) ->
        {:error, :not_in_world, [], state}

      # Dead (controlling its ghost): refused. NexusForever keeps a dead player
      # dead across the teleport (OnAddToMap -> OnDeath); here the ghost and the
      # dead state live in the zone instance the player would leave, so a
      # teleport would silently resurrect it. Resurrect first.
      session[:control_guid] != nil and session[:control_guid] != session[:mount_guid] ->
        {:error, :dead, [], state}

      session[:pending_teleport] && not failed_return?(session, location) ->
        {:error, :pending, [generic_error(ServerGenericError.instance_transfer_pending())], state}

      # Check before reserving an instance. A move in place has no departure
      # check, and a zone with no unit cannot tell a relog from a lost zone.
      not Connection.owns_world_session?(session) or
          session[:entity_guid] != BezgelorCore.EntityId.player(session.character.id) ->
        {:error, :not_in_world, [], state}

      # On a taxi (BezgelorProtocol.TaxiFlight): the flight owns the player's movement.
      Map.has_key?(session, :taxi_flight) ->
        {:error, :on_taxi, [generic_error(ServerGenericError.embark_cannot_do_while_on_taxi())],
         state}

      not valid_world?(location.world_id) ->
        {:error, :invalid_world, [], state}

      is_tuple(location.position) and not valid_position?(location.position) ->
        invalid_destination(state)

      true ->
        case BezgelorWorld.Instances.destination(session, location) do
          {:ok, %{position: {_, _, _} = position} = location} ->
            cond do
              not valid_position?(position) -> invalid_destination(state)
              in_world?(session, location) -> relocate(state, location)
              true -> do_teleport(state, location)
            end

          {:ok, _no_position} ->
            invalid_destination(state)

          {:error, reason} ->
            error =
              case BezgelorWorld.Instances.error_code(reason) do
                nil -> []
                code -> [generic_error(code)]
              end

            {:error, reason, error, state}
        end
    end
  end

  defp failed_return?(
         %{character_id: id, map_entry_ref: ref, entered_map_entry_ref: ref, pending_teleport: %{owner: {id, ref}}},
         %{source: :instance, failed_entry: ref}
       )
       when is_reference(ref),
       do: true

  defp failed_return?(_session, _location), do: false

  defp invalid_destination(state) do
    session = state.session_data
    guid = session[:entity_guid] || session[:player_guid]

    {:error, :invalid_destination,
     [
       control_remove(),
       generic_error(ServerGenericError.instance_invalid_destination()),
       {:server_movement_control,
        encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: guid})}
     ], state}
  end

  @doc "Is there a World table entry for `world_id`?"
  @spec valid_world?(non_neg_integer()) :: boolean()
  def valid_world?(world_id), do: match?({:ok, _}, Store.get_world(world_id))

  @doc "NexusForever BaseMap.IsValidPosition: inside the world grid (x and z)."
  @spec valid_position?({number(), number(), number()}) :: boolean()
  def valid_position?({x, _y, z}),
    do: x >= -@map_radius and x <= @map_radius and z >= -@map_radius and z <= @map_radius

  @doc """
  The location of WorldLocation2 `id`, facing as its quaternion (NexusForever
  `TeleportCommandCategory.HandleTeleportLocation`), or `:error`.
  """
  @spec world_location(non_neg_integer()) :: {:ok, location()} | :error
  def world_location(id) do
    case Store.get_world_location(id) do
      {:ok, wl} ->
        {:ok,
         %{
           world_id: wl.worldId,
           zone_id: wl.worldZoneId,
           position: {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1},
           rotation: to_euler({wl.facing0, wl.facing1, wl.facing2, wl.facing3})
         }}

      :error ->
        :error
    end
  end

  @doc """
  NexusForever `MathsExtensions.ToEuler`: quaternion `{x, y, z, w}` to
  `{yaw, pitch, roll}` radians.
  """
  @spec to_euler({number(), number(), number(), number()}) :: {float(), float(), float()}
  def to_euler({x, y, z, w}) do
    p = :math.asin(clamp(-2 * (y * z - x * w)))
    yaw = :math.atan2(2 * (x * z + y * w), 1 - 2 * (x * x + y * y))
    r = :math.atan2(2 * (x * y + z * w), 1 - 2 * (x * x + z * z))
    {yaw, p, r}
  end

  defp clamp(v) when v > 1, do: 1.0
  defp clamp(v) when v < -1, do: -1.0
  defp clamp(v), do: v / 1

  # -- the teleport ---------------------------------------------------------------

  defp target_zone_key(%{world_id: world_id, instance_id: instance_id})
       when is_integer(world_id) and is_integer(instance_id),
       do: {world_id, instance_id}

  defp target_zone_key(_location), do: nil

  defp do_teleport(state, location) do
    session = state.session_data

    case leave_map(state, target_zone_key(location)) do
      :stale -> {:error, :not_in_world, [], state}
      transfer -> change_world(transfer, session, location)
    end
  end

  defp change_world({state, entity, spell_state, previous_spec, held_zone}, session, location) do
    # Where the player is leaving from: its return location when it enters an
    # instance from the open world (BezgelorWorld.Instances).
    from =
      if entity && session[:world_id],
        do: %{
          world_id: session[:world_id],
          zone_id: session[:zone_id] || 0,
          position: entity.position,
          rotation: entity.rotation
        }

    rotation =
      location[:rotation] || (entity && entity.rotation) ||
        get_in(session, [:spawn_location, :rotation]) || {0.0, 0.0, 0.0}

    zone_id =
      cond do
        location[:zone_id] not in [nil, 0] ->
          location.zone_id

        arrival_zone?(location) ->
          location.world_zone

        location.world_id == get_in(session, [:spawn_location, :world_id]) ->
          session[:zone_id] || 0

        true ->
          0
      end

    spawn = %{
      world_id: location.world_id,
      zone_id: zone_id,
      position: location.position,
      rotation: rotation,
      instance_id: location[:instance_id] || 1,
      instance: location[:instance]
    }

    state = %{
      state
      | session_data: BezgelorWorld.Instances.track_return(state.session_data, from, spawn)
    }

    # The character as stored (level, xp, money may have changed since login);
    # the destination is saved first so a disconnect while loading logs in there.
    # When what was earned is still not written by then, the character is read as it was before it, and the next zone
    # would write that experience over the new one: the connection ends before the client can enter.
    character = reload_character(session, fn -> send(self(), {:disconnect, :zone_not_loaded}) end)
    character = save_location(character, spawn)

    # The unit of the world left behind is gone (`leave_map/2`); the one in the next world has another id.
    BezgelorCore.EntityId.next_player(character.id)

    # No ServerPlayerCreate after login: the client keeps the character across the
    # world change, and each one would reopen the Welcome window (MapEntry.add_to_map/5).
    {add_packets, state} =
      MapEntry.add_to_map(state, character, spawn, %{},
        player_create: false,
        cooldown_deadlines: spell_state.cooldowns,
        shared_cooldown_deadlines: spell_state.shared_cooldowns
      )

    # Retire the previous map and outstanding logins before releasing the lock.
    Connection.track_map_entry(:visit, state.session_data)

    # Cooldowns and charge recharges keep running while the client loads.
    pending = %{
      owner: {character.id, state.session_data.map_entry_ref},
      held_zone: held_zone,
      location: spawn,
      previous_spec: previous_spec,
      charges: spell_state.charges,
      shared_cooldowns: spell_state.shared_cooldowns,
      shared_cooldown_resets: spell_state.shared_cooldown_resets,
      cooldown_auras: spell_state.cooldown_auras,
      cooldown_windows: Map.get(spell_state, :cooldown_windows, %{}),
      # The persistent buffs (`BezgelorWorld.Spell.CarriedBuffs`): their time runs on too.
      carried_buffs: Map.get(spell_state, :carried_buffs, []),
      buffs_unread: Map.get(spell_state, :buffs_unread, false)
    }

    state = put_in(state.session_data[:pending_teleport], pending)

    Logger.info(
      "Teleporting #{character.name} (#{character.id}) to world #{spawn.world_id} " <>
        "zone #{spawn.zone_id} at #{inspect(spawn.position)}"
    )

    teleport_events(character, session, spawn, location[:source])

    {:ok, [control_remove() | event_leaves(spell_state)] ++ add_packets, state}
  end

  # A destination's zone given as information (`world_zone`: an objective teleport, an Eldan teleporter) is
  # the zone the player arrives in where the server has no zone map of the destination world: the world entry
  # enters it (`WorldZone.arrived/2`), as an instance start's WorldLocation2 zone. The client's own report
  # can't be waited for there: arriving in Palaver Point (world 3519, WorldZone 6016) by the Transit of "Walk
  # Like a Pirate Day" (10588), it reported zone 0 while the world loaded and nothing after, so "Use the Transit
  # to Palaver Point" (EnterZone 6016) never counted. Where the server has the map, it stays information: a
  # session zone set to the map's zone would read the arrival as no change, and the zone would never be entered.
  defp arrival_zone?(%{world_zone: zone, world_id: world_id}) when is_integer(zone) and zone > 0,
    do: not WorldZone.server?(%{world_id: world_id})

  defp arrival_zone?(_location), do: false

  # -- a teleport within the open world the player is in ---------------------------

  @doc """
  Does a teleport to `location` (as `BezgelorWorld.Instances.destination/2`
  returned it) stay in the open world the player is in, so the player is moved in
  place (`relocate/2`) rather than through ServerChangeWorld? A mounted player (but one whose trip
  carries `keep_mount: true`: over a teleporter pad on its own mount, `BezgelorWorld.Zone.TeleporterHooks`),
  instanced worlds and a location with `world_change: true` (a death wake:
  `BezgelorWorld.Zone.DeathHooks`) take the full world change.
  """
  @spec in_world?(map(), map()) :: boolean()
  def in_world?(session, location) do
    location[:world_change] != true and
      session[:world_id] != nil and session[:entity_guid] != nil and
      location.world_id == session[:world_id] and
      location[:instance] == nil and
      (location[:instance_id] || 1) == @open_world and
      (session[:instance_id] || 1) == @open_world and
      (session[:mount_guid] == nil or location[:keep_mount] == true)
  end

  # In-world teleport. ServerChangeWorld (0x1403b6de0) tears down the world-bound
  # state (the unit, Ability items, pets, shortcuts) and needs a full map entry and
  # ClientEnteredWorld. Within the same world the client has ServerLoadingScreen
  # (0x083C): the loading screen for
  # the world it is in, without the teardown. So: take control, put the unit at the
  # destination (the taxi landing's entity command), show the loading screen, give
  # control back. The player stays in its zone instance; the zone is told it was
  # carried (`Zone.Instance.player_relocated/4`), the other players see it move.
  defp relocate(state, location) do
    session = state.session_data
    guid = session.entity_guid
    # The unit the client moves: a rider's is the mount, and the rider sits on it.
    unit = session[:mount_guid] || guid
    key = {session.world_id, session[:instance_id] || @open_world}
    entity = session[:entity]
    position = location.position
    rotation = location[:rotation] || (entity && entity.rotation) || {0.0, 0.0, 0.0}

    zone_id =
      if location[:zone_id] not in [nil, 0], do: location.zone_id, else: session[:zone_id] || 0

    command = CreatureMovement.encode(unit, relocate_commands(position, rotation))

    zone_cast(fn ->
      BezgelorWorld.Zone.Instance.relay_from_player(key, guid, :server_entity_command, command)
    end)

    zone_cast(fn ->
      BezgelorWorld.Zone.Instance.player_relocated(key, guid, position, rotation)
    end)

    spawn = %{
      world_id: session.world_id,
      zone_id: zone_id,
      position: position,
      rotation: rotation,
      instance_id: session[:instance_id] || @open_world,
      instance: nil
    }

    character = session |> reload_character() |> save_location(spawn)

    # The client's movement until it acknowledges the control given back (0x0635,
    # `Handler.MovementControlAckHandler`) was sent from where it stood before: ignored, or it
    # would put the player back where it came from (and on the pad it just left).
    hold_until = System.monotonic_time(:millisecond) + relocate_hold_ms()

    # Where the server works zones out (WorldZone), applying the position moves the player into
    # the zone the map (or an interior's markers) puts it in, and enters it. The location's zone is
    # not set first there: set to the zone the map gives, the move read as no change, the player was
    # never entered into it (no EnterZone credit, no calls; the zone instance kept the zone it came
    # from), and the client's report of it then agreed with the session and changed nothing either.
    # A location names its zone for a recall to a bind point, `/c tp`, `/c teleport location` and
    # `/stuck`: a player given "Helping Hamhorn" (7118) by its call in Belabog Containment Camp
    # (1756) and taken to District Falls (1805) stayed in 1756 for the zone instance. Elsewhere
    # (no zone map) the player enters the location's zone here (`WorldZone.named/2`), and first: the periodic save
    # that comes due as the position is applied stores the zone of this place then, not of the last one.
    # The calls of the zone the move takes the player into (rung while the position is applied,
    # below) wait until the client reports that zone: it drops a call for a zone it has not reached
    # (`BezgelorProtocol.HeldCalls`).
    state =
      state
      |> Map.update!(:session_data, &HeldCalls.start/1)
      |> WorldZone.teleported(position)
      |> WorldZone.named(zone_id)
      |> MovementHandler.apply_movement(position, rotation)
      |> put_in([Access.key(:session_data), :relocating], hold_until)
      |> put_in(
        [Access.key(:session_data), :settling_until],
        System.monotonic_time(:millisecond) + relocate_settle_ms()
      )
      |> CreatureView.maybe_sync()

    Logger.info(
      "Teleporting #{character.name} (#{character.id}) within world #{spawn.world_id} " <>
        "zone #{zone_id} to #{inspect(position)} (#{if location[:loading_screen] == false, do: "no "}loading screen, no world change)"
    )

    :telemetry.execute([:bezgelor, :teleport, :in_world], %{count: 1}, %{
      world_id: spawn.world_id,
      source: location[:source] || :unknown
    })

    teleport_events(character, session, spawn, location[:source])

    # (`loading_screen: false`: a door between two places the client has loaded, which cuts from one to the other)
    screen =
      if location[:loading_screen] == false,
        do: [],
        else: [{:server_loading_screen, encode(%ServerLoadingScreen{})}]

    # The camera goes behind the player, as in a recording of the live game (docs/design/designed-values.md);
    # without this it kept the way it looked before.
    turned =
      if (screen != [] or location[:turn_camera] == true) and location[:rotation] != nil,
        do: [
          {:server_game_camera_rotation,
           encode(%ServerGameCameraRotation{yaw: elem(rotation, 0) / 1, pitch: @arrival_pitch})}
        ],
        else: []

    # A camera that a fall has left behind follows the player again.
    {camera, session_data} = BezgelorProtocol.FixedCamera.arrived(state.session_data)

    {:ok,
     [control_remove(), {:server_entity_command, command}] ++
       screen ++
       [
         {:server_movement_control,
          encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: unit})}
       ] ++ turned ++ camera, %{state | session_data: session_data}}
  end

  @doc """
  How long after an in-world teleport the client's movement is ignored at most, waiting for
  its acknowledgement of the control (ms; `config :bezgelor_world, :relocate_hold_ms`). A
  client that never acknowledges moves again after it.
  """
  @spec relocate_hold_ms() :: non_neg_integer()
  def relocate_hold_ms, do: Application.get_env(:bezgelor_world, :relocate_hold_ms, 5_000)

  @doc """
  How long after an in-world teleport a quest step's move waits (ms; `config :bezgelor_world,
  :relocate_settle_ms`; designed, docs/design/designed-values.md, "Objective teleports"): the
  client's loading screen for the teleport is still up.
  """
  @spec relocate_settle_ms() :: non_neg_integer()
  def relocate_settle_ms, do: Application.get_env(:bezgelor_world, :relocate_settle_ms, 2_000)

  # How often a waiting move looks again for the client's world entry or control acknowledgement.
  @wait_step_ms 250

  @doc """
  How long a move the server makes by itself (a quest step's, `BezgelorWorld.ObjectiveTeleports`)
  must still wait, in ms; 0 when it can go now. It waits while a world change is loading
  (`:pending_teleport`; the teleport would be refused and lost), for `relocate_settle_ms/0`
  after an in-world teleport, and until the client has acknowledged the control that teleport
  gave back (`:relocating`, at most `relocate_hold_ms/0`).
  """
  @spec wait_ms(map()) :: non_neg_integer()
  def wait_ms(session) do
    now = System.monotonic_time(:millisecond)
    settle = max((session[:settling_until] || now) - now, 0)

    cond do
      session[:pending_teleport] -> @wait_step_ms
      settle > 0 -> settle
      is_integer(session[:relocating]) and session.relocating > now -> @wait_step_ms
      true -> 0
    end
  end

  @doc """
  The entity commands that put a unit at `position` facing
  `rotation` while the server holds its control: off any platform it stands on,
  then the client derives the state (ground snapping), then the facing and the
  position, without blending.

  The platform comes first: a client standing on a lift or another moving
  platform takes a position as relative to the platform, so without it a
  teleport from a lift put the player far off the map (the taxi's
  `BezgelorProtocol.TaxiFlight.off_vehicle_commands/2` leaves its vehicle the
  same way).
  """
  @spec relocate_commands({float(), float(), float()}, {float(), float(), float()}) :: [map()]
  def relocate_commands(position, rotation) do
    [
      %{type: :set_platform, unit_id: 0},
      %{type: :set_state_default},
      %{type: :set_move_defaults, blend: false},
      %{type: :set_rotation, rotation: rotation, blend: false},
      %{type: :set_position, position: position, blend: false}
    ]
  end

  @doc """
  The packets that put the unit the player controls (`unit`) back at `position`
  facing `rotation` without a loading screen: what ends an in-world teleport
  (`relocate/2`) - control taken (ServerMovementControlRemove), a server entity
  command with the position (`relocate_commands/2`), control given back
  (ServerMovementControl, which the client acknowledges with 0x0635). The movement
  check's correction (`BezgelorProtocol.MovementCheck`, `:reject` mode).
  """
  @spec correction(
          non_neg_integer(),
          {number(), number(), number()},
          {number(), number(), number()}
        ) :: packets()
  def correction(unit, position, rotation) do
    [
      control_remove(),
      {:server_entity_command,
       CreatureMovement.encode(unit, relocate_commands(position, rotation))},
      {:server_movement_control,
       encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: unit})}
    ]
  end

  @doc """
  The zone carried the connection's player to `position` itself (a script's
  `{:push, who, position}`: a launcher, an ejector panel, a transfer between the rooms of an
  instance): the client's side of it. The client drops a ServerEntityCommand for a unit it
  controls (its handler, 0x14057a830, applies the commands only when unit +0xD50 is 0;
  docs/research/2026-10-13-leap-landing.md), so the unit is moved the way an in-world teleport
  moves it: control taken, the position, control given back (`correction/3`), and with
  `loading_screen: true` the client's loading screen for the world it is in before the control
  comes back (a far carry, where the world around the destination has to load). The client's
  movement is ignored until it acknowledges the control (`:relocating`), as after `relocate/2`:
  what it sent before came from where it stood. The player stays in its zone instance, and
  nothing is saved or announced: the zone has moved the entity already.

  With `flight: %{ms: ms, height: metres}` (and `spins:`, `hitch:`) the unit flies there first (a
  launcher's throw): the control is taken, the unit follows an arc for `ms` (`flight_commands/3`), and `landed/1`,
  which the connection calls when the time is over, puts it down and gives the control back.

  Returns `{packets, state}`.
  """
  @spec carried(map(), {number(), number(), number()}, keyword()) :: {packets(), map()}
  def carried(state, position, opts \\ []) do
    session = state.session_data

    case session[:entity] do
      nil ->
        {[], state}

      entity ->
        unit = session[:control_guid] || session[:entity_guid]
        # (`yaw:` the way the unit faces on arrival)
        turned = if is_number(Keyword.get(opts, :yaw)), do: {Keyword.get(opts, :yaw) / 1, 0.0, 0.0}, else: nil
        rotation = turned || entity.rotation || {0.0, 0.0, 0.0}
        now = System.monotonic_time(:millisecond)
        [remove, command, control] = correction(unit, position, rotation)

        screen =
          if Keyword.get(opts, :loading_screen, false),
            do: [{:server_loading_screen, encode(%ServerLoadingScreen{})}],
            else: []

        moved =
          state
          |> MovementHandler.apply_movement(position, turned)
          |> CreatureView.maybe_sync()

        case flight(opts, entity.position, position) do
          nil ->
            {[remove, command] ++ screen ++ [control],
             put_in(moved.session_data[:relocating], now + relocate_hold_ms())}

          %{ms: ms} = flight ->
            # The unit flies there while the server holds its control; `landed/1` ends it.
            flight = flight |> Map.put(:clock, BezgelorCore.EntityClock.now()) |> Map.put_new(:facing, elem(rotation, 0) / 1)
            path = CreatureMovement.encode(unit, flight_commands(entity.position, position, flight))

            state =
              moved
              |> put_in([Access.key(:session_data), :relocating], now + ms + relocate_hold_ms())
              |> put_in([Access.key(:session_data), :carry_flight], %{
                unit: unit,
                position: position,
                rotation: rotation,
                ms: ms,
                # (a throw's landing does no fall damage unless it says so; nothing deals fall damage yet)
                fall_damage: flight[:fall_damage] == true
              })

            {[remove, {:server_entity_command, path}], state}
        end
    end
  end

  @doc """
  The end of a carry that flies (`carried/3` with `flight:`): the unit is put down where it was
  going and the control is given back, as a carry without a flight ends. Returns
  `{packets, state}`; nothing when no flight is under way.
  """
  @spec landed(map()) :: {packets(), map()}
  def landed(state) do
    case state.session_data[:carry_flight] do
      %{unit: unit, position: position, rotation: rotation} ->
        [_remove, _command, control] = correction(unit, position, rotation)
        # The unit stands where it comes down: the velocity of the throw ends with it (a client that
        # got its control back with the last velocity key still on slid on from the landing).
        commands = [%{type: :set_velocity_defaults, blend: false} | relocate_commands(position, rotation)]
        command = {:server_entity_command, CreatureMovement.encode(unit, commands)}
        hold_until = System.monotonic_time(:millisecond) + relocate_hold_ms()

        session =
          state.session_data |> Map.delete(:carry_flight) |> Map.put(:relocating, hold_until)

        {[command, control], %{state | session_data: session}}

      _ ->
        {[], state}
    end
  end

  # The flight of a carry (`flight: %{ms: ms, height: metres}`), when there is somewhere to fly.
  defp flight(opts, from, to) do
    case Keyword.get(opts, :flight) do
      %{ms: ms, height: height} = flight when is_number(ms) and ms > 0 and is_number(height) ->
        # (`hold: true`: flown however short the way, to keep the unit in the server's hands for `ms`: a player held
        # in the air until its client has loaded the ship it is to stand on)
        if is_tuple(from) and (flight[:hold] == true or BezgelorCore.MovementBudget.distance(from, to) > 1.0),
          do: flight,
          else: nil

      _ ->
        nil
    end
  end

  # (NexusForever's forced movement: a key every 100 ms; StateFlags Velocity 0x01, Fall 0x08,
  # RotationWhileFalling 0x040000)
  @flight_step_ms 100
  @state_velocity 0x0001
  @state_fall 0x0008
  @state_rotation_while_falling 0x04_0000

  @doc """
  The entity commands that throw a unit from `from` to `to` in `flight.ms` along an arc
  `flight.height` metres high at its middle, for a unit whose control the server holds. They are
  the commands of NexusForever's forced movement (`ForcedMovementGenerator`, the ForcedMove
  spell effect: reference), a key every 100 ms:

    * **position keys** (SetPositionKeys) along the parabola of a throw whose top is `height`
      above the straight line (the effect's dataBits06; its gravity is `8 * height / seconds²`).
      `hitch: %{after_m: metres, right_m: metres}` adds one more key right after the first key
      that far along the way, the same point moved `right_m` to the right of the direction of
      travel: the little sidestep of a throw as it clears the edge of the room it leaves (ours);
    * **velocity keys** (SetVelocityKeys): the velocity of that parabola at each key, and none at
      the last (ours: the unit stops where it lands);
    * **rotation keys** (SetRotationKeys) when it spins: `spins` turns (the effect's dataBits08)
      about the vertical at one speed, ending the way the unit faced (`facing`, a yaw: the
      callers give the unit's own; without one, the way it flies). A unit that does not spin gets
      no rotation keys and keeps its facing;
    * **state keys** (SetStateKeys): falling with a velocity for the time of the flight
      (and turning while it falls, when it spins), then nothing: the pose of a fall, not a run.

  The times of the keys are entity time: they count from `flight.clock` (0 when absent), and the
  callers give the entity clock (`BezgelorCore.EntityClock.now/0`), as NexusForever adds its
  movement time to each key.
  """
  @spec flight_commands({number(), number(), number()}, {number(), number(), number()}, map()) ::
          [map()]
  def flight_commands({fx, fy, fz}, {tx, ty, tz}, %{ms: ms, height: height} = flight) do
    {dx, dy, dz} = {tx - fx, ty - fy, tz - fz}
    length = max(:math.sqrt(dx * dx + dz * dz), 0.001)
    seconds = ms / 1000
    clock = flight[:clock] || 0
    at_clock = fn keys -> for({at, v} <- keys, do: {rem(clock + at, 0x1_0000_0000), v}) end
    # (to the right of the direction of travel, the model's forward being -Z and Y up)
    {rx, rz} = {-dz / length, dx / length}
    steps = ceil(ms / @flight_step_ms)
    times = for i <- 0..steps, do: min(i * @flight_step_ms, round(ms))

    arc =
      for at <- times do
        t = at / ms
        {at, {fx + dx * t, fy + dy * t + 4 * height * t * (1 - t), fz + dz * t}, length * t}
      end

    velocities =
      for at <- times do
        t = at / ms
        # (it comes to a stop where it lands: the last key has no velocity)
        if at >= ms,
          do: {at, {0.0, 0.0, 0.0}},
          else: {at, {dx / seconds, (dy + 4 * height * (1 - 2 * t)) / seconds, dz / seconds}}
      end

    positions =
      case flight[:hitch] do
        %{after_m: after_m, right_m: right_m} when after_m < length ->
          {before, [{at, {x, y, z}, _} = key | rest]} = Enum.split_while(arc, fn {_, _, along} -> along < after_m end)
          {next_at, _, _} = List.first(rest) || key
          sidestep = {at + div(max(next_at - at, 2), 2), {x + rx * right_m, y, z + rz * right_m}, 0.0}
          before ++ [key, sidestep] ++ rest

        _ ->
          arc
      end

    spins = flight[:spins] || 0
    # (the model's forward is -Z: NexusForever's spline facing)
    yaw = flight[:facing] || :math.atan2(-dx, -dz)

    # (NexusForever RotationKeyGenerator: the angle at each key counts back from the end, within a turn)
    turn =
      if spins != 0 do
        rate = spins * 2 * :math.pi() / seconds
        keys = for at <- times, do: {at, {wrap(yaw + (at - ms) / 1000 * rate), 0.0, 0.0}}
        [%{type: :set_rotation_keys, keys: at_clock.(keys), blend: false}]
      else
        []
      end

    falling = Bitwise.bor(Bitwise.bor(@state_velocity, @state_fall), if(spins != 0, do: @state_rotation_while_falling, else: 0))

    [
      %{type: :set_position_keys, keys: at_clock.(for({at, position, _} <- positions, do: {at, position})), blend: false},
      %{type: :set_velocity_keys, keys: at_clock.(velocities), blend: false}
    ] ++ turn ++ [%{type: :set_state_keys, keys: at_clock.([{0, falling}, {round(ms), 0}])}]
  end

  # An angle in (-pi, pi].
  defp wrap(angle) do
    two_pi = 2 * :math.pi()
    a = angle - two_pi * Float.floor((angle + :math.pi()) / two_pi)
    if a <= -:math.pi(), do: a + two_pi, else: a
  end

  defp zone_cast(fun) do
    fun.()
  catch
    :exit, _ -> :ok
  end

  # session.teleported (with its kind: gm, recall, spell, script, instance, taxi),
  # and session.zone_changed when the map changes.
  defp teleport_events(character, session, spawn, source) do
    attrs = %{
      character_id: character.id,
      account_id: session[:account_id],
      from_world_id: session[:world_id],
      world_id: spawn.world_id,
      world_zone_id: spawn.zone_id,
      instance_id: spawn.instance_id
    }

    Bezgelor.Events.emit(:session_teleported, Map.put(attrs, :kind, source || :unknown))

    if session[:world_id] != spawn.world_id,
      do: Bezgelor.Events.emit(:session_zone_changed, attrs)
  end

  @doc "The spell deadlines awaiting admission to the destination or a forced return."
  @spec carried_spell_state(map()) :: map()
  def carried_spell_state(session) do
    pending = session[:pending_teleport] || %{}

    %{
      cooldowns: session[:carried_cooldowns] || %{},
      shared_cooldowns: Map.get(pending, :shared_cooldowns, %{}),
      shared_cooldown_resets: Map.get(pending, :shared_cooldown_resets, %{}),
      cooldown_auras: Map.get(pending, :cooldown_auras, %{}),
      cooldown_windows: Map.get(pending, :cooldown_windows, %{}),
      carried_buffs: Map.get(pending, :carried_buffs, []),
      # The player has others that are only in the table (`BezgelorDb.CharacterBuffs`): the next entry reads them.
      buffs_unread: Map.get(pending, :buffs_unread, false),
      charges: Map.get(pending, :charges, %{})
    }
  end

  # The player leaves the public events of the world it is in before the client is told to change world.
  # ServerChangeWorld (0x1403b6de0) resets every event of the client without telling its interface
  # (0x1405f4df0), and a ServerPublicEventLeave for an event that is not running is refused before it fires
  # `PublicEventLeave` (0x1405f2e90), whatever its reason: the event then stayed on the tracker until
  # /reloadui (issue 1329). The zone's own leave message comes after the world change, so it can't do this.
  defp event_leaves(spell_state) do
    for id <- Map.get(spell_state, :public_events, []),
        do: {:server_public_event_leave, encode(%ServerPublicEventLeave{event_id: id})}
  end

  # The player leaves its zone instance (the other players are told it's gone)
  # and stops viewing creatures. The world keys are dropped so movement and
  # casts sent while the client loads go nowhere (NexusForever: no control).
  defp leave_map(state, target_key) do
    session = state.session_data
    guid = session[:entity_guid]
    world_id = session[:world_id]
    same_instance? = target_key != nil and session[:zone_key] == target_key

    result =
      if guid != nil and world_id != nil,
        do: safe_leave({world_id, session[:instance_id] || 1}, guid, same_instance?)

    case result do
      :stale ->
        :stale

      {:ok, entity, spell_state, active_spec} ->
        left_map(state, same_instance?, entity, spell_state, active_spec)

      _ ->
        # Only the forced return from a failed entry can leave with a
        # transfer still pending. A vanished source otherwise has no spells, but the persistent buffs are written down.
        previous_spec = get_in(session, [:pending_teleport, :previous_spec])
        spell_state = carried_spell_state(session)
        spell_state = if session[:pending_teleport], do: spell_state, else: %{spell_state | buffs_unread: true}
        left_map(state, same_instance?, session[:entity], spell_state, previous_spec)
    end
  end

  defp left_map(state, same_instance?, entity, spell_state, previous_spec) do
    session = state.session_data

    # An instanced world's occupancy (unload timer, group checks). Not when the destination is the instance the
    # player is in already: the place the destination reserved would be cleared with it, and the player would
    # come in as nobody's (a log in back into a run, then `!instance enter`).
    held_zone = if same_instance?, do: session[:zone_key]

    unless same_instance? do
      BezgelorWorld.Instances.left(session[:zone_key], session[:character_id], :teleport)
    end

    CreatureView.clear(session)

    session =
      session
      |> Map.drop([
        :entity_guid,
        :world_id,
        :control_guid,
        :mount_guid,
        :visible_creatures,
        :last_view_sync,
        :zone_key,
        :zone_move_state
      ])
      |> Map.put(:entity, entity)

    {%{state | session_data: session}, entity, spell_state, previous_spec, held_zone}
  end

  defp safe_leave(zone, guid, same_instance?) do
    BezgelorWorld.Zone.Instance.transfer_out(zone, guid, :with_spec, same_instance?, self())
  catch
    :exit, _ -> :error
  end

  # `not_written` is called when that is not written in time, and when the character cannot be read.
  defp reload_character(session, not_written \\ fn -> :ok end) do
    # The zone left behind may still be writing the character (experience, quest
    # progress: BezgelorDb.WriteBehind); the next zone starts from what it wrote.
    if BezgelorDb.WriteBehind.flush(session[:character_id]) != :ok, do: not_written.()

    case session[:account_id] &&
           Characters.get_character(session[:account_id], session[:character_id]) do
      %{} = character -> character
      _ -> session[:character]
    end
  rescue
    error ->
      Logger.warning("Could not read the character for a teleport: #{Exception.message(error)}")
      not_written.()
      session[:character]
  end

  defp save_location(character, spawn) do
    {x, y, z} = spawn.position
    {rx, ry, rz} = spawn.rotation

    attrs = %{
      location_x: x,
      location_y: y,
      location_z: z,
      rotation_x: rx,
      rotation_y: ry,
      rotation_z: rz,
      world_id: spawn.world_id,
      world_zone_id: spawn.zone_id
    }

    case is_struct(character, BezgelorDb.Schema.Character) &&
           Characters.update_position(character, attrs) do
      {:ok, updated} ->
        updated

      {:error, reason} ->
        Logger.warning("Could not save teleport destination: #{inspect(reason)}")
        Map.merge(character, attrs)

      _ ->
        Map.merge(character, attrs)
    end
  rescue
    error ->
      Logger.warning("Could not save teleport destination: #{Exception.message(error)}")
      character
  end

  defp control_remove,
    do: {:server_movement_control_remove, encode(%ServerMovementControlRemove{})}

  defp generic_error(error),
    do: {:server_generic_error, encode(%ServerGenericError{error: error})}

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
