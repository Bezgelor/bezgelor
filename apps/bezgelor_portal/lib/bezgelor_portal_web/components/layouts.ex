defmodule BezgelorPortalWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use BezgelorPortalWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders the main app layout for authenticated users.

  ## Examples

      <Layouts.app flash={@flash} current_account={@current_account}>
        <h1>Dashboard</h1>
      </Layouts.app>

  """
  attr :flash, :map, default: %{}, doc: "the map of flash messages"
  attr :current_account, :map, default: nil, doc: "the currently logged-in account"
  attr :has_admin_access, :boolean, default: false, doc: "whether user has any admin permissions"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  attr :server_status, :map, default: nil, doc: "server status for navbar display"
  attr :inner_content, :any, default: nil, doc: "content when used as a layout"
  slot :inner_block, doc: "content when used as a component"

  def app(assigns) do
    assigns = assign_new(assigns, :flash, fn -> %{} end)
    ~H"""
    <div class="min-h-screen flex flex-col">
      <.navbar current_account={@current_account} has_admin_access={@has_admin_access} server_status={@server_status} />

      <main class="flex-1 px-4 py-8 sm:px-6 lg:px-8">
        <div class="mx-auto max-w-7xl">
          <%= if @inner_content do %>
            {@inner_content}
          <% else %>
            {render_slot(@inner_block)}
          <% end %>
        </div>
      </main>

      <footer class="footer footer-center p-4 bg-base-100 text-base-content">
        <aside>
          <p>Bezgelor, a fan-made WildStar server</p>
          <nav class="flex gap-4 text-sm" aria-label="Legal">
            <a href="/terms" class="link link-hover">Terms</a>
            <a href="/privacy" class="link link-hover">Privacy</a>
            <a href="/help" class="link link-hover">Help</a>
          </nav>
        </aside>
      </footer>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Renders the admin layout with sidebar navigation.
  """
  attr :flash, :map, default: %{}, doc: "the map of flash messages"
  attr :current_account, :map, default: nil, doc: "the currently logged-in account"
  attr :permissions, :list, default: [], doc: "list of permission keys the user has"
  attr :page_title, :string, default: nil, doc: "the current page title for breadcrumb"
  attr :inner_content, :any, default: nil, doc: "content when used as a layout"
  slot :inner_block, doc: "content when used as a component"

  def admin(assigns) do
    assigns = assign_new(assigns, :flash, fn -> %{} end)
    ~H"""
    <div class="min-h-screen flex flex-col">
      <.navbar current_account={@current_account} has_admin_access={true} />

      <div class="flex-1 flex">
        <.admin_sidebar permissions={@permissions} />

        <main class="flex-1 px-4 py-8 sm:px-6 lg:px-8 bg-base-200/50">
          <div class="mx-auto max-w-7xl">
            <.instance_banner />
            <nav :if={@page_title} class="breadcrumbs text-sm mb-4" aria-label="Breadcrumb">
              <ul>
                <li><a href="/admin">Admin</a></li>
                <li>{@page_title}</li>
              </ul>
            </nav>
            <%= if @inner_content do %>
              {@inner_content}
            <% else %>
              {render_slot(@inner_block)}
            <% end %>
          </div>
        </main>
      </div>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Which server instance the admin pages act on (docs/design/instances.md): its label, realm id and
  the name players see, coloured so staff never act on the wrong server (production red, testing
  amber, a server without a label grey).
  """
  def instance_banner(assigns) do
    label = BezgelorCore.Realm.label()

    assigns =
      assign(assigns,
        label: label,
        title: BezgelorCore.Realm.describe(),
        realm_id: BezgelorCore.Realm.id(),
        name: BezgelorCore.Realm.display_name(),
        class:
          case label do
            "production" -> "badge-error"
            nil -> "badge-ghost"
            _ -> "badge-warning"
          end
      )

    ~H"""
    <div id="admin-instance" class="flex flex-wrap items-center gap-2 text-sm mb-3">
      <span class={["badge font-semibold", @class]}>{@title}</span>
      <span class="text-base-content/70">realm {@realm_id}, shown to players as {@name}</span>
    </div>
    """
  end

  @doc """
  Renders the main navigation bar.
  """
  attr :current_account, :map, default: nil
  attr :has_admin_access, :boolean, default: false
  attr :server_status, :map, default: nil

  def navbar(assigns) do
    ~H"""
    <header class="navbar bg-base-100 shadow-sm px-4 sm:px-6 lg:px-8 relative z-40">
      <!-- Left: Logo - overlaps into body -->
      <div class="flex-1">
        <a href="/" class="logo-overlap">
          <img src={~p"/images/bezgelor_logotype_b_squash.png"} alt="Bezgelor" class="logo-overlap-img" />
        </a>
      </div>

      <!-- Center: Server Status (if available) -->
      <div :if={@server_status} class="hidden sm:flex items-center gap-2 absolute left-1/2 -translate-x-1/2">
        <div class="badge badge-success gap-1.5">
          <span class="size-2 rounded-full bg-success-content animate-pulse"></span>
          <span>Online</span>
        </div>
        <div class="badge badge-ghost gap-1.5">
          <.icon name="hero-users-micro" class="size-3" />
          <span>{@server_status[:online_players] || 0}</span>
        </div>
      </div>

      <!-- Right: Account & Theme -->
      <div class="flex-1 flex justify-end">
        <ul class="flex items-center space-x-1">
          <%= if @current_account do %>
            <li class="dropdown dropdown-end">
              <div tabindex="0" role="button" class="btn btn-ghost">
                <span class="hidden sm:inline">{@current_account.email}</span>
                <.icon name="hero-chevron-down-micro" class="size-4" />
              </div>
              <ul
                tabindex="0"
                class="dropdown-content menu bg-base-100 rounded-box z-10 w-52 p-2 shadow-lg"
              >
                <li><a href="/dashboard">Dashboard</a></li>
                <li><a href="/characters">Characters</a></li>
                <li><a href="/activity">My Activity</a></li>
                <li><a href="/holotable">Holotable</a></li>
                <li :if={@has_admin_access}><a href="/admin">Admin Panel</a></li>
                <hr class="my-1 border-base-300" />
                <li><a href="/settings">Account Settings</a></li>
                <li><a href="/settings/totp/setup">Two-Factor Auth</a></li>
                <li :if={bot_programs?(@current_account)}><a href="/settings/bots">Bot Programs</a></li>
                <hr class="my-1 border-base-300" />
                <li><a href="/logout">Log out</a></li>
              </ul>
            </li>
          <% end %>
          <li>
            <.theme_toggle />
          </li>
        </ul>
      </div>
    </header>
    """
  end

  # Only somebody who may run bots sees the page for them, and only where the server has bots.
  defp bot_programs?(nil), do: false

  defp bot_programs?(account),
    do: BezgelorBots.running?() and BezgelorDb.Authorization.has_permission?(account, "bots.run")

  @doc """
  Renders the admin sidebar with permission-aware navigation.
  """
  attr :permissions, :list, default: [], doc: "list of permission keys the user has"

  def admin_sidebar(assigns) do
    # Group permissions by category for sidebar sections
    permission_set = MapSet.new(assigns.permissions)

    # Check if dev routes are enabled
    dev_routes_enabled = Application.get_env(:bezgelor_portal, :dev_routes, false)

    assigns =
      assigns
      |> assign(:permission_set, permission_set)
      |> assign(:dev_routes_enabled, dev_routes_enabled)
      |> assign(:grafana_links, grafana_links())

    ~H"""
    <aside class="w-64 bg-base-100 border-r border-base-300 hidden lg:block">
      <nav class="p-4 space-y-2" aria-label="Admin">
        <.sidebar_section
          title="Users"
          icon="hero-users"
          permission_set={@permission_set}
          links={[
            %{href: "/admin/users", label: "User Management", permission: "users.view"}
          ]}
        />

        <.sidebar_section
          title="Characters"
          icon="hero-user-group"
          permission_set={@permission_set}
          links={[
            %{href: "/admin/characters", label: "Character Search", permission: "characters.view"},
            %{href: "/admin/duels", label: "Duels", permission: "characters.view"},
            %{href: "/admin/guilds", label: "Guilds", permission: "guilds.view"},
            %{href: "/admin/housing", label: "Housing", permission: "housing.view"},
            %{href: "/admin/tradeskills", label: "Tradeskills", permission: "tradeskills.view"}
          ]}
        />

        <.sidebar_section
          title="Economy"
          icon="hero-currency-dollar"
          permission_set={@permission_set}
          links={[
            %{href: "/admin/economy", label: "Economy Overview", permission: "economy.view_stats"},
            %{href: "/admin/loot", label: "Loot", permission: "loot.view"},
            %{href: "/admin/trades", label: "Trades", permission: "trades.view"},
            %{href: "/admin/store", label: "Store", permission: "store.view"},
            %{href: "/admin/marketplace", label: "Marketplace", permission: "market.view"}
          ]}
        />

        <.sidebar_section
          title="Mail"
          icon="hero-envelope"
          permission_set={@permission_set}
          links={[
            %{href: "/admin/mail?tab=compose", label: "Send System Mail", permission: "mail.send_system"},
            %{href: "/admin/mail?tab=log", label: "Mail Log", permission: "mail.view_log"}
          ]}
        />

        <.sidebar_section
          title="Social"
          icon="hero-chat-bubble-left-right"
          permission_set={@permission_set}
          links={[
            %{href: "/admin/social", label: "Online & Social", permission: "characters.view"},
            %{href: "/admin/chat", label: "Chat Moderation", permission: "chat.mute"},
            %{href: "/admin/bug-reports", label: "Bug Reports", permission: "bugs.view"},
            %{href: "/admin/ideas", label: "Player Ideas", permission: "ideas.view"},
            %{href: "/admin/testing", label: "Test Plan", permission: "testing.view"},
            %{href: "/admin/memories", label: "Player Memories", permission: "memories.view"}
          ]}
        />

        <.sidebar_section
          title="Server"
          icon="hero-server"
          permission_set={@permission_set}
          links={[
            %{href: "/admin/server", label: "Server Operations", permission: "server.view_logs"},
            %{href: "/admin/notices", label: "Login Notices", permission: "events.broadcast_message"},
            %{href: "/admin/bots", label: "Player Bots", permission: "bots.manage"},
            %{href: "/admin/instances", label: "Zone Instances", permission: "server.view_logs"},
            %{href: "/admin/matching", label: "Group Finder", permission: "server.view_logs"},
            %{href: "/admin/scripts", label: "Zone Scripts", permission: "server.view_logs"},
            %{href: "/admin/teleporters", label: "Teleporters", permission: "server.view_logs"},
            %{href: "/admin/events", label: "Public Events", permission: "server.view_logs"},
            %{href: "/admin/analytics", label: "Analytics", permission: "server.view_logs"},
            %{href: "/admin/metrics", label: "Metrics", permission: "server.view_metrics"},
            %{href: "/admin/logging", label: "Log Levels", permission: "server.view_metrics"},
            %{href: "/admin/dashboard", label: "LiveDashboard", permission: "server.view_metrics"}
          ] ++ @grafana_links ++ [
            %{href: "/admin/event-stream", label: "Event Stream", permission: "stream.view"},
            %{href: "/admin/insights", label: "Insights", permission: "stream.view"},
            %{href: "/admin/abuse", label: "Abuse", permission: "stream.view"}
          ]}
        />

        <.sidebar_section
          title="Administration"
          icon="hero-cog-6-tooth"
          permission_set={@permission_set}
          links={[
            %{href: "/admin/roles", label: "Role Management", permission: "admin.manage_roles"},
            %{href: "/admin/audit-log", label: "Audit Log", permission: "admin.view_audit_log"}
          ]}
        />

        <!-- Dev Tools (only in development) -->
        <div :if={@dev_routes_enabled} class="collapse collapse-arrow bg-warning/10 rounded-lg border border-warning/30">
          <input type="checkbox" checked />
          <div class="collapse-title font-medium flex items-center gap-2 py-2 min-h-0 text-warning">
            <.icon name="hero-wrench-screwdriver" class="size-5" />
            Dev Tools
          </div>
          <div class="collapse-content px-0">
            <ul class="menu menu-sm">
              <li>
                <a href="/dev/tracing" target="_blank" class="flex items-center gap-2">
                  <.icon name="hero-chart-bar" class="size-4" />
                  Orion Tracing
                  <.icon name="hero-arrow-top-right-on-square" class="size-3 opacity-50" />
                </a>
              </li>
              <li>
                <a href="/dev/mailbox" target="_blank" class="flex items-center gap-2">
                  <.icon name="hero-envelope" class="size-4" />
                  Email Preview
                  <.icon name="hero-arrow-top-right-on-square" class="size-3 opacity-50" />
                </a>
              </li>
            </ul>
          </div>
        </div>
      </nav>
    </aside>
    """
  end

  # Grafana, served on this site behind the portal's sign-in (GRAFANA_PATH, config/runtime.exs;
  # BezgelorPortalWeb.GrafanaAuthController): a page outside the portal, so an ordinary link.
  defp grafana_links do
    case Application.get_env(:bezgelor_portal, :grafana_path) do
      path when is_binary(path) and path != "" ->
        [%{href: path, label: "Grafana", permission: "server.view_metrics"}]

      _ ->
        []
    end
  end

  attr :title, :string, required: true
  attr :icon, :string, required: true
  attr :permission_set, :any, required: true
  attr :links, :list, required: true

  defp sidebar_section(assigns) do
    # Filter links to only show ones the user has permission for
    visible_links = Enum.filter(assigns.links, fn link ->
      MapSet.member?(assigns.permission_set, link.permission)
    end)

    assigns = assign(assigns, :visible_links, visible_links)

    ~H"""
    <div :if={length(@visible_links) > 0} class="collapse collapse-arrow bg-base-200/50 rounded-lg">
      <input type="checkbox" checked />
      <div class="collapse-title font-medium flex items-center gap-2 py-2 min-h-0">
        <.icon name={@icon} class="size-5" />
        {@title}
      </div>
      <div class="collapse-content px-0">
        <ul class="menu menu-sm">
          <li :for={link <- @visible_links}>
            <a href={link.href}>{link.label}</a>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  @doc """
  Renders the gaming auth layout for login/register pages.

  It has the public pages' look (the `site` class, `assets/css/site.css`): nothing moves, and the
  unofficial-project notice ends the page.

  Can be used either as a LiveView layout (receives @inner_content) or
  as a component (receives @inner_block slot).

  ## Examples

      # As a LiveView layout:
      {:ok, socket, layout: {BezgelorPortalWeb.Layouts, :auth}}

      # As a component:
      <Layouts.auth flash={@flash}>
        <h1>Login</h1>
      </Layouts.auth>

  """
  attr :flash, :map, default: %{}, doc: "the map of flash messages"
  attr :inner_content, :any, default: nil, doc: "content when used as a layout"
  slot :inner_block, doc: "content when used as a component"

  def auth(assigns) do
    # Ensure flash has a default value
    assigns = assign_new(assigns, :flash, fn -> %{} end)
    ~H"""
    <div class="site gaming-bg min-h-screen flex flex-col">
      <!-- Navigation back to home -->
      <nav class="relative z-10 p-4" aria-label="Back to home">
        <a href="/" class="inline-flex items-center gap-2 text-white/70 hover:text-[var(--gaming-cyan)] transition-colors">
          <.icon name="hero-arrow-left" class="size-5" />
          <span>Back to Home</span>
        </a>
      </nav>

      <!-- Auth content -->
      <main class="flex-1 flex flex-col items-center justify-center px-4 py-8 relative z-10">
        <div class="w-full max-w-md">
          <!-- Logo and title -->
          <div class="text-center mb-8">
            <a href="/" class="inline-block">
              <h1 class="auth-title text-4xl font-bold text-glow-cyan">BEZGELOR</h1>
            </a>
            <p class="text-white/60 mt-2">Your gateway to Nexus awaits</p>
          </div>

          <!-- Auth card -->
          <div class="card-gaming auth-card">
            <div class="p-8">
              <%= if @inner_content do %>
                {@inner_content}
              <% else %>
                {render_slot(@inner_block)}
              <% end %>
            </div>
          </div>

          <!-- Footer links -->
          <div class="text-center mt-6 space-y-3">
            <div class="flex items-center justify-center gap-4 text-sm">
              <a href="/terms" class="text-white/70 hover:text-[var(--gaming-cyan)] transition-colors">
                Terms
              </a>
              <span class="text-white/30" aria-hidden="true">•</span>
              <a href="/privacy" class="text-white/70 hover:text-[var(--gaming-cyan)] transition-colors">
                Privacy
              </a>
              <span class="text-white/30" aria-hidden="true">•</span>
              <a href={Community.discord_url() || Community.issues_url()} target="_blank" rel="noopener" class="text-white/70 hover:text-[var(--gaming-cyan)] transition-colors">
                Support
              </a>
            </div>
            <SiteComponents.unofficial_notice class="footer-disclaimer max-w-md mx-auto" />
          </div>
        </div>
      </main>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        auto_dismiss={false}
        title={gettext("We can't find the internet")}
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        auto_dismiss={false}
        title={gettext("Something went wrong!")}
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end

  # ============================================
  # GAMING WEBSITE LAYOUTS
  # ============================================

  @doc """
  Renders the layout of the public pages: the header with the live server status and the current
  release, the page, and the footer with the unofficial-project notice.

  Its outer element carries the `site` class, under which the whole public look is scoped
  (`assets/css/site.css`); the signed-in and admin layouts never have it. The page headers' picture
  comes from the site's picture folder (`BezgelorPortalWeb.SiteImages`), with a gradient when there
  is none. Nothing on these pages moves.
  """
  attr :flash, :map, default: %{}, doc: "the map of flash messages"
  attr :current_account, :map, default: nil, doc: "the currently logged-in account"

  attr :server_status, :any,
    default: nil,
    doc: "`{:ok, status}` or `:unavailable` when the page has it already; fetched when nil"

  attr :inner_content, :any, default: nil, doc: "content when used as a layout"
  slot :inner_block, doc: "content when used as a component"

  def gaming(assigns) do
    assigns =
      assigns
      |> assign_new(:flash, fn -> %{} end)
      |> assign(:header_img, BezgelorPortalWeb.SiteImages.url("header"))

    ~H"""
    <div
      class="site gaming-bg min-h-screen flex flex-col"
      style={@header_img && "--site-header-img: url(#{@header_img})"}
    >
      <.gaming_navbar current_account={@current_account} server_status={@server_status} />

      <main class="flex-1">
        <%= if @inner_content do %>
          {@inner_content}
        <% else %>
          {render_slot(@inner_block)}
        <% end %>
      </main>

      <.gaming_footer />

      <!-- Back to top button -->
      <button id="back-to-top" lang={frame_lang()} aria-label={gettext("Back to top")}></button>

      <.flash_group flash={@flash} />
    </div>
    """
  end

  @doc """
  The header of the public pages: the logo (it hangs below the bar on wider screens, and the page
  scrolls under it), the main links, the live status line and the account links.
  """
  attr :current_account, :map, default: nil
  attr :server_status, :any, default: nil, doc: "`{:ok, status}`, `:unavailable`, or nil to fetch it"

  def gaming_navbar(assigns) do
    assigns =
      assign(assigns,
        server_status: assigns.server_status || BezgelorPortalWeb.ServerStatus.fetch(),
        release: SiteComponents.current_release()
      )

    ~H"""
    <header class="navbar-gaming" lang={frame_lang()}>
      <div class="site-bar">
        <a href="/" class="site-logo" aria-label={gettext("Bezgelor home")}>
          <span class="site-logo-mark">
            <img src={~p"/images/bezgelor_logotype_b_squash.png"} alt="Bezgelor" width="1024" height="1024" />
          </span>
        </a>

        <nav class="site-links" aria-label={gettext("Main")}>
          <a href="/features" class="navbar-gaming-link">{gettext("Features")}</a>
          <a href="/news" class="navbar-gaming-link">{gettext("News")}</a>
          <a href="/download" class="navbar-gaming-link">{gettext("Download")}</a>
          <.community_menu />
        </nav>

        <SiteComponents.status_line status={@server_status} release={@release} />

        <div class="site-actions">
          <%= if @current_account do %>
            <a href="/dashboard" class="btn-gaming btn-gaming-primary">{gettext("Dashboard")}</a>
          <% else %>
            <a href="/login" class="navbar-gaming-link hidden sm:block">{gettext("Login")}</a>
            <a href="/register" class="btn-gaming btn-gaming-primary">{gettext("Play Now")}</a>
          <% end %>

          <!-- Mobile menu button: an anchor, so that the menu also opens without JavaScript (:target) -->
          <a
            href="#mobile-menu"
            class="site-menu-button"
            aria-label={gettext("Open menu")}
            aria-controls="mobile-menu"
            aria-expanded="false"
            data-menu-open
          >
            <.icon name="hero-bars-3" class="size-6" />
          </a>
        </div>
      </div>
    </header>

    <!-- Mobile menu -->
    <div
      id="mobile-menu"
      lang={frame_lang()}
      class="mobile-menu fixed inset-0 z-50 bg-[var(--gaming-bg-dark)] md:hidden overflow-y-auto"
    >
      <div class="flex flex-col min-h-full p-6">
        <div class="flex justify-between items-center mb-8">
          <span class="site-logo-mark">
            <img src={~p"/images/bezgelor_logotype_b_squash.png"} alt="Bezgelor" width="1024" height="1024" />
          </span>
          <a href="#" aria-label={gettext("Close menu")} data-menu-close>
            <.icon name="hero-x-mark" class="size-6 text-white" />
          </a>
        </div>
        <nav class="flex flex-col gap-4" aria-label={gettext("Mobile")}>
          <a href="/features" class="text-xl text-white hover:text-[var(--gaming-cyan)]">{gettext("Features")}</a>
          <a href="/news" class="text-xl text-white hover:text-[var(--gaming-cyan)]">{gettext("News")}</a>
          <a href="/download" class="text-xl text-white hover:text-[var(--gaming-cyan)]">{gettext("Download")}</a>
          <details class="mobile-nav-group" data-nav-dropdown>
            <summary class="text-xl text-white hover:text-[var(--gaming-cyan)]">
              {gettext("Community")} <.icon name="hero-chevron-down" class="mobile-nav-chevron size-5" />
            </summary>
            <div class="mobile-nav-sections">
              <div :for={{title, links} <- BezgelorPortalWeb.CommunityDocs.nav()} class="mobile-nav-section">
                <p class="mobile-nav-heading">{menu_label(title)}</p>
                <a :for={{label, href} <- links} href={href}>{menu_label(label)}</a>
              </div>
            </div>
          </details>
          <hr class="border-[var(--gaming-cyan)]/30 my-4" />
          <%= if @current_account do %>
            <a href="/dashboard" class="btn-gaming btn-gaming-primary text-center">{gettext("Dashboard")}</a>
          <% else %>
            <a href="/login" class="text-xl text-white hover:text-[var(--gaming-cyan)]">{gettext("Login")}</a>
            <a href="/register" class="btn-gaming btn-gaming-primary text-center mt-4">{gettext("Play Now")}</a>
          <% end %>
        </nav>
      </div>
    </div>
    """
  end

  @doc """
  The Community menu of the top navigation: the community home, the player
  help and the Workshop pages by group (`BezgelorPortalWeb.CommunityDocs.nav/0`).

  A `<details>` disclosure, so it opens by click, tap, Enter or Space without
  JavaScript, and screen readers announce it as expanded or collapsed. With
  JavaScript (app.js `initNavDropdowns`), Escape and a click elsewhere close it.
  """
  def community_menu(assigns) do
    assigns = assign(assigns, :groups, BezgelorPortalWeb.CommunityDocs.nav())

    ~H"""
    <details class="nav-dropdown" data-nav-dropdown>
      <summary class="navbar-gaming-link nav-dropdown-toggle">
        {gettext("Community")} <.icon name="hero-chevron-down-mini" class="nav-dropdown-chevron size-4" />
      </summary>
      <div class="nav-dropdown-panel">
        <div :for={{title, links} <- @groups} class="nav-dropdown-group">
          <p class="nav-dropdown-heading">{menu_label(title)}</p>
          <ul>
            <li :for={{label, href} <- links}>
              <a href={href} class="nav-dropdown-link">{menu_label(label)}</a>
            </li>
          </ul>
        </div>
      </div>
    </details>
    """
  end

  # A label of the Community menu, in the reader's language. The labels are data of CommunityDocs, marked
  # there with gettext_noop.
  defp menu_label(label), do: Gettext.gettext(BezgelorPortalWeb.Gettext, label)

  # The language of the frame, when it is not that of the page around it, which is in English: a screen
  # reader has to know when it changes.
  defp frame_lang do
    locale = Gettext.get_locale(BezgelorPortalWeb.Gettext)
    if locale != BezgelorPortalWeb.Language.default(), do: locale
  end

  # "In the game, type /c bug". The command is part of the sentence, so that a translation can put it
  # where its own grammar wants it.
  defp report_hint(assigns) do
    command = "/c bug"
    text = gettext("In the game, type %{command}", command: command)
    [before | rest] = String.split(text, command, parts: 2)
    assigns = assign(assigns, command: command, before: before, rest: rest)

    ~H"""
    {@before}<SiteComponents.game_command>{@command}</SiteComponents.game_command>{@rest}
    """
  end

  @doc """
  Renders the full gaming footer with all sections.
  """
  def gaming_footer(assigns) do
    ~H"""
    <footer class="footer-gaming" lang={frame_lang()}>
      <nav class="footer-gaming-grid" aria-label={gettext("Footer")}>
        <!-- About Section -->
        <div class="footer-gaming-section">
          <h2>{gettext("About")}</h2>
          <a href="/about">{gettext("About Bezgelor")}</a>
          <a href="/about#team">{gettext("The Team")}</a>
          <a href="/about#open-source">{gettext("Open Source")}</a>
          <a href="/about#credits">{gettext("Credits")}</a>
        </div>

        <!-- Legal Section -->
        <div class="footer-gaming-section">
          <h2>{gettext("Legal")}</h2>
          <a href="/terms">{gettext("Terms of Service")}</a>
          <a href="/privacy">{gettext("Privacy Policy")}</a>
          <a href="/privacy#dmca">{gettext("DMCA")}</a>
          <a href="/privacy#cookies">{gettext("Cookie Policy")}</a>
        </div>

        <!-- Community Section -->
        <div class="footer-gaming-section">
          <h2>{gettext("Community")}</h2>
          <a :if={Community.discord?()} href={Community.discord_url()} target="_blank" rel="noopener">
            <span class="flex items-center gap-2">
              Discord
              <.icon name="hero-arrow-top-right-on-square-micro" class="size-3 opacity-50" />
            </span>
          </a>
          <a href="https://github.com/Bezgelor/bezgelor" target="_blank" rel="noopener">
            <span class="flex items-center gap-2">
              GitHub
              <.icon name="hero-arrow-top-right-on-square-micro" class="size-3 opacity-50" />
            </span>
          </a>
          <a :if={Community.discord?()} href="/community#chat">{gettext("Discord chat")}</a>
        </div>

        <!-- Support Section -->
        <div class="footer-gaming-section">
          <h2>{gettext("Support")}</h2>
          <a href="/help">{gettext("Help")}</a>
          <a href="/download#faq">{gettext("FAQ")}</a>
          <a href="/download#setup">{gettext("Setup Guide")}</a>
          <a href="/about#contact">{gettext("Contact")}</a>
          <a href="/help/reporting-bugs"><.report_hint /></a>
          <a href="https://github.com/Bezgelor/bezgelor/issues" target="_blank" rel="noopener">
            <span class="flex items-center gap-2">
              {gettext("Bug Reports")}
              <.icon name="hero-arrow-top-right-on-square-micro" class="size-3 opacity-50" />
            </span>
          </a>
        </div>
      </nav>

      <div class="footer-gaming-bottom">
        <!-- Social Icons -->
        <div class="footer-gaming-social">
          <a :if={Community.discord?()} href={Community.discord_url()} target="_blank" rel="noopener" aria-label="Discord">
            <svg class="size-5" fill="currentColor" viewBox="0 0 24 24" aria-hidden="true">
              <path d="M20.317 4.37a19.791 19.791 0 0 0-4.885-1.515.074.074 0 0 0-.079.037c-.21.375-.444.864-.608 1.25a18.27 18.27 0 0 0-5.487 0 12.64 12.64 0 0 0-.617-1.25.077.077 0 0 0-.079-.037A19.736 19.736 0 0 0 3.677 4.37a.07.07 0 0 0-.032.027C.533 9.046-.32 13.58.099 18.057a.082.082 0 0 0 .031.057 19.9 19.9 0 0 0 5.993 3.03.078.078 0 0 0 .084-.028 14.09 14.09 0 0 0 1.226-1.994.076.076 0 0 0-.041-.106 13.107 13.107 0 0 1-1.872-.892.077.077 0 0 1-.008-.128 10.2 10.2 0 0 0 .372-.292.074.074 0 0 1 .077-.01c3.928 1.793 8.18 1.793 12.062 0a.074.074 0 0 1 .078.01c.12.098.246.198.373.292a.077.077 0 0 1-.006.127 12.299 12.299 0 0 1-1.873.892.077.077 0 0 0-.041.107c.36.698.772 1.362 1.225 1.993a.076.076 0 0 0 .084.028 19.839 19.839 0 0 0 6.002-3.03.077.077 0 0 0 .032-.054c.5-5.177-.838-9.674-3.549-13.66a.061.061 0 0 0-.031-.03zM8.02 15.33c-1.183 0-2.157-1.085-2.157-2.419 0-1.333.956-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.42 0 1.333-.956 2.418-2.157 2.418zm7.975 0c-1.183 0-2.157-1.085-2.157-2.419 0-1.333.955-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.42 0 1.333-.946 2.418-2.157 2.418z"/>
            </svg>
          </a>
          <a href="https://github.com/Bezgelor/bezgelor" target="_blank" rel="noopener" aria-label="GitHub">
            <svg class="size-5" fill="currentColor" viewBox="0 0 24 24" aria-hidden="true">
              <path fill-rule="evenodd" clip-rule="evenodd" d="M12 2C6.477 2 2 6.484 2 12.017c0 4.425 2.865 8.18 6.839 9.504.5.092.682-.217.682-.483 0-.237-.008-.868-.013-1.703-2.782.605-3.369-1.343-3.369-1.343-.454-1.158-1.11-1.466-1.11-1.466-.908-.62.069-.608.069-.608 1.003.07 1.531 1.032 1.531 1.032.892 1.53 2.341 1.088 2.91.832.092-.647.35-1.088.636-1.338-2.22-.253-4.555-1.113-4.555-4.951 0-1.093.39-1.988 1.029-2.688-.103-.253-.446-1.272.098-2.65 0 0 .84-.27 2.75 1.026A9.564 9.564 0 0112 6.844c.85.004 1.705.115 2.504.337 1.909-1.296 2.747-1.027 2.747-1.027.546 1.379.202 2.398.1 2.651.64.7 1.028 1.595 1.028 2.688 0 3.848-2.339 4.695-4.566 4.943.359.309.678.92.678 1.855 0 1.338-.012 2.419-.012 2.747 0 .268.18.58.688.482A10.019 10.019 0 0022 12.017C22 6.484 17.522 2 12 2z"/>
            </svg>
          </a>
        </div>

        <!-- Logo and Copyright -->
        <div class="mb-4">
          <span class="footer-mark">BEZGELOR</span>
        </div>
        <p class="mb-2">
          {gettext("A fan-made WildStar server. Free to play, and open source under the AGPL-3.0:")}
          <a href="https://github.com/Bezgelor/bezgelor" target="_blank" rel="noopener" class="underline">{gettext("repository")}</a>,
          <a href="https://github.com/Bezgelor/bezgelor/blob/main/LICENSE" target="_blank" rel="noopener" class="underline">{gettext("licence")}</a>.
        </p>
        <SiteComponents.unofficial_notice />
      </div>
    </footer>
    """
  end
end
