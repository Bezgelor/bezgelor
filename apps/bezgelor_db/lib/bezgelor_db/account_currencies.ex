defmodule BezgelorDb.AccountCurrencies do
  @moduledoc """
  Account currencies (NexusForever `AccountCurrencyModel` / `AccountCurrencyManager`):
  service tokens, Omnibits, NCoins and the rest of AccountCurrencyType.tbl,
  held per account and shared by all its characters.

  Rules (which currencies exist, caps) are in `BezgelorWorld.Account.Currencies`;
  this module only stores balances. Every change is one atomic statement plus a
  `account_currency_transactions` row in the same transaction, so concurrent
  grants and spends (two admins, a spend racing a grant) never lose an update,
  and a spend can never take a balance below zero.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{AccountCurrency, AccountCurrencyTransaction}

  # PostgreSQL bigint
  @max_balance 9_223_372_036_854_775_807

  @type opts :: [actor: String.t() | nil, details: map()]

  @doc "All balances of an account, `%{currency_id => amount}` (currencies never granted are absent)."
  @spec balances(integer()) :: %{integer() => non_neg_integer()}
  def balances(account_id) do
    AccountCurrency
    |> where([c], c.account_id == ^account_id)
    |> select([c], {c.currency_id, c.amount})
    |> Repo.all()
    |> Map.new()
  end

  @doc "One balance (0 when never granted)."
  @spec balance(integer(), integer()) :: non_neg_integer()
  def balance(account_id, currency_id) do
    AccountCurrency
    |> where([c], c.account_id == ^account_id and c.currency_id == ^currency_id)
    |> select([c], c.amount)
    |> Repo.one()
    |> Kernel.||(0)
  end

  @doc "Add `amount` (> 0). Returns the new balance."
  @spec add(integer(), integer(), pos_integer(), String.t(), opts()) ::
          {:ok, non_neg_integer()} | {:error, :invalid_amount | :overflow}
  def add(account_id, currency_id, amount, reason, opts \\ [])

  def add(account_id, currency_id, amount, reason, opts) when is_integer(amount) and amount > 0 do
    Repo.transaction(fn ->
      current = lock_balance(account_id, currency_id)

      if current + amount > @max_balance do
        Repo.rollback(:overflow)
      else
        write(account_id, currency_id, current + amount, amount, reason, opts)
      end
    end)
  end

  def add(_account_id, _currency_id, _amount, _reason, _opts), do: {:error, :invalid_amount}

  @doc """
  Add `amount` (> 0) only if the account has never had a change of this currency (no
  `account_currency_transactions` row for it): a once-per-account grant. The balance row is locked
  first, so two characters of one account asking at once get it once. Returns the new balance, or
  `{:error, :not_first}`.
  """
  @spec add_first(integer(), integer(), pos_integer(), String.t(), opts()) ::
          {:ok, non_neg_integer()} | {:error, :invalid_amount | :not_first}
  def add_first(account_id, currency_id, amount, reason, opts \\ [])

  def add_first(account_id, currency_id, amount, reason, opts)
      when is_integer(amount) and amount > 0 do
    Repo.transaction(fn ->
      current = lock_balance(account_id, currency_id)

      had? =
        AccountCurrencyTransaction
        |> where([t], t.account_id == ^account_id and t.currency_id == ^currency_id)
        |> Repo.exists?()

      if had?,
        do: Repo.rollback(:not_first),
        else: write(account_id, currency_id, current + amount, amount, reason, opts)
    end)
  end

  def add_first(_account_id, _currency_id, _amount, _reason, _opts), do: {:error, :invalid_amount}

  @doc """
  Take `amount` (> 0) if the account has it. Returns the new balance.
  An optional `:write` runs in the same transaction after the debit. It returns
  `:ok` or `{:error, reason}`, which rolls back both the debit and its ledger entry.
  """
  @spec subtract(integer(), integer(), pos_integer(), String.t(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, :invalid_amount | :insufficient_funds | :write_failed}
  def subtract(account_id, currency_id, amount, reason, opts \\ [])

  def subtract(account_id, currency_id, amount, reason, opts) when is_integer(amount) and amount > 0 do
    Repo.transaction(fn ->
      current = lock_balance(account_id, currency_id)

      if current < amount do
        Repo.rollback(:insufficient_funds)
      else
        balance = write(account_id, currency_id, current - amount, -amount, reason, opts)

        if save = opts[:write] do
          case save.() do
            :ok -> :ok
            {:error, _} -> Repo.rollback(:write_failed)
          end
        end

        balance
      end
    end)
  end

  def subtract(_account_id, _currency_id, _amount, _reason, _opts), do: {:error, :invalid_amount}

  @doc """
  Take several currencies at once, `%{currency_id => amount}`, all or nothing. Returns the new balances.
  `:write` runs in the same transaction, as for `subtract/5`.
  """
  @spec subtract_all(integer(), %{integer() => pos_integer()}, String.t(), keyword()) ::
          {:ok, %{integer() => non_neg_integer()}} | {:error, :insufficient_funds | :write_failed}
  def subtract_all(account_id, amounts, reason, opts \\ []) do
    Repo.transaction(fn ->
      # (always in the same order, so two spends of one account cannot lock each other out)
      balances =
        for {currency_id, amount} <- Enum.sort(amounts), into: %{} do
          current = lock_balance(account_id, currency_id)
          if current < amount, do: Repo.rollback(:insufficient_funds)
          {currency_id, write(account_id, currency_id, current - amount, -amount, reason, opts)}
        end

      if save = opts[:write] do
        with {:error, _} <- save.(), do: Repo.rollback(:write_failed)
      end

      balances
    end)
  end

  @doc "Set the balance (admin). Returns the new balance."
  @spec set(integer(), integer(), non_neg_integer(), String.t(), opts()) ::
          {:ok, non_neg_integer()} | {:error, :invalid_amount}
  def set(account_id, currency_id, amount, reason, opts \\ [])

  def set(account_id, currency_id, amount, reason, opts)
      when is_integer(amount) and amount >= 0 and amount <= @max_balance do
    Repo.transaction(fn ->
      current = lock_balance(account_id, currency_id)
      write(account_id, currency_id, amount, amount - current, reason, opts)
    end)
  end

  def set(_account_id, _currency_id, _amount, _reason, _opts), do: {:error, :invalid_amount}

  @doc "The latest balance changes of an account, newest first."
  @spec transactions(integer(), keyword()) :: [AccountCurrencyTransaction.t()]
  def transactions(account_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    AccountCurrencyTransaction
    |> where([t], t.account_id == ^account_id)
    |> order_by([t], desc: t.id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "What an account gained of a currency for one `reason` since `since` (the sum of those transactions' deltas)."
  @spec gained_since(integer(), integer(), String.t(), DateTime.t()) :: non_neg_integer()
  def gained_since(account_id, currency_id, reason, since) do
    since = DateTime.truncate(since, :second)

    AccountCurrencyTransaction
    |> where(
      [t],
      t.account_id == ^account_id and t.currency_id == ^currency_id and t.reason == ^reason and
        t.inserted_at >= ^since
    )
    |> select([t], type(coalesce(sum(t.delta), 0), :integer))
    |> Repo.one()
    |> Kernel.||(0)
    |> max(0)
  end

  @doc """
  In one query: what an account gained of a currency for one `reason` since `since` (as `gained_since/4`),
  and how many of those gains were made since `recent` (a rate limit's window; it may start before
  `since`). Served by the `(account_id, inserted_at)` index.
  """
  @spec gained_since_and_recent(integer(), integer(), String.t(), DateTime.t(), DateTime.t()) ::
          {non_neg_integer(), non_neg_integer()}
  def gained_since_and_recent(account_id, currency_id, reason, since, recent) do
    since = DateTime.truncate(since, :second)
    recent = DateTime.truncate(recent, :second)
    from = if DateTime.compare(recent, since) == :lt, do: recent, else: since

    {gained, count} =
      AccountCurrencyTransaction
      |> where(
        [t],
        t.account_id == ^account_id and t.currency_id == ^currency_id and t.reason == ^reason and
          t.inserted_at >= ^from
      )
      |> select([t], {
        type(coalesce(filter(sum(t.delta), t.inserted_at >= ^since), 0), :integer),
        type(filter(count(t.id), t.inserted_at >= ^recent and t.delta > 0), :integer)
      })
      |> Repo.one()

    {max(gained || 0, 0), count || 0}
  end

  # The row exists and is locked for this transaction (the lock serialises changes
  # of one balance; different currencies and accounts don't wait for each other).
  defp lock_balance(account_id, currency_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.insert_all(
      AccountCurrency,
      [%{account_id: account_id, currency_id: currency_id, amount: 0, inserted_at: now, updated_at: now}],
      on_conflict: :nothing,
      conflict_target: [:account_id, :currency_id]
    )

    AccountCurrency
    |> where([c], c.account_id == ^account_id and c.currency_id == ^currency_id)
    |> select([c], c.amount)
    |> lock("FOR UPDATE")
    |> Repo.one!()
  end

  defp write(account_id, currency_id, new_balance, delta, reason, opts) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    AccountCurrency
    |> where([c], c.account_id == ^account_id and c.currency_id == ^currency_id)
    |> Repo.update_all(set: [amount: new_balance, updated_at: now])

    Repo.insert!(%AccountCurrencyTransaction{
      account_id: account_id,
      currency_id: currency_id,
      delta: delta,
      balance: new_balance,
      reason: reason,
      actor: Keyword.get(opts, :actor),
      details: Keyword.get(opts, :details, %{})
    })

    new_balance
  end
end
