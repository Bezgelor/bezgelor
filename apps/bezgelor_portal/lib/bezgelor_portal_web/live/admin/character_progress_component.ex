defmodule BezgelorPortalWeb.Admin.CharacterProgressComponent do
  @moduledoc """
  The achievements, titles and reputation tabs of the admin character page.

  Shows a character's progression with names from the client tables and lets
  an admin with the matching permission (`collections.grant_achievements`,
  `collections.grant_titles`, `characters.modify_reputation`):

    * grant, revoke or search achievements;
    * grant or revoke titles and set the active one;
    * add to, set or reset reputation with a faction.

  An online character is changed through its tracker, so its client is told at
  once (`BezgelorWorld.Portal.progress_command/2`); an offline one's stored
  data is edited. Every change is written to the audit log
  (`character.achievement_*`, `character.title_*`, `character.reputation_*`).
  The achievements tab also lists who completed each achievement first on the
  realm.
  """
  use BezgelorPortalWeb, :live_component

  alias BezgelorDb.Authorization
  alias BezgelorWorld.Portal
  alias BezgelorWorld.Progress.View

  # What each tab needs to change anything: the seeds' existing collection
  # permissions, and one for reputation.
  @permissions %{
    achievements: "collections.grant_achievements",
    titles: "collections.grant_titles",
    reputation: "characters.modify_reputation"
  }

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:query, fn -> "" end)
      |> assign_new(:viewer, fn -> :admin end)

    {:ok, load(socket)}
  end

  defp load(socket) do
    case Portal.progress_state(socket.assigns.character.id) do
      {:ok, state, online?} ->
        assign(socket, state: state, online?: online?, error: nil, notice: nil)

      {:error, reason} ->
        assign(socket, state: nil, online?: false, error: reason)
    end
  end

  defp can_modify?(assigns), do: Map.fetch!(@permissions, assigns.section) in assigns.permissions

  defp permission(section), do: Map.fetch!(@permissions, section)

  @impl true
  def render(%{state: nil} = assigns) do
    ~H"""
    <div class="alert alert-error">Could not load this character's progression.</div>
    """
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        summary: View.achievement_summary(assigns.state),
        can_modify: can_modify?(assigns)
      )

    ~H"""
    <div id={"progress-#{@section}"} class="space-y-4">
      <div class="flex flex-wrap items-center gap-3 text-sm">
        <span :if={@online? and @viewer == :admin} class="badge badge-success">Online: changes reach the client now</span>
        <span :if={not @online? and @viewer == :admin} class="badge badge-ghost">Offline: stored data is edited</span>
        <span :if={not @can_modify and @viewer == :admin} class="badge badge-warning">Read only (needs {permission(@section)})</span>
      </div>

      <div :if={@notice} id="progress-notice" class={"alert #{notice_class(@notice)} py-2"}>
        {elem(@notice, 1)}
      </div>

      <%= case @section do %>
        <% :achievements -> %>
          <.achievements_section {assigns} />
        <% :titles -> %>
          <.titles_section {assigns} />
        <% :reputation -> %>
          <.reputation_section {assigns} />
      <% end %>
    </div>
    """
  end

  defp notice_class({:info, _}), do: "alert-success"
  defp notice_class({:error, _}), do: "alert-error"

  # -- achievements ------------------------------------------------------------

  defp achievements_section(assigns) do
    assigns =
      assign(assigns,
        rows: View.achievements(assigns.state, assigns.query),
        firsts: Portal.first_completions(15)
      )

    ~H"""
    <div class="space-y-4">
      <div class="stats shadow">
        <div class="stat">
          <div class="stat-title">Completed</div>
          <div class="stat-value text-2xl" id="ach-completed">{@summary.completed}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Points</div>
          <div class="stat-value text-2xl" id="ach-points">{@summary.points}</div>
        </div>
        <div class="stat">
          <div class="stat-title">In progress</div>
          <div class="stat-value text-2xl">{@summary.in_progress}</div>
        </div>
      </div>

      <form method="post" phx-change="search" phx-submit="search" phx-target={@myself} id="achievement-search">
        <input
          type="text"
          name="query"
          value={@query}
          placeholder="Search all achievements by id, name, description or category"
          class="input input-bordered input-sm w-full max-w-xl"
          phx-debounce="300"
        />
      </form>

      <p :if={@rows == []} class="text-base-content/50">
        {if @query == "", do: "No achievement progress yet. Search to find one to grant.", else: "Nothing matches."}
      </p>

      <div :if={@rows != []} class="overflow-x-auto">
        <table class="table table-sm" id="achievement-table">
          <thead>
            <tr>
              <th>ID</th>
              <th>Achievement</th>
              <th>Progress</th>
              <th>Points</th>
              <th>Title</th>
              <th>Status</th>
              <th :if={@can_modify}></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={a <- @rows} id={"achievement-#{a.id}"}>
              <td class="font-mono text-xs">{a.id}</td>
              <td>
                <div class="font-medium">{a.name}</div>
                <div class="text-xs text-base-content/60">{a.category} {a.description}</div>
                <div :if={not a.tracked?} class="text-xs text-warning">
                  {if a.guild?, do: "Guild achievement", else: "Not driven by the game yet (type #{a.type_id}): grant only"}
                </div>
              </td>
              <td class="font-mono text-xs">{a.have}/{a.need}</td>
              <td>{a.points}</td>
              <td class="text-xs">{if a.title_id != 0, do: a.title_id, else: ""}</td>
              <td>
                <span :if={a.status == :complete} class="badge badge-success badge-sm">
                  Complete {Calendar.strftime(a.completed_at, "%Y-%m-%d")}
                </span>
                <span :if={a.status == :in_progress} class="badge badge-info badge-sm">In progress</span>
                <span :if={a.status == :none} class="badge badge-ghost badge-sm">Not started</span>
              </td>
              <td :if={@can_modify} class="whitespace-nowrap">
                <button
                  :if={a.status != :complete}
                  class="btn btn-xs btn-outline btn-success"
                  phx-click="grant_achievement"
                  phx-value-id={a.id}
                  phx-target={@myself}
                >
                  Grant
                </button>
                <button
                  :if={a.status != :none}
                  class="btn btn-xs btn-outline btn-error"
                  phx-click="revoke_achievement"
                  phx-value-id={a.id}
                  phx-target={@myself}
                  data-confirm="Remove this achievement's progress?"
                >
                  Revoke
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <div>
        <h3 class="font-semibold mb-2">First on the realm</h3>
        <p :if={@firsts == []} class="text-base-content/50 text-sm">No achievements completed yet.</p>
        <table :if={@firsts != []} class="table table-xs" id="realm-firsts">
          <thead>
            <tr>
              <th>Achievement</th>
              <th>First by</th>
              <th>When</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={f <- @firsts}>
              <td>{achievement_name(f.achievement_id)}</td>
              <td>
                <.link navigate={~p"/admin/characters/#{f.character_id}"} class="link link-primary">
                  {f.character_name}
                </.link>
              </td>
              <td>{Calendar.strftime(f.date_completed, "%Y-%m-%d %H:%M")}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  defp achievement_name(id) do
    case BezgelorData.Store.get_achievement(id) do
      {:ok, a} ->
        case BezgelorData.get_text(a.localizedTextIdTitle) do
          {:ok, text} -> "#{text} (#{id})"
          :error -> "Achievement #{id}"
        end

      :error ->
        "Achievement #{id}"
    end
  end

  # -- titles -----------------------------------------------------------------

  defp titles_section(assigns) do
    assigns =
      assign(assigns,
        rows: View.titles(assigns.state, assigns.query),
        owned: View.owned_titles(assigns.state)
      )

    ~H"""
    <div class="space-y-4">
      <p class="text-sm">
        Owns <b id="titles-owned">{@owned}</b> titles. Active title:
        <b id="active-title">{if @state.titles.active == 0, do: "none", else: @state.titles.active}</b>
        <button
          :if={@can_modify and @state.titles.active != 0}
          class="btn btn-xs btn-ghost"
          phx-click="set_title"
          phx-value-id="0"
          phx-target={@myself}
        >
          Clear
        </button>
      </p>

      <form method="post" phx-change="search" phx-submit="search" phx-target={@myself} id="title-search">
        <input
          type="text"
          name="query"
          value={@query}
          placeholder="Search all titles by id, name or category"
          class="input input-bordered input-sm w-full max-w-xl"
          phx-debounce="300"
        />
      </form>

      <p :if={@rows == []} class="text-base-content/50">
        {if @query == "", do: "No titles yet. Search to find one to grant.", else: "Nothing matches."}
      </p>

      <div :if={@rows != []} class="overflow-x-auto">
        <table class="table table-sm" id="title-table">
          <thead>
            <tr>
              <th>ID</th>
              <th>Title</th>
              <th>Category</th>
              <th>Status</th>
              <th :if={@can_modify}></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={t <- @rows} id={"title-#{t.id}"}>
              <td class="font-mono text-xs">{t.id}</td>
              <td class="font-medium">{t.name}</td>
              <td class="text-xs">{t.category}</td>
              <td>
                <span :if={t.active?} class="badge badge-primary badge-sm">Active</span>
                <span :if={t.owned? and not t.active?} class="badge badge-success badge-sm">Owned</span>
                <span :if={t.revoked?} class="badge badge-error badge-sm">Revoked</span>
                <span :if={t.lifetime > 0 and t.owned?} class="text-xs"> {t.time_remaining}s left</span>
              </td>
              <td :if={@can_modify} class="whitespace-nowrap">
                <button
                  :if={not t.owned?}
                  class="btn btn-xs btn-outline btn-success"
                  phx-click="grant_title"
                  phx-value-id={t.id}
                  phx-target={@myself}
                >
                  Grant
                </button>
                <button
                  :if={t.owned? and not t.active?}
                  class="btn btn-xs btn-outline"
                  phx-click="set_title"
                  phx-value-id={t.id}
                  phx-target={@myself}
                >
                  Set active
                </button>
                <button
                  :if={t.owned?}
                  class="btn btn-xs btn-outline btn-error"
                  phx-click="revoke_title"
                  phx-value-id={t.id}
                  phx-target={@myself}
                  data-confirm="Take this title away?"
                >
                  Revoke
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  # -- reputation ---------------------------------------------------------------

  defp reputation_section(assigns) do
    assigns = assign(assigns, rows: View.reputations(assigns.state, assigns.query))

    ~H"""
    <div class="space-y-4">
      <form method="post" phx-change="search" phx-submit="search" phx-target={@myself} id="reputation-search">
        <input
          type="text"
          name="query"
          value={@query}
          placeholder="Search factions in the reputation window by id or name"
          class="input input-bordered input-sm w-full max-w-xl"
          phx-debounce="300"
        />
      </form>

      <p :if={@rows == []} class="text-base-content/50">
        {if @query == "", do: "No reputation yet. Search for a faction to give some.", else: "Nothing matches."}
      </p>

      <div :if={@rows != []} class="overflow-x-auto">
        <table class="table table-sm" id="reputation-table">
          <thead>
            <tr>
              <th>Faction</th>
              <th>Standing</th>
              <th>Amount</th>
              <th :if={@can_modify}>Change</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={r <- @rows} id={"reputation-#{r.faction_id}"}>
              <td>
                <div class="font-medium">{r.name} <span class="font-mono text-xs">({r.faction_id})</span></div>
                <div class="text-xs text-base-content/60">{r.parent}</div>
              </td>
              <td>
                <span class="badge badge-sm">{r.level_name}</span>
                <progress
                  class="progress progress-primary w-24 ml-2"
                  value={bar(r)}
                  max="100"
                >
                </progress>
              </td>
              <td class="font-mono text-xs">{round(r.amount)} ({round(r.min)} to {round(r.max)})</td>
              <td :if={@can_modify}>
                <form method="post" phx-submit="adjust_reputation" phx-target={@myself} class="flex gap-1 items-center">
                  <input type="hidden" name="faction_id" value={r.faction_id} />
                  <input
                    type="number"
                    name="amount"
                    placeholder="amount"
                    class="input input-bordered input-xs w-24"
                  />
                  <button name="mode" value="add" class="btn btn-xs btn-outline">Add</button>
                  <button name="mode" value="set" class="btn btn-xs btn-outline">Set</button>
                  <button
                    :if={Map.has_key?(@state.reputation, r.faction_id)}
                    name="mode"
                    value="reset"
                    class="btn btn-xs btn-outline btn-error"
                    data-confirm="Reset reputation with this faction?"
                  >
                    Reset
                  </button>
                </form>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  defp bar(%{amount: amount, min: min, max: max}) when max > min,
    do: round(max(0.0, min(1.0, (amount - min) / (max - min))) * 100)

  # (Beloved, the top: both bounds are 32000)
  defp bar(%{amount: amount, max: max}) when amount >= max, do: 100
  defp bar(_), do: 0

  # -- events --------------------------------------------------------------------

  @impl true
  def handle_event("search", %{"query" => query}, socket), do: {:noreply, assign(socket, query: query)}

  def handle_event("grant_achievement", %{"id" => id}, socket),
    do: run(socket, id, {:grant_achievement, nil}, "achievement_grant", "Achievement granted")

  def handle_event("revoke_achievement", %{"id" => id}, socket),
    do: run(socket, id, {:revoke_achievement, nil}, "achievement_revoke", "Achievement revoked")

  def handle_event("grant_title", %{"id" => id}, socket),
    do: run(socket, id, {:grant_title, nil}, "title_grant", "Title granted")

  def handle_event("revoke_title", %{"id" => id}, socket),
    do: run(socket, id, {:revoke_title, nil}, "title_revoke", "Title revoked")

  def handle_event("set_title", %{"id" => id}, socket),
    do: run(socket, id, {:set_active_title, nil}, "title_set", "Active title set")

  def handle_event("adjust_reputation", %{"faction_id" => faction, "amount" => amount, "mode" => mode}, socket) do
    with {faction_id, ""} <- Integer.parse(faction),
         {:ok, command, action} <- reputation_command(mode, faction_id, amount) do
      execute(socket, command, "reputation_" <> action, %{faction_id: faction_id, amount: amount, mode: mode}, "Reputation changed")
    else
      _ -> {:noreply, assign(socket, notice: {:error, "Enter a whole number of reputation."})}
    end
  end

  defp reputation_command("reset", faction_id, _amount), do: {:ok, {:reset_reputation, faction_id}, "reset"}

  defp reputation_command(mode, faction_id, amount) when mode in ["add", "set"] do
    case Integer.parse(amount) do
      {n, ""} -> {:ok, {String.to_existing_atom(mode <> "_reputation"), faction_id, n}, mode}
      _ -> :error
    end
  end

  defp reputation_command(_, _, _), do: :error

  # One id-taking command.
  defp run(socket, id, {name, nil}, action, done) do
    case Integer.parse(id) do
      {n, ""} -> execute(socket, {name, n}, action, %{id: n}, done)
      _ -> {:noreply, assign(socket, notice: {:error, "Invalid id"})}
    end
  end

  defp execute(socket, command, action, details, done) do
    if can_modify?(socket.assigns) do
      character = socket.assigns.character

      case Portal.progress_command(character.id, command) do
        :ok ->
          Authorization.log_action(
            socket.assigns.admin,
            "character." <> action,
            "character",
            character.id,
            Map.put(details, :online, socket.assigns.online?)
          )

          {:noreply, socket |> load() |> assign(notice: {:info, done})}

        {:error, reason} ->
          {:noreply, assign(socket, notice: {:error, "Refused: #{reason_text(reason)}"})}
      end
    else
      {:noreply, assign(socket, notice: {:error, "You may not change progression"})}
    end
  end

  defp reason_text(:reputation_cap), do: "reputation is only gained up to 32000 (Beloved); use Set for more"
  defp reason_text(other), do: inspect(other)
end
