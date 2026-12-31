defmodule BezgelorProtocol.ConnectionLimits do
  @moduledoc """
  Limits on what one peer's connection may cost the server, before and after it logs in.

  Two scopes: `:game` for the realm and world connections (`BezgelorProtocol.Connection`) and
  `:sts` for the login connection (`BezgelorAuth.Sts.Connection`). Each value has a default
  here and can be set in config, which `config/runtime.exs` fills from the environment:

      config :bezgelor_protocol, :connection_limits,
        game: [max_frame_bytes: 131_076],
        sts: [max_heap_bytes: 67_108_864]

  The values and their basis are in docs/design/designed-values.md ("Network and session").
  """

  @defaults %{
    game: [
      # The largest frame the client sends: its default message limit (131,070 bytes, size
      # table entry 0 = 0x1FFFE, client 0x140335ec0) plus the 6-byte header.
      # Connections a realm or world listener accepts in all, and from one address at once.
      max_connections: 4096,
      max_per_ip: 32,
      # Time from connecting to authenticating (the client sends its hello at once), and the
      # longest silence (the client pings, and sends a keep-alive every 60 s at the select
      # screens).
      auth_deadline_ms: 15_000,
      idle_timeout_ms: 180_000,
      # How long a player in the world may do nothing before they are told, and before they are
      # logged out (BezgelorProtocol.Inactivity).
      inactivity_warning_ms: 25 * 60_000,
      inactivity_logout_ms: 30 * 60_000,
      # The longest one send may wait for room in the socket, which fills when the client stops
      # reading. The listener reads it when it starts (BezgelorProtocol.TcpListener). 30 s is
      # what Ranch gives a listener that sets none, so the limit the listeners had before.
      send_timeout_ms: 30_000,
      max_frame_bytes: 131_076,
      # Data held for frames not yet complete; with the frame limit only a frame's own
      # remainder and one read are ever held, far below this.
      max_buffer_bytes: 1024 * 1024,
      # Heap ceiling of one connection process; over it the process is killed. A world
      # connection entering the world passed 150 MB of heap mid-collection in a test.
      max_heap_bytes: 1024 * 1024 * 1024
    ],
    sts: [
      max_connections: 4096,
      max_per_ip: 32,
      # The client sends /Sts/Ping every 30 s from the moment it connects, so three missed
      # pings. There is no login deadline: players stay on the login form for minutes.
      idle_timeout_ms: 90_000,
      max_heap_bytes: 64 * 1024 * 1024,
      # A request's header section and body; the largest body logged from the client is
      # 265 bytes (KeyData), and its header sections are a request line and short headers.
      max_header_bytes: 8 * 1024,
      max_body_bytes: 16 * 1024
    ]
  }

  @type scope :: :game | :sts

  @doc "The limit `key` of `scope`: the configured value, else the default."
  @spec get(scope(), atom()) :: term()
  def get(scope, key) do
    configured =
      Application.get_env(:bezgelor_protocol, :connection_limits, []) |> Keyword.get(scope, [])

    case Keyword.fetch(configured, key) do
      {:ok, value} -> value
      :error -> @defaults |> Map.fetch!(scope) |> Keyword.fetch!(key)
    end
  end

  @doc """
  Count the calling connection process against `listener`'s connections from `ip`: `:ok`, or
  `{:error, :too_many_connections}` when `scope`'s `max_per_ip` are already open. The place is
  given back when the process ends, however it ends (`BezgelorProtocol.ConnectionLimits.Tracker`
  monitors it). Without the tracker (a test that does not start the application) nothing is
  counted.
  """
  @spec acquire(scope(), term(), :inet.ip_address()) :: :ok | {:error, :too_many_connections}
  def acquire(scope, listener, ip) do
    key = {listener, ip}

    case :ets.whereis(__MODULE__.Tracker) do
      :undefined ->
        :ok

      table ->
        if :ets.update_counter(table, key, {2, 1}, {key, 0}) > get(scope, :max_per_ip) do
          __MODULE__.Tracker.release(key)
          {:error, :too_many_connections}
        else
          __MODULE__.Tracker.watch(self(), key)
        end
    end
  end

  @doc "Connections open from `ip` on `listener` (counted by acquire/3)."
  @spec count(term(), :inet.ip_address()) :: non_neg_integer()
  def count(listener, ip) do
    case :ets.whereis(__MODULE__.Tracker) do
      :undefined -> 0
      table -> :ets.lookup_element(table, {listener, ip}, 2, 0)
    end
  end

  @doc """
  Give the calling process the heap ceiling of `scope`: over it the process is killed (and
  the kill is logged), so one connection can never take the node's memory.
  """
  @spec set_heap_ceiling(scope()) :: :ok
  def set_heap_ceiling(scope) do
    words = div(get(scope, :max_heap_bytes), :erlang.system_info(:wordsize))
    Process.flag(:max_heap_size, %{size: words, kill: true, error_logger: true})
    :ok
  end
end

defmodule BezgelorProtocol.ConnectionLimits.Tracker do
  @moduledoc """
  Owns the table of open connections per listener and address
  (`BezgelorProtocol.ConnectionLimits.acquire/3`) and gives a connection's place back when its
  process ends, by monitoring it: a connection killed outright (its heap ceiling) has no
  `terminate/2` to do it.
  """
  use GenServer

  @table __MODULE__

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc false
  def watch(pid, key) do
    GenServer.cast(__MODULE__, {:watch, pid, key})
  end

  @doc false
  def release(key) do
    :ets.update_counter(@table, key, {2, -1, 0, 0}, {key, 0})
    # Only a row back at 0 goes; a connection counted meanwhile keeps it above.
    :ets.delete_object(@table, {key, 0})
    :ok
  end

  @impl true
  def init(_opts) do
    :ets.new(@table, [
      :named_table,
      :public,
      :set,
      write_concurrency: true,
      read_concurrency: true
    ])

    {:ok, %{}}
  end

  @impl true
  def handle_cast({:watch, pid, key}, monitors) do
    # A process already gone is reported at once (:noproc), so its place is given back too.
    {:noreply, Map.put(monitors, Process.monitor(pid), key)}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, monitors) do
    case Map.pop(monitors, ref) do
      {nil, monitors} ->
        {:noreply, monitors}

      {key, monitors} ->
        release(key)
        {:noreply, monitors}
    end
  end
end
