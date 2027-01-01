defmodule BezgelorWorld.Application do
  @moduledoc """
  OTP Application for the World Server.

  ## Overview

  The World Server handles:
  - Session key validation from Realm Server
  - Character list management (create, select, delete)
  - World entry (Phase 6)

  Listens on port 24000 by default.

  ## Configuration

  Configure in `config/config.exs` or environment variables:

      config :bezgelor_world,
        host: "0.0.0.0",
        port: 24000

  Or set `WORLD_HOST` and `WORLD_PORT` environment variables.
  """

  use Application
  require Logger

  # The zone instances' supervisor: how long its instances may take to stop.
  @zone_shutdown_ms 5_000
  # After the group finder's restart notice, a moment for it to reach the players.
  @restart_notice_grace_ms 500

  @impl true
  def start(_type, _args) do
    # A public server must not run with every account an administrator.
    BezgelorWorld.GmGuard.enforce!()
    # Nor production with default roles that make every account a tester or staff.
    BezgelorWorld.InstanceGuard.enforce!()
    # Nor a test world (Arboria) as live or on live's database.
    BezgelorWorld.TestWorldGuard.enforce!()
    # The live events (holidays) that are on.
    BezgelorWorld.LiveEvents.announce()
    # Register world handlers with packet registry before starting supervision tree
    # This breaks the compile-time dependency from protocol to world layer
    BezgelorWorld.HandlerRegistration.register_all()
    # Online characters' reputation for the zones' faction checks (Progress.ReputationCache).
    BezgelorWorld.Progress.ReputationCache.init()
    # Online characters' achievements, titles and tradeskill tiers for the player spell unit
    # (Progress.PlayerCache).
    BezgelorWorld.Progress.PlayerCache.init()
    # The players in god mode (`/c death god`, a test tool).
    BezgelorWorld.GodMode.init()
    # The day's wishes at the housing Wishing Wells (Housing.Wishes).
    BezgelorWorld.Housing.Wishes.init()
    # The commodity exchange's short price memory (Marketplace.PriceMemory).
    BezgelorWorld.Marketplace.PriceMemory.init()

    # Realm-wide processes; each zone instance owns its own players and creatures.
    base_children = [
      # Metrics store, poller and alert rules (foundation F9); first, so the
      # zones' first ticks are recorded.
      BezgelorWorld.Telemetry,
      BezgelorWorld.WorldManager,
      # Registry for zone instance processes
      {Registry, keys: :unique, name: BezgelorWorld.ZoneRegistry},
      # Each open world's spawn list, built once and shared by its zones (Zone.SpawnDefs)
      BezgelorWorld.Zone.SpawnDefs,
      # Every authenticated world connection by account id, in the world or not, for kicks
      {Registry, keys: :duplicate, name: BezgelorWorld.AccountConnections},
      # One supervisor per running world (Zone.WorldSupervisor), by world id
      {Registry, keys: :unique, name: BezgelorWorld.WorldRegistry},
      # Dynamic supervisor for the world supervisors and their zone instances (5s shutdown)
      Supervisor.child_spec(BezgelorWorld.Zone.InstanceSupervisor, shutdown: @zone_shutdown_ms),
      # Instanced maps: which instance a player enters, map locks, lockouts, resets (F4)
      BezgelorWorld.Instances.Manager,
      # Groups (parties) across zone instances (NexusForever GroupServer)
      BezgelorWorld.Group.Manager,
      # The group finder: queues, role checks, proposals and matches (NexusForever Matching)
      BezgelorWorld.Matching.Manager,
      # Guilds, circles, communities, war parties and arena teams across zones
      # (NexusForever GlobalGuildManager), persisted
      BezgelorWorld.Guild.Manager,
      # Pending housing neighbour invites (BezgelorWorld.Housing.Neighbours)
      BezgelorWorld.Housing.Invites,
      # Mail across characters and zones: pushes, timed delivery, expiry, send rate limit
      BezgelorWorld.Mail.Service,
      # Player bug reports: recent casts and targets, the log buffer, the br sync job
      BezgelorWorld.BugReport.Supervisor,
      # The connections whose Field Kit addon has its channel open, for pushes (a Registry)
      BezgelorWorld.FieldKit,
      # Login notices: sends the active notices a few seconds after a login (docs/design/login-notices.md)
      BezgelorWorld.Notices,
      # When each character may use /c stuck again (an ETS table that outlives zone changes)
      BezgelorWorld.Stuck.Cooldowns,
      # Group loot that stays tradable to the group for a while (an ETS table that outlives zone changes)
      BezgelorWorld.Trade.GroupWindow,
      # Ends commodity orders and auctions whose time is up (everything it ends is in the database)
      BezgelorWorld.Marketplace.Sweeper,
      # The new quest day at 10:00 UTC for the players who are online (ServerQuestPeriodicReset)
      BezgelorWorld.Quest.DayReset,
      # Recent loot hand-outs for the portal (an ETS window the zones write to)
      BezgelorWorld.Loot.DropLog,
      # Per-player progression (achievements, titles, reputation): trackers are
      # found by character id and supervised apart from connections and zones
      {Registry, keys: :unique, name: BezgelorWorld.Progress.Registry},
      {DynamicSupervisor, strategy: :one_for_one, name: BezgelorWorld.Progress.Supervisor},
      # Friends, ignores, presence, chat channels, whispers, moderation (NexusForever
      # FriendshipServer / ChatServer / CharacterServer)
      BezgelorWorld.Social.Supervisor
    ]

    # The dates of the live events: turns holidays on and off (docs/design/live-events.md).
    base_children =
      if BezgelorWorld.LiveEvents.Calendar.enabled?(),
        do: base_children ++ [BezgelorWorld.LiveEvents.Calendar],
        else: base_children

    # Player-to-player trades: a registry by character id and a supervisor for the
    # per-pair trade processes (BezgelorWorld.Trade).
    base_children = base_children ++ BezgelorWorld.Trade.children()

    server_children =
      if Application.get_env(:bezgelor_world, :start_server, true) do
        host = Application.get_env(:bezgelor_world, :host, "0.0.0.0")
        port = Application.get_env(:bezgelor_world, :port, 24000)
        Logger.info("Starting World Server on #{host}:#{port}")

        # Start the TCP listener for world connections
        world_listener_children(
          host: host,
          port: port,
          handler: BezgelorProtocol.Connection,
          handler_opts: [connection_type: :world],
          name: :world_listener
        )
      else
        Logger.info("World Server disabled (start_server: false)")
        []
      end

    # Realm health monitor (marks current realm online, monitors others). It queries the
    # database from its own process on a timer, which a test's sandbox cannot cover, so
    # the test environment turns it off.
    monitor_children =
      if Application.get_env(:bezgelor_world, :start_realm_monitor, true),
        do: [BezgelorWorld.RealmMonitor],
        else: []

    children = monitor_children ++ base_children ++ server_children
    opts = [strategy: :one_for_one, name: BezgelorWorld.Supervisor]

    # Created here (application master owns it) so it outlives any single worker.
    BezgelorWorld.CreatureViewers.init_table()
    BezgelorWorld.Social.Tables.init()
    BezgelorWorld.Spell.EffectCoverage.init_table()
    BezgelorProtocol.PacketStats.init()
    # Achievements consume the event stream (F12).
    BezgelorWorld.Progress.Feed.attach()
    # A suspension kicks the account's live sessions (BezgelorDb.Accounts.create_suspension/3).
    BezgelorWorld.SuspensionKick.attach()
    # 2-Step Verification turned on or off gives or takes its reward in play (BezgelorDb.TwoFactor).
    BezgelorWorld.Account.TwoStepReward.attach()

    result = Supervisor.start_link(children, opts)

    if match?({:ok, _}, result) and Application.get_env(:bezgelor_world, :start_server, true),
      do: Bezgelor.Events.emit(:server_started, %{server: :world, port: Application.get_env(:bezgelor_world, :port, 24000)})

    warmup? = Application.get_env(:bezgelor_world, :warmup, true)

    # The lookup tables every zone reads as it loads (the quest giver and target group lookups, which
    # scan Creature2, the pass-through units, the objective and faction tables, the live events' quests)
    # are built once, here, and the zones start when they are done (`BezgelorWorld.StartUp`): built by each
    # zone for itself, at the same time, they cost several times the memory. A step that fails or runs
    # too long is logged and the zones start anyway. The application's start does not wait for it, and the
    # world listener above is up before it: a zone a player starts meanwhile loads after the tables.
    after_tables = fn ->
      # The rest, behind the zones: they start at the same time, and their first ticks must not wait
      # for these tables (at the 07:37 start six zones' first ticks were 0.7 to 3.9 s late). It starts
      # now, not before, so that no table is built twice.
      Task.start(fn ->
        Process.flag(:priority, :low)
        # Every quest's info, kept (about 20 MB).
        BezgelorWorld.Quest.Info.warm()
        # A world's spawns are large; read the Holo-Crypts before a revive in a zone has to.
        BezgelorWorld.HoloCrypt.warm()
        # The other lookup tables that are otherwise built by a zone's first message (a first
        # enter, quest accept or class pet cast after a start took 0.3 to 3 s for them).
        if warmup?, do: BezgelorWorld.Warmup.run()
      end)

      if match?({:ok, _}, result) and
           Application.get_env(:bezgelor_world, :initialize_zones, true) do
        # Small delay to ensure all processes are ready
        Process.sleep(100)
        BezgelorWorld.Zone.Manager.initialize_zones()
      end
    end

    BezgelorWorld.StartUp.start(BezgelorWorld.StartUp.tables(warmup?), after_tables)

    result
  end

  @doc """
  The world listener's place in the tree. A test world that takes live's players
  (`BezgelorProtocol.Handoff.client?/0`, docs/design/test-world.md) leaves it to the handoff
  gate, which opens it only while live speaks this build's contract; every other server starts
  it directly, as it always has.
  """
  @spec world_listener_children(keyword()) :: [{module(), keyword()}]
  def world_listener_children(listener) do
    if BezgelorProtocol.Handoff.client?() do
      BezgelorProtocol.Handoff.Entry.init_tickets()

      [
        {DynamicSupervisor, name: BezgelorWorld.Handoff.ListenerSupervisor, strategy: :one_for_one},
        {BezgelorWorld.Handoff.Gate, listener: listener, supervisor: BezgelorWorld.Handoff.ListenerSupervisor}
      ]
    else
      [{BezgelorProtocol.TcpListener, listener}]
    end
  end

  @impl true
  def prep_stop(state) do
    if Application.get_env(:bezgelor_world, :start_server, true) do
      Bezgelor.Events.emit(:server_stopped, %{server: :world, reason: :shutdown})
      announce_restart_to_queues()
    end

    state
  end

  @doc """
  The longest each step of a clean stop may take, in milliseconds, in the order
  the steps run. `init:stop/0` (SIGTERM, from `systemctl stop`) stops the
  applications in the reverse of their start order, and each supervisor its
  children in the reverse of theirs, one after another, so the worst case is
  the sum. `deploy/systemd/bezgelor.service`'s `TimeoutStopSec` must cover it
  (a test checks): past it systemd kills the VM, and whatever is still queued
  for the database (`BezgelorDb.WriteBehind`) is lost. A stop with nothing slow
  takes a few seconds.

    * `website`: the portal's endpoint (Bandit) waits for open connections
      (Thousand Island's `shutdown_timeout`, default 15 s).
    * `health_api`: the API's Plug.Cowboy drainer and its connections (5 s each).
    * `goodbye`: this application's `prep_stop/1`, the group finder's restart
      notice to queued players.
    * `world_connections`: the world listener's connections end, each logging
      its player out (`BezgelorProtocol.Connection.terminate/2`), in parallel.
    * `zones`: the zone instances' supervisor.
    * `realm_and_auth`: the realm and auth listeners' connections.
    * `events`: `bezgelor_events` writes its buffered events and rollups
      (`prep_stop`, two calls of up to 30 s) and its two writers stop (5 s each).
    * `write_behind`: `bezgelor_db` stops every character's writer, which
      writes what is queued (in parallel), before the Repo.
  """
  @spec stop_budget() :: keyword(non_neg_integer())
  def stop_budget do
    connections = BezgelorProtocol.TcpListener.connection_shutdown_ms()

    [
      website: 15_000,
      health_api: 10_000,
      goodbye:
        BezgelorWorld.Matching.Manager.announce_restart_timeout_ms() + @restart_notice_grace_ms,
      world_connections: connections,
      zones: @zone_shutdown_ms,
      realm_and_auth: 2 * connections,
      events: 30_000 + 30_000 + 2 * 5_000,
      write_behind: BezgelorDb.WriteBehind.Writer.shutdown_ms()
    ]
  end

  # The group finder's queues are in memory and a restart empties them: tell the
  # players waiting in them, while their connections are still up (designed-values.md,
  # "Matching (group finder) and expeditions").
  defp announce_restart_to_queues do
    case BezgelorWorld.Matching.Manager.announce_restart() do
      %{queued: queued, in_matches: in_matches} when queued + in_matches > 0 ->
        Logger.info("[Matching] restart: told #{queued} queued players and #{in_matches} players in matches")
        # The notices are casts to the connections; let them go out before the sockets close.
        Process.sleep(@restart_notice_grace_ms)

      _ ->
        :ok
    end
  catch
    kind, reason -> Logger.warning("[Matching] restart notice failed: #{inspect({kind, reason}, limit: 5)}")
  end
end
