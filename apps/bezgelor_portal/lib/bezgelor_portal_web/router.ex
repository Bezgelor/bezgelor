defmodule BezgelorPortalWeb.Router do
  use BezgelorPortalWeb, :router

  import Phoenix.LiveDashboard.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {BezgelorPortalWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug BezgelorPortalWeb.Plugs.FetchCurrentAccount
  end

  # A page the browser keeps no copy of: it can hold backup codes (TotpSetupLive).
  pipeline :not_stored do
    plug :no_store
  end

  # An image behind the sign-in: the session and the account, no HTML negotiation or layout.
  pipeline :holotable_image do
    plug :fetch_session
    plug :put_secure_browser_headers
    plug BezgelorPortalWeb.Plugs.FetchCurrentAccount
  end

  # Caddy's forward_auth request for Grafana (GrafanaAuthController): the session and the account. No
  # HTML negotiation: the request carries the headers of whatever Grafana's page asked for (JSON,
  # images, a websocket), and a 406 would lock the operator out.
  pipeline :forward_auth do
    plug :fetch_session
    plug :fetch_flash
    plug BezgelorPortalWeb.Plugs.FetchCurrentAccount
  end

  # The OpenID Connect provider's answers to another site's server (OidcController): no session, so no
  # CSRF token, and no content negotiation.
  pipeline :oidc_api do
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # The store banners the game client fetches (#2071): no browser pipeline, no session.
  scope "/banners", BezgelorPortalWeb do
    get "/data.json", StoreBannerController, :data
    get "/uploads/:file", StoreBannerController, :upload
  end

  # The release notes for feed readers and programs: no session, and no HTML negotiation.
  scope "/community", BezgelorPortalWeb do
    get "/release-notes.atom", ReleaseNotesFeedController, :atom
    get "/release-notes.json", ReleaseNotesFeedController, :data
  end

  # The public website's pictures, from a folder outside the repository (BezgelorPortalWeb.SiteImages):
  # no session, no layout.
  scope "/media", BezgelorPortalWeb do
    get "/:file", SiteImageController, :show
  end

  # Signing in to another site with a Bezgelor account (docs/design/openid-provider.md). 404 without
  # its settings.
  scope "/", BezgelorPortalWeb do
    pipe_through :oidc_api

    get "/.well-known/openid-configuration", OidcController, :discovery
    get "/oauth/jwks", OidcController, :jwks
    post "/oauth/token", OidcController, :token
  end

  scope "/oauth", BezgelorPortalWeb do
    pipe_through :browser

    get "/authorize", OidcController, :authorize
    get "/continue", OidcController, :continue
    get "/consent", OidcController, :consent
    post "/consent", OidcController, :decide
    post "/confirm-email", OidcController, :confirm_email
  end

  # Public routes (no auth required)
  scope "/", BezgelorPortalWeb do
    pipe_through :browser

    get "/", PageController, :home

    # Feature pages
    get "/features", FeatureController, :index
    get "/features/races", FeatureController, :races
    get "/features/classes", FeatureController, :classes
    get "/features/combat", FeatureController, :combat
    get "/features/housing", FeatureController, :housing
    get "/features/paths", FeatureController, :paths
    get "/features/dungeons", FeatureController, :dungeons

    # Content pages
    get "/about", ContentController, :about
    get "/terms", ContentController, :terms
    get "/privacy", ContentController, :privacy
    get "/download", ContentController, :download
    get "/downloads/field-kit.zip", DownloadController, :field_kit
    get "/downloads/bezgelor-linux.sh", DownloadController, :linux_installer
    get "/downloads/bezgelor-launcher.bat", DownloadController, :windows_launcher
    get "/community", ContentController, :community
    get "/community/release-notes", ContentController, :release_notes
    get "/community/docs", DocsController, :index
    get "/community/docs/reports/:name", DocsController, :report
    get "/community/docs/:slug", DocsController, :show
    get "/help", HelpController, :index
    get "/help/:slug", HelpController, :show
    get "/news", ContentController, :news

    # Forgotten passwords. The mailed link carries its code after "#", never in the address
    # the server sees; the page posts it in the body.
    get "/forgot-password", PasswordResetController, :request_form
    post "/forgot-password", PasswordResetController, :request
    get "/reset-password", PasswordResetController, :new
    post "/reset-password", PasswordResetController, :create

    # The test cases of the testing server (404 on every other instance)
    get "/qa", QaController, :index
    get "/qa/:id", QaController, :show

    # Auth callback (not LiveView): a POST from the sign-in and two-factor pages, so the
    # token is in the body, never in a URL (AuthController.callback/2)
    post "/auth/callback", AuthController, :callback
  end

  # Auth LiveView routes with auth layout
  live_session :auth,
    layout: {BezgelorPortalWeb.Layouts, :auth} do
    scope "/", BezgelorPortalWeb do
      pipe_through :browser

      live "/login", LoginLive, :index
      live "/register", RegisterLive, :index
      live "/auth/totp-verify", TotpVerifyLive, :index
    end
  end

  # Remaining public routes
  scope "/", BezgelorPortalWeb do
    pipe_through :browser

    get "/verify/:token", VerificationController, :verify
    # Opening the link changes nothing; the page posts the current password.
    get "/verify-email-change/:token", EmailChangeController, :show
    post "/verify-email-change/:token", EmailChangeController, :confirm
    delete "/logout", AuthController, :logout
    # Discord account linking (docs/design/discord-link.md): the start after a fresh password or
    # code, and Discord's redirect back. Signed in; 404 without a Discord application.
    post "/settings/discord/link", DiscordLinkController, :start
    get "/settings/discord/callback", DiscordLinkController, :callback
    # Also allow GET for simple links
    get "/logout", AuthController, :logout
  end

  # Authenticated routes
  live_session :authenticated,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_auth}],
    layout: {BezgelorPortalWeb.Layouts, :app} do
    scope "/", BezgelorPortalWeb do
      pipe_through :browser

      live "/dashboard", DashboardLive, :index
      # The account's own bug reports, all of them (the dashboard shows the ten newest)
      live "/dashboard/bug-reports", MyBugReportsLive, :index
      # The account's own ideas (/c idea), all of them (the dashboard shows the ten newest)
      live "/dashboard/ideas", MyIdeasLive, :index
      live "/characters", CharactersLive, :index
      live "/characters/:id", CharacterDetailLive, :show
      # A player's own event stream data (F12): dashboard and export
      live "/activity", ActivityLive, :index
      live "/settings", SettingsLive, :index
      live "/settings/totp/disable", TotpDisableLive, :index
      live "/settings/bots", BotTokensLive, :index
    end

    scope "/", BezgelorPortalWeb do
      pipe_through [:browser, :not_stored]

      live "/settings/totp/setup", TotpSetupLive, :index
    end
  end

  # Holotable: the instances on the client's maps (docs/design/holotable.md). Signed in, with a
  # verified email, for the pages and for every map image.
  live_session :holotable,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_verified}],
    layout: {BezgelorPortalWeb.Layouts, :app} do
    scope "/holotable", BezgelorPortalWeb do
      pipe_through :browser

      live "/", HolotableLive.Index, :index
      live "/:slug", HolotableLive.Show, :show
    end
  end

  scope "/holotable", BezgelorPortalWeb do
    pipe_through :holotable_image

    get "/maps/:file", HolotableMapController, :show
  end

  # Admin routes
  live_session :admin,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_admin_page}] do
    scope "/admin", BezgelorPortalWeb.Admin do
      pipe_through :browser

      live "/", AdminDashboardLive, :index

      # User Management
      live "/users", UsersLive, :index
      live "/users/:id", UserDetailLive, :show

      # Character Management
      live "/characters", CharactersLive, :index
      live "/characters/:id", CharacterDetailLive, :show
      live "/characters/:id/mail", CharacterMailLive, :show

      # Mail: compose system mail, templates, the mail log
      live "/mail", MailLive, :index

      # Audit Log
      live "/audit-log", AuditLogLive, :index

      # Economy Management
      live "/economy", EconomyLive, :index

      # Marketplace: commodity exchange and auction house, volumes, prices, GM cancels
      live "/marketplace", MarketplaceLive, :index

      # Role Management
      live "/roles", RolesLive, :index
      live "/roles/:id/edit", RoleEditLive, :edit

      # Zone instances
      live "/instances", InstancesLive, :index

      # Group finder: queues, role checks, proposals, matches, the map list
      live "/matching", MatchingLive, :index

      # Eldan Teleporters (the Exo-Lab doors): the pads and how each pair was found
      live "/teleporters", TeleportersLive, :index

      # Duels
      live "/duels", DuelsLive, :index
      live "/bots", BotsLive, :index

      # Guilds: list, roster, bank, logs, GM actions
      live "/guilds", GuildsLive, :index
      live "/guilds/:id", GuildDetailLive, :show

      # Housing: residences, decor, plugs, privacy, neighbours, GM actions
      live "/housing", HousingLive, :index
      live "/housing/:id", HousingLive, :show
      # Tradeskills: schematics and gathering node spawns
      live "/tradeskills", TradeskillsLive, :index

      # Zone scripts (F3)
      live "/scripts", ScriptsLive, :index

      # Public events and challenges
      live "/events", EventsLive, :index

      # Loot: tables, drop simulator, recent drops, realm multipliers
      live "/loot", LootLive, :index

      # Server Operations
      live "/server", ServerLive, :index

      # Observability (F9): live metrics, alerts, per-subsystem log levels
      live "/metrics", MetricsLive, :index
      live "/logging", LoggingLive, :index

      # Social: presence and friend graphs, chat moderation
      live "/social", SocialLive, :index
      live "/chat", ChatLive, :index

      # Analytics
      live "/analytics", AnalyticsLive, :index
    end
  end

  # The game event stream (F12): explorer, dashboards, abuse alerts, debug recording.
  live_session :admin_stream,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_admin_page}] do
    scope "/admin", BezgelorPortalWeb.Admin do
      pipe_through :browser

      live "/event-stream", EventStreamLive, :index
      live "/event-stream/debug", EventDebugLive, :index
      live "/insights", InsightsLive, :index
      live "/abuse", AbuseLive, :index
    end
  end

  # Player bug reports with their captured context and bead ids (docs/design/bug-reports.md).
  live_session :admin_bugs,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_admin_page}] do
    scope "/admin", BezgelorPortalWeb.Admin do
      pipe_through :browser

      live "/bug-reports", BugReportsLive, :index
      live "/bug-reports/:id", BugReportsLive, :show
    end
  end

  # Suggestions players sent with /c idea (docs/design/player-commands.md).
  live_session :admin_ideas,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_admin_page}] do
    scope "/admin", BezgelorPortalWeb.Admin do
      pipe_through :browser

      live "/ideas", IdeasLive, :index
    end
  end

  # The test plan: cases, quorum states, testers' results, the owner's decisions
  # (docs/design/field-kit-testing.md).
  live_session :admin_testing,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_admin_page}] do
    scope "/admin", BezgelorPortalWeb.Admin do
      pipe_through :browser

      live "/testing", TestPlanLive, :index
    end
  end

  # Login notices: server messages at character select and in game (docs/design/login-notices.md).
  live_session :admin_notices,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_admin_page}] do
    scope "/admin", BezgelorPortalWeb.Admin do
      pipe_through :browser

      live "/notices", NoticesLive, :index
    end
  end

  # What players remember of the original game, for the ground-truth workflow (docs/design/player-commands.md).
  live_session :admin_memories,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_admin_page}] do
    scope "/admin", BezgelorPortalWeb.Admin do
      pipe_through :browser

      live "/memories", MemoriesLive, :index
      live "/memories/:id", MemoriesLive, :show
    end
  end

  # The player-to-player trade log (docs/research/2026-10-11-trade.md).
  live_session :admin_trades,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_admin_page}] do
    scope "/admin", BezgelorPortalWeb.Admin do
      pipe_through :browser

      live "/trades", TradesLive, :index
    end
  end

  # The storefront catalog, purchase log and account reward state
  # (docs/research/2026-10-12-storefront.md).
  live_session :admin_store,
    on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_admin_page}] do
    scope "/admin", BezgelorPortalWeb.Admin do
      pipe_through :browser

      live "/store", StoreLive, :index
    end
  end

  scope "/", BezgelorPortalWeb do
    pipe_through :browser

    get "/admin/event-stream/export", EventStreamExportController, :admin
    get "/activity/export/:format", EventStreamExportController, :player
  end

  # Grafana in the admin area: Caddy asks this before each request under /admin/grafana/
  # (deploy/caddy-site.tmpl), with the visitor's cookie; the same rule as the admin pages.
  scope "/admin", BezgelorPortalWeb do
    pipe_through :forward_auth

    get "/grafana-auth", GrafanaAuthController, :show
  end

  # Phoenix LiveDashboard (metrics, request logger, processes, ETS, Ecto stats):
  # admins with the server.view_metrics permission (and TOTP), like the other admin pages.
  scope "/admin" do
    pipe_through :browser

    live_dashboard "/dashboard",
      metrics: BezgelorPortalWeb.Telemetry,
      ecto_repos: [BezgelorDb.Repo],
      live_session_name: :admin_live_dashboard,
      on_mount: [{BezgelorPortalWeb.Live.Hooks, {:require_permission, "server.view_metrics"}}]
  end

  # Development routes - mailbox preview and tracing
  if Application.compile_env(:bezgelor_portal, :dev_routes) do
    import OrionWeb.Router

    scope "/dev" do
      pipe_through :browser

      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end

    # Orion distributed tracing UI
    live_orion("/dev/tracing")
  end

  defp no_store(conn, _opts), do: put_resp_header(conn, "cache-control", "no-store")
end
