defmodule BezgelorWorld.Account.Currencies do
  @moduledoc """
  Account currencies (NexusForever `AccountCurrencyManager`): service tokens,
  Omnibits, NCoins, ... (AccountCurrencyType.tbl), shared by all of an
  account's characters.

  `grant/5` and `spend/5` change a balance atomically (`BezgelorDb.AccountCurrencies`,
  with a transaction row saying why) and return the ServerAccountCurrencyGrant
  packet for the client, whose `new_amount` is the **new balance**. A spend of
  more than the account has is refused (NexusForever throws).

  There is no cap (NexusForever has a TODO for one). Unlike NexusForever, which
  hides the promotion token (13) because granting it broke level 50 character
  creation, every currency in the table can be granted: bezgelor's character
  creation doesn't use it.

  The shop's paid items and service tokens are paid in these currencies, which
  game masters grant (master plan decision 3, `/c account currency add`).
  """

  alias BezgelorData.Store
  alias BezgelorDb.AccountCurrencies, as: Db
  alias BezgelorProtocol.Packets.World.{ServerAccountCurrencyGrant, ServerAccountCurrencySet}
  alias BezgelorWorld.Account.Conversion

  require Logger

  @service_token 9

  @doc "AccountCurrencyType.ServiceToken."
  def service_token, do: @service_token

  @doc "Every currency of AccountCurrencyType.tbl, `[%{id, name_text_id, icon_item}]`, by id."
  @spec definitions() :: [map()]
  def definitions do
    for c <- Store.list(:account_currency_types) |> Enum.sort_by(& &1.id) do
      %{id: c.id, name_text_id: Map.get(c, :localizedTextId, 0), account_item_id: Map.get(c, :accountItemId, 0)}
    end
  end

  @doc "Is this a currency of the client's table?"
  @spec valid?(integer()) :: boolean()
  def valid?(currency_id), do: Store.get_account_currency_type(currency_id) != :error

  @doc "An account's balances, `%{currency_id => amount}`."
  @spec balances(integer()) :: %{integer() => non_neg_integer()}
  def balances(account_id), do: Db.balances(account_id)

  @doc """
  Add `amount` of a currency. `opts`: `:actor` (who: "gm", "admin portal: name"),
  `:details` (a map stored with the transaction), `:signature_bonus` (the part of `amount` the
  Signature tier added, shown apart on the client's notice).
  """
  @spec grant(integer(), integer(), pos_integer(), String.t(), keyword()) ::
          {:ok, non_neg_integer(), [struct()]} | {:error, :unknown_currency | :invalid_amount | :overflow}
  def grant(account_id, currency_id, amount, reason, opts \\ []) do
    with :ok <- known(currency_id),
         {:ok, balance} <- Db.add(account_id, currency_id, amount, reason, opts) do
      changed(account_id, currency_id, amount, balance, reason)
      packet = %{grant_packet(currency_id, balance) | signature_bonus: Keyword.get(opts, :signature_bonus, 0)}
      {:ok, balance, [packet]}
    end
  end

  @doc """
  `grant/5`, but only if the account has never had this currency
  (`BezgelorDb.AccountCurrencies.add_first/5`): `{:error, :not_first}` otherwise.
  """
  @spec grant_first(integer(), integer(), pos_integer(), String.t(), keyword()) ::
          {:ok, non_neg_integer(), [struct()]}
          | {:error, :unknown_currency | :invalid_amount | :not_first}
  def grant_first(account_id, currency_id, amount, reason, opts \\ []) do
    with :ok <- known(currency_id),
         {:ok, balance} <- Db.add_first(account_id, currency_id, amount, reason, opts) do
      changed(account_id, currency_id, amount, balance, reason)
      {:ok, balance, [grant_packet(currency_id, balance)]}
    end
  end

  @doc """
  Take `amount` of a currency if the account has it. An optional `:write` callback
  runs with the debit (`BezgelorDb.AccountCurrencies.subtract/5`) before any events.
  """
  @spec spend(integer(), integer(), pos_integer(), String.t(), keyword()) ::
          {:ok, non_neg_integer(), [struct()]} | {:error, :unknown_currency | :invalid_amount | :insufficient_funds | :write_failed}
  def spend(account_id, currency_id, amount, reason, opts \\ []) do
    with :ok <- known(currency_id),
         {:ok, balance} <- Db.subtract(account_id, currency_id, amount, reason, opts) do
      changed(account_id, currency_id, -amount, balance, reason)
      {:ok, balance, [grant_packet(currency_id, balance)]}
    end
  end

  @doc "`spend/5` for several currencies at once, `%{currency_id => amount}`, all or nothing."
  @spec spend_all(integer(), %{integer() => pos_integer()}, String.t(), keyword()) ::
          {:ok, [struct()]} | {:error, :insufficient_funds | :write_failed}
  def spend_all(account_id, amounts, reason, opts \\ []) do
    with {:ok, balances} <- Db.subtract_all(account_id, amounts, reason, opts) do
      for {currency_id, balance} <- balances, do: changed(account_id, currency_id, -amounts[currency_id], balance, reason)
      {:ok, for({currency_id, balance} <- balances, do: grant_packet(currency_id, balance))}
    end
  end

  @doc "Set a balance (admin)."
  @spec set(integer(), integer(), non_neg_integer(), String.t(), keyword()) ::
          {:ok, non_neg_integer(), [struct()]} | {:error, :unknown_currency | :invalid_amount}
  def set(account_id, currency_id, amount, reason, opts \\ []) do
    old = Db.balance(account_id, currency_id)

    with :ok <- known(currency_id),
         {:ok, balance} <- Db.set(account_id, currency_id, amount, reason, opts) do
      changed(account_id, currency_id, balance - old, balance, reason)
      {:ok, balance, [grant_packet(currency_id, balance)]}
    end
  end

  @doc """
  The packets for a credit that is already committed elsewhere: a claim credits its currency in
  the same transaction that removes the pending row (`BezgelorDb.AccountItems`), so by the time
  the client is told, the balance is stored. Answers `[ServerAccountCurrencyGrant]` and emits the
  same change event `grant/5` does.
  """
  @spec credited(integer(), integer(), pos_integer(), non_neg_integer(), String.t()) :: [struct()]
  def credited(account_id, currency_id, amount, balance, reason) do
    changed(account_id, currency_id, amount, balance, reason)
    [grant_packet(currency_id, balance)]
  end

  @doc "Can the account pay this much?"
  @spec can_afford?(integer(), integer(), non_neg_integer()) :: boolean()
  def can_afford?(account_id, currency_id, amount), do: Db.balance(account_id, currency_id) >= amount

  @doc """
  ServerAccountCurrencies for the character list: every balance the account has.

  The character list's first balance snapshot is also where an account inventory row that the
  client can never show or take - a row that grants account currency and nothing else - becomes
  the currency it stands for: `BezgelorWorld.Account.Conversion` delivers those rows first, once,
  in its own database transaction, and the snapshot that follows carries the balance they made.
  That is why the currency arrives without a separate, later grant, and why a refused conversion
  leaves the snapshot at the account's true balances.

  `Balances` itself stays a read-only query; the delivery is the transactional step in front of
  it. An account with an empty inventory costs no catalog work at all.
  """
  @spec list_packet(integer()) :: ServerAccountCurrencySet.t()
  def list_packet(account_id) do
    {:ok, _summary} = Conversion.deliver(account_id)
    snapshot(account_id)
  end

  @doc """
  The ServerAccountCurrencies packet for the account's current balances, without delivering
  anything: the packet construction apart from `Conversion.deliver/1`'s transaction.
  """
  @spec snapshot(integer()) :: ServerAccountCurrencySet.t()
  def snapshot(account_id) do
    %ServerAccountCurrencySet{
      currencies:
        for({id, amount} <- Enum.sort(balances(account_id)),
            do: %ServerAccountCurrencySet.AccountCurrency{type: id, amount: amount})
    }
  end

  @doc "The grant packets that restate every non-zero balance at world entry (NexusForever `SendInitialPackets`)."
  @spec initial_packets(integer()) :: [struct()]
  def initial_packets(account_id) do
    for {id, amount} <- Enum.sort(balances(account_id)), amount > 0, do: grant_packet(id, amount)
  end

  defp grant_packet(currency_id, balance),
    do: %ServerAccountCurrencyGrant{type: currency_id, new_amount: balance}

  defp known(currency_id), do: if(valid?(currency_id), do: :ok, else: {:error, :unknown_currency})

  defp changed(account_id, currency_id, delta, balance, reason) do
    Logger.info("[AccountCurrency] currency #{currency_id} #{signed(delta)} (#{reason}), balance #{balance}",
      account_id: account_id
    )

    :telemetry.execute([:bezgelor, :account, :currency], %{delta: delta, balance: balance}, %{
      currency_id: currency_id,
      reason: reason
    })

    BezgelorWorld.EconomyEvents.account_currency(account_id, currency_id, delta, balance, reason)
  end

  defp signed(n) when n >= 0, do: "+#{n}"
  defp signed(n), do: "#{n}"
end
