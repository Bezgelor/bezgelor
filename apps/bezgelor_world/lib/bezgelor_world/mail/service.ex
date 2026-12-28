defmodule BezgelorWorld.Mail.Service do
  @moduledoc """
  The realm-wide part of mail: one process (supervised by `BezgelorWorld.Application`,
  like `Group.Manager`) because mail crosses characters and zones.

    * **Pushing mail to online players.** A mail arriving for an online
      character is sent to its connection as `ServerMailAvailable`; mail that
      disappeared (expired, deleted by an admin) as `ServerMailUnavailable`.
      The service remembers which mails each connection has been sent
      (`known`), so a mail is never sent twice to a client: it names an
      attachment by its position in the list it received, so it must never
      receive the same mail again after part of it was taken (see
      `docs/research/2026-10-11-mail.md`).
    * **Login.** `login/2` (from world entry) sends the whole inbox to a fresh
      connection, renumbering attachments first. A teleport re-enters the world
      on the same connection and sends nothing.
    * **Timed deliveries.** Every 15 seconds mail whose delivery time has
      arrived is pushed to its recipient if online (offline recipients get it
      at login).
    * **Expiry.** Every five minutes `BezgelorWorld.Mail.Expiry.sweep/1` runs
      in a task, so a slow sweep never delays logins.
    * **Rate limit.** `allow_send?/1`: `Rules.send_limit/0` sends per window
      per character (state here, so a relog doesn't reset it).

  A crash loses only `known` and the rate limit history: the next push of a
  specific mail still reaches the client, and logins are not repeated for live
  connections.
  """

  use GenServer

  import Bitwise, only: [&&&: 2]

  alias BezgelorDb.Mail, as: Db
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerMailAvailable, ServerMailUnavailable}
  alias BezgelorWorld.Mail.{Expiry, Rules}
  alias BezgelorWorld.WorldManager

  require Logger

  @tick_ms 15_000
  @sweep_every 20

  ## Client API

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  A character entered the world on connection `pid`. The first time for a
  connection: send the whole inbox. Later (a teleport's re-entry): the whole
  inbox again without the new-mail chime, as NexusForever's
  `MailManager.SendInitialPackets` on every map add (ServerChangeWorld resets
  the client's player data).
  """
  @spec login(integer(), pid()) :: :ok
  def login(character_id, pid) do
    GenServer.call(__MODULE__, {:login, character_id, pid}, 10_000)
  catch
    :exit, reason ->
      Logger.warning("[Mail] login push for #{character_id} failed: #{inspect(reason)}")
      :ok
  end

  @doc "Tell an online recipient about these mails (ids of mail that has arrived)."
  @spec push(integer(), [integer()]) :: :ok
  def push(character_id, mail_ids), do: cast({:push, character_id, mail_ids})

  @doc "Tell an online character these mails are gone."
  @spec unavailable(integer(), [integer()]) :: :ok
  def unavailable(character_id, mail_ids), do: cast({:unavailable, character_id, mail_ids})

  @doc "The player opened a mailbox: send any inbox mail the connection hasn't had."
  @spec mailbox_opened(integer()) :: :ok
  def mailbox_opened(character_id), do: cast({:sync, character_id})

  @doc "May this character send another mail now? Counts the send when it may."
  @spec allow_send?(integer()) :: boolean()
  def allow_send?(character_id) do
    GenServer.call(__MODULE__, {:allow_send, character_id})
  catch
    :exit, _ -> true
  end

  @doc "Run the delivery pass and the expiry sweep now (tests, diagnostics); `now` defaults to the clock."
  @spec tick(DateTime.t()) :: :ok
  def tick(now \\ DateTime.utc_now()), do: GenServer.call(__MODULE__, {:tick, now}, 30_000)

  @doc "The mail ids sent to a character's connection (tests)."
  @spec known(integer()) :: MapSet.t() | nil
  def known(character_id), do: GenServer.call(__MODULE__, {:known, character_id})

  @doc "Wait until every earlier cast has been handled (tests)."
  def sync, do: GenServer.call(__MODULE__, :sync)

  defp cast(msg) do
    GenServer.cast(__MODULE__, msg)
  catch
    :exit, _ -> :ok
  end

  ## Server

  @impl true
  def init(_opts) do
    Logger.metadata(service: :mail)
    Process.send_after(self(), :tick, @tick_ms)
    {:ok, %{known: %{}, sends: %{}, last_tick: DateTime.utc_now(), ticks: 0, sweeping: false}}
  end

  @impl true
  def handle_call({:login, cid, pid}, _from, state) do
    case state.known[cid] do
      %{pid: ^pid, synced: true} = entry ->
        state = put_in(state.known[cid], %{entry | ids: MapSet.new()})
        {:reply, :ok, send_inbox(state, cid, pid, :reentry)}

      _entry ->
        state = entry_for(state, cid, pid)
        {:reply, :ok, send_inbox(state, cid, pid, :login)}
    end
  rescue
    error ->
      Logger.error(
        "[Mail] login push failed: " <> Exception.format(:error, error, __STACKTRACE__)
      )

      {:reply, :ok, state}
  end

  def handle_call({:allow_send, cid}, _from, state) do
    now = System.monotonic_time(:millisecond)
    history = Map.get(state.sends, cid, [])
    {allowed?, history} = Rules.rate_limit(history, now, Rules.send_limit())
    {:reply, allowed?, %{state | sends: Map.put(state.sends, cid, history)}}
  end

  # An explicit pass (tests, diagnostics) leaves the periodic tick's window alone.
  def handle_call({:tick, now}, _from, state) do
    after_delivery = deliver_due(state, now)
    state = %{after_delivery | last_tick: state.last_tick}
    Expiry.sweep(now) |> apply_effects(state) |> then(&{:reply, :ok, &1})
  end

  def handle_call({:known, cid}, _from, state),
    do: {:reply, state.known[cid] && state.known[cid].ids, state}

  def handle_call(:sync, _from, state), do: {:reply, :ok, state}

  @impl true
  def handle_cast({:push, cid, ids}, state), do: {:noreply, push_mails(state, cid, ids)}

  def handle_cast({:unavailable, cid, ids}, state),
    do: {:noreply, send_unavailable(state, cid, ids)}

  def handle_cast({:sync, cid}, state) do
    case {state.known[cid], session_pid(cid)} do
      {%{pid: pid, synced: true}, pid} -> {:noreply, send_inbox(state, cid, pid, :sync)}
      _ -> {:noreply, state}
    end
  end

  @impl true
  def handle_info(:tick, state) do
    Process.send_after(self(), :tick, @tick_ms)
    now = DateTime.utc_now()
    state = deliver_due(state, now)
    ticks = state.ticks + 1
    state = %{state | ticks: ticks, last_tick: now}
    {:noreply, maybe_sweep(state, ticks, now)}
  end

  def handle_info({:swept, effects}, state) do
    {:noreply, apply_effects(effects, %{state | sweeping: false})}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    known = Map.reject(state.known, fn {_cid, e} -> e.ref == ref end)
    {:noreply, %{state | known: known}}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  ## Pushing

  # Keep the entry for this connection (a new connection replaces the old one).
  defp entry_for(state, cid, pid) do
    case state.known[cid] do
      %{pid: ^pid} ->
        state

      old ->
        if old, do: Process.demonitor(old.ref, [:flush])
        ref = Process.monitor(pid)
        put_in(state.known[cid], %{pid: pid, ref: ref, ids: MapSet.new(), synced: false})
    end
  end

  # The inbox mails this connection hasn't been sent. Login renumbers
  # attachments first (a fresh client has no numbering to keep).
  defp send_inbox(state, cid, pid, why) do
    if why == :login, do: Db.compact_attachment_indexes(cid)
    now = DateTime.utc_now()
    entry = state.known[cid]
    mails = Enum.reject(Db.list_inbox(cid, now), &MapSet.member?(entry.ids, &1.id))

    if why in [:login, :reentry] or mails != [] do
      unread? = Enum.any?(mails, &((&1.flags &&& Rules.flag_read()) == 0))
      parts = transmit_mails(pid, mails, unread? and why not in [:sync, :reentry], now)

      Logger.info(
        "[Mail] sent #{length(mails)} mail(s) in #{length(parts)} message(s) to character #{cid} (#{why})"
      )
    end

    ids = Enum.reduce(mails, entry.ids, &MapSet.put(&2, &1.id))
    put_in(state.known[cid], %{entry | ids: ids, synced: entry.synced or why == :login})
  end

  # Specific mails that have arrived.
  defp push_mails(state, cid, ids, now \\ nil) do
    case online_pid(state, cid) do
      nil ->
        state

      pid ->
        state = entry_for(state, cid, pid)
        entry = state.known[cid]
        now = now || DateTime.utc_now()
        fresh = Enum.reject(ids, &MapSet.member?(entry.ids, &1))
        mails = Db.list_by_ids(cid, fresh, now)

        if mails == [] do
          state
        else
          transmit_mails(pid, mails, true, now)

          Logger.debug(
            "[Mail] pushed mail #{inspect(Enum.map(mails, & &1.id))} to character #{cid}"
          )

          :telemetry.execute([:bezgelor, :mail, :pushed], %{count: length(mails)}, %{
            character_id: cid
          })

          ids = Enum.reduce(mails, entry.ids, &MapSet.put(&2, &1.id))
          put_in(state.known[cid].ids, ids)
        end
    end
  end

  defp send_unavailable(state, cid, ids) do
    case online_pid(state, cid) do
      nil ->
        state

      pid ->
        Enum.each(ids, &transmit(pid, %ServerMailUnavailable{mail_id: &1}))

        case state.known[cid] do
          nil ->
            state

          entry ->
            put_in(state.known[cid].ids, Enum.reduce(ids, entry.ids, &MapSet.delete(&2, &1)))
        end
    end
  end

  # Who is playing the character now: the WorldManager session (unregistered when
  # the player goes back to character select or disconnects), never the pid a
  # push once went to, which may have moved on to another character.
  defp online_pid(_state, cid), do: session_pid(cid)

  defp session_pid(cid) do
    case WorldManager.get_session_by_character(cid) do
      %{connection_pid: pid} when is_pid(pid) -> pid
      _ -> nil
    end
  end

  defp wire(mails, now), do: Enum.map(mails, &Rules.to_wire(&1, now))

  # The whole list in order, in packets the client accepts (see
  # `ServerMailAvailable.split/2`); the new-mail chime goes on the first part only.
  defp transmit_mails(pid, mails, new_mail?, now) do
    parts = mails |> wire(now) |> ServerMailAvailable.split(new_mail?)
    Enum.each(parts, &transmit(pid, &1))
    parts
  end

  defp transmit(pid, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(pid, module.opcode(), PacketWriter.to_binary(writer))
  end

  ## Housekeeping

  defp deliver_due(state, now) do
    state.last_tick
    |> Db.due_deliveries(now)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.reduce(state, fn {cid, ids}, state -> push_mails(state, cid, ids, now) end)
    |> Map.put(:last_tick, now)
  rescue
    error ->
      Logger.error(
        "[Mail] delivery pass failed: " <> Exception.format(:error, error, __STACKTRACE__)
      )

      state
  end

  defp maybe_sweep(%{sweeping: false} = state, ticks, now) when rem(ticks, @sweep_every) == 0 do
    parent = self()

    Task.start(fn ->
      effects =
        try do
          Expiry.sweep(now)
        rescue
          error ->
            Logger.error(
              "[Mail] expiry sweep failed: " <> Exception.format(:error, error, __STACKTRACE__)
            )

            []
        end

      send(parent, {:swept, effects})
    end)

    %{state | sweeping: true}
  end

  defp maybe_sweep(state, _ticks, _now), do: state

  # Effects of an expiry sweep: {:unavailable, cid, [ids]} / {:push, cid, [ids]}.
  defp apply_effects(effects, state) do
    Enum.reduce(effects, state, fn
      {:unavailable, cid, ids}, state -> send_unavailable(state, cid, ids)
      {:push, cid, ids}, state -> push_mails(state, cid, ids)
    end)
  end
end
