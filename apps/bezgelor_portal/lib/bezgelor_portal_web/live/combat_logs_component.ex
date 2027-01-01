defmodule BezgelorPortalWeb.CombatLogsComponent do
  @moduledoc """
  "Combat logs" on the Privacy tab of the account settings (docs/design/run-feed.md): which of the player's characters are
  anonymous in the runs that other programs read. It is off for everyone until they turn it on.

  Turning it on, or off again, only asks: a dialog says what follows from it, and its button does it. Nothing but the
  account in `account_id` is read and changed; a character named in an event has to be one of its own.
  """
  use BezgelorPortalWeb, :live_component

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
        Choose how your characters appear in dungeons, expeditions, and world boss fights.
        Changes apply the next time a character joins a new run. Earlier runs and runs you are already in stay as recorded.
        Your character page can link named and anonymous runs.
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
              {if c.anonymous, do: "Goes by “#{c.anonymous_name}”, without a guild", else: "Goes by its own name"}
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
    <p>
      In new runs, {if @all?, do: "each character", else: "this character"} will use a consistent
      made-up name and have no guild listed. Your class, level, and actions will still be recorded.
    </p>
    <p class="mt-4">
      Earlier runs and runs you are already in stay as recorded. Your character page stays the same,
      so someone with its link may recognize you across runs.
    </p>
    """
  end

  defp named(assigns) do
    ~H"""
    <p>
      New runs will show your character and guild names. Runs you joined while anonymous stay anonymous.
      Your character page can still link those runs to your name.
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
