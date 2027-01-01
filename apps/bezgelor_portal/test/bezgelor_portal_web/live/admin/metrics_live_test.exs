defmodule BezgelorPortalWeb.Admin.MetricsLiveTest do
  @moduledoc "The /admin/metrics page, its permission, the dashboard alert banner and LiveDashboard (foundation F9)."
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  @moduletag permissions: ["server.view_metrics"]

  alias BezgelorWorld.Telemetry.{Alerts, Store}

  defp tick(zone_id, ms, extra \\ %{}) do
    :telemetry.execute(
      [:bezgelor, :zone, :tick, :stop],
      %{duration: System.convert_time_unit(ms, :millisecond, :native)},
      Map.merge(%{zone_id: zone_id, instance_id: 1, players: 2, creatures: 30, queue_len: 1}, extra)
    )
  end

  setup do
    Store.reset()
    on_exit(fn -> Store.reset() end)
    :ok
  end

  test "renders the stats, the charts and the counters before any data", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/admin/metrics")

    assert html =~ "Server Metrics"
    assert html =~ "Players online"
    assert html =~ "chart-tick-p95"
    assert html =~ "Zone tick p95"
    assert html =~ "chart-connections"
    assert html =~ "chart-memory"
    assert html =~ "No zone instance has ticked yet"
    assert html =~ "Unhandled spell effects"
    assert html =~ ~s(href="/admin/dashboard")
  end

  describe "the feed of runs" do
    setup do
      before = Application.get_all_env(:bezgelor_runs)
      Application.put_env(:bezgelor_runs, :key, "a-key-that-only-this-test-knows")
      Bezgelor.Runs.init_switches()

      on_exit(fn ->
        Application.delete_env(:bezgelor_runs, :key)
        Application.put_all_env(bezgelor_runs: before)
        Bezgelor.Runs.init_switches()
      end)
    end

    test "are not mentioned where the feed is not set up", %{conn: conn} do
      Application.delete_env(:bezgelor_runs, :key)
      {:ok, view, _html} = live(conn, ~p"/admin/metrics")
      refute has_element?(view, "#run-feed")
    end

    test "without the permission there is no switch, and none by hand", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/metrics")
      # (the feed's processes do not run in this test)
      assert has_element?(view, "#run-feed-state", "does not answer")
      refute has_element?(view, "#run-feed button")

      assert render_click(view, "run_feed_switch", %{"part" => "all", "on" => "false"}) =~ "restart_zones"
      assert Bezgelor.Runs.on?()
    end

    @tag permissions: ["server.view_metrics", "server.restart_zones"]
    test "are switched off and on, and the audit log knows who did it", %{conn: conn, admin: admin} do
      {:ok, view, _html} = live(conn, ~p"/admin/metrics")
      view |> element("#run-feed-switch-world_bosses", "Turn off") |> render_click()
      refute Bezgelor.Runs.world_bosses?()
      assert Bezgelor.Runs.on?()
      view |> element("#run-feed-switch-all", "Turn off") |> render_click()
      refute Bezgelor.Runs.on?()
      view |> element("#run-feed-switch-all", "Turn on") |> render_click()
      assert Bezgelor.Runs.on?()

      import Ecto.Query

      entries =
        BezgelorDb.Repo.all(
          from(e in BezgelorDb.Schema.AdminAuditLog, where: e.action == "run_feed.switch", order_by: e.id)
        )

      assert Enum.map(entries, &{&1.details["part"], &1.details["on"]}) ==
               [{"world_bosses", false}, {"all", false}, {"all", true}]

      assert Enum.all?(entries, &(&1.admin_account_id == admin.id))
    end
  end

  test "shows a zone's tick times and population, and charts them", %{conn: conn} do
    for ms <- [3, 4, 5, 6, 50], do: tick(8_801, ms)
    Store.sample_now()
    Process.sleep(5)
    for ms <- [3, 4], do: tick(8_801, ms)
    Store.sample_now()

    {:ok, view, html} = live(conn, ~p"/admin/metrics")

    assert html =~ "zone-8801-1"
    assert has_element?(view, "#zone-8801-1", "30")
    assert html =~ "Zone 8801/1"
    # A line was drawn for the zone in the tick chart.
    assert has_element?(view, "#chart-tick-p95 polyline")
    # The alert threshold line is dashed.
    assert has_element?(view, "#chart-tick-p95 line[stroke-dasharray]")
  end

  test "shows a zone's tick lateness in its row and charts it", %{conn: conn} do
    for ms <- [3, 4, 5, 6, 50], do: tick(8_802, 2, %{lateness_us: ms * 1_000})
    Store.sample_now()
    Process.sleep(5)
    tick(8_802, 2, %{lateness_us: 180_000})
    Store.sample_now()

    {:ok, view, html} = live(conn, ~p"/admin/metrics")

    assert html =~ "Zone tick lateness p95"
    assert has_element?(view, "#zones-table th", "Late p95")
    assert has_element?(view, "#zone-8802-1 .lateness-p95", "180 ms")
    assert has_element?(view, "#zone-8802-1 .lateness-max", "180 ms")
    assert has_element?(view, "#chart-tick-lateness polyline")
  end

  test "the counters table lists totals and the page refreshes on the poll", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/metrics")
    refute has_element?(view, "#counter-kills", "7")

    for _ <- 1..7, do: :telemetry.execute([:bezgelor, :combat, :kill], %{count: 1}, %{zone_id: 1})
    Store.sample_now()
    send(view.pid, :refresh)

    assert has_element?(view, "#counter-kills", "7")
  end

  # The periodic alert check publishes a fresh snapshot even when there are no alerts.
  # Keep this snapshot stable for both the HTTP render and the connected mount.
  defp show_alert(alert) do
    writer = Process.whereis(Alerts)
    # Register first so even a late suspension is paired with a resume.
    # ExUnit runs the snapshot cleanup below before this callback.
    on_exit(fn ->
      if Process.alive?(writer), do: :sys.resume(writer)
    end)

    :ok = :sys.suspend(writer)
    previous = Alerts.active()

    on_exit(fn ->
      if Process.alive?(writer), do: :ets.insert(:bezgelor_alerts, {:active, previous})
    end)

    :ets.insert(:bezgelor_alerts, {:active, [alert]})
  end

  test "active alerts show as a banner", %{conn: conn} do
    show_alert(%{
      id: :x,
      rule: :zone_tick_p95,
      severity: :warning,
      message: "zone 3/1: tick p95 180.0 ms exceeds 125 ms",
      since: 0
    })

    {:ok, view, _html} = live(conn, ~p"/admin/metrics")
    assert has_element?(view, "#alert-banner", "zone 3/1: tick p95 180.0 ms")

    # ... and on the admin dashboard.
    {:ok, dash, _html} = live(conn, ~p"/admin")
    assert has_element?(dash, "#alert-banner", "tick p95 180.0 ms")
  end

  describe "permissions" do
    @tag permissions: ["server.view_logs"]
    test "an admin without server.view_metrics is sent back to the admin dashboard", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/admin", flash: flash}}} = live(conn, ~p"/admin/metrics")
      assert flash["error"] =~ "server.view_metrics"
    end

    @tag permissions: ["server.view_logs"]
    test "the admin dashboard shows no alerts without the permission", %{conn: conn} do
      show_alert(%{
        id: :y,
        rule: :script_errors,
        severity: :warning,
        message: "script errors: 9.0 per minute exceeds 5",
        since: 0
      })

      {:ok, dash, _html} = live(conn, ~p"/admin")
      refute has_element?(dash, "#alert-banner")
    end

    test "a visitor who is not logged in goes to the login page" do
      conn = Phoenix.ConnTest.build_conn()
      assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/admin/metrics")
    end
  end

  describe "saving player progress" do
    alias BezgelorDb.WriteBehind
    alias BezgelorDb.WriteBehind.Stats

    setup do
      Stats.reset()
      on_exit(fn -> Stats.reset() end)
      :ok
    end

    test "shows the queue, the lag, retries and the last dropped writes", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/admin/metrics")
      assert html =~ "Saving player progress"
      assert has_element?(view, "#writes-queued", "0")
      assert has_element?(view, "#writes-dropped", "0")
      refute has_element?(view, "#write-drops")

      # A character's writer held by a job: its queue shows until the job finishes.
      cid = -System.unique_integer([:positive])
      test = self()

      :ok =
        WriteBehind.enqueue(cid, :inventory, fn ->
          send(test, :holding)
          receive do: (:go -> :ok)
        end)

      :ok = WriteBehind.enqueue(cid, :inventory, fn -> :ok end)
      assert_receive :holding

      for event <- [:retried, :retried] do
        :telemetry.execute([:bezgelor_db, :write_behind, event], %{count: 1}, %{
          character_id: 7,
          what: "x"
        })
      end

      :telemetry.execute([:bezgelor_db, :write_behind, :dropped], %{count: 1}, %{
        character_id: 4242,
        what: "inventory (3 changes)",
        tag: :inventory,
        reason: :disk_full
      })

      send(view.pid, :refresh)
      assert has_element?(view, "#writes-queued", "2")
      assert has_element?(view, "#write-queue-#{cid}", "2")
      assert has_element?(view, "#writes-retried", "2")
      assert has_element?(view, "#writes-dropped", "1")
      assert has_element?(view, "#write-drops", "inventory (3 changes)")
      assert has_element?(view, "#write-drops", ":disk_full")

      [{writer, _}] = Registry.lookup(WriteBehind.registry(), cid)
      send(writer, :go)
      :ok = WriteBehind.flush(cid)
      send(view.pid, :refresh)
      assert has_element?(view, "#writes-queued", "0")
      refute has_element?(view, "#write-queues")
    end
  end

  describe "LiveDashboard (/admin/dashboard)" do
    test "an admin with server.view_metrics gets the dashboard", %{conn: conn} do
      conn = get(conn, "/admin/dashboard/home")
      assert html_response(conn, 200) =~ "LiveDashboard"
    end

    test "the metrics page lists the game server's metrics", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/admin/dashboard/metrics?nav=bezgelor")
      assert html =~ "Metrics"
      assert html =~ "bezgelor"
    end

    test "the Ecto page is configured for the repo", %{conn: conn} do
      conn = get(conn, "/admin/dashboard/ecto_stats")
      assert html_response(conn, 200) =~ "LiveDashboard"
    end

    @tag permissions: ["server.view_logs"]
    test "other admins are redirected", %{conn: conn} do
      conn = get(conn, "/admin/dashboard/home")
      assert redirected_to(conn) == "/admin"
    end

    test "a visitor who is not logged in is redirected to the login page" do
      conn = get(Phoenix.ConnTest.build_conn(), "/admin/dashboard/home")
      assert redirected_to(conn) == "/login"
    end
  end
end
