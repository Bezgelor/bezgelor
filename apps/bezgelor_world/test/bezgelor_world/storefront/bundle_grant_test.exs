defmodule BezgelorWorld.Storefront.BundleGrantTest do
  @moduledoc """
  What a purchase of a bundle offer puts in the account: the offer's service-token pack credits the
  tokens the client's AccountItem row names (the row itself is never added, because the client's
  account inventory skips a row that grants a currency), an offer that lists an AccountItem with a
  count (a three-pack of flasks) adds that many rows, and a bundle with both kinds grants each
  component by its own path, the purchase history keeping every original AccountItem id.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.AccountCurrencies
  alias BezgelorDb.AccountItems, as: DbItems
  alias BezgelorDb.Storefront
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Account.{Currencies, Items}
  alias BezgelorWorld.Storefront, as: Shop
  alias BezgelorWorld.Storefront.{Catalog, Mode}

  @protobucks 11
  @service_token 9
  @fortune_coin 5
  @loyalty 8
  # PostgreSQL bigint: the most any balance may hold (`BezgelorDb.AccountCurrencies`).
  @max_balance 9_223_372_036_854_775_807

  setup do
    {account, character} = account_with_character()
    ctx = %{account_id: account.id, character_id: character.id, character: character}
    # The suite runs on the designed catalog; the live store sells retail's offers.
    Application.put_env(:bezgelor_world, :storefront_catalog, :retail)
    Catalog.reload()

    on_exit(fn ->
      Mode.put(:paid)
      Application.put_env(:bezgelor_world, :storefront_catalog, :designed)
      Catalog.reload()
    end)

    Mode.put(:paid)
    {:ok, _, _} = Currencies.grant(account.id, @protobucks, 10_000, "test")
    {:ok, account: account, character: character, ctx: ctx}
  end

  defp purchase(ctx, offer_id, overrides \\ %{}) do
    offer = Shop.offer(offer_id)
    assert offer, "offer #{offer_id} is not in the catalog"

    request =
      Map.merge(
        %{
          offer_id: offer.id,
          currency_id: @protobucks,
          price: offer.premium_price / 1,
          category_id: offer.category_id,
          quantity: 1,
          character_id: 0,
          friend_id: 0,
          gift_name: ""
        },
        overrides
      )

    {packets, _} = Shop.purchase(ctx, request)
    packets
  end

  defp buy(ctx, offer_id), do: purchase(ctx, offer_id)

  defp succeeded?(packets) do
    Enum.any?(packets, &match?(%World.ServerStorePurchaseOfferResult{success: true}, &1))
  end

  # The balance grants that arrived before the success result, in order: the purchase sends them
  # before the result, which is what the store window waits for.
  defp grants_before_result(packets) do
    {before, _after} =
      Enum.split_while(packets, &(not match?(%World.ServerStorePurchaseOfferResult{}, &1)))

    for %World.ServerAccountCurrencyGrant{type: type, new_amount: amount} <- before,
        do: {type, amount}
  end

  defp item_adds(packets) do
    for %World.ServerAccountItemAdd{item: %{account_item_id: id}} <- packets, do: id
  end

  defp currency_of(account_item_id) do
    case Store.get_account_item(account_item_id) do
      {:ok, entry} ->
        case {Map.get(entry, :accountCurrencyEnum) || 0,
              Map.get(entry, :accountCurrencyAmount) || 0} do
          {0, _} -> nil
          {currency, amount} -> {currency, amount}
        end

      :error ->
        nil
    end
  end

  defp take_all(ctx) do
    for row <- DbItems.list(ctx.account_id), do: Items.take(ctx, row.id)
  end

  for {offer_id, tokens} <- [{1748, 30}, {1749, 140}, {1750, 300}] do
    test "the service-token offer #{offer_id} credits #{tokens} tokens", %{
      ctx: ctx,
      account: account
    } do
      packets = buy(ctx, unquote(offer_id))
      assert succeeded?(packets)

      # Nothing to take: the purchase credited the tokens and left no row.
      assert DbItems.list(account.id) == []
      assert not Enum.any?(packets, &match?(%World.ServerAccountItemAdd{}, &1))

      take_all(ctx)
      assert Currencies.balances(account.id)[@service_token] == unquote(tokens)
    end
  end

  test "a three-pack of flasks adds three account items", %{ctx: ctx, account: account} do
    buy(ctx, 2158)
    assert length(DbItems.list(account.id)) == 3
  end

  test "a bundle with currency and ordinary components grants each by its own path", %{
    ctx: ctx,
    account: account
  } do
    offer = Shop.offer(2140)
    assert offer, "offer 2140 is not in the catalog"

    {component_grants, ordinary} =
      offer.items
      |> Enum.map(& &1.account_item_id)
      |> Enum.split_with(&(currency_of(&1) != nil))

    assert component_grants != [] and ordinary != [],
           "offer 2140 has no currency and ordinary components to check"

    expected =
      for id <- component_grants, {currency, amount} = currency_of(id), do: {currency, amount}

    assert MapSet.new(expected) == MapSet.new([{@fortune_coin, 9}, {@service_token, 30}])

    packets = buy(ctx, 2140)
    assert succeeded?(packets)

    # The currency components are credited before the result, each once, and never added as a row.
    grants = grants_before_result(packets)
    add_ids = Enum.sort(item_adds(packets))
    converted = Enum.sort(component_grants)

    for {currency, amount} <- expected do
      assert Enum.count(grants, &match?({^currency, _}, &1)) == 1,
             "currency #{currency} of offer 2140 was not credited exactly once: #{inspect(grants)}"

      assert Enum.count(grants, &match?({^currency, ^amount}, &1)) == 1,
             "currency #{currency} of offer 2140 was not credited #{amount} exactly once: " <>
               inspect(grants)
    end

    # The ordinary siblings are account inventory rows, in the offer's order, none of them lost.
    assert add_ids == Enum.sort(ordinary)

    # A converted component is delivered as its currency, never as a row: none of its AccountItem
    # ids (item ids, not the currency ids credited above) is added, listed or stored.
    refute Enum.any?(add_ids, &(&1 in converted)),
           "offer 2140 added a currency component as an inventory row: #{inspect(add_ids)}"

    rows = for row <- DbItems.list(account.id), do: row.account_item_id
    assert Enum.sort(rows) == Enum.sort(ordinary)

    refute Enum.any?(rows, &(&1 in converted)),
           "the account inventory holds a currency component of offer 2140: #{inspect(rows)}"

    listed =
      for %World.ServerAccountItems{items: items} <- packets,
          item <- items,
          do: item.account_item_id

    refute Enum.any?(listed, &(&1 in converted)),
           "an account inventory list holds a currency component of offer 2140: #{inspect(listed)}"

    # The history keeps every original id of the offer, currency components included.
    assert [%{account_item_ids: history}] = Storefront.purchases(account.id)
    assert history == Enum.flat_map(offer.items, fn item -> [item.account_item_id] end)
    assert Enum.sort(history) == Enum.sort(component_grants ++ ordinary)

    # Taking the ordinary rows grants them, and a Multi-Claim one (AccountItem flags bit 1) stays; the
    # currency is already on the account.
    take_all(ctx)

    kept =
      for id <- ordinary,
          {:ok, %{flags: flags}} = Store.get_account_item(id),
          rem(div(flags, 2), 2) == 1,
          do: id

    assert Enum.sort(for row <- DbItems.list(account.id), do: row.account_item_id) ==
             Enum.sort(kept)

    balances = Currencies.balances(account.id)
    assert balances[@service_token] == 30
    assert balances[@fortune_coin] == 9
  end

  test "a positive credit at the maximum balance refuses the whole purchase", %{
    ctx: ctx,
    account: account
  } do
    offer = Shop.offer(2140)
    assert offer, "offer 2140 is not in the catalog"

    # The bundle has both currency components and ordinary rows, so the refused purchase has each
    # part of a real purchase to leave untouched.
    component_ids =
      for item <- offer.items, currency_of(item.account_item_id) != nil, do: item.account_item_id

    ordinary_ids =
      for item <- offer.items, currency_of(item.account_item_id) == nil, do: item.account_item_id

    assert component_ids != [] and ordinary_ids != [],
           "offer 2140 has no currency and ordinary components to check"

    # A real positive credit failure: the purchased currency already holds the column's maximum,
    # so AccountCurrencies.add refuses the component with :overflow. Set by the public API.
    assert {:ok, @max_balance, _} =
             Currencies.set(account.id, @service_token, @max_balance, "test")

    assert {:ok, _, _} = Currencies.grant(account.id, @loyalty, 5, "test")
    # An ordinary row already in the account inventory: the purchase must not disturb it.
    assert {:ok, _} = DbItems.add(account.id, hd(ordinary_ids))

    before_balances = Currencies.balances(account.id)
    before_rows = DbItems.list(account.id)
    before_purchases = Storefront.purchases(account.id)
    before_ids = for t <- AccountCurrencies.transactions(account.id, limit: 200), do: t.id

    # The real store path, with the offer's own price and currency: no fake error is injected.
    packets = buy(ctx, 2140)

    # Refused, not an exception: one failed result and nothing else.
    assert [%World.ServerStorePurchaseOfferResult{success: false, reason: reason}] = packets
    assert reason == 4

    # Nothing of the purchase changed: no balance, no ledger row, no item, no history, and the
    # loyalty the failed transaction would also have credited.
    assert Currencies.balances(account.id) == before_balances
    assert Currencies.balances(account.id)[@service_token] == @max_balance
    assert Currencies.balances(account.id)[@loyalty] == 5
    assert DbItems.list(account.id) == before_rows
    assert Storefront.purchases(account.id) == before_purchases

    fresh =
      for t <- AccountCurrencies.transactions(account.id, limit: 200),
          t.id not in before_ids,
          do: t

    assert fresh == [], "the refused purchase left ledger rows: #{inspect(fresh)}"
  end

  test "a gifted bundle stays pending for the recipient and credits the buyer nothing", %{
    ctx: ctx,
    account: account
  } do
    other = create_account("bundlegift")
    friend = create_character!(other.id, %{name: "Bundlee#{System.unique_integer([:positive])}"})

    offer = Shop.offer(2140)
    packets = purchase(ctx, 2140, %{gift_name: friend.name})
    assert succeeded?(packets)

    # Everything the bundle grants waits in the recipient's pending items, in the offer's order.
    pending_ids = for row <- DbItems.pending(other.id), do: row.account_item_id
    assert pending_ids == Enum.map(offer.items, & &1.account_item_id)

    # The buyer keeps the ordinary rows in their own inventory (none) and gains no currency.
    assert DbItems.list(account.id) == []

    balances = Currencies.balances(account.id)
    assert Map.get(balances, @service_token, 0) == 0
    assert Map.get(balances, @fortune_coin, 0) == 0
    assert balances[@protobucks] == 10_000 - offer.premium_price

    refute Enum.any?(grants_before_result(packets), fn {currency, _} ->
             currency in [@service_token, @fortune_coin]
           end)
  end

  test "an invalid currency grant is refused before anything changes", %{account: account} do
    offer = Shop.offer(1748)
    assert offer, "offer 1748 is not in the catalog"

    for grant <- [
          %{currency_id: @service_token, amount: 0},
          %{currency_id: @service_token, amount: -30},
          %{currency_id: nil, amount: 30}
        ] do
      params = purchase_params(offer, %{currency_grants: [grant]})

      assert {:error, :invalid_amount} = Storefront.purchase(account.id, params),
             "a grant of #{inspect(grant)} was not refused"
    end

    # Nothing of the purchase survives: no debit, no credit, no row, no purchase history.
    balances = Currencies.balances(account.id)
    assert balances[@protobucks] == 10_000
    assert Map.get(balances, @service_token, 0) == 0
    assert DbItems.list(account.id) == []
    assert Storefront.purchases(account.id) == []
  end

  test "a failure after the credit rolls the credit back with the price", %{account: account} do
    offer = Shop.offer(1748)
    assert offer, "offer 1748 is not in the catalog"

    params =
      purchase_params(offer, %{
        # AccountItem ids are integers; this one is not, so the inventory insert fails after the
        # price was charged and the tokens credited.
        account_item_ids: ["not an id"],
        currency_grants: [%{currency_id: @service_token, amount: 30}]
      })

    assert {:error, {:account_item, _changeset}} = Storefront.purchase(account.id, params)

    balances = Currencies.balances(account.id)
    assert balances[@protobucks] == 10_000
    assert Map.get(balances, @service_token, 0) == 0
    assert DbItems.list(account.id) == []
    assert Storefront.purchases(account.id) == []
  end

  # The price the client sends is the one it showed the player: the total for the quantity buys the
  # quantity, the price of one buys one.
  for {sent_for, bought} <- [{1, 1}, {7, 7}] do
    test "quantity 7 at the price of #{sent_for} buys #{bought}", %{ctx: ctx, account: account} do
      offer = Shop.offer(1748)
      sent = offer.premium_price * unquote(sent_for)

      assert succeeded?(purchase(ctx, 1748, %{quantity: 7, price: sent / 1}))

      balances = Currencies.balances(account.id)
      assert balances[@protobucks] == 10_000 - offer.premium_price * unquote(bought)
      assert balances[@service_token] == 30 * unquote(bought)

      assert [purchase] = Storefront.purchases(account.id)
      assert purchase.quantity == unquote(bought)
      assert purchase.price == offer.premium_price * unquote(bought)
      assert purchase.account_item_ids == List.duplicate(249, unquote(bought))
    end
  end

  test "the free store hands out items, not account currencies", %{ctx: ctx, account: account} do
    other = create_account("freegift")
    friend = create_character!(other.id, %{name: "Freegift#{System.unique_integer([:positive])}"})
    Mode.put(:free)

    before = %{
      balances: Currencies.balances(account.id),
      ledger: AccountCurrencies.transactions(account.id, limit: 200)
    }

    # A token pack, a bundle with currencies in it, and the same two as gifts.
    for offer_id <- [1748, 2140], gift <- ["", friend.name] do
      packets = purchase(ctx, offer_id, %{price: 0.0, gift_name: gift})

      assert [%World.ServerStorePurchaseOfferResult{success: false, reason: 4}] = packets,
             "offer #{offer_id} (gift #{inspect(gift)}) was not refused: #{inspect(packets)}"
    end

    assert Currencies.balances(account.id) == before.balances
    assert AccountCurrencies.transactions(account.id, limit: 200) == before.ledger
    assert DbItems.list(account.id) == []
    assert DbItems.pending(other.id) == []
    assert Storefront.purchases(account.id) == []

    # An offer of items is handed out as before.
    assert succeeded?(purchase(ctx, 2158, %{price: 0.0}))
    assert Enum.map(DbItems.list(account.id), & &1.account_item_id) == [206, 206, 206]
    assert Currencies.balances(account.id)[@protobucks] == 10_000
  end

  # The rule reads the AccountItem table alone. Every currency row of the client's table is a
  # currency and nothing else, without a prerequisite; one that was not would be left alone.
  test "every currency row of the AccountItem table is pure currency" do
    table = :ets.tab2list(:bezgelor_data_account_items)

    currency_rows =
      for {id, entry} <- table, (Map.get(entry, :accountCurrencyEnum) || 0) != 0, do: {id, entry}

    assert length(currency_rows) == 41

    components =
      Shop.currency_components(for {id, _entry} <- table, do: %{account_item_id: id})

    assert components ==
             Map.new(currency_rows, fn {id, entry} ->
               {id,
                %{currency_id: entry.accountCurrencyEnum, amount: entry.accountCurrencyAmount}}
             end)
  end

  defp purchase_params(offer, overrides) do
    Map.merge(
      %{
        offer_id: offer.id,
        offer_name: offer.name,
        category_id: offer.category_id,
        quantity: 1,
        currency_id: @protobucks,
        price: offer.premium_price,
        list_price: offer.premium_price,
        mode: :paid,
        account_item_ids: [],
        history_account_item_ids: [249],
        character_id: nil,
        bound_character_id: nil,
        loyalty_points: 0,
        actor: "test"
      },
      overrides
    )
  end
end
