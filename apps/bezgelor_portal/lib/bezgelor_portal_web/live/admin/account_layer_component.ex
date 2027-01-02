defmodule BezgelorPortalWeb.Admin.AccountLayerComponent do
  @moduledoc """
  An account's currencies, entitlements and account items: the admin user
  page's "Account layer" card (viewer `:admin`) and the player portal's read-only
  Account tab (viewer `:player`).

  An admin with the matching permission can:

    * grant, revoke or set an **account currency** (service tokens, Omnibits,
      NCoins, ...), `economy.grant_currency`. Each change is also written to the
      currency trail (`account_currency_transactions`) shown below the balances;
    * set or add to an **entitlement** (account scope, or a character's for the
      character scope), `economy.grant_currency`;
    * give the account an **account item**, to its inventory or its pending
      list, or remove one, `economy.grant_items`.

  Changes go through the game's rules (`BezgelorWorld.Portal`) and reach an
  online player's client at once. Every change is written to the audit log
  (`account.currency_*`, `account.entitlement_*`, `account.item_*`).
  """
  use BezgelorPortalWeb, :live_component

  alias BezgelorDb.Authorization
  alias BezgelorWorld.Portal

  require Logger

  @currency_permission "economy.grant_currency"
  @item_permission "economy.grant_items"

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:viewer, fn -> :admin end)
      |> assign_new(:locked, fn -> false end)
      |> assign_new(:notice, fn -> nil end)

    {:ok, load(socket)}
  end

  defp load(socket) do
    account = socket.assigns.account

    assign(socket,
      currencies: Portal.account_currencies(account.id),
      log: Portal.account_currency_log(account.id, 12),
      entitlements: Portal.account_entitlements(account.id, nil),
      definitions: Portal.entitlement_definitions(),
      items: Portal.account_items(account.id),
      choices: if(socket.assigns.viewer == :admin, do: Portal.account_item_choices(), else: []),
      characters: BezgelorDb.Characters.list_characters(account.id),
      purchases: Portal.store_purchases(account_id: account.id, limit: 25)
    )
  end

  defp can?(assigns, permission), do: assigns.viewer == :admin and permission in assigns.permissions

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        can_currency: can?(assigns, @currency_permission),
        can_items: can?(assigns, @item_permission)
      )

    ~H"""
    <div id="account-layer" class="space-y-6">
      <div :if={@notice} id="account-notice" class={"alert py-2 #{notice_class(@notice)}"}>{elem(@notice, 1)}</div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Account currencies</h2>
          <p :if={@viewer == :admin and not @can_currency} class="text-xs text-warning">
            {if @locked, do: "Read only", else: "Read only (needs economy.grant_currency)"}
          </p>
          <table class="table table-sm" id="currency-table">
            <thead>
              <tr>
                <th>Currency</th>
                <th class="text-right">Balance</th>
                <th :if={@can_currency}>Change</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={c <- @currencies} id={"currency-#{c.id}"}>
                <td>{c.name} <span class="font-mono text-xs">({c.id})</span></td>
                <td class="text-right font-mono" id={"currency-balance-#{c.id}"}>{c.balance}</td>
                <td :if={@can_currency}>
                  <form method="post" phx-submit="currency" phx-target={@myself} class="flex gap-1 items-center">
                    <input type="hidden" name="currency_id" value={c.id} />
                    <input type="number" name="amount" min="0" placeholder="amount" class="input input-bordered input-xs w-24" />
                    <button name="op" value="grant" class="btn btn-xs btn-outline btn-success">Grant</button>
                    <button name="op" value="revoke" class="btn btn-xs btn-outline btn-error">Revoke</button>
                    <button name="op" value="set" class="btn btn-xs btn-outline">Set</button>
                  </form>
                </td>
              </tr>
            </tbody>
          </table>

          <details :if={@log != []} class="mt-2">
            <summary class="cursor-pointer text-sm">Recent changes</summary>
            <table class="table table-xs" id="currency-log">
              <thead>
                <tr><th>When</th><th>Currency</th><th>Change</th><th>Balance</th><th>Why</th><th>By</th></tr>
              </thead>
              <tbody>
                <tr :for={t <- @log}>
                  <td class="text-xs">{Calendar.strftime(t.inserted_at, "%Y-%m-%d %H:%M")}</td>
                  <td>{t.currency_id}</td>
                  <td class="font-mono">{if t.delta > 0, do: "+#{t.delta}", else: t.delta}</td>
                  <td class="font-mono">{t.balance}</td>
                  <td>{t.reason}</td>
                  <td class="text-xs">{t.actor}</td>
                </tr>
              </tbody>
            </table>
          </details>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Entitlements</h2>
          <p :if={@entitlements == []} class="text-base-content/50" id="no-entitlements">No account entitlements yet.</p>
          <table :if={@entitlements != []} class="table table-sm" id="entitlement-table">
            <thead><tr><th>Entitlement</th><th>Scope</th><th class="text-right">Count</th></tr></thead>
            <tbody>
              <tr :for={e <- @entitlements} id={"entitlement-#{e.id}"}>
                <td>{e.name} <span class="font-mono text-xs">({e.id})</span></td>
                <td>{e.scope}</td>
                <td class="text-right font-mono">{e.count} / {e.max}</td>
              </tr>
            </tbody>
          </table>

          <form method="post" :if={@can_currency} id="entitlement-form" phx-submit="entitlement" phx-target={@myself} class="flex flex-wrap gap-2 items-end mt-2">
            <select name="id" class="select select-bordered select-sm">
              <option :for={d <- @definitions} value={d.id}>{d.id} {d.name} ({d.scope}, max {d.max})</option>
            </select>
            <select name="character_id" class="select select-bordered select-sm">
              <option value="">(account)</option>
              <option :for={c <- @characters} value={c.id}>{c.name}</option>
            </select>
            <input type="number" name="count" min="0" placeholder="count" class="input input-bordered input-sm w-24" />
            <button name="op" value="add" class="btn btn-sm btn-outline">Add</button>
            <button name="op" value="set" class="btn btn-sm btn-outline">Set</button>
          </form>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Account items</h2>
          <table class="table table-sm" id="account-items">
            <thead><tr><th>Where</th><th>Item</th><th :if={@can_items}></th></tr></thead>
            <tbody>
              <tr :for={i <- @items.items} id={"account-item-#{i.id}"}>
                <td>inventory {i.id}</td>
                <td>{i.label} <span class="font-mono text-xs">(AccountItem {i.account_item_id})</span></td>
                <td :if={@can_items}>
                  <button class="btn btn-xs btn-outline btn-error" phx-click="remove_item" phx-target={@myself}
                    phx-value-kind="inventory" phx-value-id={i.id} data-confirm="Remove this account item?">Remove</button>
                </td>
              </tr>
              <tr :for={i <- @items.pending} id={"pending-item-#{i.id}"}>
                <td>pending</td>
                <td>{i.label} <span class="font-mono text-xs">(AccountItem {i.account_item_id})</span></td>
                <td :if={@can_items}>
                  <button class="btn btn-xs btn-outline btn-error" phx-click="remove_item" phx-target={@myself}
                    phx-value-kind="pending" phx-value-id={i.transaction_id} data-confirm="Remove this pending item?">Remove</button>
                </td>
              </tr>
              <tr :if={@items.items == [] and @items.pending == []}><td colspan="3" class="text-base-content/50">None.</td></tr>
            </tbody>
          </table>

          <form method="post" :if={@can_items} id="item-form" phx-submit="grant_item" phx-target={@myself} class="flex flex-wrap gap-2 items-end mt-2">
            <select name="account_item_id" class="select select-bordered select-sm max-w-md">
              <option :for={c <- @choices} value={c.id}>{c.id}: {c.label}</option>
            </select>
            <select name="kind" class="select select-bordered select-sm">
              <option value="inventory">to the inventory</option>
              <option value="pending">to pending (claim first)</option>
            </select>
            <button class="btn btn-sm btn-outline">Give</button>
          </form>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Store purchases</h2>
          <p :if={@purchases == []} id="no-purchases" class="text-base-content/50">Nothing bought in the store yet.</p>
          <table :if={@purchases != []} id="store-purchases" class="table table-sm">
            <thead><tr><th>When (UTC)</th><th>Offer</th><th>Qty</th><th>Paid</th><th>Mode</th><th>Gift to</th></tr></thead>
            <tbody>
              <tr :for={p <- @purchases} id={"store-purchase-#{p.id}"}>
                <td class="whitespace-nowrap font-mono text-xs">{Calendar.strftime(p.at, "%Y-%m-%d %H:%M")}</td>
                <td>{p.offer_name}</td>
                <td>{p.quantity}</td>
                <td>{p.price} <span class="text-xs">{p.currency}</span><span :if={p.mode == "free"} class="text-xs text-base-content/50"> (list {p.list_price})</span></td>
                <td>{p.mode}</td>
                <td class="text-xs">{p.gift_to}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>
    """
  end

  defp notice_class({:info, _}), do: "alert-success"
  defp notice_class({:error, _}), do: "alert-error"

  # -- events -----------------------------------------------------------------------

  @impl true
  def handle_event("currency", %{"currency_id" => id, "amount" => amount, "op" => op}, socket) do
    with true <- can?(socket.assigns, @currency_permission),
         {currency_id, ""} <- Integer.parse(id),
         {n, ""} <- Integer.parse(amount),
         {:ok, op} <- currency_op(op) do
      account = socket.assigns.account
      admin = socket.assigns.admin
      actor = "admin #{admin.email}"

      case Portal.change_account_currency(account.id, currency_id, op, n, actor) do
        {:ok, balance} ->
          audit(socket, "account.currency_#{op}", %{currency_id: currency_id, amount: n, balance: balance})
          {:noreply, notify(socket, {:info, "Currency #{currency_id} is now #{balance}"})}

        {:error, reason} ->
          {:noreply, notify(socket, {:error, "Refused: #{reason}"})}
      end
    else
      false -> {:noreply, notify(socket, {:error, "You may not change currencies"})}
      _ -> {:noreply, notify(socket, {:error, "Enter a whole amount"})}
    end
  end

  def handle_event("entitlement", %{"id" => id, "count" => count, "op" => op, "character_id" => character_id}, socket) do
    with true <- can?(socket.assigns, @currency_permission),
         {entitlement, ""} <- Integer.parse(id),
         {n, ""} <- Integer.parse(count),
         op when op in ["add", "set"] <- op do
      character = if character_id == "", do: nil, else: String.to_integer(character_id)
      op = String.to_existing_atom(op)

      case Portal.change_entitlement(socket.assigns.account.id, character, entitlement, op, n) do
        {:ok, total} ->
          audit(socket, "account.entitlement_#{op}", %{entitlement_id: entitlement, count: n, character_id: character, total: total})
          {:noreply, notify(socket, {:info, "Entitlement #{entitlement} is now #{total}"})}

        {:error, reason} ->
          {:noreply, notify(socket, {:error, "Refused: #{reason}"})}
      end
    else
      false -> {:noreply, notify(socket, {:error, "You may not change entitlements"})}
      _ -> {:noreply, notify(socket, {:error, "Enter a whole count"})}
    end
  end

  def handle_event("grant_item", %{"account_item_id" => id, "kind" => kind}, socket) do
    with true <- can?(socket.assigns, @item_permission),
         {item_id, ""} <- Integer.parse(id),
         kind when kind in ["inventory", "pending"] <- kind do
      kind = String.to_existing_atom(kind)

      case Portal.grant_account_item(socket.assigns.account.id, item_id, kind) do
        :ok ->
          audit(socket, "account.item_grant", %{account_item_id: item_id, kind: kind})
          {:noreply, notify(socket, {:info, "Account item #{item_id} given"})}

        {:error, reason} ->
          {:noreply, notify(socket, {:error, "Refused: #{reason}"})}
      end
    else
      false -> {:noreply, notify(socket, {:error, "You may not give account items"})}
      _ -> {:noreply, notify(socket, {:error, "Pick an account item"})}
    end
  end

  def handle_event("remove_item", %{"kind" => kind, "id" => id}, socket) do
    with true <- can?(socket.assigns, @item_permission),
         {kind, id} <- remove_args(kind, id),
         :ok <- Portal.remove_account_item(socket.assigns.account.id, kind, id) do
      audit(socket, "account.item_remove", %{kind: kind, id: id})
      {:noreply, notify(socket, {:info, "Account item removed"})}
    else
      false -> {:noreply, notify(socket, {:error, "You may not remove account items"})}
      _ -> {:noreply, notify(socket, {:error, "Nothing to remove"})}
    end
  end

  defp remove_args("inventory", id) do
    case Integer.parse(id) do
      {n, ""} -> {:inventory, n}
      _ -> :error
    end
  end

  defp remove_args("pending", id), do: {:pending, id}
  defp remove_args(_, _), do: :error

  defp currency_op("grant"), do: {:ok, :grant}
  defp currency_op("revoke"), do: {:ok, :revoke}
  defp currency_op("set"), do: {:ok, :set}
  defp currency_op(_), do: :error

  defp audit(socket, action, details) do
    Authorization.log_action(socket.assigns.admin, action, "account", socket.assigns.account.id, details)
  end

  defp notify(socket, notice), do: socket |> load() |> assign(notice: notice)
end
