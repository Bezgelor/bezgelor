defmodule BezgelorPortalWeb.Telemetry.Export do
  @moduledoc """
  The metrics the `/metrics` endpoint exports (`BezgelorPortalWeb.Telemetry.Exporter`;
  catalogue in `docs/observability.md`).

  They derive from the list LiveDashboard charts (`BezgelorPortalWeb.Telemetry.metrics/0`,
  which stays as it is) with these changes:

  - Peep has no summaries: each summary becomes a `distribution` with fixed buckets
    (`BezgelorPortalWeb.Telemetry.Buckets`).
  - A span's `.stop` is dropped from the name: `bezgelor.zone.tick.stop.duration` is
    exported as `bezgelor_zone_tick_duration`.
  - **No unbounded label.** Peep keeps every series for as long as the node runs, and
    dungeon and housing instances get new ids all the time. `instance_id` is removed from
    every tag list, and a metric that is only meaningful per instance or per player (the
    zone population gauges, the client-reported statistics tagged with a character name,
    the channel event of Phoenix) is not exported. Per-zone gauges come from
    `[:bezgelor, :zone, :by_zone]` (`BezgelorWorld.Telemetry.Poller`) instead. A tag that
    is not in `allowed_tags/0` drops the metric (with a warning), so a new unbounded tag
    cannot reach the endpoint unnoticed.
  - Added: the per-zone aggregates, the event stream and write-behind totals, the abuse
    detectors' levels and the active alerts (inputs for the alert rules).
  """

  import Telemetry.Metrics

  require Logger

  alias BezgelorPortalWeb.Telemetry.Buckets
  alias Telemetry.Metrics.{Distribution, Summary}

  # Every label an exported metric may carry. Each takes a small, fixed set of values:
  # world ids, event kinds, reasons, hook names, router routes, detector and rule names.
  @allowed_tags [
    :zone_id,
    :server,
    :tier,
    :channel,
    :kind,
    :reason,
    :match_type,
    :result,
    :type,
    :hook,
    :route,
    :detector,
    :rule
  ]

  # Tags that are unbounded (a new value per instance, player or request) and never exported.
  @unbounded_tags [:instance_id, :character_name, :character_id, :account_id, :event]

  # Not exported at all: per-instance gauges (replaced by `[:bezgelor, :zone, :by_zone]`),
  # statistics that are only meaningful per client, and the Phoenix metrics that are
  # start timestamps, socket or channel events.
  @not_exported_prefixes ~w(
    bezgelor.client. bezgelor.zone.population.
    phoenix.endpoint.start phoenix.router_dispatch.start phoenix.router_dispatch.exception
    phoenix.socket phoenix.channel
  )

  # Totals counted since the node started: exported as Prometheus counters.
  @totals ~w(bezgelor.packet.totals.packets bezgelor.packet.totals.bytes)

  # Distribution buckets by the name the metric has in the LiveDashboard list.
  @buckets %{
    "bezgelor.zone.tick.stop.duration" => Buckets.ZoneTickMs,
    "bezgelor.zone.creature_tick.stop.duration" => Buckets.CreatureTickMs,
    "bezgelor.packet.encode.duration" => Buckets.PacketUs,
    "bezgelor.script.hook.duration" => Buckets.HookUs,
    "bezgelor.progress.event.duration" => Buckets.HookUs,
    "bezgelor_db.repo.query.total_time" => Buckets.QueryMs,
    "bezgelor_db.repo.query.queue_time" => Buckets.QueueMs,
    "bezgelor.bot.link.latency_ms" => Buckets.HttpMs,
    "phoenix.endpoint.stop.duration" => Buckets.HttpMs,
    "phoenix.router_dispatch.stop.duration" => Buckets.HttpMs
  }

  @doc "The labels an exported metric may carry."
  @spec allowed_tags() :: [atom()]
  def allowed_tags, do: @allowed_tags

  @doc "The exported metrics: the derived list and the added ones."
  @spec metrics() :: [Telemetry.Metrics.t()]
  def metrics, do: derive(BezgelorPortalWeb.Telemetry.metrics()) ++ added()

  @doc """
  The metrics of the LiveDashboard list `list` that are exported, converted (pure).
  """
  @spec derive([Telemetry.Metrics.t()]) :: [Telemetry.Metrics.t()]
  def derive(list) do
    list |> Enum.reject(&not_exported?/1) |> Enum.flat_map(&convert/1)
  end

  @doc "The names (as strings) of the LiveDashboard metrics `derive/1` leaves out."
  @spec not_exported([Telemetry.Metrics.t()]) :: [String.t()]
  def not_exported(list) do
    exported = list |> derive() |> Enum.map(& &1.name) |> MapSet.new()
    for m <- list, not MapSet.member?(exported, rename(m.name)), do: name_string(m.name)
  end

  defp not_exported?(m) do
    name = name_string(m.name)
    Enum.any?(@not_exported_prefixes, &String.starts_with?(name, &1))
  end

  defp convert(m) do
    tags = m.tags -- @unbounded_tags

    with [] <- tags -- @allowed_tags,
         {:ok, converted} <- with_buckets(%{m | tags: tags}) do
      [%{converted | name: rename(converted.name)}]
    else
      [_ | _] = bad ->
        Logger.warning(
          "[Metrics] #{name_string(m.name)} not exported: tag(s) #{inspect(bad)} are not bounded"
        )

        []

      :error ->
        Logger.warning("[Metrics] #{name_string(m.name)} not exported: no buckets defined")
        []
    end
  end

  # A summary becomes a distribution; every distribution needs its fixed buckets.
  defp with_buckets(%Summary{} = m), do: with_buckets(struct!(Distribution, Map.from_struct(m)))

  defp with_buckets(%Distribution{} = m) do
    case Map.fetch(@buckets, name_string(m.name)) do
      {:ok, module} ->
        {:ok,
         %{m | reporter_options: Keyword.put(m.reporter_options, :peep_bucket_calculator, module)}}

      :error ->
        :error
    end
  end

  defp with_buckets(m) do
    if name_string(m.name) in @totals,
      do:
        {:ok,
         %{m | reporter_options: Keyword.put(m.reporter_options, :prometheus_type, "counter")}},
      else: {:ok, m}
  end

  defp rename(name), do: Enum.reject(name, &(&1 == :stop))

  defp name_string(name), do: Enum.join(name, ".")

  @zone [:bezgelor, :zone, :by_zone]

  defp added do
    [
      last_value("bezgelor.zone.players",
        event_name: @zone,
        measurement: :players,
        tags: [:zone_id],
        description: "Players in the zone, over all its instances"
      ),
      last_value("bezgelor.zone.creatures",
        event_name: @zone,
        measurement: :creatures,
        tags: [:zone_id],
        description: "Creatures in the zone, over all its instances"
      ),
      last_value("bezgelor.zone.instances",
        event_name: @zone,
        measurement: :instances,
        tags: [:zone_id],
        description: "Running instances of the zone"
      ),
      last_value("bezgelor.zone.queue_len",
        event_name: @zone,
        measurement: :queue_len,
        tags: [:zone_id],
        description: "Longest zone process message queue at the last tick, over the instances"
      ),
      last_value("bezgelor.zone.tick_p95_ms",
        event_name: @zone,
        measurement: :tick_p95_ms,
        tags: [:zone_id],
        description: "Worst instance's tick p95 over its last 256 ticks (ms)"
      ),
      last_value("bezgelor.zone.tick_max_ms",
        event_name: @zone,
        measurement: :tick_max_ms,
        tags: [:zone_id],
        description: "Worst instance's longest tick of its last 256 (ms)"
      ),
      last_value("bezgelor.zone.lateness_p95_ms",
        event_name: @zone,
        measurement: :lateness_p95_ms,
        tags: [:zone_id],
        description: "Worst instance's tick lateness p95 over its last 256 ticks (ms)"
      ),
      last_value("bezgelor.zone.lateness_max_ms",
        event_name: @zone,
        measurement: :lateness_max_ms,
        tags: [:zone_id],
        description: "Worst instance's longest tick lateness of its last 256 (ms)"
      ),
      last_value("bezgelor.zone.tick_samples",
        event_name: @zone,
        measurement: :tick_samples,
        tags: [:zone_id],
        description: "Tick samples behind the p95 (the fewest over the instances)"
      ),
      last_value("bezgelor.zone.lateness_samples",
        event_name: @zone,
        measurement: :lateness_samples,
        tags: [:zone_id],
        description: "Lateness samples behind the p95 (the fewest over the instances)"
      ),
      last_value("bezgelor.zone.tick_age_max_ms",
        event_name: @zone,
        measurement: :tick_age_max_ms,
        tags: [:zone_id],
        description: "Longest time since a running instance of the zone last ticked (ms)"
      ),
      # Cumulative totals counted elsewhere: a last value typed as a Prometheus counter
      # (rate() and increase() treat a restart's reset as one).
      last_value("bezgelor.events.dropped_total",
        event_name: [:bezgelor, :stream, :stats],
        measurement: :dropped,
        reporter_options: [prometheus_type: "counter"],
        description: "Events the event stream dropped (buffer full) since start"
      ),
      last_value("bezgelor.events.lost_total",
        event_name: [:bezgelor, :stream, :stats],
        measurement: :lost,
        reporter_options: [prometheus_type: "counter"],
        description: "Events the event stream's sink lost since start"
      ),
      last_value("bezgelor.write_behind.oldest_ms",
        event_name: [:bezgelor, :write_behind, :stats],
        measurement: :oldest_ms,
        description: "Age of the oldest queued player-progress write (ms)"
      ),
      last_value("bezgelor.write_behind.lag_p95_ms",
        event_name: [:bezgelor, :write_behind, :stats],
        measurement: :lag_p95_ms,
        description: "p95 lag, queued to committed, over the last 5 minutes (ms)"
      ),
      last_value("bezgelor.write_behind.queued",
        event_name: [:bezgelor, :write_behind, :stats],
        measurement: :queued,
        description: "Player-progress writes queued now"
      ),
      last_value("bezgelor.write_behind.dropped_total",
        event_name: [:bezgelor, :write_behind, :stats],
        measurement: :dropped,
        reporter_options: [prometheus_type: "counter"],
        description: "Player-progress writes dropped after their last attempt since start"
      ),
      last_value("bezgelor.abuse.value",
        event_name: [:bezgelor, :abuse, :detector],
        measurement: :value,
        tags: [:detector],
        description: "Highest window count of the detector over all its keys"
      ),
      last_value("bezgelor.abuse.threshold",
        event_name: [:bezgelor, :abuse, :detector],
        measurement: :threshold,
        tags: [:detector],
        description: "The detector's threshold"
      ),
      last_value("bezgelor.alert.active",
        event_name: [:bezgelor, :alert, :active],
        measurement: :active,
        tags: [:rule, :zone_id],
        description: "1 while the in-app alert rule fires (for the zone), 0 once it cleared"
      )
    ]
  end
end
