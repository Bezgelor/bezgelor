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

  # The folders kept, `<hash>/<report>`.
  defp kept do
    root = ClientFiles.crash_reports_dir()
    for path <- Path.wildcard(Path.join(root, "*/*")), do: Path.relative_to(path, root)
  end

  defp keep(dir, opts, bytes \\ 4),
    do: CrashReportRetention.keep(dir, [{"id.txt", String.duplicate("n", bytes)}], opts)

  test "in a full store the oldest report of the most frequent crash makes room, and its name is forgotten" do
    frequent = [oldest | younger] = for days <- [30, 20, 10], do: report("AA", days)
    row = row("AA", frequent)
    # Older than all of them, but of rarer crashes.
    rare = [report("BB", 80), report("CC", 70), report("CC", 60)]

    assert keep("DD/new", max_reports: 6) == :ok
    assert Enum.sort(kept()) == Enum.sort(["DD/new" | younger ++ rare])
    assert File.read!(path("DD/new/id.txt")) == "nnnn"

    crash = Repo.reload!(row).context["client_crash"]
    assert {crash["dirs"], crash["reports"]} == {younger, 3}
    refute oldest in kept()
  end

  test "a store with room left deletes nothing" do
    old = for days <- [30, 20, 10], do: report("AA", days)
    assert keep("AA/new", max_reports: 4, max_bytes: 16) == :ok
    assert Enum.sort(kept()) == Enum.sort(["AA/new" | old])
  end

  test "whether it may make room is asked only when something would go, and a no deletes nothing" do
    old = for days <- [30, 20, 10], do: report("AA", days)
    asked = fn reports -> send(self(), {:asked, reports}) && false end

    assert keep("AA/first", max_reports: 4, may_make_room: asked) == :ok
    refute_received {:asked, _}
    assert keep("AA/second", max_reports: 4, may_make_room: asked) == :refused
    assert_received {:asked, 1}
    assert Enum.sort(kept()) == Enum.sort(["AA/first" | old])
  end

  test "of two crashes with as many reports the one with the oldest report gives it" do
    [a1, a2, b1, b2] = [report("AA", 20), report("AA", 10), report("BB", 40), report("BB", 5)]
    assert keep("CC/new", max_reports: 4) == :ok
    assert Enum.sort(kept()) == Enum.sort(["CC/new", a1, a2, b2])
    refute File.exists?(path(b1))
  end

  test "the last report of a crash is never deleted: the new one is not kept" do
    old = [report("AA", 80), report("BB", 70)]
    assert keep("CC/new", max_reports: 2) == :full
    assert keep("AA/new", max_reports: 2) == :full
    assert Enum.sort(kept()) == Enum.sort(old)
  end

  test "for its size as many go as it needs and no more, and none when that would not be enough" do
    # Four bytes each.
    old = [a1, a2 | rest] = for days <- [50, 40, 30, 20], do: report("AA", days)
    other = report("BB", 80)

    assert keep("CC/large", [max_bytes: 20], 13) == :full
    assert Enum.sort(kept()) == Enum.sort([other | old])

    assert keep("CC/new", [max_bytes: 20], 8) == :ok
    assert Enum.sort(kept()) == Enum.sort(["CC/new", other | rest])
    for gone <- [a1, a2], do: refute(File.exists?(path(gone)))
  end

  test "after each deletion the most frequent crash is worked out again" do
    [_, a2, a3] = for days <- [50, 40, 30], do: report("AA", days)
    [_, b2, b3] = for days <- [45, 35, 25], do: report("BB", days)
    assert keep("CC/new", [max_bytes: 24], 8) == :ok
    assert Enum.sort(kept()) == Enum.sort(["CC/new", a2, a3, b2, b3])
  end

  test "a report whose going would not have been needed stays" do
    small = for days <- [50, 40, 30], do: report("AA", days)
    [large, other] = for days <- [20, 10], do: report("BB", days)
    File.write!(Path.join(path(large), "dump.dmp"), String.duplicate("x", 100))

    # The order is two small ones, then the large one, which alone is enough.
    assert keep("CC/new", [max_bytes: 150], 80) == :ok
    assert Enum.sort(kept()) == Enum.sort(["CC/new", other | small])
  end

  # The mover that cannot move the reports `stuck`.
  defp unless_stuck(stuck) do
    stuck = Enum.map(stuck, &path/1)
    fn from, to -> if from in stuck, do: {:error, :eacces}, else: File.rename(from, to) end
  end

  test "one that cannot be moved stays whole and is passed over for the next" do
    [stuck, second, third] = for days <- [30, 20, 10], do: report("AA", days)

    log =
      capture_log(fn ->
        assert keep("BB/new", max_reports: 3, rename: unless_stuck([stuck])) == :ok
      end)

    assert log =~ "could not make room with #{stuck}: permission denied"
    assert Enum.sort(kept()) == Enum.sort(["BB/new", stuck, third])
    assert length(File.ls!(path(stuck))) == 4
    refute File.exists?(path(second))
    refute File.exists?(path(".removed"))
  end

  test "after three that cannot be moved no more are tried, and the new one is not kept" do
    old = for days <- 20..11//-1, do: report("AA", days)

    log =
      capture_log(fn ->
        assert keep("BB/new", max_reports: 10, rename: unless_stuck(old)) == :full
      end)

    assert length(String.split(log, "could not make room")) == 4
    assert Enum.sort(kept()) == Enum.sort(old)
    for report <- old, do: assert(length(File.ls!(path(report))) == 4)
  end

  test "one that cannot be moved leaves the others that were to go in their place" do
    [first, stuck, third] = old = for days <- [30, 20, 10], do: report("AA", days)
    opts = [max_bytes: 12, rename: unless_stuck([stuck, third])]

    # Two have to go. The first can be moved, and neither of the others.
    capture_log(fn -> assert keep("BB/new", opts, 8) == :full end)
    assert Enum.sort(kept()) == Enum.sort(old)
    for report <- [first, third], do: assert(length(File.ls!(path(report))) == 4)
    refute File.exists?(path(".removed"))
  end

  test "whether more may go than it first asked for is asked again, and a no deletes nothing" do
    large = report("AA", 40)
    File.write!(Path.join(path(large), "dump.dmp"), String.duplicate("x", 96))
    small = for days <- 30..1//-1, do: report("AA", days)
    test = self()

    asked = fn allowed ->
      fn reports ->
        send(test, {:asked, reports})
        reports <= allowed
      end
    end

    opts = [max_bytes: 230, rename: unless_stuck([large])]

    # The large one alone would be enough; without it 25 small ones go, 24 more than it asked for.
    capture_log(fn ->
      assert keep("BB/new", [may_make_room: asked.(10)] ++ opts, 110) == :refused
    end)

    assert_received {:asked, 1}
    assert_received {:asked, 24}
    assert Enum.sort(kept()) == Enum.sort([large | small])

    capture_log(fn -> assert keep("BB/new", [may_make_room: asked.(24)] ++ opts, 110) == :ok end)
    assert Enum.sort(kept()) == Enum.sort(["BB/new", large | Enum.drop(small, 25)])
  end

  test "one that could not be deleted still counts, and no other goes until it is gone" do
    [first | others] = for days <- [30, 20, 10], do: report("AA", days)
    row = row("AA", [first | others])
    cannot = fn dir -> {:error, :eacces, dir} end
    left = ".removed/" <> String.replace(first, "/", "-")

    log = capture_log(fn -> assert keep("BB/new", max_reports: 3, rm_rf: cannot) == :full end)
    assert log =~ "could not delete the old report #{left}: permission denied"
    assert Repo.reload!(row).context["client_crash"]["dirs"] == others

    # The store is still full, and no second one is moved out.
    capture_log(fn -> assert keep("BB/new", max_reports: 3, rm_rf: cannot) == :full end)
    assert Enum.sort(kept()) == Enum.sort(others)
    assert length(File.ls!(path(left))) == 4

    # Once it can be deleted its place is free, and nothing else goes for the new one.
    assert keep("BB/new", max_reports: 3) == :ok
    assert Enum.sort(kept()) == Enum.sort(["BB/new" | others])
    refute File.exists?(path(".removed"))
  end

  # As a server that stopped after the move leaves it.
  defp move_out(report) do
    File.mkdir_p!(path(".removed"))
    File.rename!(path(report), path(".removed/" <> String.replace(report, "/", "-")))
  end

  test "what a stopped server left on its way out is deleted by the next daily run, whatever its age" do
    [young, left] = [report("AA", 1), report("AA", 2)]
    row = row("AA", [left, young])
    move_out(left)
    assert CrashReportRetention.purge(@now) == %{deleted: 1, failed: 0}
    assert kept() == [young]
    refute File.exists?(path(".removed"))
    assert Repo.reload!(row).context["client_crash"]["dirs"] == [young]
  end

  test "a new report also clears what a stopped server left on its way out" do
    [young, left] = [report("AA", 1), report("AA", 2)]
    row = row("AA", [left, young])
    move_out(left)
    assert keep("AA/new", max_reports: 2) == :ok
    assert Enum.sort(kept()) == Enum.sort(["AA/new", young])
    refute File.exists?(path(".removed"))
    assert Repo.reload!(row).context["client_crash"]["dirs"] == [young]
  end

  test "one that cannot be moved back is named in the log, and the new one is not kept" do
    [first, stuck, _third] = for days <- [30, 20, 10], do: report("AA", days)
    [first_path, stuck_path] = Enum.map([first, stuck], &path/1)

    rename = fn from, to ->
      if from == stuck_path or to == first_path,
        do: {:error, :eacces},
        else: File.rename(from, to)
    end

    log =
      capture_log(fn -> assert keep("BB/new", [max_bytes: 12, rename: rename], 8) == :full end)

    assert log =~ "could not make room with #{stuck}: permission denied"
    assert log =~ "could not move #{first} back: permission denied"
  end

  test "while the old reports are deleted a new one waits, and finds the room they leave" do
    old = report("BB", 95)
    younger = for days <- [50, 40], do: report("AA", days)
    test = self()

    rm_rf = fn dir ->
      send(test, :deleting)
      Process.sleep(200)
      File.rm_rf(dir)
    end

    purge = Task.async(fn -> CrashReportRetention.purge(@now, rm_rf) end)
    assert_receive :deleting, 5_000
    assert keep("AA/new", max_reports: 3) == :ok
    assert Task.await(purge) == %{deleted: 1, failed: 0}
    assert Enum.sort(kept()) == Enum.sort(["AA/new" | younger])
    refute File.exists?(path(old))
  end

  # Each move takes a while, so that without the lock both would count the same full store.
  test "two uploads at once delete one report each" do
    old = for days <- 60..51//-1, do: report("AA", days)

    rename = fn from, to ->
      Process.sleep(100)
      File.rename(from, to)
    end

    results =
      ["BB/new", "CC/new"]
      |> Enum.map(&Task.async(fn -> keep(&1, max_reports: 10, rename: rename) end))
      |> Task.await_many(10_000)

    assert results == [:ok, :ok]
    assert Enum.sort(kept()) == Enum.sort(["BB/new", "CC/new" | Enum.drop(old, 2)])
  end

  test "from four fifths of a limit on, one line in the log says so, once a day" do
    server = start_supervised!({CrashReportRetention, name: :says_the_level}, id: :says_the_level)
    lines = fn log -> length(String.split(log, "nearly full")) - 1 end

    level = fn reports, bytes, hours ->
      log =
        capture_log(fn ->
          CrashReportRetention.note_level(server, reports, bytes, {10, 100}, :timer.hours(hours))
          :sys.get_state(server)
        end)

      lines.(log)
    end

    assert level.(7, 79, 0) == 0
    assert level.(8, 0, 1) == 1
    assert level.(10, 100, 24) == 0
    assert level.(0, 80, 25) == 1
    assert level.(9, 90, 26) == 0

    # A kept report tells it; one below the level does not.
    server = start_supervised!({CrashReportRetention, name: :is_told}, id: :is_told)

    told = fn dir ->
      log =
        capture_log(fn ->
          assert keep(dir, max_reports: 5, server: server) == :ok
          :sys.get_state(server)
        end)

      lines.(log)
    end

    assert for(n <- 1..5, do: told.("AA/#{n}")) == [0, 0, 0, 1, 0]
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
