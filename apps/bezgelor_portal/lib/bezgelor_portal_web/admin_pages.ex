defmodule BezgelorPortalWeb.AdminPages do
  @moduledoc """
  The permission each admin page needs to open (docs/design/roles-and-permissions.md). Every route
  under `/admin` has an entry: a LiveView by its module, anything else (LiveDashboard, the export
  controller) by its path. The keys are declared, with their domain and risk tier, in
  `BezgelorDb.Authorization.Registry`; a key that is not declared fails the compile.

  An entry is one key, a list of keys (any of them opens the page; the page checks the finer
  actions itself) or `:staff` (any staff permission: the dashboard). `BezgelorPortalWeb.Live.Hooks`
  (`:require_admin_page`) enforces it; the sidebar's links name the same keys (a test checks).
  """

  alias BezgelorDb.Authorization.Registry
  alias BezgelorPortalWeb.Admin

  @type requirement :: String.t() | [String.t()] | :staff

  @pages %{
    Admin.AdminDashboardLive => :staff,
    # Users and characters
    Admin.UsersLive => "users.view",
    Admin.UserDetailLive => "users.view",
    Admin.CharactersLive => "characters.view",
    Admin.CharacterDetailLive => "characters.view",
    Admin.CharacterMailLive => "characters.view_mail",
    Admin.DuelsLive => "characters.view",
    Admin.GuildsLive => "guilds.view",
    Admin.GuildDetailLive => "guilds.view",
    Admin.HousingLive => "housing.view",
    Admin.TradeskillsLive => "tradeskills.view",
    # Economy
    Admin.EconomyLive => "economy.view_stats",
    Admin.LootLive => "loot.view",
    Admin.TradesLive => "trades.view",
    Admin.StoreLive => "store.view",
    Admin.MarketplaceLive => "market.view",
    # Mail: compose, the log and the templates are tabs of one page
    Admin.MailLive => [
      "mail.send_system",
      "mail.view_log",
      "mail.manage_templates",
      "mail.delete"
    ],
    # Social
    Admin.SocialLive => "characters.view",
    Admin.ChatLive => ["chat.view_logs", "chat.mute", "chat.whisper"],
    Admin.PlayerReportsLive => "reports.view",
    Admin.BugReportsLive => "bugs.view",
    Admin.IdeasLive => "ideas.view",
    Admin.MemoriesLive => "memories.view",
    Admin.TestPlanLive => "testing.view",
    # Server
    Admin.ServerLive => "server.view_logs",
    Admin.NoticesLive => "events.broadcast_message",
    Admin.BotsLive => "bots.manage",
    Admin.InstancesLive => "server.view_logs",
    Admin.MatchingLive => "server.view_logs",
    Admin.ScriptsLive => "server.view_logs",
    Admin.TeleportersLive => "server.view_logs",
    Admin.EventsLive => "server.view_logs",
    Admin.AnalyticsLive => "server.view_logs",
    Admin.MetricsLive => "server.view_metrics",
    Admin.LoggingLive => "server.view_metrics",
    Admin.EventStreamLive => "stream.view",
    Admin.EventDebugLive => "stream.view",
    Admin.InsightsLive => "stream.view",
    Admin.AbuseLive => "stream.view",
    # Administration
    Admin.RolesLive => "admin.manage_roles",
    Admin.RoleEditLive => "admin.manage_roles",
    Admin.AuditLogLive => "admin.view_audit_log"
  }

  @paths %{
    "/admin/dashboard" => "server.view_metrics",
    # Caddy's forward_auth check for Grafana (GrafanaAuthController); server.manage_monitoring
    # makes the account a Grafana administrator
    "/admin/grafana-auth" => "server.view_metrics",
    "/admin/event-stream/export" => "stream.export"
  }

  for {_page, requirement} <- Map.to_list(@pages) ++ Map.to_list(@paths),
      key <- List.wrap(requirement),
      key != :staff,
      do: Registry.fetch!(key)

  @doc "The requirement of a LiveView module, or nil for a page with no entry."
  @spec requirement(module()) :: requirement() | nil
  def requirement(view) when is_atom(view), do: Map.get(@pages, view)

  @doc "The requirement of a non-LiveView route under `/admin`, by its path."
  @spec path_requirement(String.t()) :: requirement() | nil
  def path_requirement(path), do: Map.get(@paths, path)

  @doc "Every entry: `{module or path, requirement}`."
  @spec all() :: [{module() | String.t(), requirement()}]
  def all, do: Map.to_list(@pages) ++ Map.to_list(@paths)

  @doc """
  Whether an account holding `keys` may open `view`. A page with no entry is closed: every admin
  route must be declared.
  """
  @spec allowed?(module(), [String.t()] | MapSet.t()) :: boolean()
  def allowed?(view, keys) do
    keys = MapSet.new(keys)

    case requirement(view) do
      nil -> false
      :staff -> Enum.any?(Registry.staff_keys(), &MapSet.member?(keys, &1))
      requirement -> requirement |> List.wrap() |> Enum.any?(&MapSet.member?(keys, &1))
    end
  end
end
