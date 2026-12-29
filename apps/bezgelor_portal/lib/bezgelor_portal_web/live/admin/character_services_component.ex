defmodule BezgelorPortalWeb.Admin.CharacterServicesComponent do
  @moduledoc """
  The bank, durability and bind point tabs of a character's page
  (`BezgelorWorld.Services`).

  **Admin** (`viewer: :admin`):

    * *Bank*: the bank's contents and bag slots (read with `characters.view`);
      move an item to the bags, put items into the bank and set the bank bag
      slots bought (`characters.manage_bank`).
    * *Durability*: every durable item's durability and repair cost; repair
      everything for free (`characters.manage_durability`).
    * *Bind point*: where the character is bound, the Recall cooldown and the
      death dialog's Wake Here cooldown (with the death rules in force,
      `BezgelorWorld.Death`); bind it to any known bind point, clear it, end
      either cooldown (`characters.manage_bindpoint`).

  An online character is changed through its own connection, so its client
  is told at once; an offline one's stored data is edited. Every change is
  written to the audit log (`character.bank_grant`, `character.bank_withdraw`,
  `character.bank_slots_set`, `character.repair_all`, `character.bindpoint_set`,
  `character.recall_reset`, `character.wake_here_reset`).

  **Player** (`viewer: :player`): the same three views, read only.
  """
  use BezgelorPortalWeb, :live_component

  alias BezgelorDb.Authorization
  alias BezgelorPortal.MailView
  alias BezgelorWorld.Services

  @permissions %{
    bank: "characters.manage_bank",
    durability: "characters.manage_durability",
    bind_point: "characters.manage_bindpoint"
  }

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:viewer, fn -> :admin end)
      |> assign_new(:notice, fn -> nil end)

    {:ok, load(socket)}
  end

  defp load(socket) do
    id = socket.assigns.character.id

    data =
      case socket.assigns.section do
        :bank -> Services.bank_state(id)
        :durability -> Services.durability_state(id)
        :bind_point -> Services.bind_state(id)
      end

    assign(socket, data: data, online?: Services.online?(id))
  end

  defp can_modify?(assigns),
    do:
      assigns.viewer == :admin and
        Map.fetch!(@permissions, assigns.section) in assigns.permissions

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :can_modify, can_modify?(assigns))

    ~H"""
    <div id={"services-#{@section}"} class="space-y-4">
      <div :if={@viewer == :admin} class="flex flex-wrap items-center gap-3 text-sm">
        <span :if={@online?} class="badge badge-success">Online: changes reach the client now</span>
        <span :if={not @online?} class="badge badge-ghost">Offline: stored data is edited</span>
        <span :if={not @can_modify} class="badge badge-warning">
          Read only (needs {Map.fetch!(permissions(), @section)})
        </span>
      </div>

      <div :if={@notice} id="services-notice" class={"alert #{notice_class(@notice)} py-2"}>
        {elem(@notice, 1)}
      </div>

      <%= case @section do %>
        <% :bank -> %>
          <.bank_section {assigns} />
        <% :durability -> %>
          <.durability_section {assigns} />
        <% :bind_point -> %>
          <.bind_section {assigns} />
      <% end %>
    </div>
    """
  end

  defp permissions, do: @permissions

  defp notice_class({:info, _}), do: "alert-success"
  defp notice_class({:error, _}), do: "alert-error"

  # -- bank ------------------------------------------------------------------------------

  defp bank_section(assigns) do
    ~H"""
    <div class="space-y-4">
      <div class="stats shadow">
        <div class="stat">
          <div class="stat-title">Bank slots</div>
          <div class="stat-value text-2xl" id="bank-capacity">
            {@data.capacity - @data.free}/{@data.capacity}
          </div>
        </div>
        <div class="stat">
          <div class="stat-title">Bag slots</div>
          <div class="stat-value text-2xl" id="bank-bag-slots">{@data.bag_slots}</div>
          <div class="stat-desc">{@data.base_slots} free + {@data.bought} bought + {@data.account_slots} from the store</div>
        </div>
        <div class="stat">
          <div class="stat-title">Next slot</div>
          <div class="stat-value text-2xl" id="bank-next-price">
            {if @data.next_price == :none,
              do: "all open",
              else: MailView.format_credits(@data.next_price)}
          </div>
        </div>
      </div>

      <p :if={@data.items == []} class="text-base-content/50" id="bank-empty">The bank is empty.</p>

      <div :if={@data.items != []} class="overflow-x-auto">
        <table class="table table-sm" id="bank-items">
          <thead>
            <tr>
              <th>Slot</th>
              <th>Item</th>
              <th>Stack</th>
              <th :if={@can_modify}></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={item <- @data.items} id={"bank-item-#{item.id}"}>
              <td>{item.slot}</td>
              <td>{MailView.item_label(item.item_id)}</td>
              <td>{item.quantity}</td>
              <td :if={@can_modify} class="text-right">
                <button
                  type="button"
                  class="btn btn-outline btn-xs"
                  phx-click="bank_withdraw"
                  phx-value-id={item.id}
                  phx-target={@myself}
                >
                  Move to bags
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <div :if={@data.bags != []}>
        <h4 class="font-semibold text-sm mb-1">Bank bags</h4>
        <ul class="text-sm" id="bank-bags">
          <li :for={bag <- @data.bags}>
            BankBag{bag.slot - 21}: {MailView.item_label(bag.item_id)}
          </li>
        </ul>
      </div>

      <div :if={@can_modify} class="grid gap-4 md:grid-cols-2">
        <form
          method="post"
          id="bank-grant"
          phx-submit="bank_grant"
          phx-target={@myself}
          class="card bg-base-200 p-3 space-y-2"
        >
          <h4 class="font-semibold text-sm">Put items in the bank</h4>
          <div class="flex gap-2">
            <input
              type="number"
              name="item_id"
              min="1"
              placeholder="Item id"
              class="input input-bordered input-sm w-32"
            />
            <input
              type="number"
              name="quantity"
              min="1"
              value="1"
              class="input input-bordered input-sm w-20"
            />
            <button class="btn btn-primary btn-sm">Grant</button>
          </div>
        </form>

        <form
          method="post"
          id="bank-slots"
          phx-submit="bank_slots"
          phx-target={@myself}
          class="card bg-base-200 p-3 space-y-2"
        >
          <h4 class="font-semibold text-sm">Bank bag slots bought (0-{@data.max_bought})</h4>
          <div class="flex gap-2">
            <input
              type="number"
              name="slots"
              min="0"
              max={@data.max_bought}
              value={@data.bought}
              class="input input-bordered input-sm w-24"
            />
            <button class="btn btn-primary btn-sm">Set</button>
          </div>
        </form>
      </div>
    </div>
    """
  end

  # -- durability -------------------------------------------------------------------------

  defp durability_section(assigns) do
    ~H"""
    <div class="space-y-4">
      <p :if={@data.items == []} class="text-base-content/50" id="durability-empty">
        No equipment with durability.
      </p>

      <div :if={@data.items != []} class="overflow-x-auto">
        <table class="table table-sm" id="durability-items">
          <thead>
            <tr>
              <th>Where</th>
              <th>Item</th>
              <th>Durability</th>
              <th>Repair cost</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={item <- @data.items} id={"durability-item-#{item.id}"}>
              <td>{where(item)}</td>
              <td>{MailView.item_label(item.item_id)}</td>
              <td>
                <progress
                  class={"progress w-24 #{progress_class(item.percent)}"}
                  value={item.percent}
                  max="100"
                >
                </progress>
                <span class="ml-2">{item.percent}%</span>
                <span :if={item.percent == 0} class="badge badge-error badge-sm ml-1">broken</span>
              </td>
              <td>{MailView.format_credits(item.repair_cost)}</td>
            </tr>
          </tbody>
        </table>
      </div>

      <div class="flex items-center gap-4">
        <span id="repair-all-cost">
          Repair everything: {MailView.format_credits(@data.repair_all_cost)}
        </span>
        <button
          :if={@can_modify}
          id="repair-all"
          type="button"
          class="btn btn-primary btn-sm"
          phx-click="repair_all"
          phx-target={@myself}
          disabled={@data.repair_all_cost == 0 and Enum.all?(@data.items, &(&1.percent == 100))}
          data-confirm="Repair all of this character's equipment for free?"
        >
          Repair all (free)
        </button>
      </div>
    </div>
    """
  end

  defp where(%{location: 0, slot: slot}), do: "Equipped #{slot}"
  defp where(%{location: 1, slot: slot}), do: "Bag #{slot}"
  defp where(%{location: _, slot: slot}), do: "Slot #{slot}"

  defp progress_class(0), do: "progress-error"
  defp progress_class(p) when p < 25, do: "progress-warning"
  defp progress_class(_), do: "progress-success"

  # -- bind point --------------------------------------------------------------------------

  defp bind_section(assigns) do
    ~H"""
    <div class="space-y-4">
      <div class="stats shadow">
        <div class="stat">
          <div class="stat-title">Bind point</div>
          <div class="stat-value text-2xl" id="bind-current">
            {if @data.bind_point_id == 0, do: "none", else: @data.name}
          </div>
          <div :if={@data.bind_point_id != 0} class="stat-desc" id="bind-place">
            {place(@data.bind_point)}
          </div>
        </div>
        <div class="stat">
          <div class="stat-title">Recall cooldown</div>
          <div class="stat-value text-2xl" id="recall-cooldown">
            {if @data.recall_remaining_ms == 0,
              do: "ready",
              else: format_ms(@data.recall_remaining_ms)}
          </div>
        </div>
        <div class="stat">
          <div class="stat-title">Wake Here cooldown</div>
          <div class="stat-value text-2xl" id="wake-here-cooldown">
            {if @data.wake_here_remaining_ms == 0,
              do: "ready",
              else: format_ms(@data.wake_here_remaining_ms)}
          </div>
          <div class="stat-desc" id="death-mode">death rules: {@data.death_mode}</div>
        </div>
      </div>

      <div :if={@can_modify} class="grid gap-4 md:grid-cols-2">
        <form
          method="post"
          id="bind-set"
          phx-submit="bind_set"
          phx-target={@myself}
          class="card bg-base-200 p-3 space-y-2"
        >
          <h4 class="font-semibold text-sm">Bind to</h4>
          <div class="flex gap-2">
            <select name="id" class="select select-bordered select-sm">
              <option
                :for={bp <- Enum.filter(@data.bind_points, & &1.located?)}
                value={bp.id}
                selected={bp.id == @data.bind_point_id}
              >
                {bp.name} (#{bp.id}, {faction_label(bp.faction)})
              </option>
            </select>
            <button class="btn btn-primary btn-sm">Bind</button>
            <button
              type="button"
              class="btn btn-ghost btn-sm"
              id="bind-clear"
              phx-click="bind_clear"
              phx-target={@myself}
            >
              Clear
            </button>
          </div>
        </form>

        <div class="card bg-base-200 p-3 space-y-2">
          <h4 class="font-semibold text-sm">Recall cooldown</h4>
          <button
            type="button"
            id="recall-reset"
            class="btn btn-outline btn-sm w-fit"
            phx-click="recall_reset"
            phx-target={@myself}
            disabled={@data.recall_remaining_ms == 0}
          >
            End the cooldown
          </button>
          <p class="text-xs text-base-content/60">
            An online player's client keeps its own timer until the next login.
          </p>
        </div>

        <div class="card bg-base-200 p-3 space-y-2">
          <h4 class="font-semibold text-sm">Wake Here cooldown</h4>
          <button
            type="button"
            id="wake-here-reset"
            class="btn btn-outline btn-sm w-fit"
            phx-click="wake_here_reset"
            phx-target={@myself}
            disabled={@data.wake_here_remaining_ms == 0}
          >
            End the cooldown
          </button>
          <p class="text-xs text-base-content/60">
            A character in the world keeps its cooldown until it changes zone or logs in again.
          </p>
        </div>
      </div>

      <details class="text-sm">
        <summary class="cursor-pointer">All bind points ({length(@data.bind_points)})</summary>
        <table class="table table-xs mt-2" id="bind-points">
          <thead>
            <tr>
              <th>Id</th>
              <th>Name</th>
              <th>Faction</th>
              <th>Place</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={bp <- @data.bind_points}>
              <td>{bp.id}</td>
              <td>{bp.name}</td>
              <td>{faction_label(bp.faction)}</td>
              <td>{if bp.located?, do: place(bp), else: "no known place"}</td>
            </tr>
          </tbody>
        </table>
      </details>
    </div>
    """
  end

  defp place(nil), do: ""

  defp place(%{world_id: world, position: {x, y, z}}),
    do: "world #{world} at #{round(x)}, #{round(y)}, #{round(z)}"

  defp faction_label(0), do: "any"
  defp faction_label(1), do: "Exile"
  defp faction_label(2), do: "Dominion"
  defp faction_label(_), do: "?"

  defp format_ms(ms) do
    seconds = div(ms, 1000)
    "#{div(seconds, 60)}m #{rem(seconds, 60)}s"
  end

  # -- events ---------------------------------------------------------------------------------

  @impl true
  def handle_event("bank_grant", %{"item_id" => item_id, "quantity" => quantity}, socket) do
    with {item, ""} <- Integer.parse(item_id),
         {count, ""} when count > 0 <- Integer.parse(quantity) do
      act(
        socket,
        :bank,
        "bank_grant",
        %{item_id: item, quantity: count},
        "Items put in the bank",
        fn id ->
          Services.bank_grant(id, item, count)
        end
      )
    else
      _ -> {:noreply, assign(socket, notice: {:error, "Enter an item id and a quantity."})}
    end
  end

  def handle_event("bank_withdraw", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {item_id, ""} ->
        act(socket, :bank, "bank_withdraw", %{item: item_id}, "Item moved to the bags", fn cid ->
          Services.bank_withdraw(cid, item_id)
        end)

      _ ->
        {:noreply, assign(socket, notice: {:error, "Invalid item."})}
    end
  end

  def handle_event("bank_slots", %{"slots" => slots}, socket) do
    case Integer.parse(slots) do
      {n, ""} when n in 0..8 ->
        act(socket, :bank, "bank_slots_set", %{slots: n}, "Bank bag slots set", fn id ->
          Services.set_bank_slots(id, n)
        end)

      _ ->
        {:noreply, assign(socket, notice: {:error, "Slots bought must be 0 to 8."})}
    end
  end

  def handle_event("repair_all", _params, socket) do
    act(socket, :durability, "repair_all", %{}, "Equipment repaired", fn id ->
      Services.repair_all(id)
    end)
  end

  def handle_event("bind_set", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {n, ""} when n > 0 ->
        act(socket, :bind_point, "bindpoint_set", %{bind_point_id: n}, "Bind point set", fn cid ->
          Services.set_bind_point(cid, n)
        end)

      _ ->
        {:noreply, assign(socket, notice: {:error, "Choose a bind point."})}
    end
  end

  def handle_event("bind_clear", _params, socket) do
    act(socket, :bind_point, "bindpoint_set", %{bind_point_id: 0}, "Bind point cleared", fn id ->
      Services.set_bind_point(id, 0)
    end)
  end

  def handle_event("recall_reset", _params, socket) do
    act(socket, :bind_point, "recall_reset", %{}, "Recall cooldown ended", fn id ->
      Services.reset_recall_cooldown(id)
    end)
  end

  def handle_event("wake_here_reset", _params, socket) do
    act(socket, :bind_point, "wake_here_reset", %{}, "Wake Here cooldown ended", fn id ->
      Services.reset_wake_here_cooldown(id)
    end)
  end

  defp act(socket, section, action, details, done, fun) do
    if can_modify?(Map.put(socket.assigns, :section, section)) do
      character = socket.assigns.character

      case fun.(character.id) do
        result when result == :ok or (is_tuple(result) and elem(result, 0) == :ok) ->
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
      {:noreply, assign(socket, notice: {:error, "You may not change this"})}
    end
  end

  defp reason_text(:bank_full), do: "the bank is full"
  defp reason_text(:bags_full), do: "the character's bags are full"
  defp reason_text(:unknown_item), do: "unknown item"
  defp reason_text(:no_item), do: "that item is no longer there"
  defp reason_text(:nothing_to_repair), do: "nothing needs repair"
  defp reason_text(:unknown_bind_point), do: "that bind point has no known place"
  defp reason_text(reason), do: inspect(reason)
end
