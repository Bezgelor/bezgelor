defmodule Bezgelor.Runs.Readers do
  @moduledoc """
  Who reads the feed right now. At most 4 at a time (`enter/0`); each is told when the outbox has
  written something (`news/1`), so nobody has to ask the database again and again.

  One of them at a time gets a **full answer** (`turn/0`), with a pause after it. A client that was away asks for one
  after the other, each a megabyte to read and to pack, and the zones need those processors.

  A reader whose client hangs up is killed by the web server without a word. It is watched, so its
  place is free again.
  """

  use GenServer

  @table __MODULE__
  # Designed (docs/design/designed-values.md, "The feed of runs").
  @most 4
  @pause_ms 500

  def start_link(_opts), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "Take a place. The caller gets `{:runs_news, seq}` messages until `leave/0`."
  @spec enter() :: :ok | :full
  def enter, do: GenServer.call(__MODULE__, :enter)

  @doc "Wait until it is this reader's turn to get a full answer. It is until `leave/0`, and a pause longer."
  @spec turn() :: :ok
  def turn, do: GenServer.call(__MODULE__, :turn, 20_000)

  @spec leave() :: :ok
  def leave, do: GenServer.cast(__MODULE__, {:leave, self()})

  @doc "The outbox has written up to this number."
  @spec news(non_neg_integer()) :: :ok
  def news(seq) do
    :ets.insert(@table, {:latest, seq})
    GenServer.cast(__MODULE__, {:news, seq})
  end

  @doc "The number of the newest line, or nil while the outbox has no database."
  @spec latest() :: non_neg_integer() | nil
  def latest, do: get(:latest)

  @doc "When somebody last took a place."
  @spec last_read() :: DateTime.t() | nil
  def last_read, do: get(:last_read)

  @doc "The latest that was said about each player's name (`names/0` is for whoever reads)."
  @spec orders() :: %{String.t() => map()}
  def orders, do: elem(names(), 0)

  @doc "The same with a pattern that finds any of these players in a line (`Bezgelor.Runs.Feed`), or nil without any."
  @spec names() :: {%{String.t() => map()}, :binary.cp() | nil}
  def names, do: get(:orders) || {%{}, nil}

  @spec put_orders(%{String.t() => map()}) :: true
  def put_orders(orders) do
    pattern = if orders != %{}, do: :binary.compile_pattern(Map.keys(orders))
    :ets.insert(@table, {:orders, {orders, pattern}})
  end

  @doc "Whether the outbox can write, and since when it can or cannot."
  @spec put_state(:up | :down) :: true
  def put_state(state) do
    if match?({^state, _}, get(:state)),
      do: true,
      else: :ets.insert(@table, {:state, {state, DateTime.utc_now()}})
  end

  @doc "`{:up | :down, since}`, or nil without the feed's processes."
  @spec state() :: {:up | :down, DateTime.t()} | nil
  def state, do: get(:state)

  @doc "How many batches the table has and their bytes, counted along since the feed started (`Bezgelor.Runs.Lines.size/0`), or nil."
  @spec size() :: Bezgelor.Runs.Lines.size() | nil
  def size do
    case :ets.lookup(@table, :size) do
      [{_, lines, bytes}] -> %{lines: lines, bytes: bytes}
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @spec put_size(Bezgelor.Runs.Lines.size()) :: true
  def put_size(%{lines: lines, bytes: bytes}), do: :ets.insert(@table, {:size, lines, bytes})

  @doc "So many more, or fewer."
  @spec add_size(integer(), integer()) :: :ok
  def add_size(lines, bytes) do
    :ets.update_counter(@table, :size, [{2, lines}, {3, bytes}], {:size, 0, 0})
    :ok
  end

  @doc "The number up to which old batches were deleted, 0 at first."
  @spec tidied() :: non_neg_integer()
  def tidied, do: get(:tidied) || 0

  @spec put_tidied(non_neg_integer()) :: true
  def put_tidied(seq), do: :ets.insert(@table, {:tidied, seq})

  defp get(key) do
    case :ets.lookup(@table, key) do
      [{_, value}] -> value
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  # `readers`: %{pid => monitor}. `turn`: who has it, `:pause`, or nil. `queue`: who waits for it, oldest first.
  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :public, read_concurrency: true])
    {:ok, %{readers: %{}, turn: nil, queue: []}}
  end

  @impl true
  def handle_call(:enter, _from, %{readers: readers} = state) when map_size(readers) >= @most,
    do: {:reply, :full, state}

  def handle_call(:enter, {pid, _}, state) do
    :ets.insert(@table, {:last_read, DateTime.utc_now()})
    readers = Map.put_new_lazy(state.readers, pid, fn -> Process.monitor(pid) end)
    {:reply, :ok, %{state | readers: readers}}
  end

  def handle_call(:turn, from, state),
    do: {:noreply, next(%{state | queue: state.queue ++ [from]})}

  @impl true
  def handle_cast({:news, seq}, state) do
    for {pid, _} <- state.readers, do: send(pid, {:runs_news, seq})
    {:noreply, state}
  end

  def handle_cast({:leave, pid}, state) do
    if monitor = state.readers[pid], do: Process.demonitor(monitor, [:flush])
    {:noreply, gone(state, pid)}
  end

  @impl true
  def handle_info({:DOWN, _, :process, pid, _}, state), do: {:noreply, gone(state, pid)}
  def handle_info(:next, state), do: {:noreply, next(%{state | turn: nil})}
  def handle_info(_message, state), do: {:noreply, state}

  defp gone(state, pid) do
    queue = Enum.reject(state.queue, fn {waits, _} -> waits == pid end)
    state = %{state | readers: Map.delete(state.readers, pid), queue: queue}

    if state.turn == pid do
      Process.send_after(self(), :next, @pause_ms)
      %{state | turn: :pause}
    else
      state
    end
  end

  defp next(%{turn: nil, queue: [{pid, _} = from | queue]} = state) do
    GenServer.reply(from, :ok)
    %{state | turn: pid, queue: queue}
  end

  defp next(state), do: state
end
