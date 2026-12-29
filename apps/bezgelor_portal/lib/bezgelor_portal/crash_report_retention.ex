defmodule BezgelorPortal.CrashReportRetention do
  @moduledoc """
  Deletes the game client's crash reports (`BezgelorPortalWeb.Plugs.CrashReport`) after 90 days, as the privacy
  page says (#2499): the files of each report, and its folder's name in the bug report that counted it. The bug
  report itself stays; it holds nothing of the sender.

  Runs once a day, the first time ten minutes after the start. A report's age is the time in its folder's name
  (UTC), or the folder's own time when the name has none. One that cannot be deleted is logged and tried again the
  next day; the others go on.

  At the start it also makes the reports' folder private (`BezgelorPortal.ClientFiles.close_crash_reports/0`).
  """
  use GenServer

  alias BezgelorDb.BugReports
  alias BezgelorPortal.ClientFiles

  require Logger

  @days 90
  @first_ms :timer.minutes(10)
  @interval_ms :timer.hours(24)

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
    {:ok, nil}
  end

  @impl true
  def handle_info(:purge, state) do
    Process.send_after(self(), :purge, @interval_ms)
    purge()
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @doc """
  Delete the reports older than #{@days} days at `now`. Returns how many were deleted and how many could not be.
  `rm_rf` deletes a folder, as `File.rm_rf/1` does.
  """
  @spec purge(DateTime.t(), (Path.t() -> {:ok, [binary()]} | {:error, File.posix(), binary()})) ::
          %{deleted: non_neg_integer(), failed: non_neg_integer()}
  def purge(now \\ DateTime.utc_now(), rm_rf \\ &File.rm_rf/1) do
    cutoff = DateTime.add(now, -@days * 86_400, :second)
    root = ClientFiles.crash_reports_dir()

    results =
      for hash <- list(root),
          report <- list(Path.join(root, hash)),
          old?(root, hash, report, cutoff) do
        delete(root, Path.join(hash, report), rm_rf)
      end

    # A folder of a crash without reports: rmdir leaves one that still has any.
    for hash <- list(root), do: File.rmdir(Path.join(root, hash))
    forget_names(cutoff)

    result = %{
      deleted: Enum.count(results, &(&1 == :ok)),
      failed: Enum.count(results, &(&1 == :error))
    }

    if result != %{deleted: 0, failed: 0},
      do:
        Logger.info(
          "[CrashReport] #{result.deleted} reports over #{@days} days old deleted, #{result.failed} could not be"
        )

    result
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
    old =
      for dir <- BugReports.client_crash_dirs(),
          time = kept_at(Path.basename(dir)),
          DateTime.before?(time, cutoff),
          do: dir

    Enum.each(old, &BugReports.forget_client_crash_dir/1)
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
