defmodule BezgelorWorld.E2E.MarketplaceSessionTest do
  @moduledoc """
  The commodity exchange and the auction house end to end with two headless
  clients (two accounts) in Thayd, through the real world listener. Every
  packet either client receives is checked by the real client's parser (the
  oracle).

    * the auction house: Alpha lists a weapon, Beta searches and buys it out;
      the item and the proceeds come by mail, both are told;
    * the commodity exchange: Alpha posts a sell order for 10 crafting
      materials, Beta's buy order fills part of it, then the rest; a cancel.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.{Accounts, Characters, MarketLedger, Marketplace, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  # The auctioneer (45058) and the Commodities Broker (45060) stand together on Thayd's market square.
  @position {4030.0, -842.4, -1831.0}
  @auctioneer 45_058
  @broker 45_060
  # 50873 is a level 5 weapon without the bind-on-pickup bit 0x08 (Item2 bind_flags 16), as in
  # marketplace_test.exs. 13176, the weapon this test used before, carries 0x08 and the auction
  # house refuses it (Trade.Rules.soulbound?/2).
  @weapon 50_873
  # Major Potion of Vision: stacks to 99.
  @material 11_531
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  # InteractionType
  @commodity_window 0x4B
  @auction_window 0x4C

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_marketplace_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_marketplace_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_marketplace_listener)}
  end

  defp player(prefix) do
    email = "market#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    suffix = System.unique_integer([:positive]) |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()
    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 10,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 21,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, _} = DbInventory.modify_currency(character.id, :gold, 100_000)
    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<21::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 300_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  defp unit(creature_id) do
    Instance.creatures_in_range({51, 1}, @position, 40.0)
    |> Enum.find(&(&1.entity.creature_id == creature_id))
    |> case do
      nil -> flunk("creature #{creature_id} is not spawned near the market square")
      creature -> creature.entity.guid
    end
  end

  # -- packets we send ---------------------------------------------------------------------

  defp interact(client, unit_id, type) do
    payload = PacketWriter.new() |> PacketWriter.write_uint32(unit_id) |> PacketWriter.write_bits(type, 7) |> PacketWriter.to_binary()
    TestClient.send_packet(client, :client_entity_interact, payload)
  end

  defp commodity_order(client, item, quantity, price, opts) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_bits(item, 18)
      |> PacketWriter.write_uint32(quantity)
      |> PacketWriter.write_uint64(price)
      |> PacketWriter.write_uint64(price * quantity)
      |> PacketWriter.write_bits(if(Keyword.get(opts, :buy, false), do: 1, else: 0), 1)
      |> PacketWriter.write_bits(if(Keyword.get(opts, :immediate, false), do: 1, else: 0), 1)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_commodity_sell_order_submit, payload)
  end

  defp search(client, item_ids) do
    w =
      PacketWriter.new()
      |> PacketWriter.write_bits(0, 14)
      |> PacketWriter.write_bits(0, 14)
      |> PacketWriter.write_bits(0, 14)
      |> PacketWriter.write_uint32(length(item_ids))

    w = Enum.reduce(item_ids, w, &PacketWriter.write_uint32(&2, &1))

    payload =
      w
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 3)
      |> PacketWriter.write_bits(0, 8)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_auctions_by_filter_request, payload)
  end

  # -- packets we read -----------------------------------------------------------------------

  # ServerCommodityOrderResult -> {result, order id, quantity, cost}
  defp order_result(payload) do
    r = PacketReader.new(payload)
    {:ok, result, r} = PacketReader.read_bits(r, 8)
    {:ok, id, r} = PacketReader.read_uint64(r)
    {:ok, _item, r} = PacketReader.read_bits(r, 18)
    {:ok, quantity, r} = PacketReader.read_uint32(r)
    {:ok, _ppu, r} = PacketReader.read_uint64(r)
    {:ok, _price, r} = PacketReader.read_uint64(r)
    {:ok, _flags, r} = PacketReader.read_bits(r, 2)
    {:ok, _listed, r} = PacketReader.read_uint64(r)
    {:ok, _expires, r} = PacketReader.read_uint64(r)
    {:ok, cost, _r} = PacketReader.read_uint64(r)
    {result, id, quantity, cost}
  end

  # a CommodityOrder (372 bits) -> {id, item, quantity, price per unit}
  defp read_order(r) do
    {:ok, id, r} = PacketReader.read_uint64(r)
    {:ok, item, r} = PacketReader.read_bits(r, 18)
    {:ok, quantity, r} = PacketReader.read_uint32(r)
    {:ok, ppu, r} = PacketReader.read_uint64(r)
    {:ok, _price, r} = PacketReader.read_uint64(r)
    {:ok, _flags, r} = PacketReader.read_bits(r, 2)
    {:ok, _listed, r} = PacketReader.read_uint64(r)
    {:ok, _expires, r} = PacketReader.read_uint64(r)
    {{id, item, quantity, ppu}, r}
  end

  # an AuctionInfo -> %{id, owner, min_bid, buyout, current_bid, top, seconds, item, quantity}
  defp read_auction(r) do
    {:ok, id, r} = PacketReader.read_uint64(r)
    {:ok, owner, r} = PacketReader.read_uint64(r)
    {:ok, min_bid, r} = PacketReader.read_uint64(r)
    {:ok, buyout, r} = PacketReader.read_uint64(r)
    {:ok, current, r} = PacketReader.read_uint64(r)
    {:ok, top, r} = PacketReader.read_uint64(r)
    {:ok, seconds, r} = PacketReader.read_uint64(r)
    {:ok, item, r} = PacketReader.read_bits(r, 18)
    {:ok, quantity, r} = PacketReader.read_uint32(r)
    {:ok, _world, r} = PacketReader.read_bits(r, 18)
    {:ok, extra, r} = PacketReader.read_bits(r, 3)
    {_, r} = Enum.map_reduce(List.duplicate(nil, extra), r, fn _, r -> {:ok, v, r} = PacketReader.read_uint32(r); {v, r} end)
    {:ok, _circuit, r} = PacketReader.read_uint64(r)
    {:ok, _glyph, r} = PacketReader.read_uint32(r)
    {:ok, _threshold, r} = PacketReader.read_uint64(r)
    {:ok, _unknown, r} = PacketReader.read_uint32(r)

    {%{id: id, owner: owner, min_bid: min_bid, buyout: buyout, current_bid: current, top: top, seconds: seconds, item: item, quantity: quantity}, r}
  end

  # ServerAuctionPostResult / ServerAuctionBidResult -> {result, auction}
  defp result_and_auction(payload) do
    r = PacketReader.new(payload)
    {:ok, result, r} = PacketReader.read_bits(r, 8)
    {auction, _r} = read_auction(r)
    {result, auction}
  end

  defp search_results(payload) do
    r = PacketReader.new(payload)
    {:ok, total, r} = PacketReader.read_uint32(r)
    {:ok, page, r} = PacketReader.read_uint32(r)
    {:ok, count, r} = PacketReader.read_uint32(r)

    {auctions, _} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r -> read_auction(r) end)

    {total, page, auctions}
  end

  # the first attachment of the first mail in a ServerMailAvailable: {subject, credits, [{item, count}]}
  defp mail_summary(payload) do
    r = PacketReader.new(payload)
    {:ok, _new, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_uint32(r)
    true = count >= 1
    {:ok, _id, r} = PacketReader.read_uint64(r)
    {:ok, _type, r} = PacketReader.read_bits(r, 32)
    {:ok, _content, r} = PacketReader.read_bits(r, 14)
    {:ok, subject, r} = PacketReader.read_wide_string(r)
    {:ok, _message, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 21)
    {:ok, _, r} = PacketReader.read_bits(r, 21)
    {:ok, _creature, r} = PacketReader.read_bits(r, 18)
    {:ok, _, r} = PacketReader.read_bits(r, 4)
    {:ok, credits, r} = PacketReader.read_uint64(r)
    {:ok, _cod, r} = PacketReader.read_uint64(r)
    {:ok, _days, r} = PacketReader.read_float32(r)
    {:ok, _flags, r} = PacketReader.read_bits(r, 32)
    {:ok, _realm, r} = PacketReader.read_bits(r, 14)
    {:ok, _sender, r} = PacketReader.read_uint64(r)
    {:ok, n, r} = PacketReader.read_uint32(r)

    {attachments, _r} =
      Enum.map_reduce(List.duplicate(nil, n), r, fn _, r ->
        {:ok, item, r} = PacketReader.read_bits(r, 18)
        {:ok, stack, r} = PacketReader.read_uint32(r)
        {:ok, _charges, r} = PacketReader.read_uint32(r)
        {:ok, _, r} = PacketReader.read_uint64(r)
        {:ok, _, r} = PacketReader.read_uint32(r)
        {:ok, _, r} = PacketReader.read_uint64(r)
        {:ok, _, r} = PacketReader.read_bits(r, 18)
        {:ok, _, r} = PacketReader.read_bytes(r, 20 + 32)
        {{item, stack}, r}
      end)

    {subject, credits, attachments}
  end

  # ServerCombatReward: the stat (credits are 0) and the new value
  defp purse(payload) do
    r = PacketReader.new(payload)
    {:ok, 0, r} = PacketReader.read_bits(r, 5)
    {:ok, value, _r} = PacketReader.read_uint64(r)
    value
  end

  # ServerAuctionCancelResult -> {auction, result}
  defp cancel_result(payload) do
    {auction, r} = read_auction(PacketReader.new(payload))
    {:ok, result, _r} = PacketReader.read_bits(r, 8)
    {auction, result}
  end

  test "the auction house: list, search, buy out; the commodity exchange: sell, partial fill, fill, cancel", %{port: port} do
    alpha = player("Alpha")
    beta = player("Beta")
    {:ok, [sword]} = DbInventory.add_item(alpha.character.id, @weapon, 1, %{max_stack: 1})
    {:ok, [_mats]} = DbInventory.add_item(alpha.character.id, @material, 30, %{max_stack: 99})
    credits_start = MarketLedger.credits()

    a = enter(port, alpha)
    b = enter(port, beta)

    auctioneer = unit(@auctioneer)
    broker = unit(@broker)

    # ===================== the auction house =====================
    beta_id = beta.character.id
    a = a |> interact(auctioneer, @auction_window) |> TestClient.send_packet(:client_request_owned_item_auctions, <<>>)
    {a, owned} = TestClient.expect(a, :server_owned_item_auctions)
    assert <<0::little-32, _::bits>> = owned

    list = PacketWriter.new() |> PacketWriter.write_uint64(sword.id) |> PacketWriter.write_uint64(2_000) |> PacketWriter.write_uint64(9_000) |> PacketWriter.to_binary()
    a = TestClient.send_packet(a, :client_auction_sell_order_submit, list)
    {a, _} = TestClient.expect(a, :server_item_delete)
    {a, fee_purse} = TestClient.expect(a, :server_combat_reward)
    {a, posted} = TestClient.expect(a, :server_auction_post_result)
    assert {0, %{id: auction_id, min_bid: 2_000, buyout: 9_000, item: @weapon, quantity: 1, owner: owner, seconds: seconds}} = result_and_auction(posted)
    assert owner == alpha.character.id
    assert seconds > 600_000
    assert purse(fee_purse) < 100_000 and purse(fee_purse) > 99_000
    assert DbInventory.get_items(alpha.character.id, :bag) |> Enum.map(& &1.item_id) == [@material]

    # Beta searches the house and finds it
    b = b |> interact(auctioneer, @auction_window) |> search([@weapon])
    {b, found} = TestClient.expect(b, :server_auction_search_results)
    assert {1, 0, [%{id: ^auction_id, item: @weapon}]} = search_results(found)

    # a bid first: Alpha (the seller) hears of it
    bid = fn client, amount ->
      payload = PacketWriter.new() |> PacketWriter.write_bits(@weapon, 18) |> PacketWriter.write_uint64(auction_id) |> PacketWriter.write_uint64(amount) |> PacketWriter.to_binary()
      TestClient.send_packet(client, :client_auction_buy_order_submit, payload)
    end

    b = bid.(b, 2_500)
    {b, bid_ok} = TestClient.expect(b, :server_auction_bid_result)
    assert {0, %{current_bid: 2_500, top: top}} = result_and_auction(bid_ok)
    assert top == beta.character.id
    {a, bid_posted} = TestClient.expect(a, :server_auction_bid_posted)
    assert {%{id: ^auction_id, current_bid: 2_500}, _} = read_auction(PacketReader.new(bid_posted))

    # the seller cannot cancel a listing with a bid
    cancel = PacketWriter.new() |> PacketWriter.write_bits(@weapon, 18) |> PacketWriter.write_uint64(auction_id) |> PacketWriter.to_binary()
    a = TestClient.send_packet(a, :client_auction_cancel, cancel)
    {a, refused} = TestClient.expect(a, :server_auction_cancel_result)
    # AlreadyHasBid (0x64)
    assert {%{id: ^auction_id}, 0x64} = cancel_result(refused)

    # Beta buys it out: the bid comes back into the price
    b = bid.(b, 9_000)
    {b, bought} = TestClient.expect(b, :server_auction_bid_result)
    assert {0, %{current_bid: 9_000}} = result_and_auction(bought)
    {_b, mail_b} = TestClient.expect(b, :server_mail_available)
    assert {"Won: " <> _, 0, [{@weapon, 1}]} = mail_summary(mail_b)

    {a, won} = TestClient.expect(a, :server_auction_won)
    assert {%{id: ^auction_id, current_bid: 9_000, top: ^beta_id}, _} = read_auction(PacketReader.new(won))
    {a, mail_a} = TestClient.expect(a, :server_mail_available)
    # 9 000 less the 12% cut
    assert {"Sold: " <> _, 7_920, []} = mail_summary(mail_a)

    assert Marketplace.get_auction(auction_id).status == :sold
    assert MarketLedger.mailbox(beta.character.id).items == 1
    assert MarketLedger.mailbox(alpha.character.id).credits == 7_920
    assert Marketplace.holdings().credits == 0

    # ===================== the commodity exchange =====================
    a = a |> TestClient.clear() |> interact(broker, @commodity_window)
    b = b |> TestClient.clear() |> interact(broker, @commodity_window)

    a = commodity_order(a, @material, 10, 1_000, [])
    {a, sold_result} = TestClient.expect(a, :server_commodity_order_result)
    assert {0, order_id, 10, 0} = order_result(sold_result)
    assert order_id > 0
    assert DbInventory.get_items(alpha.character.id, :bag) |> Enum.map(& &1.quantity) == [20]

    # Beta looks at the commodity and sees one sell order
    b = TestClient.send_packet(b, :client_request_commodity_info, PacketWriter.new() |> PacketWriter.write_bits(@material, 18) |> PacketWriter.to_binary())
    {b, info} = TestClient.expect(b, :server_commodity_info_results)
    r = PacketReader.new(info)
    {:ok, @material, r} = PacketReader.read_bits(r, 18)
    {:ok, 0, r} = PacketReader.read_uint32(r)
    {:ok, _, r} = PacketReader.read_bytes(r, 24)
    {:ok, 10, r} = PacketReader.read_uint32(r)
    {:ok, <<top1::little-64, _::binary>>, _r} = PacketReader.read_bytes(r, 24)
    assert top1 == 1_000

    # Beta buys 4 of the 10: a partial fill for Alpha
    b = commodity_order(b, @material, 4, 1_000, buy: true)
    {b, bought4} = TestClient.expect(b, :server_commodity_order_result)
    assert {0, 0, 4, tax} = order_result(bought4)
    assert tax == 500
    {a, partial} = TestClient.expect(a, :server_commodity_auction_filled_partial)
    assert {{^order_id, @material, 6, 1_000}, _} = read_order(PacketReader.new(partial))
    {a, proceeds} = TestClient.expect(a, :server_mail_available)
    assert {"Sold: " <> _, 3_520, []} = mail_summary(proceeds)

    # ...and the other 6: the order leaves
    b = commodity_order(b, @material, 6, 1_000, buy: true)
    {_b, _} = TestClient.expect(b, :server_commodity_order_result)
    {a, removed} = TestClient.expect(a, :server_commodity_auction_removed)
    assert {{^order_id, @material, 0, 1_000}, rest} = read_order(PacketReader.new(removed))
    assert {:ok, 2, _} = PacketReader.read_bits(rest, 32)

    assert MarketLedger.mailbox(beta.character.id).items == 1 + 10
    assert Marketplace.get_order(order_id).status == :filled

    # a new order, cancelled
    a = TestClient.clear(a)
    a = commodity_order(a, @material, 5, 5_000, [])
    {a, second} = TestClient.expect(a, :server_commodity_order_result)
    assert {0, second_id, 5, 0} = order_result(second)

    cancel_order = PacketWriter.new() |> PacketWriter.write_uint64(second_id) |> PacketWriter.write_bits(@material, 18) |> PacketWriter.write_bits(0, 1) |> PacketWriter.to_binary()
    a = TestClient.send_packet(a, :client_commodity_order_cancel, cancel_order)
    {a, gone} = TestClient.expect(a, :server_commodity_auction_removed)
    assert {{^second_id, @material, _, 5_000}, rest} = read_order(PacketReader.new(gone))
    assert {:ok, 4, _} = PacketReader.read_bits(rest, 32)
    {_a, mail} = TestClient.expect(a, :server_mail_available)
    assert {"Cancelled: " <> _, 0, [{@material, 5}]} = mail_summary(mail)

    # ===================== the books =====================
    # everything is in a purse, a mail or the (empty) marketplace
    assert Marketplace.holdings().open_orders == 0
    assert Marketplace.holdings().open_auctions == 0

    cuts = Enum.sum(Enum.map(Marketplace.recent_trades(limit: 100), & &1.fee)) + div(9_000 * 12, 100)
    fees = Marketplace.get_auction(auction_id).fee_paid
    taxes = 500 + 500
    assert MarketLedger.credits() + cuts + fees + taxes == credits_start
  end
end
