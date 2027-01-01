defmodule BezgelorWorld.Telemetry.Alerts do
  @moduledoc """
  A tiny alert rule system (foundation F9).

  Every `check_ms` (10 s) the rules look at the metrics store:

  | Rule | Fires when | Default |
  |---|---|---|
  | `:zone_tick_p95` | a zone's tick p95 over its last 256 ticks exceeds the threshold (needs `zone_tick_min_samples` ticks) | 125 ms, half the 250 ms tick |
  | `:zone_tick_lateness` | a zone's tick lateness p95 (how long after its due time a tick started: its wait in the mailbox) over its last 256 ticks exceeds the threshold (needs `zone_tick_min_samples` lateness samples) | 50 ms, a fifth of the tick |
  | `:zone_tick_missed` | a zone's worst tick lateness over its last 256 ticks exceeds the threshold: a whole tick missed | 250 ms, one tick |
  | `:zone_queue` | a zone's message queue at its last tick exceeds `zone_queue_len`; once raised it stays up until the queue is under `zone_queue_clear_len` (hysteresis, so a queue hovering at the threshold raises once) | 100, clears under 50 |
  | `:zone_stalled` | a zone that was ticking has not ticked for `zone_stalled_ms` | 5 s |
  | `:script_errors` | zone script hook errors in the last minute exceed the threshold | 5 per minute |

  | `:events_dropped` | the event stream dropped events (buffer overflow) since the last check | any |
  | `:events_lost` | the event stream's sink failed and lost rows since the last check | any |
  | `:abuse_*` | a gross abuse detector is over its threshold (`BezgelorWorld.Telemetry.Abuse`) | per detector |
  | `:write_behind_lag` | saving player progress lags: the oldest queued write, or the p95 lag of the last 5 minutes, is over the threshold (`BezgelorDb.WriteBehind.Stats`) | 5 s |
  | `:write_behind_dropped` | a queued write was dropped after its last attempt, within the window | any, 10 minutes |
  | `:db_pool_wait` | the wait for a database pool connection (Ecto's `queue_time`) has a p95 over the threshold across the last 4,096 queries (needs `db_pool_min_samples` of them): the pool (`POOL_SIZE`) is too small or something holds connections too long | 50 ms, 200 samples |
  | `:run_feed_down` | the feed of runs is set up and cannot be written (`Bezgelor.Runs.complaints/1`) | any |
  | `:run_feed_unread` | nobody has read that feed while runs are recorded | 1 hour |

  A rule that starts firing is *raised*: a `[Alert]` warning in the log, an
  `alert.raised` stream event (`Bezgelor.Events`, which fires
  `[:bezgelor, :alert, :raised]`), and an entry in `active/0`,
  which the portal's admin dashboard shows as a banner. When it stops firing it
  is cleared (info log, `[:bezgelor, :alert, :cleared]`). Raising happens once
  per episode, not every check.

  A raised `:zone_stalled` also starts a report of what the zone's process is doing
  (`BezgelorWorld.Telemetry.StallReport`, two `[ZoneStall]` log lines), at most once per zone every
  10 minutes and for at most 20 zones per check.

  Thresholds: `config :bezgelor_world, :alerts, zone_tick_p95_ms: 100,
  script_errors_per_min: 10, ...`. `evaluate/4` is pure and unit-tested.

  The lateness and queue thresholds are designed values (docs/design/designed-values.md,
  2026-12-07), from production zone 51/1: on 1.1.3 its queue passed 100 in 1 of 2,640
  minutes (p99 41, max 127), on 1.1.4 in 68 of 628, with ticks of 210 to 240 ms against
  the 250 ms period. Lateness had never been measured: recheck its two values after a
  day of data.
  """

  use GenServer

  require Logger

  alias Bezgelor.Events
  alias BezgelorWorld.Telemetry.{Abuse, StallReport, Store}

  @table :bezgelor_alerts

  # A stalled zone's report: at most one per zone in this time, and at most this many zones per check.
  @stall_report_every_ms 600_000
  @stall_reports_per_check 20

  @defaults [
    check_ms: 10_000,
    zone_tick_p95_ms: 125,
    zone_tick_min_samples: 20,
    zone_tick_lateness_p95_ms: 50,
    zone_tick_lateness_max_ms: 250,
    zone_queue_len: 100,
    zone_queue_clear_len: 50,
    zone_stalled_ms: 5_000,
    script_errors_per_min: 5,
    write_behind_lag_ms: 5_000,
    write_behind_drop_window_ms: 600_000,
    db_pool_wait_p95_ms: 50,
    db_pool_min_samples: 200
  ]

  # -- API --------------------------------------------------------------------------

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "The effective rule settings (defaults merged with the application config)."
  @spec settings() :: keyword()
  def settings, do: Keyword.merge(@defaults, Application.get_env(:bezgelor_world, :alerts, []))

  @doc "The alerts firing now, most severe and oldest first."
  @spec active() :: [map()]
  def active do
    case :ets.lookup(@table, :active) do
      [{:active, alerts}] -> alerts
      [] -> []
    end
  rescue
    ArgumentError -> []
  end

  @doc "Evaluate the rules now (the timer does this every `check_ms`)."
  @spec check_now() :: [map()]
  def check_now, do: GenServer.call(__MODULE__, :check)

  @doc """
  The pure rule evaluation: zone statistics (`Store.zone_stats/0`), sample
  history (`Store.history/1`), settings and the ids of the alerts active now
  (for the rules with a separate clear threshold) in, the alerts that fire out.
  A setting missing from `settings` takes its default.
  """
  @spec evaluate([map()], [map()], keyword(), MapSet.t()) :: [map()]
  def evaluate(zones, history, settings, active \\ MapSet.new()) do
    settings = Keyword.merge(@defaults, settings)
    zone_alerts(zones, settings, active) ++ script_alerts(history, settings)
  end

  defp zone_alerts(zones, settings, active) do
    Enum.flat_map(zones, &(zone_tick_alerts(&1, settings) ++ zone_wait_alerts(&1, settings, active)))
  end

  # How late the ticks start and how long the mailbox is: the wait the tick's
  # own duration does not show.
  defp zone_wait_alerts(z, settings, active) do
    name = "zone #{z.zone_id}/#{z.instance_id}"
    min_samples = Keyword.fetch!(settings, :zone_tick_min_samples)
    late_p95 = Keyword.fetch!(settings, :zone_tick_lateness_p95_ms)
    late_max = Keyword.fetch!(settings, :zone_tick_lateness_max_ms)
    queue_raise = Keyword.fetch!(settings, :zone_queue_len)
    queue_clear = Keyword.fetch!(settings, :zone_queue_clear_len)
    samples = Map.get(z, :lateness_samples, 0)
    p95 = Map.get(z, :lateness_p95_ms, 0.0)
    max = Map.get(z, :lateness_max_ms, 0.0)
    queue = Map.get(z, :queue_len, 0)
    queue_id = {:zone_queue, z.zone_id, z.instance_id}

    late =
      if samples >= min_samples and p95 > late_p95,
        do: [
          %{
            id: {:zone_tick_lateness, z.zone_id, z.instance_id},
            rule: :zone_tick_lateness,
            severity: :warning,
            message: "#{name}: tick lateness p95 #{fmt(p95)} ms exceeds #{late_p95} ms (max #{fmt(max)} ms)",
            value: p95,
            threshold: late_p95
          }
        ],
        else: []

    missed =
      if samples >= min_samples and max > late_max,
        do: [
          %{
            id: {:zone_tick_missed, z.zone_id, z.instance_id},
            rule: :zone_tick_missed,
            severity: :warning,
            message: "#{name}: a tick started #{fmt(max)} ms late, over #{late_max} ms (a whole tick missed)",
            value: max,
            threshold: late_max
          }
        ],
        else: []

    queued =
      if queue > queue_raise or (MapSet.member?(active, queue_id) and queue >= queue_clear),
        do: [
          %{
            id: queue_id,
            rule: :zone_queue,
            severity: :warning,
            message: "#{name}: message queue #{queue} exceeds #{queue_raise} (clears under #{queue_clear})",
            value: queue,
            threshold: queue_raise
          }
        ],
        else: []

    late ++ missed ++ queued
  end

  defp zone_tick_alerts(z, settings) do
    p95 = Keyword.fetch!(settings, :zone_tick_p95_ms)
    min_samples = Keyword.fetch!(settings, :zone_tick_min_samples)
    stalled = Keyword.fetch!(settings, :zone_stalled_ms)

    name = "zone #{z.zone_id}/#{z.instance_id}"

    slow =
      if z.samples >= min_samples and z.p95_ms > p95 do
        [
          %{
            id: {:zone_tick_p95, z.zone_id, z.instance_id},
            rule: :zone_tick_p95,
            severity: :warning,
            message: "#{name}: tick p95 #{fmt(z.p95_ms)} ms exceeds #{p95} ms (max #{fmt(z.max_ms)} ms)",
            value: z.p95_ms,
            threshold: p95
          }
        ]
      else
        []
      end

    stuck =
      if z.age_ms > stalled do
        [
          %{
            id: {:zone_stalled, z.zone_id, z.instance_id},
            rule: :zone_stalled,
            severity: :critical,
            message: "#{name}: no tick for #{div(round(z.age_ms), 1000)} s",
            value: z.age_ms,
            threshold: stalled
          }
        ]
      else
        []
      end

    slow ++ stuck
  end

  defp script_alerts(history, settings) do
    threshold = Keyword.fetch!(settings, :script_errors_per_min)

    case Store.rate_per_minute(history, :script_errors, 60) do
      rate when is_number(rate) and rate > threshold ->
        [
          %{
            id: :script_errors,
            rule: :script_errors,
            severity: :warning,
            message: "script errors: #{fmt(rate)} per minute exceeds #{threshold}",
            value: rate,
            threshold: threshold
          }
        ]

      _ ->
        []
    end
  end

  @doc """
  The event stream's own health (pure): stream stats at the previous and this
  check in, alerts out. Drops mean the buffer overflowed; lost rows mean the
  sink failed.
  """
  @spec stream_alerts(map() | nil, map()) :: [map()]
  def stream_alerts(nil, _stats), do: []

  def stream_alerts(prev, stats) do
    dropped = stats.dropped - prev.dropped
    failed = stats.failed - prev.failed

    drop =
      if dropped > 0,
        do: [
          %{
            id: :events_dropped,
            rule: :events_dropped,
            severity: :critical,
            message: "event stream: #{dropped} events dropped (buffer full, #{stats.pending} pending)",
            value: dropped,
            threshold: 0
          }
        ],
        else: []

    lost =
      if failed > 0,
        do: [
          %{
            id: :events_lost,
            rule: :events_lost,
            severity: :critical,
            message: "event stream: the sink failed and lost #{failed} rows",
            value: failed,
            threshold: 0
          }
        ],
        else: []

    drop ++ lost
  end

  @doc """
  The write-behind rules (pure): a `BezgelorDb.WriteBehind.Stats.snapshot/1`,
  the time now and the settings in, alerts out. Saving player progress lags
  when the oldest queued write, or the p95 lag of the last 5 minutes, is over
  `write_behind_lag_ms`; a dropped write (the client was told of a change the
  database never got) keeps its alert up for `write_behind_drop_window_ms`.
  """
  @spec write_behind_alerts(map(), DateTime.t(), keyword()) :: [map()]
  def write_behind_alerts(snapshot, now, settings) do
    limit = Keyword.fetch!(settings, :write_behind_lag_ms)
    window = Keyword.fetch!(settings, :write_behind_drop_window_ms)
    lag = max(snapshot.oldest_ms, snapshot.lag.p95_ms)

    lagging =
      if lag > limit,
        do: [
          %{
            id: :write_behind_lag,
            rule: :write_behind_lag,
            severity: :warning,
            message:
              "saving player progress lags: #{lag} ms exceeds #{limit} ms " <>
                "(oldest queued write #{snapshot.oldest_ms} ms, p95 over 5 minutes #{snapshot.lag.p95_ms} ms, " <>
                "#{snapshot.queued} queued)",
            value: lag,
            threshold: limit
          }
        ],
        else: []

    recent =
      Enum.filter(snapshot.recent_drops, &(DateTime.diff(now, &1.at, :millisecond) <= window))

    dropped =
      case recent do
        [] ->
          []

        [last | _] ->
          [
            %{
              id: :write_behind_dropped,
              rule: :write_behind_dropped,
              severity: :warning,
              message:
                "saving player progress: #{length(recent)} dropped write(s) in the last #{div(window, 60_000)} minutes " <>
                  "(last: #{last.what} for character #{last.character_id}: #{last.reason})",
              value: length(recent),
              threshold: 0
            }
          ]
      end

    lagging ++ dropped
  end

  @doc """
  The database pool rule (pure): `Store.db_stats/0` and the settings in, alerts out. Queries wait for a
  connection when the pool (`POOL_SIZE`, shared by the website, auth and world) is used up; the wait
  p95 over the last 4,096 queries above `db_pool_wait_p95_ms` raises `:db_pool_wait`. With fewer than
  `db_pool_min_samples` checkouts recorded (a restart, a quiet night) nothing is raised.

  The 50 ms threshold is a designed value (docs/design/designed-values.md). It is DBConnection's
  default `queue_target`: when every checkout of a 1 s interval waited longer than that, the pool
  starts dropping requests, so a p95 over it means queries are close to being refused.
  """
  @spec db_pool_alerts(map(), keyword()) :: [map()]
  def db_pool_alerts(stats, settings) do
    limit = Keyword.fetch!(settings, :db_pool_wait_p95_ms)
    min_samples = Keyword.fetch!(settings, :db_pool_min_samples)
    pool = if stats[:pool_size], do: ", pool size #{stats.pool_size}", else: ""

    if stats.queue_samples >= min_samples and stats.queue_p95_ms > limit do
      [
        %{
          id: :db_pool_wait,
          rule: :db_pool_wait,
          severity: :warning,
          message:
            "database pool: the wait for a connection has p95 #{fmt(stats.queue_p95_ms)} ms, which exceeds #{limit} ms " <>
              "(max #{fmt(stats.queue_max_ms)} ms, #{fmt(stats.waited_pct)}% of checkouts waited#{pool})",
          value: stats.queue_p95_ms,
          threshold: limit
        }
      ]
    else
      []
    end
  end

  @doc "The feed of runs (pure): `Bezgelor.Runs.complaints/1` in, alerts out."
  @spec runs_alerts([{atom(), String.t()}]) :: [map()]
  def runs_alerts(complaints),
    do:
      for(
        {id, text} <- complaints,
        do: %{id: id, rule: id, severity: :warning, message: text, value: 1, threshold: 0}
      )

  defp fmt(n) when is_float(n), do: :erlang.float_to_binary(n, decimals: 1)
  defp fmt(n), do: to_string(n)

  # -- GenServer ------------------------------------------------------------------------

  @impl true
  def init(opts) do
    :ets.new(@table, [:set, :public, :named_table, read_concurrency: true])
    :ets.insert(@table, {:active, []})
    Logger.metadata(service: :alerts)
    interval = Keyword.get(opts, :check_ms) || settings()[:check_ms]
    Process.send_after(self(), :check, interval)
    {:ok, %{interval: interval, active: %{}, stream: nil, gauges: MapSet.new(), stall_reports: %{}}}
  end

  @impl true
  def handle_call(:check, _from, state) do
    state = run_check(state)
    {:reply, Map.values(state.active), state}
  end

  @impl true
  def handle_info(:check, state) do
    Process.send_after(self(), :check, state.interval)
    {:noreply, run_check(state)}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp run_check(state) do
    stream = Events.stats()

    firing =
      (evaluate(
         Enum.filter(Store.zone_stats(), &Store.zone_running?/1),
         Store.history(14),
         settings(),
         MapSet.new(Map.keys(state.active))
       ) ++
         stream_alerts(state.stream, stream) ++ abuse() ++ write_behind() ++ db_pool() ++ runs_alerts(Bezgelor.Runs.complaints()))
      |> Map.new(&{&1.id, &1})

    raised = Map.drop(firing, Map.keys(state.active))
    cleared = Map.drop(state.active, Map.keys(firing))

    Enum.each(raised, fn {_id, alert} ->
      Logger.warning("[Alert] #{alert.message}")
      Events.emit(:alert_raised, alert_attrs(alert, %{severity: alert.severity, message: alert.message}))
    end)

    {due, left_out, stall_reports} =
      stall_reports_due(Map.keys(raised), state.stall_reports, System.monotonic_time(:millisecond))

    Enum.each(due, fn {zone_id, instance_id} -> StallReport.start(zone_id, instance_id) end)
    if left_out > 0, do: Logger.warning("[ZoneStall] #{left_out} more stalled zones without a report")

    Enum.each(cleared, fn {_id, alert} ->
      Logger.info("[Alert] cleared: #{alert.message}")
      Events.emit(:alert_cleared, alert_attrs(alert, %{}))
    end)

    now = System.system_time(:millisecond)

    active =
      Map.new(firing, fn {id, alert} ->
        since = state.active |> Map.get(id, %{}) |> Map.get(:since, now)
        {id, Map.put(alert, :since, since)}
      end)

    :ets.insert(@table, {:active, active |> Map.values() |> Enum.sort_by(&{&1.severity != :critical, &1.since})})
    gauges = emit_gauges(active, state.gauges)
    %{state | active: active, stream: stream, gauges: gauges, stall_reports: stall_reports}
  end

  @doc """
  Which stalled zones get a report now (pure): the ids of the alerts just raised, when each zone had
  its last report (`%{{zone_id, instance_id} => ms}`) and the time now in; the zones due, how
  many more were left out over the limit per check, and the updated times out.
  """
  @spec stall_reports_due([term()], map(), integer()) :: {[{term(), term()}], non_neg_integer(), map()}
  def stall_reports_due(raised_ids, last, now) do
    recent = Map.filter(last, fn {_zone, at} -> now - at < @stall_report_every_ms end)

    {due, left_out} =
      for({:zone_stalled, zone_id, instance_id} <- raised_ids, do: {zone_id, instance_id})
      |> Enum.reject(&Map.has_key?(recent, &1))
      |> Enum.split(@stall_reports_per_check)

    {due, length(left_out), Map.merge(recent, Map.new(due, &{&1, now}))}
  end

  @zone_rules [:zone_tick_p95, :zone_tick_lateness, :zone_tick_missed, :zone_queue, :zone_stalled]

  @doc """
  The metrics exporter's view of the active alerts (pure): the distinct `{rule, zone_id}` pairs,
  with `zone_id` `""` for a rule that is not about a zone. Never a zone instance or an abuse key
  (an account, character or IP hash), so the label set stays small.
  """
  @spec gauge_keys([map()]) :: MapSet.t()
  def gauge_keys(alerts) do
    MapSet.new(alerts, fn
      %{rule: rule, id: {rule, zone_id, _instance}} when rule in @zone_rules -> {rule, to_string(zone_id)}
      %{rule: rule} -> {rule, ""}
    end)
  end

  # `[:bezgelor, :alert, :active]` per `{rule, zone_id}`: 1 while active, and a last 0 when it
  # clears, so a gauge (last value) stops reading 1. Plain telemetry, not the event stream.
  defp emit_gauges(active, previous) do
    now = gauge_keys(Map.values(active))
    for key <- now, do: execute_gauge(key, 1)
    for key <- MapSet.difference(previous, now), do: execute_gauge(key, 0)
    now
  end

  defp execute_gauge({rule, zone_id}, value) do
    :telemetry.execute([:bezgelor, :alert, :active], %{active: value}, %{rule: rule, zone_id: zone_id})
  end

  defp write_behind do
    write_behind_alerts(BezgelorDb.WriteBehind.Stats.snapshot(), DateTime.utc_now(), settings())
  catch
    _, _ -> []
  end

  defp db_pool do
    db_pool_alerts(Store.db_stats(), settings())
  catch
    _, _ -> []
  end

  defp abuse do
    Abuse.firing()
  catch
    _, _ -> []
  end

  # An abuse alert's key (account, character or IP hash) is the stream row's actor.
  defp alert_attrs(alert, extra) do
    subject =
      case Map.get(alert, :subject, %{}) do
        %{ip_hash: h} -> %{key: h}
        other -> other
      end

    %{rule: alert.rule, value: alert[:value], threshold: alert[:threshold], character_id: nil}
    |> Map.merge(subject)
    |> Map.merge(extra)
  end
end
