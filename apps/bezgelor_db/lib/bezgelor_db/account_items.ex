defmodule BezgelorDb.AccountItems do
  @moduledoc """
  The account inventory: items bought, gifted or granted to an account that a
  character takes (`ClientAccountItemTake`) into its bags, entitlement or
  currency, and the pending items waiting to be claimed into it
  (`ClientPendingAccountItemClaim`).

  Taking and claiming delete the row first (one atomic statement), so two
  concurrent requests can't both succeed; the caller grants what the row says
  in the same transaction, so a grant that fails keeps the row
  (`BezgelorWorld.Account.Items.take/2`). A Multi-Claim item is granted without
  `take/2`: its row stays.

  `deliver_currency/3` is the same kind of one-transaction step for the rows the
  client never shows: it locks the row, checks it is the account's and the one the plan
  names, removes it and credits the account currency it stands for, all or nothing. The
  ledger's source row is the removed row, never the plan's.

  `claim_pending_currency/3` is that step for a pending row: it locks the pending row,
  checks it against the plan, removes it and credits the currency, all or nothing.
  """

  import Ecto.Query

  alias BezgelorDb.{AccountCurrencies, Repo}
  alias BezgelorDb.Schema.{AccountItem, AccountPendingItem, Character}

  @doc "The account inventory, oldest first."
  @spec list(integer()) :: [AccountItem.t()]
  def list(account_id) do
    AccountItem
    |> where([i], i.account_id == ^account_id)
    |> order_by([i], i.id)
    |> Repo.all()
  end

  @doc "One account inventory row."
  @spec get(integer(), integer()) :: AccountItem.t() | nil
  def get(account_id, id), do: Repo.get_by(AccountItem, account_id: account_id, id: id)

  @doc "Whether the account inventory holds a row of one of these AccountItem.tbl ids."
  @spec holds_any?(integer(), [integer()]) :: boolean()
  def holds_any?(account_id, account_item_ids) do
    AccountItem
    |> where([i], i.account_id == ^account_id and i.account_item_id in ^account_item_ids)
    |> Repo.exists?()
  end

  @doc "Add an item (AccountItem.tbl id) to the account inventory."
  @spec add(integer(), integer(), keyword()) :: {:ok, AccountItem.t()} | {:error, Ecto.Changeset.t()}
  def add(account_id, account_item_id, opts \\ []) do
    %AccountItem{}
    |> AccountItem.changeset(%{
      account_id: account_id,
      account_item_id: account_item_id,
      character_id: Keyword.get(opts, :character_id)
    })
    |> Repo.insert()
  end

  @doc "Remove a row and return it, or `nil` if it was already gone."
  @spec take(integer(), integer()) :: AccountItem.t() | nil
  def take(account_id, id) do
    {_n, rows} =
      AccountItem
      |> where([i], i.account_id == ^account_id and i.id == ^id)
      |> select([i], i)
      |> Repo.delete_all()

    List.first(rows)
  end

  @doc """
  Deliver one account inventory row as the account currency it stands for: the row is locked
  for the transaction, checked to be this account's, bound to no other account's character and
  the one the plan names, removed (`take/2`, one `DELETE ... RETURNING`) and its currency
  credited with `BezgelorDb.AccountCurrencies.add/5`, all in one transaction.

  Two logins (or a login and a Take) therefore cannot both credit the row, and a row that was
  already gone credits nothing: a pre-read alone never authorises the credit. Any failure - the
  row gone, not this account's, a plan for another row, an invalid plan, the currency at its
  maximum - rolls the removal back, so the row keeps its id and binding and the ledger is
  untouched.

  `plan` is a plan the world validated against the game data (`BezgelorWorld.Account.Conversion`
  / `BezgelorWorld.Storefront`): the row it is for (`:account_item_id`), `:currency_id`,
  `:amount`, `:reason`, and optionally `:actor`. This module stores it and builds the ledger's
  `details` from the removed row (`row_id`, `account_item_id`, `source`), so a plan cannot name
  a source row other than the one it removed. It reads no game data.
  """
  @spec deliver_currency(integer(), integer(), map()) ::
          {:ok,
           %{
             row: AccountItem.t(),
             currency_id: integer(),
             amount: pos_integer(),
             balance: non_neg_integer()
           }}
          | {:error, term()}
  def deliver_currency(account_id, row_id, plan) do
    case delivery_plan(plan) do
      {:ok, plan} ->
        Repo.transaction(fn ->
          case lock_row(account_id, row_id) do
            nil ->
              Repo.rollback(:gone)

            row ->
              remove_and_credit(account_id, row, plan)
          end
        end)

      {:error, _reason} = error ->
        error
    end
  end

  # The row is locked, so the removal that follows cannot be interleaved with another delivery
  # of it; the credit is the removed row's, never a missing row's.
  defp remove_and_credit(account_id, locked, plan) do
    cond do
      not owned_by?(locked, account_id) ->
        Repo.rollback(:not_owned)

      locked.account_item_id != plan.account_item_id ->
        Repo.rollback(:mismatch)

      true ->
        case take(account_id, locked.id) do
          %AccountItem{} = removed ->
            if same_row?(removed, locked),
              do: credit(account_id, removed, plan, login_details(removed)),
              else: Repo.rollback(:gone)

          _already_gone ->
            Repo.rollback(:gone)
        end
    end
  end

  # The ledger's details for a delivered account inventory row: the row that was removed, never
  # the plan's.
  defp login_details(removed) do
    %{
      source: "account_item",
      row_id: removed.id,
      account_item_id: removed.account_item_id
    }
  end

  # The one credit both deliveries share: the currency and its ledger row, rolled back with the
  # removal when it fails. The caller names the ledger's source in `details`.
  defp credit(account_id, removed, plan, details) do
    opts = [actor: plan.actor, details: details]

    case AccountCurrencies.add(account_id, plan.currency_id, plan.amount, plan.reason, opts) do
      {:ok, balance} ->
        %{row: removed, currency_id: plan.currency_id, amount: plan.amount, balance: balance}

      {:error, error} ->
        Repo.rollback(error)
    end
  end

  # The account filter is the ownership check: another account's row is never found, so it is
  # never removed or credited. The lock is what makes a second delivery of the same row find it
  # gone (the first one's removal is visible) instead of crediting it twice.
  defp lock_row(account_id, id) do
    AccountItem
    |> where([i], i.account_id == ^account_id and i.id == ^id)
    |> lock("FOR UPDATE")
    |> Repo.one()
  end

  defp owned_by?(%AccountItem{account_id: account_id, character_id: nil}, account_id), do: true

  defp owned_by?(%AccountItem{account_id: account_id, character_id: character_id}, account_id)
       when is_integer(character_id) do
    Character
    |> where([c], c.id == ^character_id and c.account_id == ^account_id)
    |> Repo.exists?()
  end

  defp owned_by?(%AccountItem{}, _account_id), do: false

  defp same_row?(%AccountItem{} = a, %AccountItem{} = b),
    do: {a.id, a.account_item_id, a.character_id} == {b.id, b.account_item_id, b.character_id}

  # A plan must name every part of what it asks for, the row it is for included: the account
  # filter and the locked row's AccountItem id are what make it this row's credit and no other's.
  defp delivery_plan(plan) when is_map(plan) do
    account_item_id = Map.get(plan, :account_item_id)
    currency_id = Map.get(plan, :currency_id)
    amount = Map.get(plan, :amount)
    reason = Map.get(plan, :reason)
    actor = Map.get(plan, :actor)

    if is_integer(account_item_id) and account_item_id > 0 and is_integer(currency_id) and
         currency_id > 0 and is_integer(amount) and amount > 0 and is_binary(reason) and
         reason != "" and (is_nil(actor) or is_binary(actor)) do
      {:ok,
       %{
         account_item_id: account_item_id,
         currency_id: currency_id,
         amount: amount,
         reason: reason,
         actor: actor
       }}
    else
      {:error, :invalid_plan}
    end
  end

  defp delivery_plan(_plan), do: {:error, :invalid_plan}

  @doc "The pending items of an account, oldest first; `limit: n` reads the n oldest."
  @spec pending(integer(), keyword()) :: [AccountPendingItem.t()]
  def pending(account_id, opts \\ []) do
    query =
      AccountPendingItem
      |> where([i], i.account_id == ^account_id)
      |> order_by([i], i.id)

    case Keyword.get(opts, :limit) do
      nil -> Repo.all(query)
      n -> query |> limit(^n) |> Repo.all()
    end
  end

  @doc """
  Add a pending item. `transaction_id` defaults to a random UUID; `group_id` is
  the client's PendingItemGroupId, which it draws the list with. A claim names one
  row by its transaction id alone (`claim_pending/3`, `claim_pending_currency/3`),
  so items sharing a group are not claimed together.
  """
  @spec add_pending(integer(), integer(), keyword()) ::
          {:ok, AccountPendingItem.t()} | {:error, Ecto.Changeset.t()}
  def add_pending(account_id, account_item_id, opts \\ []) do
    %AccountPendingItem{}
    |> AccountPendingItem.changeset(%{
      account_id: account_id,
      account_item_id: account_item_id,
      transaction_id: Keyword.get_lazy(opts, :transaction_id, &Ecto.UUID.generate/0),
      group_id: Keyword.get(opts, :group_id, 0),
      giftable: Keyword.get(opts, :giftable, false)
    })
    |> Repo.insert()
  end

  @doc "One pending item, or `nil` when the account has none with that transaction id."
  @spec get_pending(integer(), String.t()) :: AccountPendingItem.t() | nil
  def get_pending(account_id, transaction_id) do
    Repo.get_by(AccountPendingItem, account_id: account_id, transaction_id: transaction_id)
  end

  @doc """
  Deliver one pending item as the account currency it stands for: the row is locked for the
  transaction, checked to be the one the plan names, removed and its currency credited with
  `BezgelorDb.AccountCurrencies.add/5`, all in one transaction.

  Two claims of one transaction id therefore cannot both credit it, and a claim of a row that is
  already gone credits nothing. Any failure - the row gone, a plan for another AccountItem, an
  invalid plan, the currency at its maximum - rolls the removal back, so the row stays with its
  id and the ledger is untouched. The ledger's details name the pending row (`source`,
  `transaction_id`, `account_item_id`).

  `plan` is a plan the world validated against the game data (`BezgelorWorld.Account.Items`):
  the row it is for (`:account_item_id`), `:currency_id`, `:amount`, `:reason`, and optionally
  `:actor`. As for `deliver_currency/3`, this module stores the plan and reads no game data.
  """
  @spec claim_pending_currency(integer(), String.t(), map()) ::
          {:ok,
           %{
             row: AccountPendingItem.t(),
             currency_id: integer(),
             amount: pos_integer(),
             balance: non_neg_integer()
           }}
          | {:error, term()}
  def claim_pending_currency(account_id, transaction_id, plan) do
    case delivery_plan(plan) do
      {:ok, plan} ->
        Repo.transaction(fn ->
          case lock_pending(account_id, transaction_id) do
            nil ->
              Repo.rollback(:not_found)

            pending ->
              claim_locked(account_id, pending, plan)
          end
        end)

      {:error, _reason} = error ->
        error
    end
  end

  # The row is locked, so a second claim of it finds it gone (this removal is visible) instead of
  # crediting it twice; the plan is checked before the removal, so a mismatch keeps the row.
  defp claim_locked(account_id, pending, plan) do
    if pending.account_item_id != plan.account_item_id do
      Repo.rollback(:mismatch)
    else
      Repo.delete!(pending)

      credit(account_id, pending, plan, %{
        source: "pending_account_item",
        transaction_id: pending.transaction_id,
        account_item_id: pending.account_item_id
      })
    end
  end

  defp lock_pending(account_id, transaction_id) do
    AccountPendingItem
    |> where([i], i.account_id == ^account_id and i.transaction_id == ^transaction_id)
    |> lock("FOR UPDATE")
    |> Repo.one()
  end

  @doc """
  Claim a pending item: it leaves the pending list and joins the account
  inventory, in one transaction. Returns the new inventory row.
  """
  @spec claim_pending(integer(), String.t(), keyword()) :: {:ok, AccountItem.t()} | {:error, :not_found}
  def claim_pending(account_id, transaction_id, opts \\ []) do
    Repo.transaction(fn ->
      {_n, rows} =
        AccountPendingItem
        |> where([i], i.account_id == ^account_id and i.transaction_id == ^transaction_id)
        |> select([i], i)
        |> Repo.delete_all()

      case rows do
        [%AccountPendingItem{account_item_id: account_item_id}] ->
          {:ok, item} = add(account_id, account_item_id, opts)
          item

        [] ->
          Repo.rollback(:not_found)
      end
    end)
  end

  @doc "Remove a pending item (admin); returns how many rows went."
  @spec delete_pending(integer(), String.t()) :: non_neg_integer()
  def delete_pending(account_id, transaction_id) do
    {n, _} =
      AccountPendingItem
      |> where([i], i.account_id == ^account_id and i.transaction_id == ^transaction_id)
      |> Repo.delete_all()

    n
  end
end
