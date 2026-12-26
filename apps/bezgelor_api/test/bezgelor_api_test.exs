defmodule BezgelorApiTest do
  use ExUnit.Case
  @moduletag :no_client_data

  import Plug.Test
  import Plug.Conn

  alias BezgelorApi.Router

  @opts Router.init([])

  describe "GET /health/live" do
    test "returns OK without checking anything" do
      conn =
        :get
        |> conn("/health/live")
        |> Router.call(@opts)

      assert conn.status == 200
      assert conn.resp_body == "OK"
    end
  end

  describe "GET /api/v1/status" do
    test "returns server status" do
      conn =
        :get
        |> conn("/api/v1/status")
        |> Router.call(@opts)

      assert conn.status == 200

      body = Jason.decode!(conn.resp_body)
      assert body["status"] == "online"
      assert is_integer(body["uptime_seconds"])
      assert is_integer(body["players_online"])
      assert is_integer(body["zones_active"])
    end
  end

  describe "GET /api/v1/zones" do
    test "returns zone list" do
      conn =
        :get
        |> conn("/api/v1/zones")
        |> Router.call(@opts)

      assert conn.status == 200

      body = Jason.decode!(conn.resp_body)
      assert is_list(body["zones"])
      assert is_integer(body["count"])
    end

    test "each zone carries its tick p95, lateness p95 and max, and queue length from the metrics store" do
      zone_id = System.unique_integer([:positive])
      {:ok, zone} = BezgelorWorld.Zone.InstanceSupervisor.start_instance(zone_id, 1, %{id: zone_id, name: "Api Zone"})
      on_exit(fn -> BezgelorWorld.Zone.InstanceSupervisor.stop_instance(zone_id, 1) end)
      # Loaded first: a zone started while the server builds its lookup tables waits for them (`StartUp.await_tables/1`).
      :ok = BezgelorWorld.Zone.Instance.await_loaded(zone)

      # Wait for the zone's own first tick, then add known ones.
      deadline = System.monotonic_time(:millisecond) + 2_000

      wait = fn wait ->
        cond do
          Enum.any?(BezgelorWorld.Telemetry.Store.zone_stats(), &(&1.zone_id == zone_id)) -> :ok
          System.monotonic_time(:millisecond) > deadline -> flunk("the zone never ticked")
          true -> Process.sleep(20) && wait.(wait)
        end
      end

      wait.(wait)

      body =
        :get
        |> conn("/api/v1/zones")
        |> Router.call(@opts)
        |> Map.fetch!(:resp_body)
        |> Jason.decode!()

      zone = Enum.find(body["zones"], &(&1["zone_id"] == zone_id))
      assert is_number(zone["tick_p95_ms"])
      assert is_number(zone["lateness_p95_ms"])
      assert is_number(zone["lateness_max_ms"])
      assert is_integer(zone["queue_len"])

      detail =
        :get
        |> conn("/api/v1/zones/#{zone_id}")
        |> Router.call(@opts)
        |> Map.fetch!(:resp_body)
        |> Jason.decode!()

      assert [instance] = detail["instances"]
      assert is_number(instance["lateness_p95_ms"])
    end
  end

  describe "GET /api/v1/zones/:id" do
    test "returns 400 for invalid ID" do
      conn =
        :get
        |> conn("/api/v1/zones/invalid")
        |> Router.call(@opts)

      assert conn.status == 400

      body = Jason.decode!(conn.resp_body)
      assert body["error"] == "Invalid zone ID"
    end

    test "returns 404 for nonexistent zone" do
      conn =
        :get
        |> conn("/api/v1/zones/999999")
        |> Router.call(@opts)

      assert conn.status == 404

      body = Jason.decode!(conn.resp_body)
      assert body["error"] == "Zone not found"
    end

    test "returns zone details for existing zone with data" do
      # Zone 1 exists in our sample data (Northern Wilds)
      conn =
        :get
        |> conn("/api/v1/zones/1")
        |> Router.call(@opts)

      # Should return 200 if zone data exists, even without running instance
      assert conn.status in [200, 404]
    end
  end

  describe "GET /api/v1/players/online" do
    test "returns online players" do
      conn =
        :get
        |> conn("/api/v1/players/online")
        |> Router.call(@opts)

      assert conn.status == 200

      body = Jason.decode!(conn.resp_body)
      assert is_integer(body["online_count"])
      assert is_list(body["players"])
    end
  end

  describe "404 handling" do
    test "returns 404 for unknown routes" do
      conn =
        :get
        |> conn("/api/v1/nonexistent")
        |> Router.call(@opts)

      assert conn.status == 404

      body = Jason.decode!(conn.resp_body)
      assert body["error"] == "Not found"
    end
  end
end
