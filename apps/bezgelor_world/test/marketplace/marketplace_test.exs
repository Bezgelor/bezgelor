defmodule BezgelorWorld.MarketplaceTest do
  @moduledoc """
  The commodity exchange and auction house as a player's connection runs them:
  items leave the bags and credits leave the purse in the order's own
  transaction, what comes back is mailed, other players online are told, the
  numbers come from the client's tables, and everything reaches the event stream.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, except: [ctx: 1, ctx: 2]
  import Ecto.Query, only: [from: 2]

  alias Bezgelor.Events
  alias Bezgelor.Events.Sink.Memory
  alias BezgelorDb.Marketplace, as: Db
  alias BezgelorDb.MarketLedger
  alias BezgelorDb.Repo
  alias BezgelorProtocol.Opcode
  alias BezgelorWorld.{MailFixtures, Marketplace, Runecrafting}
  alias BezgelorWorld.Marketplace.{Rules, Sweeper}

  alias BezgelorProtocol.Packets.World.{
    NetworkItem,
    ServerAuctionBidResult,
    ServerAuctionCancelResult,
    ServerAuctionPostResult,
    ServerAuctionSearchResults,
    ServerCombatReward,
    ServerCommodityAuctionRemoved,
    ServerCommodityInfoResults,
    ServerCommodityOrderResult,
    ServerItemDelete,
    ServerItemStackCountUpdate,
    ServerOwnedCommodityOrders,
    ServerOwnedItemAuctions
  }

  @moduletag :database

  # Item2 15891 stacks to 99 (a crafting material). 50873 is a level 5 weapon without the
  # bind-on-pickup bit 0x08 (Item2 bind_flags 16). 13176, the weapon these tests used before
  # (level 5), carries 0x08 and the auction house refuses it (bez-ckm1).
  @commodity 15_891
  @weapon 50_873

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    Events.flush()
    Memory.clear()
    on_exit(fn -> Application.delete_env(:bezgelor_world, :marketplace_disabled) end)
    {:ok, seller: player("Seller"), buyer: player("Buyer")}
  end

  defp mctx(p, access \\ true) do
    %{
      character_id: p.character.id,
      character_name: p.character.name,
      account_id: p.account.id,
      access?: fn _kind -> access end
    }
  end

  defp order(p, buy?, quantity, price, extra \\ []) do
    Marketplace.place_order(mctx(p), %{
      order_id: 0,
      item_id: Keyword.get(extra, :item, @commodity),
      quantity: quantity,
      price_per_unit: price,
      price: quantity * price,
      buy?: buy?,
      force_immediate?: Keyword.get(extra, :immediate, false),
      listed_at: 0,
      expires_at: 0
    })
  end

  defp list_weapon(s, min_bid, buyout) do
    sword = give(s, @weapon, 1, 1)
    packets = Marketplace.post_auction(mctx(s), %{item_guid: sword.id, min_bid: min_bid, buyout: buyout})
    %ServerAuctionPostResult{result: :ok, auction: %{auction_id: id}} = result(packets, ServerAuctionPostResult)
    id
  end

  defp result(packets, module), do: Enum.find(packets, &match?(%^module{}, &1))

  # Packets the test process was sent as the player's connection: [{opcode, payload}]
  defp received do
    receive do
      {:"$gen_cast", {:send_packet, opcode, payload}} -> [{opcode, payload} | received()]
    after
      50 -> []
    end
  end

  defp opcodes(sent), do: Enum.map(sent, &elem(&1, 0))

  describe "the commodity exchange" do
    test "a sell order takes the items from the bags and the result says so", %{seller: s} do
      give(s, @commodity, 30, 99)
      packets = order(s, false, 20, 1_000)

      assert %ServerCommodityOrderResult{result: :ok, order: %{order_id: id, quantity: 20, price_per_unit: 1_000, buy?: false}, cost: 0} =
               result(packets, ServerCommodityOrderResult)

      assert id > 0
      assert [%ServerItemStackCountUpdate{stack_count: 10, reason: :auction}] = Enum.filter(packets, &match?(%ServerItemStackCountUpdate{}, &1))
      assert [%{quantity: 10}] = bag_items(s)
      assert Db.holdings().items == %{@commodity => 20}
    end

    test "a sell order of a whole stack deletes it", %{seller: s} do
      give(s, @commodity, 99, 99)
      packets = order(s, false, 99, 1_000)
      assert %ServerCommodityOrderResult{result: :ok} = result(packets, ServerCommodityOrderResult)
      assert [%ServerItemDelete{reason: :auction}] = Enum.filter(packets, &match?(%ServerItemDelete{}, &1))
      assert bag_items(s) == []
    end

    test "selling items you do not have, or bound ones, is refused and nothing moves", %{seller: s} do
      give(s, @commodity, 5, 99)
      assert %ServerCommodityOrderResult{result: :not_enough_to_fill_quantity} = result(order(s, false, 6, 1_000), ServerCommodityOrderResult)
      assert [%{quantity: 5}] = bag_items(s)

      [item] = bag_items(s)
      Repo.update_all(from(i in BezgelorDb.Schema.InventoryItem, where: i.id == ^item.id), set: [bound: true])
      assert %ServerCommodityOrderResult{result: :not_enough_to_fill_quantity} = result(order(s, false, 1, 1_000), ServerCommodityOrderResult)
      assert Db.holdings().open_orders == 0
    end

    test "a buy order pays the tax and holds its credits; the purse is updated", %{buyer: b} do
      packets = order(b, true, 10, 1_000)
      assert %ServerCommodityOrderResult{result: :ok, cost: 500} = result(packets, ServerCommodityOrderResult)
      # 10 x 1000 held, 2% of that (200) is less than the 500 minimum
      assert %ServerCombatReward{new_value: 89_500} = result(packets, ServerCombatReward)
      assert credits(b) == 89_500
    end

    test "not enough credits is refused", %{buyer: b} do
      assert %ServerCommodityOrderResult{result: :not_enough_cash} = result(order(b, true, 100, 1_000), ServerCommodityOrderResult)
      assert credits(b) == 100_000
    end

    test "a quantity above the client's maximum, an item that is not a commodity, a closed window", %{buyer: b} do
      assert %ServerCommodityOrderResult{result: :order_too_big} = result(order(b, true, 201, 1), ServerCommodityOrderResult)
      # a bag is not a commodity
      assert %ServerCommodityOrderResult{result: :item_bad_id} = result(order(b, true, 1, 100, item: 12_886), ServerCommodityOrderResult)

      assert %ServerCommodityOrderResult{result: :not_ready} =
               result(
                 Marketplace.place_order(mctx(b, false), %{order_id: 0, item_id: @commodity, quantity: 1, price_per_unit: 100, price: 100, buy?: true, force_immediate?: false, listed_at: 0, expires_at: 0}),
                 ServerCommodityOrderResult
               )

      assert credits(b) == 100_000
    end

    test "absurd 64-bit numbers from a client are refused and the reply still encodes", %{buyer: b} do
      u64 = 18_446_744_073_709_551_615
      [reply] = order(b, true, 200, u64)
      assert %ServerCommodityOrderResult{result: :order_too_big} = reply
      assert {:ok, _} = BezgelorProtocol.Packets.World.ServerCommodityOrderResult.write(reply, BezgelorProtocol.PacketWriter.new())

      [bid] = Marketplace.bid(mctx(b), %{item_id: @weapon, auction_id: 1, amount: u64})
      assert %ServerAuctionBidResult{result: :bid_too_high} = bid
      assert {:ok, _} = ServerAuctionBidResult.write(bid, BezgelorProtocol.PacketWriter.new())

      [bid] = Marketplace.bid(mctx(b), %{item_id: @weapon, auction_id: u64, amount: 5})
      assert %ServerAuctionBidResult{result: :not_found} = bid
      assert {:ok, _} = ServerAuctionBidResult.write(bid, BezgelorProtocol.PacketWriter.new())

      [cancel] = Marketplace.cancel_auction(mctx(b), %{item_id: @weapon, auction_id: u64})
      assert %ServerAuctionCancelResult{result: :not_found} = cancel
      assert credits(b) == 100_000
    end

    test "three orders a side is the free limit", %{buyer: b} do
      for _ <- 1..3, do: assert(%{result: :ok} = result(order(b, true, 1, 100), ServerCommodityOrderResult))
      assert %{result: :too_many_orders} = result(order(b, true, 1, 100), ServerCommodityOrderResult)
    end

    test "a match mails both sides and tells the one online", %{seller: s, buyer: b} do
      give(s, @commodity, 20, 99)
      online(s)
      order(s, false, 20, 1_000)
      received()

      packets = order(b, true, 8, 1_000)
      assert %ServerCommodityOrderResult{result: :ok, order: %{order_id: 0}} = result(packets, ServerCommodityOrderResult)

      # the seller is told 12 are left, and has mail
      sent = received()
      assert Opcode.to_integer(:server_commodity_auction_filled_partial) in Enum.map(opcodes(sent), &Opcode.to_integer/1)
      assert MarketLedger.mailbox(s.character.id).credits == 8_000 - 960
      assert MarketLedger.mailbox(b.character.id).items == 8
    end

    test "a filled order leaves with a Fill removal", %{seller: s, buyer: b} do
      give(s, @commodity, 5, 99)
      online(s)
      order(s, false, 5, 1_000)
      received()
      order(b, true, 5, 1_000)
      assert Opcode.to_integer(:server_commodity_auction_removed) in Enum.map(opcodes(received()), &Opcode.to_integer/1)
    end

    test "Buy Now that cannot fill is refused with CannotFillOrder", %{buyer: b} do
      assert %{result: :cannot_fill_order} = result(order(b, true, 1, 1_000, immediate: true), ServerCommodityOrderResult)
      assert credits(b) == 100_000
    end

    test "cancelling returns the unfilled part by mail and removes the order", %{seller: s} do
      give(s, @commodity, 10, 99)
      %{order: %{order_id: id}} = result(order(s, false, 10, 1_000), ServerCommodityOrderResult)

      assert [%ServerCommodityAuctionRemoved{type: :cancel}] =
               Marketplace.cancel_order(mctx(s), %{order_id: id, item_id: @commodity, buy?: false})

      assert MarketLedger.mailbox(s.character.id).items == 10
      # again: the window gets the list instead
      assert [%ServerOwnedCommodityOrders{orders: []}] = Marketplace.cancel_order(mctx(s), %{order_id: id, item_id: @commodity, buy?: false})
    end

    test "info: units, the three prices per side, the price levels", %{seller: s, buyer: b} do
      give(s, @commodity, 30, 99)
      order(s, false, 3, 2_000)
      order(s, false, 20, 2_500)
      order(b, true, 5, 1_500)

      [%ServerCommodityInfoResults{} = info] = Marketplace.commodity_info(mctx(b), %{item_id: @commodity})
      assert info.sell_count == 23
      assert info.buy_count == 5
      assert [2_000, _, _] = info.sell_prices
      assert [1_500, 1_500, 1_500] = info.buy_prices
      assert length(info.orders) == 3
    end

    test "owned orders lists the player's open orders", %{buyer: b} do
      order(b, true, 2, 100)
      assert [%ServerOwnedCommodityOrders{orders: [%{buy?: true, quantity: 2}]}] = Marketplace.owned_orders(mctx(b))
    end
  end

  describe "events" do
    test "orders, trades, fees, the purse and the bags reach the event stream", %{seller: s, buyer: b} do
      give(s, @commodity, 10, 99)
      order(s, false, 10, 1_000)
      order(b, true, 10, 1_000)
      Events.flush()

      types = Memory.events() |> Enum.map(& &1.type)
      for type <- ~w(market.order_placed market.trade market.fee currency.changed item.removed), do: assert(type in types, "#{type} missing")

      [trade] = Memory.events(type: "market.trade")
      assert trade.amount == 10_000
      assert trade.data["fee"] == 1_200
      assert trade.subject_id == @commodity

      assert [%{data: %{"sink" => "market"}, amount: -10_500}] =
               Memory.events(type: "currency.changed", character_id: b.character.id)

      assert [%{data: %{"sink" => "market"}, amount: 10}] = Memory.events(type: "item.removed", character_id: s.character.id)
      fees = Memory.events(type: "market.fee")
      assert Enum.sort(Enum.map(fees, & &1.data["kind"])) == ["buy_tax", "commodity_cut"]
    end

    test "collecting market mail is a gain from `market`", %{seller: s, buyer: b} do
      give(s, @commodity, 10, 99)
      order(s, false, 10, 1_000)
      order(b, true, 10, 1_000)
      [mail] = BezgelorDb.Mail.list_inbox(s.character.id)
      packets = BezgelorWorld.Mail.take_cash(%{character_id: s.character.id, character_name: s.character.name, at_mailbox?: fn _ -> true end}, %{mail_id: mail.id, mailbox_unit_id: 1})
      assert Enum.any?(packets, &match?(%ServerCombatReward{}, &1))
      Events.flush()
      assert [%{data: %{"source" => "market"}, amount: 8_800}] = Memory.events(type: "currency.changed", character_id: s.character.id)
    end
  end

  describe "the auction house" do
    test "listing takes the item and the fee; the result carries the auction", %{seller: s} do
      sword = give(s, @weapon, 1, 1)
      fee = Rules.listing_fee(@weapon, 1)
      assert fee >= 100

      packets = Marketplace.post_auction(mctx(s), %{item_guid: sword.id, min_bid: 500, buyout: 2_000})
      assert %ServerAuctionPostResult{result: :ok, auction: %{auction_id: id, min_bid: 500, buyout: 2_000, owner_id: owner, seconds_left: left}} = result(packets, ServerAuctionPostResult)
      assert id > 0 and owner == s.character.id
      assert_in_delta left, 7 * 86_400, 5
      assert [%ServerItemDelete{reason: :auction}] = Enum.filter(packets, &match?(%ServerItemDelete{}, &1))
      assert bag_items(s) == []
      assert credits(s) == 100_000 - fee
    end

    test "bind-on-pickup gear is refused although its row is not bound", %{seller: s} do
      bop = Enum.find(BezgelorData.Store.list(:items), &(Bitwise.band(&1.bind_flags, 0x08) != 0))
      item = give(s, bop.id, 1, 1)

      assert %{result: :item_bad_id} =
               result(Marketplace.post_auction(mctx(s), %{item_guid: item.id, min_bid: 1, buyout: 0}), ServerAuctionPostResult)

      assert [_] = bag_items(s)
    end

    test "bind-on-equip gear is still listed (Item2 bind bit 0x10, not 0x08)", %{seller: s} do
      boe =
        Enum.find(
          BezgelorData.Store.list(:items),
          &(Bitwise.band(&1.bind_flags, 0x10) != 0 and Bitwise.band(&1.bind_flags, 0x08) == 0 and &1.flags == 0)
        )

      item = give(s, boe.id, 1, 1)

      assert %{result: :ok} =
               result(Marketplace.post_auction(mctx(s), %{item_guid: item.id, min_bid: 1, buyout: 0}), ServerAuctionPostResult)
    end

    test "refusals: no such item, no window, no money, too many", %{seller: s} do
      assert %{result: :item_bad_id} = result(Marketplace.post_auction(mctx(s), %{item_guid: 999_999, min_bid: 1, buyout: 0}), ServerAuctionPostResult)

      sword = give(s, @weapon, 1, 1)
      assert %{result: :not_ready} = result(Marketplace.post_auction(mctx(s, false), %{item_guid: sword.id, min_bid: 1, buyout: 0}), ServerAuctionPostResult)
      assert [_] = bag_items(s)

      for _ <- 1..3 do
        item = give(s, @weapon, 1, 1)
        assert %{result: :ok} = result(Marketplace.post_auction(mctx(s), %{item_guid: item.id, min_bid: 1, buyout: 0}), ServerAuctionPostResult)
      end

      assert %{result: :too_many_orders} = result(Marketplace.post_auction(mctx(s), %{item_guid: sword.id, min_bid: 1, buyout: 0}), ServerAuctionPostResult)
      assert Enum.any?(bag_items(s), &(&1.id == sword.id))
    end

    test "a bid, an outbid and a buyout, with the people online told", %{seller: s, buyer: b} do
      other = player("Other")
      id = list_weapon(s, 500, 5_000)
      online(s)

      assert %{result: :ok, auction: %{current_bid: 600, top_bidder_id: top}} =
               result(Marketplace.bid(mctx(b), %{item_id: @weapon, auction_id: id, amount: 600}), ServerAuctionBidResult)

      assert top == b.character.id
      # the seller hears of the bid
      assert Opcode.to_integer(:server_auction_bid_posted) in Enum.map(opcodes(received()), &Opcode.to_integer/1)
      assert credits(b) == 99_400

      assert %{result: :ok} = result(Marketplace.bid(mctx(other), %{item_id: @weapon, auction_id: id, amount: 700}), ServerAuctionBidResult)
      assert MarketLedger.mailbox(b.character.id).credits == 600

      assert %{result: :ok, auction: %{current_bid: 5_000}} = result(Marketplace.bid(mctx(b), %{item_id: @weapon, auction_id: id, amount: 5_000}), ServerAuctionBidResult)
      assert MarketLedger.mailbox(b.character.id).items == 1
      assert MarketLedger.mailbox(s.character.id).credits == 5_000 - 600
      assert MarketLedger.mailbox(other.character.id).credits == 700
      assert Opcode.to_integer(:server_auction_won) in Enum.map(opcodes(received()), &Opcode.to_integer/1)
    end

    test "bid refusals come back as the client's codes", %{seller: s, buyer: b} do
      id = list_weapon(s, 500, 5_000)
      bid = fn p, amount -> result(Marketplace.bid(mctx(p), %{item_id: @weapon, auction_id: id, amount: amount}), ServerAuctionBidResult).result end

      assert bid.(s, 600) == :own_item
      assert bid.(b, 100) == :bid_too_low
      assert bid.(b, 6_000) == :bid_too_high
      assert bid.(b, 600) == :ok
      assert bid.(b, 700) == :already_has_bid
      broke = player("Broke", credits: 10)
      assert bid.(broke, 700) == :not_enough_cash

      assert %{result: :not_found} = result(Marketplace.bid(mctx(b), %{item_id: @weapon, auction_id: 0, amount: 700}), ServerAuctionBidResult)
    end

    test "cancel: fine with no bid, AlreadyHasBid with one", %{seller: s, buyer: b} do
      a = list_weapon(s, 500, 0)
      c = list_weapon(s, 500, 0)
      Marketplace.bid(mctx(b), %{item_id: @weapon, auction_id: c, amount: 600})

      assert %{result: :ok} = result(Marketplace.cancel_auction(mctx(s), %{item_id: @weapon, auction_id: a}), ServerAuctionCancelResult)
      assert MarketLedger.mailbox(s.character.id).items == 1
      assert %{result: :already_has_bid} = result(Marketplace.cancel_auction(mctx(s), %{item_id: @weapon, auction_id: c}), ServerAuctionCancelResult)
    end

    test "the owned list holds listings and the auctions a player leads", %{seller: s, buyer: b} do
      id = list_weapon(s, 500, 0)
      Marketplace.bid(mctx(b), %{item_id: @weapon, auction_id: id, amount: 600})
      assert [%ServerOwnedItemAuctions{auctions: [%{auction_id: ^id}]}] = Marketplace.owned_auctions(mctx(s))
      assert [%ServerOwnedItemAuctions{auctions: [%{auction_id: ^id, top_bidder_id: top}]}] = Marketplace.owned_auctions(mctx(b))
      assert top == b.character.id
    end

    test "search: by item, paged, with the client's filters", %{seller: s} do
      for min <- [100, 200, 300], do: list_weapon(s, min, 0)

      request = fn extra ->
        Map.merge(
          %{family_id: 0, category_id: 0, type_id: 0, item_ids: [@weapon], filters: [], reverse?: false, sort: :min_bid, sort_property: 0, page: 0},
          extra
        )
      end

      assert [%ServerAuctionSearchResults{total: 3, page: 0, auctions: [%{min_bid: 100}, %{min_bid: 200}, %{min_bid: 300}]}] =
               Marketplace.search(mctx(s), request.(%{}))

      assert [%{auctions: [%{min_bid: 300} | _]}] = Marketplace.search(mctx(s), request.(%{reverse?: true}))
      assert [%{total: 0, auctions: []}] = Marketplace.search(mctx(s), request.(%{item_ids: [1]}))
      assert [%{total: 3}] = Marketplace.search(mctx(s), request.(%{filters: [{:level, 1, 10}]}))
      assert [%{total: 0}] = Marketplace.search(mctx(s), request.(%{filters: [{:level, 20, 50}]}))
      assert [%{total: 3}] = Marketplace.search(mctx(s), request.(%{filters: [{:equippable_by, 1, 1, 167, 10}]}))
      assert [%{total: 0}] = Marketplace.search(mctx(s), request.(%{filters: [{:rune_slot, 1, 1}]}))
      assert [%{total: 0}] = Marketplace.search(mctx(s), request.(%{filters: [{:buyout_max, 1_000}]}))
      assert [%{total: 3}] = Marketplace.search(mctx(s), request.(%{sort: :property, sort_property: 42}))
    end
  end

  describe "a listed item's own state" do
    defp list_item(s, item, buyout \\ 0) do
      packets = Marketplace.post_auction(mctx(s), %{item_guid: item.id, min_bid: 500, buyout: buyout})
      assert %{result: :ok, auction: auction} = result(packets, ServerAuctionPostResult)
      assert bag_items(s) == []
      auction
    end

    defp end_auction(id) do
      a_minute_ago = DateTime.add(DateTime.utc_now(), -60, :second)
      Repo.update_all(from(a in BezgelorDb.Schema.MarketAuction, where: a.id == ^id), set: [expires_at: a_minute_ago])
      assert %{auctions: 1} = Marketplace.sweep()
    end

    # The item of the auction house's mail, taken into the bags.
    defp take_from_mail(p) do
      assert [%{id: mail_id}] = Enum.filter(BezgelorDb.Mail.list_inbox(p.character.id), &(&1.attachments != []))

      BezgelorWorld.Mail.take_attachment(MailFixtures.ctx(p), %{mail_id: mail_id, index: 0, mailbox_unit_id: 99})
      assert [taken] = bag_items(p)
      taken
    end

    defp state_of(item), do: Map.take(item, Map.keys(crafted_state()))

    test "a crafted item bought out arrives with its circuit, runes and imbuements", %{seller: s, buyer: b} do
      %{auction_id: id, item_id: item_id} = list_item(s, give_crafted(s), 5_000)
      assert %{result: :ok} = result(Marketplace.bid(mctx(b), %{item_id: item_id, auction_id: id, amount: 5_000}), ServerAuctionBidResult)
      assert state_of(take_from_mail(b)) == crafted_state()
    end

    test "won at the end, it arrives with them too", %{seller: s, buyer: b} do
      %{auction_id: id, item_id: item_id} = list_item(s, give_crafted(s))
      assert %{result: :ok} = result(Marketplace.bid(mctx(b), %{item_id: item_id, auction_id: id, amount: 600}), ServerAuctionBidResult)
      end_auction(id)
      assert state_of(take_from_mail(b)) == crafted_state()
    end

    test "cancelled or unsold, it comes back with them", %{seller: s, buyer: other} do
      %{auction_id: id, item_id: item_id} = list_item(s, give_crafted(s))
      assert %{result: :ok} = result(Marketplace.cancel_auction(mctx(s), %{item_id: item_id, auction_id: id}), ServerAuctionCancelResult)
      assert state_of(take_from_mail(s)) == crafted_state()

      %{auction_id: unsold} = list_item(other, give_crafted(other))
      end_auction(unsold)
      assert state_of(take_from_mail(other)) == crafted_state()
    end

    # The slots of an item nobody engraved are drawn from its row's id, and the buyer's item is another row.
    test "an item nobody engraved keeps the rune slots it was listed with", %{seller: s, buyer: b} do
      item = give(s, 81_698, 1)
      slots = Runecrafting.state(item, item.runes).slots
      assert length(slots) == 4

      %{auction_id: id, item_id: item_id} = list_item(s, item, 5_000)
      Marketplace.bid(mctx(b), %{item_id: item_id, auction_id: id, amount: 5_000})
      taken = take_from_mail(b)
      assert Runecrafting.state(taken, taken.runes).slots == slots
    end

    # Item2 61610, a chest piece whose level belongs to the copy. A listing's `item_level` and `item_quality` are what a
    # search goes by, so a copy without a level of its own must not come back with those.
    test "an item with a level of its own keeps it, and one without gains none", %{seller: s, buyer: other} do
      {:ok, own} = BezgelorData.ScaledItems.at_level(61_610, 65)
      item = s |> give(61_610, 1) |> Ecto.Changeset.change(own) |> Repo.update!()
      slots = Runecrafting.state(item, item.runes).slots

      for {seller, listed, expected} <- [{s, item, own}, {other, give(other, 61_610, 1), Map.new(own, fn {k, _} -> {k, nil} end)}] do
        %{auction_id: id, item_id: item_id} = list_item(seller, listed)
        assert %{result: :ok} = result(Marketplace.cancel_auction(mctx(seller), %{item_id: item_id, auction_id: id}), ServerAuctionCancelResult)
        taken = take_from_mail(seller)
        assert Map.take(taken, Map.keys(own)) == expected
        if expected == own, do: assert(Runecrafting.state(taken, taken.runes).slots == slots)
      end
    end

    test "the listing shows the item as the bags do, to the seller and in a search", %{seller: s, buyer: b} do
      item = give_crafted(s)
      fields = [:random_circuit_data, :random_glyph_data, :core_item_id, :microchips]
      shown = item |> NetworkItem.from_db() |> Map.take(fields)
      assert %{core_item_id: 82_657} = shown

      listed = list_item(s, item)
      assert Map.take(listed, fields) == shown

      assert [%ServerOwnedItemAuctions{auctions: [owned]}] = Marketplace.owned_auctions(mctx(s))
      assert Map.take(owned, fields) == shown

      search = %{family_id: 0, category_id: 0, type_id: 0, item_ids: [81_698], filters: [], reverse?: false, sort: :min_bid, sort_property: 0, page: 0}
      assert [%ServerAuctionSearchResults{auctions: [found]}] = Marketplace.search(mctx(b), search)
      assert Map.take(found, fields) == shown
    end
  end

  describe "equippable_by?" do
    test "a class-only item is usable by that class and no other" do
      for {item_id, class} <- [{74_907, 3}, {74_908, 1}, {74_909, 4}, {74_910, 2}, {74_911, 5}, {74_912, 7}] do
        assert Rules.equippable_by?(item_id, 1, class, 167, 50)

        for other <- [1, 2, 3, 4, 5, 7], other != class do
          refute Rules.equippable_by?(item_id, 1, other, 167, 50), "item #{item_id} should not be for class #{other}"
        end
      end
    end

    test "an item with a mask of two classes is usable by both and no other" do
      for {item_id, [c1, c2]} <- [{8514, [4, 5]}, {8520, [3, 7]}] do
        assert Rules.equippable_by?(item_id, 1, c1, 167, 50)
        assert Rules.equippable_by?(item_id, 1, c2, 167, 50)

        for other <- [1, 2, 3, 4, 5, 7], other not in [c1, c2] do
          refute Rules.equippable_by?(item_id, 1, other, 167, 50), "item #{item_id} should not be for class #{other}"
        end
      end
    end

    test "a class filter of 0 still means any class" do
      assert Rules.equippable_by?(74_907, 1, 0, 167, 50)
      assert Rules.equippable_by?(74_909, 1, 0, 167, 50)
    end
  end

  describe "switching it off" do
    test "an exchange that is off refuses and a search finds nothing", %{seller: s, buyer: b} do
      Marketplace.set_disabled([:commodities, :auctions])
      assert %{result: :commodity_disabled} = result(order(b, true, 1, 100), ServerCommodityOrderResult)
      sword = give(s, @weapon, 1, 1)
      assert %{result: :item_auction_disabled} = result(Marketplace.post_auction(mctx(s), %{item_guid: sword.id, min_bid: 1, buyout: 0}), ServerAuctionPostResult)
      assert [%{total: 0}] = Marketplace.search(mctx(s), %{item_ids: [@weapon], filters: [], page: 0, sort: :min_bid, reverse?: false, family_id: 0, category_id: 0, type_id: 0, sort_property: 0})
      assert [%{commodities_disabled: true, auctions_disabled: true}] = Marketplace.login_packets()
      Marketplace.set_disabled([])
      assert Marketplace.login_packets() == []
    end
  end

  describe "the sweeper" do
    test "ends what is due: orders back by mail, auctions won or returned, the owners told", %{seller: s, buyer: b} do
      give(s, @commodity, 5, 99)
      order(s, false, 5, 1_000)
      won = list_weapon(s, 500, 0)
      unsold = list_weapon(s, 500, 0)
      Marketplace.bid(mctx(b), %{item_id: @weapon, auction_id: won, amount: 600})
      online(s)

      later = DateTime.add(DateTime.utc_now(), 8 * 86_400, :second)
      assert %{orders: 1, auctions: 2} = Marketplace.sweep(now: later)
      assert %{orders: 0, auctions: 0} = Marketplace.sweep(now: later)

      assert MarketLedger.mailbox(s.character.id).items == 5 + 1
      assert MarketLedger.mailbox(s.character.id).credits == 600 - 72
      assert MarketLedger.mailbox(b.character.id).items == 1
      assert Db.holdings().open_orders == 0 and Db.holdings().open_auctions == 0
      assert Db.get_auction(unsold).status == :expired

      opcodes = Enum.map(opcodes(received()), &Opcode.to_integer/1)
      assert Opcode.to_integer(:server_auction_expired) in opcodes
      assert Opcode.to_integer(:server_auction_won) in opcodes
      assert Opcode.to_integer(:server_commodity_auction_removed) in opcodes
    end

    test "the sweeper process runs a sweep on request", %{seller: s} do
      give(s, @commodity, 1, 99)
      order(s, false, 1, 1_000)
      # nothing is due yet
      assert %{orders: 0, auctions: 0} = Sweeper.sweep_now()
    end
  end
end
