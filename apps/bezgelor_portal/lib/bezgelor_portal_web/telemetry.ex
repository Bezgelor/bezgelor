defmodule BezgelorPortalWeb.Telemetry do
  use Supervisor
  import Telemetry.Metrics

  def start_link(arg) do
    Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
  end

  @impl true
  def init(_arg) do
    children =
      [
        # Telemetry poller will execute the given period measurements
        # every 10_000ms. Learn more here: https://hexdocs.pm/telemetry_metrics
        {:telemetry_poller, measurements: periodic_measurements(), period: 10_000}
      ] ++ exporter()

    Supervisor.init(children, strategy: :one_for_one)
  end

  # The Prometheus endpoint (`GET 127.0.0.1:$METRICS_PORT/metrics`): started only when METRICS_PORT is set.
  defp exporter do
    case Application.get_env(:bezgelor_portal, :metrics_port) do
      port when is_integer(port) -> [{BezgelorPortalWeb.Telemetry.Exporter, port: port}]
      _ -> []
    end
  end

  @doc """
  The metrics the `/metrics` endpoint exports: this list derived for Prometheus (summaries as
  distributions, no per-instance or per-player labels) plus the per-zone, alert-input and
  alert metrics. See `BezgelorPortalWeb.Telemetry.Export`.
  """
  defdelegate export_metrics, to: BezgelorPortalWeb.Telemetry.Export, as: :metrics

  # The game server's metrics (gameplay counters, zone tick, database, VM) come from
  # BezgelorWorld.Telemetry; LiveDashboard at /admin/dashboard charts this whole list.
  def metrics do
    [
      # Phoenix Metrics
      summary("phoenix.endpoint.start.system_time",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.endpoint.stop.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.start.system_time",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.exception.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.stop.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.socket_connected.duration",
        unit: {:native, :millisecond}
      ),
      sum("phoenix.socket_drain.count"),
      summary("phoenix.channel_joined.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.channel_handled_in.duration",
        tags: [:event],
        unit: {:native, :millisecond}
      ),

      # Client Connection Stats (from game client)
      summary("bezgelor.client.connection.rtt_ms",
        tags: [:character_name],
        unit: :millisecond,
        description: "Client round-trip time (ping)"
      ),
      summary("bezgelor.client.connection.bytes_received_per_sec",
        tags: [:character_name],
        unit: :byte,
        description: "Client network receive rate"
      ),
      summary("bezgelor.client.connection.bytes_sent_per_sec",
        tags: [:character_name],
        unit: :byte,
        description: "Client network send rate"
      ),
      last_value("bezgelor.client.connection.entity_count",
        tags: [:character_name],
        description: "Entities tracked by client"
      ),

      # Client Framerate Stats
      summary("bezgelor.client.framerate.recent_fps",
        tags: [:character_name],
        description: "Client recent average FPS"
      ),
      summary("bezgelor.client.framerate.session_fps",
        tags: [:character_name],
        description: "Client session average FPS"
      ),
      summary("bezgelor.client.framerate.highest_frame_time_us",
        tags: [:character_name],
        unit: :microsecond,
        description: "Slowest frame time (for detecting stutters)"
      ),

      # Client Watchdog Stats
      summary("bezgelor.client.watchdog.buffer_time_ms",
        tags: [:character_name],
        unit: :millisecond,
        description: "Client main loop buffer time (should be ~1000ms)"
      )
    ] ++ bot_metrics() ++ BezgelorWorld.Telemetry.metrics()
  end

  # Player bots (docs/design/bot-link.md). No tag for what a program asks: that word is the program's own.
  defp bot_metrics do
    [
      last_value("bezgelor.bot.population.online", description: "Bots in the world"),
      last_value("bezgelor.bot.population.hot", description: "Bots near people"),
      last_value("bezgelor.bot.population.warm", description: "Bots awake alone"),
      last_value("bezgelor.bot.population.parked", description: "Parked bots"),
      last_value("bezgelor.bot.population.waiting", description: "Bots that wait to enter"),
      last_value("bezgelor.bot.population.programs", description: "Connected bot programs"),
      last_value("bezgelor.bot.population.memory",
        unit: :byte,
        description: "Memory of the bots"
      ),
      counter("bezgelor.bot.asked.count", description: "What bots were asked to do"),
      counter("bezgelor.bot.refused.count", tags: [:reason], description: "Of that, refused"),
      counter("bezgelor.bot.attach.count", description: "Bots given to a program"),
      counter("bezgelor.bot.detach.count", tags: [:reason], description: "Bots that left"),
      counter("bezgelor.bot.sign_in_refused.count", description: "Programs not let in"),
      counter("bezgelor.bot.unreadable.count",
        description: "Server messages a bot's client could not read"
      ),
      summary("bezgelor.bot.link.latency_ms",
        unit: :millisecond,
        description: "How long programs take to answer a ping"
      )
    ]
  end

  defp periodic_measurements do
    [
      # A module, function and arguments to be invoked periodically.
      # This function must call :telemetry.execute/3 and a metric must be added above.
      # {BezgelorPortalWeb, :count_users, []}
    ]
  end
end
