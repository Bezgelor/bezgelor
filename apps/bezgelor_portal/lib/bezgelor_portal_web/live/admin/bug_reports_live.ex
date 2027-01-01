defmodule BezgelorPortalWeb.Admin.BugReportsLive do
  @moduledoc """
  Player bug reports for staff (`bugs.view`; syncing with the tracker needs `bugs.manage`):
  every report with its status and bead id, and for one report the context the game captured
  (character, position, quest and objectives, target, recent casts, game events and server log
  lines from the minute before). docs/design/bug-reports.md.

  The context holds player data, so **opening a report is audited** (`bugs.view_report`, with the
  report id) and so is a manual sync (`bugs.sync`). The list itself shows no context.
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.{Authorization, BugReports}
  alias BezgelorDb.Schema.BugReport
  alias BezgelorWorld.BugReport.{Categories, Challenges, Syncer}

  @per_page 50
  @statuses BugReport.statuses()

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Bug reports",
       statuses: @statuses,
       areas: Categories.areas(),
       params: %{},
       reports: [],
       counts: %{},
       report: nil,
       notice: nil,
       can_sync: Authorization.has_permission?(socket.assigns.current_account, "bugs.manage")
     ), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    with {int, ""} <- Integer.parse(id),
         %BugReport{} = report <- BugReports.get(int) do
      Authorization.log_action(socket.assigns.current_account, "bugs.view_report", "bug_report", report.id, %{
        status: report.status,
        bead_id: report.bead_id
      })

      {:noreply, assign(socket, report: report, page_title: "Bug report #{report.id}")}
    else
      _ -> {:noreply, socket |> assign(report: nil) |> put_flash(:error, "No such report") |> push_patch(to: ~p"/admin/bug-reports")}
    end
  end

  def handle_params(params, _uri, socket) do
    params = Map.take(params, ~w(status area source))

    {:noreply,
     socket
     |> assign(params: params, report: nil, page_title: "Bug reports")
     |> load(nil)}
  end

  @impl true
  def handle_event("filter", form, socket) do
    params = form |> Map.take(~w(status area source)) |> Enum.reject(fn {_k, v} -> v == "" end) |> Map.new()
    {:noreply, push_patch(socket, to: ~p"/admin/bug-reports?#{params}")}
  end

  def handle_event("sync", _params, socket) do
    if socket.assigns.can_sync do
      result =
        try do
          Syncer.sync_now()
        catch
          :exit, _ -> {:error, :syncer_not_running}
        end

      Authorization.log_action(socket.assigns.current_account, "bugs.sync", "bug_report", nil, %{result: inspect(result)})

      notice =
        case result do
          {:ok, s} -> {:info, "Synced: #{s.filed} filed, #{s.changed} changed, #{s.mailed} mailed"}
          {:error, reason} -> {:error, "Sync failed: #{inspect(reason)}"}
        end

      {:noreply, socket |> assign(notice: notice) |> load(nil)}
    else
      {:noreply, assign(socket, notice: {:error, "You may not run the sync (bugs.manage)"})}
    end
  end

  defp load(socket, before) do
    filters =
      for {k, v} <- socket.assigns.params,
          key = Map.get(%{"status" => :status, "area" => :area, "source" => :source}, k),
          do: {key, v}

    reports = BugReports.list([limit: @per_page, before: before] ++ filters)
    assign(socket, reports: reports, counts: BugReports.status_counts())
  end

  @impl true
  def render(%{report: %BugReport{}} = assigns) do
    ~H"""
    <div class="space-y-4">
      <.link patch={~p"/admin/bug-reports"} class="link link-hover text-sm">&larr; All reports</.link>
      <div class="flex items-center gap-3">
        <h1 class="text-2xl font-bold">Bug report {@report.id}</h1>
        <span class={["badge", status_class(@report.status)]}>{@report.status}</span>
        <span :if={@report.bead_id} class="badge badge-outline font-mono" id="bead-id">{@report.bead_id}</span>
      </div>
      <p class="text-base-content/70 text-sm">
        {Categories.area_label(@report.area)} &middot; {@report.source} &middot; {Calendar.strftime(@report.inserted_at, "%Y-%m-%d %H:%M UTC")} &middot; <span id="report-server">{BezgelorWorld.BugReport.Bead.realm_text(@report)}</span>
        &middot;
        <a :if={@report.character_id} href={"/admin/characters/#{@report.character_id}"} class="link">{@report.character_name}</a>
      </p>
      <p :if={match?(%{status: "withdrawn", withdrawn_at: %DateTime{}}, @report)} class="text-sm" id="withdrawn">
        The player withdrew this report on {Calendar.strftime(@report.withdrawn_at, "%Y-%m-%d %H:%M UTC")}. It was {@report.withdrawn_from} before. They get no mail about it{if @report.bead_id, do: ", and its bead stays as it is"}.
      </p>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">What the player wrote</h2>
          <p class="whitespace-pre-wrap" id="report-text">{@report.description}</p>
          <p :if={@report.issue} class="text-sm text-base-content/70">Problem: {@report.issue}</p>
          <p :if={@report.reply_note} class="text-sm">Reply note: {@report.reply_note}</p>
        </div>
      </div>

      <.context_cards report={@report} />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div class="space-y-4">
      <div class="flex items-center justify-between">
        <div>
          <h1 class="text-2xl font-bold">Bug reports</h1>
          <p class="text-base-content/70">
            Reports players filed with <SiteComponents.game_command>/c bug</SiteComponents.game_command> or the Report a Bug window. A sync job files a bead for each in the br tracker.
          </p>
        </div>
        <button :if={@can_sync} phx-click="sync" class="btn btn-sm btn-primary" id="sync-now">Sync with tracker now</button>
      </div>

      <div :if={@notice} class={["alert", elem(@notice, 0) == :error && "alert-error", elem(@notice, 0) == :info && "alert-info"]}>
        {elem(@notice, 1)}
      </div>

      <div class="flex gap-2 flex-wrap text-sm" id="status-counts">
        <span :for={s <- @statuses} class={["badge", status_class(s)]}>{s}: {Map.get(@counts, s, 0)}</span>
      </div>

      <form method="post" phx-change="filter" class="flex gap-2">
        <select name="status" class="select select-bordered select-sm">
          <option value="">Any status</option>
          <option :for={s <- @statuses} value={s} selected={@params["status"] == s}>{s}</option>
        </select>
        <select name="area" class="select select-bordered select-sm">
          <option value="">Any area</option>
          <option :for={{a, label} <- @areas} value={a} selected={@params["area"] == to_string(a)}>{label}</option>
        </select>
      </form>

      <div class="overflow-x-auto">
        <table class="table table-sm" id="bug-reports">
          <thead>
            <tr><th>#</th><th>When</th><th>Status</th><th>About</th><th>Character</th><th>Bead</th><th>Text</th></tr>
          </thead>
          <tbody>
            <tr :for={r <- @reports} id={"report-#{r.id}"}>
              <td><.link patch={~p"/admin/bug-reports/#{r.id}"} class="link link-primary">{r.id}</.link></td>
              <td class="whitespace-nowrap">{Calendar.strftime(r.inserted_at, "%m-%d %H:%M")}</td>
              <td><span class={["badge badge-sm", status_class(r.status)]}>{r.status}</span></td>
              <td>{about(r)}</td>
              <td>{r.character_name}</td>
              <td class="font-mono">{r.bead_id}</td>
              <td class="max-w-md truncate">{r.description}</td>
            </tr>
          </tbody>
        </table>
        <p :if={@reports == []} class="text-base-content/50 py-4">No reports match.</p>
      </div>
    </div>
    """
  end

  defp about(r) do
    Challenges.label(r.context["challenge"]) ||
      get_in(r.context, ["quest", "title"]) || Categories.area_label(r.area)
  end

  defp status_class("received"), do: "badge-ghost"
  defp status_class("filed"), do: "badge-info"
  defp status_class("confirmed"), do: "badge-warning"
  defp status_class("fixed"), do: "badge-success"
  defp status_class(_), do: "badge-neutral"

  attr :report, :any, required: true

  defp context_cards(assigns) do
    ctx = assigns.report.context || %{}
    assigns = assign(assigns, ctx: ctx, challenge: ctx["challenge"])

    ~H"""
    <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
      <div class="card bg-base-100 shadow">
        <div class="card-body text-sm" id="ctx-who">
          <h2 class="card-title">Who and where</h2>
          <p>
            {get_in(@ctx, ["character", "class_name"])} level {get_in(@ctx, ["character", "level"])},
            {get_in(@ctx, ["world", "world_name"])} (world {get_in(@ctx, ["world", "world_id"])}),
            zone {get_in(@ctx, ["world", "zone_id"])}, instance {get_in(@ctx, ["world", "instance_id"])}
          </p>
          <p :if={@ctx["position"]}>Position {Enum.join(@ctx["position"], ", ")}</p>
          <p>
            Client build {get_in(@ctx, ["server", "client_build"])}; server {get_in(@ctx, ["server", "version"])}
            <span :if={get_in(@ctx, ["server", "commit"])}>({get_in(@ctx, ["server", "commit"])})</span>
          </p>
          <p :if={@ctx["target"]}>
            Target: {get_in(@ctx, ["target", "name"]) || "unknown"} (creature {get_in(@ctx, ["target", "creature_id"])},
            level {get_in(@ctx, ["target", "level"])})
          </p>
        </div>
      </div>

      <div :if={@ctx["quest"]} class="card bg-base-100 shadow">
        <div class="card-body text-sm" id="ctx-quest">
          <h2 class="card-title">Quest</h2>
          <p>{get_in(@ctx, ["quest", "title"])} (id {get_in(@ctx, ["quest", "id"])}), state {get_in(@ctx, ["quest", "state"])}</p>
          <ul class="list-disc pl-5">
            <li :for={o <- get_in(@ctx, ["quest", "objectives"]) || []}>
              objective {o["id"]} (type {o["type"]}) {o["text"]}: {o["progress"]}/{o["max"]}{if o["done"], do: " done"}
            </li>
          </ul>
        </div>
      </div>

      <div :if={@challenge} class="card bg-base-100 shadow">
        <div class="card-body text-sm" id="ctx-challenge">
          <h2 class="card-title">Challenge</h2>
          <p>{Challenges.label(@challenge)}</p>
          <p>{Challenges.summary(@challenge)}</p>
          <p :if={is_boolean(@challenge["unlocked"])}>
            <span>{if @challenge["unlocked"], do: "Unlocked", else: "Locked"}</span>
            <span> · {@challenge["completion_count"]} completions, {@challenge["failure_count"]} failures</span>
            <span :if={(@challenge["last_tier"] || 0) > 0}> · Last tier {@challenge["last_tier"]}</span>
            <span :if={(@challenge["cooldown_ms"] || 0) > 0}> · Cooldown {@challenge["cooldown_ms"]} ms</span>
          </p>
        </div>
      </div>

      <div :if={@ctx["addon_error"]} class="card bg-base-100 shadow lg:col-span-2">
        <div class="card-body text-sm" id="ctx-addon-error">
          <h2 class="card-title">Add-on error</h2>
          <p>
            {get_in(@ctx, ["addon_error", "message"])}
            <span :if={get_in(@ctx, ["addon_error", "where"])}>at {get_in(@ctx, ["addon_error", "where"])}</span>
          </p>
          <p>
            While {get_in(@ctx, ["addon_error", "step"]) || "?"}; Field Kit {get_in(@ctx, ["addon_error", "version"]) || "?"};
            {get_in(@ctx, ["addon_error", "count"]) || 1} time(s)
          </p>
          <pre :if={get_in(@ctx, ["addon_error", "stack"])} class="overflow-x-auto text-xs"><code>{get_in(@ctx, ["addon_error", "stack"])}</code></pre>
          <p :if={!get_in(@ctx, ["addon_error", "stack"])} class="text-base-content/50">No stack (the client had no debug.traceback)</p>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body text-sm" id="ctx-casts">
          <h2 class="card-title">Recent casts</h2>
          <p :if={(@ctx["recent_casts"] || []) == []} class="text-base-content/50">None recorded</p>
          <ul class="list-disc pl-5">
            <li :for={c <- @ctx["recent_casts"] || []}>{c["ability"] || c["ability_id"]}, {c["ago_s"]} s before, target {c["target_guid"]}</li>
          </ul>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body text-sm" id="ctx-events">
          <h2 class="card-title">Game events, the minute before</h2>
          <p :if={(@ctx["events"] || []) == []} class="text-base-content/50">None</p>
          <ul class="list-disc pl-5">
            <li :for={e <- @ctx["events"] || []}>
              <span class="font-mono">{e["at"] |> to_string() |> String.slice(11, 8)}</span> {e["type"]}
              <span :if={e["subject"]}>{e["subject"]}</span>
            </li>
          </ul>
        </div>
      </div>

      <div :if={@ctx["recording"]} class="card bg-base-100 shadow lg:col-span-2">
        <div class="card-body text-sm" id="ctx-recording">
          <h2 class="card-title">The player's recording, the two minutes before</h2>
          <pre class="max-h-96 overflow-auto text-xs"><code>{Enum.join(@ctx["recording"], "\n")}</code></pre>
        </div>
      </div>

      <div class="card bg-base-100 shadow lg:col-span-2">
        <div class="card-body text-sm" id="ctx-log">
          <h2 class="card-title">Server log, the minute before</h2>
          <p :if={(@ctx["log"] || []) == []} class="text-base-content/50">No lines</p>
          <pre class="overflow-x-auto text-xs"><code :for={l <- @ctx["log"] || []}>{l["at"] |> to_string() |> String.slice(11, 12)} [{l["level"]}] {l["text"]}
    </code></pre>
          <p :if={(@ctx["unhandled"] || []) != []} class="text-warning">
            Unhandled-message warnings: {length(@ctx["unhandled"])}
          </p>
        </div>
      </div>
    </div>
    """
  end
end
