defmodule BezgelorPortal.CrashReportRetentionTest do
  @moduledoc """
  GitHub #2499: the game client's crash reports are deleted after 90 days, as the privacy page says. Changes the
  environment, so not async.
  """
  use ExUnit.Case, async: false
  @moduletag :database
  @moduletag no_client_data: :database

  import ExUnit.CaptureLog

  alias BezgelorDb.{BugReports, Repo}
  alias BezgelorDb.Schema.BugReport
  alias BezgelorPortal.{ClientFiles, CrashReportRetention}

  @now ~U[2026-12-19 12:00:00Z]

  setup tags do
    :ok = BezgelorDb.DataCase.checkout_sandbox(tags)
    home = Path.join(System.tmp_dir!(), "client-files-#{System.unique_integer([:positive])}")
    previous = System.get_env("XDG_DATA_HOME")
    System.put_env("XDG_DATA_HOME", home)

    on_exit(fn ->
      if previous,
        do: System.put_env("XDG_DATA_HOME", previous),
        else: System.delete_env("XDG_DATA_HOME")

      File.rm_rf!(home)
    end)

    :ok
  end

  # A kept report of `days` days ago, named as the plug names it. Returns its folder's name.
  defp report(hash, days, n \\ 1) do
    stamp = @now |> DateTime.add(-days * 86_400, :second) |> Calendar.strftime("%Y%m%dT%H%M%SZ")
    name = Path.join(hash, "#{stamp}-#{n}")
    File.mkdir_p!(path(name))

    for file <- ~w(id.txt info.txt dump.dmp log.txt),
        do: File.write!(Path.join(path(name), file), "x")

    name
  end

  defp mode(path), do: Bitwise.band(File.stat!(path).mode, 0o777)

  test "a reports' folder that others could open is closed at the start; none is made" do
    start_supervised!({CrashReportRetention, name: :closes_nothing}, id: :none)
    refute File.exists?(ClientFiles.crash_reports_dir())

    File.mkdir_p!(ClientFiles.crash_reports_dir())
    File.chmod!(ClientFiles.crash_reports_dir(), 0o755)
    start_supervised!({CrashReportRetention, name: :closes_the_folder}, id: :open)
    assert mode(ClientFiles.crash_reports_dir()) == 0o700
  end

  defp path(name), do: Path.join(ClientFiles.crash_reports_dir(), name)

  defp row(hash, dirs) do
    {:ok, row} =
      BugReports.create(%{
        account_id: BugReport.client_account_id(),
        source: "client_crash",
        area: "other",
        description: "Client crash",
        context: %{
          "client_crash" => %{
            "hash" => hash,
            "reports" => length(dirs),
            "dirs" => dirs,
            "type" => "FatalError"
          }
        }
      })

    row
  end

  test "a report of 89 days stays, one of 91 days goes, and so does the folder of a crash without reports" do
    young = report("AA", 89)
    old = report("AA", 91)
    alone = report("BB", 91)

    assert CrashReportRetention.purge(@now) == %{deleted: 2, failed: 0}

    assert File.ls!(path(young)) |> length() == 4
    refute File.exists?(path(old))
    refute File.exists?(path(alone))
    assert File.ls!(ClientFiles.crash_reports_dir()) == ["AA"]
    assert CrashReportRetention.purge(@now) == %{deleted: 0, failed: 0}
  end

  test "a report that cannot be deleted is logged, does not stop the rest, and goes the next time" do
    stuck = report("AA", 95)
    others = [report("AA", 94, 2), report("ZZ", 93)]
    rm_rf = fn dir -> if dir == path(stuck), do: {:error, :eacces, dir}, else: File.rm_rf(dir) end

    log =
      capture_log(fn ->
        assert CrashReportRetention.purge(@now, rm_rf) == %{deleted: 2, failed: 1}
      end)

    assert log =~ "could not delete the old report #{stuck}: permission denied"
    assert File.exists?(path(stuck))
    for other <- others, do: refute(File.exists?(path(other)))

    assert CrashReportRetention.purge(@now) == %{deleted: 1, failed: 0}
    refute File.exists?(path(stuck))
  end

  test "the bug report loses the old folders' names and keeps the rest" do
    young = report("AA", 10)
    old = report("AA", 91)
    row = row("AA", [old, young])
    gone = row("BB", ["BB/20200101T000000Z-7"])
    other = row("CC", [report("CC", 1)])

    CrashReportRetention.purge(@now)

    crash = Repo.reload!(row).context["client_crash"]
    assert crash == %{"hash" => "AA", "reports" => 2, "dirs" => [young], "type" => "FatalError"}
    assert Repo.reload!(gone).context["client_crash"]["dirs"] == []
    assert Repo.reload!(other).context == other.context
  end

  test "a folder with another name goes by its own time" do
    dir = path("AA/by-hand")
    File.mkdir_p!(dir)
    File.touch!(dir, DateTime.to_unix(DateTime.add(@now, -89 * 86_400, :second)))
    assert CrashReportRetention.purge(@now) == %{deleted: 0, failed: 0}
    File.touch!(dir, DateTime.to_unix(DateTime.add(@now, -91 * 86_400, :second)))
    assert CrashReportRetention.purge(@now) == %{deleted: 1, failed: 0}
  end

  test "without the crash reports' folder there is nothing to do" do
    assert capture_log(fn ->
             assert CrashReportRetention.purge(@now) == %{deleted: 0, failed: 0}
           end) == ""
  end

  test "it runs by itself: in the website's supervision tree, and at its first time" do
    assert Enum.any?(
             Supervisor.which_children(BezgelorPortal.Supervisor),
             &match?({CrashReportRetention, pid, _, _} when is_pid(pid), &1)
           )

    old = report("AA", 4_000)

    start_supervised!({CrashReportRetention, name: :crash_report_retention_test, first_ms: 0},
      id: :test_retention
    )

    assert Enum.find_value(1..250, fn _ -> not File.exists?(path(old)) || Process.sleep(20) != :ok end)
  end
end
