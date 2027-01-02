defmodule BezgelorPortalWeb.Telemetry.ExporterTest do
  @moduledoc """
  The `/metrics` endpoint (docs/observability.md): what it exports, that no label can grow
  without bound, and that nothing listens unless METRICS_PORT is set.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias Bezgelor.Events
  alias BezgelorPortalWeb.Telemetry.{Buckets, Export, Exporter}
  alias BezgelorWorld.Telemetry.{Abuse, Alerts, Poller}

  @allowed ~w(zone_id server tier channel kind reason match_type result type hook route detector rule)a

  setup do
    sup = :"exporter_#{System.unique_integer([:positive])}"
    name = :"peep_#{System.unique_integer([:positive])}"
    start_supervised!({Exporter, port: 0, name: name, supervisor: sup})
    {:ok, port: Exporter.port(sup), sup: sup}
  end

  defp scrape(port) do
    resp = Req.get!("http://127.0.0.1:#{port}/metrics", retry: false)
    assert resp.status == 200
    resp.body
  end

  # Sample lines: {metric name, %{label => value}, value}.
  defp samples(body) do
    for line <- String.split(body, "\n", trim: true),
        not String.starts_with?(line, "#"),
        [_, name, labels, value] <- [
          Regex.run(~r/^([a-zA-Z_:][a-zA-Z0-9_:]*)(?:\{(.*)\})? (\S+)$/, line)
        ] do
      labels = for [_, k, v] <- Regex.scan(~r/(\w+)="([^"]*)"/, labels), into: %{}, do: {k, v}
      {name, labels, value}
    end
  end

  describe "the exported list" do
    test "no metric carries a label outside the allowed set, and none an instance or a player" do
      metrics = Export.metrics()
      assert metrics != []
      assert Export.allowed_tags() |> Enum.sort() == Enum.sort(@allowed)

      for m <- metrics, tag <- m.tags do
        assert tag in @allowed, "#{inspect(m.name)} carries #{inspect(tag)}"
      end

      refute Enum.any?(
               metrics,
               &Enum.any?(&1.tags, fn t ->
                 t in [:instance_id, :character_name, :character_id, :account_id]
               end)
             )
    end

    test "there is no summary, and every distribution has fixed buckets" do
      metrics = Export.metrics()
      refute Enum.any?(metrics, &match?(%Telemetry.Metrics.Summary{}, &1))

      for %Telemetry.Metrics.Distribution{} = d <- metrics do
        assert d.reporter_options[:peep_bucket_calculator], "#{inspect(d.name)} has no buckets"
      end
    end

    test "the names are unique" do
      names = Enum.map(Export.metrics(), & &1.name)
      assert names == Enum.uniq(names)
    end

    test "the metrics left out of the LiveDashboard list are the ones with per-instance or per-player data" do
      left_out = BezgelorPortalWeb.Telemetry.metrics() |> Export.not_exported() |> Enum.sort()

      assert Enum.all?(left_out, fn name ->
               String.starts_with?(name, "bezgelor.client.") or
                 String.starts_with?(name, "bezgelor.zone.population.") or
                 String.starts_with?(name, "phoenix.")
             end)

      assert "bezgelor.zone.population.players" in left_out
      assert "bezgelor.client.connection.rtt_ms" in left_out
      refute "bezgelor.zone.tick.stop.duration" in left_out
    end

    test "player bots are in it, and what a program asks is never a label" do
      names = Enum.map(Export.metrics(), &Enum.join(&1.name, "."))

      for name <-
            ~w(population.online population.parked asked.count refused.count link.latency_ms),
          do: assert("bezgelor.bot.#{name}" in names)

      for m <- Export.metrics(), do: refute(:intent in m.tags)
    end

    test "export_metrics/0 is the exported list" do
      assert BezgelorPortalWeb.Telemetry.export_metrics() == Export.metrics()
    end
  end

  describe "GET /metrics" do
    test "a zone tick is a histogram with the fixed buckets and no instance label", %{port: port} do
      for ms <- [3, 60, 130, 4000], instance <- [1, 2, 9_001] do
        :telemetry.execute(
          [:bezgelor, :zone, :tick, :stop],
          %{duration: System.convert_time_unit(ms, :millisecond, :native)},
          %{
            zone_id: 51,
            instance_id: instance,
            players: 1,
            creatures: 1,
            queue_len: 0,
            lateness_us: 0
          }
        )
      end

      body = scrape(port)
      assert body =~ "# TYPE bezgelor_zone_tick_duration histogram"
      refute body =~ "instance_id"
      refute body =~ "bezgelor_zone_tick_stop_duration"

      buckets =
        for {"bezgelor_zone_tick_duration_bucket", %{"zone_id" => "51", "le" => le}, v} <-
              samples(body),
            do: {if(le == "+Inf", do: :infinity, else: String.to_float(le)), String.to_integer(v)}

      assert Enum.map(buckets, &elem(&1, 0)) ==
               Enum.map(Buckets.all().zone_tick_ms, &(&1 * 1.0)) ++ [:infinity]

      assert List.last(buckets) == {:infinity, 12}
      # 3 ms is under 5; 60 ms is under 100; 130 ms is under 175; 4,000 ms is past the last bound.
      assert {5.0, 3} in buckets
      assert {100.0, 6} in buckets
      assert {175.0, 9} in buckets
      assert {1000.0, 9} in buckets
    end

    test "every label of every sample is in the allowed set", %{port: port} do
      :telemetry.execute([:bezgelor, :combat, :cast], %{count: 1}, %{
        zone_id: 7,
        character_id: 123,
        instance_id: 5
      })

      :telemetry.execute([:bezgelor, :session, :login], %{count: 1}, %{
        server: :auth,
        account_id: 9,
        character_name: "Zed"
      })

      :telemetry.execute([:bezgelor, :client, :connection], %{rtt_ms: 40, entity_count: 3}, %{
        character_name: "Zed"
      })

      :telemetry.execute([:bezgelor, :zone, :population], %{players: 4, creatures: 9}, %{
        zone_id: 7,
        instance_id: 5
      })

      :telemetry.execute(
        [:bezgelor, :zone, :by_zone],
        %{players: 4, creatures: 9, instances: 2, queue_len: 3, tick_p95_ms: 10.5},
        %{
          zone_id: 7
        }
      )

      # The poller reports every abuse detector by name, "character_churn" among them.
      :telemetry.execute([:bezgelor, :abuse, :detector], %{value: 1, threshold: 10}, %{
        detector: :character_churn
      })

      body = scrape(port)
      all = samples(body)
      assert Enum.any?(all, &match?({"bezgelor_combat_cast_count", %{"zone_id" => "7"}, "1"}, &1))
      assert Enum.any?(all, &match?({"bezgelor_zone_players", %{"zone_id" => "7"}, "4"}, &1))

      assert Enum.any?(
               all,
               &match?({"bezgelor_zone_tick_p95_ms", %{"zone_id" => "7"}, "10.5"}, &1)
             )

      for {name, labels, _} <- all, key <- Map.keys(labels) do
        assert key in ["le" | Enum.map(@allowed, &to_string/1)], "#{name} has label #{key}"
      end

      refute body =~ "Zed"

      # A detector's name is not a player's: its samples are left out of the search for player data.
      text =
        body
        |> String.split("\n")
        |> Enum.reject(&(&1 =~ "bezgelor_abuse_"))
        |> Enum.join("\n")

      refute text =~ "character"
      refute text =~ "account"
      refute text =~ "instance_id"
      refute text =~ "population"
    end

    test "other paths are 404", %{port: port} do
      assert Req.get!("http://127.0.0.1:#{port}/other", retry: false).status == 404
    end

    test "the listener is bound to loopback only", %{port: port, sup: sup} do
      assert {{127, 0, 0, 1}, ^port} = Exporter.address(sup)
    end
  end

  describe "the inputs for the alert rules" do
    setup do
      Abuse.reset()
      Application.put_env(:bezgelor_world, :abuse, chat_volume: {2, 1})

      on_exit(fn ->
        Application.delete_env(:bezgelor_world, :abuse)
        Abuse.reset()
        Alerts.check_now()
      end)
    end

    test "the poller's totals, write-behind numbers and abuse levels are exported", %{port: port} do
      for _ <- 1..3,
          do: Events.emit(:chat_message, %{character_id: 4242, channel: :say, length: 3})

      Poller.stream()
      Poller.write_behind()
      Poller.abuse()

      body = scrape(port)
      all = samples(body)
      names = all |> Enum.map(&elem(&1, 0)) |> MapSet.new()

      for name <-
            ~w(bezgelor_events_dropped_total bezgelor_events_lost_total bezgelor_write_behind_oldest_ms
               bezgelor_write_behind_lag_p95_ms bezgelor_write_behind_queued bezgelor_write_behind_dropped_total) do
        assert name in names, "#{name} missing"
      end

      assert body =~ "# TYPE bezgelor_events_dropped_total counter"
      assert body =~ "# TYPE bezgelor_write_behind_dropped_total counter"
      assert body =~ "# TYPE bezgelor_write_behind_oldest_ms gauge"

      # The value is the highest count over the keys; the key (a character id) is not a label.
      assert {"bezgelor_abuse_value", %{"detector" => "chat_volume"}, "3"} in all
      assert {"bezgelor_abuse_threshold", %{"detector" => "chat_volume"}, "2"} in all
      refute body =~ "4242"
      detectors = for {"bezgelor_abuse_value", %{"detector" => d}, _} <- all, do: d

      assert Enum.sort(detectors) ==
               ~w(character_churn chat_volume connection_flood login_account login_ip mail_volume)
    end

    test "a raised alert reads 1 in bezgelor_alert_active and a cleared one stops reading 1", %{
      port: port
    } do
      for _ <- 1..3,
          do: Events.emit(:chat_message, %{character_id: 4242, channel: :say, length: 3})

      assert Enum.any?(Alerts.check_now(), &(&1.rule == :abuse_chat_volume))

      raised = scrape(port) |> samples()

      assert {"bezgelor_alert_active", %{"rule" => "abuse_chat_volume", "zone_id" => ""}, "1"} in raised

      # The abuse key is not a label.
      refute Enum.any?(raised, fn {n, l, _} ->
               n == "bezgelor_alert_active" and Map.has_key?(l, "key")
             end)

      Abuse.reset()
      refute Enum.any?(Alerts.check_now(), &(&1.rule == :abuse_chat_volume))

      cleared = scrape(port) |> samples()

      assert {"bezgelor_alert_active", %{"rule" => "abuse_chat_volume", "zone_id" => ""}, "0"} in cleared

      refute {"bezgelor_alert_active", %{"rule" => "abuse_chat_volume", "zone_id" => ""}, "1"} in cleared
    end
  end

  describe "METRICS_PORT" do
    defp child_ids do
      {:ok, {_flags, specs}} = BezgelorPortalWeb.Telemetry.init(nil)
      Enum.map(specs, & &1.id)
    end

    test "unset: the telemetry supervisor starts no exporter and nothing is registered" do
      assert Application.get_env(:bezgelor_portal, :metrics_port) == nil
      refute Exporter in child_ids()
      assert Process.whereis(Exporter) == nil
    end

    test "set: the telemetry supervisor starts the exporter" do
      Application.put_env(:bezgelor_portal, :metrics_port, 9999)
      on_exit(fn -> Application.delete_env(:bezgelor_portal, :metrics_port) end)
      assert Exporter in child_ids()
    end
  end
end
