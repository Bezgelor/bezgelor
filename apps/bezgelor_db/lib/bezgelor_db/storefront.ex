defmodule BezgelorDb.Storefront do
  @moduledoc """
  The storefront's tables: the offers staff changed (`store_offer_settings`) and
  the purchases (`store_purchases`).

  `purchase/2` is the one atomic step: in a single Postgres transaction it checks
  that the receiving account has room for what is bought
  (`BezgelorDb.AccountLimits`), takes the price from the account's currency (the balance row is locked, so two
  purchases never spend the same coins and a spend can't go below zero), adds the
  bought account items to the buyer's account inventory (or the recipient's
  pending list for a gift), credits the account currencies the bought account
  items themselves grant, adds the Cosmic Reward points and writes the purchase
  row. Any failure rolls all of it back.

  Which account item grants which amount of which currency is the world data's
  business (`BezgelorWorld.Storefront`); this module is given the result as
  `:currency_grants` and stores it as balances. It reads no world or data module.
  """

  import Ecto.Query

  alias BezgelorDb.{AccountCurrencies, AccountItems, AccountLimits, Repo}
  alias BezgelorDb.Schema.{StoreOfferSetting, StorePurchase}

  # AccountCurrencyType.Loyalty: the Cosmic Reward Points
  @loyalty_currency 8

  # The ledger reason of a currency that a bought account item grants (the "30 Service Tokens"
  # row of a pack): apart from the price debit (`store_purchase`) and the Cosmic Reward Points.
  @item_currency_reason "store_purchase_item"

  # -- offer settings ------------------------------------------------------------------

  @doc "Every offer setting, `%{offer_id => %StoreOfferSetting{}}`."
  @spec settings() :: %{integer() => StoreOfferSetting.t()}
  def settings, do: StoreOfferSetting |> Repo.all() |> Map.new(&{&1.offer_id, &1})

  @doc "One offer's setting, or nil."
  @spec setting(integer()) :: StoreOfferSetting.t() | nil
  def setting(offer_id), do: Repo.get(StoreOfferSetting, offer_id)

  @doc "Change an offer's setting (`attrs`: active, premium_price, alternative_price, display_flags, note)."
  @spec put_setting(integer(), map(), String.t() | nil) ::
          {:ok, StoreOfferSetting.t()} | {:error, Ecto.Changeset.t()}
  def put_setting(offer_id, attrs, actor \\ nil) do
    row = Repo.get(StoreOfferSetting, offer_id) || %StoreOfferSetting{offer_id: offer_id}

    row
    |> StoreOfferSetting.changeset(Map.merge(attrs, %{offer_id: offer_id, updated_by: actor}))
    |> Repo.insert_or_update()
  end

  @doc "Forget an offer's setting (it goes back to the catalog's defaults)."
  @spec reset_setting(integer()) :: :ok
  def reset_setting(offer_id) do
    Repo.delete_all(from(s in StoreOfferSetting, where: s.offer_id == ^offer_id))
    :ok
  end

  # -- purchases -----------------------------------------------------------------------

  @doc """
  Buy an offer, atomically.

  `p` carries: `:offer_id`, `:offer_name`, `:category_id`, `:quantity`,
  `:currency_id`, `:price` (what is charged: 0 in free mode), `:list_price`, `:mode`,
  `:account_item_ids` (the account items one unit grants, repeated `quantity` times),
  `:history_account_item_ids` (the complete original ids of what the offer grants, for the
  purchase row; defaults to the delivered ones), `:currency_grants`
  (`[%{currency_id, amount}]`: the account currency the bought account items grant, one entry
  per currency; no inventory row is made for those items), `:character_id`,
  `:bound_character_id`, `:gift_to_account_id` / `:gift_to_character` (a gift goes to that
  account's pending items), `:loyalty_points`, `:actor`, `:limits` (the entitlements with a
  maximum that the whole purchase gives, `t:BezgelorDb.AccountLimits.limit/0`; none by default).

  Returns
  `{:ok, %{purchase, balance, items, pending, loyalty_balance, currency_grants, final_balances}}`,
  where `balance` is the buyer's balance of the price currency right after the charge,
  `currency_grants` the credited currencies with the buyer's final balance of each, and
  `final_balances` the balance of every currency the purchase touched (price, granted and
  loyalty) once the whole purchase is done. Or
  `{:error, :limit_reached | :insufficient_funds | :invalid_amount | term}`; `:limit_reached`
  when the receiving account has no room for the purchase, before anything is charged.
  """
  @spec purchase(integer(), map()) :: {:ok, map()} | {:error, term()}
  def purchase(account_id, p) do
    Repo.transaction(fn ->
      check_room(account_id, p)
      grants = currency_grants(p)
      balance = charge(account_id, p)
      credit(account_id, p, grants)

      {items, pending} = deliver(account_id, p)
      loyalty_balance = loyalty(account_id, p)

      purchase =
        Repo.insert!(%StorePurchase{
          account_id: account_id,
          character_id: p[:character_id],
          offer_id: p.offer_id,
          offer_name: p.offer_name,
          category_id: p[:category_id],
          quantity: p.quantity,
          currency_id: p.currency_id,
          price: p.price,
          list_price: p.list_price,
          mode: to_string(p.mode),
          account_item_ids: p[:history_account_item_ids] || expanded_ids(p),
          gift_to_account_id: p[:gift_to_account_id],
          gift_to_character: p[:gift_to_character],
          bound_character_id: p[:bound_character_id],
          loyalty_points: p[:loyalty_points] || 0
        })

      final = final_balances(account_id, p, grants)

      %{
        purchase: purchase,
        balance: balance,
        items: items,
        pending: pending,
        loyalty_balance: loyalty_balance,
        currency_grants:
          for g <- grants do
            %{
              currency_id: g.currency_id,
              amount: g.amount,
              balance: Map.fetch!(final, g.currency_id)
            }
          end,
        final_balances: final
      }
    end)
  end

  # First of all: nothing is charged for what nobody could take.
  defp check_room(account_id, p) do
    receiver = p[:gift_to_account_id] || account_id

    unless AccountLimits.room?(receiver, p[:limits] || [], p[:bound_character_id]),
      do: Repo.rollback(:limit_reached)
  end

  # The account currency the bought items grant, in the buyer's favour: one entry per currency
  # (amounts of one currency add up), sorted, each a positive amount of a known id.
  defp currency_grants(p) do
    grants = Map.get(p, :currency_grants, [])

    unless is_list(grants), do: Repo.rollback(:invalid_amount)

    grants
    |> Enum.reduce(%{}, fn grant, acc ->
      currency_id = grant[:currency_id]
      amount = grant[:amount]

      unless is_integer(currency_id) and currency_id > 0 and is_integer(amount) and amount > 0 do
        Repo.rollback(:invalid_amount)
      end

      Map.update(acc, currency_id, amount, &(&1 + amount))
    end)
    |> Enum.sort()
    |> Enum.map(fn {currency_id, amount} -> %{currency_id: currency_id, amount: amount} end)
  end

  defp credit(account_id, p, grants) do
    for grant <- grants do
      case AccountCurrencies.add(
             account_id,
             grant.currency_id,
             grant.amount,
             @item_currency_reason,
             actor: p[:actor],
             details: %{offer_id: p.offer_id, quantity: p.quantity}
           ) do
        {:ok, _balance} -> :ok
        {:error, reason} -> Repo.rollback(reason)
      end
    end

    :ok
  end

  defp final_balances(account_id, p, grants) do
    [p.currency_id, @loyalty_currency | Enum.map(grants, & &1.currency_id)]
    |> Enum.uniq()
    |> Map.new(&{&1, AccountCurrencies.balance(account_id, &1)})
  end

  defp expanded_ids(p), do: for(_ <- 1..p.quantity//1, id <- p.account_item_ids, do: id)

  defp charge(account_id, %{price: 0, currency_id: currency}),
    do: AccountCurrencies.balance(account_id, currency)

  defp charge(account_id, p) do
    case AccountCurrencies.subtract(account_id, p.currency_id, p.price, "store_purchase",
           actor: p[:actor],
           details: %{offer_id: p.offer_id, quantity: p.quantity}
         ) do
      {:ok, balance} -> balance
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  # {inventory rows for the buyer, pending rows for a gift recipient}
  defp deliver(account_id, p) do
    ids = expanded_ids(p)

    case p[:gift_to_account_id] do
      nil ->
        rows =
          for id <- ids do
            case AccountItems.add(account_id, id, character_id: p[:bound_character_id]) do
              {:ok, row} -> row
              {:error, changeset} -> Repo.rollback({:account_item, changeset})
            end
          end

        {rows, []}

      recipient ->
        group = rem(System.unique_integer([:positive, :monotonic]), 2_000_000_000)

        rows =
          for id <- ids do
            case AccountItems.add_pending(recipient, id, group_id: group, giftable: false) do
              {:ok, row} -> row
              {:error, changeset} -> Repo.rollback({:pending_item, changeset})
            end
          end

        {[], rows}
    end
  end

  defp loyalty(_account_id, %{loyalty_points: n}) when n in [nil, 0], do: nil
  defp loyalty(_account_id, p) when not is_map_key(p, :loyalty_points), do: nil

  defp loyalty(account_id, p) do
    case AccountCurrencies.add(account_id, @loyalty_currency, p.loyalty_points, "store_purchase",
           actor: p[:actor],
           details: %{offer_id: p.offer_id}
         ) do
      {:ok, balance} -> balance
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  @doc "An account's purchases, newest first."
  @spec purchases(integer(), keyword()) :: [StorePurchase.t()]
  def purchases(account_id, opts \\ []) do
    StorePurchase
    |> where([p], p.account_id == ^account_id)
    |> order_by([p], desc: p.id)
    |> limit(^Keyword.get(opts, :limit, 100))
    |> Repo.all()
  end

  @doc """
  The purchase log for the admin page, newest first. Options: `:limit`, `:offset`,
  `:account_id`, `:offer_id`, `:mode`.
  """
  @spec list_purchases(keyword()) :: [StorePurchase.t()]
  def list_purchases(opts \\ []) do
    StorePurchase
    |> maybe(:account_id, opts)
    |> maybe(:offer_id, opts)
    |> maybe(:mode, opts)
    |> order_by([p], desc: p.id)
    |> limit(^Keyword.get(opts, :limit, 50))
    |> offset(^Keyword.get(opts, :offset, 0))
    |> preload(:account)
    |> Repo.all()
  end

  defp maybe(query, :mode, opts) do
    case Keyword.get(opts, :mode) do
      nil -> query
      mode -> where(query, [p], p.mode == ^to_string(mode))
    end
  end

  defp maybe(query, key, opts) do
    case Keyword.get(opts, key) do
      nil -> query
      value -> where(query, [p], field(p, ^key) == ^value)
    end
  end

  @doc "Totals for the economy view: `[%{currency_id, mode, purchases, spent}]`."
  @spec totals() :: [map()]
  def totals do
    StorePurchase
    |> group_by([p], [p.currency_id, p.mode])
    |> select([p], %{
      currency_id: p.currency_id,
      mode: p.mode,
      purchases: count(p.id),
      spent: sum(p.price)
    })
    |> Repo.all()
  end

  @doc "How many of an offer were sold."
  @spec sold(integer()) :: non_neg_integer()
  def sold(offer_id) do
    Repo.one(
      from(p in StorePurchase,
        where: p.offer_id == ^offer_id,
        select: coalesce(sum(p.quantity), 0)
      )
    ) || 0
  end
end
