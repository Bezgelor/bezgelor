defmodule BezgelorWorld.Account.Conversion do
  @moduledoc """
  The account inventory rows that are pure currency, delivered at the character list.

  A row of the account inventory whose AccountItem is a **pure currency** (an account currency
  and nothing else: a Character Rename Token, a service-token pack, a Fortune Coin bundle) is
  never shown in the client's account inventory: `AccountItemLib.GetAccountItems` skips every row
  with a nonzero `accountCurrencyEnum` before it builds the list, so there is no Take for such a
  row. A purchase credits one itself (`BezgelorWorld.Storefront`), but a row that reached the
  inventory another way - an older shop, a grant, a gift claimed from the pending items - stays
  hidden and the currency it stands for never arrives.

  This module delivers those rows once, at the character list, before the first balance snapshot,
  so the currency is simply part of the balances the client is told. It is the **plan** half of
  the step: it reads the game data, validates it, and hands `BezgelorDb.AccountItems` a plan
  (`:account_item_id`, `:currency_id`, `:amount`, `:reason`, `:actor`). The database locks the
  row, checks it against that plan, removes it and credits the currency in one transaction
  (`BezgelorDb.AccountItems.deliver_currency/3`), so a row that was already taken, or credited
  by another login, credits nothing, and any failure leaves the row, its id and its binding,
  and the ledger, as they were.

  The step never costs the player the character list: a failure in the plan or in a row's delivery
  is logged, ends the conversion for this login and leaves the rest for the next. One character
  list converts at most 100 rows.

  ## What is eligible

  Only rows whose AccountItem table row is pure currency, by the shared
  `BezgelorWorld.Storefront.currency_components/1`. The table row alone decides: what a row grants
  does not depend on whether an offer sells it, so a row no offer names converts like any other,
  and nothing is hard-coded. A row that also grants an item, an entitlement or an unlock
  set, a row naming a currency the client does not know, and a row the client gates behind a
  prerequisite are all left alone: one delivery path, not two, and no bypassed gate. Pending
  items are not read: a pending row is a claim, which is separate work (`BezgelorWorld.Account.Items.claim/2`
  delivers it as the same currency when the player claims it, at the character list or in the
  world).

  A row bound to a character of this account converts, as an unbound one does, because the
  currency is the account's. Another account's row is never selected, let alone consumed.

  ## What it does not do

  Ordinary balances and queries stay read-only; the only write is the row's removal and its
  credit, in one database transaction, with the reason `account_item_login` and the removed
  row's id and AccountItem id in the ledger details - the database builds those from the row it
  removed, not from the plan. No purchase, loyalty or sale is recorded. The credit reaches the
  client only as the first `ServerAccountCurrencies` snapshot the character list builds after it
  (`BezgelorWorld.Account.Currencies.list_packet/1`) - there is no second, stale grant after it,
  and a refused conversion leaves the snapshot at the account's true balances.
  """

  alias BezgelorData.Store
  alias BezgelorDb.AccountItems
  alias BezgelorWorld.Storefront

  require Logger

  # The ledger's reason for a currency an account inventory row becomes at login: apart from the
  # store's own credits (`store_purchase_item`) and from a Take's (`account_item`).
  @reason "account_item_login"

  # The most rows one character list converts; the rest wait for the next one.
  @per_login 100

  @doc "The ledger reason of a login conversion."
  @spec reason() :: String.t()
  def reason, do: @reason

  @doc """
  Deliver the account's eligible account inventory rows as their currency, oldest row first, at
  most #{@per_login} of them in one login.

  Returns `{:ok, summary}` with

    * `:delivered` - what was actually credited, `%{row_id, account_item_id, currency_id, amount,
      balance}` per row, in row order;
    * `:refused` - `{row_id, reason}` for a row that could not be delivered (a currency at its
      maximum, say); the row is untouched and the login goes on. The reason is `:failed` when the
      delivery raised or exited: that row is untouched too, and no later row is tried in this
      login.

  A row that is already gone (taken, or delivered by an earlier login) is neither delivered nor
  refused: there is nothing to credit. The function never fails, raises or exits, so the character
  list arrives whatever happens here. It does not read the balances either: the caller's snapshot
  (`BezgelorWorld.Account.Currencies.list_packet/1`) reads them once, after this step.
  """
  @spec deliver(integer()) :: {:ok, %{delivered: [map()], refused: [{integer(), term()}]}}
  def deliver(account_id) do
    planned =
      guarded(account_id, "the plan", fn -> account_id |> AccountItems.list() |> plans() end)

    case planned do
      {:ok, plans} ->
        {now, later} = Enum.split(plans, @per_login)
        log_later(account_id, later)
        {delivered, refused} = deliver_plans(account_id, now)
        {:ok, %{delivered: Enum.reverse(delivered), refused: Enum.reverse(refused)}}

      :failed ->
        {:ok, %{delivered: [], refused: []}}
    end
  end

  defp deliver_plans(account_id, plans) do
    Enum.reduce_while(plans, {[], []}, fn plan, {delivered, refused} ->
      what = "account item row #{plan.row_id} (AccountItem #{plan.account_item_id})"

      answer =
        guarded(account_id, what, fn ->
          AccountItems.deliver_currency(account_id, plan.row_id, plan)
        end)

      case answer do
        {:ok, {:ok, result}} ->
          # The credit is committed: a failure to report it is not a failure to deliver it.
          guarded(account_id, "the report of " <> what, fn ->
            log_delivered(account_id, plan, result)
          end)

          {:cont, {[result | delivered], refused}}

        {:ok, {:error, :gone}} ->
          # Already delivered, by a Take or by an earlier login: nothing to credit, nothing to say.
          {:cont, {delivered, refused}}

        {:ok, {:error, error}} ->
          Logger.warning(
            "[AccountCurrency] login conversion of #{what} refused: #{inspect(error)}",
            account_id: account_id
          )

          {:cont, {delivered, [{plan.row_id, error} | refused]}}

        :failed ->
          {:halt, {delivered, [{plan.row_id, :failed} | refused]}}
      end
    end)
  end

  # Run one step of the conversion. An exception or an exit (a database call that times out, say)
  # is logged and answered with `:failed`; the step's own transaction has rolled back by then.
  defp guarded(account_id, what, step) do
    {:ok, step.()}
  rescue
    error -> log_failed(account_id, what, Exception.message(error))
  catch
    :exit, reason -> log_failed(account_id, what, "exit " <> inspect(reason))
  end

  defp log_failed(account_id, what, detail) do
    Logger.error("[AccountCurrency] login conversion failed at #{what}: #{detail}",
      account_id: account_id
    )

    :failed
  end

  defp log_later(_account_id, []), do: :ok

  defp log_later(account_id, later) do
    Logger.info(
      "[AccountCurrency] #{length(later)} account item rows wait for the next character list " <>
        "(at most #{@per_login} are converted at one)",
      account_id: account_id
    )
  end

  @doc """
  The plans for the eligible rows among `rows` (an account inventory, as read), oldest row first.
  Pure: it reads the AccountItem table and changes nothing.
  """
  @spec plans([map()]) :: [map()]
  def plans([]), do: []

  def plans(rows) do
    components = Storefront.currency_components(rows)

    if components == %{} do
      []
    else
      rows
      |> Enum.sort_by(& &1.id)
      |> Enum.flat_map(&plan_for(&1, components))
    end
  end

  defp plan_for(row, components) do
    case Map.fetch(components, row.account_item_id) do
      {:ok, %{currency_id: currency_id, amount: amount}} ->
        [
          %{
            row_id: row.id,
            account_item_id: row.account_item_id,
            currency_id: currency_id,
            amount: amount,
            reason: @reason,
            actor: "login"
          }
        ]

      :error ->
        []
    end
  end

  defp log_delivered(account_id, plan, result) do
    Logger.info(
      "[AccountCurrency] account item row #{plan.row_id} delivered as #{result.amount} of " <>
        "currency #{result.currency_id} (#{@reason}), balance #{result.balance}",
      account_id: account_id
    )

    # After the commit only, so a rolled-back delivery leaves no event behind.
    :telemetry.execute(
      [:bezgelor, :account, :currency],
      %{
        delta: result.amount,
        balance: result.balance
      },
      %{currency_id: result.currency_id, reason: @reason}
    )

    BezgelorWorld.EconomyEvents.account_currency(
      account_id,
      result.currency_id,
      result.amount,
      result.balance,
      @reason
    )

    unless matches_data?(plan) do
      Logger.warning(
        "[AccountCurrency] the data for AccountItem #{plan.account_item_id} no longer names " <>
          "#{plan.amount} of currency #{plan.currency_id} after its login conversion " <>
          "(row #{plan.row_id})",
        account_id: account_id
      )
    end
  end

  # Whether the row's AccountItem still names the currency the plan credited; a warning when a
  # data reload between the plan and the commit changed it.
  defp matches_data?(plan) do
    case Store.get_account_item(plan.account_item_id) do
      {:ok, entry} ->
        Map.get(entry, :accountCurrencyEnum) == plan.currency_id and
          Map.get(entry, :accountCurrencyAmount) == plan.amount

      :error ->
        false
    end
  end
end
