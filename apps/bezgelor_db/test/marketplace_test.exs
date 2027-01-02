defmodule BezgelorDb.MarketplaceTest do
  @moduledoc """
  The commodity exchange and the auction house at the database level: matching,
  partial fills, the fees, cancels, expiry, bids and buyouts, every payout by
  mail, and the conservation of credits and items across all of it.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{MarketLedger, Marketplace}
  alias BezgelorDb.Marketplace.Settings

  @item 12_886
  @now ~U[2026-10-12 12:00:00.000000Z]

  defp settings, do: %Settings{max_stack: fn _ -> 100 end, item_name: fn _ -> "Widget" end}

  defp opts(extra \\ []), do: Keyword.merge([settings: settings(), now: @now], extra)

  defp sell(player, qty, price, extra \\ []) do
    params = %{character_id: player.id, item_id: @item, side: :sell, quantity: qty, unit_price: price}
    Marketplace.place_order(Map.merge(params, Map.new(Keyword.get(extra, :params, []))), opts(Keyword.delete(extra, :params)) |> Keyword.put_new(:escrow, fn -> :ok end))
  end

  defp buy(player, qty, price, extra \\ []) do
    params = %{character_id: player.id, item_id: @item, side: :buy, quantity: qty, unit_price: price}
    Marketplace.place_order(Map.merge(params, Map.new(Keyword.get(extra, :params, []))), opts(Keyword.delete(extra, :params)))
  end

  describe "placing orders" do
    test "a sell order rests and holds its items" do
      seller = MarketLedger.player()
      assert {:ok, r} = sell(seller, 10, 100)
      assert r.order.remaining == 10
      assert r.filled == 0
      assert r.mails == []
      assert Marketplace.holdings().items == %{@item => 10}
    end

    test "the escrow function runs inside the transaction; its refusal undoes everything" do
      seller = MarketLedger.player()
      assert {:error, {:escrow, :no_items}} = sell(seller, 10, 100, escrow: fn -> {:error, :no_items} end)
      assert Marketplace.holdings().open_orders == 0
    end

    test "a buy order holds its credits and pays the minimum buy tax" do
      buyer = MarketLedger.player(10_000)
      assert {:ok, r} = buy(buyer, 5, 100)
      # 500 copper held, the tax is max(2% of 500, 500) = 500
      assert r.tax == 500
      assert r.debits == 1_000
      assert r.balance == 9_000
      assert MarketLedger.gold(buyer.id) == 9_000
      assert Marketplace.holdings().buy_escrow == 500
    end

    test "the buy tax is 2% of the total when that is more than the minimum" do
      buyer = MarketLedger.player(1_000_000)
      assert {:ok, r} = buy(buyer, 100, 1_000)
      assert r.tax == 2_000
    end

    test "not enough cash changes nothing" do
      buyer = MarketLedger.player(999)
      assert {:error, :not_enough_cash} = buy(buyer, 5, 100)
      assert MarketLedger.gold(buyer.id) == 999
      assert Marketplace.holdings().open_orders == 0
    end

    test "an order of more than the maximum quantity is refused" do
      buyer = MarketLedger.player(10_000_000)
      assert {:error, :order_too_big} = buy(buyer, 201, 1)
      assert {:ok, _} = buy(buyer, 200, 1)
    end

    test "the order limit counts each side's open orders" do
      p = MarketLedger.player(1_000_000)
      assert {:ok, _} = buy(p, 1, 10, order_limit: 2)
      assert {:ok, _} = buy(p, 1, 10, order_limit: 2)
      assert {:error, :too_many_orders} = buy(p, 1, 10, order_limit: 2)
      # the sell side has its own
      assert {:ok, _} = sell(p, 1, 5_000, order_limit: 2)
    end
  end

  describe "matching" do
    test "an incoming buy fills at the resting price, partly, and the seller is paid by mail less the cut" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(100_000)
      {:ok, _} = sell(seller, 10, 100)

      assert {:ok, r} = buy(buyer, 4, 120)
      assert r.filled == 4
      assert r.rests == 0
      # 4 x 100 spent; the order's tax is on its 480 limit total: the minimum
      assert r.spent == 400
      assert r.tax == 500
      assert r.fees == 48
      assert r.received == 352
      assert MarketLedger.gold(buyer.id) == 100_000 - 400 - 500

      assert %{credits: 352} = MarketLedger.mailbox(seller.id)
      assert %{items: 4} = MarketLedger.mailbox(buyer.id)

      # the maker is told: partly filled with 6 left
      assert [{seller_id, :order_partial, %{order: order, type: :fill}}] = r.notices
      assert seller_id == seller.id
      assert order.remaining == 6
      assert Marketplace.holdings().items == %{@item => 6}
    end

    test "a sell order fills against the best buy, at the buy's price" do
      buyer_low = MarketLedger.player(100_000)
      buyer_high = MarketLedger.player(100_000)
      seller = MarketLedger.player()
      {:ok, _} = buy(buyer_low, 5, 100)
      {:ok, _} = buy(buyer_high, 5, 150)

      assert {:ok, r} = sell(seller, 6, 100)
      assert [%{price: 150, quantity: 5}, %{price: 100, quantity: 1}] = r.fills
      assert r.rests == 0
      assert %{credits: credits} = MarketLedger.mailbox(seller.id)
      assert credits == 5 * 150 - div(5 * 150 * 12, 100) + 100 - div(100 * 12, 100)
      assert %{items: 5} = MarketLedger.mailbox(buyer_high.id)
      assert %{items: 1} = MarketLedger.mailbox(buyer_low.id)
    end

    test "price first, then time" do
      s1 = MarketLedger.player()
      s2 = MarketLedger.player()
      s3 = MarketLedger.player()
      buyer = MarketLedger.player(100_000)
      {:ok, a} = sell(s1, 5, 100)
      {:ok, b} = sell(s2, 5, 100)
      {:ok, c} = sell(s3, 5, 90)

      {:ok, r} = buy(buyer, 7, 100)
      ids = Enum.map(r.fills, & &1.maker_order_id)
      assert ids == [c.order.id, a.order.id]
      assert Enum.map(r.fills, & &1.quantity) == [5, 2]
      assert Marketplace.get_order(b.order.id).remaining == 5
    end

    test "what does not fill rests; the rest holds its credits" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(100_000)
      {:ok, _} = sell(seller, 3, 100)

      {:ok, r} = buy(buyer, 10, 100)
      assert r.filled == 3
      assert r.rests == 7
      assert r.order.remaining == 7
      assert Marketplace.holdings().buy_escrow == 700
    end

    test "orders that do not cross rest side by side" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(100_000)
      {:ok, _} = sell(seller, 5, 200)
      {:ok, r} = buy(buyer, 5, 100)
      assert r.filled == 0
      assert Marketplace.holdings().open_orders == 2
    end

    test "Buy Now fills whole or not at all" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(100_000)
      {:ok, resting} = sell(seller, 5, 100)

      assert {:error, :not_enough_to_fill_quantity} = buy(buyer, 6, 100, params: [immediate?: true])
      assert {:error, :cannot_fill_order} = buy(buyer, 1, 99, params: [immediate?: true])
      assert MarketLedger.gold(buyer.id) == 100_000
      assert Marketplace.get_order(resting.order.id).remaining == 5

      assert {:ok, r} = buy(buyer, 5, 100, params: [immediate?: true])
      assert r.rests == 0
      assert r.order == nil
      # the tax is on what it spent: 500, which is the minimum
      assert r.tax == 500
      assert MarketLedger.gold(buyer.id) == 100_000 - 500 - 500
    end

    test "Sell Now fills whole or not at all, and keeps no order" do
      buyer = MarketLedger.player(100_000)
      seller = MarketLedger.player()
      {:ok, _} = buy(buyer, 5, 100)

      assert {:error, :not_enough_to_fill_quantity} = sell(seller, 6, 100, params: [immediate?: true])
      assert {:ok, r} = sell(seller, 5, 100, params: [immediate?: true])
      assert r.filled == 5
      assert Marketplace.holdings().items == %{}
    end

    test "a player can trade with themselves (and pays the cut)" do
      p = MarketLedger.player(100_000)
      {:ok, _} = sell(p, 10, 1_000)
      {:ok, r} = buy(p, 10, 1_000)
      assert r.fees == 1_200
    end

    test "expired orders do not match" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(100_000)
      {:ok, _} = sell(seller, 5, 100)
      later = DateTime.add(@now, 8 * 86_400, :second)
      assert {:ok, r} = buy(buyer, 5, 100, now: later)
      assert r.filled == 0
    end

    test "trades are recorded for the price history" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(100_000)
      {:ok, _} = sell(seller, 10, 100)
      {:ok, _} = buy(buyer, 4, 100)
      {:ok, _} = buy(buyer, 6, 100)

      [t2, t1] = Marketplace.recent_trades()
      assert {t1.quantity, t1.unit_price, t1.fee} == {4, 100, 48}
      assert t2.quantity == 6
      assert [%{trades: 2, units: 10, volume: 1_000, avg_price: 100, low: 100, high: 100}] =
               Marketplace.price_history(@item, DateTime.add(@now, -3600, :second), "day")
    end
  end

  describe "stats" do
    test "units and the top 1/10/50 prices per side" do
      s = MarketLedger.player()
      b = MarketLedger.player(1_000_000)
      {:ok, _} = sell(s, 3, 110)
      {:ok, _} = sell(s, 20, 130)
      {:ok, _} = buy(b, 5, 90)

      stats = Marketplace.commodity_stats(@item, @now)
      assert stats.sell_units == 23
      assert stats.buy_units == 5
      assert [110, avg10, avg50] = stats.sell_prices
      assert avg10 == div(3 * 110 + 7 * 130, 10)
      assert avg50 == div(3 * 110 + 20 * 130, 23)
      assert [90, 90, 90] = stats.buy_prices
    end

    test "price levels group by price" do
      s = MarketLedger.player()
      {:ok, _} = sell(s, 3, 110)
      {:ok, _} = sell(s, 4, 110)
      assert [%{side: :sell, unit_price: 110, quantity: 7}] = Marketplace.price_levels(@item, @now)
    end

    test "the one-query book matches the old separate stats and levels" do
      s = MarketLedger.player()
      b = MarketLedger.player(10_000_000)

      # More than 10 sell levels, several orders at one price, more than 50 sell units.
      for price <- 100..111 do
        {:ok, _} = sell(s, 2, price)
        {:ok, _} = sell(s, 3, price)
      end

      # More than 10 buy levels below them, several orders at one price, more than 50 buy units.
      for price <- 50..61 do
        {:ok, _} = buy(b, 2, price)
        {:ok, _} = buy(b, 4, price)
      end

      # The best order of each side has expired.
      expired = DateTime.add(@now, -60, :second)
      {:ok, %{rests: 9}} = sell(s, 9, 90)
      {:ok, %{rests: 9}} = buy(b, 9, 70)
      Ecto.Adapters.SQL.query!(BezgelorDb.Repo, "UPDATE market_orders SET expires_at = $1 WHERE item_id = $2 AND unit_price IN (70, 90)", [expired, @item])

      # Another item with more than 50 orders of one unit on one side, and nothing on the other.
      single = @item + 2
      for price <- 160..101//-1, do: {:ok, _} = sell(s, 1, price, params: [item_id: single])

      for item <- [@item, single], n <- [10, 3] do
        assert Marketplace.commodity_stats(item, @now) == old_stats(item, @now)
        assert Marketplace.price_levels(item, @now, n) == old_levels(item, @now, n)
      end

      # What was compared: 12 levels and more than 50 units on both sides, cut at the best ten.
      assert %{buy_units: 72, sell_units: 60} = Marketplace.commodity_stats(@item, @now)
      assert length(Marketplace.price_levels(@item, @now, 100)) == 24
      levels = Marketplace.price_levels(@item, @now)
      assert for(%{side: :buy, unit_price: p} <- levels, do: p) == Enum.to_list(61..52//-1)
      assert for(%{side: :sell, unit_price: p} <- levels, do: p) == Enum.to_list(100..109)
      assert %{buy_units: 0, sell_units: 60} = Marketplace.commodity_stats(single, @now)

      empty = @item + 1
      assert Marketplace.commodity_stats(empty, @now) == %{item_id: empty, buy_units: 0, sell_units: 0, buy_prices: [0, 0, 0], sell_prices: [0, 0, 0]}
      assert Marketplace.price_levels(empty, @now) == []
    end
  end

  # The old separate queries, kept in the test to compare the one-query book against.
  defp old_stats(item, now) do
    %{
      item_id: item,
      buy_units: old_units(item, :buy, now),
      sell_units: old_units(item, :sell, now),
      buy_prices: BezgelorDb.Marketplace.Matching.top_prices(:buy, old_book(item, :buy, now)),
      sell_prices: BezgelorDb.Marketplace.Matching.top_prices(:sell, old_book(item, :sell, now))
    }
  end

  defp old_book(item_id, side, now) do
    import Ecto.Query
    order = if side == :sell, do: [asc: :unit_price, asc: :id], else: [desc: :unit_price, asc: :id]

    from(o in BezgelorDb.Schema.MarketOrder,
      where: o.item_id == ^item_id and o.side == ^side and o.status == :open and o.expires_at > ^now and o.remaining > 0,
      order_by: ^order,
      limit: 50
    )
    |> BezgelorDb.Repo.all()
  end

  defp old_units(item_id, side, now) do
    import Ecto.Query

    from(o in BezgelorDb.Schema.MarketOrder,
      where: o.item_id == ^item_id and o.side == ^side and o.status == :open and o.expires_at > ^now,
      select: coalesce(sum(o.remaining), 0)
    )
    |> BezgelorDb.Repo.one()
    |> Kernel.||(0)
    |> to_int()
  end

  defp to_int(%Decimal{} = d), do: Decimal.to_integer(d)
  defp to_int(n) when is_integer(n), do: n

  defp old_levels(item_id, now, n) do
    import Ecto.Query

    for side <- [:buy, :sell], reduce: [] do
      acc ->
        order = if side == :sell, do: [asc: :unit_price], else: [desc: :unit_price]

        levels =
          from(o in BezgelorDb.Schema.MarketOrder,
            where: o.item_id == ^item_id and o.side == ^side and o.status == :open and o.expires_at > ^now and o.remaining > 0,
            group_by: o.unit_price,
            order_by: ^order,
            limit: ^n,
            select: {o.unit_price, sum(o.remaining), min(o.listed_at), min(o.expires_at)}
          )
          |> BezgelorDb.Repo.all()
          |> Enum.map(fn {price, qty, listed, expires} -> %{side: side, unit_price: price, quantity: to_int(qty), listed_at: listed, expires_at: expires} end)

        acc ++ levels
    end
  end

  describe "cancelling and expiry" do
    test "cancelling a buy order mails back the credits it held; the tax stays paid" do
      buyer = MarketLedger.player(10_000)
      {:ok, r} = buy(buyer, 5, 100)
      assert {:ok, c} = Marketplace.cancel_order(r.order.id, buyer.id, opts())
      assert c.refund_credits == 500
      assert %{credits: 500} = MarketLedger.mailbox(buyer.id)
      assert MarketLedger.gold(buyer.id) == 10_000 - 500 - 500
      assert Marketplace.holdings().open_orders == 0
    end

    test "cancelling a sell order mails back the items that are left" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(10_000)
      {:ok, r} = sell(seller, 10, 100)
      {:ok, _} = buy(buyer, 4, 100)
      {:ok, c} = Marketplace.cancel_order(r.order.id, seller.id, opts())
      assert c.refund_items == 6
      assert %{items: 6} = MarketLedger.mailbox(seller.id)
    end

    test "only the owner can cancel, and only once" do
      seller = MarketLedger.player()
      other = MarketLedger.player()
      {:ok, r} = sell(seller, 10, 100)
      assert {:error, :not_found} = Marketplace.cancel_order(r.order.id, other.id, opts())
      assert {:ok, _} = Marketplace.cancel_order(r.order.id, seller.id, opts())
      assert {:error, :not_found} = Marketplace.cancel_order(r.order.id, seller.id, opts())
      assert %{items: 10} = MarketLedger.mailbox(seller.id)
    end

    test "a filled order cannot be cancelled" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(10_000)
      {:ok, r} = sell(seller, 5, 100)
      {:ok, _} = buy(buyer, 5, 100)
      assert {:error, :not_found} = Marketplace.cancel_order(r.order.id, seller.id, opts())
    end

    test "orders expire after seven days and the sweep mails them back, once" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(10_000)
      {:ok, _} = sell(seller, 5, 1_000)
      {:ok, _} = buy(buyer, 3, 100)

      before = DateTime.add(@now, 6 * 86_400, :second)
      assert [] = Marketplace.expire_orders(opts(now: before))

      later = DateTime.add(@now, 7 * 86_400 + 1, :second)
      assert [_, _] = Marketplace.expire_orders(opts(now: later))
      assert [] = Marketplace.expire_orders(opts(now: later))

      assert %{items: 5} = MarketLedger.mailbox(seller.id)
      assert %{credits: 300} = MarketLedger.mailbox(buyer.id)
      assert Marketplace.holdings().open_orders == 0
    end

    test "a sweep that stops in the middle leaves the rest for the next one" do
      seller = MarketLedger.player()
      for _ <- 1..3, do: {:ok, _} = sell(seller, 1, 1_000)
      later = DateTime.add(@now, 8 * 86_400, :second)

      # the first call is cut short (limit 1), as a restart would
      assert [_] = Marketplace.expire_orders(opts(now: later, limit: 1))
      assert Marketplace.holdings().open_orders == 2
      assert [_, _] = Marketplace.expire_orders(opts(now: later))
      assert %{items: 3} = MarketLedger.mailbox(seller.id)
    end

    test "an admin cancel works on any open order" do
      seller = MarketLedger.player()
      {:ok, r} = sell(seller, 2, 100)
      assert {:ok, _} = Marketplace.admin_cancel_order(r.order.id, opts(admin_account_id: 1))
      assert %{items: 2} = MarketLedger.mailbox(seller.id)
    end
  end

  describe "numbers from a hostile client" do
    @u64 18_446_744_073_709_551_615

    test "ids and amounts beyond the database's range are refused, not crashed on" do
      p = MarketLedger.player(1_000)
      assert {:error, :not_found} = Marketplace.cancel_order(@u64, p.id, opts())
      assert {:error, :not_found} = Marketplace.cancel_auction(@u64, p.id, opts())
      assert {:error, :not_found} = Marketplace.bid(@u64, p.id, 5, opts())
      assert {:error, :bid_too_high} = Marketplace.bid(1, p.id, @u64, opts())
      assert Marketplace.get_order(@u64) == nil
      assert Marketplace.get_auction(@u64) == nil
      assert {:error, :order_too_big} = buy(p, 1, @u64)
      assert {:error, :order_too_big} = sell(p, 1, @u64)
      assert {:error, :bid_too_high} = Marketplace.post_auction(%{seller_id: p.id, item: item(), min_bid: @u64, buyout: 0, fee: 0}, opts(escrow: fn -> :ok end))
      assert MarketLedger.gold(p.id) == 1_000
    end
  end

  describe "conservation" do
    test "credits and items are neither created nor lost across a mixed session" do
      players = for _ <- 1..4, do: MarketLedger.player(1_000_000)
      [a, b, c, d] = players
      credits_in = MarketLedger.credits()
      assert credits_in == 4_000_000

      # items arrive from "bags": every escrow adds to the count we put in
      sold = fn p, q, price, extra -> sell(p, q, price, extra) end
      minted = 0

      {:ok, r1} = sold.(a, 30, 100, [])
      {:ok, r2} = sold.(b, 20, 90, [])
      minted = minted + 50
      {:ok, _} = buy(c, 25, 100)
      {:ok, r3} = buy(d, 40, 95)
      {:ok, _} = sold.(c, 5, 80, [])
      minted = minted + 5
      {:ok, _} = Marketplace.cancel_order(r1.order.id, a.id, opts())
      {:ok, _} = Marketplace.cancel_order(r3.order.id, d.id, opts())
      _ = r2

      later = DateTime.add(@now, 8 * 86_400, :second)
      Marketplace.expire_orders(opts(now: later))

      # whatever the fees destroyed
      destroyed = Enum.reduce(Marketplace.recent_trades(limit: 1000), 0, &(&1.fee + &2))
      # two buy orders paid the 500 minimum tax
      taxes = 500 * 2
      assert MarketLedger.credits() + destroyed + taxes == credits_in
      assert MarketLedger.items(@item) == minted
    end
  end

  # ===========================================================================
  # Auction house
  # ===========================================================================

  defp item(extra \\ %{}) do
    Map.merge(
      %{item_id: 4_001, quantity: 1, max_stack: 1, durability: 80, max_durability: 100, bound: false, charges: nil, family: 1, category: 2, type: 3, quality: 4, level: 20},
      extra
    )
  end

  defp post(seller, min_bid, buyout, extra \\ []) do
    Marketplace.post_auction(
      %{seller_id: seller.id, item: Keyword.get(extra, :item, item()), min_bid: min_bid, buyout: buyout, fee: Keyword.get(extra, :fee, 100)},
      opts(Keyword.drop(extra, [:item, :fee]) |> Keyword.put_new(:escrow, fn -> :ok end))
    )
  end

  defp bid(auction, bidder, amount, extra \\ []), do: Marketplace.bid(auction.id, bidder.id, amount, opts(extra))

  describe "listing" do
    test "the fee is taken, the item held and the snapshot kept" do
      seller = MarketLedger.player(1_000)
      assert {:ok, r} = post(seller, 500, 5_000)
      assert r.balance == 900
      assert r.auction.durability == 80
      assert r.auction.expires_at == DateTime.add(@now, 7 * 86_400, :second)
      assert Marketplace.holdings().items == %{4_001 => 1}
    end

    test "not enough for the fee, a buyout below the minimum, the listing limit" do
      poor = MarketLedger.player(50)
      assert {:error, :not_enough_cash} = post(poor, 500, 5_000)
      rich = MarketLedger.player(10_000)
      assert {:error, :bid_too_high} = post(rich, 500, 400)
      assert {:ok, _} = post(rich, 500, 0, listing_limit: 1)
      assert {:error, :too_many_orders} = post(rich, 500, 0, listing_limit: 1)
      assert MarketLedger.gold(rich.id) == 9_900
    end

    test "an escrow failure undoes the fee" do
      seller = MarketLedger.player(1_000)
      assert {:error, {:escrow, :gone}} = post(seller, 500, 0, escrow: fn -> {:error, :gone} end)
      assert MarketLedger.gold(seller.id) == 1_000
    end
  end

  describe "bids" do
    setup do
      seller = MarketLedger.player(1_000)
      a = MarketLedger.player(10_000)
      b = MarketLedger.player(10_000)
      {:ok, %{auction: auction}} = post(seller, 500, 5_000)
      %{seller: seller, a: a, b: b, auction: auction}
    end

    test "a bid is held; the next bid refunds the one it beats by mail", %{a: a, b: b, auction: auction} do
      assert {:ok, r1} = bid(auction, a, 600)
      assert r1.kind == :bid
      assert MarketLedger.gold(a.id) == 9_400

      assert {:ok, r2} = bid(auction, b, 700)
      assert r2.outbid == a.id
      assert MarketLedger.gold(b.id) == 9_300
      assert %{credits: 600} = MarketLedger.mailbox(a.id)
      assert {_, :auction_outbid, _} = Enum.find(r2.notices, &(elem(&1, 1) == :auction_outbid))
      assert Marketplace.holdings().bids == 700
    end

    test "refusals", %{seller: seller, a: a, b: b, auction: auction} do
      assert {:error, :own_item} = bid(auction, seller, 600)
      assert {:error, :bid_too_low} = bid(auction, a, 499)
      assert {:ok, _} = bid(auction, a, 600)
      assert {:error, :already_has_bid} = bid(auction, a, 700)
      assert {:error, :bid_too_low} = bid(auction, b, 600)
      assert {:error, :bid_too_high} = bid(auction, b, 5_001)
      poor = MarketLedger.player(10)
      assert {:error, :not_enough_cash} = bid(auction, poor, 700)
      assert {:error, :not_found} = Marketplace.bid(0, b.id, 700, opts())
      assert MarketLedger.gold(b.id) == 10_000
    end

    test "the bid limit counts the auctions a bidder leads", %{seller: seller, a: a, auction: auction} do
      {:ok, %{auction: second}} = post(seller, 100, 0, fee: 0)
      assert {:ok, _} = bid(auction, a, 600, bid_limit: 1)
      assert {:error, :too_many_bids} = bid(second, a, 100, bid_limit: 1)
    end

    test "a bid after the end is not found", %{a: a, auction: auction} do
      later = DateTime.add(@now, 8 * 86_400, :second)
      assert {:error, :not_found} = bid(auction, a, 600, now: later)
    end

    test "a buyout sells at once: the seller is paid less the cut, the buyer gets the item, the leader is refunded", %{seller: seller, a: a, b: b, auction: auction} do
      {:ok, _} = bid(auction, a, 600)
      assert {:ok, r} = bid(auction, b, 5_000)
      assert r.kind == :buyout
      assert r.auction.status == :sold
      assert MarketLedger.gold(b.id) == 5_000
      assert %{credits: 600} = MarketLedger.mailbox(a.id)
      assert %{credits: 4_400} = MarketLedger.mailbox(seller.id)
      assert %{items: 1} = MarketLedger.mailbox(b.id)
      assert {:error, :not_found} = bid(auction, MarketLedger.player(10_000), 5_000)
    end

    test "the leader can buy out and only pays the difference", %{a: a, auction: auction} do
      {:ok, _} = bid(auction, a, 600)
      assert {:ok, r} = bid(auction, a, 5_000)
      assert r.debits == 4_400
      assert MarketLedger.gold(a.id) == 5_000
      assert %{items: 1} = MarketLedger.mailbox(a.id)
    end

    test "two buyers of one listing: one wins, the other is refused", %{a: a, b: b, auction: auction} do
      assert {:ok, _} = bid(auction, a, 5_000)
      assert {:error, :not_found} = bid(auction, b, 5_000)
      assert MarketLedger.gold(b.id) == 10_000
    end
  end

  describe "ending" do
    setup do
      seller = MarketLedger.player(1_000)
      a = MarketLedger.player(10_000)
      {:ok, %{auction: auction}} = post(seller, 500, 5_000)
      %{seller: seller, a: a, auction: auction}
    end

    test "with a bid the leader wins at the end", %{seller: seller, a: a, auction: auction} do
      {:ok, _} = bid(auction, a, 800)
      later = DateTime.add(@now, 7 * 86_400 + 1, :second)
      assert [%{auction: %{status: :sold}}] = Marketplace.expire_auctions(opts(now: later))
      assert %{credits: 704} = MarketLedger.mailbox(seller.id)
      assert %{items: 1} = MarketLedger.mailbox(a.id)
      assert [] = Marketplace.expire_auctions(opts(now: later))
    end

    test "with no bid the item goes back to the seller by mail", %{seller: seller, auction: auction} do
      later = DateTime.add(@now, 7 * 86_400 + 1, :second)
      assert [%{auction: %{status: :expired}, notices: [{seller_id, :auction_expired, _}]}] = Marketplace.expire_auctions(opts(now: later))
      assert seller_id == seller.id
      assert %{items: 1, credits: 0} = MarketLedger.mailbox(seller.id)
      %{mails: [mail]} = MarketLedger.mailbox(seller.id)
      assert mail.subject =~ "Expired"
      assert [%{durability: 80}] = mail.attachments
      _ = auction
    end

    test "a leader whose character is gone forfeits: the item returns to the seller", %{seller: seller, a: a, auction: auction} do
      {:ok, _} = bid(auction, a, 800)
      BezgelorDb.Repo.delete!(a)
      later = DateTime.add(@now, 7 * 86_400 + 1, :second)
      assert [%{auction: %{status: :expired}}] = Marketplace.expire_auctions(opts(now: later))
      assert %{items: 1} = MarketLedger.mailbox(seller.id)
    end
  end

  describe "cancelling a listing" do
    test "without a bid the item comes back by mail; the fee is not refunded" do
      seller = MarketLedger.player(1_000)
      {:ok, %{auction: auction}} = post(seller, 500, 0)
      other = MarketLedger.player()
      assert {:error, :not_found} = Marketplace.cancel_auction(auction.id, other.id, opts())
      assert {:ok, _} = Marketplace.cancel_auction(auction.id, seller.id, opts())
      assert %{items: 1} = MarketLedger.mailbox(seller.id)
      assert MarketLedger.gold(seller.id) == 900
      assert {:error, :not_found} = Marketplace.cancel_auction(auction.id, seller.id, opts())
    end

    test "an auction that ends in the next month can be cancelled until it ends, not after" do
      seller = MarketLedger.player(2_000)
      listed = ~U[2026-10-28 12:00:00.000000Z]
      {:ok, %{auction: kept}} = post(seller, 500, 0, now: listed)
      {:ok, %{auction: over}} = post(seller, 500, 0, now: listed)
      assert kept.expires_at.month == 11

      assert {:ok, _} = Marketplace.cancel_auction(kept.id, seller.id, opts(now: DateTime.add(listed, 60, :second)))

      past_end = DateTime.add(over.expires_at, 1, :second)
      assert {:error, :not_found} = Marketplace.cancel_auction(over.id, seller.id, opts(now: past_end))
    end

    test "with a bid the seller cannot; an admin can and the leader is refunded" do
      seller = MarketLedger.player(1_000)
      a = MarketLedger.player(10_000)
      {:ok, %{auction: auction}} = post(seller, 500, 0)
      {:ok, _} = bid(auction, a, 600)
      assert {:error, :already_has_bid} = Marketplace.cancel_auction(auction.id, seller.id, opts())
      assert {:ok, r} = Marketplace.admin_cancel_auction(auction.id, opts(admin_account_id: 7))
      assert r.refund_credits == 600
      assert %{credits: 600} = MarketLedger.mailbox(a.id)
      assert %{items: 1} = MarketLedger.mailbox(seller.id)
    end
  end

  describe "search" do
    setup do
      seller = MarketLedger.player(100_000)

      for {id, min, buy, fam, cat, type, quality, level} <- [
            {1, 100, 1_000, 1, 1, 1, 2, 5},
            {2, 300, 0, 1, 1, 2, 3, 10},
            {3, 200, 2_000, 1, 2, 3, 4, 20},
            {4, 50, 500, 2, 5, 6, 1, 40}
          ] do
        {:ok, _} = post(seller, min, buy, item: item(%{item_id: id, family: fam, category: cat, type: type, quality: quality, level: level}), fee: 0)
      end

      :ok
    end

    defp ids({_total, auctions}), do: Enum.map(auctions, & &1.item_id)

    test "by family, category, type and item ids" do
      assert ids(Marketplace.search_auctions(now: @now, family: 1)) == [1, 3, 2]
      assert ids(Marketplace.search_auctions(now: @now, family: 1, category: 2)) == [3]
      assert ids(Marketplace.search_auctions(now: @now, type: 6)) == [4]
      assert ids(Marketplace.search_auctions(now: @now, item_ids: [2, 4])) == [4, 2]
    end

    test "quality, level and buyout filters" do
      assert ids(Marketplace.search_auctions(now: @now, quality: {3, 4})) == [3, 2]
      assert ids(Marketplace.search_auctions(now: @now, level: {10, 20})) == [3, 2]
      assert ids(Marketplace.search_auctions(now: @now, buyout_max: 1_000)) == [4, 1]
    end

    test "sort and reverse" do
      assert ids(Marketplace.search_auctions(now: @now, sort: :min_bid)) == [4, 1, 3, 2]
      assert ids(Marketplace.search_auctions(now: @now, sort: :min_bid, reverse?: true)) == [2, 3, 1, 4]
      assert ids(Marketplace.search_auctions(now: @now, sort: :buyout)) == [4, 1, 3, 2]
    end

    test "paging" do
      assert {4, [_, _]} = Marketplace.search_auctions(now: @now, page_size: 2, page: 0)
      assert {4, [_, _]} = Marketplace.search_auctions(now: @now, page_size: 2, page: 1)
      assert {4, []} = Marketplace.search_auctions(now: @now, page_size: 2, page: 2)
    end

    test "a post filter for what the database cannot decide, paged after filtering" do
      {total, auctions} =
        Marketplace.search_auctions(now: @now, post_filter: &(&1.item_id in [1, 2, 3]), page_size: 2, page: 1)

      assert total == 3
      assert length(auctions) == 1
    end

    test "ended auctions are not listed; owned auctions include the ones a character leads" do
      later = DateTime.add(@now, 8 * 86_400, :second)
      assert {0, []} = Marketplace.search_auctions(now: later)

      bidder = MarketLedger.player(10_000)
      [first | _] = Marketplace.list_auctions()
      {:ok, _} = Marketplace.bid(first.id, bidder.id, first.min_bid, opts())
      assert [%{id: id}] = Marketplace.owned_auctions(bidder.id, @now)
      assert id == first.id
    end
  end

  # Client test #141: "sold for 1059", "at 150 each (3000)".
  describe "amounts in the mail's text" do
    defp messages(player),
      do: MarketLedger.mailbox(player.id).mails |> Enum.map(& &1.message) |> Enum.sort()

    test "the auction house names them in coins" do
      seller = MarketLedger.player(1_000)
      first = MarketLedger.player(10_000)
      winner = MarketLedger.player(10_000)
      {:ok, %{auction: auction}} = post(seller, 500, 0)
      {:ok, _} = bid(auction, first, 500)
      {:ok, _} = bid(auction, winner, 1_059)
      Marketplace.expire_auctions(opts(now: DateTime.add(@now, 8 * 86_400, :second)))

      assert messages(first) == ["You were outbid on 1 x Widget. Your bid of 5s is returned."]
      assert messages(winner) == ["You won 1 x Widget for 10s 59c."]

      assert messages(seller) == [
               "Your 1 x Widget sold for 10s 59c. The auction house kept 1s 27c."
             ]
    end

    test "a cancelled auction names the bid it returns in coins" do
      seller = MarketLedger.player(1_000)
      bidder = MarketLedger.player(5_000_000)
      {:ok, %{auction: auction}} = post(seller, 500, 0)
      {:ok, _} = bid(auction, bidder, 2_030_501)
      {:ok, _} = Marketplace.cancel_auction(auction.id, :any, opts(admin: true))

      assert [message] = messages(bidder)
      assert message =~ "Your bid of 2p 3g 5s 1c is returned."
    end

    test "the commodity exchange names them in coins, on both sides" do
      seller = MarketLedger.player()
      buyer = MarketLedger.player(100_000)
      {:ok, _} = sell(seller, 20, 150)
      {:ok, _} = buy(buyer, 20, 150)

      assert messages(seller) == [
               "Your sell order sold 20 x Widget at 1s 50c each (30s). The exchange kept 3s 60c."
             ]

      assert messages(buyer) == ["You bought 20 x Widget for 30s."]

      {:ok, _} = buy(buyer, 20, 150)
      {:ok, _} = sell(seller, 20, 150)
      assert "Your buy order bought 20 x Widget at 1s 50c each (30s)." in messages(buyer)
      assert "You sold 20 x Widget. The exchange kept 3s 60c." in messages(seller)

      {:ok, %{order: order}} = buy(buyer, 1, 150)
      {:ok, _} = Marketplace.cancel_order(order.id, buyer.id, opts())

      assert Enum.any?(
               messages(buyer),
               &(&1 =~ "Your buy order for 1 x Widget at 1s 50c each was cancelled.")
             )
    end
  end

  describe "conservation with auctions" do
    test "bids, outbids, buyouts, cancels and endings keep the books balanced" do
      seller = MarketLedger.player(10_000)
      a = MarketLedger.player(50_000)
      b = MarketLedger.player(50_000)
      credits_in = MarketLedger.credits()

      {:ok, %{auction: x}} = post(seller, 500, 4_000)
      {:ok, %{auction: y}} = post(seller, 500, 0)
      {:ok, %{auction: z}} = post(seller, 500, 0)
      {:ok, _} = bid(x, a, 600)
      {:ok, _} = bid(x, b, 700)
      {:ok, _} = bid(y, a, 900)
      {:ok, _} = bid(x, a, 4_000)
      {:ok, _} = Marketplace.cancel_auction(z.id, seller.id, opts())
      later = DateTime.add(@now, 8 * 86_400, :second)
      Marketplace.expire_auctions(opts(now: later))

      cuts = div(4_000 * 12, 100) + div(900 * 12, 100)
      fees = 300
      assert MarketLedger.credits() + cuts + fees == credits_in
      assert MarketLedger.items(4_001) == 3
      assert Marketplace.holdings().credits == 0
    end
  end
end
