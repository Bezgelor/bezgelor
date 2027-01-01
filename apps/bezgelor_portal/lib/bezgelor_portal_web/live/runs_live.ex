defmodule BezgelorPortalWeb.RunsLive do
  @moduledoc """
  "My runs" (`/runs`, docs/design/run-feed.md): the player's last recorded runs, which the group's leader can make public.
  With `RUN_FEED_VIEWER`, also the links to the pages of the runs, of each character, and of its guild.

  Every character goes by its own name until its player makes it anonymous on the Privacy tab of the account settings
  (`BezgelorPortalWeb.CombatLogsComponent`). Both are there from the moment the feed is set up, which is before the first
  run is recorded, so that everybody can do that first. Without the feed this page leads to the dashboard.

  Only the session's account is read and changed; a run named in an event has to be one of its own.
  """
  use BezgelorPortalWeb, :live_view

  alias Bezgelor.Runs
  alias BezgelorDb.RunFeed
  alias BezgelorPortal.GameData

  @runs 20

  @impl true
  def mount(_params, _session, socket) do
    if Runs.configured?() do
      {:ok, socket |> assign(page_title: "My runs", starts_at: Runs.starts_at()) |> read()}
    else
      {:ok, push_navigate(socket, to: ~p"/dashboard")}
    end
  end

  defp read(socket) do
    account = socket.assigns.current_account.id
    assign(socket, runs: RunFeed.runs(account, @runs), pages: if(Runs.link(:player, ""), do: pages(account), else: []))
  end

  # The characters' ids and guilds as the feed has them: an anonymous one has no guild there.
  defp pages(account) do
    characters = RunFeed.characters(account)
    people = RunFeed.people(for c <- characters, do: c.feed.character_id)
    for c <- characters, do: %{name: c.name, feed: c.feed, guild: people[c.feed.character_id][:guild]}
  end

  @impl true
  def handle_event("public", %{"run" => run_id, "on" => on}, socket) when on in ["true", "false"] do
    on? = on == "true"
    run = RunFeed.run(run_id)

    socket =
      with true <- run != nil and RunFeed.may_publish?(run, socket.assigns.current_account.id, on?),
           :ok <- Runs.set_public(run.id, on?) do
        :ok = RunFeed.set_public(run, on?)
        clear_flash(socket)
      else
        false -> put_flash(socket, :error, "Only the group's leader can make a run public.")
        {:error, :down} -> put_flash(socket, :error, "That did not work. Please try again in a minute.")
      end

    {:noreply, read(socket)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto space-y-6">
      <div>
        <.link navigate={~p"/dashboard"} class="link link-hover text-sm">&larr; Dashboard</.link>
        <h1 class="text-2xl font-bold mt-2">My runs</h1>
        <p class="text-base-content/70 max-w-3xl">
          Dungeons, expeditions, and world boss fights are recorded while you play them, for analysis tools that let you
          look at them again.
        </p>
      </div>

      <section :if={@pages != []} class="card bg-base-100 shadow-xl" id="runs-pages">
        <div class="card-body">
          <h2 class="card-title">Your pages</h2>
          <p class="max-w-3xl">
            Each character has a page of its own with all its recorded runs, and so does its guild. Anyone who has a page's
            address can open it, so only give it to people who may see it. A page is there after the first run.
          </p>
          <ul class="mt-2 max-w-3xl divide-y divide-base-300 border border-base-300 rounded-lg">
            <li :for={page <- @pages} id={"page-#{page.feed.who}"} class="flex flex-wrap items-center gap-x-6 gap-y-1 p-4">
              <.page kind={:player} id={page.feed.who}>{page.name}</.page>
              <span :if={page.feed.anonymous} class="text-sm text-base-content/70">uses “{page.feed.anonymous_name}” in new runs</span>
              <.page :if={page.guild} kind={:guild} id={page.guild.who}>{page.guild.name}</.page>
            </li>
          </ul>
        </div>
      </section>

      <section class="card bg-base-100 shadow-xl" id="runs-list">
        <div class="card-body">
          <h2 class="card-title">Your last runs</h2>
          <p class="max-w-3xl">
            Everyone who can open a run sees the names of its characters and guilds. Once the leader makes a run public,
            that is everyone. You can make a character anonymous for future runs in your
            <.link navigate={~p"/settings?tab=privacy"} class="link" id="runs-privacy">privacy settings</.link>.
          </p>
          <p :if={@starts_at} id="runs-start" class="text-base-content/70">
            It starts on {Calendar.strftime(@starts_at, "%B %-d, %Y at %H:%M")} UTC. Nothing is recorded before that.
          </p>
          <p :if={@runs == []} class="text-base-content/70">
            There are none yet. A run starts with the first hit in a dungeon, an expedition, or a world boss fight.
          </p>
          <div :if={@runs != []} class="overflow-x-auto">
            <table class="table">
              <thead>
                <tr>
                  <th>Place</th>
                  <th>Started</th>
                  <th>Public</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={run <- @runs} id={"run-#{run.id}"}>
                  <td>
                    <.page kind={:run} id={run.id}>{run.place}</.page>
                    <span :if={run.difficulty != "normal"} class="badge badge-sm">{run.difficulty}</span>
                  </td>
                  <td title={Calendar.strftime(run.started_at, "%Y-%m-%d %H:%M UTC")}>
                    {GameData.format_relative_time(run.started_at)}
                  </td>
                  <td>
                    {if run.public, do: "Yes", else: "No"}
                    <button
                      :if={RunFeed.may_publish?(run, @current_account.id, not run.public)}
                      type="button"
                      class="btn btn-xs btn-outline ml-2"
                      phx-click="public"
                      phx-value-run={run.id}
                      phx-value-on={to_string(not run.public)}
                    >
                      {if run.public, do: "Take back", else: "Make public"}
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </section>
    </div>
    """
  end

  attr :kind, :atom, required: true
  attr :id, :string, required: true
  slot :inner_block, required: true

  # A link to its page, or without `RUN_FEED_VIEWER` only the name. (The address is a secret: it goes along nowhere.)
  defp page(assigns) do
    ~H"""
    <a
      :if={Runs.link(@kind, @id)}
      href={Runs.link(@kind, @id)}
      class="link font-semibold"
      target="_blank"
      rel="noopener noreferrer"
    >{render_slot(@inner_block)}</a>
    <span :if={!Runs.link(@kind, @id)} class="font-semibold">{render_slot(@inner_block)}</span>
    """
  end
end
