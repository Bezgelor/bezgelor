defmodule BezgelorPortal.CrashReportRetention do
  @moduledoc """
  What of the game client's crash reports (`BezgelorPortalWeb.Plugs.CrashReport`) is kept, and for how long (#2499).

  **For 90 days**, as the privacy page says: `purge/2` deletes the files of each older report, and its folder's name
  in the bug report that counted it. The bug report itself stays; it holds nothing of the sender. It runs once a day,
  the first time ten minutes after the start. A report's age is the time in its folder's name (UTC), or the folder's
  own time when the name has none. One that cannot be deleted is logged and tried again the next day; the others go on.

  **At most 1,000 reports and 2 GB of them.** `keep/3` stores a new report. When the store is full, the oldest report
  of the crash with the most reports makes room for it, and so on until the new one fits. One that would go only
  because of the order, while the others make room enough, stays. So a rare crash keeps its reports, and the last
  report of a crash is never deleted for a new one. When too few can go, none does and the new report is not
  kept; the caller's `:may_make_room` is asked before any report goes. Counting, deleting and writing are one step under
  a lock, so two uploads at once delete no more than they need. (The lock is this server instance's; a second one on the
  same folder has its own.)

  The reports that go are first moved to the folder `.removed`, and deleted when all of them are there. One that cannot
  be moved stays whole; the others are moved back, and it is worked out again without that one. What a failed deletion
  leaves in `.removed` counts as kept, and the new report is not kept then. It is tried again with the next report and by
  `purge/2`, and until it is gone no more go. The bug reports forget the name of every report that got there.

  A store that holds more than its limits, after files were copied in for example, takes a new report for the room of
  an old one, and `purge/2` brings it down to them by the same rule: the oldest report of the crash with the most
  reports goes, and so on, never the last one of a crash. When only last ones are left it stays that much over, and
  the run's line in the log says so. One that cannot be moved or deleted stays too, and no other goes in its place in
  that run; the next one works it out again. While another server instance is at work on the folder, none goes for the
  limits until the next run.

  For the limits only what is named as the plug names it counts and goes, `<hash>/<date and time>-<number>`; other
  folders go only by their age.

  When a report is kept and the store is then four fifths full or more, one line in the log says so, at most once a day
  (and again after a restart).

  At the start it also makes the reports' folder private (`BezgelorPortal.ClientFiles.close_crash_reports/0`).
  """
  use GenServer

  alias BezgelorDb.BugReports
  alias BezgelorPortal.ClientFiles

  require Logger

  @days 90
  @first_ms :timer.minutes(10)
  @interval_ms :timer.hours(24)
  @max_reports 1_000
  @max_bytes 2_000_000_000
  # The part of either limit from which on the log says so.
  @nearly_full 0.8
  # Where a report goes on its way out; no crash's folder, whose name has letters and digits only.
  @removed ".removed"
  # So many that cannot be moved, and no more are tried for one new report; the daily run names so many in the log.
  @max_failed 3

  @typedoc """
  `:may_make_room`: whether so many older reports may go for this one (default: yes). The others are for tests: other
  limits, how to set a mode, to move a folder and to delete one, what happens between the daily run's two looks at the
  store, and the process that logs the level.
  """
  @type option ::
          {:may_make_room, (pos_integer() -> boolean())}
          | {:max_reports, pos_integer()}
          | {:max_bytes, pos_integer()}
          | {:chmod, ClientFiles.chmod()}
          | {:rename, (Path.t(), Path.t() -> :ok | {:error, File.posix()})}
          | {:rm_rf, rm_rf()}
          | {:between, (-> any())}
          | {:server, GenServer.server()}

  @typedoc "Deletes a folder, as `File.rm_rf/1` does."
  @type rm_rf :: (Path.t() -> {:ok, [binary()]} | {:error, File.posix(), binary()})

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "How many days a crash report is kept."
  @spec days() :: pos_integer()
  def days, do: @days

  @impl true
  def init(opts) do
    with {:error, reason} <- ClientFiles.close_crash_reports(),
         do: Logger.error("[CrashReport] the reports' folder could not be made private: #{inspect(reason)}")

    Process.send_after(self(), :purge, Keyword.get(opts, :first_ms, @first_ms))
    {:ok, %{said_at: nil}}
  end

  @impl true
  def handle_cast({:level, reports, bytes, now}, %{said_at: said_at} = state) do
    if said_at == nil or now - said_at >= @interval_ms do
      Logger.warning(
        "[CrashReport] full or nearly full: #{reports} reports, #{div(bytes, 1_000_000)} MB. When it is full, the oldest " <>
          "reports of the most frequent crash make room for new ones"
      )

      {:noreply, %{state | said_at: now}}
    else
      {:noreply, state}
    end
  end

  @impl true
  def handle_info(:purge, state) do
    Process.send_after(self(), :purge, @interval_ms)
    purge()
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @doc """
  Delete the reports older than #{@days} days at `now` and what is still in `.removed`, then bring the store down to its
  limits. Returns how many went for their age (`:old`), how many for the limits (`:over`, with those in `.removed`,
  which were taken out for them) and how many could not be deleted (`:failed`).
  """
  @spec purge(DateTime.t(), [option()]) :: %{
          old: non_neg_integer(),
          over: non_neg_integer(),
          failed: non_neg_integer()
        }
  def purge(now \\ DateTime.utc_now(), opts \\ []) do
    cutoff = DateTime.add(now, -@days * 86_400, :second)
    root = ClientFiles.crash_reports_dir()
    rename = Keyword.get(opts, :rename, &File.rename/2)
    rm_rf = Keyword.get(opts, :rm_rf, &File.rm_rf/1)

    {old, over, removed} =
      locked(fn ->
        left = removed(root)
        left_results = delete_removed(root, rm_rf)

        old =
          for hash <- list(root),
              hash != @removed,
              name <- list(Path.join(root, hash)),
              old?(root, hash, name, cutoff) do
            report = Path.join(hash, name)
            {delete(root, report, rm_rf), report}
          end

        stuck = for {:error, report} <- old, do: report
        reports = reports(root)
        Keyword.get(opts, :between, fn -> :ok end).()

        # What could not be deleted counts as kept, and until it is gone no more go. None go either while another
        # server instance on this folder is at work: what one look finds may then be half of it from before. (It can
        # still begin after the second look, which is a moment before the moves.)
        {moved, gone, not_moved} =
          if :error in left_results or reports(root) != reports do
            {[], [], []}
          else
            reports = Enum.reject(reports, &(&1.hash == @removed or &1.dir in stuck))
            move_surplus(root, surplus(reports, limits(opts)), rename)
          end

        # Only its own: what else is in `.removed` by now is another server instance's.
        over = for report <- moved, do: delete(root, out(report), rm_rf)
        File.rmdir(Path.join(root, @removed))

        # A folder of a crash without reports: rmdir leaves one that still has any.
        for hash <- list(root), do: File.rmdir(Path.join(root, hash))

        {Enum.map(old, &elem(&1, 0)), left_results ++ over ++ not_moved,
         left ++ Enum.map(moved ++ gone, & &1.dir)}
      end)

    forget(removed)
    forget_names(cutoff)

    result = %{
      old: Enum.count(old, &(&1 == :ok)),
      over: Enum.count(over, &(&1 == :ok)),
      failed: Enum.count(old ++ over, &(&1 == :error))
    }

    Logger.info(
      "[CrashReport] daily clean-up: reports deleted: #{result.old} for their age (over #{@days} days), " <>
        "#{result.over} for the store's limits; could not be deleted: #{result.failed}" <>
        still_over(reports(root), limits(opts))
    )

    result
  end

  defp still_over(reports, {max_reports, max_bytes}) do
    {over, bytes_over} = {length(reports) - max_reports, bytes(reports) - max_bytes}

    [
      if(over > 0, do: "#{over} reports"),
      if(bytes_over > 0, do: "#{ceil(bytes_over / 1_000_000)} MB")
    ]
    |> Enum.filter(& &1)
    |> case do
      [] -> ""
      parts -> "; still over the limits by #{Enum.join(parts, " and ")}"
    end
  end

  # What is over the limits, by the rule for a new report; as much of it as there is besides the last ones.
  defp surplus(reports, limits) do
    {count, bytes} = {length(reports), bytes(reports)}

    case choose(crashes(reports, []), count, bytes, limits, []) do
      {:ok, chosen} -> only_needed(chosen, count - length(chosen), bytes - bytes(chosen), limits)
      {:full, chosen} -> chosen
    end
  end

  # Moves them to `.removed`: `{moved, gone, an :error for each that stays}`. No other goes for one that stays, and none
  # for one that is gone: another server instance took it.
  defp move_surplus(_root, [], _rename), do: {[], [], []}

  defp move_surplus(root, surplus, rename) do
    make_removed(root)

    results = for report <- surplus, do: {report, take_out(root, report, rename)}
    stuck = for {report, {:error, reason}} <- results, do: {report, reason}

    for {report, reason} <- Enum.take(stuck, @max_failed),
        do:
          Logger.warning(
            "[CrashReport] could not take out #{report.dir}: #{:file.format_error(reason)}"
          )

    moved = for {report, :ok} <- results, do: report
    gone = for {report, :gone} <- results, do: report
    {moved, gone, for(_ <- stuck, do: :error)}
  end

  defp take_out(root, report, rename) do
    from = Path.join(root, report.dir)

    with {:error, :enoent} <- rename.(from, Path.join(root, out(report))) do
      if File.exists?(from) do
        # Another server instance was done and took `.removed` away.
        make_removed(root)
        rename.(from, Path.join(root, out(report)))
      else
        :gone
      end
    end
  end

  @doc """
  Store the report `files` (`{name, content}`) in the new folder `dir` (`<hash>/<report>`), after making room for it
  when the store is full. The report is not kept when no room can be made (`:full`) and when `:may_make_room` says no
  (`:refused`). An error is `BezgelorPortal.ClientFiles.keep_crash_report/4`'s.
  """
  @spec keep(Path.t(), [{String.t(), binary()}], [option()]) ::
          :ok | :full | :refused | {:error, term()}
  def keep(dir, files, opts \\ []) do
    root = ClientFiles.crash_reports_dir()
    limits = limits(opts)
    may? = Keyword.get(opts, :may_make_room, fn _reports -> true end)
    rename = Keyword.get(opts, :rename, &File.rename/2)
    rm_rf = Keyword.get(opts, :rm_rf, &File.rm_rf/1)
    new_bytes = files |> Enum.map(fn {_name, content} -> byte_size(content) end) |> Enum.sum()

    {left, {result, chosen, kept}} =
      locked(fn ->
        left = removed(root)
        empty_removed(root, rm_rf)
        reports = reports(root)

        store = fn chosen ->
          chmod = Keyword.get(opts, :chmod, &File.chmod/2)
          {ClientFiles.keep_crash_report(root, dir, files, chmod), chosen, reports -- chosen}
        end

        stored =
          case move_out(root, reports, new_bytes, at_least(limits, reports), may?, rename, 0, []) do
            {:ok, []} ->
              store.([])

            {:ok, chosen} ->
              if empty_removed(root, rm_rf) == :ok, do: store.(chosen), else: {:full, chosen, []}

            no_room ->
              {no_room, [], []}
          end

        {left, stored}
      end)

    if chosen != [],
      do:
        Logger.info("[CrashReport] full: #{length(chosen)} older reports taken out to make room")

    forget(left ++ Enum.map(chosen, & &1.dir))

    if result == :ok do
      server = Keyword.get(opts, :server, __MODULE__)

      note_level(
        server,
        length(kept) + 1,
        bytes(kept) + new_bytes,
        limits,
        System.monotonic_time(:millisecond)
      )
    end

    result
  end

  @doc false
  # Tell `server` how full the store is, at `now` (milliseconds), once it is nearly full.
  def note_level(server, reports, bytes, {max_reports, max_bytes}, now) do
    if reports >= @nearly_full * max_reports or bytes >= @nearly_full * max_bytes,
      do: GenServer.cast(server, {:level, reports, bytes, now}),
      else: :ok
  end

  defp limits(opts),
    do: {Keyword.get(opts, :max_reports, @max_reports), Keyword.get(opts, :max_bytes, @max_bytes)}

  # One at a time on this server instance; the lock goes with the process that holds it.
  defp locked(fun), do: :global.trans({__MODULE__, self()}, fun, [node()])

  # The reports kept: folder, crash, age and size of each. Those on their way out are among them, of the crash
  # `.removed`. What is not named as the plug names a report is somebody else's.
  defp reports(root) do
    for hash <- list(root),
        name <- list(Path.join(root, hash)),
        hash == @removed or
          Path.join(hash, name) =~ ~r/\A[A-Za-z0-9]+\/\d{8}T\d{6}Z-\d+\z/,
        path = Path.join([root, hash, name]),
        changed_at = changed_at(path) do
      sizes =
        for file <- list(path), {:ok, stat} <- [File.stat(Path.join(path, file))], do: stat.size

      time = DateTime.to_unix(kept_at(name) || changed_at)
      %{dir: Path.join(hash, name), hash: hash, time: time, bytes: Enum.sum(sizes)}
    end
  end

  defp bytes(reports), do: reports |> Enum.map(& &1.bytes) |> Enum.sum()

  # Moves the reports that go for the new one to `.removed`: `{:ok, those}`, or `:full` or `:refused` with every report
  # in its place, but for one that cannot be moved back. `allowed` is how many `may?` has said yes to, `failed` those that could not be moved.
  defp move_out(root, reports, new_bytes, limits, may?, rename, allowed, failed) do
    case to_delete(reports, new_bytes, limits, failed) do
      :full ->
        :full

      [] ->
        {:ok, []}

      chosen ->
        number = length(chosen)

        cond do
          Enum.any?(reports, &(&1.hash == @removed)) ->
            :full

          number > allowed and not may?.(number - allowed) ->
            :refused

          true ->
            allowed = max(number, allowed)

            case move_all(root, chosen, rename, []) do
              :ok ->
                {:ok, chosen}

              {:gone, report} ->
                reports = List.delete(reports, report)
                move_out(root, reports, new_bytes, limits, may?, rename, allowed, failed)

              {:error, report} when length(failed) + 1 < @max_failed ->
                failed = [report | failed]
                move_out(root, reports, new_bytes, limits, may?, rename, allowed, failed)

              _ ->
                :full
            end
        end
    end
  end

  # All of them or none: `{:error, the one that could not be moved}`, `{:gone, the one}` when another server instance
  # took it, or `:error` when another could not be moved back.
  defp move_all(_root, [], _rename, _moved), do: :ok

  defp move_all(root, [report | chosen], rename, moved) do
    make_removed(root)

    case rename.(Path.join(root, report.dir), Path.join(root, out(report))) do
      :ok ->
        move_all(root, chosen, rename, [report | moved])

      {:error, reason} ->
        why = if File.exists?(Path.join(root, report.dir)), do: :error, else: :gone

        if why == :error,
          do:
            Logger.warning(
              "[CrashReport] could not make room with #{report.dir}: #{:file.format_error(reason)}"
            )

        back = for report <- moved, do: move_back(root, report, rename)
        File.rmdir(Path.join(root, @removed))
        if Enum.all?(back, &(&1 == :ok)), do: {why, report}, else: :error
    end
  end

  defp move_back(root, report, rename) do
    with {:error, reason} <- rename.(Path.join(root, out(report)), Path.join(root, report.dir)) do
      Logger.warning(
        "[CrashReport] could not move #{report.dir} back: #{:file.format_error(reason)}"
      )

      :error
    end
  end

  defp make_removed(root) do
    File.mkdir(Path.join(root, @removed))
    File.chmod(Path.join(root, @removed), 0o700)
  end

  # A report's folder in `.removed`.
  defp out(report), do: Path.join(@removed, String.replace(report.dir, "/", "-"))

  # The reports in `.removed`, by the folders they had. A crash's folder has no `-` in its name.
  defp removed(root),
    do:
      for(
        name <- list(Path.join(root, @removed)),
        do: String.replace(name, "-", "/", global: false)
      )

  # `:ok` when nothing is left in `.removed`.
  defp empty_removed(root, rm_rf),
    do: if(:error in delete_removed(root, rm_rf), do: :error, else: :ok)

  # `:ok` or `:error` for each report in `.removed`.
  defp delete_removed(root, rm_rf) do
    removed = Path.join(root, @removed)
    results = for report <- list(removed), do: delete(root, Path.join(@removed, report), rm_rf)
    File.rmdir(removed)
    results
  end

  # A store that already holds more than its limits (files copied in, a lower limit in a later version) stays as full
  # as it is: a new report takes the room of an old one, and the daily `purge/2` brings the store down.
  defp at_least({max_reports, max_bytes}, reports),
    do: {max(max_reports, length(reports)), max(max_bytes, bytes(reports))}

  # Which reports go for a new one of `new_bytes`: the oldest of the crash with the most reports (of several such
  # crashes the oldest report of all), then the same again for what is left, until the new one fits. Then each of
  # them, in that order, stays if the others make room enough. A crash with one report is no choice.
  defp to_delete(reports, new_bytes, limits, failed) do
    count = length(reports) + 1
    bytes = bytes(reports) + new_bytes

    case choose(crashes(reports, failed), count, bytes, limits, []) do
      {:ok, chosen} -> only_needed(chosen, count - length(chosen), bytes - bytes(chosen), limits)
      {:full, _too_few} -> :full
    end
  end

  # For each crash how many reports it has, and those that may go, the oldest first.
  defp crashes(reports, failed) do
    for {_hash, of_crash} <- Enum.group_by(reports, & &1.hash) do
      choices = of_crash |> Enum.sort_by(&{&1.time, &1.dir}) |> Enum.reject(&(&1 in failed))
      {length(of_crash), choices}
    end
  end

  # `count` and `bytes` are what the store holds, with the new report and without the chosen ones.
  defp only_needed([], _count, _bytes, _limits), do: []

  defp only_needed([report | chosen], count, bytes, {max_reports, max_bytes} = limits) do
    if count + 1 <= max_reports and bytes + report.bytes <= max_bytes,
      do: only_needed(chosen, count + 1, bytes + report.bytes, limits),
      else: [report | only_needed(chosen, count, bytes, limits)]
  end

  # `{:full, chosen}` when only last reports are left and it is still too much.
  defp choose(_crashes, count, bytes, {max_reports, max_bytes}, chosen)
       when count <= max_reports and bytes <= max_bytes,
       do: {:ok, Enum.reverse(chosen)}

  defp choose(crashes, count, bytes, limits, chosen) do
    case Enum.filter(crashes, fn {number, choices} -> number > 1 and choices != [] end) do
      [] ->
        {:full, Enum.reverse(chosen)}

      several ->
        crash =
          Enum.min_by(several, fn {number, [first | _]} -> {-number, first.time, first.dir} end)

        {number, [oldest | rest]} = crash
        crashes = [{number - 1, rest} | List.delete(crashes, crash)]
        choose(crashes, count - 1, bytes - oldest.bytes, limits, [oldest | chosen])
    end
  end

  defp delete(root, report, rm_rf) do
    case rm_rf.(Path.join(root, report)) do
      {:ok, _} ->
        :ok

      {:error, reason, _file} ->
        Logger.warning(
          "[CrashReport] could not delete the old report #{report}: #{:file.format_error(reason)}"
        )

        :error
    end
  end

  # Nothing to list: the folder is not there yet, or it is a file.
  defp list(dir) do
    case File.ls(dir) do
      {:ok, names} ->
        Enum.sort(names)

      {:error, reason} when reason in [:enoent, :enotdir] ->
        []

      {:error, reason} ->
        Logger.warning(
          "[CrashReport] could not read #{Path.basename(dir)}: #{:file.format_error(reason)}"
        )

        []
    end
  end

  defp old?(root, hash, report, cutoff) do
    case kept_at(report) || changed_at(Path.join([root, hash, report])) do
      nil -> false
      time -> DateTime.before?(time, cutoff)
    end
  end

  # `20261219T221530Z-123`, the plug's folder name.
  defp kept_at(name) do
    with <<y::binary-4, m::binary-2, d::binary-2, "T", h::binary-2, min::binary-2, s::binary-2,
           "Z", _::binary>> <- name,
         {:ok, time, 0} <- DateTime.from_iso8601("#{y}-#{m}-#{d}T#{h}:#{min}:#{s}Z") do
      time
    else
      _ -> nil
    end
  end

  defp changed_at(path) do
    case File.lstat(path, time: :posix) do
      {:ok, %{type: :directory, mtime: mtime}} -> DateTime.from_unix!(mtime)
      _ -> nil
    end
  end

  # By the names' own times, not by what was deleted above: instances on one server share the folder, and each has
  # its own database. The files are gone whether or not the database answers.
  defp forget_names(cutoff) do
    safely(fn ->
      old =
        for dir <- BugReports.client_crash_dirs(),
            time = kept_at(Path.basename(dir)),
            DateTime.before?(time, cutoff),
            do: dir

      Enum.each(old, &BugReports.forget_client_crash_dir/1)
    end)
  end

  defp forget(dirs), do: safely(fn -> Enum.each(dirs, &BugReports.forget_client_crash_dir/1) end)

  defp safely(forget) do
    forget.()
  rescue
    e ->
      Logger.warning(
        "[CrashReport] old folder names stay in the bug reports: #{Exception.message(e)}"
      )
  catch
    :exit, reason ->
      Logger.warning("[CrashReport] old folder names stay in the bug reports: #{inspect(reason)}")
  end
end
