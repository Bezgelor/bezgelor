defmodule BezgelorWorld.Telemetry.StallReport do
  @moduledoc """
  Says what a stalled zone is doing.

  A zone that stands still cannot say why: `[ZoneSlow]` (`BezgelorWorld.Zone.SlowMessages`) names a slow
  message only when it has ended, and the `:zone_stalled` alert says how long there was no tick. When that
  alert is raised, `BezgelorWorld.Telemetry.Alerts` starts one of these: a short-lived process that looks at the
  zone's process twice, one second apart, and logs each look:

      [ZoneStall] zone 22/1, look 1 of 2: waiting in :code_server.call/1, queue 38, reductions 81234567,
      minor collections 12, heap 3211264 words (old 2098432); stack: :code_server.call/1 (code_server.erl:162) < ...

  How to read the two looks (the reductions decide, more than the status word):

  - `running`, and the reductions rise by many thousands between the looks: it works, or it loops. The stack says
    where.
  - `waiting`, or `running` with almost the same reductions and the same stack: it waits for an answer. The stack
    says whose.
  - No answer to the look: a collection of a large heap, native code that does not yield, or a machine that does
    not run the process. A collection that has ended shows as more collections or another heap size.

  The look is `Process.info/2`. It sends the zone no message of ours and calls nothing in it. The read runs in a
  process of its own with a time limit, because the runtime answers it only when the zone's process can be reached.
  A line holds function names with their arity, source lines and numbers: no arguments, no messages, no state, so
  nothing about a player.

  `Alerts` checks every 10 s for a zone without a tick for 5 s, so a shorter stall leaves no report, and one of
  under 15 s may leave none. A zone that hangs before its first finished tick raises no alert and gets no report.
  The stack holds the innermost calls up to the runtime's `backtrace_depth`: 20 in development and production
  (`config :phoenix, :stacktrace_depth`), because a wait for the database has more library calls than the
  runtime's own default of 8 before the first of ours.
  """

  require Logger

  @looks 2
  @between_ms 1_000
  @limit_ms 2_000

  @items [
    :status,
    :current_function,
    :current_stacktrace,
    :message_queue_len,
    :reductions,
    :garbage_collection,
    :garbage_collection_info,
    :total_heap_size
  ]

  @doc """
  Start a report on zone `{zone_id, instance_id}` and return its process at once. It is not linked to the
  caller. Options (for tests): `:between_ms`, `:limit_ms`, `:read` (what reads the process, `Process.info/2`).
  """
  @spec start(non_neg_integer(), non_neg_integer(), keyword()) :: pid()
  def start(zone_id, instance_id, opts \\ []) do
    spawn(fn ->
      Logger.metadata(service: :alerts)
      run("zone #{zone_id}/#{instance_id}", zone_pid(zone_id, instance_id), opts)
    end)
  end

  # The registry's table is read directly: no call to the zone or to the registry.
  defp zone_pid(zone_id, instance_id) do
    case Registry.lookup(BezgelorWorld.ZoneRegistry, {zone_id, instance_id}) do
      [{pid, _} | _] -> pid
      [] -> nil
    end
  end

  defp run(name, nil, _opts), do: Logger.warning("[ZoneStall] #{name}: its process has ended")

  defp run(name, pid, opts) do
    limit = Keyword.get(opts, :limit_ms, @limit_ms)
    read = Keyword.get(opts, :read, &Process.info(&1, @items))

    for n <- 1..@looks do
      if n > 1, do: Process.sleep(Keyword.get(opts, :between_ms, @between_ms))

      Logger.warning(
        "[ZoneStall] #{name}, look #{n} of #{@looks}: #{describe(look(pid, read, limit), limit)}"
      )
    end
  end

  # One look, in a process of its own: `Process.info/2` waits until the runtime can reach the zone's process.
  defp look(pid, read, limit) do
    {reader, ref} = spawn_monitor(fn -> exit({:look, read.(pid)}) end)

    receive do
      {:DOWN, ^ref, :process, ^reader, {:look, info}} -> info
      {:DOWN, ^ref, :process, ^reader, _other} -> :no_answer
    after
      limit ->
        Process.demonitor(ref, [:flush])
        Process.exit(reader, :kill)
        :no_answer
    end
  end

  @doc "One look in words (pure). `info` is `Process.info/2`'s answer, `nil` when the process has ended."
  @spec describe(keyword() | nil | :no_answer, non_neg_integer()) :: String.t()
  def describe(nil, _limit), do: "its process has ended"

  def describe(:no_answer, limit),
    do:
      "the process gave no answer in #{limit} ms (a collection of a large heap, native code that does not yield, " <>
        "or no processor time)"

  def describe(info, _limit) do
    gc = Keyword.get(info, :garbage_collection_info, [])

    "#{info[:status]} in #{mfa(info[:current_function])}, queue #{info[:message_queue_len]}, " <>
      "reductions #{info[:reductions]}, minor collections #{info[:garbage_collection][:minor_gcs]}, " <>
      "heap #{info[:total_heap_size]} words (old #{gc[:old_heap_size]}); " <>
      "stack: #{stack(info[:current_stacktrace])}"
  end

  defp stack(frames) when is_list(frames) and frames != [],
    do: Enum.map_join(frames, " < ", &frame/1)

  defp stack(_), do: "unknown"

  defp frame({module, function, arity, location}) do
    case {location[:file], location[:line]} do
      {file, line} when file != nil and is_integer(line) ->
        "#{mfa({module, function, arity})} (#{Path.basename(to_string(file))}:#{line})"

      _ ->
        mfa({module, function, arity})
    end
  end

  # A frame can carry the arguments in the arity's place: only their number is kept.
  defp mfa({module, function, args}) when is_list(args), do: mfa({module, function, length(args)})
  defp mfa({module, function, arity}), do: Exception.format_mfa(module, function, arity)
  defp mfa(_), do: "unknown"
end
