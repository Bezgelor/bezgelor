defmodule BezgelorWorld.Progress.Tracker do
  @moduledoc """
  One online character's progression: its achievements, titles and reputation
  (`BezgelorWorld.Progress.Engine` holds the rules; this is the process around
  them).

  A tracker starts when the player enters the world, lives across zone changes
  and teleports, and stops with the connection (`Progress.stop/2` on logout, or
  its monitor on a drop). A new connection entering the world for the same
  character (the player is back before the server has seen the closed game's
  connection drop) takes the tracker over: the old one's logout then leaves it
  running. It is not linked to the connection or the zone, so a
  crash here loses only the event being handled and neither takes anything
  down; `restart: :temporary` and the next world entry starts a fresh one from
  the database, which has everything up to the previous event (every change is
  written as it happens).

  Events arrive as plain messages (`BezgelorWorld.Progress.publish/2`), so the
  zone never waits for achievements.
  """

  use GenServer, restart: :temporary

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerAchievementList, ServerAchievementUpdate}

  alias BezgelorWorld.Progress.{
    AccountCurrency,
    Achievements,
    Effects,
    Engine,
    Owed,
    PlayerCache,
    Store,
    Titles
  }

  require Logger

  # Timed titles (CharacterTitle lifeTimeSeconds) count down once a minute.
  @title_tick_ms 60_000
  # The reputation a hand-in is owed, when the database did not take it.
  @settle_again_ms 5_000

  # `listed_to`: the connection that has had the achievement list (`list_once/1`).
  defstruct [:engine, :connection, :monitor, :pending, :zone, :guid, :timer, :ticked_at, :listed_to]

  # Client API

  @doc """
  Start the tracker for `character` (a map with `:id, :name, :level, :race,
  :class, :faction_id, :active_path, :world_id, :world_zone_id`) whose client
  is `connection`.
  """
  def start_link(%{character: %{id: id}} = args) do
    GenServer.start_link(__MODULE__, args, name: via(id))
  end

  @doc false
  def via(character_id), do: {:via, Registry, {BezgelorWorld.Progress.Registry, character_id}}

  # Server

  # A tracker starts from what is saved. Without it there is none, and the login is refused.
  @impl true
  def init(%{character: character} = args) do
    Logger.metadata(character_id: character.id, character: character.name)

    case Store.read(character.id) do
      {:ok, loaded} -> start(args, loaded)
      {:error, reason} -> {:stop, reason}
    end
  end

  defp start(%{character: character, connection: connection}, loaded) do
    engine =
      Engine.new(
        character.id,
        character.name,
        Map.take(character, [:level, :race, :class, :faction_id, :active_path, :world_id, :world_zone_id]),
        loaded
      )

    monitor = if is_pid(connection), do: Process.monitor(connection)
    BezgelorWorld.Progress.ReputationCache.put(character.id, engine.reputation)
    PlayerCache.put(character.id, PlayerCache.facts(engine))
    PlayerCache.put_datacubes(character.id, engine.lore.datacubes)

    state =
      schedule(%__MODULE__{
        engine: engine,
        connection: connection,
        monitor: monitor,
        ticked_at: System.monotonic_time(:second)
      })

    Logger.info(
      "[Progress] Tracker started: #{map_size(engine.achievements.rows)} achievements " <>
        "(#{Achievements.points(engine.achievements)} points), #{Titles.owned_count(engine.titles)} titles, " <>
        "#{map_size(engine.reputation)} reputations"
    )

    # What the account collected of its currencies, by any of its characters and before this was counted. First of all:
    # what it completes is in the achievement list then, and the client shows no window for it.
    send(self(), {:account_currency_sync, character[:account_id]})

    # Reputation of a hand-in that nobody was left to add (`handle_info({:progress, {:owed, ...}})`).
    for {ref, entry} <- Map.get(loaded, :owed, []),
        do: send(self(), {:progress, {:owed, ref, Owed.gains(entry)}})

    # Level achievements for a character that was already past the level when
    # this system started counting (idempotent: a completed one stays complete).
    if is_integer(character[:level]), do: send(self(), {:progress, {:level, character.level}})

    # Achievements made of achievements (type 7) for a character that completed the parts
    # before that type was counted (idempotent).
    send(self(), {:progress, {:achievement_sync}})

    {:ok, state}
  end

  @impl true
  def handle_info({:progress, {:item_use_completed, entry}}, state) do
    # The point-item transaction already saved the hidden achievement and
    # the item path sent its update. Only reconcile the tracker's live facts.
    %{rows: rows} = Achievements.new([entry])
    engine = state.engine
    engine = update_in(engine.achievements.rows, &Map.merge(&1, rows))
    cache(state, engine)
    {:noreply, %{state | engine: engine}}
  end

  # The reputation of a quest hand-in, stored with it as owed (`Zone.PlayerQuests`): the amounts and taking the entry off
  # are one write, so it is added once. When it cannot be written it is tried again, and the next login adds it too.
  def handle_info({:progress, {:owed, ref, gains}}, state) do
    state = list_once(state)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {engine, effects} =
      Enum.reduce(gains, {state.engine, []}, fn gain, {engine, effects} ->
        {engine, more} = Engine.handle(engine, gain, now)
        {engine, effects ++ more}
      end)

    {writes, others} = Enum.split_with(effects, &write?/1)

    case Store.impl().settle(engine.character_id, ref, fn -> run(writes, state) end) do
      {:ok, _} ->
        run(others, state)
        cache(state, engine)
        for gain <- gains, do: BezgelorWorld.Guild.Manager.member_event(engine.character_id, gain)
        {:noreply, schedule(%{state | engine: engine})}

      # Written before, by a try whose answer was lost: the amounts are in the store, not here.
      {:error, :settled} ->
        case Store.read(engine.character_id) do
          {:error, :unavailable} ->
            Process.send_after(self(), {:progress, {:owed, ref, gains}}, @settle_again_ms)
            {:noreply, state}

          {:ok, %{reputations: stored}} when map_size(stored) > 0 ->
            engine = %{state.engine | reputation: stored}
            cache(state, engine)
            {:noreply, %{state | engine: engine}}

          _ ->
            {:noreply, state}
        end

      {:error, reason} ->
        Logger.error("[Progress] Reputation of a hand-in not stored, still owed: #{inspect(reason, limit: 8)}")
        Process.send_after(self(), {:progress, {:owed, ref, gains}}, @settle_again_ms)
        {:noreply, state}
    end
  end

  def handle_info({:progress, event}, state) do
    state = list_once(state)
    started = System.monotonic_time()

    try do
      {engine, effects} = Engine.handle(state.engine, event, DateTime.utc_now() |> DateTime.truncate(:second))
      run(effects, state)
      cache(state, engine)
      # What a member does advances the guild's achievements too.
      BezgelorWorld.Guild.Manager.member_event(state.engine.character_id, event)

      :telemetry.execute(
        [:bezgelor, :progress, :event],
        %{duration: System.monotonic_time() - started, effects: length(effects)},
        %{kind: kind(event)}
      )

      {:noreply, schedule(%{state | engine: engine})}
    rescue
      # A bad event (or data row) must not end the player's progression: the
      # state stays as it was and the next event is handled normally.
      error ->
        Logger.error("[Progress] Event #{inspect(event)} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
        :telemetry.execute([:bezgelor, :progress, :error], %{count: 1}, %{kind: kind(event)})
        {:noreply, state}
    end
  end

  def handle_info({:account_currency_sync, account_id}, state) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {engine, effects} =
      Enum.reduce(AccountCurrency.sync(account_id), {state.engine, []}, fn event,
                                                                           {engine, effects} ->
        {engine, more} = Engine.handle(engine, event, now)
        {engine, effects ++ more}
      end)

    # (a client that has no list yet reads the updates from it: `list_once/1`)
    listed? = state.connection != nil and state.connection == state.listed_to

    effects
    |> Enum.reject(&(match?({:send, %ServerAchievementUpdate{}}, &1) and not listed?))
    |> run(state)

    cache(state, engine)
    {:noreply, %{state | engine: engine}}
  rescue
    # As with any event: a bad row must not end the player's progression. The next login counts again.
    error ->
      Logger.error("[Progress] Account currencies of the login failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      {:noreply, state}
  end

  def handle_info(:title_tick, state) do
    now = System.monotonic_time(:second)
    {engine, effects} = Engine.tick(state.engine, now - state.ticked_at, DateTime.utc_now())
    run(effects, state)
    cache(state, engine)
    {:noreply, schedule(%{state | engine: engine, ticked_at: now, timer: nil})}
  end

  # Keep the reserved successor's monitor even if the incumbent disappears
  # while the destination is loading. Losing both ends still stops the tracker.
  def handle_info({:DOWN, ref, :process, _, _}, %{pending: {_, _, ref}} = state),
    do: release(state)

  def handle_info({:DOWN, ref, :process, _, _}, %{monitor: ref, pending: {_, _, _}} = state),
    do: {:noreply, %{state | connection: nil, monitor: nil}}

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{monitor: ref} = state) do
    Logger.debug("[Progress] Connection gone; tracker stopping")
    {:stop, :normal, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  # Leave the Registry before the process ends, so a new tracker for the same
  # character (a relog) never finds this one.
  @impl true
  def terminate(_reason, state) do
    Registry.unregister(BezgelorWorld.Progress.Registry, state.engine.character_id)
    BezgelorWorld.Progress.ReputationCache.delete(state.engine.character_id)
    PlayerCache.delete(state.engine.character_id)
    :ok
  end

  @impl true
  def handle_cast({:attach_zone, zone, guid}, state), do: {:noreply, %{state | zone: zone, guid: guid}}
  def handle_cast(:detach_zone, state), do: {:noreply, %{state | zone: nil, guid: nil}}

  # A transfer or a direct start already owns its connection.
  def handle_cast({:connection, connection}, %{connection: connection} = state),
    do: {:noreply, state}

  def handle_cast({:connection, connection}, state) do
    if state.monitor, do: Process.demonitor(state.monitor, [:flush])
    monitor = if is_pid(connection), do: Process.monitor(connection)
    Logger.info("[Progress] Tracker follows a new connection")
    {:noreply, %{state | connection: connection, monitor: monitor}}
  end

  def handle_cast({:admit, connection, gate}, %{pending: {gate, connection, monitor}} = state) do
    if state.monitor, do: Process.demonitor(state.monitor, [:flush])
    state = %{state | connection: connection, monitor: monitor, pending: nil}
    send(connection, {:following, self(), gate})
    {:noreply, state}
  end

  # A newly started tracker already monitors the entering connection.
  def handle_cast({:admit, connection, gate}, %{connection: connection} = state) do
    send(connection, {:following, self(), gate})
    {:noreply, state}
  end

  def handle_cast({:admit, _, _}, state), do: {:noreply, state}

  def handle_cast({:release, gate}, %{pending: {gate, _, _}} = state), do: release(state)
  def handle_cast({:release, _}, state), do: {:noreply, state}

  # Every world entry asks for this; the achievement list goes out on the first one only.
  def handle_cast(:send_initial, state) do
    state = list_once(state)
    if is_pid(state.connection), do: send_lore(state.connection, state.engine.lore)
    {:noreply, state}
  end

  @impl true
  def handle_call({:command, command}, _from, state) do
    state = list_once(state)

    {engine, result, effects} = Engine.command(state.engine, command, DateTime.utc_now() |> DateTime.truncate(:second))
    run(effects, state)
    cache(state, engine)
    {:reply, result, schedule(%{state | engine: engine})}
  end

  # An event whose sender waits until it is counted (`Progress.count/2`).
  def handle_call({:count, event}, _from, state) do
    {:noreply, state} = handle_info({:progress, event}, state)
    {:reply, :ok, state}
  end

  def handle_call(:state, _from, state), do: {:reply, state.engine, state}

  def handle_call({:reserve, connection, gate}, _from, state) do
    # A late request can only add a monitor. It never takes over the tracker.
    clear_pending(state)
    {:reply, :ok, %{state | pending: {gate, connection, Process.monitor(connection)}}}
  end

  def handle_call(:ready, _from, state), do: {:reply, :ok, state}

  # `connection` left the world: stop, unless a newer connection has taken over.
  def handle_call({:stop_for, connection}, _from, %{connection: connection} = state),
    do: {:stop, :normal, :stopping, state}

  def handle_call({:stop_for, _connection}, _from, state), do: {:reply, :kept, state}

  defp clear_pending(%{pending: nil}), do: :ok
  defp clear_pending(%{pending: {_, _, ref}}), do: Process.demonitor(ref, [:flush])

  defp release(state) do
    clear_pending(state)
    state = %{state | pending: nil}
    if state.monitor, do: {:noreply, state}, else: {:stop, :normal, state}
  end

  # The achievement list, once per client connection and ahead of any update. The client adds the
  # points of every completed row it is sent, in the list and in updates alike, to a total it
  # resets only with a new connection, and lists the row under Recent Updates again: a list per
  # world entry, or one that repeats an update, inflates the points until a relog (#2211).
  defp list_once(%{connection: connection, listed_to: connection} = state), do: state

  defp list_once(%{connection: connection} = state) when is_pid(connection) do
    send_to(connection, %ServerAchievementList{
      achievements: Achievements.client_entries(state.engine.achievements)
    })

    %{state | listed_to: connection}
  end

  defp list_once(state), do: state

  # A zone/connection is told through effects; the tracker only supplies its identity.
  # The zones read the amounts from Progress.ReputationCache (faction checks) and the
  # achievements, titles and tradeskill tiers from Progress.PlayerCache (player units).
  # Publish the new collection before asking the zone to swap the player's datacube models.
  defp cache(%{engine: old} = state, engine) do
    if old.reputation != engine.reputation, do: BezgelorWorld.Progress.ReputationCache.put(engine.character_id, engine.reputation)
    PlayerCache.put(engine.character_id, PlayerCache.facts(engine))

    if old.lore.datacubes != engine.lore.datacubes do
      PlayerCache.put_datacubes(engine.character_id, engine.lore.datacubes)
      if state.zone, do: BezgelorWorld.Zone.Instance.datacubes_changed(state.zone, state.guid)
    end
  end

  defp run(effects, state) do
    engine = state.engine

    Effects.run(effects, %{
      character_id: engine.character_id,
      name: engine.name,
      connection: state.connection,
      zone: state.zone,
      guid: state.guid
    })
  end

  defp write?(effect), do: effect |> elem(0) |> Atom.to_string() |> String.starts_with?("save_")

  # (Re)arm the title countdown while a timed title is owned.
  defp schedule(%{timer: nil} = state) do
    if Titles.timed?(state.engine.titles),
      do: %{state | timer: Process.send_after(self(), :title_tick, @title_tick_ms)},
      else: state
  end

  defp schedule(state), do: state

  # What the client holds of lore and exploration at login (NexusForever
  # DatacubeManager.SendInitialPackets, ZoneMapManager.SendInitialPackets): the
  # datacube sets, the archive's articles and the revealed zone maps.
  defp send_lore(connection, lore) do
    send_to(connection, BezgelorWorld.Lore.Datacubes.list_packet(lore.datacubes))
    Enum.each(BezgelorWorld.Lore.Archive.list_packets(lore.archive), &send_to(connection, &1))
    Enum.each(BezgelorWorld.Lore.ZoneMap.packets(lore.zone_map), &send_to(connection, &1))
  end

  defp kind(event) when is_tuple(event), do: elem(event, 0)
  defp kind(event), do: event

  defp send_to(pid, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(pid, module.opcode(), PacketWriter.to_binary(writer))
  end
end
