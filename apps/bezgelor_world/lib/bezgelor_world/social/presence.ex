defmodule BezgelorWorld.Social.Presence do
  @moduledoc """
  Who is online, realm-wide (NexusForever keeps this in each server's copy of
  the character, fed by PlayerLoggedIn / PlayerLoggedOut / PlayerStatUpdated /
  PlayerWorldZoneUpdated messages).

  The zone instance reports a player when it enters (`online/1`, also on every
  teleport: a second call from the same connection is a move, not a login),
  the zone-change handler reports the WorldZone (`zone_changed/2`), the zone
  reports level-ups (`level_changed/2`), and the connection reports logout
  (`offline/2`). The connection is monitored, so a dropped connection is a
  logout too.

  The records are mirrored into ETS (`Social.Tables`); every read
  (`get/1`, `get_by_name/1`, `connection/1`, `all/0`...) goes there without
  calling this process. After each change the process tells `Social.Friends`
  and `Social.Chat` what happened (`{:login | :logout | :moved | :level, ...}`)
  so friends get their notifications and channels their members.

  A record: `character_id, account_id, name, faction, race, class, sex, path,
  level, world_id, instance_id, world_zone_id, guid, connection, presence`
  (0 available, 1 away, 2 busy, 3 invisible), `away_message, busy_message,
  ignore_strangers, block_friend_requests, gm, guild_name, logged_in_at`.
  """

  use GenServer

  alias BezgelorWorld.Social.Tables

  require Logger

  @accounts Tables.table(:presence_accounts)

  @type record :: %{required(atom()) => term()}

  ## Reads (ETS)

  @doc "A character's record, or nil when it isn't online."
  @spec get(non_neg_integer()) :: record() | nil
  def get(character_id) do
    case :ets.lookup(Tables.table(:presence), character_id) do
      [{_, record}] -> record
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "An online character by name (case-insensitive)."
  @spec get_by_name(String.t()) :: record() | nil
  def get_by_name(name) when is_binary(name) do
    name = name |> String.trim() |> BezgelorDb.BotNames.bare()

    case :ets.lookup(Tables.table(:presence_names), String.downcase(name)) do
      [{_, character_id}] -> get(character_id)
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "Is the character online?"
  @spec online?(non_neg_integer()) :: boolean()
  def online?(character_id), do: get(character_id) != nil

  @doc "A character's connection process, or nil."
  @spec connection(non_neg_integer()) :: pid() | nil
  def connection(character_id) do
    case get(character_id) do
      %{connection: pid} when is_pid(pid) -> pid
      _ -> nil
    end
  end

  @doc "Every online character's record."
  @spec all() :: [record()]
  def all do
    Enum.map(:ets.tab2list(Tables.table(:presence)), fn {_, record} -> record end)
  rescue
    ArgumentError -> []
  end

  @doc "How many characters are online."
  @spec count() :: non_neg_integer()
  def count do
    case :ets.info(Tables.table(:presence), :size) do
      :undefined -> 0
      size -> size
    end
  end

  @doc "The online characters of an account."
  @spec by_account(non_neg_integer()) :: [record()]
  def by_account(account_id) do
    case :ets.whereis(@accounts) do
      # A running application may have loaded the new code before the next start creates the index.
      :undefined ->
        Enum.filter(all(), &(&1.account_id == account_id))

      table ->
        # Check ownership again. A logout or a change of account can race the two reads.
        for {_, cid} <- :ets.lookup(table, account_id),
            %{account_id: ^account_id} = record <- [get(cid)],
            do: record
    end
  end

  ## Writes (casts)

  @doc """
  A player entered a zone instance. `info` has `character_id, account_id, name,
  faction, race, class, sex, path, level, world_id, instance_id,
  world_zone_id, guid, connection` (and optionally `gm`, `guild_name`).
  """
  @spec online(map()) :: :ok
  def online(info), do: cast({:online, info})

  @doc "A player left the world. With `connection`, only if that connection still owns the record."
  @spec offline(non_neg_integer(), pid() | nil) :: :ok
  def offline(character_id, connection \\ nil), do: cast({:offline, character_id, connection})

  @doc "The player crossed into WorldZone `world_zone_id`."
  @spec zone_changed(non_neg_integer(), non_neg_integer()) :: :ok
  def zone_changed(character_id, world_zone_id),
    do: cast({:zone_changed, character_id, world_zone_id})

  @doc "The player reached `level`."
  @spec level_changed(non_neg_integer(), non_neg_integer()) :: :ok
  def level_changed(character_id, level), do: cast({:level_changed, character_id, level})

  @doc "Change fields of a record (presence, messages, settings)."
  @spec update(non_neg_integer(), keyword() | map()) :: :ok
  def update(character_id, changes), do: cast({:update, character_id, Map.new(changes)})

  @doc "Wait until every earlier cast has been handled (tests)."
  def sync, do: GenServer.call(__MODULE__, :sync)

  defp cast(msg) do
    GenServer.cast(__MODULE__, msg)
  catch
    :exit, _ -> :ok
  end

  ## Server

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    Logger.metadata(service: :presence)
    # After a restart the tables still hold the records: watch their connections again.
    monitors =
      Enum.reduce(all(), %{}, fn %{connection: pid, character_id: cid}, acc ->
        if is_pid(pid) and Process.alive?(pid),
          do: Map.put(acc, cid, {pid, Process.monitor(pid)}),
          else: acc
      end)

    {:ok, %{monitors: monitors}}
  end

  @impl true
  def handle_call(:sync, _from, state), do: {:reply, :ok, state}

  @impl true
  def handle_cast({:online, info}, state) do
    cid = info.character_id
    old = get(cid)

    record =
      info
      |> Map.take([
        :character_id,
        :account_id,
        :name,
        :faction,
        :race,
        :class,
        :sex,
        :path,
        :level,
        :world_id,
        :instance_id,
        :world_zone_id,
        :guid,
        :connection
      ])
      |> Map.merge(%{
        gm: Map.get(info, :gm, false),
        guild_name: Map.get(info, :guild_name, ""),
        presence: 0,
        away_message: nil,
        busy_message: nil,
        ignore_strangers: false,
        block_friend_requests: false,
        logged_in_at: DateTime.utc_now()
      })

    {event, record} =
      case old do
        %{connection: same} = old when same == record.connection ->
          # Same session (a teleport or zone change): keep what it set since login.
          {:moved, Map.merge(record, Map.take(old, keep_on_move()))}

        _ ->
          {:login, record}
      end

    put(record, old)
    state = monitor(state, cid, record.connection)

    if event == :login do
      # (World entry and logout are the event stream's session events.)
      Logger.info("[Social] #{record.name} (#{cid}) online in zone #{record.world_zone_id}")
    end

    dispatch(event, record, old)
    {:noreply, state}
  end

  def handle_cast({:offline, cid, connection}, state) do
    case get(cid) do
      %{connection: pid} = record when connection == nil or pid == connection ->
        remove(record)
        state = demonitor(state, cid, pid)
        Logger.info("[Social] #{record.name} (#{cid}) offline")
        dispatch(:logout, record, record)
        {:noreply, state}

      _ ->
        {:noreply, state}
    end
  end

  def handle_cast({:zone_changed, cid, world_zone_id}, state) do
    with %{world_zone_id: previous} = record when previous != world_zone_id <- get(cid) do
      new = %{record | world_zone_id: world_zone_id}
      put(new, record)
      dispatch(:zone, new, record)
    end

    {:noreply, state}
  end

  def handle_cast({:level_changed, cid, level}, state) do
    with %{level: previous} = record when previous != level <- get(cid) do
      new = %{record | level: level}
      put(new, record)
      dispatch(:level, new, record)
    end

    {:noreply, state}
  end

  def handle_cast({:update, cid, changes}, state) do
    with %{} = record <- get(cid) do
      new = Map.merge(record, Map.take(changes, Map.keys(record)))
      put(new, record)
      if new.presence != record.presence, do: dispatch(:presence, new, record)
    end

    {:noreply, state}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, pid, _reason}, state) do
    case Enum.find(state.monitors, fn {_cid, {p, r}} -> p == pid and r == ref end) do
      {cid, _} ->
        state = %{state | monitors: Map.delete(state.monitors, cid)}
        handle_cast({:offline, cid, pid}, state)

      nil ->
        {:noreply, state}
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

  # Settings a player keeps when its record is rebuilt by a move.
  defp keep_on_move,
    do: [
      :presence,
      :away_message,
      :busy_message,
      :ignore_strangers,
      :block_friend_requests,
      :gm,
      :guild_name,
      :logged_in_at
    ]

  defp put(%{character_id: cid, name: name, account_id: account} = record, old) do
    # Publish the new link first and retire the old one last. A reader always checks
    # the authoritative record, including if the writer stops between these writes.
    changed = not match?(%{account_id: ^account}, old) and :ets.whereis(@accounts) != :undefined
    if changed, do: :ets.insert(@accounts, {account, cid})
    :ets.insert(Tables.table(:presence), {cid, record})
    if changed and old != nil, do: :ets.delete_object(@accounts, {old.account_id, cid})
    :ets.insert(Tables.table(:presence_names), {String.downcase(name), cid})
  end

  defp remove(%{character_id: cid, name: name, account_id: account}) do
    :ets.delete(Tables.table(:presence), cid)
    if :ets.whereis(@accounts) != :undefined, do: :ets.delete_object(@accounts, {account, cid})
    :ets.delete(Tables.table(:presence_names), String.downcase(name))
  end

  defp monitor(state, cid, pid) when is_pid(pid) do
    case state.monitors[cid] do
      {^pid, _ref} ->
        state

      previous ->
        if previous, do: Process.demonitor(elem(previous, 1), [:flush])
        %{state | monitors: Map.put(state.monitors, cid, {pid, Process.monitor(pid)})}
    end
  end

  defp monitor(state, _cid, _pid), do: state

  defp demonitor(state, cid, pid) do
    case state.monitors[cid] do
      {^pid, ref} ->
        Process.demonitor(ref, [:flush])
        %{state | monitors: Map.delete(state.monitors, cid)}

      _ ->
        state
    end
  end

  defp dispatch(event, record, old) do
    GenServer.cast(BezgelorWorld.Social.Friends, {:presence, event, record, old})
    GenServer.cast(BezgelorWorld.Social.Chat, {:presence, event, record, old})
  end
end
