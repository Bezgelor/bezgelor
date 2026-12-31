defmodule Bezgelor.Runs.Directory do
  @moduledoc """
  Which process a run's notes go to.

  A zone looks its run up in a table (`find/1`) and sends (`send_notes/5`); both cost it a fraction
  of a microsecond and neither can wait. When there is no process yet the zone asks for one
  (`ask/3`, a cast) and finds it in the table a tick later.

  Each process has a counter of the notes in its mailbox. Past `max_waiting` a bundle is dropped
  and counted instead, so a run that is stuck costs a fixed amount of memory and nobody else
  anything. The counter is made with the process and goes with it: notes in the mailbox of a
  process that was killed would otherwise stay counted for good.
  """

  use GenServer

  alias Bezgelor.Runs
  alias Bezgelor.Runs.Run

  require Logger

  @table __MODULE__
  # :counters slots
  @waiting 1
  @dropped 2

  @doc "`run:` the module of a run's process (tests have one of their own)."
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "The run's process and its counter, or nil."
  @spec find(tuple()) :: {pid(), :counters.counters_ref()} | nil
  def find(key) do
    case :ets.whereis(@table) do
      :undefined ->
        nil

      table ->
        case :ets.lookup(table, key) do
          [{_key, pid, counter}] -> {pid, counter}
          [] -> nil
        end
    end
  rescue
    # (the table went with its process just now)
    ArgumentError -> nil
  end

  @doc "Ask for a process for this run. `about` says what the run is (`Bezgelor.Runs.Run`)."
  @spec ask(tuple(), pid(), map()) :: :ok
  def ask(key, zone, about), do: GenServer.cast(__MODULE__, {:ask, key, zone, about})

  @doc "Send a tick's notes (newest first), or count them as dropped. Never blocks."
  @spec send_notes(pid(), :counters.counters_ref(), non_neg_integer(), non_neg_integer(), [
          tuple()
        ]) :: :ok | :dropped
  def send_notes(pid, counter, seq, lost, notes) do
    n = length(notes)

    if :counters.get(counter, @waiting) < Runs.max_waiting() do
      :counters.add(counter, @waiting, n)
      send(pid, {:notes, seq, lost, n, notes})
      :ok
    else
      :counters.add(counter, @dropped, n + lost)
      :dropped
    end
  end

  @doc "The run's process has taken `n` notes out of its mailbox."
  @spec taken(:counters.counters_ref(), non_neg_integer()) :: :ok
  def taken(counter, n), do: :counters.sub(counter, @waiting, n)

  @doc "The notes dropped before they reached the process, since the last time it asked."
  @spec dropped(:counters.counters_ref()) :: non_neg_integer()
  def dropped(counter) do
    n = :counters.get(counter, @dropped)
    :counters.sub(counter, @dropped, n)
    n
  end

  @doc "This run is over. Its process may still have something to hand over, but what happens from now on is another run."
  @spec done(tuple()) :: :ok
  def done(key), do: GenServer.cast(__MODULE__, {:done, key, self()})

  @doc "Send a message to the process of every run."
  @spec tell_all(term()) :: :ok
  def tell_all(message) do
    for {_key, pid, _counter} <- rows(), do: send(pid, message)
    :ok
  end

  @doc "How many runs are going on, and how many notes wait for them."
  @spec stats() :: %{runs: non_neg_integer(), waiting: non_neg_integer()}
  def stats do
    rows = rows()

    %{
      runs: length(rows),
      waiting: Enum.sum(for {_, _, counter} <- rows, do: :counters.get(counter, @waiting))
    }
  end

  defp rows do
    :ets.tab2list(@table)
  rescue
    ArgumentError -> []
  end

  # -- server --------------------------------------------------------------------------

  @impl true
  def init(opts) do
    Logger.metadata(service: :runs)
    :ets.new(@table, [:named_table, :protected, read_concurrency: true])
    {:ok, %{run: Keyword.get(opts, :run, Run), monitors: %{}}}
  end

  @impl true
  def handle_cast({:ask, key, zone, about}, state) do
    if find(key) == nil and Runs.on?() do
      counter = :counters.new(2, [:write_concurrency])

      case DynamicSupervisor.start_child(
             Runs.Supervisor.Runs,
             {state.run, %{key: key, zone: zone, about: about, counter: counter}}
           ) do
        {:ok, pid} ->
          :ets.insert(@table, {key, pid, counter})
          {:noreply, put_in(state.monitors[Process.monitor(pid)], key)}

        {:error, reason} ->
          Logger.warning("[Runs] could not start #{inspect(key)}: #{inspect(reason, limit: 5)}")
          {:noreply, state}
      end
    else
      {:noreply, state}
    end
  end

  def handle_cast({:done, key, pid}, state) do
    :ets.match_delete(@table, {key, pid, :_})
    {:noreply, state}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, pid, _reason}, state) do
    {key, monitors} = Map.pop(state.monitors, ref)
    if key, do: :ets.match_delete(@table, {key, pid, :_})
    {:noreply, %{state | monitors: monitors}}
  end

  def handle_info(_message, state), do: {:noreply, state}
end
