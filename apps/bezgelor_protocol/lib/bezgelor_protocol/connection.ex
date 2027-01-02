defmodule BezgelorProtocol.Connection do
  @compile {:no_warn_undefined,
            [
              BezgelorWorld.WorldManager,
              BezgelorWorld.VisibilityBroadcaster,
              BezgelorWorld.Progress,
              BezgelorWorld.Social.Presence,
              BezgelorWorld.Guild.Manager,
              BezgelorWorld.Zone.Instance,
              BezgelorWorld.Instances,
              BezgelorWorld.RapidTransport,
              BezgelorWorld.Trade
            ]}

  @moduledoc """
  GenServer handling a single client TCP connection.

  ## Overview

  Each connected client gets a dedicated Connection process that:
  - Receives data from the socket
  - Assembles packets from the data stream
  - Decrypts packets when encryption is enabled
  - Dispatches packets to handlers
  - Encrypts and sends outgoing packets

  ## Connection Types

  - `:auth` - Auth server connection (sends ConnectionType=3)
  - `:world` - World server connection (sends ConnectionType=11)

  ## State Machine

  1. `connected` - Initial state, sends ServerHello
  2. `authenticating` - Awaiting client authentication
  3. `authenticated` - Client is authenticated
  4. `disconnected` - Connection closed

  ## Ranch Protocol

  This module implements the Ranch protocol behaviour for TCP connections.

  ## Without a socket

  `start_local/1` starts a world connection that has no socket, for a bot (docs/plans/2026-12-14-player-bots-spec.md,
  section 4.2). The process that starts it plays the client: it hands over client messages with
  `client_message/3`, as they are after decryption, and receives `{:server_message, pid, opcode, payload}`
  for each message a client would be sent, before encryption. Everything between the two is the code a
  player's connection runs: the rate limits, the state checks, the handlers, the logout.
  """

  use GenServer
  require Logger

  alias BezgelorProtocol.{
    ArrivalVoice,
    ConnectionLimits,
    CreatureView,
    EntryHandover,
    Framing,
    HeldCalls,
    Inactivity,
    Opcode,
    PacketStats,
    PacketWriter
  }

  alias BezgelorProtocol.Handler.EnteredWorldHandler
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerForceKick}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorCrypto.PacketCrypt
  alias BezgelorDb.Characters

  @behaviour :ranch_protocol

  # ServerHello packet protocol constants (WildStar specific)
  @auth_version 16042
  @default_realm_group_id 21
  @auth_message 0x97998A0
  @connection_type_world 11
  @connection_type_auth 3
  # What the client accepts of a message that has no entry in its size table (most have none)
  @client_default_message_limit 131_070
  @ability_entry_timeout_ms :timer.minutes(3)
  # A connection that stands by outlasts the loading time of the one it waits for.
  @standing_by_ms @ability_entry_timeout_ms + 10_000
  # How long a connection whose place another one waits for makes its own queued writes.
  @waited_for_flush_ms 1_000

  defstruct [
    :socket,
    :transport,
    :connection_type,
    :buffer,
    :encryption,
    :state,
    :session_data,
    :quest_persist_timer,
    # When data last arrived (monotonic ms), for the idle timeout.
    :last_recv_at,
    # The process that plays the client of a connection without a socket (start_local/1), else nil.
    :client,
    # The connection that took this one's character over, while this one waits for its entry (EntryHandover), else nil.
    :standing_by
  ]

  @type connection_type :: :auth | :world
  @type connection_state :: :connected | :authenticating | :authenticated | :disconnected

  @type t :: %__MODULE__{
          socket: :inet.socket(),
          transport: module(),
          connection_type: connection_type(),
          buffer: binary(),
          encryption: PacketCrypt.t() | nil,
          state: connection_state(),
          session_data: map(),
          client: pid() | nil,
          standing_by: map() | nil
        }

  # Ranch protocol callback
  @impl :ranch_protocol
  def start_link(ref, transport, opts) do
    pid = :proc_lib.spawn_link(__MODULE__, :ranch_init, [{ref, transport, opts}])
    {:ok, pid}
  end

  @doc """
  Start a world connection without a socket for `account_id`, linked to the caller, which plays its
  client (see "Without a socket" above). The caller's exit logs the character out, as a closed socket does.

  Only for an account of kind `"bot"` (`BezgelorDb.Bots`) that is not suspended: there is no password or
  session key here, so a person's account must never get in this way. `{:error, :not_a_bot_account}` otherwise.
  """
  @spec start_local(integer()) ::
          {:ok, pid()} | {:error, :not_a_bot_account | :account_banned | :account_suspended}
  def start_local(account_id) when is_integer(account_id) do
    with {:ok, account} <- local_account(account_id),
         do: GenServer.start_link(__MODULE__, {:local, account, self()})
  end

  @doc "A client message for a connection started by `start_local/1`: the opcode's number or name and the bytes after it."
  @spec client_message(pid(), non_neg_integer() | atom(), binary()) :: :ok
  def client_message(pid, opcode, payload) when is_binary(payload) do
    opcode = if is_atom(opcode), do: Opcode.to_integer(opcode), else: opcode
    send(pid, {:client_message, opcode, payload})
    :ok
  end

  defp local_account(account_id) do
    with %{kind: "bot", deleted_at: nil} = account <- BezgelorDb.Accounts.get_by_id(account_id),
         :ok <- BezgelorDb.Accounts.check_suspension(account) do
      {:ok, account}
    else
      {:error, :account_banned} -> {:error, :account_banned}
      {:error, {:account_suspended, _days}} -> {:error, :account_suspended}
      _ -> {:error, :not_a_bot_account}
    end
  end

  # Only start_local/1 starts a connection this way; a player's uses Ranch's spawn_link pattern.
  @impl GenServer
  def init({:local, account, client}) do
    ConnectionLimits.set_heap_ceiling(:game)
    Process.flag(:trap_exit, true)
    Logger.metadata(conn_id: generate_conn_id("bot"), account: account.id)

    # What the world server's authentication leaves behind (Handler.WorldAuthHandler), so that a ban
    # finds this connection as it finds a player's.
    if Process.whereis(BezgelorWorld.AccountConnections),
      do: Registry.register(BezgelorWorld.AccountConnections, account.id, nil)

    state =
      nil
      |> new_state(nil, :world, "bot", nil)
      |> Map.put(:client, client)
      |> update_in(
        [Access.key!(:session_data)],
        &Map.merge(&1, %{account_id: account.id, bot: true})
      )

    watch_idle()
    {:ok, state}
  end

  def init(_), do: {:stop, :not_used}

  defp watch_idle do
    idle_ms = ConnectionLimits.get(:game, :idle_timeout_ms)
    Process.send_after(self(), {:idle_check, idle_ms}, idle_ms)
  end

  defp new_state(socket, transport, connection_type, client_addr, client_ip) do
    %__MODULE__{
      socket: socket,
      transport: transport,
      connection_type: connection_type,
      buffer: <<>>,
      encryption: nil,
      state: :connected,
      last_recv_at: System.monotonic_time(:millisecond),
      session_data: %{
        active_quests: %{},
        completed_quest_ids: MapSet.new(),
        quest_dirty: false,
        client_addr: client_addr,
        client_ip: client_ip
      }
    }
  end

  @doc false
  def ranch_init({ref, transport, opts}) do
    ConnectionLimits.set_heap_ceiling(:game)
    {:ok, socket} = :ranch.handshake(ref)
    connection_type = Keyword.get(opts, :connection_type, :auth)

    # A peer that connects and closes at once (a port probe, a client giving
    # up) leaves nothing to serve: setopts/peername return {:error, :einval}.
    # Exit quietly instead of crashing (it was logged every 30 s).
    # One address may hold only so many connections at once (ConnectionLimits, max_per_ip):
    # one more is closed before it is served.
    with :ok <- transport.setopts(socket, [{:active, :once}]),
         {:ok, {client_ip, client_port}} <- :inet.peername(socket),
         :ok <- ConnectionLimits.acquire(:game, ref, client_ip) do
      start_session(socket, transport, connection_type, client_ip, client_port)
    else
      {:error, :too_many_connections} ->
        Logger.info("[#{server_name(connection_type)}] Connection refused: too many from one address")
        transport.close(socket)
        :ok

      {:error, reason} ->
        Logger.debug("[#{server_name(connection_type)}] Connection closed before setup: #{inspect(reason)}")
        transport.close(socket)
        :ok
    end
  end

  defp start_session(socket, transport, connection_type, client_ip, client_port) do
    client_addr = "#{:inet.ntoa(client_ip)}:#{client_port}"

    # A clean stop of the server shuts the listener's connections down: trapping
    # the exit runs terminate/2, which logs the player out (position, quests and
    # the queued writes) while the zones and the database are still up.
    Process.flag(:trap_exit, true)

    # Set connection ID for log tracing across sessions
    conn_id = generate_conn_id(client_port)
    Logger.metadata(conn_id: conn_id)

    Logger.info("[#{server_name(connection_type)}] New connection from #{client_addr}")
    Bezgelor.Events.emit(:session_connected, %{server: connection_type, ip: client_ip, conn_id: conn_id})

    state = new_state(socket, transport, connection_type, client_addr, client_ip)

    # Initialize encryption with auth build key
    auth_key = PacketCrypt.key_from_auth_build()
    encryption = PacketCrypt.new(auth_key)
    state = %{state | encryption: encryption}

    # Send ServerHello
    state = send_server_hello(state)

    # A connection must authenticate in time and may not stay silent (ConnectionLimits).
    Process.send_after(self(), :auth_deadline, ConnectionLimits.get(:game, :auth_deadline_ms))
    watch_idle()
    # (a bot's connection, `start_local/1`, has no player who could be away)
    if connection_type == :world,
      do: Process.send_after(self(), :inactivity_check, Inactivity.first_check_ms())

    :gen_server.enter_loop(__MODULE__, [], state)
  end

  @impl GenServer
  # Another connection has this one's character (`EntryHandover`). It serves its client no more, whatever comes, and
  # ends with the other's entry.
  def handle_info(msg, %{standing_by: %{pid: pid, monitor: monitor, timer: timer}} = state) do
    case msg do
      {:handover_over, ^pid} ->
        {:stop, :normal, state}

      # Another login took the character over from that one, before it was in the world.
      {:stand_by_for, ^pid, other} ->
        Process.demonitor(monitor, [:flush])

        {:noreply,
         put_in(state.standing_by, %{
           state.standing_by
           | pid: other,
             monitor: Process.monitor(other)
         })}

      {:DOWN, ^monitor, :process, ^pid, _reason} ->
        {:stop, :normal, state}

      {:timeout, ^timer, :standing_by} ->
        {:stop, :normal, state}

      {:disconnect, _reason} ->
        {:stop, :normal, state}

      {:stand_down, other, character_id} ->
        {:noreply, tap(state, fn _ -> send(other, {:not_standing_by, self(), character_id}) end)}

      {:sign_out, other, character_id} ->
        {:noreply, tap(state, fn _ -> send(other, {:signed_out, self(), character_id}) end)}

      _ ->
        {:noreply, state}
    end
  end

  def handle_info({:tcp, socket, data}, %{socket: socket, buffer: buffer} = state) do
    # Re-enable active mode
    state.transport.setopts(socket, [{:active, :once}])

    # Append to buffer and parse packets
    new_buffer = buffer <> data
    state = %{state | buffer: new_buffer, last_recv_at: System.monotonic_time(:millisecond)}

    case check_buffer_size(state) |> process_buffer() do
      {:ok, state} ->
        {:noreply, state}

      {:error, reason} ->
        Logger.warning("Packet processing error: #{inspect(reason)}")
        {:stop, :normal, disconnect_reason(state, :packet_error)}
    end
  end

  # The same for a connection without a socket (start_local/1): one message, already decrypted.
  def handle_info({:client_message, opcode, payload}, %{client: client} = state) when is_pid(client) do
    case handle_packet(opcode, payload, %{state | last_recv_at: System.monotonic_time(:millisecond)}) do
      {:ok, state} ->
        {:noreply, state}

      {:error, reason} ->
        Logger.warning("Packet processing error: #{inspect(reason)}")
        {:stop, :normal, disconnect_reason(state, :packet_error)}
    end
  end

  def handle_info({:tcp_closed, socket}, %{socket: socket} = state) do
    Logger.debug(
      "[#{server_name(state.connection_type)}] Connection closed by client (#{state.session_data[:client_addr]})"
    )

    {:stop, :normal, disconnect_reason(%{state | state: :disconnected}, :closed)}
  end

  def handle_info({:tcp_error, socket, reason}, %{socket: socket} = state) do
    Logger.warning(
      "[#{server_name(state.connection_type)}] TCP error: #{inspect(reason)} (#{state.session_data[:client_addr]})"
    )

    {:stop, :normal, disconnect_reason(%{state | state: :disconnected}, :tcp_error)}
  end

  # The realm and world handlers set the account once the client has authenticated; the client
  # sends its hello as soon as it connects.
  def handle_info(:auth_deadline, state) do
    if state.session_data[:account_id] do
      {:noreply, state}
    else
      Logger.info(
        "[#{server_name(state.connection_type)}] Closing: not authenticated in time (#{state.session_data[:client_addr]})"
      )

      {:stop, :normal, disconnect_reason(state, :auth_timeout)}
    end
  end

  # Nothing has arrived for the idle timeout: the client is gone (it pings while connected,
  # and sends a keep-alive every 60 s at the select screens). Otherwise check again when the
  # timeout would next run out.
  def handle_info({:idle_check, idle_ms}, state) do
    silent_ms = System.monotonic_time(:millisecond) - state.last_recv_at

    if silent_ms >= idle_ms do
      Logger.info(
        "[#{server_name(state.connection_type)}] Closing: nothing received for #{div(silent_ms, 1000)} s (#{state.session_data[:client_addr]})"
      )

      {:stop, :normal, disconnect_reason(state, :idle_timeout)}
    else
      Process.send_after(self(), {:idle_check, idle_ms}, idle_ms - silent_ms)
      {:noreply, state}
    end
  end

  # A player who does nothing for a long time is told, and then logged out (BezgelorProtocol.Inactivity).
  def handle_info(:inactivity_check, %{session_data: session} = state) do
    case Inactivity.check(session[:in_world] == true, fn -> queued?(session) end) do
      {:wait, ms} ->
        Process.send_after(self(), :inactivity_check, ms)
        {:noreply, state}

      {:warn, line, ms} ->
        Process.send_after(self(), :inactivity_check, ms)
        {:noreply, deliver_packet(state, ServerChat.system(line))}

      {:logout, idle_ms, opcode} ->
        Logger.info(
          "[#{server_name(state.connection_type)}] Closing: no input for #{div(idle_ms, 60_000)} min, the last was #{opcode}"
        )

        state = say_why(state, :inactivity)
        {:stop, :normal, disconnect_reason(state, :inactivity)}
    end
  end

  def handle_info(
        {:timeout, timer, :ability_entry},
        %{session_data: %{ability_entry: %{timer: timer}}} = state
      ) do
    state = abandon_ability_entry(state)
    {:stop, :normal, disconnect_reason(%{state | state: :disconnected}, :ability_entry_timeout)}
  end

  def handle_info({:timeout, _timer, :ability_entry}, state), do: {:noreply, state}

  # The zone the player waits for has loaded (EnteredWorldHandler): enter it.
  def handle_info({:zone_loaded, ref}, %{session_data: %{entry_wait: %{ref: ref}}} = state),
    do: enter_after_wait(state, :loaded)

  # The player left meanwhile (a logout that came due).
  def handle_info({:zone_loaded, _ref}, state), do: {:noreply, state}

  # The instance was reset, or its zone stopped, before it had loaded (the same reasons as in
  # WorldEntryHandler). The entry goes on: it starts a zone the server still has an instance for, and a
  # player whose instance is gone is sent back to where they came from.
  def handle_info(
        {:DOWN, ref, :process, _zone, reason},
        %{session_data: %{entry_wait: %{ref: ref, zone_key: {_world_id, instance_id}}}} = state
      )
      when instance_id != 1 and reason in [:shutdown, :noproc, :normal],
      do: enter_after_wait(state, :stopped)

  # It ended, or took too long.
  def handle_info({:DOWN, ref, :process, _zone, reason}, %{session_data: %{entry_wait: %{ref: ref}}} = state) do
    EnteredWorldHandler.log_failure(state, reason)
    not_let_in(state)
  end

  def handle_info({:timeout, timer, :entry_wait}, %{session_data: %{entry_wait: %{timer: timer}}} = state) do
    EnteredWorldHandler.log_failure(state, :timeout)
    not_let_in(state)
  end

  def handle_info({:timeout, _timer, :entry_wait}, state), do: {:noreply, state}

  # The zone the player is in has ended (watch_zone/2). One that failed is started again by its
  # supervisor with nobody in it, so the player would stay connected and listed as online, in no
  # zone: the connection ends through its ordinary logout path, and the player logs in again at the
  # place last known here. A zone that was stopped (an instance reset, an empty instance unloaded)
  # is BezgelorWorld.Instances' own flow.
  def handle_info(
        {:DOWN, ref, :process, _zone, reason},
        %{session_data: %{zone_watch: {ref, {world_id, instance_id} = key}}} = state
      ) do
    state = update_in(state.session_data, &Map.delete(&1, :zone_watch))

    if state.session_data[:zone_key] == key and zone_failed?(reason) do
      Logger.error(
        "Zone instance #{world_id}/#{instance_id} ended (#{inspect(reason, limit: 5, printable_limit: 200)}): " <>
          "disconnecting character #{inspect(state.session_data[:character_id])}, who was in it"
      )

      {:stop, :normal, disconnect_reason(state, :zone_down)}
    else
      {:noreply, state}
    end
  end

  # Handle packets sent as structs (from handlers)
  def handle_info({:send_packet, packet}, state) when is_struct(packet) do
    {:noreply, deliver_packet(state, packet)}
  end

  # Raw packets sent as plain messages; same path as the send_packet/3 cast.
  def handle_info({:send_packet, opcode, payload}, state) when is_binary(payload) do
    handle_cast({:send_packet, opcode, payload}, state)
  end

  # A send waited for the send timeout and the socket closed with it (handle_send_error/2):
  # stop normally, so terminate/2 runs the logout path.
  def handle_info(:send_timeout, state) do
    {:stop, :normal, disconnect_reason(state, :send_timeout)}
  end

  # A competing login removed this unit. If it died before publishing its
  # visit, close the stranded session through the ordinary logout path.
  def handle_info({:visit_retired, ref}, %{session_data: %{map_entry_ref: ref} = session} = state) do
    if with_world_lock(session, fn -> BezgelorWorld.WorldManager.owns_entry?(:visit, session) end) do
      {:stop, :normal, disconnect_reason(state, :zone_not_loaded)}
    else
      replaced(state)
    end
  end

  def handle_info({:visit_retired, _}, state), do: {:noreply, state}

  # The same character is selected on another connection, which waits for the answer (`EntryHandover`). Everything
  # this client did before has been done, or not at all; the character leaves the world as at a logout.
  def handle_info({:stand_down, pid, character_id}, state) do
    session = state.session_data

    # (one that asked and is gone since takes nothing over)
    if plays?(session, character_id) and Process.alive?(pid) do
      # (a trade ends with its connection, and this one lives on)
      BezgelorWorld.Trade.leave(character_id)
      # Those this one took the character over from, if it was still loading, wait for the next one.
      {others, session} = Map.pop(session, :taken_over, [])
      EntryHandover.pass_on(others, pid)
      state = leave_world(%{state | session_data: session}, :replaced)
      send(pid, {:standing_by, self(), character_id, others})

      standing_by = %{
        pid: pid,
        character_id: character_id,
        monitor: Process.monitor(pid),
        timer: :erlang.start_timer(@standing_by_ms, self(), :standing_by)
      }

      # (last: a client that is gone can hold up a send)
      state = say_why(state, :replaced)
      {:noreply, %{disconnect_reason(state, :replaced) | standing_by: standing_by}}
    else
      send(pid, {:not_standing_by, self(), character_id})
      {:noreply, state}
    end
  end

  def handle_info({:not_standing_by, _pid, _character_id}, state), do: {:noreply, state}

  # Another character of the account is selected on another connection, which waits for the answer (`EntryHandover`):
  # this one's leaves the world as at a logout, all of it written, and its client is told.
  def handle_info({:sign_out, pid, character_id}, state) do
    if plays?(state.session_data, character_id) and Process.alive?(pid) do
      Logger.info(
        "[#{server_name(state.connection_type)}] Disconnecting character #{character_id}: another character of the account is selected"
      )

      # (a trade that is being made is finished first, any other ends)
      BezgelorWorld.Trade.leave(character_id)
      state = leave_world(state, :other_character)
      send(pid, {:signed_out, self(), character_id})
      # (last: a client that is gone can hold up a send)
      {:stop, :normal, state |> say_why(:other_character) |> disconnect_reason(:other_character)}
    else
      # It has left the character by itself: its row goes in a moment.
      send(pid, {:signed_out, self(), character_id})
      {:noreply, state}
    end
  end

  def handle_info({:signed_out, _pid, _character_id}, state), do: {:noreply, state}

  # A sustained flood over the rate limits (BezgelorProtocol.RateLimit, :reject mode):
  # stop normally, so terminate/2 runs the logout path.
  def handle_info({:disconnect, :packet_flood}, state) do
    Logger.warning(
      "[#{server_name(state.connection_type)}] Disconnecting client: packet flood (#{state.session_data[:client_addr]})"
    )

    state = say_why(state, :packet_flood)
    {:stop, :normal, disconnect_reason(state, :packet_flood)}
  end

  def handle_info({:disconnect, :zone_not_loaded}, state), do: not_let_in(state)

  # Admin kick/ban from the portal: stop normally so terminate/2 runs the logout
  # path (quest/position persistence, despawn, session cleanup).
  def handle_info({:disconnect, reason}, state) do
    Logger.info(
      "[#{server_name(state.connection_type)}] Disconnecting client: #{inspect(reason)}"
    )

    state = say_why(state, reason)
    {:stop, :normal, disconnect_reason(state, :kick)}
  end

  # The zone removed a creature from this player's view (a corpse despawned)
  # or introduced one (a respawn): keep the visible set the creature view
  # syncs against in step.
  def handle_info({:forget_creature, guid}, state) do
    {:noreply,
     update_in(state.session_data[:visible_creatures], &MapSet.delete(&1 || MapSet.new(), guid))}
  end

  # The zone hid a unit this player has used up (a quest object that served every
  # objective that could use it): it was destroyed on the client, and the view sync
  # must not bring it back (`CreatureView.sync`). Cleared on a zone change.
  def handle_info({:hide_creature, guid}, state) do
    session =
      state.session_data
      |> update_in([:visible_creatures], &MapSet.delete(&1 || MapSet.new(), guid))
      |> update_in([:hidden_creatures], &MapSet.put(&1 || MapSet.new(), guid))
      |> CreatureView.used_up(guid)

    {:noreply, %{state | session_data: session}}
  end

  # The same, for a unit that stays before the player until they leave it behind: the view sync takes it
  # from the client at the forget range as it does any other, and does not bring it back.
  def handle_info({:hide_creature_later, guid}, state),
    do: {:noreply, update_in(state.session_data, &CreatureView.used_later(&1, guid))}

  # The next of the creatures that come back to a player who left the Void (`CreatureView.planes_changed/2`).
  def handle_info(:creature_view_portion, state), do: {:noreply, CreatureView.next_portion(state)}

  # The unit is of use to this player again (a quest taken again, a path mission, its
  # next life): the view sync may bring it back.
  def handle_info({:unhide_creature, guid}, state) do
    {:noreply, update_in(state.session_data[:hidden_creatures], &MapSet.delete(&1 || MapSet.new(), guid))}
  end

  # A session without `:entity_guid` has left the map this unit is on (a teleport under way): kept, the unit would let
  # through the commands of a map the client no longer has (`stale_creature_command?/3`).
  def handle_info({:remember_creature, _guid}, %{session_data: session_data} = state)
      when not is_map_key(session_data, :entity_guid),
      do: {:noreply, state}

  def handle_info({:remember_creature, guid}, state) do
    {:noreply,
     update_in(state.session_data[:visible_creatures], &MapSet.put(&1 || MapSet.new(), guid))}
  end

  # The unit this player's movement controls (a dead player's ghost, or its
  # mount), or nil for its own; set by the zone instance (NexusForever
  # Player.SetControl).
  # The movement check takes the next position as it comes (the unit moved: a ghost
  # at the body, the body at the ghost, a mount; BezgelorProtocol.MovementCheck).
  def handle_info({:control_unit, guid}, state) do
    session = state.session_data |> Map.put(:control_guid, guid) |> Map.delete(:mount_guid)
    {:noreply, BezgelorProtocol.MovementCheck.control_changed(%{state | session_data: session})}
  end

  def handle_info({:control_unit, guid, :mount}, state) do
    session = state.session_data |> Map.put(:control_guid, guid) |> Map.put(:mount_guid, guid)
    {:noreply, BezgelorProtocol.MovementCheck.control_changed(%{state | session_data: session})}
  end

  # The zone changed the player's MoveSpeedMultiplier or MountSpeedMultiplier (an
  # aura): the speed the movement check allows (BezgelorProtocol.MovementCheck).
  def handle_info({:speed_property, property, value}, state) do
    {:noreply, BezgelorProtocol.MovementCheck.speed_property(state, property, value)}
  end

  # The periodic save of time played (BezgelorProtocol.PlayedTime), and of the time the long persistent buffs have left.
  def handle_info({:save_played, token}, state) do
    with %{played_token: ^token, zone_key: zone_key, entity_guid: guid} when zone_key != nil and guid != nil <-
           state.session_data,
         do: BezgelorWorld.Zone.Instance.keep_buffs(zone_key, guid)

    {:noreply, %{state | session_data: BezgelorProtocol.PlayedTime.tick(state.session_data, token)}}
  end

  # A logout confirmed before its countdown ended (Handler.LogoutConfirmHandler).
  def handle_info({:logout_due, token}, state) do
    case BezgelorProtocol.Handler.LogoutConfirmHandler.due(token, state) do
      {:reply_world_encrypted, opcode, payload, new_state} ->
        {:noreply, do_send_encrypted_world_packet(new_state, opcode, payload)}

      {:ok, state} ->
        {:noreply, state}
    end
  end

  # The client draws the rotating quests from a new day's number now (BezgelorWorld.Quest.DayReset).
  def handle_info({:daily_seed, seed}, state),
    do: {:noreply, put_in(state.session_data[:daily_seed], seed)}

  # The zone accepted the player's ClientDash (the cast started): its distance is allowed
  # (BezgelorProtocol.MovementCheck.dashed/1). A refused dash sends nothing.
  def handle_info({:dash_granted}, state) do
    {:noreply, BezgelorProtocol.MovementCheck.dashed(state)}
  end

  # The zone moved the player itself (a ForcedMove: Gate's blink, a knockback): the
  # connection's copy of the position follows, so the movement check measures the
  # client's next position from there, and the client's answer is read as that move's flight.
  def handle_info({:server_moved, position}, state) do
    state =
      if state.session_data[:entity],
        do:
          state
          |> BezgelorProtocol.Handler.MovementHandler.apply_movement(position, nil)
          |> BezgelorProtocol.Handler.EntityCommandHandler.server_moved(),
        else: state

    {:noreply, state}
  end

  # The player stands on a platform that has moved on (BezgelorWorld.Zone.Platforms): the client of one who stands still
  # sends no position, so the zone says where they are, and what they see follows. Not once they have stepped off, are
  # being teleported, or fly with a taxi.
  def handle_info({:ridden, unit, position}, state) do
    session = state.session_data

    if match?(%{entity: %{}, riding: {^unit, true}}, session) and
         not Enum.any?([:pending_teleport, :relocating, :taxi_flight], &is_map_key(session, &1)),
      do:
        {:noreply,
         state
         |> BezgelorProtocol.Handler.MovementHandler.apply_movement(position, nil)
         |> BezgelorProtocol.CreatureView.maybe_sync()},
      else: {:noreply, state}
  end

  # The zone carried the player somewhere itself (a script's push: a launcher, an ejector, a
  # transfer between rooms): the player's own client only follows a position while the server
  # holds the unit's control (BezgelorProtocol.Teleport.carried/3).
  def handle_info({:server_carried, position, opts}, state) do
    {packets, state} = BezgelorProtocol.Teleport.carried(state, position, opts)

    # A carry that flies lands when its time is over.
    with %{ms: ms} <- state.session_data[:carry_flight],
         do: Process.send_after(self(), {:server_carry_landed}, round(ms))

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  def handle_info({:server_carry_landed}, state) do
    {packets, state} = BezgelorProtocol.Teleport.landed(state)

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  # A portal can rebuild the ability inventory before the outgoing zone's
  # messages reach this mailbox. Discard both its slots and its packets.
  def handle_info(
        {:ability_slots_changed, ref, slots, packets},
        %{session_data: %{map_entry_ref: ref}} = state
      )
      when is_reference(ref) do
    state = if is_nil(slots), do: state, else: put_in(state.session_data[:abilities], slots)
    {:noreply, Enum.reduce(packets, state, fn {opcode, payload}, acc -> deliver(acc, opcode, payload) end)}
  end

  def handle_info({:ability_slots_changed, _ref, _slots, _packets}, state), do: {:noreply, state}

  # The player levelled up in play (the zone's experience): the session's character, loaded at
  # world entry, takes the new level, which the instance portals check
  # (BezgelorWorld.Instances.portal_interact/2).
  def handle_info({:level_changed, level}, state) do
    case state.session_data[:character] do
      %{} = character ->
        {:noreply, put_in(state.session_data[:character], Map.put(character, :level, level))}

      _ ->
        {:noreply, state}
    end
  end

  # Mount spells unlocked in play: their Ability slots follow the ones sent at
  # entry (AbilityPackets.mount_slot/1).
  def handle_info({:mounts_added, spell4_base_ids}, state) do
    {:noreply,
     update_in(state.session_data[:mount_abilities], &((&1 || []) ++ spell4_base_ids))}
  end

  # The zone summoned or dismissed the player's vanity pet: remember the creature
  # so a teleport can summon it again in the new map (NexusForever PendingTeleport.VanityPetId).
  def handle_info({:vanity_pet, creature_id}, state) do
    {:noreply, put_in(state.session_data[:vanity_pet], creature_id)}
  end

  # The place saved with the Translocate Beacon: the next zone is told of it. Said by a zone the player has logged out
  # of, it is too late.
  def handle_info({:translocate, place}, %{session_data: session} = state) do
    if session[:entity_guid] || session[:pending_teleport],
      do: {:noreply, put_in(state.session_data[:translocate], place)},
      else: {:noreply, state}
  end

  # Teleport requested by the player's zone instance (a spell's Teleport or
  # RapidTransport effect): NexusForever Player.TeleportTo, see BezgelorProtocol.Teleport.
  #
  # A quest step's move waits until the client is in after the teleport before it
  # (BezgelorProtocol.Teleport.wait_ms/1): it comes back here as the same message. One that
  # waited for a character the connection no longer plays is dropped.
  def handle_info({:teleport_to, %{source: :objective} = location}, state) do
    character_id = state.session_data[:character_id]
    wait = BezgelorProtocol.Teleport.wait_ms(state.session_data)

    cond do
      Map.get(location, :for_character, character_id) != character_id ->
        {:noreply, state}

      wait > 0 ->
        Process.send_after(self(), {:teleport_to, Map.put(location, :for_character, character_id)}, wait)
        {:noreply, state}

      true ->
        teleport(location, state)
    end
  end

  def handle_info({:teleport_to, location}, state), do: teleport(location, state)

  # Finish sending the failed arrival's packets before sending the return.
  # A logout or another map entry invalidates the queued request.
  def handle_info(
        {:failed_instance_entry, id, ref},
        %{session_data: %{character_id: id, map_entry_ref: ref, entered_map_entry_ref: ref}} = state
      )
      when is_reference(ref) do
    {_result, packets, state} = BezgelorWorld.Instances.exit_instance(state, :entry_failed)

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  def handle_info({:failed_instance_entry, _, _}, state), do: {:noreply, state}

  # The player stepped into an instance portal the client offers no click for
  # (BezgelorWorld.Zone.PortalPads): used as a ClientEntityInteract on it would be.
  def handle_info({:use_portal, unit_id}, state) do
    {packets, state} = BezgelorWorld.Instances.portal_interact(state, unit_id)

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  # The player boarded a quest vehicle with a route (BezgelorWorld.VehicleRoutes): the zone
  # asks for its flight, flown as a taxi's (BezgelorProtocol.TaxiFlight). Already flying: nothing.
  # Only the map that offered the seat can start the ride. A loading player
  # has no unit to board, and the next map can already have a different unit.
  def handle_info(
        {:vehicle_route, %{map_entry_ref: ref} = flight},
        %{session_data: %{map_entry_ref: ref, entered_map_entry_ref: ref, entity_guid: guid} = session} = state
      )
      when is_reference(ref) and is_integer(guid) and not is_map_key(session, :pending_teleport) do
    run_flight(state, fn ->
      if BezgelorProtocol.TaxiFlight.flying?(state.session_data),
        do: {[], state},
        else: BezgelorProtocol.TaxiFlight.start(state, flight)
    end)
  end

  def handle_info({:vehicle_route, _flight}, state), do: {:noreply, state}

  # A taxi flight's timers (hop end, position tick): see BezgelorProtocol.TaxiFlight.
  def handle_info({:taxi_flight, _ref, _event} = msg, state) do
    run_flight(state, fn -> BezgelorProtocol.TaxiFlight.handle(msg, state) end)
  end

  # Work that must happen in this player's own process, serialised with the
  # player's own messages (admin actions on an online character from the
  # portal: the bank, repairs, the bind point). `fun` gets the connection state
  # and returns `{result, packets, state}` with `packets` as `{opcode, payload}`
  # to send; the caller gets `{ref, result}` back. A crash in `fun` is reported
  # to the caller and never takes the connection down.
  def handle_info({:run, from, ref, fun}, state) when is_function(fun, 1) do
    {reply, state} =
      try do
        {result, packets, state} = fun.(state)

        state =
          Enum.reduce(packets, state, fn {opcode, payload}, acc ->
            do_send_encrypted_world_packet(acc, opcode, payload)
          end)

        {result, state}
      rescue
        error ->
          Logger.warning("[Connection] run failed: #{Exception.message(error)}")
          {{:error, Exception.message(error)}, state}
      end

    send(from, {ref, reply})
    {:noreply, state}
  end

  # Exits trapped (start_session/5): a linked process (the socket's port) ending
  # normally is nothing; one that crashed ends the connection, through the logout.
  # The listener's shutdown is the parent's exit, which runs terminate/2 directly.
  def handle_info({:EXIT, _from, :normal}, state), do: {:noreply, state}

  def handle_info({:EXIT, _from, reason}, state) do
    Logger.warning(
      "[#{server_name(state.connection_type)}] Linked process exited: #{inspect(reason, limit: 5)}"
    )

    {:stop, :normal, disconnect_reason(state, :linked_exit)}
  end

  # The communicator calls held after an in-world teleport go once the hold has run out
  # (BezgelorProtocol.HeldCalls); a later teleport may have extended it.
  def handle_info(:release_held_calls, state) do
    case HeldCalls.timer(state.session_data) do
      {:later, ms} ->
        Process.send_after(self(), :release_held_calls, ms)
        {:noreply, state}

      {calls, session} ->
        state = %{state | session_data: session}
        {:noreply, Enum.reduce(calls, state, fn {op, payload}, acc -> deliver(acc, op, payload) end)}
    end
  end

  # Never let an unexpected message crash the player's connection.
  def handle_info(msg, state) do
    Logger.warning(
      "[#{server_name(state.connection_type)}] Unhandled message: #{inspect(msg, limit: 10)}"
    )

    {:noreply, state}
  end

  # A queued ride or tick can outlive this connection's ownership of the unit.
  defp run_flight(state, fun) do
    {packets, state} =
      with_world_lock(state.session_data, fn ->
        if owns_world_session?(state.session_data), do: fun.(), else: {[], state}
      end)

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, state}
  end

  # A world connection the server ends on purpose tells the client why first (ServerForceKick),
  # so the player sees the reason instead of a lost connection. The message is sent before the
  # connection stops, so it reaches the client ahead of the close (that the client shows it
  # rather than its lost-connection text is not yet confirmed in game).
  defp say_why(%{connection_type: :world} = state, reason) do
    deliver_packet(state, %ServerForceKick{reason: ServerForceKick.for_disconnect(reason)})
  end

  defp say_why(state, _reason), do: state

  # The zone did not load, or what is saved of the player could not be read (`WorldEntryHandler`): the client is told
  # that the connection to the world is lost, and a new login tries again.
  defp not_let_in(state),
    do: {:stop, :normal, state |> say_why(:zone_not_loaded) |> disconnect_reason(:zone_not_loaded)}

  # Another connection plays this character now, and this one was not asked first (`EntryHandover` asks those the
  # WorldManager knows, and it may have been restarted): it ends.
  # It owns the visit no longer, so its logout writes no place and closes nothing of the other's (`leave_world/2`).
  defp replaced(state) do
    Logger.info(
      "[#{server_name(state.connection_type)}] Disconnecting character #{inspect(state.session_data[:character_id])}: " <>
        "it entered on another connection"
    )

    {:stop, :normal, state |> say_why(:replaced) |> disconnect_reason(:replaced)}
  end

  @doc """
  A client in the world, or on its loading screen, chooses another character without a logout: the one it has leaves the
  world first, as at a logout.
  """
  @spec leave_other(map(), integer()) :: map()
  def leave_other(%{session_data: session} = state, character_id) do
    current = session[:character_id]

    if is_integer(current) and current != character_id and plays?(session, current),
      # (`EntryHandover.settle/4` makes sure of the queued writes)
      do: leave_world(state, :other_character),
      else: state
  end

  # Has this connection the character, in the world, on a loading screen or between two worlds?
  defp plays?(session, character_id),
    do:
      session[:character_id] == character_id and
        (session[:ability_entry] != nil or session[:entity_guid] != nil or
           session[:pending_teleport] != nil)

  defp queued?(session) do
    Code.ensure_loaded?(BezgelorWorld.Instances) and
      BezgelorWorld.Instances.waiting_for_match?(session)
  end

  # Public API

  @doc "Send a packet to the client."
  @spec send_packet(pid(), atom(), binary()) :: :ok
  def send_packet(pid, opcode, payload) do
    GenServer.cast(pid, {:send_packet, opcode, payload})
  end

  @doc """
  Send a world connection several ServerEntityCommand payloads, in order, as one message and one write to its
  socket (`BezgelorWorld.Zone.MoveBatch`). To the client they are the same packets as from `send_packet/3`.
  """
  @spec send_moves(pid(), [binary()]) :: :ok
  def send_moves(_pid, []), do: :ok
  def send_moves(pid, [payload]), do: send_packet(pid, :server_entity_command, payload)
  def send_moves(pid, payloads), do: GenServer.cast(pid, {:send_moves, payloads})

  @doc "Publish ability slots and their packets together for one map entry."
  @spec update_ability_slots(pid(), reference() | nil, list() | nil, [{atom(), binary()}]) :: :ok
  def update_ability_slots(pid, ref, slots, packets) do
    send(pid, {:ability_slots_changed, ref, slots, packets})
    :ok
  end

  @impl GenServer
  def handle_continue({:held_messages, messages}, state) do
    case process_packets(messages, state) do
      {:ok, state} ->
        {:noreply, state}

      {:error, reason} ->
        Logger.warning("Packet processing error: #{inspect(reason)}")
        {:stop, :normal, disconnect_reason(state, :packet_error)}
    end
  end

  # Finish admission before dispatching held messages so a fault in one of them
  # finds the player entered. A new wait after a managed stop holds them again.
  defp enter_after_wait(state, outcome) do
    {result, held} = EnteredWorldHandler.resume(state, outcome)

    case result do
      {:reply_multi_world_encrypted, packets, state} ->
        state =
          Enum.reduce(packets, state, fn {op, data}, acc ->
            do_send_encrypted_world_packet(acc, op, data)
          end)

        {:noreply, state, {:continue, {:held_messages, held}}}

      {:ok, %{session_data: %{entry_wait: _}} = state} ->
        {:noreply, state, {:continue, {:held_messages, held}}}

      {:ok, state} ->
        # No new watch and no entry packets. The zone went away, or did not let the player in.
        not_let_in(state)

      {:error, reason} ->
        Logger.warning("Packet processing error: #{inspect(reason)}")
        {:stop, :normal, disconnect_reason(state, :packet_error)}
    end
  end

  # The planes the player's client sees (Void Slip, and every way out of it): the message, then the creatures this
  # plane takes out of view or brings back (BezgelorWorld.Planes).
  @impl GenServer
  def handle_cast({:send_packet, _opcode, _payload}, %{standing_by: %{}} = state),
    do: {:noreply, state}

  def handle_cast(
        {:send_packet, :server_plane_visibility_spell_slinger_void = opcode,
         <<_seen_in, sees, _::binary>> = payload},
        %{connection_type: :world} = state
      ),
      do: {:noreply, state |> deliver(opcode, payload) |> CreatureView.planes_changed(sees)}

  def handle_cast({:send_packet, opcode, payload}, state) do
    # A residence update (ServerHousingResidences) can move the house's door and its decor: a
    # decor report after it must reach the handler, not be taken for a repeat of the last one
    # (BezgelorProtocol.RateLimit).
    state =
      if opcode == :server_housing_residences,
        do: BezgelorProtocol.RateLimit.forget_decor(state),
        else: state

    if stale_creature_command?(opcode, payload, state) or stale_unit_command?(opcode, payload, state) or
         stale_plug?(opcode, payload, state) or stale_bar?(opcode, payload, state) do
      {:noreply, state}
    else
      # A communicator call just after an in-world teleport waits for the client to reach the zone
      # (BezgelorProtocol.HeldCalls).
      case HeldCalls.hold(state.session_data, opcode, payload) do
        {:hold, session, first?} ->
          if first?, do: Process.send_after(self(), :release_held_calls, HeldCalls.hold_ms())
          {:noreply, %{state | session_data: session}}

        :send ->
          {earlier, session} = HeldCalls.earlier(state.session_data, opcode, payload)
          state = %{state | session_data: session}

          {:noreply,
           Enum.reduce(earlier ++ [{opcode, payload}], state, fn {op, data}, acc ->
             deliver(acc, op, data)
           end)}
      end
    end
  end

  def handle_cast({:send_moves, _payloads}, %{standing_by: %{}} = state), do: {:noreply, state}

  # (each is looked at as one sent by itself is)
  def handle_cast({:send_moves, payloads}, state) do
    stale? = fn payload ->
      stale_creature_command?(:server_entity_command, payload, state) or
        stale_unit_command?(:server_entity_command, payload, state)
    end

    {:noreply, deliver_moves(state, Enum.reject(payloads, stale?))}
  end

  # Movement for a creature this client was not sent (or no longer has: destroyed when it left view)
  # is dropped: the creature AI can look up its viewers just before a view sync removes this
  # connection, and the client fails the message for an unknown unit ("unknown <unit id>", then
  # "Invalid or foreign Message Id"). No visible set (a teleport dropped it until the destination's
  # view is sent, or the world was left) means no creature was sent: those are dropped too.
  defp stale_creature_command?(:server_entity_command, <<guid::little-32, _::bitstring>>, %{
         connection_type: :world,
         session_data: session_data
       }) do
    BezgelorCore.EntityId.creature?(guid) and
      not MapSet.member?(session_data[:visible_creatures] || MapSet.new(), guid)
  end

  defp stale_creature_command?(_opcode, _payload, _state), do: false

  # Movement of any other unit (another player, a mount, a taxi) for a player who is in no zone: the zone it just left
  # sent it, and it waited here while the teleport was handled. The client has unloaded that map and does not know the
  # unit, as above. The player's own unit is let through by the id it has now: on a change of world that is another one
  # than the one it left with (`BezgelorCore.EntityId`).
  defp stale_unit_command?(:server_entity_command, <<guid::little-32, _::bitstring>>, %{
         connection_type: :world,
         session_data: session_data
       }) do
    session_data[:entity_guid] == nil and not own_unit?(guid, session_data[:character_id])
  end

  defp stale_unit_command?(_opcode, _payload, _state), do: false

  defp own_unit?(guid, id) when is_integer(id) and id > 0, do: guid == BezgelorCore.EntityId.player(id)
  defp own_unit?(_guid, _id), do: false

  # A plug (ServerEntityCreate of entity type 15) for a player who is in no zone: the zone it just left sent it,
  # and it waited here while the teleport was handled. On the destination's map it would be a plug of another
  # one, or one the map entry has sent already. A zone's later ones come after the world entry has set
  # `:entity_guid` again. Only creates are held back: a plug taken away is always passed on.
  defp stale_plug?(:server_entity_create, <<_guid::little-32, type, _::bitstring>>, %{
         connection_type: :world,
         session_data: session_data
       }) do
    session_data[:entity_guid] == nil and
      Bitwise.band(type, 0x3F) == ServerEntityCreate.plug_type()
  end

  defp stale_plug?(_opcode, _payload, _state), do: false

  # An action bar (ServerShowActionBar) in a slot where the map entry has just shown one (`:entry_bars`, the house's),
  # for a player who is in no zone: the zone it just left hid or changed its own bar there, and that waited here while
  # the teleport was handled. Sent now, it would take the destination's bar away. In any other slot, and where the map
  # entry shows no bar, it is still passed on: it takes the left zone's bar off.
  defp stale_bar?(:server_show_action_bar, <<_::4, slot::4, _::bitstring>>, %{
         connection_type: :world,
         session_data: session_data
       }) do
    session_data[:entity_guid] == nil and slot in (session_data[:entry_bars] || [])
  end

  defp stale_bar?(_opcode, _payload, _state), do: false

  # Private functions

  defp send_server_hello(state) do
    # Build ServerHello packet matching NexusForever's format exactly.
    # IMPORTANT: NexusForever writes ALL values as continuous bits with NO byte alignment.
    # After writing ConnectionType (5 bits), AuthMessage continues from bit 5, not a new byte.
    connection_type_value =
      if state.connection_type == :world, do: @connection_type_world, else: @connection_type_auth

    # Write all fields as bits to match NexusForever's GamePacketWriter behavior
    writer =
      PacketWriter.new()
      |> PacketWriter.write_bits(@auth_version, 32)
      |> PacketWriter.write_bits(BezgelorCore.Realm.id(), 32)
      |> PacketWriter.write_bits(@default_realm_group_id, 32)
      # RealmGroupEnum (unused)
      |> PacketWriter.write_bits(0, 32)
      # StartupTime (unused)
      |> PacketWriter.write_bits(0, 64)
      # ListenPort (unused)
      |> PacketWriter.write_bits(0, 16)
      |> PacketWriter.write_bits(connection_type_value, 5)
      |> PacketWriter.write_bits(@auth_message, 32)
      # ProcessId (unused)
      |> PacketWriter.write_bits(0, 32)
      # ProcessCreationTime (unused)
      |> PacketWriter.write_bits(0, 64)
      # Unused
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.flush_bits()

    payload = PacketWriter.to_binary(writer)

    # World: ServerRealmEncrypted (auth build key); auth/realm: plain.
    deliver(state, :server_hello, payload)
  end

  # The one outbound path for game messages. On the world connection every
  # message, ServerHello included, goes inside the encrypted ServerRealmEncrypted
  # wrapper - the client rejects anything else ("message from [id] without
  # wrapper", WildStar64+0x150cc). Auth/realm connections send plain frames.
  # The one exception is the pong, which answer_ping/2 sends bare.
  defp deliver(%{connection_type: :world} = state, opcode, payload),
    do: do_send_encrypted_world_packet(state, opcode, payload)

  defp deliver(state, opcode, payload), do: do_send_packet(state, opcode, payload)

  # Encode a packet struct and deliver it.
  defp deliver_packet(state, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    deliver(state, module.opcode(), PacketWriter.to_binary(writer))
  end

  # Handler replies asking for ServerAuthEncrypted (the realm server's wrapper).
  # A world connection still only ever uses its own wrapper.
  defp deliver_auth_encrypted(%{connection_type: :world} = state, opcode, payload),
    do: do_send_encrypted_world_packet(state, opcode, payload)

  defp deliver_auth_encrypted(state, opcode, payload),
    do: do_send_encrypted_packet(state, opcode, payload)

  defp do_send_packet(state, opcode, payload) when is_atom(opcode) do
    case resolve_opcode(state, opcode) do
      {:ok, opcode_int} -> do_send_packet(state, opcode_int, payload)
      :error -> state
    end
  end

  defp do_send_packet(%{client: client} = state, opcode, payload) when is_pid(client) do
    send(client, {:server_message, self(), opcode, payload})
    state
  end

  defp do_send_packet(%{state: :disconnected} = state, _opcode, _payload), do: state

  defp do_send_packet(
         %{socket: socket, transport: transport, connection_type: conn_type} = state,
         opcode,
         payload
       ) do
    opcode_int = opcode
    packet = Framing.frame_packet(opcode_int, payload)

    case transport.send(socket, packet) do
      :ok ->
        Logger.debug(
          "[#{server_name(conn_type)}] Sent: #{Opcode.name(opcode)} (#{byte_size(payload)} bytes)"
        )

        state

      {:error, reason} ->
        handle_send_error(state, reason)
    end
  end

  # A teleport the zone asked for: Teleport.teleport_to/2 and its packets.
  defp teleport(location, state) do
    {result, packets, state} =
      case travel(Map.delete(location, :translocate), state) do
        {:ok, packets, state} ->
          session = ArrivalVoice.started(state.session_data, location)
          {:ok, packets, %{state | session_data: session}}

        {:error, reason, packets, state} ->
          Logger.info("Teleport refused: #{inspect(reason)}")
          {:error, packets, state}
      end

    state =
      Enum.reduce(packets, state, fn {opcode, payload}, acc ->
        do_send_encrypted_world_packet(acc, opcode, payload)
      end)

    {:noreply, translocated(state, location, result)}
  end

  # The return to the place of the Translocate Beacon (`Zone.Translocate`): the place is used up once the player is on
  # their way, and theirs again when they are not.
  defp translocated(state, %{translocate: _place}, :ok),
    do: %{state | session_data: Map.delete(state.session_data, :translocate)}

  defp translocated(%{session_data: session} = state, %{translocate: place}, _refused) do
    with {_, _} = zone_key <- session[:zone_key],
         guid when is_integer(guid) <- session[:entity_guid],
         do: BezgelorWorld.Zone.Instance.translocate_place(zone_key, guid, place)

    state
  end

  defp translocated(state, _location, _result), do: state

  # A Rapid Transport carries its fare, taken as the trip is made.
  defp travel(%{fare: _} = location, state), do: BezgelorWorld.RapidTransport.ride(state, location)
  defp travel(location, state), do: BezgelorProtocol.Teleport.teleport_to(state, location)

  # Send an encrypted packet wrapped in ServerRealmEncrypted (world server).
  # Uses opcode 0x03DC instead of 0x0076.
  defp do_send_encrypted_world_packet(%{state: :disconnected} = state, _opcode, _payload),
    do: state

  defp do_send_encrypted_world_packet(state, opcode, payload) when is_atom(opcode) do
    case resolve_opcode(state, opcode) do
      {:ok, opcode_int} -> do_send_encrypted_world_packet(state, opcode_int, payload)
      :error -> state
    end
  end

  defp do_send_encrypted_world_packet(%{client: client} = state, opcode, payload)
       when is_pid(client) do
    send(client, {:server_message, self(), opcode, payload})
    state
  end

  defp do_send_encrypted_world_packet(%{connection_type: conn_type} = state, opcode, payload) do
    case encode_world_packet(state, opcode, payload) do
      {:ok, packet} ->
        Logger.debug(
          "[#{server_name(conn_type)}] Sending encrypted (world): #{Opcode.name(opcode)} (#{byte_size(payload)} bytes)"
        )

        write(state, packet)

      :error ->
        state
    end
  end

  # Several ServerEntityCommands: each in its own envelope, as always, and all in one write.
  # (A session with no socket, and one that is not a world connection, get them one by one.)
  defp deliver_moves(state, []), do: state
  defp deliver_moves(%{state: :disconnected} = state, _payloads), do: state

  defp deliver_moves(%{client: client} = state, payloads) when is_pid(client),
    do: Enum.reduce(payloads, state, &deliver(&2, :server_entity_command, &1))

  defp deliver_moves(%{connection_type: :world} = state, payloads) do
    opcode = Opcode.to_integer(:server_entity_command)

    packets =
      for payload <- payloads, {:ok, packet} <- [encode_world_packet(state, opcode, payload)], do: packet

    Logger.debug("[#{server_name(:world)}] Sending #{length(packets)} ServerEntityCommands in one write")
    write(state, packets)
  end

  defp deliver_moves(state, payloads),
    do: Enum.reduce(payloads, state, &deliver(&2, :server_entity_command, &1))

  defp write(state, []), do: state

  defp write(%{socket: socket, transport: transport} = state, data) do
    case transport.send(socket, data) do
      :ok -> state
      {:error, reason} -> handle_send_error(state, reason)
    end
  end

  # A packet as it goes on the wire: encrypted, in a ServerRealmEncrypted envelope, framed.
  defp encode_world_packet(%{connection_type: conn_type, encryption: encryption}, opcode_int, payload) do
    stats_started = PacketStats.sent_start()

    # The client skips a message over its size limit and says nothing to the player (the
    # store showed no offers for this). Most messages have the default, 0x1FFFE bytes, and
    # the envelope this goes out in is one of them (client 0x140335ec0, 0x140331990).
    if byte_size(payload) > @client_default_message_limit * 0.75 do
      Logger.warning(
        "[#{server_name(conn_type)}] #{Opcode.name(opcode_int)} is #{byte_size(payload)} bytes; " <>
          "the client drops a message over #{@client_default_message_limit} bytes: split it"
      )
    end

    # Build inner packet: opcode (16 bits) + payload
    inner =
      PacketWriter.new()
      |> PacketWriter.write_bits(opcode_int, 16)
      |> PacketWriter.write_bytes(payload)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    # Encrypt the inner packet
    case PacketCrypt.encrypt(encryption, inner) do
      {:ok, encrypted} ->
        # Build ServerRealmEncrypted payload: size (data length + 4) + encrypted data
        encrypted_payload =
          PacketWriter.new()
          |> PacketWriter.write_bits(byte_size(encrypted) + 4, 32)
          |> PacketWriter.write_bytes(encrypted)
          |> PacketWriter.flush_bits()
          |> PacketWriter.to_binary()

        # Frame with ServerRealmEncrypted opcode (0x03DC) for world server
        packet =
          Framing.frame_packet(Opcode.to_integer(:server_realm_encrypted), encrypted_payload)

        PacketStats.sent_stop(stats_started, opcode_int, byte_size(packet))
        {:ok, packet}

      {:error, reason} ->
        Logger.error(
          "[#{server_name(conn_type)}] Encryption failed for #{Opcode.name(opcode_int)}: #{inspect(reason)}"
        )

        :error
    end
  end

  # Send an encrypted packet wrapped in ServerAuthEncrypted (realm server).
  # This is used for realm server packets that need encryption.
  # The inner packet (opcode + payload) is encrypted with PacketCrypt,
  # then wrapped in a ServerAuthEncrypted container.
  defp do_send_encrypted_packet(%{state: :disconnected} = state, _opcode, _payload), do: state

  defp do_send_encrypted_packet(state, opcode, payload) when is_atom(opcode) do
    case resolve_opcode(state, opcode) do
      {:ok, opcode_int} -> do_send_encrypted_packet(state, opcode_int, payload)
      :error -> state
    end
  end

  defp do_send_encrypted_packet(
         %{
           socket: socket,
           transport: transport,
           connection_type: conn_type,
           encryption: encryption
         } = state,
         opcode,
         payload
       ) do
    opcode_int = opcode

    # Build inner packet: opcode (16 bits) + payload
    inner =
      PacketWriter.new()
      |> PacketWriter.write_bits(opcode_int, 16)
      |> PacketWriter.write_bytes(payload)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    # Encrypt the inner packet
    case PacketCrypt.encrypt(encryption, inner) do
      {:ok, encrypted} ->
        # Build ServerAuthEncrypted payload: size (data length + 4) + encrypted data
        # The +4 accounts for the size field itself
        encrypted_payload =
          PacketWriter.new()
          |> PacketWriter.write_bits(byte_size(encrypted) + 4, 32)
          |> PacketWriter.write_bytes(encrypted)
          |> PacketWriter.flush_bits()
          |> PacketWriter.to_binary()

        # Frame with ServerAuthEncrypted opcode (0x0076)
        packet =
          Framing.frame_packet(Opcode.to_integer(:server_auth_encrypted), encrypted_payload)

        case transport.send(socket, packet) do
          :ok ->
            Logger.debug(
              "[#{server_name(conn_type)}] Sent encrypted: #{Opcode.name(opcode)} (#{byte_size(payload)} bytes)"
            )

            state

          {:error, reason} ->
            handle_send_error(state, reason)
        end

      {:error, reason} ->
        Logger.error(
          "[#{server_name(conn_type)}] Encryption failed for #{Opcode.name(opcode)}: #{inspect(reason)}"
        )

        state
    end
  end

  # Unknown opcode atoms (invented names not in the NexusForever table) are dropped
  # with an error rather than crashing the connection.
  defp resolve_opcode(state, opcode) do
    case Opcode.fetch(opcode) do
      {:ok, value} ->
        {:ok, value}

      :error ->
        Logger.error(
          "[#{server_name(state.connection_type)}] Dropping packet with unknown opcode #{inspect(opcode)}"
        )

        :error
    end
  end

  # Handle send errors - mark connection as dead for fatal errors to prevent log floods
  defp handle_send_error(%{connection_type: conn_type} = state, reason) do
    case reason do
      # The send waited for the listener's send timeout (ConnectionLimits, send_timeout_ms): the
      # client is not reading, and the socket has been closed (send_timeout_close). Nothing more
      # is sent, none of the client's messages is handled any more, and the connection ends once
      # it has been through what else is already in its mailbox.
      :timeout ->
        if state.state != :disconnected do
          Logger.info(
            "[#{server_name(conn_type)}] Closing: the client took nothing for " <>
              "#{div(BezgelorProtocol.ConnectionLimits.get(:game, :send_timeout_ms), 1000)} s " <>
              "(#{state.session_data[:client_addr]})"
          )

          send(self(), :send_timeout)
        end

        %{state | state: :disconnected}

      fatal when fatal in [:enotconn, :closed, :econnreset, :epipe, :etimedout] ->
        # Only log once for fatal errors, mark as disconnected
        if state.state != :disconnected do
          Logger.warning("[#{server_name(conn_type)}] Connection lost: #{inspect(reason)}")
        end

        %{state | state: :disconnected}

      _ ->
        Logger.warning("[#{server_name(conn_type)}] Failed to send packet: #{inspect(reason)}")
        state
    end
  end

  # Data held for frames beyond the buffer limit ends the connection, whatever the frames say.
  defp check_buffer_size(%{buffer: buffer} = state) do
    max = ConnectionLimits.get(:game, :max_buffer_bytes)
    if byte_size(buffer) > max, do: {:error, {:buffer_over_limit, byte_size(buffer)}}, else: state
  end

  # A frame size that describes no frame, or a frame over the limit, leaves nothing that can
  # be framed after it: the error ends the connection (handle_info/2 for :tcp).
  defp process_buffer({:error, reason}), do: {:error, reason}

  defp process_buffer(%{buffer: buffer} = state) do
    max = ConnectionLimits.get(:game, :max_frame_bytes)

    case Framing.parse_packets(buffer, max_frame_bytes: max) do
      {:ok, packets, remaining} ->
        state = %{state | buffer: remaining}
        process_packets(packets, state)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp process_packets([], state), do: {:ok, state}
  # Nothing can be sent to this client any more, and the connection is about to end (handle_send_error/2): what the
  # client asked for before is not done.
  defp process_packets(_packets, %{state: :disconnected} = state), do: {:ok, state}

  defp process_packets([{opcode, payload} | rest], state) do
    case handle_packet(opcode, payload, state) do
      {:ok, state} ->
        process_packets(rest, state)

      {:error, reason} ->
        {:error, reason}
    end
  end

  # The network layer's ping (0x0000) travels bare, never inside a wrapper, on the realm and
  # the world connection alike. The client's frame reader takes a bare 0x0000 or 0x0001 before
  # any game message, so neither meets the world connection's wrapper check (ReadMessageFrame
  # 0x140331990). Its ping is a one-byte number below 20 (codec 0x14007b1d0, shared with the
  # pong); the next ping goes out at most every 500 ms and only once the last one has been
  # answered (0x140332dd0). The pong that answers it, also bare, carries the same byte; the
  # client times the round trip from it for GameLib.GetLatency (0x140333790).
  @ping 0x0000
  @pong 0x0001

  defp handle_packet(@ping, payload, state) do
    BezgelorProtocol.RateLimit.guard(state, :state, fn state ->
      {:ok, answer_ping(state, payload)}
    end)
  end

  # The player waits for a zone to load: the client's messages wait too, so they keep their order.
  defp handle_packet(opcode, payload, %{session_data: %{entry_wait: _}} = state),
    do: EnteredWorldHandler.hold(state, opcode, payload)

  defp handle_packet(opcode, payload, state) do
    start_time = System.monotonic_time(:microsecond)

    case Opcode.from_integer(opcode) do
      {:ok, opcode_atom} ->
        # Skip logging outer encrypted packet wrapper - inner handler logs the actual opcode
        unless opcode_atom in [:client_encrypted, :client_packed_world] do
          Logger.debug(
            "[#{server_name(state.connection_type)}] Recv: #{Opcode.name(opcode_atom)} (#{byte_size(payload)} bytes)"
          )
        end

        result = dispatch_to_handler(opcode_atom, payload, state, start_time)
        result

      {:error, :unknown_opcode} ->
        Logger.warning(
          "[#{server_name(state.connection_type)}] Unknown opcode: 0x#{Integer.to_string(opcode, 16)}"
        )

        {:ok, state}
    end
  end

  defp answer_ping(state, <<sequence>>), do: do_send_packet(state, @pong, <<sequence>>)

  defp answer_ping(state, payload) do
    Logger.debug(
      "[#{server_name(state.connection_type)}] Ping with a #{byte_size(payload)}-byte body, not answered"
    )

    state
  end

  # Wrapper opcodes that log inner content - suppress outer logging
  @wrapper_opcodes [:client_encrypted, :client_packed_world]

  defp dispatch_to_handler(opcode_atom, payload, state, start_time) do
    alias BezgelorProtocol.PacketRegistry

    case PacketRegistry.lookup(opcode_atom) do
      nil ->
        Logger.debug(
          "[#{server_name(state.connection_type)}] No handler for #{Opcode.name(opcode_atom)}"
        )

        BezgelorProtocol.PacketEvents.unhandled(state, opcode_atom)
        {:ok, state}

      handler ->
        # Per-family rate limits (BezgelorProtocol.RateLimit); the wrappers pass and
        # their handlers count the message inside.
        result = BezgelorProtocol.RateLimit.dispatch(state, opcode_atom, payload, handler)
        elapsed_us = System.monotonic_time(:microsecond) - start_time
        elapsed_ms = elapsed_us / 1000

        # Skip logging for wrapper packets (inner handler logs the actual opcode)
        log_handler_result? = opcode_atom not in @wrapper_opcodes

        case result do
          {:ok, new_state} ->
            if log_handler_result? do
              Logger.debug(
                "[#{server_name(state.connection_type)}] Handled #{Opcode.name(opcode_atom)} in #{Float.round(elapsed_ms, 2)}ms"
              )
            end

            {:ok, new_state}

          {:reply, reply_opcode, reply_payload, new_state} ->
            updated_state = %{state | session_data: new_state.session_data}
            reply = [{reply_opcode, reply_payload}]
            new_state = replied(updated_state, new_state, reply, &deliver/3)

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{Opcode.name(reply_opcode)} in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_encrypted, reply_opcode, reply_payload, new_state} ->
            # Send encrypted packet (for realm server)
            updated_state = %{state | session_data: new_state.session_data}
            reply = [{reply_opcode, reply_payload}]
            new_state = replied(updated_state, new_state, reply, &deliver_auth_encrypted/3)

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{Opcode.name(reply_opcode)} (encrypted) in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_multi, responses, new_state} ->
            # Send multiple packets in sequence
            updated_state = %{state | session_data: new_state.session_data}

            new_state = replied(updated_state, new_state, responses, &deliver/3)

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{length(responses)} packets in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_multi_encrypted, responses, new_state} ->
            # Send multiple encrypted packets in sequence (for realm server)
            updated_state = %{state | session_data: new_state.session_data}

            new_state = replied(updated_state, new_state, responses, &deliver_auth_encrypted/3)

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{length(responses)} encrypted packets in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_world_encrypted, reply_opcode, reply_payload, new_state} ->
            # Send encrypted packet using ServerRealmEncrypted (for world server)
            updated_state = %{state | session_data: new_state.session_data}
            reply = [{reply_opcode, reply_payload}]

            new_state =
              replied(updated_state, new_state, reply, &do_send_encrypted_world_packet/3)

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{Opcode.name(reply_opcode)} (world encrypted) in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:reply_multi_world_encrypted, responses, new_state} ->
            # Send multiple encrypted packets using ServerRealmEncrypted (for world server)
            updated_state = %{state | session_data: new_state.session_data}

            new_state =
              replied(updated_state, new_state, responses, &do_send_encrypted_world_packet/3)

            Logger.debug(
              "[#{server_name(state.connection_type)}] #{Opcode.name(opcode_atom)} -> #{length(responses)} world encrypted packets in #{Float.round(elapsed_ms, 2)}ms"
            )

            {:ok, new_state}

          {:error, reason} ->
            Logger.warning(
              "[#{server_name(state.connection_type)}] Handler error for #{Opcode.name(opcode_atom)}: #{inspect(reason)} (#{Float.round(elapsed_ms, 2)}ms)"
            )

            {:error, reason}

          # A handler returning an unknown shape (e.g. an unwired handler's
          # {:reply, op, payload, state, opts}) must not crash the connection.
          other ->
            Logger.error(
              "[#{server_name(state.connection_type)}] Unexpected result from #{inspect(handler)} for #{Opcode.name(opcode_atom)}: #{inspect(other, limit: 5)}"
            )

            {:ok, state}
        end
    end
  end

  # The handler's state after its answer went out. A send that finds the client gone says so in the state it returns.
  defp replied(state, new_state, packets, send) do
    case Enum.reduce(packets, state, fn {opcode, payload}, acc -> send.(acc, opcode, payload) end) do
      %{state: :disconnected} -> %{new_state | state: :disconnected}
      _ -> new_state
    end
  end

  # Terminate callback - persist quests and position on disconnect, clean up handlers
  @impl GenServer
  def terminate(_reason, state) do
    # Cancel the persistence timer if running
    if state.quest_persist_timer do
      Process.cancel_timer(state.quest_persist_timer)
    end

    reason = get_in(state.session_data, [:disconnect_reason]) || :disconnect
    # Time played is saved here too: a disconnect on a loading screen leaves no unit to leave with.
    state = save_played(state)
    state = state |> leave_world(reason) |> flush_latency()
    # One whose character went to another connection: unless that one has come in, the character is gone now.
    if reason == :replaced and is_integer(state.session_data[:character_id]),
      do: offline(state.session_data[:character_id])

    # The live round-trip row goes with the connection, whether or not there was a character to
    # store it for (#2498).
    BezgelorProtocol.Latency.Table.delete(self())

    if state.connection_type == :world do
      Bezgelor.Events.emit(:session_disconnected, %{
        account_id: get_in(state.session_data, [:account_id]),
        reason: reason
      })
    end

    # Unregister session from WorldManager. Only world connections register one; the
    # realm connection also knows the account id, and must not reach for the world app
    # (which is not running in every deployment or test).
    account_id = get_in(state.session_data, [:account_id])

    if state.connection_type == :world and account_id do
      BezgelorWorld.WorldManager.unregister_session(account_id, self())
    end

    :ok
  end

  @doc """
  Serialize map selection, entry and travel for one account on this world server.
  A relog cannot replace the session between an ownership check and the position
  write, unit id change or zone admission. Never hold this across client loading.
  """
  @spec with_world_lock(map(), (-> result)) :: result when result: var
  def with_world_lock(session, fun),
    do: :global.trans({{__MODULE__, session[:account_id]}, self()}, fun, [node()])

  @doc "Record the server-side map reference while holding the account lock."
  @spec track_map_entry(:selection | :visit, map()) :: :ok
  def track_map_entry(kind, session) do
    # A teleport has already left its previous zone.
    BezgelorWorld.WorldManager.track_entry(kind, session)
    :ok
  end

  @doc "Is this connection still the registered player for the account?"
  @spec owns_world_session?(map()) :: boolean()
  def owns_world_session?(session), do: BezgelorWorld.WorldManager.owns_entry?(:active, session)

  @doc "Reserve a character's build until the connection admits it or the loading timer expires."
  @spec start_ability_entry(map(), non_neg_integer()) ::
          {:ok, map()} | {:error, :busy | :ability_entry_expired}
  def start_ability_entry(state, character_id) do
    cond do
      ability_entry_expired?(state) ->
        {:error, :ability_entry_expired}

      match?(%{character_id: ^character_id}, state.session_data[:ability_entry]) ->
        # A repeated selection must not extend the original deadline.
        {:ok, state}

      true ->
        with :ok <- BezgelorProtocol.AbilityEntryGuard.claim(character_id) do
          state = abandon_ability_entry(state)
          timer = :erlang.start_timer(@ability_entry_timeout_ms, self(), :ability_entry)
          {:ok, put_in(state.session_data[:ability_entry], %{character_id: character_id, timer: timer})}
        end
    end
  end

  @doc "A pending initial entry has run out of loading time, even if its timer message is still queued."
  @spec ability_entry_expired?(map()) :: boolean()
  def ability_entry_expired?(%{session_data: %{ability_entry: %{timer: timer}}}),
    do: Process.read_timer(timer) in [false, 0]

  def ability_entry_expired?(_state), do: false

  @doc "Cancel the pending timer and release the claim after admitting the character to its zone."
  @spec finish_ability_entry(map()) :: map()
  def finish_ability_entry(%{session_data: %{ability_entry: entry} = session} = state) do
    state = %{state | session_data: Map.delete(session, :ability_entry)}
    Process.cancel_timer(entry.timer)
    BezgelorProtocol.AbilityEntryGuard.release(entry.character_id)
    release_taken_over(state)
  end

  def finish_ability_entry(state), do: state

  @doc "The connections the character was taken over from may end (`EntryHandover`)."
  @spec release_taken_over(map()) :: map()
  def release_taken_over(state) do
    {standing, session} = Map.pop(state.session_data, :taken_over, [])
    EntryHandover.release(standing)
    %{state | session_data: session}
  end

  @doc """
  Watch the zone the player has just entered (`WorldEntryHandler`), in place of the one watched
  before. The connection learns of its end (`handle_info/2`, `:DOWN`): a zone that failed takes
  the connection with it. Must run in the connection process.
  """
  @spec watch_zone(map(), pid()) :: map()
  def watch_zone(%{session_data: %{zone_key: {_world_id, _instance_id} = key}} = state, zone)
      when is_pid(zone) do
    state = unwatch_zone(state)
    put_in(state.session_data[:zone_watch], {Process.monitor(zone), key})
  end

  @doc "Stop watching the zone (`watch_zone/2`): the player has left it."
  @spec unwatch_zone(map()) :: map()
  def unwatch_zone(%{session_data: %{zone_watch: {ref, _key}}} = state) do
    Process.demonitor(ref, [:flush])
    update_in(state.session_data, &Map.delete(&1, :zone_watch))
  end

  def unwatch_zone(state), do: state

  # A supervisor's stop and a zone's own ending are not failures.
  defp zone_failed?(reason) when reason in [:normal, :shutdown], do: false
  defp zone_failed?({:shutdown, _}), do: false
  defp zone_failed?(_reason), do: true

  @doc """
  Take the connection's player out of the world: on logout back to character
  select (the connection stays open) and on disconnect.

  The zone instance drops the player (other players get ServerEntityDestroy),
  quests and position are persisted, the WorldManager session is unregistered,
  and the connection stops being a viewer of any creature. The client has unloaded the world by then, so a creature
  ServerEntityCommand reaching it is an "Unhandled network message" error.

  The world keys are removed from session_data so a late movement packet can't
  re-register creature views. Calling it when not in the world does nothing.
  Must run in the connection process.
  """
  @spec leave_world(map(), atom()) :: map()
  def leave_world(state, reason \\ :logout)

  def leave_world(%{connection_type: :world} = state, reason) do
    # Stop a loading zone from admitting a player who has already left.
    state = EnteredWorldHandler.cancel(state)

    if state.session_data[:entity_guid] || state.session_data[:pending_teleport] do
      session_logout(state.session_data, reason)
      BezgelorProtocol.MovementCheck.log_totals(state.session_data)

      # Another connection waits (`EntryHandover`), and makes sure of the queued writes itself: a slow database holds
      # this one up no longer than a moment.
      waited_for? = reason in [:replaced, :other_character]
      state = save_played(state, waited_for?)

      character = state.session_data[:character]

      # A different character can own the account now. Only a newer visit by
      # this character supersedes its final position and instance departure.
      with_world_lock(state.session_data, fn ->
        if BezgelorWorld.WorldManager.owns_entry?(:visit, state.session_data) do
          # Landing moves the unit by GUID. Do it while a replacement cannot
          # enter, then take the zone's authoritative position for the save.
          why = if reason == :replaced, do: :handover, else: :logout
          state = state |> BezgelorProtocol.TaxiFlight.land() |> leave_zone(why)

          # In transit there is no unit. The transfer already saved its destination.
          if state.session_data[:entity_guid] do
            persist_position_on_logout(character, state.session_data)
          end

          BezgelorDb.WriteBehind.flush(
            character.id,
            :all,
            if(waited_for?, do: @waited_for_flush_ms)
          )

          BezgelorDb.WriteBehind.close_session(character.id)

          BezgelorWorld.Instances.logged_out(state.session_data)
          BezgelorWorld.WorldManager.release_entry(:visit, state.session_data)
        else
          # leave_status only removes a unit belonging to this connection.
          leave_zone(state)
        end
      end)

      if character && character.id do
        BezgelorWorld.Progress.stop(character.id, self())
        # (The friends and the guild of a character that comes back on another connection hear nothing: `terminate/2`.)
        if reason != :replaced, do: offline(character.id)
      end

      # The in-world session (chat, whispers); world entry registers it again.
      if account_id = get_in(state.session_data, [:account_id]),
        do: BezgelorWorld.WorldManager.unregister_session(account_id, self())
    end

    BezgelorProtocol.CreatureView.clear(state.session_data)

    # The round trips the client reported become one row (#2498) while the character is still
    # known; the next character on this connection starts with none.
    state = flush_latency(state)

    state = abandon_ability_entry(state)
    state = unwatch_zone(state)

    update_in(
      state.session_data,
      &Map.drop(&1, [
        :entity_guid,
        :entity,
        :world_id,
        :instance_id,
        :zone_key,
        :map_entry_ref,
        :entry_bars,
        :entered_map_entry_ref,
        :visible_creatures,
        :hidden_creatures,
        :last_view_sync,
        :decor_last,
        :taxi_flight,
        :taxi_vendor,
        :let_off,
        :place_on_leave,
        :position_saved_at,
        :logout,
        # A world change that was loading, with what it carries (cooldowns, buffs): not for the next character.
        :pending_teleport,
        :arrival_voice,
        :carried_cooldowns,
        :translocate,
        :in_world,
        :move_state,
        :own_move_state,
        :zone_move_state,
        # What the character rode or stood on.
        :mount_guid,
        :control_guid,
        :platform,
        :platform_gone,
        :riding
      ])
    )
  end

  def leave_world(state, _reason), do: state

  # Friends are told, channels forgotten (BezgelorWorld.Social.Presence). Only what still names this connection.
  defp offline(character_id) do
    BezgelorWorld.Social.Presence.offline(character_id, self())
    BezgelorWorld.Guild.Manager.logout(character_id, self())
  end

  # The connection's round trips, stored once and cleared (BezgelorProtocol.Latency.Flush). Runs
  # on leaving the world and when the connection ends: either may come second, and the second
  # finds nothing left. A connection with no character has nothing to store.
  defp flush_latency(%{connection_type: :world} = state) do
    if is_integer(get_in(state.session_data, [:character_id])) do
      %{state | session_data: BezgelorProtocol.Latency.Flush.flush(state.session_data)}
    else
      state
    end
  end

  defp flush_latency(state), do: state

  defp abandon_ability_entry(%{session_data: %{ability_entry: _} = session} = state) do
    BezgelorWorld.WorldManager.release_entry(:selection, session)
    # MapEntry opened the inventory cache before admission. Only its owner can close it.
    BezgelorDb.WriteBehind.close_session(session[:character_id])

    # A queued ClientEnteredWorld must not be able to join the old map after another owner edits it.
    session =
      Map.drop(session, [:character, :character_id, :character_name, :spawn_location, :map_entry_ref])

    finish_ability_entry(%{state | session_data: session})
  end

  defp abandon_ability_entry(state), do: state

  # Why the connection ends, for the event stream's session.logout / session.disconnected.
  defp disconnect_reason(state, reason) do
    if is_map(state.session_data),
      do: %{state | session_data: Map.put_new(state.session_data, :disconnect_reason, reason)},
      else: state
  end

  defp save_played(state, queued? \\ false)

  defp save_played(%{connection_type: :world} = state, queued?),
    do: %{state | session_data: BezgelorProtocol.PlayedTime.stop(state.session_data, queued?)}

  defp save_played(state, _queued?), do: state

  # session.logout on the event stream: the character left the world.
  defp session_logout(session, reason) do
    character = session[:character]

    played_s =
      case session[:world_entered_at] do
        t when is_integer(t) -> System.monotonic_time(:second) - t
        _ -> nil
      end

    Bezgelor.Events.emit(:session_logout, %{
      account_id: session[:account_id],
      character_id: character && character.id,
      world_id: session[:world_id],
      world_zone_id: session[:zone_id],
      instance_id: session[:instance_id],
      reason: reason,
      played_s: played_s
    })
  end

  # Remove the player from its zone instance and adopt the zone's final entity
  # (authoritative position/rotation) for logout persistence.
  defp leave_zone(state, why \\ :logout) do
    entity_guid = get_in(state.session_data, [:entity_guid])
    # Zone.Instance is keyed by world id; session_data[:zone_id] is the WorldZone.
    world_id = get_in(state.session_data, [:world_id])
    instance_id = get_in(state.session_data, [:instance_id]) || 1

    with true <- state.connection_type == :world and entity_guid != nil and world_id != nil,
         # The zone says, in the call that drops the player, which place to store: its own, or for a player the
         # zone has in mid-air (the window was closed before landing) or on a moving platform the last one it stood at. One call, so a busy
         # zone cannot turn an answer into "mid-air".
         # Only the player this connection entered: after a relog on a new connection the
         # zone holds the new one's (Zone.Instance.leave_status/3).
         {:ok, entity, place} <-
           BezgelorWorld.Zone.Instance.leave_status(
             {world_id, instance_id},
             entity_guid,
             self(),
             why
           ) do
      # Let off in the air by a ride and not down yet: the place is the ground below, not where they last stood.
      now = System.monotonic_time(:millisecond)
      falling = entity != nil and BezgelorProtocol.PositionSave.falling?(state.session_data, entity.position, now)
      entity = if falling, do: BezgelorProtocol.PositionSave.place(state.session_data, entity, now), else: entity

      state = put_in(state.session_data[:place_on_leave], if(falling, do: :here, else: place))
      put_in(state.session_data[:entity], entity)
    else
      _ -> state
    end
  catch
    # Zone instance busy or gone: fall back to the connection's own copy.
    :exit, {:timeout, _} ->
      still_in_the_zone(state.session_data)
      state

    :exit, _ ->
      state
  end

  # A zone that did not answer still has the character, and what it stores as it lets it go is newer than what is stored
  # now. That is kept with the account until then, so that nobody reads the character before (`EntryHandover.settle/4`).
  # (A zone that has ended has nothing of it, though another may run in its place by now.)
  defp still_in_the_zone(%{zone_watch: {ref, _key}} = session) do
    if Process.demonitor(ref, [:info]) and BezgelorWorld.WorldManager.owns_entry?(:visit, session),
      do: BezgelorWorld.WorldManager.ending(session.account_id, session.character_id, self())
  catch
    :exit, reason ->
      Logger.error(
        "Character #{session.character_id} left while its zone did not answer, and that could not be kept: " <>
          inspect(reason, limit: 5, printable_limit: 200)
      )
  end

  defp still_in_the_zone(_session), do: :ok

  # Persist character position on logout. In mid-air or on a moving platform by the zone's word at the leave (see leave_zone/1): the last place it stood is written
  # if the zone knows of one and no periodic save came after it; else nothing, so that the stored place (that save's, or
  # a teleport's) stands.
  defp persist_position_on_logout(character, %{place_on_leave: nil}) do
    Logger.info("Character #{character.id} left mid-air or on a moving platform: its stored place is kept")
    :ok
  end

  defp persist_position_on_logout(
         character,
         %{place_on_leave: %{at: at}, position_saved_at: saved} = session
       )
       when is_integer(saved) and saved > at,
       do: persist_position_on_logout(character, %{session | place_on_leave: nil})

  defp persist_position_on_logout(
         character,
         %{place_on_leave: %{position: position} = place} = session
       ) do
    Logger.info(
      "Character #{character.id} left mid-air or on a moving platform: stored where it last stood, #{inspect(position)}"
    )

    session =
      session
      |> Map.merge(%{
        place_on_leave: :here,
        entity: %{session.entity | position: position, rotation: place.rotation}
      })
      |> Map.put(:zone_id, place.world_zone_id || session[:zone_id])

    persist_position_on_logout(character, session)
  end

  defp persist_position_on_logout(character, session_data) do
    entity = session_data[:entity]
    zone_id = session_data[:zone_id]
    world_id = session_data[:world_id]

    # Only persist if we have valid entity position data
    if entity && entity.position do
      {x, y, z} = entity.position

      {rot_x, rot_y, rot_z} =
        case entity.rotation do
          {rx, ry, rz} -> {rx, ry, rz}
          _ -> {0.0, 0.0, 0.0}
        end

      position_attrs = %{
        location_x: x,
        location_y: y,
        location_z: z,
        rotation_x: rot_x,
        rotation_y: rot_y,
        rotation_z: rot_z,
        world_zone_id: zone_id,
        world_id: world_id
      }

      # Every field is written: `character` is the one held since login, and an in-world
      # teleport has saved places it does not have. Queued, behind a periodic save still waiting: a database
      # that is away stops nothing of what else a logout does, and the next login waits for the write. (Its own key: the
      # next session's periodic saves have no world, and must not take its place.)
      BezgelorDb.WriteBehind.enqueue(
        character.id,
        :character,
        fn -> Characters.save_position(character.id, position_attrs) end,
        key: :logout_position,
        what: "position at logout"
      )
    else
      :ok
    end
  end

  # Helper to get human-readable server name for logging
  defp server_name(:auth), do: "Auth"
  defp server_name(:realm), do: "Realm"
  defp server_name(:world), do: "World"
  defp server_name(other), do: "#{other}"

  # Generate a short connection ID for log tracing
  # Format: port + 3-char random suffix (e.g., "52341abc")
  defp generate_conn_id(port) do
    suffix = :crypto.strong_rand_bytes(2) |> Base.encode16(case: :lower) |> binary_part(0, 3)
    "#{port}#{suffix}"
  end
end
