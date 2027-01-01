defmodule BezgelorPortalWeb.DashboardLive do
  @moduledoc """
  Dashboard LiveView - main landing page after login.

  Shows account overview and quick links to common actions.
  """
  use BezgelorPortalWeb, :live_view

  import BezgelorPortalWeb.MyIdeasTable

  alias BezgelorDb.BugReports
  alias BezgelorDb.PlayerIdeas
  alias BezgelorDb.Schema.BugReport
  alias BezgelorWorld.BugReport.{Categories, Challenges}

  def mount(_params, _session, socket) do
    {reports, count} =
      case socket.assigns[:current_account] do
        %{id: id} -> {BugReports.list_for_account(id, 10), BugReports.count_for_account(id)}
        _ -> {[], 0}
      end

    {ideas, idea_count} =
      case socket.assigns[:current_account] do
        %{id: id} -> {PlayerIdeas.list_for_account(id, 10), PlayerIdeas.count_for_account(id)}
        _ -> {[], 0}
      end

    {:ok,
     assign(socket,
       page_title: "Dashboard",
       bug_reports: reports,
       bug_report_count: count,
       ideas: ideas,
       idea_count: idea_count
     )}
  end

  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <div class="flex items-center justify-between mb-6">
        <div>
          <h1 class="text-2xl font-bold">Dashboard</h1>
          <p class="text-base-content/70">Welcome back, {@current_account.email}</p>
        </div>
      </div>

      <section id="start-playing" class="card bg-base-100 shadow-md border border-primary/40 mb-6">
        <div class="card-body">
          <h2 class="card-title text-xl">Start playing</h2>
          <p class="text-base-content/70">
            Your account is ready. To play you need three things:
          </p>
          <ol class="list-decimal ml-6 space-y-2">
            <li>
              Your own copy of the WildStar client, build 16042. Nothing on this site includes it.
            </li>
            <li>
              The launcher. On Windows,
              <a class="link link-primary" href="/downloads/bezgelor-launcher.bat">download the launcher</a>
              and save it anywhere. On Linux, the Steam Deck or macOS, follow your platform's guide on the
              <a class="link link-primary" href="/download">Download page</a>.
            </li>
            <li>
              Start the game with the launcher and sign in with <strong>{@current_account.email}</strong>
              and your password. Then make a character and play.
            </li>
          </ol>
          <div class="card-actions mt-2">
            <a class="btn btn-primary btn-sm" href="/download">All platforms, the Field Kit and step-by-step guides</a>
          </div>
        </div>
      </section>

      <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
        <.dashboard_card
          title="Characters"
          description="View and manage your characters"
          href="/characters"
          icon="hero-user-group"
        />

        <.dashboard_card
          title="Account Settings"
          description="Update your profile and security settings"
          href="/settings"
          icon="hero-cog-6-tooth"
        />

        <.dashboard_card
          :if={@has_admin_access}
          title="Admin Panel"
          description="Access administrative tools"
          href="/admin"
          icon="hero-shield-check"
          accent
        />
      </div>

      <section class="mt-8" id="my-bug-reports">
        <h2 class="text-xl font-semibold mb-1">My bug reports</h2>
        <p class="text-base-content/70 text-sm mb-3">
          Problems you reported in the game with <SiteComponents.game_command>/c bug</SiteComponents.game_command> or the Report a Bug window, and what became of them.
        </p>
        <p :if={@bug_reports == [] and @bug_report_count > 0} class="text-base-content/50">
          You withdrew all the reports you sent. <.link navigate={~p"/dashboard/bug-reports"} class="link">See them, or undo it</.link>.
        </p>
        <p :if={@bug_report_count == 0} class="text-base-content/50">
          You have not sent any reports. In the game, type <SiteComponents.game_command>/c bug</SiteComponents.game_command> in the chat window to start (<a href="/help/reporting-bugs" class="link">how it works</a>).
        </p>
        <div :if={@bug_reports != []} class="overflow-x-auto">
          <table class="table table-sm bg-base-100">
            <thead>
              <tr><th>#</th><th>Sent</th><th>About</th><th>What you wrote</th><th>Where it stands</th></tr>
            </thead>
            <tbody>
              <tr :for={r <- @bug_reports} id={"my-report-#{r.id}"}>
                <td>{r.id}</td>
                <td class="whitespace-nowrap">{Calendar.strftime(r.inserted_at, "%Y-%m-%d")}</td>
                <td>{about(r)}</td>
                <td class="max-w-sm truncate">{r.description}</td>
                <td>
                  {BugReport.status_text(r.status)}
                  <span :if={r.reply_note} class="block text-xs text-base-content/70">{r.reply_note}</span>
                </td>
              </tr>
            </tbody>
          </table>
          <.link navigate={~p"/dashboard/bug-reports"} class="link link-primary text-sm inline-block mt-2">
            {if @bug_report_count == 1, do: "See it in full", else: "See all #{@bug_report_count} reports"}
          </.link>
        </div>
      </section>

      <section class="mt-8" id="my-ideas">
        <h2 class="text-xl font-semibold mb-1">My ideas</h2>
        <p :if={@ideas == []} class="text-base-content/50">
          Have a suggestion for the game? In the game, type <SiteComponents.game_command>/c idea</SiteComponents.game_command> and your idea in the chat window.
        </p>
        <div :if={@ideas != []} class="overflow-x-auto">
          <.my_ideas_table ideas={@ideas} />
          <.link navigate={~p"/dashboard/ideas"} class="link link-primary text-sm inline-block mt-2">
            {if @idea_count == 1, do: "See it in full", else: "See all #{@idea_count} ideas"}
          </.link>
        </div>
      </section>
    </div>
    """
  end

  @doc "What a report is about, for the player: a challenge, a quest or an area."
  def about(%{area: "challenge"} = r) do
    Challenges.label(r.context["challenge"]) || Categories.area_label(r.area)
  end

  def about(r) do
    get_in(r.context, ["quest", "title"]) ||
      r.area |> to_string() |> String.replace("_", " ") |> String.capitalize()
  end

  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :href, :string, required: true
  attr :icon, :string, required: true
  attr :accent, :boolean, default: false

  defp dashboard_card(assigns) do
    ~H"""
    <.link href={@href} class="card bg-base-100 shadow-md hover:shadow-lg transition-shadow">
      <div class="card-body">
        <div class="flex items-center gap-4">
          <div class={[
            "p-3 rounded-lg",
            @accent && "bg-primary/10 text-primary",
            !@accent && "bg-base-200"
          ]}>
            <.icon name={@icon} class="size-6" />
          </div>
          <div>
            <h3 class="card-title text-lg">{@title}</h3>
            <p class="text-sm text-base-content/70">{@description}</p>
          </div>
        </div>
      </div>
    </.link>
    """
  end
end
