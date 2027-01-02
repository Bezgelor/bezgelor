defmodule BezgelorPortalWeb.Admin.CharacterLoreComponent do
  @moduledoc """
  The lore, zone completion and tutorials tabs of the character page.

  Shows a character's datacubes, tales and journals, Galactic Archive, zone
  completion per zone and the tutorials the server has sent, with names from
  the client tables, and lets an admin with `characters.modify_lore`:

    * grant or revoke a datacube, tale or journal volume;
    * unlock an archive entry or forget an article;
    * reveal or hide a zone map;
    * send a tutorial now, or make the server send the zone tutorials again.

  An online character is changed through its tracker, so its client is told
  at once (`BezgelorWorld.Portal.progress_command/2`); an offline one's stored
  data is edited. Every change is written to the audit log
  (`character.datacube_*`, `character.archive_*`, `character.map_*`,
  `character.tutorial_*`). The player's own page shows the lore and zones
  tabs read-only (`viewer: :player`).

  Zone completion here is the server's own count of the numbers the client
  computes itself (the client has no zone completion message): datacubes,
  tales and journals are exact, exploration is the zone map, quests and
  challenges are approximate.
  """
  use BezgelorPortalWeb, :live_component

  alias BezgelorDb.Authorization
  alias BezgelorWorld.Lore.View
  alias BezgelorWorld.Portal

  @permission "characters.modify_lore"

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:query, fn -> "" end)
      |> assign_new(:article_query, fn -> "" end)
      |> assign_new(:viewer, fn -> :admin end)

    {:ok, load(socket)}
  end

  defp load(socket) do
    case Portal.progress_state(socket.assigns.character.id) do
      {:ok, state, online?} ->
        quests =
          try do
            for h <- BezgelorDb.Quests.get_history(socket.assigns.character.id), do: h.quest_id
          rescue
            _ -> []
          end

        challenges =
          try do
            for c <- BezgelorDb.Challenges.for_character(socket.assigns.character.id),
                (c.completion_count || 0) > 0,
                do: c.challenge_id
          rescue
            _ -> []
          end

        assign(socket,
          state: state,
          online?: online?,
          error: nil,
          notice: nil,
          completed_quests: quests,
          completed_challenges: challenges
        )

      {:error, reason} ->
        assign(socket, state: nil, online?: false, error: reason)
    end
  end

  defp can_modify?(assigns), do: @permission in assigns.permissions

  @impl true
  def render(%{state: nil} = assigns) do
    ~H"""
    <div class="alert alert-error">Could not load this character's lore.</div>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, can_modify: can_modify?(assigns), permission: @permission)

    ~H"""
    <div id={"lore-#{@section}"} class="space-y-4">
      <div class="flex flex-wrap items-center gap-3 text-sm">
        <span :if={@online? and @viewer == :admin} class="badge badge-success">Online: changes reach the client now</span>
        <span :if={not @online? and @viewer == :admin} class="badge badge-ghost">Offline: stored data is edited</span>
        <span :if={not @can_modify and @viewer == :admin} class="badge badge-warning">Read only (needs {@permission})</span>
      </div>

      <div :if={@notice} id="lore-notice" class={"alert #{notice_class(@notice)} py-2"}>
        {elem(@notice, 1)}
      </div>

      <%= case @section do %>
        <% :lore -> %>
          <.lore_section {assigns} />
        <% :zones -> %>
          <.zones_section {assigns} />
        <% :tutorials -> %>
          <.tutorials_section {assigns} />
      <% end %>
    </div>
    """
  end

  defp notice_class({:info, _}), do: "alert-success"
  defp notice_class({:error, _}), do: "alert-error"

  # -- datacubes and the archive ---------------------------------------------------------

  defp lore_section(assigns) do
    assigns =
      assign(assigns,
        summary: View.summary(assigns.state),
        rows: View.datacubes(assigns.state, assigns.query),
        articles: View.articles(assigns.state, assigns.article_query)
      )

    ~H"""
    <div class="space-y-6">
      <div class="stats shadow">
        <div class="stat">
          <div class="stat-title">Datacubes</div>
          <div class="stat-value text-2xl" id="lore-datacubes">{@summary.datacubes}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Tales</div>
          <div class="stat-value text-2xl" id="lore-tales">{@summary.tales}</div>
        </div>
        <div class="stat">
          <div class="stat-title">Journal volumes</div>
          <div class="stat-value text-2xl" id="lore-volumes">{@summary.volumes}</div>
          <div class="stat-desc">{@summary.complete_volumes} complete</div>
        </div>
        <div class="stat">
          <div class="stat-title">Archive</div>
          <div class="stat-value text-2xl" id="lore-entries">{@summary.entries}</div>
          <div class="stat-desc">entries in {@summary.articles} articles</div>
        </div>
      </div>

      <div>
        <h3 class="font-semibold mb-2">Datacubes, tales and journals</h3>
        <form method="post" phx-change="search" phx-submit="search" phx-target={@myself} id="datacube-search">
          <input
            type="text"
            name="query"
            value={@query}
            placeholder="Search every datacube and journal volume by id, title or zone"
            class="input input-bordered input-sm w-full max-w-xl"
            phx-debounce="300"
          />
        </form>

        <p :if={@rows == []} class="text-base-content/50 mt-2">
          {if @query == "", do: "None found yet. Search to find one to grant.", else: "Nothing matches."}
        </p>

        <div :if={@rows != []} class="overflow-x-auto mt-2">
          <table class="table table-sm" id="datacube-table">
            <thead>
              <tr>
                <th>Kind</th>
                <th>Id</th>
                <th>Title</th>
                <th>Zone</th>
                <th>Faction</th>
                <th>Parts</th>
                <th>Status</th>
                <th :if={@can_modify}></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={d <- @rows} id={"datacube-#{d.kind}-#{d.id}"}>
                <td class="text-xs">{d.type}</td>
                <td class="font-mono text-xs">{d.id}</td>
                <td class="font-medium">{d.name}</td>
                <td class="text-xs">{d.zone}</td>
                <td class="text-xs">{d.faction}</td>
                <td class="font-mono text-xs">{d.parts}</td>
                <td>
                  <span :if={d.status == :complete} class="badge badge-success badge-sm">Complete</span>
                  <span :if={d.status == :partial} class="badge badge-info badge-sm">In progress</span>
                  <span :if={d.status == :none} class="badge badge-ghost badge-sm">Not found</span>
                </td>
                <td :if={@can_modify} class="whitespace-nowrap">
                  <button
                    :if={d.status != :complete}
                    class="btn btn-xs btn-outline btn-success"
                    phx-click="grant_datacube"
                    phx-value-kind={d.kind}
                    phx-value-id={d.id}
                    phx-target={@myself}
                  >
                    Grant
                  </button>
                  <button
                    :if={d.status != :none}
                    class="btn btn-xs btn-outline btn-error"
                    phx-click="revoke_datacube"
                    phx-value-kind={d.kind}
                    phx-value-id={d.id}
                    phx-target={@myself}
                    data-confirm="Take this away from the character?"
                  >
                    Revoke
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <div>
        <h3 class="font-semibold mb-2">Galactic Archive</h3>
        <form method="post" phx-change="search_articles" phx-submit="search_articles" phx-target={@myself} id="article-search">
          <input
            type="text"
            name="query"
            value={@article_query}
            placeholder="Search every archive article by id or title"
            class="input input-bordered input-sm w-full max-w-xl"
            phx-debounce="300"
          />
        </form>

        <p :if={@articles == []} class="text-base-content/50 mt-2">
          {if @article_query == "", do: "No archive entries yet. Search to find an article.", else: "Nothing matches."}
        </p>

        <div :for={a <- @articles} id={"article-#{a.id}"} class="mt-3 border border-base-300 rounded-lg p-3">
          <div class="flex flex-wrap items-center gap-2">
            <span class="font-medium">{a.title}</span>
            <span class="font-mono text-xs">#{a.id}</span>
            <span class="text-xs text-base-content/60">{a.zone}</span>
            <span :if={a.status == :complete} class="badge badge-success badge-sm">All entries</span>
            <span :if={a.status == :partial} class="badge badge-info badge-sm">Some entries</span>
            <span :if={a.status == :none} class="badge badge-ghost badge-sm">Locked</span>
            <span :if={a.viewed?} class="badge badge-outline badge-sm">Read</span>
            <button
              :if={@can_modify and a.status != :none}
              class="btn btn-xs btn-outline btn-error ml-auto"
              phx-click="revoke_article"
              phx-value-id={a.id}
              phx-target={@myself}
              data-confirm="Forget this article?"
            >
              Forget article
            </button>
          </div>
          <ul class="mt-2 text-sm">
            <li :for={e <- a.entries} id={"entry-#{e.id}"} class="flex items-center gap-2">
              <span class={if e.unlocked?, do: "text-success", else: "text-base-content/40"}>
                {if e.unlocked?, do: "unlocked", else: "locked"}
              </span>
              <span>{e.heading}</span>
              <span class="font-mono text-xs text-base-content/50">#{e.id}</span>
              <button
                :if={@can_modify and not e.unlocked?}
                class="btn btn-xs btn-outline btn-success"
                phx-click="unlock_entry"
                phx-value-id={e.id}
                phx-target={@myself}
              >
                Unlock
              </button>
            </li>
          </ul>
        </div>
      </div>
    </div>
    """
  end

  # -- zone completion ----------------------------------------------------------------------

  defp zones_section(assigns) do
    assigns =
      assign(assigns,
        rows: View.zones(assigns.state, assigns.completed_quests, assigns.completed_challenges)
      )

    ~H"""
    <div class="space-y-3">
      <p class="text-sm text-base-content/70">
        The client works zone completion out itself from its quests, challenges, datacubes and zone map;
        these are the server's counts of the same goals. Quests and challenges are approximate.
      </p>
      <div class="overflow-x-auto">
        <table class="table table-sm" id="zone-table">
          <thead>
            <tr>
              <th>Zone</th>
              <th>Faction</th>
              <th>Done</th>
              <th>Datacubes</th>
              <th>Tales</th>
              <th>Journals</th>
              <th>Quests</th>
              <th>Challenges</th>
              <th>Explored</th>
              <th :if={@can_modify}>Map</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={z <- @rows} id={"zone-#{z.map_zone_id}-#{z.faction_enum}"}>
              <td class="font-medium">{z.name}</td>
              <td class="text-xs">{z.faction_label}</td>
              <td>
                <progress class="progress progress-primary w-20" value={z.percent} max="100"></progress>
                <span class="text-xs ml-1">{z.percent}%</span>
              </td>
              <td class="font-mono text-xs">{z.done.datacubes}/{z.goals.datacubes}</td>
              <td class="font-mono text-xs">{z.done.tales}/{z.goals.tales}</td>
              <td class="font-mono text-xs">{z.done.journals}/{z.goals.journals}</td>
              <td class="font-mono text-xs">{z.done.quests}/{z.goals.quests}</td>
              <td class="font-mono text-xs">{z.done.challenges}/{z.goals.challenges}</td>
              <td class="font-mono text-xs">{z.done.exploration}%</td>
              <td :if={@can_modify} class="whitespace-nowrap">
                <button
                  class="btn btn-xs btn-outline btn-success"
                  phx-click="reveal_map"
                  phx-value-id={z.map_zone_id}
                  phx-target={@myself}
                >
                  Reveal
                </button>
                <button
                  :if={z.revealed?}
                  class="btn btn-xs btn-outline btn-error"
                  phx-click="hide_map"
                  phx-value-id={z.map_zone_id}
                  phx-target={@myself}
                  data-confirm="Hide this zone map again?"
                >
                  Hide
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  # -- tutorials --------------------------------------------------------------------------------

  defp tutorials_section(assigns) do
    assigns = assign(assigns, sent: View.tutorials(assigns.state), unsent: View.unsent(assigns.state))

    ~H"""
    <div class="space-y-4">
      <p class="text-sm text-base-content/70">
        The client keeps which tutorials the player has viewed (its Tutorials.xml). The server only
        remembers which it has sent, so each zone welcome is sent once. Forgetting them makes the
        server send them again; the client still decides whether to show one it has already viewed.
      </p>

      <div>
        <h3 class="font-semibold mb-2 flex items-center gap-2">
          Sent <span id="tutorials-sent-count" class="badge badge-sm">{length(@sent)}</span>
          <button
            :if={@can_modify and @sent != []}
            class="btn btn-xs btn-outline btn-error"
            phx-click="reset_tutorials"
            phx-value-id="all"
            phx-target={@myself}
            data-confirm="Forget every tutorial sent to this character?"
          >
            Reset all
          </button>
        </h3>
        <p :if={@sent == []} class="text-base-content/50">None sent yet.</p>
        <ul id="tutorials-sent" class="text-sm">
          <li :for={t <- @sent} id={"tutorial-sent-#{t.id}"} class="flex items-center gap-2">
            <span class="font-mono text-xs">#{t.id}</span>
            <span>{t.title}</span>
            <button
              :if={@can_modify}
              class="btn btn-xs btn-ghost"
              phx-click="send_tutorial"
              phx-value-id={t.id}
              phx-target={@myself}
            >
              Send again
            </button>
            <button
              :if={@can_modify}
              class="btn btn-xs btn-ghost"
              phx-click="reset_tutorials"
              phx-value-id={t.id}
              phx-target={@myself}
            >
              Forget
            </button>
          </li>
        </ul>
      </div>

      <div>
        <h3 class="font-semibold mb-2">Zone tutorials not sent yet</h3>
        <ul id="tutorials-unsent" class="text-sm columns-1 md:columns-2">
          <li :for={t <- @unsent} id={"tutorial-unsent-#{t.id}"} class="flex items-center gap-2">
            <span class="font-mono text-xs">#{t.id}</span>
            <span>{t.title}</span>
            <button
              :if={@can_modify}
              class="btn btn-xs btn-outline btn-success"
              phx-click="send_tutorial"
              phx-value-id={t.id}
              phx-target={@myself}
            >
              Send
            </button>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  # -- events -------------------------------------------------------------------------------------

  @impl true
  def handle_event("search", %{"query" => query}, socket), do: {:noreply, assign(socket, query: query)}
  def handle_event("search_articles", %{"query" => query}, socket), do: {:noreply, assign(socket, article_query: query)}

  def handle_event("grant_datacube", %{"kind" => kind, "id" => id}, socket) do
    with_id(socket, id, fn n ->
      execute(socket, {:grant_datacube, kind(kind), n}, "datacube_grant", %{kind: kind, id: n}, "Granted")
    end)
  end

  def handle_event("revoke_datacube", %{"kind" => kind, "id" => id}, socket) do
    with_id(socket, id, fn n ->
      execute(socket, {:revoke_datacube, kind(kind), n}, "datacube_revoke", %{kind: kind, id: n}, "Revoked")
    end)
  end

  def handle_event("unlock_entry", %{"id" => id}, socket) do
    with_id(socket, id, &execute(socket, {:unlock_archive_entry, &1}, "archive_unlock", %{entry_id: &1}, "Entry unlocked"))
  end

  def handle_event("revoke_article", %{"id" => id}, socket) do
    with_id(socket, id, &execute(socket, {:revoke_archive_article, &1}, "archive_revoke", %{article_id: &1}, "Article forgotten"))
  end

  def handle_event("reveal_map", %{"id" => id}, socket) do
    with_id(socket, id, &execute(socket, {:reveal_map, &1}, "map_reveal", %{map_zone_id: &1}, "Zone map revealed"))
  end

  def handle_event("hide_map", %{"id" => id}, socket) do
    with_id(socket, id, &execute(socket, {:hide_map, &1}, "map_hide", %{map_zone_id: &1}, "Zone map hidden"))
  end

  def handle_event("send_tutorial", %{"id" => id}, socket) do
    with_id(socket, id, &execute(socket, {:send_tutorial, &1}, "tutorial_send", %{tutorial_id: &1}, "Tutorial sent"))
  end

  def handle_event("reset_tutorials", %{"id" => "all"}, socket),
    do: execute(socket, {:reset_tutorials, :all}, "tutorial_reset", %{tutorial_id: "all"}, "Sent tutorials forgotten")

  def handle_event("reset_tutorials", %{"id" => id}, socket) do
    with_id(socket, id, &execute(socket, {:reset_tutorials, &1}, "tutorial_reset", %{tutorial_id: &1}, "Tutorial forgotten"))
  end

  defp kind("datacube"), do: :datacube
  defp kind("volume"), do: :volume

  defp with_id(socket, id, fun) do
    case Integer.parse(id) do
      {n, ""} -> fun.(n)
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
          {:noreply, assign(socket, notice: {:error, "Refused: #{inspect(reason)}"})}
      end
    else
      {:noreply, assign(socket, notice: {:error, "You may not change lore"})}
    end
  end
end
