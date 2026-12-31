defmodule BezgelorPortalWeb.CombatLogsComponent do
  @moduledoc """
  "Combat logs" on the Privacy tab of the account settings (docs/design/run-feed.md): which of the player's characters are
  anonymous in the runs that other programs read. It is off for everyone until they turn it on.

  Turning it on, or off again, only asks: a dialog says what follows from it, and its button does it. Nothing but the
  account in `account_id` is read and changed; a character named in an event has to be one of its own.
  """
  use BezgelorPortalWeb, :live_component

  alias Bezgelor.Runs
  alias BezgelorDb.RunFeed

  @impl true
  def mount(socket), do: {:ok, assign(socket, asked: nil)}

  @impl true
  def update(assigns, socket), do: {:ok, socket |> assign(id: assigns.id, account_id: assigns.account_id) |> read()}

  defp read(socket) do
    characters = RunFeed.characters(socket.assigns.account_id)
    assign(socket, characters: characters, all?: characters != [] and Enum.all?(characters, & &1.feed.anonymous))
  end

  @impl true
  def handle_event("ask", %{"character" => "all"}, socket),
    do: {:noreply, assign(socket, asked: %{who: :all, name: nil, on?: not socket.assigns.all?})}

  def handle_event("ask", %{"character" => id}, socket) do
    asked =
      with %{name: name, feed: c} <- Enum.find(socket.assigns.characters, &(to_string(&1.feed.character_id) == id)),
           do: %{who: c.character_id, name: name, on?: not c.anonymous}

    {:noreply, assign(socket, asked: asked)}
  end

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, asked: nil)}

  def handle_event("confirm", _params, %{assigns: %{asked: %{who: who, on?: on?}}} = socket) do
    %{account_id: account, characters: characters} = socket.assigns
    ids = if who == :all, do: for(%{feed: c} <- characters, c.anonymous != on?, do: c.character_id), else: [who]
    for id <- ids, do: RunFeed.set_anonymous(account, id, on?)
    Runs.look_again()
    {:noreply, socket |> assign(asked: nil) |> read()}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <h2 class="card-title text-xl mb-6">Privacy</h2>

      <h3 class="font-semibold text-lg mb-2">Combat logs</h3>
      <p class="max-w-3xl">
        Dungeons, expeditions, and world boss fights are recorded for analysis tools, which draw them so you can
        look at them again. Everyone who can open a run sees the names of its characters and guilds, unless you
        make yours anonymous here.
      </p>
      <p class="text-base-content/70 max-w-3xl mt-2">
        <.link navigate={~p"/runs"} class="link">My runs</.link> has the last ones you were in.
      </p>

      <p :if={@characters == []} class="text-base-content/70 mt-4">You have no characters yet.</p>
      <ul :if={@characters != []} class="mt-4 max-w-3xl divide-y divide-base-300 border border-base-300 rounded-lg">
        <li :if={length(@characters) > 1} id="combat-logs-all" class="flex items-center justify-between gap-4 p-4">
          <div>
            <div class="font-semibold">All my characters are anonymous</div>
            <div class="text-sm text-base-content/70">New characters are, too, as long as this is on.</div>
          </div>
          <.switch on?={@all?} character="all" label="All my characters are anonymous" target={@myself} />
        </li>
        <li
          :for={%{name: name, feed: c} <- @characters}
          id={"combat-logs-#{c.character_id}"}
          class="flex items-center justify-between gap-4 p-4"
        >
          <div>
            <div class="font-semibold">{name}</div>
            <div class="text-sm text-base-content/70">
              {if c.anonymous, do: "Goes by “#{c.name}”, without a guild", else: "Goes by its own name"}
            </div>
          </div>
          <.switch on?={c.anonymous} character={c.character_id} label={"#{name} is anonymous"} target={@myself} />
        </li>
      </ul>

      <.modal :if={@asked} id="combat-logs-ask" show on_cancel={JS.push("cancel", target: @myself)}>
        <:title>{title(@asked)}</:title>
        <.anonymous :if={@asked.on?} all?={@asked.who == :all} />
        <.named :if={not @asked.on?} />
        <div class="modal-action">
          <button type="button" class="btn" phx-click="cancel" phx-target={@myself}>Cancel</button>
          <button type="button" id="combat-logs-confirm" class="btn btn-primary" phx-click="confirm" phx-target={@myself}>
            {if @asked.on?, do: "Make anonymous", else: "Show by name"}
          </button>
        </div>
      </.modal>
    </div>
    """
  end

  defp title(%{who: :all, on?: true}), do: "Make all your characters anonymous?"
  defp title(%{who: :all}), do: "Show all your characters by name again?"
  defp title(%{name: name, on?: true}), do: "Make #{name} anonymous?"
  defp title(%{name: name}), do: "Show #{name} by name again?"

  attr :all?, :boolean, required: true

  defp anonymous(assigns) do
    ~H"""
    <ul class="list-disc pl-5 space-y-2">
      <li>
        <strong>Name:</strong> in every run, older ones too, {if @all?, do: "each character", else: "this character"} goes
        by a made-up name like “Anonymous 482137”. It is always the same one, so somebody who knows it is you can tell in
        other runs, too.
      </li>
      <li>
        <strong>Guild:</strong> the runs no longer say which guild you are in, and you no longer count for it there.
      </li>
      <li>
        <strong>Going back:</strong> you can turn this off at any time. The name then comes back everywhere, but the guild
        only in runs from then on.
      </li>
      <li>
        <strong>What stays:</strong> runs are still recorded, with class, level, and everything you did.
      </li>
      <li><strong>What we can't change:</strong> pictures and copies somebody already has.</li>
    </ul>
    <p class="mt-4">In the game nothing changes: not your name, not your guild, not your loot.</p>
    """
  end

  defp named(assigns) do
    ~H"""
    <p>
      The name comes back in every run, older ones too, also in those you played while anonymous. Whoever sees it then can
      keep it. The guild only comes back in runs from now on.
    </p>
    """
  end

  attr :on?, :boolean, required: true
  attr :character, :any, required: true
  attr :label, :string, required: true
  attr :target, :any, required: true

  # A button, not a checkbox: a click only asks, so nothing may look switched before the answer.
  defp switch(assigns) do
    ~H"""
    <button
      type="button"
      role="switch"
      class="toggle toggle-primary shrink-0"
      aria-checked={to_string(@on?)}
      aria-label={@label}
      phx-click="ask"
      phx-value-character={@character}
      phx-target={@target}
    >
    </button>
    """
  end
end
