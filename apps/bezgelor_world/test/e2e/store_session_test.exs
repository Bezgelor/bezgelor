defmodule BezgelorWorld.E2E.StoreSessionTest do
  @moduledoc """
  The storefront, the reward tracks and the daily login over the wire with the headless
  client; every packet the server sends is checked by the real client's parser.

  In `:paid` mode a player with nothing to spend is refused; after a game master grant
  (`!currency account add protobucks 100`) the purchase goes through, the account item
  arrives, a character takes it, Cosmic Reward Points are earned, the purchase history lists
  it; the daily login and a reward track claim work from the client's own messages.

  A purchase of one of the service-token packs (offers 1748, 1749 and 1750) credits the tokens
  itself: the AccountItem rows those offers grant carry account currency 9, and
  `AccountItemLib.GetAccountItems` skips every row with a nonzero `accountCurrencyEnum`, so the
  client never shows such a row for the player to take.

  The same holds for a Character Rename Token (offer 1615, one AccountItem row 31): the row grants
  one NameChange (account currency 3) and the client has no rename message, so a token bought or
  claimed at the character list, before the world, has to credit the currency itself, once, and
  leave no row to take.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store

  alias BezgelorDb.{
    AccountCurrencies,
    AccountItems,
    Accounts,
    Characters,
    DailyLogins,
    Realms,
    Storefront
  }

  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorProtocol.Packets.World.ServerAccountItems
  alias BezgelorWorld.Storefront, as: Shop
  alias BezgelorWorld.Storefront.{Catalog, Mode}
  alias BezgelorWorld.TestClient

  @moduletag timeout: 300_000

  @position {4150.8, -724.1, -5382.8}
  @protobucks 11

  # AccountCurrencyType ids: what the service-token packs are priced in, and what they grant.
  @omnibits 6
  @service_token 9
  # The AccountItem rows of offers 1748 (30 tokens), 1749 (140) and 1750 (300).
  @service_token_rows [249, 250, 251]
  # A token balance before the purchase, so the credit is an addition and not a first grant.
  @starting_tokens 7

  # AccountCurrencyType.NameChange and the Character Rename Token that grants it: offer 1615 is one
  # AccountItem row 31, and the client holds a name change as currency 3.
  @name_change 3
  @rename_offer 1615
  @rename_row 31

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_store_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_store_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_store_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    Mode.put(:paid)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      Mode.put(:paid)
    end)

    email = "e2estore#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Robot#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 10,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  defp log_in(ctx) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    client
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  defp bits(w, value, count), do: PacketWriter.write_bits(w, value, count)

  defp fields(payload, widths) do
    reader = BezgelorProtocol.PacketReader.new(payload)

    {values, _} =
      Enum.map_reduce(widths, reader, fn width, r ->
        {:ok, v, r} = BezgelorProtocol.PacketReader.read_bits(r, width)
        {v, r}
      end)

    values
  end

  # ClientStorefrontPurchaseAccount: the purchase body, a u32, an Identity and the gift name.
  defp purchase_account(offer, currency, price, opts \\ []) do
    PacketWriter.new()
    |> bits(offer.id, 32)
    |> bits(currency, 5)
    |> PacketWriter.write_float32(price / 1)
    |> bits(offer.category_id, 14)
    |> bits(Keyword.get(opts, :quantity, 1), 32)
    |> bits(1, 14)
    |> bits(0, 64)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(1, 14)
    |> bits(0, 64)
    |> PacketWriter.write_wide_string(Keyword.get(opts, :gift, ""))
    |> PacketWriter.to_binary()
  end

  defp cheap_dye do
    Catalog.offers() |> Enum.filter(&(&1.kind == :dye)) |> Enum.min_by(&{&1.premium_price, &1.id})
  end

  test "the catalog is sent at the character list, the offers in packets the client accepts",
       ctx do
    # The client drops a message over 131,070 bytes (the default limit of a message without an entry
    # in its size table; ServerStoreOffers has none) and the catalog is 560 KB, so it comes in
    # packets of at most 20 groups. The oracle checks every one of them.
    client = log_in(ctx)
    client = TestClient.send_packet(client, :client_storefront_request_catalog, <<0::16>>)
    {client, categories} = TestClient.expect(client, :server_store_categories)
    {client, _} = TestClient.expect(client, :server_store_finalise)
    {client, inbox} = TestClient.collect(client, 0)
    offers = for {:server_store_offers, payload} <- inbox, do: payload

    assert byte_size(categories) > 100
    assert length(offers) > 50
    assert Enum.all?(offers, &(byte_size(&1) <= 60_000))
    assert offers |> Enum.map(&byte_size/1) |> Enum.sum() > 50_000
    TestClient.close(client)
  end

  test "world entry sends the reward tracks and the daily login update", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, packets} = TestClient.collect(client, 500)
    ops = Enum.map(packets, &elem(&1, 0))

    assert :server_reward_tracks_reload in ops
    assert :server_daily_login_update in ops

    {_, update} = List.keyfind(packets, :server_daily_login_update, 0)
    # total days 1, streak 1, 0 days claimed (first u32s): the client counts day 1 as waiting
    assert fields(update, [32, 32, 32]) == [1, 1, 0]
    assert DailyLogins.get(ctx.account.id).total_days == 1
    TestClient.close(client)
  end

  test "paid mode: refused without a grant, bought after one, taken, in the history", ctx do
    offer = cheap_dye()
    price = offer.premium_price

    client =
      ctx
      |> log_in()
      |> TestClient.skip_oracle([:server_store_offers])
      |> enter_world(ctx.character)

    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # No coins: refused, nothing changes.
    client =
      TestClient.send_packet(
        client,
        :client_storefront_purchase_account,
        purchase_account(offer, @protobucks, price)
      )

    {client, refused} = TestClient.expect(client, :server_store_purchase_offer_result)
    assert fields(refused, [1, 5]) == [0, 3]
    assert AccountItems.list(ctx.account.id) == []

    # A game master grants the premium currency (audited); the client gets the new balance.
    client = chat(client, "!currency account add protobucks 100")
    {client, grant} = TestClient.expect(client, :server_account_currency_grant)
    assert fields(grant, [5, 64]) == [@protobucks, 100]
    assert [%{action: "gm.currency_add", details: %{"amount" => 100}}] = gm_audit(ctx.account.id)

    client = TestClient.clear(client)

    client =
      TestClient.send_packet(
        client,
        :client_storefront_purchase_account,
        purchase_account(offer, @protobucks, price)
      )

    {client, bought} = TestClient.expect(client, :server_store_purchase_offer_result)
    assert fields(bought, [1, 5]) == [1, 0]
    {client, _} = TestClient.expect(client, :server_account_item_add)
    {client, new_balance} = TestClient.expect(client, :server_account_currency_grant)
    assert fields(new_balance, [5, 64]) == [@protobucks, 100 - price]

    assert AccountCurrencies.balance(ctx.account.id, @protobucks) == 100 - price
    assert [%{account_item_id: item_id, id: row_id}] = AccountItems.list(ctx.account.id)
    assert item_id == offer.account_item_id

    assert [%{price: ^price, mode: "paid", offer_id: offer_id}] =
             Storefront.purchases(ctx.account.id)

    assert offer_id == offer.id

    # The character takes it into its bags.
    client = TestClient.send_packet(client, :client_account_item_take, <<row_id::little-64>>)
    {client, _} = TestClient.expect(client, :server_account_item_remove)
    {client, result} = TestClient.expect(client, :server_account_operation_result)
    assert fields(result, [32, 32]) == [3, 0]
    assert AccountItems.list(ctx.account.id) == []

    # The purchase history window.
    client = TestClient.send_packet(client, :client_storefront_request_history, <<>>)
    {client, history} = TestClient.expect(client, :server_store_purchase_history)
    assert fields(history, [32]) == [1]
    TestClient.close(client)
  end

  test "free mode: prices are 0 and the purchase is granted", ctx do
    Mode.put(:free)
    offer = cheap_dye()

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    client =
      TestClient.send_packet(
        client,
        :client_storefront_purchase_account,
        purchase_account(offer, @protobucks, 0)
      )

    {client, bought} = TestClient.expect(client, :server_store_purchase_offer_result)
    assert fields(bought, [1, 5]) == [1, 0]
    {client, grant} = TestClient.expect(client, :server_account_currency_grant)
    assert fields(grant, [5, 64]) == [@protobucks, 0]
    assert [%{price: 0, mode: "free"}] = Storefront.purchases(ctx.account.id)
    assert length(AccountItems.list(ctx.account.id)) == 1
    TestClient.close(client)
  end

  test "the daily login reward is claimed from the client's message", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    client = TestClient.send_packet(client, :client_daily_login_rewards_request, <<>>)
    # day 1's reward (AccountItem 180, Item2 83615) goes into the claiming character's bags
    {client, _} = TestClient.expect(client, :server_item_add)
    {client, update} = TestClient.expect(client, :server_daily_login_update)
    # login days 1, streak 1, 1 day claimed: nothing left for the client to count as waiting
    assert fields(update, [32, 32, 32]) == [1, 1, 1]
    {client, result} = TestClient.expect(client, :server_account_operation_result)
    assert fields(result, [32, 32]) == [16, 0]

    assert AccountItems.list(ctx.account.id) == []

    assert Enum.any?(
             BezgelorDb.Inventory.get_items(ctx.character.id, :bag),
             &(&1.item_id == 83_615)
           )

    TestClient.close(client)
  end

  @tag :capture_log
  test "a daily login reward the database can't store: the player stays and claims it again", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)

    BezgelorDb.Repo.query!("""
    CREATE OR REPLACE FUNCTION test_refuse_write() RETURNS trigger AS $$
    BEGIN RAISE EXCEPTION 'refused by the test'; END $$ LANGUAGE plpgsql
    """)

    BezgelorDb.Repo.query!("""
    CREATE TRIGGER test_refuse_write BEFORE INSERT ON inventory_items
    FOR EACH ROW WHEN (NEW.character_id = #{ctx.character.id}) EXECUTE FUNCTION test_refuse_write()
    """)

    # login days 1, streak 1, none claimed; then GenericFail
    {client, update, result} = claim_daily_login(client)
    assert {fields(update, [32, 32, 32]), fields(result, [32, 32])} == {[1, 1, 0], [16, 1]}

    BezgelorDb.Repo.query!("DROP TRIGGER test_refuse_write ON inventory_items")
    {client, update, result} = claim_daily_login(client)
    assert {fields(update, [32, 32, 32]), fields(result, [32, 32])} == {[1, 1, 1], [16, 0]}

    bags = BezgelorDb.Inventory.get_items(ctx.character.id, :bag)
    assert Enum.count(bags, &(&1.item_id == 83_615)) == 1
    TestClient.close(client)
  end

  defp claim_daily_login(client) do
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_daily_login_rewards_request, <<>>)
    {client, update} = TestClient.expect(client, :server_daily_login_update)
    {client, result} = TestClient.expect(client, :server_account_operation_result)
    {client, update, result}
  end

  test "a reward track claim: Cosmic Reward Points from a grant unlock the first reward", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    client = chat(client, "!account currency add loyalty 800")
    {client, _} = TestClient.expect(client, :server_account_currency_grant)

    claim = PacketWriter.new() |> bits(276, 14) |> bits(0, 32) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_reward_track_claim_reward_point, claim)
    {client, update} = TestClient.expect(client, :server_reward_track_update)
    # track 9, 800 points, reward point 0 claimed
    assert fields(update, [14, 32, 32]) == [9, 800, 1]
    {client, _} = TestClient.expect(client, :server_account_item_add)
    assert Enum.any?(AccountItems.list(ctx.account.id), &(&1.account_item_id == 103))

    # choose a challenge track, ask for rotations
    client = TestClient.send_packet(client, :client_reward_track_choose_track, <<17::little-16>>)
    {client, chosen} = TestClient.expect(client, :server_reward_track_update)
    assert fields(chosen, [14]) == [17]
    client = TestClient.send_packet(client, :client_reward_rotations_request_update, <<0::32>>)
    {client, _} = TestClient.expect(client, :server_reward_rotations)
    {client, _} = TestClient.expect(client, :server_reward_rotation_locked_list)
    TestClient.close(client)
  end

  test "2-Step Verification reward (#119): entitlement 9, title 294 and the buff at world entry",
       ctx do
    {:ok, _} = BezgelorDb.TwoFactor.enable(ctx.account, :crypto.strong_rand_bytes(20), ["hash"])

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, packets} = TestClient.collect(client, 800)
    ops = Enum.map(packets, &elem(&1, 0))
    assert :server_titles in ops

    assert BezgelorDb.Entitlements.list_character(ctx.character.id)[9] == 1

    assert %{revoked: false} =
             Enum.find(BezgelorDb.Titles.list(ctx.character.id), &(&1.title_id == 294))

    # the zone put the entitlement's buff (spell 70391) on the player
    guid = BezgelorCore.EntityId.player(ctx.character.id)
    state = BezgelorWorld.Zone.Instance.spell_state({426, 1}, guid)
    assert Enum.any?(state.auras, &(&1.spell4_id == 70_391))
    TestClient.close(client)
  end

  test "an account without 2-Step Verification gets no reward", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 300)

    assert BezgelorDb.Entitlements.list_character(ctx.character.id)[9] in [nil, 0]
    assert Enum.all?(BezgelorDb.Titles.list(ctx.character.id), &(&1.title_id != 294))
    TestClient.close(client)
  end

  # -- the service-token packs, bought in the store ------------------------------------

  # The three packs retail sold, with the AccountItem row each grants and the tokens that row is
  # worth (the client's AccountItem.tbl: account currency 9 x 30, x 140, x 300).
  for {offer_id, row_id, tokens} <- [{1748, 249, 30}, {1749, 250, 140}, {1750, 251, 300}] do
    test "the service-token offer #{offer_id} credits its #{tokens} tokens from the purchase itself",
         ctx do
      buy_service_tokens(ctx, unquote(offer_id), unquote(row_id), unquote(tokens))
    end
  end

  # A purchase of a service-token pack over the real store socket, paid in Omnibits at the catalog's
  # own price. The tokens are on the account when the purchase result arrives, the pack's row is not
  # left in the account inventory, and the trail shows the token credit apart from the price debit.
  defp buy_service_tokens(ctx, offer_id, row_id, tokens) do
    use_retail_catalog()

    offer = Shop.offer(offer_id)
    assert offer, "offer #{offer_id} is not in the catalog"
    assert offer.items == [%{account_item_id: row_id, amount: 1}]

    # What the row grants is an account currency, so the client's account inventory never shows it.
    assert {:ok, entry} = Store.get_account_item(row_id)
    assert entry.accountCurrencyEnum == @service_token
    assert entry.accountCurrencyAmount == tokens

    price = offer.alternative_price
    assert is_integer(price) and price > 0, "offer #{offer_id} is not priced in Omnibits"
    starting_omnibits = price + 500

    client =
      ctx
      |> log_in()
      |> TestClient.skip_oracle([:server_store_offers])
      |> enter_world(ctx.character)

    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # Funds, and a token balance to add to, by the audited grant the server offers.
    client = chat(client, "!currency account add omnibits #{starting_omnibits}")
    {client, funded} = TestClient.expect(client, :server_account_currency_grant)
    assert fields(funded, [5, 64]) == [@omnibits, starting_omnibits]

    client = chat(client, "!currency account add servicetoken #{@starting_tokens}")
    {client, tokens_grant} = TestClient.expect(client, :server_account_currency_grant)
    assert fields(tokens_grant, [5, 64]) == [@service_token, @starting_tokens]

    assert AccountCurrencies.balance(ctx.account.id, @omnibits) == starting_omnibits
    assert AccountCurrencies.balance(ctx.account.id, @service_token) == @starting_tokens
    assert AccountItems.list(ctx.account.id) == []

    # Every ledger row the fixture put there before the purchase, so only what the purchase did
    # is counted below.
    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id

    # Record arrivals from here, so the result's place among them is known: `expect/2` joins the
    # packets before and after the result in the inbox, while the arrivals keep the true order.
    client = TestClient.clear(client) |> TestClient.timestamps()

    # The client's own purchase frame, for the price the catalog names in Omnibits.
    client =
      TestClient.send_packet(
        client,
        :client_storefront_purchase_account,
        purchase_account(offer, @omnibits, price)
      )

    {client, result} = TestClient.expect(client, :server_store_purchase_offer_result)

    # The durable state and the ledger directly at the result, before another read: the credit is
    # committed with the purchase, not sent later.
    durable = %{
      omnibits: AccountCurrencies.balance(ctx.account.id, @omnibits),
      tokens: AccountCurrencies.balance(ctx.account.id, @service_token)
    }

    ledger_at_result = new_transactions(ctx.account.id, before_ids)

    {client, arrivals} = TestClient.take_arrivals(client)

    # Everything that arrived before the result, in arrival order, then the inbox left behind it:
    # the result's place comes from the arrivals, so packets in one TCP chunk keep their order
    # (identical timestamps included), and the inbox prefix must be the arrivals' own prefix.
    {before_result, rest} = packets_before_result(client, arrivals)
    client = %{client | inbox: rest}
    packets = before_result ++ [{:server_store_purchase_offer_result, result}]

    # The purchase succeeded before anything about the tokens is checked.
    assert fields(result, [1, 5]) == [1, 0],
           "the purchase of offer #{offer_id} did not succeed (packets before the result: " <>
             "#{inspect(Enum.map(before_result, &elem(&1, 0)))})"

    # The exact final grants before the result: the price paid, and the tokens credited once.
    grants =
      for {:server_account_currency_grant, payload} <- before_result,
          do: fields(payload, [5, 64])

    assert [@omnibits, starting_omnibits - price] in grants,
           "offer #{offer_id} did not charge #{price} Omnibits (grants: #{inspect(grants)})"

    assert AccountCurrencies.balance(ctx.account.id, @omnibits) == starting_omnibits - price

    assert [@service_token, @starting_tokens + tokens] in grants,
           "the purchase of offer #{offer_id} left its #{tokens} Service Tokens uncredited " <>
             "(grants: #{inspect(grants)})"

    token_grant = [@service_token, @starting_tokens + tokens]
    token_grants = Enum.count(grants, &(&1 == token_grant))

    assert token_grants == 1,
           "offer #{offer_id} credited its #{tokens} Service Tokens #{token_grants} times before " <>
             "the result (grants: #{inspect(grants)})"

    # Every grant of the purchased currency before the success, filtered by its type alone, is
    # exactly the one final balance: a stale or duplicated balance fails here.
    assert grants_of(before_result, @service_token) == [@starting_tokens + tokens],
           "the purchase of offer #{offer_id} did not credit its #{tokens} Service Tokens as " <>
             "exactly one final balance before the result " <>
             "(grants: #{inspect(grants_of(before_result, @service_token))})"

    assert durable == %{omnibits: starting_omnibits - price, tokens: @starting_tokens + tokens},
           "the durable balances at the purchase result are not the committed ones " <>
             "(at the result: #{inspect(durable)})"

    # The ledger directly at the result: exactly one positive credit of the tokens since the
    # fixture's funding, with its amount, new balance and the purchase's own reason.
    credits_at_result =
      for t <- ledger_at_result, t.currency_id == @service_token and t.delta > 0, do: t

    assert [credit] = credits_at_result,
           "the purchase did not make exactly one token credit by the result " <>
             "(its ledger rows: " <>
             "#{inspect(for(t <- ledger_at_result, do: {t.currency_id, t.delta, t.reason}))})"

    assert credit.delta == tokens
    assert credit.balance == @starting_tokens + tokens
    assert credit.reason == "store_purchase_item"

    debits_at_result =
      for t <- ledger_at_result, t.currency_id == @omnibits and t.delta == -price, do: t

    assert [debit] = debits_at_result
    assert debit.reason == "store_purchase"

    assert [
             %{
               offer_id: ^offer_id,
               currency_id: @omnibits,
               price: ^price,
               quantity: 1,
               mode: "paid",
               account_item_ids: [^row_id]
             }
           ] =
             Storefront.purchases(ctx.account.id),
           "the purchase was not recorded with the pack's AccountItem row"

    # No service-token row survives: not in the account inventory list the client is sent, not in
    # the database. The purchase sends no add for a row that became currency.
    for {:server_account_items, payload} <- packets do
      assert Enum.all?(account_items(payload), fn {_id, account_item_id} ->
               account_item_id not in @service_token_rows
             end),
             "the account inventory list still holds a service-token pack row (offer #{offer_id})"
    end

    assert Enum.count(packets, &token_row_add?(&1, row_id)) == 0,
           "the server sent an account item add for the pack's row #{row_id} (offer #{offer_id})"

    left =
      for row <- AccountItems.list(ctx.account.id),
          row.account_item_id in @service_token_rows,
          do: row

    assert left == [],
           "a service-token pack row is still in the account inventory: #{inspect(left)}"

    # A later packet the server answers is the barrier: everything the purchase sent, a suffix
    # that shared the result's read included, has arrived, and no grant of the tokens follows.
    client = barrier(client)

    # The whole sequence: what arrived before the result, the result, what shared its read, and
    # the barrier's own packets.
    all = packets ++ client.inbox

    assert grants_of(client.inbox, @service_token) == [],
           "the purchase sent another service-token grant after the result, at some balance " <>
             "(after the barrier: #{inspect(grants_of(client.inbox, @service_token))})"

    assert grants_of(all, @service_token) == [@starting_tokens + tokens],
           "the whole purchase sequence does not hold exactly one service-token grant to " <>
             "#{@starting_tokens + tokens} (all: #{inspect(grants_of(all, @service_token))})"

    # No service-token row is added or listed anywhere in the whole sequence.
    for {:server_account_items, payload} <- all do
      assert Enum.all?(account_items(payload), fn {_id, account_item_id} ->
               account_item_id not in @service_token_rows
             end),
             "the account inventory list still holds a service-token pack row (offer #{offer_id})"
    end

    assert Enum.count(all, &token_row_add?(&1, row_id)) == 0,
           "the server sent an account item add for the pack's row #{row_id} (offer #{offer_id})"

    # The ledger at the barrier, unchanged: the same single credit (same id) and no other row of
    # the purchased currency, a stale one included.
    fresh = new_transactions(ctx.account.id, before_ids)

    assert for(t <- fresh, t.currency_id == @service_token, do: t.id) == [credit.id],
           "the purchase added or changed a service-token ledger row after the result " <>
             "(its rows: " <>
             "#{inspect(for(t <- fresh, t.currency_id == @service_token, do: {t.id, t.delta, t.reason}))})"

    credits = for t <- fresh, t.currency_id == @service_token and t.delta > 0, do: t

    assert [credit_after] = credits,
           "the purchase did not keep exactly one token credit at the barrier " <>
             "(its ledger rows: " <>
             "#{inspect(for(t <- fresh, do: {t.currency_id, t.delta, t.reason}))})"

    assert credit_after.id == credit.id
    assert credit_after.delta == tokens
    assert credit_after.balance == @starting_tokens + tokens
    assert credit_after.reason == "store_purchase_item"

    debits = for t <- fresh, t.currency_id == @omnibits and t.delta == -price, do: t
    assert [debit] = debits
    assert debit.reason == "store_purchase"

    TestClient.close(client)
  end

  # The account inventory (ServerAccountItems): a u32 count, then each row's 180 bits:
  # UserInventoryId u64, AccountItemId u32, 5 unused bits, 1 unused bit, and the Identity
  # (realm 14 bits, character u64) - see `BezgelorProtocol.Packets.World.ServerAccountItems`.
  # Every field is read, so the next row starts where the client's parser starts it.
  defp account_items(payload) do
    reader = BezgelorProtocol.PacketReader.new(payload)
    {:ok, count, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 32)

    {rows, _reader} =
      Enum.map_reduce(Enum.to_list(0..(count - 1)//1), reader, fn _, r ->
        {:ok, row, r} = read_account_item_row(r)
        {row, r}
      end)

    rows
  end

  # One row of the account inventory, every field of the client's 180 bits consumed:
  # UserInventoryId u64, AccountItemId u32, 5 unused bits, 1 unused bit, Identity (realm 14 bits,
  # character u64).
  defp read_account_item_row(reader) do
    with {:ok, id, r} <- PacketReader.read_bits(reader, 64),
         {:ok, account_item_id, r} <- PacketReader.read_bits(r, 32),
         {:ok, _unused, r} <- PacketReader.read_bits(r, 5),
         {:ok, _unused, r} <- PacketReader.read_bits(r, 1),
         {:ok, _realm, r} <- PacketReader.read_bits(r, 14),
         {:ok, _character_id, r} <- PacketReader.read_bits(r, 64) do
      {:ok, {id, account_item_id}, r}
    end
  end

  defp account_item_row(payload) do
    case read_account_item_row(PacketReader.new(payload)) do
      {:ok, row, _reader} -> {:ok, row}
      {:error, _reason} -> :error
    end
  end

  # -- the Character Rename Token, at the character list, before the world ----------------

  # A rename token is one AccountItem row (31) that grants one NameChange (account currency 3),
  # and the client has no rename message: it uses a name change from its account services at
  # the character selection screen. So a token bought or already held has to become currency 3
  # before the world, and the purchase itself has to credit it, as a service-token pack does.

  @tag :client_storefront_purchase_account
  test "a rename token bought at the character list credits one name change before the world",
       ctx do
    use_retail_catalog()

    offer = Shop.offer(@rename_offer)
    assert offer, "offer #{@rename_offer} is not in the catalog"
    assert offer.items == [%{account_item_id: @rename_row, amount: 1}]

    assert {:ok, entry} = Store.get_account_item(@rename_row)
    assert entry.accountCurrencyEnum == @name_change
    assert entry.accountCurrencyAmount == 1

    price = offer.premium_price
    assert is_integer(price) and price > 0, "offer #{@rename_offer} has no Protobucks price"

    # Exactly the price: the purchase has to leave nothing, so the durable balance proves the debit.
    {:ok, _} = AccountCurrencies.add(ctx.account.id, @protobucks, price, "test")
    # The ledger row of that funding, so only what the purchase did is counted below.
    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id

    client = log_in(ctx)

    hold(client, fn client ->
      client = TestClient.clear(client) |> TestClient.timestamps()

      # The client's own purchase frame, at the character list (`log_in/1` only: no world entry).
      client =
        TestClient.send_packet(
          client,
          :client_storefront_purchase_account,
          purchase_account(offer, @protobucks, price)
        )

      {client, result} = TestClient.expect(client, :server_store_purchase_offer_result)

      # The durable state and the ledger directly at the result, before another read.
      durable_at_result = %{
        protobucks: AccountCurrencies.balance(ctx.account.id, @protobucks),
        name_change: AccountCurrencies.balance(ctx.account.id, @name_change),
        rows: rows(ctx.account.id)
      }

      ledger_at_result = new_transactions(ctx.account.id, before_ids)

      {client, arrivals} = TestClient.take_arrivals(client)

      # Everything that arrived before the result in arrival order, then a later packet the
      # server answers as the barrier: the result's place comes from the arrivals, not the inbox,
      # and the inbox prefix must name the same opcodes the arrivals do.
      {before_result, rest} = packets_before_result(client, arrivals)
      client = %{client | inbox: rest} |> barrier()

      after_result = client.inbox
      evidence = purchase_evidence(ctx, before_result, after_result, result, price, before_ids)

      # The purchase went through before anything about the name change is checked.
      assert fields(result, [1, 5]) == [1, 0],
             "the purchase of offer #{@rename_offer} failed\n#{inspect(evidence, pretty: true)}"

      assert [@protobucks, 0] in evidence.grants,
             "offer #{@rename_offer} did not charge #{price} Protobucks\n" <>
               inspect(evidence, pretty: true)

      assert durable_at_result.protobucks == 0,
             "the Protobucks balance is not zero at the purchase result after paying exactly " <>
               "the price\n#{inspect(evidence, pretty: true)}"

      assert [
               %{
                 offer_id: @rename_offer,
                 currency_id: @protobucks,
                 price: ^price,
                 quantity: 1,
                 mode: "paid",
                 account_item_ids: [@rename_row]
               }
             ] = Storefront.purchases(ctx.account.id),
             "the purchase was not recorded with row #{@rename_row}\n" <>
               inspect(evidence, pretty: true)

      # Exactly one name change, before the result and durably at it.
      assert evidence.name_change_grants == [1],
             "the purchase of offer #{@rename_offer} did not credit exactly one name change " <>
               "before the result\n#{inspect(evidence, pretty: true)}"

      # Filtered by its type alone: one name change before the success, at its final balance.
      assert grants_of(before_result, @name_change) == [1],
             "the purchase of offer #{@rename_offer} did not credit one name change as exactly " <>
               "one final balance before the result\n#{inspect(evidence, pretty: true)}"

      assert grants_of(after_result, @name_change) == [],
             "the purchase credited a name change again after the result, at some balance\n" <>
               inspect(evidence, pretty: true)

      assert evidence.name_change_after_result == [],
             "the purchase credited a name change again after the result\n" <>
               inspect(evidence, pretty: true)

      assert durable_at_result.name_change == 1,
             "the durable NameChange balance is not one at the purchase result\n" <>
               inspect(evidence, pretty: true)

      # The ledger directly at the result: exactly one positive credit of one name change, with
      # the purchase's own reason, beside the price debit.
      credits_at_result =
        for t <- ledger_at_result, t.currency_id == @name_change and t.delta > 0, do: t

      assert [credit] = credits_at_result,
             "the purchase did not make exactly one name-change credit by the result " <>
               "(its ledger rows: " <>
               "#{inspect(for(t <- ledger_at_result, do: {t.currency_id, t.delta, t.reason}))})"

      assert credit.delta == 1
      assert credit.balance == 1
      assert credit.reason == "store_purchase_item"

      debits_at_result =
        for t <- ledger_at_result, t.currency_id == @protobucks and t.delta == -price, do: t

      assert [debit] = debits_at_result
      assert debit.reason == "store_purchase"

      # Nothing is left for the player to take: no row 31 in the database, no add for it.
      assert durable_at_result.rows == [],
             "an account inventory row 31 survives the purchase\n#{inspect(evidence, pretty: true)}"

      assert evidence.rename_adds == 0,
             "the server sent an account item add for row 31\n#{inspect(evidence, pretty: true)}"

      assert evidence.rename_in_lists == 0,
             "an account inventory list still holds row 31\n#{inspect(evidence, pretty: true)}"

      # The ledger: the price is the purchase's debit, the name change a credit of its own.
      assert evidence.price_debits == [-price],
             "the ledger does not hold one debit of the price\n#{inspect(evidence, pretty: true)}"

      assert evidence.name_change_credits == [1],
             "the ledger does not hold exactly one credit of one name change\n" <>
               inspect(evidence, pretty: true)

      assert evidence.name_change_reasons == ["store_purchase_item"],
             "the name change credit is missing or repeats the price debit's reason\n" <>
               inspect(evidence, pretty: true)

      # At the barrier: the same single credit, no other ledger row of the purchased currency
      # (a stale one included), and the name change still one.
      fresh = new_transactions(ctx.account.id, before_ids)

      assert for(t <- fresh, t.currency_id == @name_change, do: t.id) == [credit.id],
             "the purchase added or changed a name-change ledger row after the result " <>
               "(its rows: " <>
               "#{inspect(for(t <- fresh, t.currency_id == @name_change, do: {t.id, t.delta, t.reason}))})"

      assert AccountCurrencies.balance(ctx.account.id, @name_change) == 1,
             "the NameChange balance is not one after the barrier\n" <>
               inspect(evidence, pretty: true)
    end)
  end

  # A token already in the account inventory before the player selects a character. Unbound, and
  # bound to the buyer's character: either way it is a name change for the account at the list.
  for {label, bound?} <- [{"unbound", false}, {"bound to the buyer", true}] do
    test "an account inventory rename token #{label} becomes one name change at the list", ctx do
      bound? = unquote(bound?)
      opts = if bound?, do: [character_id: ctx.character.id], else: []
      {:ok, row} = AccountItems.add(ctx.account.id, @rename_row, opts)
      assert AccountItems.get(ctx.account.id, row.id).account_item_id == @rename_row

      client = log_in(ctx)

      hold(client, fn client ->
        # A second, concurrent session at the list: the same token must not be counted again.
        second = log_in(ctx)

        hold(second, fn second ->
          client = barrier(client)
          second = barrier(second)

          evidence = %{
            first_snapshot: set_balance(client.inbox, @name_change),
            first_told: told_balance(client.inbox, @name_change),
            second_snapshot: set_balance(second.inbox, @name_change),
            second_told: told_balance(second.inbox, @name_change),
            durable_name_change: AccountCurrencies.balance(ctx.account.id, @name_change),
            rows: rows(ctx.account.id),
            rename_rows: rename_rows(ctx.account.id),
            pending: AccountItems.pending(ctx.account.id)
          }

          # The first balance snapshot after login carries the token it found, once.
          assert evidence.first_snapshot == 1,
                 "the first balance snapshot at the list did not hold one name change\n" <>
                   inspect(evidence, pretty: true)

          assert evidence.first_told == 1,
                 "the character list did not tell the client exactly one name change\n" <>
                   inspect(evidence, pretty: true)

          assert evidence.durable_name_change == 1,
                 "the durable NameChange balance is not one after login\n" <>
                   inspect(evidence, pretty: true)

          assert evidence.rename_rows == [],
                 "an eligible row 31 survives the delivery\n#{inspect(evidence, pretty: true)}"

          # The row is gone, so the second session is told the same one, not two.
          assert evidence.second_snapshot == 1,
                 "a second session at the list was not told exactly one name change\n" <>
                   inspect(evidence, pretty: true)

          assert evidence.second_told == 1,
                 "a second session at the list saw another balance\n" <>
                   inspect(evidence, pretty: true)

          assert evidence.durable_name_change == 1,
                 "the second session changed the balance again\n#{inspect(evidence, pretty: true)}"

          assert evidence.rename_rows == [],
                 "an eligible row 31 survives the second session\n" <>
                   inspect(evidence, pretty: true)
        end)

        # A reconnect later at the same list counts the token once, not twice: the balance the
        # third session is told is still one.
        third = log_in(ctx)

        hold(third, fn third ->
          third = barrier(third)

          third_evidence = %{
            snapshot: set_balance(third.inbox, @name_change),
            told: told_balance(third.inbox, @name_change),
            durable_name_change: AccountCurrencies.balance(ctx.account.id, @name_change),
            rows: rows(ctx.account.id),
            rename_rows: rename_rows(ctx.account.id)
          }

          assert third_evidence.snapshot == 1,
                 "a reconnect at the list was not told exactly one name change\n" <>
                   inspect(third_evidence, pretty: true)

          assert third_evidence.told == 1,
                 "a reconnect at the list saw another balance\n" <>
                   inspect(third_evidence, pretty: true)

          assert third_evidence.durable_name_change == 1,
                 "a reconnect counted the token again\n#{inspect(third_evidence, pretty: true)}"

          assert third_evidence.rows == [],
                 "an eligible row 31 survives the reconnect\n" <>
                   inspect(third_evidence, pretty: true)
        end)
      end)
    end
  end

  test "a pending rename token claimed twice at the list grants one name change", ctx do
    transaction_id = "rename-#{System.unique_integer([:positive])}"

    {:ok, pending} =
      AccountItems.add_pending(ctx.account.id, @rename_row, transaction_id: transaction_id)

    client = log_in(ctx)

    hold(client, fn client ->
      client = TestClient.clear(client)

      claim =
        PacketWriter.new()
        |> PacketWriter.write_wide_string(pending.transaction_id)
        |> PacketWriter.to_binary()

      client = TestClient.send_packet(client, :client_pending_account_item_claim, claim)
      client = TestClient.send_packet(client, :client_pending_account_item_claim, claim)

      # The character list and its answer are the barrier: both claims have been handled.
      client = TestClient.send_packet(client, :client_character_list, <<>>)
      {client, _} = TestClient.expect(client, :server_character_list)
      {_client, packets} = TestClient.collect(client, 300)

      evidence = %{
        grants: grants(packets),
        name_change_grants: for([@name_change, amount] <- grants(packets), do: amount),
        told: told_balance(packets, @name_change),
        durable_name_change: AccountCurrencies.balance(ctx.account.id, @name_change),
        rows: rows(ctx.account.id),
        rename_rows: rename_rows(ctx.account.id),
        pending: AccountItems.pending(ctx.account.id),
        # Whether the claims were handled at all at the character list: the answers they get.
        claim_replies: Enum.count(packets, &match?({:server_account_operation_result, _}, &1)),
        pending_removes:
          Enum.count(packets, &match?({:server_pending_account_item_remove, _}, &1)),
        packets: Enum.map(packets, &elem(&1, 0))
      }

      assert evidence.name_change_grants == [1],
             "claiming the pending rename token twice did not credit exactly one name change\n" <>
               "claim replies: #{evidence.claim_replies}, pending removes: " <>
               "#{evidence.pending_removes} (0 of either: the character list does not dispatch " <>
               "ClientPendingAccountItemClaim)\n" <> inspect(evidence, pretty: true)

      assert evidence.durable_name_change == 1,
             "the durable NameChange balance is not one\n#{inspect(evidence, pretty: true)}"

      assert evidence.pending == [],
             "the pending rename token is still waiting to be claimed\n" <>
               inspect(evidence, pretty: true)

      assert evidence.rename_rows == [],
             "an eligible row 31 survives the claim\n#{inspect(evidence, pretty: true)}"
    end)
  end

  # -- claiming a pending item at the character list and in the world -------------------

  # The client is told its pending items at the character list: it draws the account's pending
  # list there, and claims one before it ever enters the world. The message carries every row of
  # this account once, and none of another account's.
  test "the character list tells the client its pending items, and only its own", ctx do
    other = create_account("pendingother")
    group = 7 + System.unique_integer([:positive])

    {:ok, first} =
      AccountItems.add_pending(ctx.account.id, @rename_row,
        transaction_id: "pending-a-#{System.unique_integer([:positive])}",
        group_id: group
      )

    {:ok, second} =
      AccountItems.add_pending(ctx.account.id, 190,
        transaction_id: "pending-b-#{System.unique_integer([:positive])}",
        group_id: group + 1,
        giftable: true
      )

    {:ok, foreign} =
      AccountItems.add_pending(other.id, @service_token_rows |> hd(),
        transaction_id: "pending-foreign-#{System.unique_integer([:positive])}"
      )

    client = log_in(ctx)

    hold(client, fn client ->
      {_client, packets} = TestClient.collect(client, 300)

      adds =
        for {:server_pending_account_items_add, payload} <- packets, do: pending_items(payload)

      evidence = %{
        adds: adds,
        packets: Enum.map(packets, &elem(&1, 0)),
        pending: AccountItems.pending(ctx.account.id),
        ledger: AccountCurrencies.transactions(ctx.account.id)
      }

      # One message, carrying both of this account's rows once each and nothing of the other
      # account's.
      assert length(adds) == 1,
             "the character list did not send exactly one pending items message\n" <>
               inspect(evidence, pretty: true)

      assert [items] = adds

      assert Enum.map(items, & &1.transaction_id) |> Enum.sort() ==
               Enum.sort([first.transaction_id, second.transaction_id]),
             "the pending items message does not carry exactly this account's two rows\n" <>
               inspect(evidence, pretty: true)

      assert Enum.map(items, & &1.account_item_id) |> Enum.sort() == [@rename_row, 190]

      assert Enum.any?(items, fn item ->
               item.transaction_id == second.transaction_id and item.group_id == second.group_id and
                 item.giftable == true
             end),
             "the pending item's group and giftable flag did not reach the client\n" <>
               inspect(evidence, pretty: true)

      refute Enum.any?(items, &(&1.transaction_id == foreign.transaction_id)),
             "another account's pending item was sent\n#{inspect(evidence, pretty: true)}"

      # Reading the list claims and credits nothing.
      assert Enum.map(evidence.pending, & &1.id) |> Enum.sort() ==
               Enum.sort([first.id, second.id]),
             "the character list consumed a pending row\n#{inspect(evidence, pretty: true)}"

      assert evidence.ledger == [],
             "the character list wrote a ledger row\n#{inspect(evidence, pretty: true)}"

      assert AccountCurrencies.balance(ctx.account.id, @name_change) == 0
    end)

    # An account with no pending items gets no such message at all.
    bare = create_account("pendingbare")
    bare_session_key = :crypto.strong_rand_bytes(16)
    {:ok, bare} = Accounts.update_session_key(bare, Base.encode16(bare_session_key))

    bare_client = log_in(%{ctx | account: bare, session_key: bare_session_key, email: bare.email})

    hold(bare_client, fn bare_client ->
      {_bare, packets} = TestClient.collect(bare_client, 300)

      assert Enum.all?(packets, fn {opcode, _} ->
               opcode != :server_pending_account_items_add
             end),
             "an account without pending items was sent a pending items message\n" <>
               inspect(Enum.map(packets, &elem(&1, 0)), pretty: true)
    end)
  end

  # A pure-currency pending row claimed at the character list, before the world: the row is
  # removed, the currency credited once, and the client is answered.
  test "a pending currency item claimed at the character list credits its currency once", ctx do
    use_retail_catalog()

    # The same group as another pending row: a claim names one row, so that one stays.
    group = 9 + System.unique_integer([:positive])
    transaction = "pending-claim-#{System.unique_integer([:positive])}"

    {:ok, pending} =
      AccountItems.add_pending(ctx.account.id, @rename_row,
        transaction_id: transaction,
        group_id: group
      )

    {:ok, sibling} = AccountItems.add_pending(ctx.account.id, 190, group_id: group)

    # An ordinary account inventory row is not a pending item and must survive.
    {:ok, ordinary} = AccountItems.add(ctx.account.id, 191)

    client = log_in(ctx)

    hold(client, fn client ->
      # The transaction id comes from the wire, not from the fixture.
      {_client, wire} = TestClient.collect(client, 300)

      [items] =
        for {:server_pending_account_items_add, payload} <- wire, do: pending_items(payload)

      transaction_id =
        Enum.find_value(items, fn item ->
          if item.account_item_id == @rename_row, do: item.transaction_id
        end)

      assert transaction_id == pending.transaction_id,
             "the wire did not carry the pending rename token's transaction id"

      client = TestClient.clear(client)
      subscribe_currency_events()

      client =
        TestClient.send_packet(
          client,
          :client_pending_account_item_claim,
          claim_packet(transaction_id)
        )

      {client, result} = TestClient.expect(client, :server_account_operation_result)

      # No character list here: the packets are the claim's answer, in order.
      assert Enum.map(client.inbox, &elem(&1, 0)) == [
               :server_pending_account_item_remove,
               :server_account_currency_grant
             ],
             "the claim's packets are not the removal, the grant and the result in order\n" <>
               inspect(Enum.map(client.inbox, &elem(&1, 0)), pretty: true)

      [
        {:server_pending_account_item_remove, remove_payload},
        {:server_account_currency_grant, grant_payload}
      ] = client.inbox

      assert fields(result, [32, 32]) == [1, 0]

      assert {:ok, ^transaction_id, _reader} =
               PacketReader.new(remove_payload) |> PacketReader.read_wide_string(),
             "the removal does not name the claimed transaction id"

      [type, balance] = fields(grant_payload, [5, 64])
      assert type == @name_change
      assert balance == 1

      evidence = %{
        balance: AccountCurrencies.balance(ctx.account.id, @name_change),
        ledger: AccountCurrencies.transactions(ctx.account.id),
        pending: AccountItems.pending(ctx.account.id),
        rows: rows(ctx.account.id)
      }

      # The balance the grant named is the stored one, and one ledger row says where it came from.
      assert evidence.balance == balance,
             "the granted balance is not the stored one\n#{inspect(evidence, pretty: true)}"

      assert [credit] = evidence.ledger
      assert credit.currency_id == @name_change
      assert credit.delta == 1
      assert credit.balance == 1
      assert credit.reason == "account_item_claim"
      assert credit.details["source"] == "pending_account_item"
      assert credit.details["transaction_id"] == pending.transaction_id
      assert credit.details["account_item_id"] == @rename_row

      # The economy stream hears of the credit once, after the commit.
      assert_received {:currency_event, event}
      assert event.account_id == ctx.account.id
      assert event.currency_id == @name_change
      assert event.amount == 1
      assert event.balance == 1
      assert event.source == "account_item_claim"
      refute_received {:currency_event, _event}

      # The claimed row is gone; the sibling of its group and the ordinary row are untouched.
      assert Enum.map(evidence.pending, & &1.id) == [sibling.id],
             "the claim took another pending row with it\n#{inspect(evidence, pretty: true)}"

      assert evidence.rows == [{ordinary.id, 191}],
             "the claim left an inventory row behind\n#{inspect(evidence, pretty: true)}"

      # A second claim of the same transaction id: a refusal, and nothing changed.
      client = TestClient.clear(client)

      client =
        TestClient.send_packet(
          client,
          :client_pending_account_item_claim,
          claim_packet(transaction_id)
        )

      {client, second_result} = TestClient.expect(client, :server_account_operation_result)
      {client, others} = TestClient.collect(client, 300)

      assert Enum.map(others, &elem(&1, 0)) == [],
             "the second claim was answered with more than the refusal"

      refute_received {:currency_event, _event}

      again = %{
        result: fields(second_result, [32, 32]),
        balance: AccountCurrencies.balance(ctx.account.id, @name_change),
        ledger: AccountCurrencies.transactions(ctx.account.id),
        pending: AccountItems.pending(ctx.account.id)
      }

      assert again.result == [1, 13],
             "a second claim of a claimed row is not refused as already claimed\n" <>
               inspect(again, pretty: true)

      assert again.balance == 1
      assert length(again.ledger) == 1
      assert Enum.map(again.pending, & &1.id) == [sibling.id]

      # And a character list afterwards changes none of it.
      TestClient.clear(client) |> barrier()

      assert AccountCurrencies.balance(ctx.account.id, @name_change) == 1
      assert Enum.map(AccountItems.pending(ctx.account.id), & &1.id) == [sibling.id]
      assert Enum.map(rows(ctx.account.id), &elem(&1, 0)) == [ordinary.id]
    end)
  end

  # A claim of another account's transaction id is refused and changes nothing, at the list as
  # it would be in the world.
  test "a claim of another account's pending item is refused at the list", ctx do
    use_retail_catalog()

    other = create_account("pendingclaimother")

    {:ok, theirs} =
      AccountItems.add_pending(other.id, @rename_row,
        transaction_id: "pending-theirs-#{System.unique_integer([:positive])}"
      )

    assert {:ok, _} = AccountCurrencies.add(other.id, @name_change, 2, "test")
    other_balance = AccountCurrencies.balance(other.id, @name_change)
    before_other = for t <- AccountCurrencies.transactions(other.id), do: t.id

    client = log_in(ctx)

    hold(client, fn client ->
      client = TestClient.clear(client)

      client =
        TestClient.send_packet(
          client,
          :client_pending_account_item_claim,
          claim_packet(theirs.transaction_id)
        )

      {client, result} = TestClient.expect(client, :server_account_operation_result)
      {_client, others} = TestClient.collect(client, 300)

      evidence = %{
        result: fields(result, [32, 32]),
        inbox: Enum.map(others, &elem(&1, 0)),
        their_row: AccountItems.get_pending(other.id, theirs.transaction_id),
        their_balance: AccountCurrencies.balance(other.id, @name_change),
        their_ledger:
          for(t <- AccountCurrencies.transactions(other.id), t.id not in before_other, do: t),
        my_balance: AccountCurrencies.balance(ctx.account.id, @name_change)
      }

      assert evidence.result == [1, 13],
             "a claim of another account's pending item was not refused\n" <>
               inspect(evidence, pretty: true)

      assert evidence.inbox == [], "the refusal answered with more than the result"
      assert evidence.their_row != nil and evidence.their_row.id == theirs.id
      assert evidence.their_balance == other_balance
      assert evidence.their_ledger == []
      assert evidence.my_balance == 0
    end)
  end

  # A currency at its maximum: the claim is refused, the row stays, and nothing is credited.
  test "a pending currency claim refused at the maximum balance keeps the row", ctx do
    use_retail_catalog()

    max_balance = 9_223_372_036_854_775_807

    assert {:ok, ^max_balance} =
             AccountCurrencies.set(ctx.account.id, @name_change, max_balance, "test")

    {:ok, pending} =
      AccountItems.add_pending(ctx.account.id, @rename_row,
        transaction_id: "pending-max-#{System.unique_integer([:positive])}"
      )

    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id), do: t.id

    client = log_in(ctx)

    hold(client, fn client ->
      client = TestClient.clear(client)

      client =
        TestClient.send_packet(
          client,
          :client_pending_account_item_claim,
          claim_packet(pending.transaction_id)
        )

      {client, result} = TestClient.expect(client, :server_account_operation_result)
      {_client, others} = TestClient.collect(client, 300)

      evidence = %{
        result: fields(result, [32, 32]),
        inbox: Enum.map(others, &elem(&1, 0)),
        balance: AccountCurrencies.balance(ctx.account.id, @name_change),
        row: AccountItems.get_pending(ctx.account.id, pending.transaction_id),
        ledger:
          for(t <- AccountCurrencies.transactions(ctx.account.id), t.id not in before_ids, do: t)
      }

      assert evidence.result == [1, 1],
             "a claim at the maximum balance was not refused as a generic failure\n" <>
               inspect(evidence, pretty: true)

      assert evidence.inbox == [],
             "a refused claim sent a removal or a grant\n#{inspect(evidence, pretty: true)}"

      assert evidence.balance == max_balance
      assert evidence.row != nil and evidence.row.id == pending.id
      assert evidence.row.account_item_id == @rename_row
      assert evidence.ledger == []
    end)
  end

  # An ordinary pending row claimed at the list: still an inventory row the client takes, not a
  # currency.
  test "an ordinary pending item claimed at the list becomes an inventory row", ctx do
    {:ok, pending} =
      AccountItems.add_pending(ctx.account.id, 190,
        transaction_id: "pending-ord-#{System.unique_integer([:positive])}"
      )

    client = log_in(ctx)

    hold(client, fn client ->
      client = TestClient.clear(client)

      client =
        TestClient.send_packet(
          client,
          :client_pending_account_item_claim,
          claim_packet(pending.transaction_id)
        )

      {client, result} = TestClient.expect(client, :server_account_operation_result)

      assert Enum.map(client.inbox, &elem(&1, 0)) == [
               :server_pending_account_item_remove,
               :server_account_item_add
             ],
             "an ordinary claim is not the removal, the item add and the result\n" <>
               inspect(Enum.map(client.inbox, &elem(&1, 0)), pretty: true)

      [{:server_pending_account_item_remove, _remove}, {:server_account_item_add, add_payload}] =
        client.inbox

      {:ok, {_id, account_item_id}} = account_item_row(add_payload)

      assert fields(result, [32, 32]) == [1, 0]
      assert account_item_id == 190

      evidence = %{
        rows: rows(ctx.account.id),
        pending: AccountItems.pending(ctx.account.id),
        ledger: AccountCurrencies.transactions(ctx.account.id)
      }

      assert length(evidence.rows) == 1 and hd(evidence.rows) |> elem(1) == 190,
             "the ordinary claim did not leave one inventory row 190\n" <>
               inspect(evidence, pretty: true)

      assert evidence.pending == []
      assert evidence.ledger == []
    end)
  end

  # In the world both claims work as they do at the list: a pure-currency row credits its
  # currency, an ordinary row becomes an inventory row.
  test "in the world a pending currency item and an ordinary one claim as at the list", ctx do
    use_retail_catalog()

    {:ok, currency_pending} =
      AccountItems.add_pending(ctx.account.id, @service_token_rows |> hd(),
        transaction_id: "pending-world-cur-#{System.unique_integer([:positive])}"
      )

    {:ok, ordinary_pending} =
      AccountItems.add_pending(ctx.account.id, 190,
        transaction_id: "pending-world-ord-#{System.unique_integer([:positive])}"
      )

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 800)

    hold(client, fn client ->
      client = TestClient.clear(client)

      client =
        TestClient.send_packet(
          client,
          :client_pending_account_item_claim,
          claim_packet(currency_pending.transaction_id)
        )

      {client, result} = TestClient.expect(client, :server_account_operation_result)

      assert Enum.map(claim_answer(client), &elem(&1, 0)) == [
               :server_pending_account_item_remove,
               :server_account_currency_grant
             ],
             "the in-world currency claim is not the removal, the grant and the result\n" <>
               inspect(Enum.map(client.inbox, &elem(&1, 0)), pretty: true)

      [
        {:server_pending_account_item_remove, _remove},
        {:server_account_currency_grant, grant_payload}
      ] = claim_answer(client)

      currency_evidence = %{
        result: fields(result, [32, 32]),
        granted: fields(grant_payload, [5, 64]),
        balance: AccountCurrencies.balance(ctx.account.id, @service_token),
        ledger: AccountCurrencies.transactions(ctx.account.id)
      }

      assert currency_evidence.result == [1, 0]
      assert currency_evidence.granted == [@service_token, 30]
      assert currency_evidence.balance == 30
      assert [credit] = currency_evidence.ledger
      assert credit.reason == "account_item_claim"
      assert credit.details["source"] == "pending_account_item"

      # The ordinary row, in the world: an inventory row, not a currency.
      client = TestClient.clear(client)

      client =
        TestClient.send_packet(
          client,
          :client_pending_account_item_claim,
          claim_packet(ordinary_pending.transaction_id)
        )

      {client, ordinary_result} = TestClient.expect(client, :server_account_operation_result)

      assert Enum.map(claim_answer(client), &elem(&1, 0)) == [
               :server_pending_account_item_remove,
               :server_account_item_add
             ],
             "the in-world ordinary claim is not the removal, the item add and the result\n" <>
               inspect(Enum.map(client.inbox, &elem(&1, 0)), pretty: true)

      assert fields(ordinary_result, [32, 32]) == [1, 0]
      assert AccountItems.pending(ctx.account.id) == []
      assert Enum.map(rows(ctx.account.id), &elem(&1, 1)) == [190]
      assert AccountCurrencies.balance(ctx.account.id, @service_token) == 30
    end)
  end

  # -- the login conversion of already owned currency rows, at the character list --------

  # The service-token packs are also rows a player may already own without having bought them at
  # this login: an older shop left row 249, 250 or 251 in the account inventory, and the client
  # never shows such a row. The character list converts it, before the first balance snapshot, so
  # the tokens are simply part of the balances the client starts from - and only once, whichever
  # login or reconnect comes next.
  test "an owned service-token pack row is credited once, before the first balance snapshot",
       ctx do
    # Retail's catalog defines what row 249 grants; the conversion reads the same catalog.
    use_retail_catalog()

    ordinary_row = 190
    starting_tokens = 7

    assert {:ok, ^starting_tokens} =
             AccountCurrencies.add(ctx.account.id, @service_token, starting_tokens, "test")

    # An unrelated sibling in the same inventory: it is not a currency row and must survive.
    {:ok, sibling} = AccountItems.add(ctx.account.id, ordinary_row)
    # The pack row, unbound, as an older shop left it.
    {:ok, pack} = AccountItems.add(ctx.account.id, hd(@service_token_rows))

    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id

    # The economy stream's own view of the credit, forwarded to this test.
    subscribe_currency_events()

    client = log_in(ctx)

    hold(client, fn client ->
      # The first login's own packets, read before a second connection, a barrier or any refresh:
      # the snapshot here is the one the character list built, after the delivery.
      snapshots = snapshots_in(client.inbox)
      durable = AccountCurrencies.balance(ctx.account.id, @service_token)
      ledger = new_transactions(ctx.account.id, before_ids)
      credits = for t <- ledger, t.currency_id == @service_token and t.delta > 0, do: t

      evidence = %{
        snapshots: snapshots,
        durable: durable,
        credits: for(t <- credits, do: {t.delta, t.balance, t.reason, t.details}),
        rows: rows(ctx.account.id),
        currency_grants: grants_of(client.inbox, @service_token)
      }

      # Exactly one balance snapshot arrived at the login, and it is the first: the balances the
      # character list told the client, not a later list or grant.
      assert length(snapshots) == 1,
             "the first login sent more than one balance snapshot before any barrier\n" <>
               inspect(evidence, pretty: true)

      # The first snapshot itself, pinned: a snapshot that omits the currency is not skipped for a
      # later one that names it (`set_balance/2`'s find_value did that).
      assert first_snapshot(client.inbox) == %{@service_token => starting_tokens + 30},
             "the first balance snapshot at the list does not hold the pack's 30 tokens\n" <>
               inspect(evidence, pretty: true)

      assert told_balance(client.inbox, @service_token) == starting_tokens + 30,
             "the character list told the client another token balance\n" <>
               inspect(evidence, pretty: true)

      assert durable == starting_tokens + 30,
             "the durable token balance is not the converted one\n" <>
               inspect(evidence, pretty: true)

      # One credit for the row: its amount, resulting balance, its own reason and its source row.
      assert [credit] = credits,
             "the login conversion did not make exactly one token credit\n" <>
               inspect(evidence, pretty: true)

      assert credit.delta == 30
      assert credit.balance == starting_tokens + 30
      assert credit.reason == "account_item_login"
      assert credit.details["row_id"] == pack.id
      assert credit.details["account_item_id"] == hd(@service_token_rows)

      # The pack row is gone, the unrelated sibling is still there.
      assert rows(ctx.account.id) == [{sibling.id, ordinary_row}],
             "the conversion did not leave exactly the unrelated sibling\n" <>
               inspect(evidence, pretty: true)

      # The first login's own inbox holds no service-token grant: the credit is the snapshot, not
      # a grant the client would add on top of it.
      assert evidence.currency_grants == [],
             "the first login sent a service-token grant before any barrier\n" <>
               inspect(evidence, pretty: true)

      # A later list the server answers is the barrier: nothing the login held back arrives after
      # the snapshot, so no currency grant follows it and the snapshot was the only delivery.
      client = TestClient.clear(client) |> barrier()

      after_evidence = %{
        snapshots: snapshots_in(client.inbox),
        currency_grants: grants_of(client.inbox, @service_token),
        durable: AccountCurrencies.balance(ctx.account.id, @service_token),
        fresh:
          for(
            t <- new_transactions(ctx.account.id, before_ids),
            t.currency_id == @service_token,
            do: {t.delta, t.reason}
          ),
        rows: rows(ctx.account.id)
      }

      assert after_evidence.currency_grants == [],
             "the login conversion sent a currency grant after the snapshot\n" <>
               inspect(after_evidence, pretty: true)

      assert after_evidence.snapshots == [%{@service_token => starting_tokens + 30}],
             "a second list at the same login told the client another balance\n" <>
               inspect(after_evidence, pretty: true)

      assert after_evidence.fresh == [{30, "account_item_login"}],
             "a second list at the same login credited the row again\n" <>
               inspect(after_evidence, pretty: true)

      assert after_evidence.rows == [{sibling.id, ordinary_row}],
             "a second list at the same login disturbed the account inventory\n" <>
               inspect(after_evidence, pretty: true)

      # The economy stream's event carries the ledger's own reason, not another one. The
      # connection process emits it before the reply the barrier read, so it is in this mailbox.
      event =
        receive do
          {:currency_event, event} ->
            event
        after
          0 ->
            flunk(
              "the conversion emitted no currency.changed event\n" <>
                inspect(after_evidence, pretty: true)
            )
        end

      assert event.account_id == ctx.account.id
      assert event.currency_id == @service_token
      assert event.amount == 30
      assert event.balance == starting_tokens + 30
      assert event.source == "account_item_login"
      refute_received {:currency_event, _other}
    end)

    # A later login, one after the other (not a second live connection): the row is gone, so it
    # credits nothing again and the snapshot is the same balance.
    subscribe_currency_events()
    second = log_in(ctx)

    hold(second, fn second ->
      second_evidence = %{
        snapshots: snapshots_in(second.inbox),
        durable: AccountCurrencies.balance(ctx.account.id, @service_token),
        fresh:
          for(
            t <- new_transactions(ctx.account.id, before_ids),
            t.currency_id == @service_token,
            do: {t.delta, t.reason}
          ),
        rows: rows(ctx.account.id),
        currency_grants: grants_of(second.inbox, @service_token)
      }

      assert second_evidence.snapshots == [%{@service_token => starting_tokens + 30}],
             "a later login was not told the same token balance\n" <>
               inspect(second_evidence, pretty: true)

      assert second_evidence.durable == starting_tokens + 30,
             "a later login changed the token balance again\n" <>
               inspect(second_evidence, pretty: true)

      assert second_evidence.fresh == [{30, "account_item_login"}],
             "a later login added or repeated a token ledger row\n" <>
               inspect(second_evidence, pretty: true)

      assert second_evidence.currency_grants == [],
             "a later login sent a token grant\n#{inspect(second_evidence, pretty: true)}"

      refute_received {:currency_event, _event}

      assert second_evidence.rows == [{sibling.id, ordinary_row}],
             "a later login disturbed the account inventory\n" <>
               inspect(second_evidence, pretty: true)
    end)
  end

  # The same pack row, bound to the buyer's own character: an account currency is the account's,
  # so a row bound to one of this account's characters converts as an unbound one does.
  test "an owned pack row bound to the buyer converts at the first balance snapshot", ctx do
    use_retail_catalog()

    {:ok, pack} =
      AccountItems.add(ctx.account.id, hd(@service_token_rows), character_id: ctx.character.id)

    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id
    client = log_in(ctx)

    hold(client, fn client ->
      evidence = %{
        snapshots: snapshots_in(client.inbox),
        durable: AccountCurrencies.balance(ctx.account.id, @service_token),
        row: AccountItems.get(ctx.account.id, pack.id),
        currency_grants: grants_of(client.inbox, @service_token),
        credits:
          for(
            t <- new_transactions(ctx.account.id, before_ids),
            t.currency_id == @service_token,
            do: {t.delta, t.balance, t.reason, t.details}
          )
      }

      assert evidence.snapshots == [%{@service_token => 30}],
             "the first balance snapshot does not hold the bound row's 30 tokens\n" <>
               inspect(evidence, pretty: true)

      assert evidence.durable == 30
      assert evidence.row == nil, "the bound row survives the conversion"

      assert [
               {30, 30, "account_item_login",
                %{
                  "account_item_id" => account_item_id,
                  "row_id" => row_id,
                  "source" => "account_item"
                }}
             ] = evidence.credits

      assert account_item_id == hd(@service_token_rows)
      assert row_id == pack.id

      assert evidence.currency_grants == [],
             "the first login sent an extra service-token grant for the bound row\n" <>
               inspect(evidence, pretty: true)
    end)
  end

  # Several packs on one account, two of them the same, one bound to the character: every row is
  # credited once at the first list, in one snapshot, and a later login pays none of them again.
  test "every pack row an account owns is credited once, and a later login pays none again",
       ctx do
    use_retail_catalog()
    [small, large | _] = @service_token_rows

    owned =
      for {item, opts} <- [{small, []}, {small, []}, {large, [character_id: ctx.character.id]}] do
        {:ok, row} = AccountItems.add(ctx.account.id, item, opts)
        {:ok, %{accountCurrencyAmount: amount}} = BezgelorData.Store.get_account_item(item)
        {row.id, amount}
      end

    total = owned |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    assert total > 60
    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id

    for login <- 1..2 do
      hold(log_in(ctx), fn client ->
        credits =
          for t <- new_transactions(ctx.account.id, before_ids),
              t.currency_id == @service_token,
              do: {t.details["row_id"], t.delta, t.reason}

        assert snapshots_in(client.inbox) == [%{@service_token => total}],
               "login #{login} was told another token balance"

        assert grants_of(client.inbox, @service_token) == []
        assert AccountCurrencies.balance(ctx.account.id, @service_token) == total

        assert Enum.sort(credits) ==
                 Enum.sort(for {row, amount} <- owned, do: {row, amount, "account_item_login"}),
               "login #{login}: the ledger does not hold one credit for each row: #{inspect(credits)}"

        assert rows(ctx.account.id) == []
      end)
    end
  end

  # A row on this account bound to another account's character: the currency is this account's,
  # but the binding is not this row's to honour, so the delivery is refused and nothing changes.
  # The other account's own row, balance and ledger stay untouched as well.
  test "a row on this account bound to another account's character is left alone", ctx do
    use_retail_catalog()

    other = create_account("otherbound")
    other_character = create_character!(other.id)

    {:ok, mine} = AccountItems.add(ctx.account.id, @rename_row, character_id: other_character.id)
    {:ok, theirs} = AccountItems.add(other.id, @rename_row, character_id: other_character.id)

    before_mine = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id
    before_theirs = for t <- AccountCurrencies.transactions(other.id, limit: 200), do: t.id

    client = log_in(ctx)

    hold(client, fn client ->
      evidence = %{
        snapshots: snapshots_in(client.inbox),
        durable: AccountCurrencies.balance(ctx.account.id, @name_change),
        my_row: AccountItems.get(ctx.account.id, mine.id),
        their_row: AccountItems.get(other.id, theirs.id),
        their_balance: AccountCurrencies.balance(other.id, @name_change),
        their_ledger: new_transactions(other.id, before_theirs),
        my_ledger: new_transactions(ctx.account.id, before_mine)
      }

      assert evidence.snapshots == [%{}],
             "the first balance snapshot credited a row bound elsewhere\n" <>
               inspect(evidence, pretty: true)

      assert evidence.durable == 0
      assert evidence.my_ledger == []

      assert evidence.my_row != nil,
             "this account's row bound to another account's character was consumed\n" <>
               inspect(evidence, pretty: true)

      assert evidence.my_row.id == mine.id
      assert evidence.my_row.character_id == other_character.id

      # The other account's own row, its balance and its ledger are untouched.
      assert evidence.their_row != nil,
             "another account's row was consumed\n#{inspect(evidence, pretty: true)}"

      assert evidence.their_row.id == theirs.id
      assert evidence.their_balance == 0
      assert evidence.their_ledger == []
    end)
  end

  # The catalog decides what a row grants, whatever the store shows: an offer staff switched off
  # (or one no visible category lists) still defines its component, so the row converts.
  test "a row of an offer that is off sale still converts at the list", ctx do
    use_retail_catalog()

    # Row 250 is the component of offer 1749 alone, so switching that offer off is what hides it.
    {:ok, _setting} = BezgelorDb.Storefront.put_setting(1749, %{active: false})

    refute Shop.offer(1749).active,
           "the offer was not switched off for the test, so it does not exercise visibility"

    {:ok, pack} = AccountItems.add(ctx.account.id, Enum.at(@service_token_rows, 1))
    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id

    client = log_in(ctx)

    hold(client, fn client ->
      evidence = %{
        snapshots: snapshots_in(client.inbox),
        durable: AccountCurrencies.balance(ctx.account.id, @service_token),
        row: AccountItems.get(ctx.account.id, pack.id),
        currency_grants: grants_of(client.inbox, @service_token),
        credits:
          for(
            t <- new_transactions(ctx.account.id, before_ids),
            t.currency_id == @service_token,
            do: {t.delta, t.balance, t.reason}
          )
      }

      assert evidence.currency_grants == [],
             "the first login sent an extra service-token grant for the off-sale row\n" <>
               inspect(evidence, pretty: true)

      assert evidence.snapshots == [%{@service_token => 140}],
             "an off-sale offer's row did not convert\n#{inspect(evidence, pretty: true)}"

      assert evidence.durable == 140
      assert evidence.row == nil, "the off-sale offer's row survives the conversion"
      assert evidence.credits == [{140, 140, "account_item_login"}]
    end)
  end

  # The database takes a plan from the world, so it checks the plan against the row it locked: a
  # plan for another AccountItem credits nothing, and the row and the ledger stay as they were.
  test "a delivery plan that names another AccountItem credits nothing", ctx do
    use_retail_catalog()

    {:ok, pack} = AccountItems.add(ctx.account.id, hd(@service_token_rows))
    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id

    plan = %{
      account_item_id: @rename_row,
      currency_id: @name_change,
      amount: 1,
      reason: "account_item_login",
      actor: "login"
    }

    assert {:error, :mismatch} =
             BezgelorDb.AccountItems.deliver_currency(ctx.account.id, pack.id, plan)

    evidence = %{
      row: AccountItems.get(ctx.account.id, pack.id),
      name_change: AccountCurrencies.balance(ctx.account.id, @name_change),
      tokens: AccountCurrencies.balance(ctx.account.id, @service_token),
      fresh: new_transactions(ctx.account.id, before_ids)
    }

    assert evidence.row != nil and evidence.row.id == pack.id,
           "a mismatched plan removed the row\n#{inspect(evidence, pretty: true)}"

    assert evidence.name_change == 0 and evidence.tokens == 0
    assert evidence.fresh == []

    # And the row still converts with its own plan afterwards: the refusal changed nothing.
    assert {:ok, %{row: removed, amount: 30, balance: 30}} =
             BezgelorDb.AccountItems.deliver_currency(ctx.account.id, pack.id, %{
               account_item_id: hd(@service_token_rows),
               currency_id: @service_token,
               amount: 30,
               reason: "account_item_login",
               actor: "login"
             })

    assert removed.id == pack.id
    assert AccountItems.get(ctx.account.id, pack.id) == nil
  end

  # Rows that are not a pure currency must not be converted: an ordinary item, an entitlement, a
  # row that also grants an item (ambiguous) and a row the client gates behind a prerequisite. The
  # catalog is made to say so for the two currency rows by patching their AccountItem entries for
  # the test, so the exclusions are exercised on rows the catalog does offer.
  test "rows that are not pure currency are left for the client's own paths", ctx do
    use_retail_catalog()

    ordinary_row = 190
    ambiguous_row = hd(@service_token_rows)
    gated_row = Enum.at(@service_token_rows, 1)

    {:ok, ordinary} = AccountItems.add(ctx.account.id, ordinary_row)
    {:ok, entitlement} = AccountItems.add(ctx.account.id, 3)
    {:ok, ambiguous} = AccountItems.add(ctx.account.id, ambiguous_row)
    {:ok, gated} = AccountItems.add(ctx.account.id, gated_row)

    on_exit(
      patch_account_items(%{ambiguous_row => %{item2Id: 1}, gated_row => %{prerequisiteId: 1}})
    )

    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id
    before_rows = rows(ctx.account.id)
    before_balances = AccountCurrencies.balances(ctx.account.id)

    # Character selection alone sends no inventory list: entering the world does.
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, packets} = TestClient.collect(client, 800)

    hold(client, fn _client ->
      evidence = %{
        rows: rows(ctx.account.id),
        ledger: new_transactions(ctx.account.id, before_ids),
        currencies: AccountCurrencies.balances(ctx.account.id),
        lists: for({:server_account_items, payload} <- packets, do: account_items(payload))
      }

      assert evidence.rows == before_rows,
             "a login consumed a row that is not pure currency\n#{inspect(evidence, pretty: true)}"

      assert evidence.rows == [
               {ordinary.id, ordinary_row},
               {entitlement.id, 3},
               {ambiguous.id, ambiguous_row},
               {gated.id, gated_row}
             ],
             "the account inventory changed at login\n#{inspect(evidence, pretty: true)}"

      assert evidence.ledger == [],
             "a login wrote a ledger row for a row it must not convert\n" <>
               inspect(evidence, pretty: true)

      assert evidence.currencies == before_balances,
             "a login credited a currency for a row it must not convert\n" <>
               inspect(evidence, pretty: true)

      assert evidence.lists != [],
             "entering the world sent no account inventory list\n" <>
               inspect(evidence, pretty: true)

      assert Enum.any?(evidence.lists, fn listed -> {ordinary.id, ordinary_row} in listed end),
             "the world's account inventory list does not hold the surviving ordinary row\n" <>
               inspect(evidence, pretty: true)
    end)
  end

  # A currency at the column's maximum: the credit is refused, the row survives with its id and
  # binding, the ledger keeps what it had, and the login goes on with the true balance.
  test "a conversion refused at the maximum balance keeps the row, its id and the ledger", ctx do
    use_retail_catalog()

    max_balance = 9_223_372_036_854_775_807

    assert {:ok, ^max_balance} =
             AccountCurrencies.set(ctx.account.id, @service_token, max_balance, "test")

    {:ok, pack} =
      AccountItems.add(ctx.account.id, hd(@service_token_rows), character_id: ctx.character.id)

    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id

    subscribe_currency_events()
    client = log_in(ctx)

    hold(client, fn client ->
      row_now = AccountItems.get(ctx.account.id, pack.id)

      evidence = %{
        snapshots: snapshots_in(client.inbox),
        granted: grants_of(client.inbox, @service_token),
        durable: AccountCurrencies.balance(ctx.account.id, @service_token),
        row: row_now,
        ledger: new_transactions(ctx.account.id, before_ids)
      }

      # The login went on: the snapshot is there, at the true (maximum) balance.
      assert evidence.snapshots == [%{@service_token => max_balance}],
             "a refused conversion did not leave the login's true balance\n" <>
               inspect(evidence, pretty: true)

      assert evidence.durable == max_balance

      assert evidence.granted == [],
             "a refused conversion sent a currency grant\n#{inspect(evidence, pretty: true)}"

      # Nothing of the conversion survived: no ledger row, and the row is still there with its id
      # and its binding.
      assert evidence.ledger == [],
             "a refused conversion left a ledger row\n#{inspect(evidence, pretty: true)}"

      assert evidence.row != nil and evidence.row.id == pack.id,
             "a refused conversion removed the row\n#{inspect(evidence, pretty: true)}"

      assert evidence.row.account_item_id == hd(@service_token_rows)

      assert evidence.row.character_id == ctx.character.id,
             "a refused conversion changed the row's binding\n#{inspect(evidence, pretty: true)}"

      # And no stream event for the credit the rollback threw away: the delivery rolled back, so
      # its event was never emitted, and the login's snapshot above is already read.
      refute_received {:currency_event, _event}
    end)
  end

  # A row delivered by a Take earlier must not be converted again at the next login: the row is
  # gone, so there is nothing to credit, and the balance stays what the Take made it.
  test "a row taken before login is not credited again at the list", ctx do
    use_retail_catalog()

    {:ok, pack} = AccountItems.add(ctx.account.id, hd(@service_token_rows))

    ctx_with_character = %{
      account_id: ctx.account.id,
      character_id: ctx.character.id,
      character: ctx.character
    }

    {_packets, _effects} = BezgelorWorld.Account.Items.take(ctx_with_character, pack.id)
    assert AccountItems.get(ctx.account.id, pack.id) == nil

    taken_balance = AccountCurrencies.balance(ctx.account.id, @service_token)
    assert taken_balance == 30
    before_ids = for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200), do: t.id

    client = log_in(ctx)

    hold(client, fn client ->
      evidence = %{
        snapshots: snapshots_in(client.inbox),
        durable: AccountCurrencies.balance(ctx.account.id, @service_token),
        fresh: new_transactions(ctx.account.id, before_ids)
      }

      assert evidence.snapshots == [%{@service_token => 30}],
             "a login after a Take did not show the Take's balance\n" <>
               inspect(evidence, pretty: true)

      assert evidence.durable == 30

      assert evidence.fresh == [],
             "a login after a Take credited the same currency again\n" <>
               inspect(evidence, pretty: true)
    end)
  end

  # A pending row is a claim, not the login's: the character list must not deliver it. Which is
  # checked here so a later character list cannot quietly turn a pending gift into a balance.
  test "a pending currency row is not delivered by the character list", ctx do
    use_retail_catalog()

    {:ok, pending} =
      AccountItems.add_pending(ctx.account.id, @rename_row,
        transaction_id: "pending-conv-#{System.unique_integer([:positive])}"
      )

    client = log_in(ctx)

    hold(client, fn client ->
      evidence = %{
        snapshots: snapshots_in(client.inbox),
        durable: AccountCurrencies.balance(ctx.account.id, @name_change),
        pending: AccountItems.pending(ctx.account.id),
        rows: rows(ctx.account.id)
      }

      # The pending row is neither credited nor moved into the inventory by the list.
      assert evidence.pending |> Enum.map(& &1.id) == [pending.id],
             "the character list delivered a pending row\n#{inspect(evidence, pretty: true)}"

      assert evidence.snapshots == [%{}],
             "the character list credited a pending row\n#{inspect(evidence, pretty: true)}"

      assert evidence.durable == 0
      assert evidence.rows == []
    end)
  end

  # A failure in one row's delivery costs neither the character list nor what was credited before
  # it: the ledger refuses the second row's credit for real, by a constraint of this test's
  # transaction.
  test "a delivery that raises keeps its row and the character list still arrives", ctx do
    {:ok, first} = AccountItems.add(ctx.account.id, hd(@service_token_rows))
    {:ok, second} = AccountItems.add(ctx.account.id, @rename_row)
    {:ok, third} = AccountItems.add(ctx.account.id, Enum.at(@service_token_rows, 1))

    BezgelorDb.Repo.query!(
      "ALTER TABLE account_currency_transactions ADD CONSTRAINT test_refuses_rename " <>
        "CHECK (NOT (currency_id = #{@name_change} AND reason = 'account_item_login')) NOT VALID"
    )

    # log_in/1 waits for the character list: a login that broke would fail here.
    {client, log} = ExUnit.CaptureLog.with_log(fn -> log_in(ctx) end)

    hold(client, fn client ->
      assert first_snapshot(client.inbox) == %{@service_token => 30}
      assert AccountCurrencies.balances(ctx.account.id) == %{@service_token => 30}

      # The first row is credited; the refused one and the one after it are as they were.
      assert AccountItems.get(ctx.account.id, first.id) == nil

      assert rows(ctx.account.id) == [
               {second.id, @rename_row},
               {third.id, Enum.at(@service_token_rows, 1)}
             ]

      assert [%{delta: 30, balance: 30, reason: "account_item_login"}] =
               AccountCurrencies.transactions(ctx.account.id)

      failures = for line <- String.split(log, "\n"), line =~ "login conversion failed", do: line
      assert [failure] = failures
      assert failure =~ "row #{second.id} "

      # What refused the credit is gone: the next list delivers both rows, each once.
      BezgelorDb.Repo.query!(
        "ALTER TABLE account_currency_transactions DROP CONSTRAINT test_refuses_rename"
      )

      client = client |> TestClient.clear() |> barrier()

      assert snapshots_in(client.inbox) == [%{@service_token => 170, @name_change => 1}]
      assert rows(ctx.account.id) == []

      TestClient.clear(client) |> barrier()

      assert AccountCurrencies.balances(ctx.account.id) == %{
               @service_token => 170,
               @name_change => 1
             }

      assert length(AccountCurrencies.transactions(ctx.account.id)) == 3
    end)
  end

  # The same for the step before any row: an AccountItem entry the plan cannot read.
  test "a plan that raises changes nothing and the character list still arrives", ctx do
    [broken_row, sound_row | _] = @service_token_rows
    {:ok, broken} = AccountItems.add(ctx.account.id, broken_row)
    {:ok, sound} = AccountItems.add(ctx.account.id, sound_row)

    on_exit(patch_account_items(%{broken_row => %{}}))
    :ets.insert(:bezgelor_data_account_items, {broken_row, :malformed})

    {client, log} = ExUnit.CaptureLog.with_log(fn -> log_in(ctx) end)

    hold(client, fn client ->
      assert first_snapshot(client.inbox) == %{}
      assert log =~ "login conversion failed at the plan"
      assert rows(ctx.account.id) == [{broken.id, broken_row}, {sound.id, sound_row}]
      assert AccountCurrencies.transactions(ctx.account.id) == []
    end)
  end

  # Row 2146 (30 service tokens) is in no offer of retail's catalog: the AccountItem table's row
  # says what it grants, at the list and at a claim.
  test "a currency row that no offer names is delivered, owned or claimed", ctx do
    use_retail_catalog()
    unsold_row = 2146

    refute Enum.any?(Catalog.offers(), fn offer ->
             Enum.any?(offer.items, &(&1.account_item_id == unsold_row))
           end),
           "an offer names row #{unsold_row}, so it does not exercise the rule"

    {:ok, _owned} = AccountItems.add(ctx.account.id, unsold_row)
    transaction_id = "pending-unsold-#{System.unique_integer([:positive])}"

    {:ok, _pending} =
      AccountItems.add_pending(ctx.account.id, unsold_row, transaction_id: transaction_id)

    client = log_in(ctx)

    hold(client, fn client ->
      assert first_snapshot(client.inbox) == %{@service_token => 30}
      assert rows(ctx.account.id) == []

      client =
        client
        |> TestClient.clear()
        |> TestClient.send_packet(
          :client_pending_account_item_claim,
          claim_packet(transaction_id)
        )

      {client, _result} = TestClient.expect(client, :server_account_operation_result)

      assert [{:server_pending_account_item_remove, _}, {:server_account_currency_grant, _}] =
               claim_answer(client)

      assert AccountCurrencies.balance(ctx.account.id, @service_token) == 60
      assert rows(ctx.account.id) == []
      assert AccountItems.pending(ctx.account.id) == []
    end)
  end

  # One list converts at most 100 rows and sends at most 100 pending items, the oldest of each.
  test "a list converts the 100 oldest rows and sends the 100 oldest pending items", ctx do
    # One service token.
    single_row = 161

    ids =
      for _ <- 1..103 do
        {:ok, row} = AccountItems.add(ctx.account.id, single_row)
        row.id
      end

    pending =
      for n <- 1..103 do
        {:ok, row} =
          AccountItems.add_pending(ctx.account.id, 190,
            transaction_id: "pending-many-#{n}-#{System.unique_integer([:positive])}"
          )

        row.transaction_id
      end

    client = log_in(ctx)

    hold(client, fn client ->
      assert first_snapshot(client.inbox) == %{@service_token => 100}
      assert Enum.map(rows(ctx.account.id), &elem(&1, 0)) == Enum.drop(ids, 100)

      assert [sent] =
               for(
                 {:server_pending_account_items_add, payload} <- client.inbox,
                 do: pending_items(payload)
               )

      assert Enum.map(sent, & &1.transaction_id) == Enum.take(pending, 100)

      # The next list converts the rest, and the one after it nothing.
      client = client |> TestClient.clear() |> barrier()
      assert snapshots_in(client.inbox) == [%{@service_token => 103}]
      assert rows(ctx.account.id) == []

      client = client |> TestClient.clear() |> barrier()
      assert snapshots_in(client.inbox) == [%{@service_token => 103}]

      converted =
        for t <- AccountCurrencies.transactions(ctx.account.id, limit: 200),
            do: t.details["row_id"]

      assert Enum.sort(converted) == ids
    end)
  end

  test "the account inventory decoder reads every row of a list, none or many" do
    empty = %ServerAccountItems{items: []}
    {:ok, writer} = ServerAccountItems.write(empty, PacketWriter.new())
    assert account_items(PacketWriter.to_binary(writer)) == []

    # The client's own layout, row after row, with the fields our writer fills with zeros set to
    # different values: a decoder that skipped a field of a row would read the next row wrong.
    items = [
      {7, 165, 0b10101, 1, 3, 42},
      {9_000_000_001, 249, 0b00000, 0, 0, 0},
      {3, 250, 0b11111, 1, 12, 9_000_000_002}
    ]

    writer =
      Enum.reduce(items, bits(PacketWriter.new(), 3, 32), fn
        {id, account_item_id, unused5, unused1, realm, character_id}, writer ->
          writer
          |> PacketWriter.write_bits(id, 64)
          |> PacketWriter.write_bits(account_item_id, 32)
          |> PacketWriter.write_bits(unused5, 5)
          |> PacketWriter.write_bits(unused1, 1)
          |> PacketWriter.write_bits(realm, 14)
          |> PacketWriter.write_bits(character_id, 64)
      end)

    payload = PacketWriter.to_binary(writer)
    # The count and three full 180-bit rows: a decoder that stops after the first 96 bits of a row
    # would find the next row's id where this row's identity is.
    assert byte_size(payload) == div(32 + 3 * 180 + 7, 8)
    assert account_items(payload) == Enum.map(items, &{elem(&1, 0), elem(&1, 1)})

    # And what the server writes decodes to what it was given.
    written = [
      %{id: 7, account_item_id: 165, character_id: 0, realm_id: 0},
      %{id: 9_000_000_001, account_item_id: @rename_row, character_id: 42, realm_id: 1},
      %{id: 3, account_item_id: 249, character_id: 0, realm_id: 0}
    ]

    {:ok, writer} =
      ServerAccountItems.write(%ServerAccountItems{items: written}, PacketWriter.new())

    assert account_items(PacketWriter.to_binary(writer)) ==
             Enum.map(written, &{&1.id, &1.account_item_id})
  end

  # The live store sells retail's offers; the suite runs on the designed catalog. The catalog is one
  # shared term (`:persistent_term`), so the previous setting is kept as it was (also when there was
  # none) and put back after the test, with the catalog rebuilt on both paths.
  defp use_retail_catalog do
    previous = Application.fetch_env(:bezgelor_world, :storefront_catalog)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :storefront_catalog, value)
        :error -> Application.delete_env(:bezgelor_world, :storefront_catalog)
      end

      Catalog.reload()
    end)

    Application.put_env(:bezgelor_world, :storefront_catalog, :retail)
    Catalog.reload()
    :ok
  end

  # Close a client whether the block passes or fails (a failed assertion would otherwise leave the
  # socket to the listener's shutdown).
  defp hold(client, fun) do
    try do
      fun.(client)
    after
      TestClient.close(client)
    end
  end

  # Ask for the character list again and read its answer: every message the server handled before it
  # has replied, and what it sent with its own reply is read.
  defp barrier(client) do
    client = TestClient.send_packet(client, :client_character_list, <<>>)
    {client, _} = TestClient.expect(client, :server_character_list)
    {client, _} = TestClient.collect(client, 300)
    client
  end

  defp grants(packets),
    do: for({:server_account_currency_grant, payload} <- packets, do: fields(payload, [5, 64]))

  # The balance of one currency as the client is told it: the ServerAccountCurrencies list at the
  # character list, then any grant after it (the last one wins); nil when it is told neither.
  defp told_balance(packets, currency) do
    Enum.reduce(packets, nil, fn
      {:server_account_currencies, payload}, acc ->
        Map.get(currency_set(payload), currency, acc)

      # The set's own name stays accepted: the atom the packet module writes is its alias.
      {:server_account_currency_set, payload}, acc ->
        Map.get(currency_set(payload), currency, acc)

      {:server_account_currency_grant, payload}, acc ->
        case fields(payload, [5, 64]) do
          [^currency, amount] -> amount
          _ -> acc
        end

      _other, acc ->
        acc
    end)
  end

  # The balance the first ServerAccountCurrencies list that names the currency carries: the snapshot
  # the client starts from at the character list; nil when the list does not name it.
  defp set_balance(packets, currency) do
    Enum.find_value(packets, fn
      {opcode, payload}
      when opcode in [:server_account_currencies, :server_account_currency_set] ->
        Map.get(currency_set(payload), currency)

      _other ->
        nil
    end)
  end

  # ServerAccountCurrencies (ServerAccountCurrencySet): a u32 count, then each currency's type
  # (5 bits) and amount (64 bits).
  defp currency_set(payload) do
    reader = PacketReader.new(payload)
    {:ok, count, reader} = PacketReader.read_bits(reader, 32)

    {pairs, _reader} =
      Enum.map_reduce(Enum.to_list(0..(count - 1)//1), reader, fn _, r ->
        {:ok, type, r} = PacketReader.read_bits(r, 5)
        {:ok, amount, r} = PacketReader.read_bits(r, 64)
        {{type, amount}, r}
      end)

    Map.new(pairs)
  end

  # Everything a failure of a purchase case has to show: what the wire said (`before` is what
  # arrived before the result, in order; `after` is what followed it, a suffix that shared the
  # result's read and the barrier's packets), the rows, and the ledger rows the purchase made
  # (`before_ids`: the fixture's own rows, left out). No client identifiers or pending rows are
  # kept.
  defp purchase_evidence(ctx, before, after_packets, result, price, before_ids) do
    fresh = new_transactions(ctx.account.id, before_ids)

    %{
      result: fields(result, [1, 5]),
      grants: grants(before),
      grants_after: grants(after_packets),
      name_change_grants: grants_of(before, @name_change),
      name_change_after_result: grants_of(after_packets, @name_change),
      rows: rows(ctx.account.id),
      rename_adds: Enum.count(before ++ after_packets, &rename_add?/1),
      rename_in_lists: length(rename_lists(before ++ after_packets)),
      price_debits:
        for(t <- fresh, t.currency_id == @protobucks and t.delta == -price, do: t.delta),
      name_change_credits:
        for(t <- fresh, t.currency_id == @name_change and t.delta > 0, do: t.delta),
      name_change_reasons:
        for(t <- fresh, t.currency_id == @name_change and t.delta > 0, do: t.reason),
      packets: Enum.map(before ++ after_packets, &elem(&1, 0))
    }
  end

  # The ledger rows an account made since the fixture's own (`before_ids`), newest first.
  defp new_transactions(account_id, before_ids) do
    for t <- AccountCurrencies.transactions(account_id, limit: 200), t.id not in before_ids, do: t
  end

  # Every balance grant of one currency in a packet list, filtered by the currency's type alone:
  # the list of amounts, so one for a well-formed purchase and none for a stale or extra grant.
  defp grants_of(packets, currency) do
    for {:server_account_currency_grant, payload} <- packets,
        [type, amount] = fields(payload, [5, 64]),
        type == currency,
        do: amount
  end

  # A ServerAccountItemAdd carries one row, without the list's count.
  defp rename_add?({:server_account_item_add, payload}) do
    case account_item_row(payload) do
      {:ok, {_id, account_item_id}} ->
        account_item_id == @rename_row

      :error ->
        flunk("a ServerAccountItemAdd of #{byte_size(payload)} bytes is not one 180-bit row")
    end
  end

  defp rename_add?(_packet), do: false

  # An account item add for the given AccountItem row (a ServerAccountItemAdd carries one row).
  defp token_row_add?({:server_account_item_add, payload}, row_id) do
    case account_item_row(payload) do
      {:ok, {_id, account_item_id}} -> account_item_id == row_id
      :error -> false
    end
  end

  defp token_row_add?(_packet, _row_id), do: false

  # The packets in the inbox that arrived before the purchase result, in arrival order, and the
  # inbox left after taking them out. The result's place comes from the arrivals, so packets in
  # the same TCP chunk before and after it keep their order (identical timestamps included).
  # `expect/2` already removed the result itself from the inbox, and the inbox prefix has to name
  # the opcodes the arrivals do.
  defp packets_before_result(client, arrivals) do
    index =
      Enum.find_index(arrivals, &match?({:server_store_purchase_offer_result, _}, &1)) ||
        flunk("no purchase result in the arrivals: #{inspect(Enum.map(arrivals, &elem(&1, 0)))}")

    {before, rest} = Enum.split(client.inbox, index)

    assert Enum.map(before, &elem(&1, 0)) ==
             arrivals |> Enum.take(index) |> Enum.map(&elem(&1, 0)),
           "the inbox before the result does not keep the arrivals' order"

    assert Enum.all?(before, fn {opcode, _} -> opcode != :server_store_purchase_offer_result end),
           "another purchase result arrived before the first one in the arrivals"

    {before, rest}
  end

  # The account inventory rows of an account, as {row id, AccountItem id}.
  defp rows(account_id),
    do: for(row <- AccountItems.list(account_id), do: {row.id, row.account_item_id})

  # Every ServerAccountCurrencies snapshot in a packet list, in arrival order, as a currency map.
  defp snapshots_in(packets) do
    for {opcode, payload} <- packets,
        opcode in [:server_account_currencies, :server_account_currency_set],
        do: currency_set(payload)
  end

  # Listen to the economy stream's currency events for this process, from now on: the login
  # conversion emits one through `BezgelorWorld.EconomyEvents.account_currency/5`.
  defp subscribe_currency_events do
    test = self()
    id = "store-session-currency-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      Bezgelor.Events.Taxonomy.telemetry_event(:currency_changed),
      fn _event, _measurements, metadata, _ -> send(test, {:currency_event, metadata}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
    :ok
  end

  # The first ServerAccountCurrencies snapshot in a packet list: the balances the character list
  # told the client before anything else, and before any later list or grant (a snapshot that does
  # not name the currency is still the snapshot: it says the account does not hold it).
  defp first_snapshot(packets) do
    case snapshots_in(packets) do
      [first | _later] -> first
      [] -> nil
    end
  end

  # Patch AccountItem rows for the duration of a test: a prune that makes a catalog component
  # non-currency (it also grants an item) or prerequisite-gated. The rows are taken from the loaded
  # table and put back on exit, so the catalogue itself is untouched.
  defp patch_account_items(patches) do
    before = for {id, _fields} <- patches, do: {id, Store.get_account_item(id)}

    for {id, fields} <- patches do
      case Store.get_account_item(id) do
        {:ok, entry} -> :ets.insert(:bezgelor_data_account_items, {id, Map.merge(entry, fields)})
        :error -> :ok
      end
    end

    fn ->
      for {id, previous} <- before do
        case previous do
          {:ok, entry} -> :ets.insert(:bezgelor_data_account_items, {id, entry})
          :error -> :ets.delete(:bezgelor_data_account_items, id)
        end
      end
    end
  end

  # -- pending items ------------------------------------------------------------------

  # The opcodes a claim answers with. In the world the zone sends its own packets (an entity
  # destroy, say) between them, so a claim's answer is read from the inbox filtered to these.
  @claim_opcodes [
    :server_pending_account_item_remove,
    :server_account_currency_grant,
    :server_account_item_add
  ]

  defp claim_answer(client),
    do: for({opcode, payload} <- client.inbox, opcode in @claim_opcodes, do: {opcode, payload})

  # A ClientPendingAccountItemClaim: one wide string, the transaction id.
  defp claim_packet(transaction_id) do
    PacketWriter.new()
    |> PacketWriter.write_wide_string(transaction_id)
    |> PacketWriter.to_binary()
  end

  # ServerPendingAccountItemsAdd, read as the client reads it: a u32 count, then each entry's
  # fields with no alignment between them - PendingItemGroupId u64, AccountItemId u32, u64
  # unused, TransactionId (wide string), u32 unused, Identity, u64 unused, 5 flag bits
  # (7 giftable, 6 not), u64 unused, Identity. Every field is read, so the next entry starts
  # where the client's parser starts it.
  defp pending_items(payload) do
    reader = PacketReader.new(payload)
    {:ok, count, reader} = PacketReader.read_bits(reader, 32)

    {items, _reader} =
      Enum.map_reduce(Enum.to_list(0..(count - 1)//1), reader, fn _, r ->
        {:ok, item, r} = read_pending_item(r)
        {item, r}
      end)

    items
  end

  defp read_pending_item(reader) do
    with {:ok, group_id, r} <- PacketReader.read_bits(reader, 64),
         {:ok, account_item_id, r} <- PacketReader.read_bits(r, 32),
         {:ok, _unused, r} <- PacketReader.read_bits(r, 64),
         {:ok, transaction_id, r} <- PacketReader.read_wide_string(r),
         {:ok, _unused, r} <- PacketReader.read_bits(r, 32),
         {:ok, _identity, r} <- read_pending_identity(r),
         {:ok, _unused, r} <- PacketReader.read_bits(r, 64),
         {:ok, flags, r} <- PacketReader.read_bits(r, 5),
         {:ok, _unused, r} <- PacketReader.read_bits(r, 64),
         {:ok, _identity, r} <- read_pending_identity(r) do
      {:ok,
       %{
         group_id: group_id,
         account_item_id: account_item_id,
         transaction_id: transaction_id,
         giftable: flags == 7
       }, r}
    end
  end

  # An AccountIdentity: realm 14 bits, character u64.
  defp read_pending_identity(reader) do
    with {:ok, realm, r} <- PacketReader.read_bits(reader, 14),
         {:ok, character_id, r} <- PacketReader.read_bits(r, 64) do
      {:ok, {realm, character_id}, r}
    end
  end

  # The account inventory rows that still hold a rename token: for such a token is one a player
  # could take, so none may survive the delivery.
  defp rename_rows(account_id),
    do: for({id, @rename_row} <- rows(account_id), do: {id, @rename_row})

  # The account inventory lists that still hold a rename token row.
  defp rename_lists(packets) do
    for {:server_account_items, payload} <- packets,
        {_id, @rename_row} <- account_items(payload),
        do: payload
  end

  defp gm_audit(account_id) do
    import Ecto.Query

    BezgelorDb.Repo.all(
      from(a in BezgelorDb.Schema.AdminAuditLog,
        where: a.admin_account_id == ^account_id,
        order_by: a.id
      )
    )
  end
end
