defmodule BezgelorApi.HealthTest do
  @moduledoc "GET /health: listeners, database, zones, alerts (foundation F9)."
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  import Plug.Test

  alias BezgelorApi.{Health, Router}
  alias BezgelorWorld.Telemetry.{Abuse, Alerts, Store}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @opts Router.init([])

  defp get_health do
    conn = :get |> conn("/health") |> Router.call(@opts)
    {conn, Jason.decode!(conn.resp_body)}
  end

  setup do
    Store.reset()
    # Other tests of this app open more than 30 connections from one address within a minute, and the
    # alarm for that would still be on here: the report would rightly say "degraded".
    Abuse.reset()
    Alerts.check_now()
    :ok
  end

  test "reports ok with the database up, servers disabled in test and no zones" do
    {conn, body} = get_health()

    assert conn.status == 200
    assert ["application/json" <> _] = Plug.Conn.get_resp_header(conn, "content-type")
    assert body["status"] == "ok"
    assert is_integer(body["uptime_seconds"])

    assert body["database"]["status"] == "up"
    assert is_integer(body["database"]["latency_ms"])

    for name <- ~w(auth realm world) do
      assert body["listeners"][name]["status"] == "disabled"
    end

    assert body["zones"]["count"] == 0
    assert body["zones"]["stalled"] == []

    # Which server instance answers (docs/design/instances.md).
    assert body["realm"]["id"] == BezgelorCore.Realm.id()
    assert body["realm"]["name"] == BezgelorCore.Realm.display_name()
    assert body["alerts"] == []

    # The build the server runs from (BezgelorCore.Build).
    assert body["build"] == BezgelorCore.Build.id()
    assert is_binary(body["build"]) and body["build"] != ""
  end

  test "the build key shows BEZGELOR_BUILD when it is set" do
    System.put_env("BEZGELOR_BUILD", "health-build-1")
    BezgelorCore.Build.reset()

    on_exit(fn ->
      System.delete_env("BEZGELOR_BUILD")
      BezgelorCore.Build.reset()
    end)

    {_conn, body} = get_health()
    assert body["build"] == "health-build-1"
  end

  test "counts running zones and reports the tick numbers" do
    zone_id = System.unique_integer([:positive])
    {:ok, zone} = InstanceSupervisor.start_instance(zone_id, 1, %{id: zone_id, name: "Health Zone"})
    on_exit(fn -> InstanceSupervisor.stop_instance(zone_id, 1) end)
    # Loaded first: a zone started while the server builds its lookup tables waits for them (`StartUp.await_tables/1`).
    :ok = Instance.await_loaded(zone)

    # Wait for the zone's first tick to be recorded.
    deadline = System.monotonic_time(:millisecond) + 2_000
    wait = fn wait ->
      cond do
        Enum.any?(Store.zone_stats(), &(&1.zone_id == zone_id)) -> :ok
        System.monotonic_time(:millisecond) > deadline -> flunk("the zone never ticked")
        true -> Process.sleep(20) && wait.(wait)
      end
    end

    wait.(wait)

    {conn, body} = get_health()
    assert conn.status == 200
    assert body["zones"]["count"] >= 1
    assert is_number(body["zones"]["tick_p95_ms"])
    assert is_number(body["zones"]["tick_lag_ms"])
    assert is_number(body["zones"]["lateness_p95_ms"])
    assert body["zones"]["stalled"] == []
  end

  test "a stalled zone makes the report degraded (still 200)" do
    zone_id = System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(zone_id, 1, %{id: zone_id, name: "Stalled Zone"})
    on_exit(fn -> InstanceSupervisor.stop_instance(zone_id, 1) end)

    # A tick record that is 60 s old while its process is alive.
    :telemetry.execute([:bezgelor, :zone, :tick, :stop], %{duration: 1}, %{zone_id: zone_id, instance_id: 1})
    [{key, z}] = :ets.lookup(:bezgelor_metrics_zones, {zone_id, 1}) |> Enum.map(&{elem(&1, 0), elem(&1, 1)})
    :ets.insert(:bezgelor_metrics_zones, {key, %{z | updated_ms: z.updated_ms - 60_000}})

    {conn, body} = get_health()
    assert conn.status == 200
    assert body["status"] == "degraded"
    assert "#{zone_id}/1" in body["zones"]["stalled"]
  end

  describe "status/4" do
    @up %{status: "up"}
    @ok_listeners %{world: %{status: "up"}, auth: %{status: "disabled"}}
    @quiet %{stalled: []}

    test "down when the database or an enabled listener is down" do
      assert Health.status(@ok_listeners, %{status: "down"}, @quiet, []) == "down"
      assert Health.status(%{world: %{status: "down"}}, @up, @quiet, []) == "down"
      assert Health.http_status(%{status: "down"}) == 503
    end

    test "degraded with an alert or a stalled zone; ok otherwise" do
      assert Health.status(@ok_listeners, @up, @quiet, [%{rule: :script_errors}]) == "degraded"
      assert Health.status(@ok_listeners, @up, %{stalled: ["1/1"]}, []) == "degraded"
      assert Health.status(@ok_listeners, @up, @quiet, []) == "ok"
      assert Health.http_status(%{status: "degraded"}) == 200
    end
  end

  describe "warming up" do
    @zones %{count: 3, warming: 2, stalled: []}

    test "starting inside the window while a zone has not ticked; nil once all have or past the cap" do
      assert %{zones: 3, warming: 2, uptime_seconds: 30, window_seconds: 90} = Health.warmup(@zones, 30, 90)
      assert Health.warmup(%{@zones | warming: 0}, 30, 90) == nil
      # The cap: 90 s is the end of the window whatever the zones have done.
      assert Health.warmup(@zones, 89, 90) != nil
      assert Health.warmup(@zones, 90, 90) == nil
      assert Health.warmup(@zones, 500, 90) == nil
    end

    test "no running zone yet counts as warming, until the cap" do
      assert %{zones: 0, warming: 1} = Health.warmup(%{count: 0, warming: 0, stalled: []}, 5, 90)
      assert Health.warmup(%{count: 0, warming: 0, stalled: []}, 95, 90) == nil
    end

    test "a window of 0 turns it off" do
      assert Health.warmup(@zones, 0, 0) == nil
    end

    test "the status is starting only when nothing is wrong; a fault shows as ever" do
      up = %{status: "up"}
      listeners = %{world: %{status: "up"}, auth: %{status: "disabled"}}
      quiet = %{stalled: []}

      assert Health.status(listeners, up, quiet, [], true) == "starting"
      assert Health.status(listeners, up, quiet, [], false) == "ok"
      assert Health.status(listeners, %{status: "down"}, quiet, [], true) == "down"
      assert Health.status(%{world: %{status: "down"}}, up, quiet, [], true) == "down"
      assert Health.status(listeners, up, %{stalled: ["1/1"]}, [], true) == "degraded"
      assert Health.status(listeners, up, quiet, [%{rule: :write_behind_lag}], true) == "degraded"
    end

    test "the report says starting with the warm-up block, and keeps the old keys" do
      Application.put_env(:bezgelor_api, :health_warmup, window_s: 3_600)
      on_exit(fn -> Application.put_env(:bezgelor_api, :health_warmup, window_s: 0) end)

      {conn, body} = get_health()
      assert conn.status == 200
      assert body["status"] == "starting"
      assert %{"zones" => 0, "warming" => 1, "window_seconds" => 3_600} = body["warmup"]
      assert body["warmup_alerts"] == []
      # What a reader of the report already had.
      for key <- ~w(realm build uptime_seconds listeners database zones write_behind alerts) do
        assert Map.has_key?(body, key), key
      end
    end

    test "the zone alerts of a warm-up are listed apart; every other alert stays" do
      alerts = [
        %{rule: :zone_tick_missed, severity: :warning, message: "zone 1/1: a tick started 900 ms late"},
        %{rule: :zone_tick_lateness, severity: :warning, message: "zone 2/1: lateness"},
        %{rule: :zone_tick_p95, severity: :warning, message: "zone 3/1: tick p95"},
        %{rule: :zone_queue, severity: :warning, message: "zone 4/1: queue"},
        %{rule: :zone_stalled, severity: :critical, message: "zone 5/1: no tick for 9 s"},
        %{rule: :write_behind_lag, severity: :warning, message: "saving lags"},
        %{rule: :script_errors, severity: :warning, message: "script errors"}
      ]

      {apart, kept} = Health.split_warmup(alerts)
      assert Enum.map(apart, & &1.rule) == [:zone_tick_missed, :zone_tick_lateness, :zone_tick_p95, :zone_queue]
      assert Enum.map(kept, & &1.rule) == [:zone_stalled, :write_behind_lag, :script_errors]
    end
  end

  test "saving player progress: the queue and dropped writes; a dropped write degrades the report" do
    BezgelorDb.WriteBehind.Stats.reset()

    on_exit(fn ->
      BezgelorDb.WriteBehind.Stats.reset()
      Alerts.check_now()
    end)

    Alerts.check_now()
    {_conn, body} = get_health()

    assert %{"queued" => 0, "oldest_ms" => 0, "dropped" => 0, "retried" => 0} =
             body["write_behind"]

    assert is_integer(body["write_behind"]["lag_p95_ms"])

    :telemetry.execute([:bezgelor_db, :write_behind, :dropped], %{count: 1}, %{
      character_id: 42,
      what: "inventory (1 changes)",
      tag: :inventory,
      reason: :disk_full
    })

    Alerts.check_now()
    {conn, body} = get_health()

    assert conn.status == 200
    assert body["status"] == "degraded"
    assert body["write_behind"]["dropped"] == 1
    assert [alert] = Enum.filter(body["alerts"], &(&1["rule"] == "write_behind_dropped"))
    assert alert["message"] =~ "inventory (1 changes) for character 42: :disk_full"
  end

  test "an unreachable database gives 503" do
    Application.put_env(:bezgelor_api, :db_check, fn -> {:error, %RuntimeError{message: "connection refused"}} end)
    on_exit(fn -> Application.delete_env(:bezgelor_api, :db_check) end)

    {conn, body} = get_health()

    assert conn.status == 503
    assert body["status"] == "down"
    assert body["database"]["status"] == "down"
    assert body["database"]["error"] =~ "connection refused"
  end

  test "a database that does not answer in time is down" do
    Application.put_env(:bezgelor_api, :db_check, fn -> Process.sleep(:infinity) end)
    on_exit(fn -> Application.delete_env(:bezgelor_api, :db_check) end)

    {conn, body} = get_health()

    assert conn.status == 503
    assert body["database"]["error"] == "timeout"
  end
end
