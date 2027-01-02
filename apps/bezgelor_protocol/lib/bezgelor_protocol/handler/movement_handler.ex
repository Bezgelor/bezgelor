defmodule BezgelorProtocol.Handler.MovementHandler do
  @moduledoc """
  Handler for ClientMovement packets.

  Updates character position and broadcasts to nearby players.
  Position updates are throttled to reduce database writes.

  ## Flow

  1. Parse movement packet
  2. Validate player is in world
  3. Update entity position in memory
  4. Periodically persist to database
  5. Broadcast to nearby players (future)
  """

  @behaviour BezgelorProtocol.Handler
  # The world app is compiled after this one.
  @compile {:no_warn_undefined, [BezgelorWorld.WorldManager, BezgelorWorld.Zone.Instance]}

  alias BezgelorProtocol.Packets.World.ClientMovement
  alias BezgelorProtocol.{PacketReader, PositionSave}
  alias BezgelorCore.Entity

  require Logger

  @impl true
  def handle(payload, state) do
    reader = PacketReader.new(payload)

    case ClientMovement.read(reader) do
      {:ok, packet, _reader} ->
        process_movement(packet, state)

      {:error, reason} ->
        Logger.warning("Failed to parse ClientMovement: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp process_movement(packet, state) do
    unless state.session_data[:in_world] do
      Logger.warning("Movement received before player entered world")
      {:error, :not_in_world}
    else
      do_process_movement(packet, state)
    end
  end

  defp do_process_movement(packet, state) do
    {:ok, apply_movement(state, ClientMovement.position(packet), ClientMovement.rotation(packet))}
  end

  @doc """
  Apply a new player position (and optional rotation) to the session.

  Updates the in-memory entity (persisted on logout), saves to the database at
  most every #{PositionSave.interval_ms()}ms (`BezgelorProtocol.PositionSave`), and works out the zone. Used by
  `EntityCommandHandler`, which decodes the client's real movement packet.
  """
  @spec apply_movement(map(), {float(), float(), float()}, {float(), float(), float()} | nil) ::
          map()
  def apply_movement(state, new_position, new_rotation) do
    entity = state.session_data[:entity]

    if entity do
      rotation = new_rotation || entity.rotation || {0.0, 0.0, 0.0}
      updated_entity = Entity.update_position(entity, new_position, rotation)

      state
      |> put_in([Access.key(:session_data), :entity], updated_entity)
      |> maybe_sample_position(new_position, rotation)
      # The zone the position is in, from the map (BezgelorProtocol.WorldZone). First, so that
      # the periodic save below stores the zone of this place, not the zone of the last one.
      |> BezgelorProtocol.WorldZone.moved(new_position)
      |> maybe_save_position(state.session_data[:character_id], updated_entity)
    else
      state
    end
  end

  @doc """
  The player turned without moving (a ClientEntityCommand with a SetRotation and no
  SetPosition): only the connection's copy of its facing changes, so the next periodic
  save and the creature view use it. Nothing that depends on position runs.
  """
  @spec apply_rotation(map(), {float(), float(), float()}) :: map()
  def apply_rotation(state, rotation) do
    case state.session_data[:entity] do
      %{} = entity ->
        put_in(state, [Access.key(:session_data), :entity], %{entity | rotation: rotation})

      _ ->
        state
    end
  end

  # The event stream's debug tier: a position sample at most every 2 s while the
  # character's debug recording is on (one :persistent_term read otherwise).
  @debug_sample_ms 2_000

  defp maybe_sample_position(state, {x, y, z}, rotation) do
    cid = state.session_data[:character_id]

    with true <- is_integer(cid) and Bezgelor.Events.debug?(cid),
         now = System.monotonic_time(:millisecond),
         last = state.session_data[:last_debug_sample],
         true <- is_nil(last) or now - last >= @debug_sample_ms do
      Bezgelor.Events.emit(:debug_position, %{
        character_id: cid,
        world_id: state.session_data[:world_id],
        world_zone_id: state.session_data[:zone_id],
        instance_id: state.session_data[:instance_id],
        x: x,
        y: y,
        z: z,
        rotation: elem(rotation, 0)
      })

      put_in(state.session_data[:last_debug_sample], now)
    else
      _ -> state
    end
  end

  # The periodic save: one queued write by id (BezgelorProtocol.PositionSave), when due, safe and
  # not in mid-air. A place in mid-air is not stored: the last grounded save stands, and the next
  # try is PositionSave.retry_ms/0 later.
  defp maybe_save_position(state, character_id, entity) do
    now = System.monotonic_time(:millisecond)
    session = state.session_data

    cond do
      not (is_integer(character_id) and PositionSave.enabled?() and
               PositionSave.due?(session, now)) ->
        state

      PositionSave.unsafe?(session, now) or PositionSave.falling?(session, entity.position, now) ->
        state

      # The character is in the world on another connection: its place is that one's to write. (A session without an entry
      # of its own has none to compare.)
      is_reference(session[:map_entry_ref]) and BezgelorWorld.WorldManager.superseded?(session) ->
        state

      airborne?(session) ->
        last = now - PositionSave.interval_ms() + PositionSave.retry_ms()
        put_in(state.session_data[:last_position_save], last)

      true ->
        PositionSave.queue(character_id, entity, session[:zone_id])

        # (`:position_saved_at` is the time of this save alone; the other is moved for a retry too)
        update_in(
          state.session_data,
          &Map.merge(&1, %{last_position_save: now, position_saved_at: now})
        )
    end
  end

  # The zone's word on mid-air (a fall under way or a vertical move); unknown counts as mid-air.
  defp airborne?(session) do
    case {session[:world_id], session[:entity_guid]} do
      {world_id, guid} when is_integer(world_id) and is_integer(guid) ->
        BezgelorWorld.Zone.Instance.airborne?({world_id, session[:instance_id] || 1}, guid)

      _ ->
        true
    end
  end
end
