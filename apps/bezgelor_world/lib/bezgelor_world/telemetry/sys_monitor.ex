defmodule BezgelorWorld.Telemetry.SysMonitor do
  @moduledoc """
  Names the garbage collections and scheduling stalls of the Erlang VM that take long.

  `BezgelorWorld.Zone.SlowMessages` says which message a zone took too long over; this says
  what the VM itself saw while it ran: a process whose garbage collection took
  `long_gc_ms` or more (a zone's collection of its large heap, or somebody else's), a process
  that held a scheduler for `long_schedule_ms` or more without yielding, a process whose heap
  grew past `large_heap_words`, and a distribution port that blocked its senders. One shared
  stall (a collection of a big heap, the host) shows as lines of several processes at the same
  second; one zone's own collection shows as that zone's line alone.

  It is the VM's `:erlang.system_monitor/2`, which only one process per node may hold: it is
  set when this process starts and given back to the previous holder (if any) when it ends. A
  line is written for each event (`[SysMon]`, a warning) and sent as telemetry
  `[:bezgelor, :sysmon, :long_gc | :long_schedule | :large_heap | :busy_dist_port]`, with the
  measurements `duration_ms` (the collection or the run), `heap_words` and the metadata `pid`,
  `name` (`"zone 51/1"`, a registered name, or the initial call) and `info`. The VM sends an
  event only past its threshold, so the cost while nothing is slow is nil.

      config :bezgelor_world, :sys_monitor,
        long_gc_ms: 100, count_gc_ms: 10, long_schedule_ms: 100, large_heap_words: nil

  **Collections too short for a line.** A zone whose process has to clean its whole heap again and again stops
  for some 20 ms each time, many times a second: every one is under `long_gc_ms`, and a line for each would
  flood the log. Collections longer than `count_gc_ms` (the VM counts whole ms) are therefore counted for each
  process, small ones and those of the whole heap apart, with their time (`collections/1`); `Zone.TickPhases` puts a
  zone's on its slow tick's line. Only those of `long_gc_ms` or more get a line and an event of their own. The VM
  learns the threshold when this process starts: a server that got this code without a restart counts nothing.

  A threshold of `nil` or `0` turns that event off (`count_gc_ms`: only those over `long_gc_ms` are counted then);
  `enabled: false` turns the monitor off.
  """

  use GenServer

  require Logger

  @defaults [
    enabled: true,
    long_gc_ms: 100,
    count_gc_ms: 10,
    long_schedule_ms: 100,
    large_heap_words: nil
  ]

  # {pid, full collections, their ms, small collections, their ms}, for processes that had one over `count_gc_ms`.
  @collections __MODULE__.Collections

  @typedoc "How many collections of the whole heap and their ms, how many small ones and their ms."
  @type collections ::
          {non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer()}

  @doc """
  The collections longer than `count_gc_ms` the process has had since it (or this monitor) started; all zeros when it
  had none, `nil` when nobody counts them (the monitor or its collections are off, or it was started by code that did not count).
  """
  @spec collections(pid()) :: collections() | nil
  def collections(pid) do
    case :ets.lookup(@collections, pid) do
      [{_pid, full, full_ms, small, small_ms}] -> {full, full_ms, small, small_ms}
      [] -> {0, 0, 0, 0}
    end
  rescue
    ArgumentError -> nil
  end

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "The settings: `config :bezgelor_world, :sys_monitor` over the defaults."
  @spec settings(keyword()) :: keyword()
  def settings(overrides \\ []) do
    @defaults
    |> Keyword.merge(Application.get_env(:bezgelor_world, :sys_monitor, []))
    |> Keyword.merge(overrides)
  end

  @doc "The `:erlang.system_monitor/2` options for `settings`: only the events with a threshold."
  @spec monitor_options(keyword()) :: list()
  def monitor_options(settings) do
    # The VM takes one threshold for collections: the lower of the two.
    gc =
      [settings[:long_gc_ms], settings[:count_gc_ms]]
      |> Enum.reject(&(&1 in [nil, 0]))
      |> Enum.min(fn -> nil end)

    for {tag, value} <- [
          long_gc: gc,
          long_schedule: settings[:long_schedule_ms],
          large_heap: settings[:large_heap_words]
        ],
        value not in [nil, 0],
        do: {tag, value}
  end

  @impl true
  def init(opts) do
    settings = settings(Keyword.take(opts, Keyword.keys(@defaults)))

    case {settings[:enabled], monitor_options(settings)} do
      {true, [_ | _] = options} ->
        if List.keymember?(options, :long_gc, 0),
          do: :ets.new(@collections, [:named_table, :protected, read_concurrency: true])

        previous = :erlang.system_monitor(self(), [:busy_dist_port | options])
        {:ok, %{previous: previous, long_gc_ms: settings[:long_gc_ms]}}

      _ ->
        {:ok, %{previous: :off}}
    end
  end

  @impl true
  def handle_info({:monitor, pid, :long_gc, info}, state) do
    # (A monitor started by code that did not count has no table, and the VM tells it the longest ones only.)
    if :ets.whereis(@collections) != :undefined, do: count(pid, info)
    line_from = Map.get_lazy(state, :long_gc_ms, fn -> settings()[:long_gc_ms] end)
    {ms, _heap} = measure(:long_gc, info)

    if is_integer(line_from) and line_from > 0 and ms >= line_from,
      do: report(pid, :long_gc, info)

    {:noreply, state}
  end

  def handle_info({:DOWN, _ref, :process, pid, _reason}, state) do
    :ets.delete(@collections, pid)
    {:noreply, state}
  end

  def handle_info({:monitor, pid, event, info}, state)
      when event in [:long_schedule, :large_heap] do
    report(pid, event, info)
    {:noreply, state}
  end

  def handle_info({:monitor, pid, :busy_dist_port, port}, state) do
    report(pid, :busy_dist_port, port)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, %{previous: :off}), do: :ok

  def terminate(_reason, %{previous: previous}) do
    case previous do
      {pid, options} when is_pid(pid) -> :erlang.system_monitor(pid, options)
      _ -> :erlang.system_monitor(:undefined)
    end

    :ok
  end

  # A collection of the whole heap leaves no old heap behind; a small one moves what has lived long enough into it.
  defp count(pid, info) do
    {ms, _heap} = measure(:long_gc, info)
    slot = if Keyword.get(info, :old_heap_block_size) == 0, do: 2, else: 4

    if not :ets.member(@collections, pid) do
      Process.monitor(pid)
      :ets.insert(@collections, {pid, 0, 0, 0, 0})
    end

    :ets.update_counter(@collections, pid, [{slot, 1}, {slot + 1, ms}])
  end

  # What the VM told, as a line and as telemetry.
  defp report(pid, event, info) do
    name = describe(pid)
    {duration_ms, heap_words} = measure(event, info)

    Logger.warning(
      "[SysMon] #{event} #{name}: #{if duration_ms, do: "#{duration_ms} ms, "}heap #{heap_words || "?"} words"
    )

    :telemetry.execute(
      [:bezgelor, :sysmon, event],
      %{duration_ms: duration_ms || 0, heap_words: heap_words || 0},
      %{pid: pid, name: name, info: info}
    )
  end

  # A collection's time and the heap it left (young + old, in words); a run's time; a large heap's size.
  defp measure(:long_gc, info) when is_list(info) do
    {Keyword.get(info, :timeout) || Keyword.get(info, :time),
     (Keyword.get(info, :heap_size) || 0) + (Keyword.get(info, :old_heap_size) || 0)}
  end

  defp measure(:long_schedule, {_kind, info}) when is_list(info),
    do: {Keyword.get(info, :timeout), nil}

  defp measure(:long_schedule, info) when is_list(info), do: {Keyword.get(info, :timeout), nil}
  defp measure(:large_heap, info) when is_list(info), do: {nil, Keyword.get(info, :heap_size)}
  defp measure(_event, _info), do: {nil, nil}

  @doc """
  A name for a process in a log line: its zone (`"zone 51/1"`) when it is a zone instance, else
  its registered name, else its initial call, else the pid.
  """
  @spec describe(pid() | port()) :: String.t()
  def describe(pid) when is_pid(pid) do
    case zone(pid) do
      {zone_id, instance_id} ->
        "zone #{zone_id}/#{instance_id}"

      nil ->
        case Process.info(pid, [:registered_name, :initial_call]) do
          [registered_name: name, initial_call: _] when is_atom(name) and name != [] ->
            inspect(name)

          [registered_name: _, initial_call: call] ->
            inspect(call)

          nil ->
            inspect(pid)
        end
    end
  end

  def describe(other), do: inspect(other)

  defp zone(pid) do
    case Registry.keys(BezgelorWorld.ZoneRegistry, pid) do
      [{zone_id, instance_id} | _] -> {zone_id, instance_id}
      _ -> nil
    end
  rescue
    ArgumentError -> nil
  end
end
