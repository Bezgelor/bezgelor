import Config

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :bezgelor_portal, BezgelorPortalWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "jDrJpVd8YZ7YWnz7ItQqfszsv++I/eX/LNs4l39qGUvh2egs939PwhoG2PqJxM2z",
  server: false

# The website tests run with a Discord invite set (the unset case is tested on its own).
config :bezgelor_portal, :discord_invite_url, "https://discord.gg/test-invite"

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Test database configuration. Each git worktree under
# worktrees/agent-<id> (parallel checkouts) gets its own test database, so concurrent test
# runs don't block on each other's sandbox transactions; `mix test` creates and
# migrates it first (the per-app `test` aliases).
worktree_suffix =
  case Regex.run(~r{/worktrees/agent-([0-9a-f]+)}, __DIR__) do
    [_, id] -> "_" <> String.slice(id, 0, 10)
    _ -> ""
  end

config :bezgelor_db, BezgelorDb.Repo,
  database: "bezgelor_test#{worktree_suffix}#{System.get_env("MIX_TEST_PARTITION")}",
  # Ecto creates the test databases from template1, which on some hosts is SQL_ASCII. A UTF8 database
  # cannot be created from it, so the tests (and the two-node test's second database) use template0.
  template: "template0",
  encoding: "UTF8",
  username: System.get_env("POSTGRES_USER", "bezgelor"),
  password: System.get_env("POSTGRES_PASSWORD", "bezgelor_dev"),
  hostname: System.get_env("POSTGRES_HOST", "localhost"),
  port: String.to_integer(System.get_env("POSTGRES_PORT", "5433")),
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10,
  # A test's sandbox is one connection shared with every process it starts and the global
  # ones (Friends, Moderation, Chat). DBConnection's load shedding (queue_target 50 ms per
  # queue_interval 1 s) dropped the test's own query when they kept that connection busy on a
  # loaded machine ("connection not available and request was dropped from queue", bez-g7k).
  # In a test a busy connection is something to wait for, within the test's own timeout.
  queue_target: 60_000,
  queue_interval: 60_000

# The test-only time scale (BezgelorCore.TimeScale): 1 is off. Only a test build reads this key,
# and config/runtime.exs never does. The day-one e2e test turns it on from DAY_ONE_TIME_SCALE.
config :bezgelor_core, :time_scale, 1

# Don't start servers during tests
config :bezgelor_auth, start_server: false
config :bezgelor_realm, start_server: false
config :bezgelor_world, start_server: false


# The realm monitor polls the database from its own process; tests own their connections.
config :bezgelor_world, start_realm_monitor: false

# The start-up task does not build the lookup tables (BezgelorWorld.Warmup) in tests: they are built
# by the test that needs them, as before, and a suite does not spend the first seconds on them.
config :bezgelor_world, :warmup, false

# No slow-tick lines in tests (Zone.TickPhases): a loaded test machine makes ticks of 40 ms and more. The tests of
# the line set it themselves.
config :bezgelor_world, zone_slow_tick_ms: nil

# The tests of one file share one database connection: an answer that waits for it is not a slow database
# (`BezgelorWorld.Zone.Stored`).
config :bezgelor_world, database_slow_ms: 5_000

# The VM allows one system monitor per node; a test that needs it starts its own
# (BezgelorWorld.Telemetry.SysMonitorTest).
config :bezgelor_world, :sys_monitor, enabled: false

# No live event calendar: tests switch the holidays themselves, whatever today's date is.
config :bezgelor_world, live_event_calendar: false

# No listener for the REST API either: the dev server (or another test run) may hold
# its port, and tests call the router directly through Plug.Test.
config :bezgelor_api, start_server: false

# No Bot Link listener either: the tests of bezgelor_bots start their own on a free port.
config :bezgelor_bots, enabled: false

# The health report's warm-up window is off in tests (the report is "ok", not "starting", in the first
# 90 s of the test VM); the warm-up's own tests set it.
config :bezgelor_api, :health_warmup, window_s: 0

# Tests check retail's damage numbers: creatures hit as hard as the data says.
config :bezgelor_world, creature_damage_multiplier: 1.0
config :bezgelor_world, gathering_tool_damage_multiplier: 1.0

# Don't spawn every world's creatures (67k+) at startup in tests; tests that need
# zones start them explicitly.
config :bezgelor_world, initialize_zones: false

# Zones build their own spawn lists: a stored one outlives the test that built it, and tests change
# data without a reload. The spawn list tests turn it on (Zone.SpawnDefs).
config :bezgelor_world, spawn_def_cache: false

# The arrival grace (BezgelorWorld.Zone.Arrival) is off: session tests fight and start events
# right after entering. arrival_grace_test.exs turns it on.
config :bezgelor_world, arrival_grace_ms: 0

# Class innate passives (stance auras) are cast on zone entry; off in tests so
# zone tests see only the packets they cause (tests of passives turn it on).
config :bezgelor_world, innate_passives: false

# Staged fights (Zone.Sparring) send spell packets of their own; off in tests for the
# same reason (the sparring tests turn it on).
config :bezgelor_world, sparring: false

# The marketplace sweeper ends orders from its own process; tests call it themselves.
config :bezgelor_world, marketplace_sweep: false

# The guild manager loads its guilds from its own process, which a test's sandbox
# cannot cover (tests reload it).
config :bezgelor_world, guild_autoload: false

# A taxi's takeoff, landing and exit animations (2 s, 3.4 s and 1.3 s in the
# game) are waited for in a few milliseconds, and it climbs and comes down 20
# times faster; so are a quest vehicle's set-down beat and parking (0.5 s and
# 3 s); the tests check the packets' order.
config :bezgelor_world,
  taxi_takeoff_ms: 60,
  taxi_landing_ms: 60,
  taxi_vanish_ms: 60,
  taxi_vertical_speed: 100.0,
  vehicle_route_set_down_ms: 60,
  vehicle_route_park_ms: 60

config :logger, level: :warning

# The event stream writes to memory in tests (the buffer has no sandbox connection);
# database tests of the Postgres sink call it directly. No maintenance jobs, no stored
# toggles or salt.
config :bezgelor_events,
  sink: Bezgelor.Events.Sink.Memory,
  maintenance: false,
  persist: false,
  ip_salt: "test-salt"

# The feed of runs is off in tests; its own tests start its processes themselves, on this database.
config :bezgelor_runs, Bezgelor.Runs.Repo,
  database: "bezgelor_runs_test#{worktree_suffix}#{System.get_env("MIX_TEST_PARTITION")}",
  template: "template0",
  encoding: "UTF8",
  username: System.get_env("POSTGRES_USER", "bezgelor"),
  password: System.get_env("POSTGRES_PASSWORD", "bezgelor_dev"),
  hostname: System.get_env("POSTGRES_HOST", "localhost"),
  port: String.to_integer(System.get_env("POSTGRES_PORT", "5433"))

config :bezgelor_world, send_archive_updates: true

# The permission registry and role rules are written by the tests that need them (the sandbox
# is not there yet when the application boots).
config :bezgelor_db, sync_permissions_at_boot: false

# Player bug reports: tests never touch the repository's own `.beads` tracker. The sync job is off
# and the workspace does not exist; the tests that sync use a temporary `br` workspace of their own.
config :bezgelor_world, :bug_reports,
  sync_enabled: false,
  workspace: "/nonexistent/bezgelor-test-no-beads"

# Login notices: no chat lines or windows after every test login. The tests that check them turn
# them on (with a short delay) themselves.
config :bezgelor_world, :notices, enabled: false

# The death dialog (BezgelorWorld.Death): its own tests set the gentle and retail values.
# Elsewhere a test's Wake Here works as before the flow existed: at once, free, without a
# cooldown, and in instances too.
config :bezgelor_world, :death_overrides, %{
  countdown_ms: 0,
  wake_here_cooldown_ms: 0,
  cost: 0,
  wake_here_everywhere: true
}

# Trust checks (BezgelorProtocol.TrustChecks): :log, so the day-one bot and the e2e clients,
# which move and send far faster than a client, keep working; their violations are logged.
# The checks' own tests set :reject themselves.
config :bezgelor_protocol, :trust_checks,
  movement: [mode: :log],
  rate_limit: [mode: :log],
  zone: [source: :server]

# Connection limits (BezgelorProtocol.ConnectionLimits): the e2e clients and the day-one bots all
# connect from 127.0.0.1, so the per-address cap is far above production's. The limits' own tests
# set theirs.
config :bezgelor_protocol, :connection_limits,
  game: [max_per_ip: 10_000],
  sts: [max_per_ip: 10_000]
