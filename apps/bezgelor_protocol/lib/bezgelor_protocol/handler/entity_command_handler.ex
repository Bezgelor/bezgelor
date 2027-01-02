defmodule BezgelorProtocol.Handler.EntityCommandHandler do
  @moduledoc """
  Handles ClientEntityCommand packets (opcode 0x0637).

  This is the primary movement packet sent by the client. It contains
  a list of entity commands that describe movement, rotation, and state changes.

  ## Packet Structure (from NexusForever)

  - Time: uint32 - client timestamp
  - CommandCount: uint32 - number of commands
  - Commands: list of EntityCommand structures
    - Command: 5 bits - EntityCommand enum value
    - Model: variable - command-specific data

  ## EntityCommand Types

  - SetTime (0): Time synchronization
  - SetPlatform (1): Platform attachment
  - SetPosition (2): Position update
  - SetPositionKeys (3): Position keyframes
  - SetPositionPath (4): Path following
  - SetPositionSpline (5): Spline movement
  - SetPositionMultiSpline (6): Multi-spline movement
  - SetPositionProjectile (7): Projectile movement
  - SetVelocity (8): Velocity update
  - SetVelocityKeys (9): Velocity keyframes
  - SetVelocityDefaults (10): Reset velocity
  - SetMove (11): Movement state
  - SetMoveKeys (12): Movement keyframes
  - SetMoveDefaults (13): Reset movement
  - SetRotation (14): Rotation update
  - SetRotationKeys (15): Rotation keyframes
  - SetRotationSpline (16): Rotation spline
  - SetRotationMultiSpline (17): Multi-spline rotation
  - SetRotationFaceUnit (18): Face target unit
  - SetRotationFacePosition (19): Face position
  - SetRotationSpin (20): Spin rotation
  - SetRotationDefaults (21): Reset rotation
  - SetScale (22): Scale update
  - SetScaleKeys (23): Scale keyframes
  - SetState (24): State update
  - SetStateKeys (25): State keyframes
  - SetStateDefault (26): Reset state
  - SetMode (27): Mode update
  - SetModeKeys (28): Mode keyframes
  """

  @behaviour BezgelorProtocol.Handler
  @compile {:no_warn_undefined,
            [BezgelorWorld.VisibilityBroadcaster, BezgelorWorld.Zone.Instance]}

  alias BezgelorCore.{EntityClock, MoverClock}
  alias BezgelorProtocol.Falling
  alias BezgelorProtocol.Handler.MovementHandler
  alias BezgelorProtocol.MovementCheck
  alias BezgelorProtocol.Packets.World.ClientEntityCommand
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.VisibilityBroadcaster
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @impl true
  # On a taxi the server moves the player (BezgelorProtocol.TaxiFlight): the
  # client has no control, and anything it still sends is neither relayed nor
  # applied.
  def handle(_payload, %{session_data: %{taxi_flight: _}} = state), do: {:ok, state}

  # After an in-world teleport, until the client acknowledges the control given back
  # (0x0635, `MovementControlAckHandler`): what it still sends is from before the teleport,
  # where it stood (report 45: it put the player back on the pad it had left, which fired
  # again). Neither relayed nor applied; a client that never acknowledges moves again
  # after `BezgelorProtocol.Teleport.relocate_hold_ms/0`.
  def handle(payload, %{session_data: %{relocating: until}} = state) do
    if System.monotonic_time(:millisecond) < until,
      do: {:ok, note_dropped_state(payload, state)},
      else: handle(payload, %{state | session_data: Map.delete(state.session_data, :relocating)})
  end

  def handle(payload, state) do
    case ClientEntityCommand.read(payload) do
      {:ok, packet} ->
        unless packet.complete do
          Logger.debug(
            "[EntityCommand] Stopped at an unsupported command after #{length(packet.commands)}/#{packet.command_count}"
          )
        end

        # Keyframed movement (a fall's packets ran 95-334 bytes on vm1): which commands came,
        # and whether a SetPosition was among them (the fall detector reads only SetPosition).
        if Enum.any?(
             packet.commands,
             &(match?({:other, id} when id in [9, 12, 15, 25], &1) or
                 match?({:set_position_keys, _}, &1))
           ) do
          Logger.debug(
            "[EntityCommand] keyframed: #{inspect(Enum.map(packet.commands, fn {:other, id} -> id; {tag, _} -> tag end))} " <>
              "position #{inspect(ClientEntityCommand.position(packet))}"
          )
        end

        state = measure_clock(state, packet)

        # On a lift the client's positions are relative to it: the server works with the
        # zone's (the others are sent what the client sent).
        {state, packet, ridden?} = on_platform(packet, Falling.note(state, packet))
        packet = flown_to_its_end(packet, state)
        state = note_player_state(packet, state)

        # The server checks how far the player could have moved (MovementCheck): in
        # :reject mode a position that fails is neither relayed nor applied, and the
        # client is put back.
        case if(ridden?, do: {:ok, state}, else: check_movement(packet, state)) do
          {:ok, state} ->
            broadcast_movement(packet, payload, state)

            # The player's own StateFlags can make or break a unit use in water (`Zone.Carried`):
            # tell the zone before the movement of the same packet, so the packet that starts to
            # swim is judged by its own flags.
            state = tell_player_state(state)

            state =
              packet
              |> apply_position(state)
              |> BezgelorProtocol.CreatureView.maybe_sync()

            {:ok, state}

          {:reject, state, packets} ->
            {:reply_multi_world_encrypted, packets, state}
        end

      {:error, reason} ->
        Logger.warning("[EntityCommand] Failed to parse: #{inspect(reason)}")
        {:ok, state}
    end
  end

  # How long after a ForcedMove of the server's (`server_moved/1`) the client's answer is taken for that move. The
  # answer comes a round trip and up to one movement packet (some 130 ms) later. Designed.
  @flight_answer_ms 2_000

  @doc """
  The zone moved the player with a ForcedMove, which the player's own client flies: its next SetPositionKeys are
  that flight.
  """
  @spec server_moved(map(), integer()) :: map()
  def server_moved(state, now \\ System.monotonic_time(:millisecond)),
    do: put_in(state, [Access.key(:session_data), :flight_answer_until], now + @flight_answer_ms)

  # The client's answer to a ForcedMove: the place it set out from, and the whole flight as keys. The zone has had the
  # player at the end of the move since it began, and the client reports no place until it has landed. Taken by its
  # SetPosition, the answer put the player back at the take-off for the whole flight, and what the move casts as it
  # lands (Leap's hit, 700 ms after the press) fell there when the report of the landing came later than that. So the
  # player is where the client's flight ends, which also says what the zone cannot know: a wall in the way, a slope.
  # On a platform the places are relative to it, and stay as they were.
  defp flown_to_its_end(packet, %{session_data: %{flight_answer_until: until} = session}) do
    with nil <- session[:platform],
         {_, _, _} = place <- ClientEntityCommand.flight_end(packet),
         true <- System.monotonic_time(:millisecond) <= until do
      %{packet | commands: packet.commands ++ [{:set_position, place}]}
    else
      _ -> packet
    end
  end

  defp flown_to_its_end(packet, _state), do: packet

  # A player standing on a platform unit sends SetPlatform(unit) and then positions relative to
  # it (docs/research/2026-10-10-taxis.md). For a lift (`BezgelorWorld.Zone.Lifts`) or
  # a Platform unit of the zone, moving or not (`BezgelorWorld.Zone.Platforms`), the position is turned into the
  # zone's before the server checks and keeps it (`session_data.platform`: `{unit, :lift | :other}` or nil, what the
  # client last said). Any other platform (a mount, a vehicle) is left as it was.
  defp on_platform(packet, state) do
    state = note_platform(ClientEntityCommand.platform(packet), packet, state)

    case state.session_data[:platform] do
      {unit, :lift} ->
        case relative_to_world(packet, unit, state) do
          :gone ->
            off_gone_platform(packet, unit, state)

          world ->
            # (the zone turned the position: the platform is there)
            state = if world != packet, do: forget_gone(state), else: state
            # A ride: a relative position the platform turned into the zone's, of a player who got on beside it.
            {state, world, world != packet and match?({^unit, true}, state.session_data[:riding])}
        end

      # A platform that went before the client landed on it: the zone did not know it when the client named it.
      {unit, :other} ->
        if off_the_map?(packet, state),
          do: off_gone_platform(packet, unit, state),
          else: {state, packet, false}

      _ ->
        {state, packet, false}
    end
  end

  # The platform the client named has left the zone (the Secret Stepstones, 30 s after a use), and the client has not
  # been told yet: its position is still relative to it. Taken as the zone's it would put the player at the map's
  # origin, so the server keeps the last place until the client steps off, for `@gone_ms` at most.
  @gone_ms 2_000
  # How near a platform a player gets on it (`note_ride/3`).
  @boarding_m 40.0

  # A movement packet longer than this is not relayed. The longest one seen from a client is 334 bytes
  # (docs/design/designed-values.md, "Movement: the clock of a relayed player").
  @longest_relayed_bytes 8_192

  defp off_gone_platform(packet, unit, state) do
    now = System.monotonic_time(:millisecond)

    since =
      case state.session_data[:platform_gone] do
        {^unit, since} -> since
        _ -> now
      end

    state = put_in(state, [Access.key(:session_data), :platform_gone], {unit, since})

    if now - since <= @gone_ms,
      do: {state, %{packet | commands: Enum.reject(packet.commands, &match?({:set_position, _}, &1))}, false},
      else: {state, packet, false}
  end

  defp forget_gone(state), do: %{state | session_data: Map.delete(state.session_data, :platform_gone)}

  # Is the position small enough to be relative to a platform, and too far from the player's last place to be one of the
  # zone's? The connection's place follows every move the server makes itself (`MovementCheck`).
  defp off_the_map?(packet, state) do
    with {x, y, z} = position <- ClientEntityCommand.position(packet),
         true <- relative?(position),
         %{position: {px, py, pz}} <- state.session_data[:entity] do
      :math.sqrt((x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2) > @boarding_m
    else
      _ -> false
    end
  end

  defp note_platform(nil, _packet, state), do: state

  defp note_platform(unit, _packet, state) do
    zone = zone_of(state)

    kind =
      cond do
        unit == 0 -> nil
        zone == nil -> {unit, :other}
        match?({:ok, _}, ZoneInstance.platform_to_world(zone, unit, {0.0, 0.0, 0.0})) -> {unit, :lift}
        true -> {unit, :other}
      end

    state = note_ride(if(unit == 0, do: forget_gone(state), else: state), zone, kind)

    guid = state.session_data[:entity_guid]
    if zone != nil and guid != nil, do: ZoneInstance.player_platform(zone, guid, unit)

    put_in(state, [Access.key(:session_data), :platform], kind)
  end

  # A rider on a platform the zone moves is moved by the server's own platform, not by its feet: the
  # movement check stands aside for its relative positions. A ride starts only beside the platform (the
  # position the server holds is within `@boarding_m` of it), and stepping off is free, as after any
  # change of what moves the player: the server's last position may be where a rider who stood still
  # got on.
  defp note_ride(state, zone, {unit, :lift}) do
    cond do
      match?({^unit, true}, state.session_data[:riding]) -> state
      boarding?(state, zone, unit) -> put_in(state.session_data[:riding], {unit, true})
      true -> state
    end
  end

  defp note_ride(%{session_data: %{riding: _}} = state, _zone, _kind) do
    MovementCheck.control_changed(%{state | session_data: Map.delete(state.session_data, :riding)})
  end

  defp note_ride(state, _zone, _kind), do: state

  defp boarding?(state, zone, unit) do
    with %{position: {x, y, z}} <- state.session_data[:entity],
         {:ok, {px, py, pz}} <- ZoneInstance.platform_to_world(zone, unit, {0.0, 0.0, 0.0}) do
      :math.sqrt((x - px) ** 2 + (y - py) ** 2 + (z - pz) ** 2) <= @boarding_m
    else
      _ -> false
    end
  end

  # A relative position is a few metres at most, or some 30 m on top of a large hull (Hycrest's Chua Warblimp, 29 m
  # above its origin); a larger one is the world's (a teleport the client did not reset its platform for), and
  # ends the ride as far as the server is concerned.
  defp relative_to_world(packet, unit, state) do
    with {_, _, _} = relative <- ClientEntityCommand.position(packet),
         true <- relative?(relative),
         zone when zone != nil <- zone_of(state),
         {:ok, world} <- ZoneInstance.platform_to_world(zone, unit, relative) do
      %{packet | commands: Enum.map(packet.commands, &world_command(&1, world))}
    else
      :error -> :gone
      _ -> packet
    end
  end

  defp relative?({x, y, z}), do: abs(x) < 30 and abs(y) < 40 and abs(z) < 30

  defp world_command({:set_position, _}, world), do: {:set_position, world}
  defp world_command(command, _world), do: command

  defp zone_of(state) do
    case state.session_data[:world_id] do
      nil -> nil
      world_id -> {world_id, state.session_data[:instance_id] || 1}
    end
  end

  # The StateFlags of the player's own unit, as its client last said them (`session_data.own_move_state`), and what the
  # zone was last told of them (`:zone_move_state`, cleared for a new zone). The client sends SetState only when its
  # value changes, so one that comes with a packet the server does not use is kept as well. A mount's, vehicle's or
  # ghost's packet is not the player's (`Falling` keeps the last of any of them).
  defp note_player_state(packet, state) do
    flags = ClientEntityCommand.state(packet)

    if is_integer(flags) and player_packet?(state),
      do: put_in(state, [Access.key(:session_data), :own_move_state], flags),
      else: state
  end

  defp note_dropped_state(payload, state) do
    case ClientEntityCommand.read(payload) do
      {:ok, packet} -> note_player_state(packet, state)
      _ -> state
    end
  end

  defp tell_player_state(%{session_data: %{pending_teleport: _}} = state), do: state

  defp tell_player_state(%{session_data: %{own_move_state: flags} = session} = state) do
    with true <- flags != session[:zone_move_state],
         world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      ZoneInstance.player_state({world_id, session[:instance_id] || 1}, guid, flags)
      %{state | session_data: Map.put(session, :zone_move_state, flags)}
    else
      _ -> state
    end
  end

  defp tell_player_state(state), do: state

  defp player_packet?(state) do
    session = state.session_data
    guid = session[:entity_guid]
    control = session[:control_guid]

    not (control != nil and control != guid) and session[:mount_guid] == nil and
      not match?({_unit, :other}, session[:platform])
  end

  # Positions the client sends while a teleport is pending are ignored (below), so
  # they aren't checked either.
  defp check_movement(_packet, %{session_data: %{pending_teleport: _}} = state), do: {:ok, state}

  defp check_movement(packet, state),
    do: MovementCheck.check(state, ClientEntityCommand.position(packet))

  # The server owns the player's position: update it from the client's
  # SetPosition/SetRotation so logout saves, trigger volumes and visibility work.
  # While a teleport is pending the player controls nothing (NexusForever
  # SetControl(null)): movement the client still sends is ignored, so it can't
  # overwrite the destination.
  #
  # The client sends only the commands whose value changed since its last packet
  # (its queue drops a command equal to the last one sent in its group,
  # WildStar64.exe 0x140799e80 / 0x140799880), so turning on the spot sends
  # SetRotation without SetPosition, and facing a unit (0x14039daf0) a SetRotation
  # of its own: a packet with only a facing still turns the player.
  defp apply_position(_packet, %{session_data: %{pending_teleport: _}} = state), do: state

  defp apply_position(packet, state) do
    position = ClientEntityCommand.position(packet)
    facing = ClientEntityCommand.facing(packet)
    # Only a SetRotation is a rotation. A facing on a unit or a point is not: a `with` without an
    # `else` would return it unchanged, and the connection's entity would hold `{:face_unit, guid}`
    # as its rotation (the periodic save then crashed on it, 1.2.0 journal, 2026-12-09).
    rotation =
      case facing do
        {:rotation, r} -> r
        _ -> nil
      end

    # The zone instance owns the authoritative position; the connection keeps
    # its own copy for trigger volumes, its creature view and periodic saves.
    with world_id when not is_nil(world_id) <- state.session_data[:world_id],
         guid when not is_nil(guid) <- state.session_data[:entity_guid] do
      zone = {world_id, state.session_data[:instance_id] || 1}

      # Swimming starts the breath meter (BezgelorWorld.Zone.Breath). Before the movement: the packet that walks out of
      # the water is judged as walking (`Zone.Carried`).
      if (mode = ClientEntityCommand.mode(packet)) != nil,
        do: ZoneInstance.player_mode(zone, guid, mode)

      cond do
        position != nil -> ZoneInstance.player_moved(zone, guid, position, rotation)
        facing != nil -> ZoneInstance.player_turned(zone, guid, facing)
        true -> :ok
      end

      # A facing on a unit or a point (SetRotationFaceUnit, SetRotationFacePosition)
      # beside a SetPosition: the zone resolves it against the new position.
      if position != nil and match?({kind, _} when kind in [:face_unit, :face_position], facing),
        do: ZoneInstance.player_turned(zone, guid, facing)
    end

    cond do
      position != nil -> MovementHandler.apply_movement(state, position, rotation)
      rotation != nil -> state |> MovementHandler.apply_rotation(rotation) |> note_turn(packet)
      facing != nil -> note_turn(state, packet)
      true -> state
    end
  end

  # The first facing-only packet of a session, logged at debug with its commands: the
  # wire evidence that the client turns without a SetPosition.
  defp note_turn(%{session_data: %{turn_seen: true}} = state, _packet), do: state

  defp note_turn(state, packet) do
    commands =
      Enum.map(packet.commands, fn
        {:other, id} -> id
        {tag, _} -> tag
      end)

    Logger.debug(
      "[EntityCommand] #{state.session_data[:entity_guid]} turned without moving " <>
        "(#{inspect(ClientEntityCommand.facing(packet))}; commands #{inspect(commands)})"
    )

    put_in(state, [Access.key(:session_data), :turn_seen], true)
  end

  # How far the client's clock is from the entity clock, measured with every movement packet
  # (`BezgelorCore.MoverClock`): the relay puts the packet's times on the entity clock with it.
  defp measure_clock(state, packet) do
    clock = MoverClock.measure(state.session_data[:mover_clock], packet.time, EntityClock.now())
    put_in(state, [Access.key(:session_data), :mover_clock], clock)
  end

  # Relay player movement to other players in the same zone. A packet with a command the client's own
  # reader does not know is not relayed: the other clients would fail the whole message.
  defp broadcast_movement(packet, payload, state) do
    entity_guid = state.session_data[:entity_guid]
    # A dead player moves its ghost.
    moved_guid = state.session_data[:control_guid] || entity_guid
    # Zone.Instance is keyed by world id; session_data[:zone_id] is the WorldZone.
    world_id = state.session_data[:world_id]
    instance_id = state.session_data[:instance_id] || 1

    if entity_guid && world_id && packet.complete && packet.command_count in 1..31 &&
         byte_size(payload) <= @longest_relayed_bytes do
      movement_packet =
        build_server_entity_command(moved_guid, packet, payload, state.session_data.mover_clock)

      VisibilityBroadcaster.broadcast_player_movement(
        entity_guid,
        movement_packet,
        world_id,
        instance_id
      )
    end
  end

  # ServerEntityCommand: Guid u32, Time u32, TimeReset bit, ServerControlled bit,
  # CommandCount 5 bits, then commands. The client's commands use the same encoding, so they are
  # appended as they are - continuing at bit 71, with no padding (NexusForever never
  # aligns) - but for their times. Those, and the packet's, are on the mover's own clock and go on the entity
  # clock, the one the unit was created with: a client that is sent both for one unit drops the
  # mover's (`BezgelorCore.MoverClock`).
  @doc false
  def build_server_entity_command(entity_guid, packet, payload, %MoverClock{} = clock) do
    to_time = &MoverClock.to_entity_time(clock, &1)
    {commands, bits} = ClientEntityCommand.relayed_commands(packet, payload, to_time)

    PacketWriter.new()
    |> PacketWriter.write_uint32(entity_guid)
    |> PacketWriter.write_uint32(to_time.(packet.time))
    |> PacketWriter.write_bits(0, 1)
    |> PacketWriter.write_bits(0, 1)
    |> PacketWriter.write_bits(packet.command_count, 5)
    |> PacketWriter.write_bits(commands, bits)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end
end
