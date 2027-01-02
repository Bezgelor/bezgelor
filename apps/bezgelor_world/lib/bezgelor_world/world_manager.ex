defmodule BezgelorWorld.WorldManager do
  @moduledoc """
  Manages active world sessions and entity state.

  ## Overview

  The WorldManager is responsible for:
  - Generating unique entity GUIDs
  - Tracking active player sessions
  - Managing entity registry
  - Coordinating visibility updates (future)

  For Phase 6, this is a simple registry. Future phases will add
  zones, visibility ranges, and multi-server coordination.

  ## Entity GUIDs

  GUIDs are 64-bit identifiers structured as:
  - Bits 60-63: Entity type (1=player, 2=creature, 3=object, 4=vehicle)
  - Bits 48-59: Reserved for server ID
  - Bits 0-47: Unique counter

  ## Session Tracking

  Each connected player has a session entry tracking:
  - Account ID
  - Character ID
  - Connection PID
  - Entity GUID

  ## Reads

  Sessions are mirrored into protected ETS tables (by account, plus bag
  indexes by entity guid and character id) that only this process writes.
  `get_session/1`, `get_session_by_entity_guid/1`, `get_session_by_character/1`,
  `list_sessions/0` and `session_count/0` read ETS directly, so combat and
  broadcast paths never queue behind this process or copy the whole session map.
  Writes that later reads depend on (`register_session/4`, `set_entity_guid/2`,
  `update_session_zone/3`) are synchronous so a caller sees its own write.
  """

  use GenServer

  require Logger

  @type session :: %{
          character_id: non_neg_integer(),
          character_name: String.t() | nil,
          connection_pid: pid(),
          entity_guid: non_neg_integer() | nil,
          zone_id: non_neg_integer() | nil,
          instance_id: non_neg_integer() | nil,
          bot: boolean()
        }

  @type entry_kind :: :selection | :visit
  @type entry_key :: {entry_kind(), non_neg_integer(), non_neg_integer()}
  @type zone_key :: {non_neg_integer(), non_neg_integer()}

  @type state :: %{
          sessions: %{non_neg_integer() => session()},
          name_to_account: %{String.t() => non_neg_integer()},
          zone_index: %{{non_neg_integer(), non_neg_integer()} => MapSet.t(non_neg_integer())},
          entities: %{non_neg_integer() => any()}
        }

  # Lock-free unit id counter (:atomics in :persistent_term). Spawning a world
  # allocates tens of thousands of ids; routing each through this GenServer made it
  # a startup bottleneck that starved session lookups and broadcasts.
  @guid_counter_key {__MODULE__, :guid_counter}

  # ETS mirrors of the session map (owned and written by this process).
  @sessions_table Module.concat(__MODULE__, Sessions)
  @guid_index Module.concat(__MODULE__, SessionsByGuid)
  @character_index Module.concat(__MODULE__, SessionsByCharacter)

  # A visit outlives a WorldManager restart along with its zone and connection.
  # The supervisor owns the table. Only WorldManager registers owners.
  # During an outage a connection can retire its own exact entry.
  @entries_table Module.concat(__MODULE__, MapEntries)

  ## Client API

  @doc "Start the WorldManager."
  def start_link(opts \\ []) do
    if :ets.whereis(@entries_table) == :undefined,
      do: :ets.new(@entries_table, [:set, :public, :named_table])

    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Generate a unique uint32 unit id for a non-player entity.

  See `BezgelorCore.EntityId` for the id ranges. Player ids come from
  `BezgelorCore.EntityId.player/1`.
  """
  @spec generate_guid(:creature | :object | :vehicle | :corpse) :: non_neg_integer()
  def generate_guid(entity_type) when entity_type in [:creature, :object, :vehicle, :corpse] do
    counter = :atomics.add_get(guid_counter(), 1, 1)
    BezgelorCore.EntityId.build(entity_type, counter)
  end

  # The counter survives WorldManager restarts so ids of live entities are never reused.
  defp guid_counter do
    case :persistent_term.get(@guid_counter_key, nil) do
      nil ->
        ref = :atomics.new(1, signed: false)
        :persistent_term.put(@guid_counter_key, ref)
        ref

      ref ->
        ref
    end
  end

  @doc """
  Remember the map announced by this connection under the account lock.
  Selection leaves the incumbent in charge. Admission or a world change replaces
  the character's visit and invalidates any selection made on the previous map.
  Return the displaced visit so a login can retire it in another zone. The
  account's chat session can move to another character independently.
  """
  @spec track_entry(entry_kind(), map()) :: :ok | {:replaced, zone_key(), pid(), reference()}
  def track_entry(
        kind,
        %{account_id: account, character_id: id, character: %{id: id}, map_entry_ref: ref} = session
      )
      when is_reference(ref) do
    zone_key = {session.spawn_location.world_id, session.instance_id}
    GenServer.call(__MODULE__, {:track_entry, {kind, account, id}, ref, zone_key})
  end

  @doc """
  Has this character been announced to a client or admitted to a map?
  Call under the account lock before changing the name. Ask the manager so
  a release sent by this connection is processed before the check.
  """
  @spec character_in_use?(non_neg_integer(), non_neg_integer()) :: boolean()
  def character_in_use?(account_id, character_id) do
    GenServer.call(__MODULE__, {:character_in_use, account_id, character_id})
  end

  @doc "The same character's visit in another zone, read under the account lock before admission."
  @spec other_visit(map(), zone_key()) :: {zone_key(), pid(), reference()} | nil
  def other_visit(%{account_id: account, character_id: id}, zone_key) do
    case :ets.lookup(@entries_table, {:visit, account, id}) do
      [{_, pid, ref, _, old_zone}] when old_zone != zone_key -> {old_zone, pid, ref}
      _ -> nil
    end
  end

  @doc "Does this connection own the exact selection, visit or active account visit?"
  @spec owns_entry?(entry_kind() | :active, map()) :: boolean()
  def owns_entry?(kind, %{account_id: account, character_id: id, character: %{id: id}, map_entry_ref: ref})
      when is_reference(ref) do
    GenServer.call(__MODULE__, {:owns_entry, {kind, account, id}, ref})
  catch
    :exit, {reason, _} when reason in [:noproc, :shutdown] ->
      # A connection can leave for character select while the worker is down.
      # Only finalization can use this fallback. Admission and travel wait for
      # the manager to check the selection or the active account as well.
      kind == :visit and owns_entry?({:visit, account, id}, self(), ref)
  end

  def owns_entry?(_kind, _session), do: false

  @doc """
  Has another entry of the same character taken this one's visit? Read without the manager, so that a write which
  happens often can ask. No row, or none of a session's own to compare: no.
  """
  @spec superseded?(map()) :: boolean()
  def superseded?(%{account_id: account, character_id: id, map_entry_ref: ref})
      when is_reference(ref) do
    case :ets.lookup(@entries_table, {:visit, account, id}) do
      [{_, _pid, other, _, _}] -> other != ref
      _ -> false
    end
  rescue
    # The supervisor itself stopped and took the table with it.
    ArgumentError -> false
  end

  def superseded?(_session), do: false

  defp row_pid(key) do
    case :ets.lookup(@entries_table, key) do
      [{_, pid, _, _, _}] -> pid
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "The connections that have the character: in the world, and on a loading screen."
  @spec holders(non_neg_integer(), non_neg_integer()) :: [pid()]
  def holders(account_id, character_id),
    do:
      for(kind <- [:visit, :selection], pid = row_pid({kind, account_id, character_id}), do: pid)

  @doc "The characters of an account that a connection has, in the world or on a loading screen: `[{character, pid}]`."
  @spec account_holders(non_neg_integer()) :: [{non_neg_integer(), pid()}]
  def account_holders(account_id) do
    rows =
      for kind <- [:visit, :selection],
          do: {{{kind, account_id, :"$1"}, :"$2", :_, :_, :_}, [], [{{:"$1", :"$2"}}]}

    :ets.select(@entries_table, rows)
  rescue
    ArgumentError -> []
  end

  @doc """
  A connection that has a character is about to be ended by another (`BezgelorProtocol.EntryHandover`), or leaves a zone
  that does not answer: its character, its zone (the process too: one that is started again has nothing of it) and itself
  are kept with the account until `settled/1`.
  """
  @spec ending(non_neg_integer(), non_neg_integer(), pid()) :: :ok
  def ending(account_id, character_id, pid),
    do: GenServer.call(__MODULE__, {:ending, account_id, character_id, pid})

  @doc """
  The characters of the account whose connection was ended (`ending/3`), each with how long ago that was in
  milliseconds: `[{character, pid, zone, ago, process}]`. The zone is nil when the character was in none, and its
  process when it did not run.
  """
  @spec ended(non_neg_integer()) :: [ended()]
  def ended(account_id) do
    now = System.monotonic_time(:millisecond)

    for {id, pid, at, zone, zone_key} <-
          :ets.select(@entries_table, [
            {{{:ended, account_id, :"$1"}, :"$2", :"$3", :"$4", :"$5"}, [],
             [{{:"$1", :"$2", :"$3", :"$4", :"$5"}}]}
          ]),
        do: {id, pid, zone_key, now - at, zone}
  rescue
    ArgumentError -> []
  end

  @typedoc "A character whose connection was ended, that connection, its zone, how long ago (ms), and the zone's process."
  @type ended :: {non_neg_integer(), pid(), zone_key() | nil, non_neg_integer(), pid() | nil}

  @doc "What those connections (of `ended/1`; all of them by default) were at is over and stored."
  @spec settled(non_neg_integer(), :all | [ended()]) :: :ok
  def settled(account_id, ended \\ :all),
    do: GenServer.call(__MODULE__, {:settled, account_id, ended})

  @doc "Release only the entry that ended, including a cancelled selection."
  @spec release_entry(entry_kind(), map()) :: :ok
  def release_entry(kind, %{account_id: account, character_id: id, character: %{id: id}, map_entry_ref: ref}) do
    key = {kind, account, id}

    case Process.whereis(__MODULE__) do
      nil ->
        # No worker can receive a cast. Logout holds the account lock and
        # may only retire the visit that the connection actually finished.
        ended = :ets.select_delete(@entries_table, [{{key, self(), ref, :_, :_}, [], [true]}])

        if kind == :visit and ended == 1 do
          :ets.match_delete(@entries_table, {{:account, account}, self(), id, :_, :_})
        end

        :ok

      pid ->
        GenServer.cast(pid, {:release_entry, key, self(), ref})
    end
  rescue
    # The supervisor itself stopped and took the table with it.
    ArgumentError -> :ok
  end

  def release_entry(_kind, _session), do: :ok

  @doc "Register a player session."
  @spec register_session(non_neg_integer(), non_neg_integer(), String.t() | nil, pid()) :: :ok
  def register_session(account_id, character_id, character_name, connection_pid) do
    GenServer.call(
      __MODULE__,
      {:register_session, account_id, character_id, character_name, connection_pid}
    )
  end

  @doc "Update session with entity GUID."
  @spec set_entity_guid(non_neg_integer(), non_neg_integer()) :: :ok
  def set_entity_guid(account_id, entity_guid) do
    GenServer.call(__MODULE__, {:set_entity_guid, account_id, entity_guid})
  end

  @doc "Update session zone/instance (zone broadcasts, portal player lists)."
  @spec update_session_zone(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: :ok
  def update_session_zone(account_id, zone_id, instance_id) do
    GenServer.call(__MODULE__, {:update_session_zone, account_id, zone_id, instance_id})
  end

  @doc """
  Unregister a player session.

  When `connection_pid` is given, the session is only removed if it still
  belongs to that connection, so a disconnecting connection can't remove the
  session a fast relog of the same account has already registered.
  """
  @spec unregister_session(non_neg_integer(), pid() | nil) :: :ok
  def unregister_session(account_id, connection_pid \\ nil) do
    GenServer.cast(__MODULE__, {:unregister_session, account_id, connection_pid})
  end

  @doc "Get session info for an account."
  @spec get_session(non_neg_integer()) :: session() | nil
  def get_session(account_id) do
    case :ets.lookup(@sessions_table, account_id) do
      [{_account_id, session}] -> session
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "Get all active sessions."
  @spec list_sessions() :: %{non_neg_integer() => session()}
  def list_sessions do
    Map.new(:ets.tab2list(@sessions_table))
  rescue
    ArgumentError -> %{}
  end

  @doc "How many people are in the world. Bots are counted by `bot_count/0`, never as players."
  @spec session_count() :: non_neg_integer()
  def session_count, do: count_sessions(false)

  @doc "How many bots are in the world."
  @spec bot_count() :: non_neg_integer()
  def bot_count, do: count_sessions(true)

  defp count_sessions(bot?) do
    :ets.select_count(@sessions_table, [{{:_, %{bot: bot?}}, [], [true]}])
  rescue
    ArgumentError -> 0
  end

  @doc "Find session by character name."
  @spec find_session_by_name(String.t()) :: {non_neg_integer(), session()} | nil
  def find_session_by_name(character_name) do
    # A client names a bot as it is shown it, with the suffix
    GenServer.call(__MODULE__, {:find_session_by_name, BezgelorDb.BotNames.bare(character_name)})
  end

  @doc "Get session info by character ID."
  @spec get_session_by_character(non_neg_integer()) :: session() | nil
  def get_session_by_character(character_id), do: lookup_indexed(@character_index, character_id)

  @doc "Get all sessions in a specific zone instance."
  @spec get_zone_instance_sessions(non_neg_integer(), non_neg_integer()) :: [session()]
  def get_zone_instance_sessions(zone_id, instance_id) do
    GenServer.call(__MODULE__, {:get_zone_instance_sessions, zone_id, instance_id})
  end

  @doc "Get all sessions in a zone (all instances)."
  @spec get_zone_sessions(non_neg_integer()) :: [session()]
  def get_zone_sessions(zone_id) do
    GenServer.call(__MODULE__, {:get_zone_sessions, zone_id})
  end

  @doc "Get session info by entity GUID."
  @spec get_session_by_entity_guid(non_neg_integer()) :: session() | nil
  def get_session_by_entity_guid(entity_guid), do: lookup_indexed(@guid_index, entity_guid)

  defp lookup_indexed(index, key) do
    index
    |> :ets.lookup(key)
    |> Enum.find_value(fn {_key, account_id} -> get_session(account_id) end)
  rescue
    ArgumentError -> nil
  end

  ## Server Callbacks

  @impl true
  def init(_opts) do
    Logger.metadata(service: :world_manager)
    state = %{
      sessions: %{},
      name_to_account: %{},
      zone_index: %{},
      entities: %{}
    }

    # Create the id counter here (once per VM) so concurrent first callers can't race.
    _ = guid_counter()

    :ets.new(@sessions_table, [:set, :protected, :named_table, read_concurrency: true])
    :ets.new(@guid_index, [:bag, :protected, :named_table, read_concurrency: true])
    :ets.new(@character_index, [:bag, :protected, :named_table, read_concurrency: true])

    # The old monitors died with the manager. Monitoring an owner that died
    # during the restart delivers a DOWN just like a later disconnect.
    # (One that was ended, `ending/3`, is gone and has none.)
    for {key, pid, _, _, _} <- :ets.tab2list(@entries_table), elem(key, 0) != :ended do
      # An outage logout can race this snapshot. Replace just the monitor,
      # without recreating an entry that has since been retired.
      monitor = :erlang.monitor(:process, pid, [{:tag, {:entry_down, key}}])

      unless :ets.update_element(@entries_table, key, {4, monitor}) do
        Process.demonitor(monitor, [:flush])
      end
    end

    Logger.info("WorldManager started")
    {:ok, state}
  end

  @impl true
  def handle_call({:character_in_use, account, id}, _from, state) do
    in_use =
      :ets.member(@entries_table, {:selection, account, id}) or
        :ets.member(@entries_table, {:visit, account, id}) or
        get_session_by_character(id) != nil

    {:reply, in_use, state}
  end

  def handle_call({:track_entry, {kind, account, id} = key, ref, zone_key}, {pid, _}, state) do
    previous = :ets.lookup(@entries_table, key)
    if kind == :visit, do: drop_entry({:selection, account, id})

    # Replace the row in one write so a restart cannot lose both visits.
    demonitor_entry(previous)
    monitor_entry(key, pid, ref, zone_key)
    if kind == :visit, do: tell_replaced(previous, pid)

    reply =
      case previous do
        [{_, old_pid, old_ref, _, old_zone}] when kind == :visit and old_zone != zone_key ->
          {:replaced, old_zone, old_pid, old_ref}

        _ ->
          :ok
      end

    {:reply, reply, state}
  end

  def handle_call({:ending, account, id, pid}, _from, state) do
    now = System.monotonic_time(:millisecond)

    # (one ended before, whose zone has not let the character go yet, is still to be waited for)
    {zone_key, at, zone} =
      case {:ets.lookup(@entries_table, {:visit, account, id}),
            :ets.lookup(@entries_table, {:ended, account, id})} do
        {[{_, ^pid, _, _, zone_key}], _} when zone_key != nil ->
          {zone_key, now,
           BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone_key)}

        {_, [{_, _, at, zone, zone_key}]} ->
          {zone_key, at, zone}

        _ ->
          {nil, now, nil}
      end

    # (no monitor: the row stays when the connection is gone; its third field is when it was ended, its fourth the zone)
    :ets.insert(@entries_table, {{:ended, account, id}, pid, at, zone, zone_key})
    {:reply, :ok, state}
  end

  def handle_call({:settled, account, :all}, _from, state) do
    :ets.match_delete(@entries_table, {{:ended, account, :_}, :_, :_, :_, :_})
    {:reply, :ok, state}
  end

  # (one that was ended since is not among them)
  def handle_call({:settled, account, ended}, _from, state) do
    for {id, pid, _zone, _ago, _process} <- ended,
        do: :ets.match_delete(@entries_table, {{:ended, account, id}, pid, :_, :_, :_})

    {:reply, :ok, state}
  end

  def handle_call({:owns_entry, {:active, account, id}, ref}, {pid, _}, state) do
    active = owns_entry?({:account, account}, pid, id) and owns_entry?({:visit, account, id}, pid, ref)
    {:reply, active, state}
  end

  def handle_call({:owns_entry, key, ref}, {pid, _}, state) do
    {:reply, owns_entry?(key, pid, ref), state}
  end

  @impl true
  def handle_call(
        {:register_session, account_id, character_id, character_name, connection_pid},
        _from,
        state
      ) do
    session = %{
      character_id: character_id,
      character_name: character_name,
      connection_pid: connection_pid,
      entity_guid: nil,
      zone_id: nil,
      instance_id: nil,
      bot: character_name != nil and BezgelorDb.BotNames.bot?(character_name)
    }

    # Several characters on one account can still have visits to close.
    # Only the last registered character can travel, even after a restart
    # clears the chat indexes. The account row holds its id and connection.
    key = {:account, account_id}
    demonitor_entry(:ets.lookup(@entries_table, key))
    monitor_entry(key, connection_pid, character_id, nil)
    state = put_session(state, account_id, session)

    # Maintain name index for O(1) lookup
    name_to_account =
      if character_name do
        Map.put(state.name_to_account, String.downcase(character_name), account_id)
      else
        state.name_to_account
      end

    Logger.debug("Registered session for account #{account_id}, character #{character_name}")
    {:reply, :ok, %{state | name_to_account: name_to_account}}
  end

  @impl true
  def handle_call({:find_session_by_name, character_name}, _from, state) do
    # O(1) lookup using name index
    result =
      case Map.get(state.name_to_account, String.downcase(character_name)) do
        nil ->
          nil

        account_id ->
          case Map.get(state.sessions, account_id) do
            nil -> nil
            session -> {account_id, session}
          end
      end

    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_zone_instance_sessions, zone_id, instance_id}, _from, state) do
    # O(1) lookup using zone index
    sessions =
      case Map.get(state.zone_index, {zone_id, instance_id}) do
        nil ->
          []

        account_ids ->
          account_ids
          |> MapSet.to_list()
          |> Enum.map(&Map.get(state.sessions, &1))
          |> Enum.reject(&is_nil/1)
      end

    {:reply, sessions, state}
  end

  @impl true
  def handle_call({:get_zone_sessions, zone_id}, _from, state) do
    # Get all sessions across all instances of this zone
    sessions =
      state.zone_index
      |> Enum.filter(fn {{zid, _instance_id}, _account_ids} -> zid == zone_id end)
      |> Enum.flat_map(fn {_key, account_ids} -> MapSet.to_list(account_ids) end)
      |> Enum.uniq()
      |> Enum.map(&Map.get(state.sessions, &1))
      |> Enum.reject(&is_nil/1)

    {:reply, sessions, state}
  end

  @impl true
  def handle_call({:set_entity_guid, account_id, entity_guid}, _from, state) do
    state =
      case Map.get(state.sessions, account_id) do
        nil -> state
        session -> put_session(state, account_id, %{session | entity_guid: entity_guid})
      end

    {:reply, :ok, state}
  end

  @impl true
  def handle_call({:update_session_zone, account_id, zone_id, instance_id}, _from, state) do
    case Map.get(state.sessions, account_id) do
      nil ->
        {:reply, :ok, state}

      session ->
        # Remove from old zone index if exists
        zone_index =
          remove_from_zone_index(
            state.zone_index,
            account_id,
            session.zone_id,
            session.instance_id
          )

        # Add to new zone index
        zone_index = add_to_zone_index(zone_index, account_id, zone_id, instance_id)

        # Update session
        session = %{session | zone_id: zone_id, instance_id: instance_id}
        state = put_session(state, account_id, session)

        {:reply, :ok, %{state | zone_index: zone_index}}
    end
  end

  @impl true
  def handle_cast({:release_entry, key, pid, ref}, state) do
    if owns_entry?(key, pid, ref), do: drop_entry(key)
    {:noreply, state}
  end

  @impl true
  def handle_cast({:unregister_session, account_id, connection_pid}, state) do
    case Map.get(state.sessions, account_id) do
      %{connection_pid: owner} when is_pid(connection_pid) and owner != connection_pid ->
        Logger.debug("Kept session for account #{account_id}: owned by a newer connection")
        {:noreply, state}

      session ->
        # After a restart the owner can survive without a chat session.
        key = {:account, account_id}

        case :ets.lookup(@entries_table, key) do
          [{_, owner, _, _, _}] when is_nil(connection_pid) or connection_pid == owner -> drop_entry(key)
          _ -> :ok
        end

        {:noreply, drop_session(state, account_id, session)}
    end
  end

  # A connection may die without logging out. A late DOWN cannot remove its successor.
  @impl true
  def handle_info({{:entry_down, key}, monitor, :process, pid, _reason}, state) do
    :ets.match_delete(@entries_table, {key, pid, :_, monitor, :_})
    {:noreply, without_session(state, key, pid)}
  end

  # A connection that was killed could not take its session down (`unregister_session/2`), and nobody else may.
  defp without_session(state, {:account, account_id}, pid) do
    case Map.get(state.sessions, account_id) do
      %{connection_pid: ^pid} = session -> drop_session(state, account_id, session)
      _ -> state
    end
  end

  defp without_session(state, _key, _pid), do: state

  defp owns_entry?(key, pid, ref) do
    match?([{_, ^pid, ^ref, _, _}], :ets.lookup(@entries_table, key))
  rescue
    ArgumentError -> false
  end

  defp monitor_entry(key, pid, ref, zone_key) do
    monitor = :erlang.monitor(:process, pid, [{:tag, {:entry_down, key}}])
    :ets.insert(@entries_table, {key, pid, ref, monitor, zone_key})
  end

  # The connection that had the visit: its character is in the world on another one now.
  defp tell_replaced([{_, old_pid, old_ref, _, _}], pid) when old_pid != pid,
    do: send(old_pid, {:visit_retired, old_ref})

  defp tell_replaced(_previous, _pid), do: :ok

  defp drop_entry(key), do: demonitor_entry(:ets.take(@entries_table, key))

  defp demonitor_entry([]), do: :ok
  defp demonitor_entry([{_, _, _, monitor, _}]), do: Process.demonitor(monitor, [:flush])

  # Private

  # Store (or with nil, remove) an account's session in the state map and the
  # ETS mirrors. Index entries are removed by exact {key, account_id} so another
  # account sharing a key (tests reuse character ids) keeps its entry.
  defp put_session(state, account_id, session) do
    case Map.get(state.sessions, account_id) do
      nil -> :ok
      old -> unindex(account_id, old)
    end

    case session do
      nil ->
        :ets.delete(@sessions_table, account_id)
        %{state | sessions: Map.delete(state.sessions, account_id)}

      session ->
        :ets.insert(@sessions_table, {account_id, session})
        if session.entity_guid, do: :ets.insert(@guid_index, {session.entity_guid, account_id})

        if session.character_id,
          do: :ets.insert(@character_index, {session.character_id, account_id})

        %{state | sessions: Map.put(state.sessions, account_id, session)}
    end
  end

  defp unindex(account_id, old) do
    if old.entity_guid, do: :ets.delete_object(@guid_index, {old.entity_guid, account_id})

    if old.character_id,
      do: :ets.delete_object(@character_index, {old.character_id, account_id})

    :ok
  end

  defp drop_session(state, account_id, session) do
    # Remove from name index if session exists
    name_to_account =
      case session do
        %{character_name: name} when is_binary(name) ->
          Map.delete(state.name_to_account, String.downcase(name))

        _ ->
          state.name_to_account
      end

    # Remove from zone index if session exists
    zone_index =
      case session do
        %{zone_id: zone_id, instance_id: instance_id} when not is_nil(zone_id) ->
          remove_from_zone_index(state.zone_index, account_id, zone_id, instance_id)

        _ ->
          state.zone_index
      end

    state = put_session(state, account_id, nil)
    Logger.debug("Unregistered session for account #{account_id}")

    %{state | name_to_account: name_to_account, zone_index: zone_index}
  end

  # Zone index management

  defp add_to_zone_index(zone_index, account_id, zone_id, instance_id) when not is_nil(zone_id) do
    key = {zone_id, instance_id || 0}

    Map.update(zone_index, key, MapSet.new([account_id]), fn accounts ->
      MapSet.put(accounts, account_id)
    end)
  end

  defp add_to_zone_index(zone_index, _account_id, nil, _instance_id), do: zone_index

  defp remove_from_zone_index(zone_index, account_id, zone_id, instance_id)
       when not is_nil(zone_id) do
    key = {zone_id, instance_id || 0}

    case Map.get(zone_index, key) do
      nil ->
        zone_index

      accounts ->
        new_accounts = MapSet.delete(accounts, account_id)

        if MapSet.size(new_accounts) == 0 do
          Map.delete(zone_index, key)
        else
          Map.put(zone_index, key, new_accounts)
        end
    end
  end

  defp remove_from_zone_index(zone_index, _account_id, nil, _instance_id), do: zone_index
end
