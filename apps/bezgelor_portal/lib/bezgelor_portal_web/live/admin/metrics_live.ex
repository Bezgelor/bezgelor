defmodule BezgelorPortalWeb.Admin.MetricsLive do
  @moduledoc """
  Live server metrics without LiveDashboard (foundation F9, `/admin/metrics`).

  Polls the ETS ring buffer of `BezgelorWorld.Telemetry.Store` (a sample every
  5 s, the last 10 minutes shown) every 2 s, so it never calls into a zone.
  Shows: active alerts (`BezgelorWorld.Telemetry.Alerts`), players online, the
  per-zone tick time (p95 with the alert threshold), zone population and
  message queues, gameplay counters as rates, connection send queues, packet
  rate and the VM, and saving player progress (`BezgelorDb.WriteBehind.Stats`:
  the queue now, the oldest queued write, the lag of the last 5 minutes,
  retries and dropped writes). The full metric list is in LiveDashboard
  (`/admin/dashboard`).

  With the feed of runs (docs/design/run-feed.md): the runs going on, the feed's size and readers, and the
  switches that stop recording everything or world bosses until the next restart. They need
  `server.restart_zones` and are in the audit log (`run_feed.switch`).

  Needs `server.view_metrics`.
  """
  use BezgelorPortalWeb, :live_view

  on_mount {BezgelorPortalWeb.Live.Hooks, {:require_permission, "server.view_metrics"}}

  alias Bezgelor.Runs
  alias BezgelorDb.Authorization
  alias BezgelorDb.WriteBehind.Stats, as: WriteStats
  alias BezgelorPortalWeb.Admin.MetricsData
  alias BezgelorWorld.Telemetry.{Alerts, Store}

  # Samples shown (5 s each).
  @window 120

  @counters [
    {:logins, "Logins"},
    {:casts, "Casts"},
    {:damage, "Damage dealt"},
    {:kills, "Kills"},
    {:deaths, "Deaths"},
    {:quests_completed, "Quests completed"},
    {:loot_drops, "Loot drops"},
    {:mail_sent, "Mail sent"},
    {:chat_lines, "Chat lines"},
    {:duels, "Duels started"},
    {:script_errors, "Script errors"},
    {:unhandled_effects, "Unhandled spell effects"}
  ]

  @colors ~w(text-primary text-secondary text-accent text-info text-success text-warning)

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      poll_ms = Application.get_env(:bezgelor_portal, :metrics_poll_ms, 2_000)
      :timer.send_interval(poll_ms, self(), :refresh)
    end

    if Store.latest() == nil, do: Store.sample_now()

    can_switch = Authorization.has_permission?(socket.assigns.current_account, "server.restart_zones")

    {:ok, refresh(assign(socket, page_title: "Metrics", can_switch: can_switch)), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, refresh(socket)}

  @impl true
  def handle_event("run_feed_switch", %{"part" => part, "on" => on}, socket)
      when part in ["all", "world_bosses"] and on in ["true", "false"] do
    if socket.assigns.can_switch do
      :ok = Runs.switch(String.to_existing_atom(part), on == "true")

      Authorization.log_action(socket.assigns.current_account, "run_feed.switch", "system", nil, %{
        part: part,
        on: on == "true"
      })

      {:noreply, refresh(socket)}
    else
      {:noreply, put_flash(socket, :error, "You don't have the server.restart_zones permission.")}
    end
  end

  defp refresh(socket) do
    history = Store.history(@window)
    latest = List.last(history)
    settings = Alerts.settings()

    assign(socket,
      history: history,
      latest: latest,
      zones: Store.zone_stats(),
      alerts: Alerts.active(),
      settings: settings,
      counters: counter_rows(history, latest),
      writes: WriteStats.snapshot(top: 5),
      run_feed: Runs.configured?() && Map.merge(Runs.stats(), Runs.switches()),
      charts: charts(history, settings)
    )
  end

  defp counter_rows(history, latest) do
    for {name, label} <- @counters do
      %{
        name: name,
        label: label,
        total: latest && Map.get(latest.counters, name, 0),
        per_minute: Store.rate_per_minute(history, name, 60)
      }
    end
  end

  defp charts(history, settings) do
    [
      %{
        id: "tick-p95",
        title: "Zone tick p95 (ms)",
        note: "Alert above #{settings[:zone_tick_p95_ms]} ms; the tick budget is 250 ms",
        series: MetricsData.tick_p95(history),
        threshold: settings[:zone_tick_p95_ms],
        floor: settings[:zone_tick_p95_ms]
      },
      %{
        id: "tick-lateness",
        title: "Zone tick lateness p95 (ms)",
        note:
          "How long after its due time a tick started (its wait in the zone's mailbox). " <>
            "Alert above #{settings[:zone_tick_lateness_p95_ms]} ms",
        series: MetricsData.tick_lateness_p95(history),
        threshold: settings[:zone_tick_lateness_p95_ms],
        floor: settings[:zone_tick_lateness_p95_ms]
      },
      %{
        id: "online",
        title: "Players online",
        series: MetricsData.online(history) ++ MetricsData.zone_players(history)
      },
      %{id: "zone-queue", title: "Zone message queue", series: MetricsData.zone_queues(history)},
      %{
        id: "rate-combat",
        title: "Combat per minute",
        series: [
          MetricsData.rate(history, :casts, "Casts"),
          MetricsData.rate(history, :kills, "Kills"),
          MetricsData.rate(history, :deaths, "Deaths")
        ]
      },
      %{
        id: "rate-economy",
        title: "Loot, mail, chat per minute",
        series: [
          MetricsData.rate(history, :loot_drops, "Loot drops"),
          MetricsData.rate(history, :mail_sent, "Mail"),
          MetricsData.rate(history, :chat_lines, "Chat lines")
        ]
      },
      %{
        id: "rate-errors",
        title: "Errors per minute",
        note: "Alert above #{settings[:script_errors_per_min]} script errors per minute",
        series: [
          MetricsData.rate(history, :script_errors, "Script errors"),
          MetricsData.rate(history, :unhandled_effects, "Unhandled effects")
        ],
        threshold: settings[:script_errors_per_min],
        floor: settings[:script_errors_per_min]
      },
      %{
        id: "connections",
        title: "Connection send queue",
        note: "Packets waiting in connection mailboxes",
        series: [
          MetricsData.gauge(history, [:connections, :max], "Longest"),
          MetricsData.gauge(history, [:connections, :total], "Total")
        ]
      },
      %{id: "packets", title: "Packets sent per second", series: [MetricsData.packets_per_second(history)]},
      %{id: "memory", title: "VM memory (MB)", series: [MetricsData.gauge(history, [:vm, :memory_mb], "Total")]},
      %{
        id: "vm",
        title: "VM load",
        series: [
          MetricsData.gauge(history, [:vm, :run_queue], "Run queue"),
          MetricsData.gauge(history, [:vm, :schedulers], "Schedulers")
        ]
      }
    ]
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div class="flex items-start justify-between gap-4 flex-wrap">
        <div>
          <h1 class="text-2xl font-bold">Server Metrics</h1>
          <p class="text-base-content/70">
            Live from the in-memory ring buffer (a sample every 5 s, the last {length(@history)} shown).
          </p>
        </div>
        <div class="flex gap-2">
          <.link href="/admin/dashboard" class="btn btn-sm btn-outline" id="open-live-dashboard">
            LiveDashboard
          </.link>
          <.link navigate="/admin/logging" class="btn btn-sm btn-outline">Log levels</.link>
        </div>
      </div>

      <.alert_banner alerts={@alerts} />

      <div :if={@latest} class="stats shadow bg-base-100 w-full overflow-x-auto" id="metric-stats">
        <div class="stat">
          <div class="stat-title">Players online</div>
          <div class="stat-value" id="stat-online">{@latest.online}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Zone instances</div>
          <div class="stat-value" id="stat-zones">{length(@zones)}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Worst tick p95</div>
          <div class="stat-value">{MetricsData.short(worst(@zones, :p95_ms))}<span class="text-base"> ms</span></div>
        </div>
        <div class="stat">
          <div class="stat-title">Connection queue</div>
          <div class="stat-value">{@latest.connections.max}</div>
          <div class="stat-desc">{@latest.connections.count} connections</div>
        </div>
        <div class="stat">
          <div class="stat-title">Memory</div>
          <div class="stat-value">{MetricsData.short(@latest.vm.memory_mb)}<span class="text-base"> MB</span></div>
          <div class="stat-desc">{@latest.vm.processes} processes</div>
        </div>
        <div class="stat">
          <div class="stat-title">Run queue</div>
          <div class="stat-value">{@latest.vm.run_queue}</div>
          <div class="stat-desc">{@latest.vm.schedulers} schedulers</div>
        </div>
      </div>

      <div class="grid grid-cols-1 xl:grid-cols-2 gap-4" id="metric-charts">
        <.chart :for={chart <- @charts} chart={chart} count={length(@history)} />
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Zones</h2>
          <p :if={@zones == []} class="text-base-content/50" id="no-zones">No zone instance has ticked yet</p>
          <div :if={@zones != []} class="overflow-x-auto">
            <table class="table table-sm" id="zones-table">
              <thead>
                <tr>
                  <th>Zone / instance</th>
                  <th class="text-right">Players</th>
                  <th class="text-right">Creatures</th>
                  <th class="text-right">Queue</th>
                  <th class="text-right">Tick p50</th>
                  <th class="text-right">p95</th>
                  <th class="text-right">Max</th>
                  <th class="text-right">Last</th>
                  <th class="text-right" title="How long after its due time a tick started (p95)">Late p95</th>
                  <th class="text-right">Late max</th>
                  <th class="text-right">Since tick</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={z <- @zones} id={"zone-#{z.zone_id}-#{z.instance_id}"}>
                  <td>{z.zone_id} / {z.instance_id}</td>
                  <td class="text-right">{z.players}</td>
                  <td class="text-right">{z.creatures}</td>
                  <td class="text-right">{z.queue_len}</td>
                  <td class="text-right">{MetricsData.short(z.p50_ms)} ms</td>
                  <td class={["text-right", z.p95_ms > @settings[:zone_tick_p95_ms] && "text-error font-semibold"]}>
                    {MetricsData.short(z.p95_ms)} ms
                  </td>
                  <td class="text-right">{MetricsData.short(z.max_ms)} ms</td>
                  <td class="text-right">{MetricsData.short(z.last_ms)} ms</td>
                  <td class={[
                    "text-right lateness-p95",
                    Map.get(z, :lateness_p95_ms, 0) > @settings[:zone_tick_lateness_p95_ms] && "text-error font-semibold"
                  ]}>
                    {MetricsData.short(Map.get(z, :lateness_p95_ms))} ms
                  </td>
                  <td class="text-right lateness-max">{MetricsData.short(Map.get(z, :lateness_max_ms))} ms</td>
                  <td class="text-right">{z.age_ms} ms</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>

      <.write_behind writes={@writes} lag_limit={@settings[:write_behind_lag_ms]} />

      <.run_feed :if={@run_feed} feed={@run_feed} can_switch={@can_switch} />

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Counters</h2>
          <div class="overflow-x-auto">
            <table class="table table-sm" id="counters-table">
              <thead>
                <tr>
                  <th>Counter</th>
                  <th class="text-right">Since start</th>
                  <th class="text-right">Per minute (last minute)</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={c <- @counters} id={"counter-#{c.name}"}>
                  <td>{c.label}</td>
                  <td class="text-right">{MetricsData.short(c.total)}</td>
                  <td class="text-right">{MetricsData.short(c.per_minute)}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :feed, :map, required: true
  attr :can_switch, :boolean, required: true

  defp run_feed(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow" id="run-feed">
      <div class="card-body">
        <h2 class="card-title">The feed of runs</h2>
        <div class="stats stats-vertical lg:stats-horizontal">
          <div class="stat">
            <div class="stat-title">Runs going on</div>
            <div class="stat-value" id="run-feed-runs">{@feed.runs}</div>
            <div class="stat-desc">{@feed.waiting} notes waiting</div>
          </div>
          <div class="stat">
            <div class="stat-title">Feed</div>
            <div class="stat-value" id="run-feed-size">
              {if @feed.size, do: Float.round(@feed.size.bytes / 1_000_000, 1), else: "-"}<span class="text-base"> MB</span>
            </div>
            <div class="stat-desc">
              {if @feed.size, do: "#{@feed.size.lines} batches, before packing", else: "not counted yet"}
            </div>
          </div>
          <div class="stat">
            <div class="stat-title">Last read</div>
            <div class="stat-value text-lg" id="run-feed-last-read">
              {if @feed.last_read, do: Calendar.strftime(@feed.last_read, "%m-%d %H:%M:%S UTC"), else: "never"}
            </div>
          </div>
          <div class="stat">
            <div class="stat-title">Database</div>
            <div class={["stat-value text-lg", not match?({:up, _}, @feed.state) && "text-error"]} id="run-feed-state">
              {if match?({:up, _}, @feed.state), do: "answers", else: "does not answer"}
            </div>
          </div>
        </div>
        <div class="flex flex-wrap gap-4 items-center" id="run-feed-switches">
          <span :for={{part, label, on} <- [{"all", "Recording", @feed.all}, {"world_bosses", "World bosses", @feed.world_bosses}]}>
            {label}: <strong>{if on, do: "on", else: "off"}</strong>
            <button
              :if={@can_switch}
              type="button"
              class="btn btn-xs btn-outline ml-1"
              id={"run-feed-switch-#{part}"}
              phx-click="run_feed_switch"
              phx-value-part={part}
              phx-value-on={to_string(not on)}
              data-confirm={if on, do: "Stop? Runs that are going on end here.", else: "Start?"}
            >
              Turn {if on, do: "off", else: "on"}
            </button>
          </span>
          <span class="text-sm text-base-content/60">A restart goes back to the server's settings.</span>
        </div>
      </div>
    </div>
    """
  end

  attr :writes, :map, required: true
  attr :lag_limit, :integer, required: true

  # Saving player progress (BezgelorDb.WriteBehind): the client is told first, the
  # database follows; this is how far behind it is.
  defp write_behind(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow" id="write-behind">
      <div class="card-body">
        <h2 class="card-title">Saving player progress</h2>
        <p class="text-sm text-base-content/70">
          Loot, experience, credits and quest progress reach the player first and are written to the
          database just after, by one writer per character. A crash of the server loses what is still
          queued. Lag above {@lag_limit} ms, or a dropped write, raises an alert.
        </p>
        <div class="stats stats-vertical sm:stats-horizontal bg-base-100 w-full overflow-x-auto">
          <div class="stat">
            <div class="stat-title">Queued now</div>
            <div class="stat-value" id="writes-queued">{@writes.queued}</div>
            <div class="stat-desc">{@writes.characters} characters</div>
          </div>
          <div class="stat">
            <div class="stat-title">Oldest queued</div>
            <div
              class={["stat-value", @writes.oldest_ms > @lag_limit && "text-error"]}
              id="writes-oldest"
            >
              {@writes.oldest_ms}<span class="text-base"> ms</span>
            </div>
          </div>
          <div class="stat">
            <div class="stat-title">Lag, last 5 minutes</div>
            <div
              class={["stat-value", @writes.lag.p95_ms > @lag_limit && "text-error"]}
              id="writes-lag"
            >
              {@writes.lag.p95_ms}<span class="text-base"> ms p95</span>
            </div>
            <div class="stat-desc">worst {@writes.lag.max_ms} ms, {@writes.lag.samples} writes</div>
          </div>
          <div class="stat">
            <div class="stat-title">Retries</div>
            <div class="stat-value" id="writes-retried">{MetricsData.short(@writes.retried)}</div>
            <div class="stat-desc">since start, {MetricsData.short(@writes.written)} written</div>
          </div>
          <div class="stat">
            <div class="stat-title">Dropped</div>
            <div class={["stat-value", @writes.dropped > 0 && "text-error"]} id="writes-dropped">
              {@writes.dropped}
            </div>
            <div class="stat-desc">since start</div>
          </div>
        </div>

        <div :if={@writes.top != []} class="overflow-x-auto">
          <h3 class="font-semibold mt-2">Longest queues</h3>
          <table class="table table-sm" id="write-queues">
            <thead>
              <tr>
                <th>Character</th>
                <th class="text-right">Queued</th>
                <th class="text-right">Oldest</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={q <- @writes.top} id={"write-queue-#{q.character_id}"}>
                <td>
                  <.link
                    :if={q.character_id > 0}
                    navigate={"/admin/characters/#{q.character_id}"}
                    class="link"
                  >
                    {q.character_id}
                  </.link>
                  <span :if={q.character_id <= 0}>{q.character_id}</span>
                </td>
                <td class="text-right">{q.jobs}</td>
                <td class="text-right">{q.oldest_ms} ms</td>
              </tr>
            </tbody>
          </table>
        </div>

        <div :if={@writes.recent_drops != []} class="overflow-x-auto">
          <h3 class="font-semibold mt-2 text-error">Last dropped writes</h3>
          <p class="text-xs text-base-content/60">
            Each failed every retry: the player was told of a change the database never got. The log has
            the details ([WriteBehind] errors).
          </p>
          <table class="table table-sm" id="write-drops">
            <thead>
              <tr>
                <th>When (UTC)</th>
                <th>Character</th>
                <th>What</th>
                <th>Reason</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={d <- @writes.recent_drops}>
                <td class="whitespace-nowrap">{Calendar.strftime(d.at, "%Y-%m-%d %H:%M:%S")}</td>
                <td>{d.character_id}</td>
                <td>{d.what}</td>
                <td class="font-mono text-xs break-all">{d.reason}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>
    """
  end

  defp worst(zones, key), do: zones |> Enum.map(&Map.fetch!(&1, key)) |> Enum.max(fn -> nil end)

  @doc "The active alerts as banners (also used by the admin dashboard)."
  attr :alerts, :list, required: true

  def alert_banner(assigns) do
    ~H"""
    <div :if={@alerts != []} id="alert-banner" class="space-y-2" role="alert">
      <div
        :for={alert <- @alerts}
        class={["alert", if(alert.severity == :critical, do: "alert-error", else: "alert-warning")]}
      >
        <.icon name="hero-exclamation-triangle" class="size-5" />
        <span>{alert.message}</span>
      </div>
    </div>
    """
  end

  attr :chart, :map, required: true
  attr :count, :integer, required: true

  defp chart(assigns) do
    series = assigns.chart.series
    floor = Map.get(assigns.chart, :floor, 1)
    y_max = MetricsData.y_max(series, floor) * 1.1
    threshold = Map.get(assigns.chart, :threshold)

    assigns =
      assign(assigns,
        box: MetricsData.box(),
        y_max: y_max,
        lines:
          series
          |> Enum.with_index()
          |> Enum.map(fn {s, i} ->
            %{
              label: s.label,
              last: s.last,
              color: Enum.at(@colors, rem(i, length(@colors))),
              polylines: MetricsData.polylines(s, assigns.count, y_max)
            }
          end),
        threshold_y: threshold && MetricsData.y(threshold, y_max)
      )

    ~H"""
    <div class="card bg-base-100 shadow" id={"chart-#{@chart.id}"}>
      <div class="card-body p-4 gap-2">
        <div class="flex items-baseline justify-between gap-2">
          <h3 class="font-semibold">{@chart.title}</h3>
          <span class="text-xs text-base-content/50">max {MetricsData.short(@y_max / 1.1)}</span>
        </div>
        <svg
          viewBox={"0 0 #{@box.width} #{@box.height}"}
          class="w-full h-auto"
          role="img"
          aria-label={"#{@chart.title}: " <> Enum.map_join(@lines, ", ", &"#{&1.label} #{MetricsData.short(&1.last)}")}
        >
          <line
            x1="0"
            y1={@box.height - 6}
            x2={@box.width}
            y2={@box.height - 6}
            class="stroke-base-content/20"
            stroke-width="1"
          />
          <line
            :if={@threshold_y}
            x1="0"
            y1={@threshold_y}
            x2={@box.width}
            y2={@threshold_y}
            class="stroke-error"
            stroke-width="1"
            stroke-dasharray="4 3"
          />
          <g :for={line <- @lines} class={line.color}>
            <polyline
              :for={points <- line.polylines}
              points={points}
              fill="none"
              stroke="currentColor"
              stroke-width="2"
              stroke-linejoin="round"
              stroke-linecap="round"
              vector-effect="non-scaling-stroke"
            />
          </g>
        </svg>
        <ul class="flex flex-wrap gap-x-4 gap-y-1 text-xs">
          <li :for={line <- @lines} class="flex items-center gap-1">
            <span class={["inline-block size-2 rounded-full bg-current", line.color]}></span>
            {line.label}: <span class="font-mono">{MetricsData.short(line.last)}</span>
          </li>
          <li :if={@lines == []} class="text-base-content/50">no data yet</li>
        </ul>
        <p :if={Map.get(@chart, :note)} class="text-xs text-base-content/50">{@chart.note}</p>
      </div>
    </div>
    """
  end
end
