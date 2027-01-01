defmodule Bezgelor.Runs.Notes do
  @moduledoc """
  The notes a zone takes for the feed of runs, in the zone's own process (docs/design/run-feed.md).

  A note is a flat tuple of numbers and atoms. `add/3` puts it on a list in the process
  dictionary, and `hand_over/2` sends the list to the run's process once a tick
  (`Bezgelor.Runs.Directory`). The zone never waits for that process and never learns whether anybody
  is there: with no process to send to, the notes stay on the list up to a limit, and past the
  limit they are only counted.

  Notes are kept apart by run: a dungeon's zone has one, a world with two bosses in a fight has two.
  The caller (`BezgelorWorld.Zone.RunHooks`) knows the zone's state and says which run a note
  belongs to; this module knows nothing of it.

  ## What is left out when it gets too much

  Hits, heals and misses are `:detail`. Everything else (deaths, who comes and goes, health) is few
  and decides how a fight ended, so it is `:keep`.

    * More than #{2_000} notes on the list: no more details until it has been handed over.
    * The emergency brake (`late/1`): no details while the zone's tick is seriously late.

  Both are counted, and the run says that something is missing.
  """

  alias Bezgelor.Runs.Directory

  @watch :bezgelor_runs_watch
  @able :bezgelor_runs_able
  @keys :bezgelor_runs_keys
  @brake :bezgelor_runs_brake

  # Designed (docs/design/designed-values.md, "The feed of runs").
  @most 2_000
  # The notes that are kept have a limit too, far past anything a fight makes.
  @most_kept 8_000
  @late_us 1_000_000
  @late_ticks 2
  @on_time_us 250_000
  @on_time_ticks 20
  @ask_again_ms 5_000

  @type key :: tuple()
  @type mode :: {:instance, key(), MapSet.t()} | {:bosses, {integer(), integer()}, MapSet.t()}

  # -- whether this process takes notes ------------------------------------------------

  @doc "What this zone takes notes about, or nil. The first thing every hook reads."
  @spec watching() :: mode() | nil
  def watching, do: Process.get(@watch)

  @doc "Take notes from now on."
  @spec watch(mode()) :: :ok
  def watch(mode) do
    Process.put(@able, mode)
    Process.put(@watch, mode)
    :ok
  end

  @doc """
  Follow the switch an administrator can turn while the server runs: off, and the lists are thrown
  away; on again, and a zone that took notes before goes on. A world's zone is never started anew,
  so it has to look.
  """
  @spec follow_switch((mode() -> boolean())) :: :ok
  def follow_switch(on?) do
    case Process.get(@able) do
      nil ->
        :ok

      mode ->
        case {on?.(mode), Process.get(@watch)} do
          {true, nil} -> Process.put(@watch, mode)
          {false, watching} when watching != nil -> stop()
          _ -> :ok
        end

        :ok
    end
  end

  defp stop do
    for key <- keys(), do: Process.delete({@keys, key})
    Process.delete(@keys)
    Process.delete(@watch)
  end

  # -- taking notes --------------------------------------------------------------------

  @doc "The milliseconds a note carries."
  @spec now() :: integer()
  def now, do: System.monotonic_time(:millisecond)

  @doc "Put a note on the run's list."
  @spec add(key(), tuple(), :detail | :keep) :: :ok
  def add(key, note, kind) do
    list = list(key)

    list =
      if room?(list, kind),
        do: %{list | notes: [note | list.notes], n: list.n + 1},
        else: %{list | lost: list.lost + 1}

    Process.put({@keys, key}, list)
    :ok
  end

  @doc """
  Change the newest note, when `fun` returns another one, or add `otherwise`. A heal's amount is
  known where it lands and its spell a moment later, in the action that follows it.
  """
  @spec amend(key(), (tuple() -> tuple() | nil), tuple() | nil) :: :ok
  def amend(key, fun, otherwise) do
    list = list(key)

    case list.notes do
      [newest | rest] ->
        case fun.(newest) do
          nil -> if otherwise, do: add(key, otherwise, :detail), else: :ok
          note -> Process.put({@keys, key}, %{list | notes: [note | rest]})
        end

      [] ->
        if otherwise, do: add(key, otherwise, :detail), else: :ok
    end

    :ok
  end

  defp room?(list, :keep), do: list.n < @most_kept
  defp room?(list, :detail), do: list.n < @most and not braked?()

  @doc "The first time this guid is part of the run? It is remembered with `mark`."
  @spec new?(key(), integer(), term()) :: boolean()
  def new?(key, guid, mark \\ true) do
    list = list(key)

    if is_map_key(list.seen, guid) do
      false
    else
      Process.put({@keys, key}, %{list | seen: Map.put(list.seen, guid, mark)})
      true
    end
  end

  @doc "The guids this run knows, with their marks."
  @spec seen(key()) :: %{integer() => term()}
  def seen(key), do: list(key).seen

  @doc "Forget a guid, so that it is new again."
  @spec forget(key(), integer()) :: :ok
  def forget(key, guid) do
    list = list(key)
    Process.put({@keys, key}, %{list | seen: Map.delete(list.seen, guid)})
    :ok
  end

  @doc "Keep `value` with the run until it is over (the health last sent), and return the one before."
  @spec swap(key(), term()) :: term()
  def swap(key, value) do
    list = list(key)
    Process.put({@keys, key}, %{list | kept: value})
    list.kept
  end

  @doc "The runs this zone has a list for."
  @spec keys() :: [key()]
  def keys, do: Process.get(@keys, [])

  @doc "Does the zone have a list for this run?"
  @spec known?(key()) :: boolean()
  def known?(key), do: Process.get({@keys, key}) != nil

  defp list(key) do
    case Process.get({@keys, key}) do
      nil ->
        Process.put(@keys, [key | keys()])
        %{notes: [], n: 0, lost: 0, seq: 0, seen: %{}, kept: nil, pid: nil, asked: nil}

      list ->
        list
    end
  end

  # -- the emergency brake -------------------------------------------------------------

  @doc """
  How late this tick started, in microseconds (nil: unknown). A zone that is a second late, twice
  in a row, is in serious trouble: details wait until it has kept time for a while. This saves
  little, so the limit is high on purpose; a crowded fight below it is recorded in full.
  """
  @spec late(integer() | nil) :: :ok
  def late(nil), do: :ok

  def late(us) do
    case Process.get(@brake) do
      nil when us < @late_us -> :ok
      nil -> Process.put(@brake, {:late, 1})
      {:late, _} when us < @late_us -> Process.delete(@brake)
      {:late, n} when n + 1 >= @late_ticks -> Process.put(@brake, {:on, 0})
      {:late, n} -> Process.put(@brake, {:late, n + 1})
      {:on, _} when us >= @on_time_us -> Process.put(@brake, {:on, 0})
      {:on, n} when n + 1 >= @on_time_ticks -> Process.delete(@brake)
      {:on, n} -> Process.put(@brake, {:on, n + 1})
    end

    :ok
  end

  @doc "Is the emergency brake on?"
  @spec braked?() :: boolean()
  def braked?, do: match?({:on, _}, Process.get(@brake))

  # -- once a tick ---------------------------------------------------------------------

  @doc """
  Send what is on the lists, one message for each run. `about` tells the directory what a run is
  (it starts the process), `again` gives the notes that introduce everybody to a process that took
  over from another one, or that some notes did not reach.
  """
  @spec hand_over((key() -> map()), (key() -> [tuple()])) :: :ok
  def hand_over(about, again) do
    for key <- keys(), do: hand_over(key, list(key), about, again)
    :ok
  end

  defp hand_over(_key, %{notes: [], lost: 0}, _about, _again), do: :ok

  defp hand_over(key, list, about, again) do
    case Directory.find(key) do
      nil ->
        now = now()

        if list.asked == nil or now - list.asked >= @ask_again_ms do
          Directory.ask(key, self(), about.(key))
          Process.put({@keys, key}, %{list | asked: now})
        end

      {pid, counter} ->
        # (the notes are newest first; the introductions come before all of them. A run's first list has its own.)
        notes =
          if list.pid in [nil, pid], do: list.notes, else: list.notes ++ Enum.reverse(again.(key))

        sent = Directory.send_notes(pid, counter, list.seq, list.lost, notes)
        list = %{list | notes: [], n: 0, lost: 0, seq: list.seq + 1, pid: pid, asked: nil}

        # What was dropped may have introduced somebody: then everybody is introduced again, and all health is said again.
        list = if sent == :dropped, do: %{list | pid: :behind, kept: nil}, else: list
        Process.put({@keys, key}, list)
    end
  end

  @doc "The run is over and nobody is left in it: its list goes."
  @spec drop(key()) :: :ok
  def drop(key) do
    Process.delete({@keys, key})
    Process.put(@keys, List.delete(keys(), key))
    :ok
  end
end
