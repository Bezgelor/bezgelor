defmodule BezgelorDb.Marketplace do
  @moduledoc """
  The commodity exchange (CX) and the auction house (AH): every money and item
  movement of both, each one a single database transaction.

  ## Where things are held

  Nothing is held in a process. A sell order's items are the order row's
  `remaining` count; a buy order's credits are `remaining * unit_price`; an
  auction's item is the snapshot on its row and the leading bid is its
  `current_bid`. Whatever leaves a player (credits, bag items) leaves in the
  same transaction that creates the row holding it, and whatever comes back
  (proceeds, refunds, bought and returned items) is **mailed** in the same
  transaction that closes the row (`BezgelorDb.Marketplace.Mailer`), so a crash
  or a restart at any point leaves the books balanced: every credit and every
  item is in a wallet, a bag, an open row or a mail, except what the
  fees destroyed.

  ## Concurrency

  A CX order locks its commodity (`pg_advisory_xact_lock`) while it matches, then
  the resting orders it fills (`FOR UPDATE`); an auction operation locks the
  auction row. Two buyers of one listing queue up on the row; the second sees
  the auction sold and gets `:not_found`. A cancel locks only the row, so it
  never waits for a match on another commodity.

  ## Returns

  The operations return `{:ok, result}` or `{:error, reason}` and never raise on
  a refusal. A result carries what the world server needs after the commit:
  `mails` (to push to online recipients), `notices` (`{character_id, kind,
  payload}` for the packets other players get), `events` (`{name, attrs}`
  for `Bezgelor.Events.emit/2`; the database layer cannot call it) and
  `debits`, the credits taken from the acting character.

  The rules (price-time priority, the trade at the resting order's price, the
  fees) are explained in `docs/research/2026-10-12-marketplace.md`; the pure
  matching rule is `BezgelorDb.Marketplace.Matching`.
  """

  import Ecto.Query

  alias BezgelorDb.Mail
  alias BezgelorDb.Marketplace.{Mailer, Matching, Settings}
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{Character, MarketAuction, MarketOrder, MarketTrade}

  # pg_advisory_xact_lock(namespace, commodity item id)
  @lock_namespace 7_314_001
  # An order can fill at most `max_quantity` (200) units, each resting order
  # holds at least one: more than this many resting orders are never needed.
  @book_depth 250

  # The client sends 64-bit numbers; a column is a signed 64-bit integer and a purse cannot
  # hold more than this many copper anyway (a billion platinum). Anything above is refused
  # before the database sees it.
  @max_amount 1_000_000_000_000_000
  @max_id 9_223_372_036_854_775_807

  @type result :: {:ok, map()} | {:error, term()}

  # ============================================================================
  # Commodity exchange
  # ============================================================================

  @doc """
  Post a buy or sell order.

  `params`: `character_id`, `item_id`, `side` (`:buy`/`:sell`), `quantity`,
  `unit_price` (copper; the limit price), `immediate?` (Buy Now / Sell Now: fill
  whole now or refuse; never rests).

  Options: `:settings`, `:now`, `:order_limit` (open orders of this side the
  character may have), `:escrow` (a function run inside the transaction that
  takes a sell order's items from the seller's bags: `:ok` or `{:error, reason}`).

  The order first fills against the opposite side of the book, cheapest sell or
  highest buy first, oldest first, at the **resting order's price**; what is
  left rests until `order_days` pass. A buy order pays what it buys at the
  resting prices, holds `left * unit_price` for what rests, and pays the buy
  tax once (on `unit_price * quantity`; for an immediate order on what it
  actually spent). Each fill pays the seller `total - cut`; the cut is destroyed.
  Everyone's payout is mailed.

  Errors: `:order_too_big`, `:too_many_orders`, `:not_enough_cash`,
  `:cannot_fill_order` (an immediate order that fills nothing),
  `:not_enough_to_fill_quantity` (an immediate order that fills part),
  `{:escrow, reason}`.
  """
  @spec place_order(map(), keyword()) :: result()
  def place_order(params, opts \\ []) do
    s = Keyword.get(opts, :settings, %Settings{})
    now = Keyword.get(opts, :now, DateTime.utc_now())

    transaction(fn -> do_place_order(params, s, now, opts) end)
  end

  defp do_place_order(params, s, now, opts) do
    %{character_id: cid, item_id: item_id, side: side, quantity: quantity, unit_price: limit} = params
    immediate? = Map.get(params, :immediate?, false)

    cond do
      quantity < 1 or limit < 1 -> rollback(:item_bad_id)
      quantity > s.max_quantity or limit > @max_amount -> rollback(:order_too_big)
      true -> :ok
    end

    lock_commodity!(item_id)

    case {side, Keyword.get(opts, :escrow)} do
      {:sell, fun} when is_function(fun, 0) ->
        case fun.() do
          :ok -> :ok
          {:error, reason} -> rollback({:escrow, reason})
        end

      _ ->
        :ok
    end

    opposite = opposite(side)
    book = lock_book(item_id, opposite, side, limit, now)
    plan = Matching.plan(side, limit, quantity, book)

    cond do
      immediate? and plan.filled == 0 -> rollback(:cannot_fill_order)
      immediate? and plan.left > 0 -> rollback(:not_enough_to_fill_quantity)
      true -> :ok
    end

    rests = if immediate?, do: 0, else: plan.left

    if rests > 0 do
      case Keyword.get(opts, :order_limit) do
        nil -> :ok
        max -> if open_count(cid, side, now) >= max, do: rollback(:too_many_orders)
      end
    end

    spent = plan.fills |> Enum.map(&(&1.quantity * &1.price)) |> Enum.sum()

    {tax, balance} =
      if side == :buy do
        tax_base = if immediate?, do: spent, else: limit * quantity
        tax = Settings.buy_tax(s, tax_base)

        case Mail.adjust_credits(cid, -(spent + rests * limit + tax)) do
          {:ok, balance} -> {tax, balance}
          {:error, :insufficient_funds} -> rollback(:not_enough_cash)
        end
      else
        {0, nil}
      end

    status = if rests > 0, do: :open, else: :filled

    {:ok, order} =
      %MarketOrder{}
      |> MarketOrder.changeset(%{
        character_id: cid,
        item_id: item_id,
        side: side,
        unit_price: limit,
        quantity: quantity,
        remaining: rests,
        tax_paid: tax,
        status: status,
        listed_at: now,
        expires_at: DateTime.add(now, s.order_days * 86_400, :second),
        closed_at: if(status == :filled, do: now)
      })
      |> Repo.insert()

    applied = Enum.map(plan.fills, &apply_fill(&1, order, s, now))

    taker_mails = deliver_taker(order, applied, s, now)
    maker_mails = Enum.flat_map(applied, & &1.mails)

    fees = Enum.reduce(applied, 0, &(&1.cut + &2))
    received = Enum.reduce(applied, 0, &(&1.net + &2))

    events =
      [{:market_order_placed, %{character_id: cid, item_id: item_id, order_id: order.id, side: side, quantity: quantity, unit_price: limit, immediate: immediate?, rests: rests, amount: rests * limit}}] ++
        if(tax > 0, do: [{:market_fee, %{character_id: cid, item_id: item_id, kind: :buy_tax, amount: tax, order_id: order.id, sink: :market}}], else: []) ++
        Enum.flat_map(applied, & &1.events)

    %{
      order: if(rests > 0, do: order),
      posted: order,
      side: side,
      quantity: quantity,
      filled: plan.filled,
      rests: rests,
      spent: spent,
      received: received,
      tax: tax,
      fees: fees,
      debits: if(side == :buy, do: spent + rests * limit + tax, else: 0),
      balance: balance,
      fills: Enum.map(applied, & &1.fill),
      mails: taker_mails ++ maker_mails,
      notices: Enum.flat_map(applied, & &1.notices),
      events: events
    }
  end

  # One fill: the resting (maker) order gives up `quantity` units; the trade is recorded and
  # the maker's side of it mailed. Returns the maker's mails, notices and events and the numbers.
  defp apply_fill(%{order: maker, quantity: q, price: price}, taker, s, now) do
    total = q * price
    cut = Settings.cut(s, total)
    net = total - cut
    remaining = maker.remaining - q
    status = if remaining == 0, do: :filled, else: :open

    {1, _} =
      from(o in MarketOrder, where: o.id == ^maker.id and o.status == :open and o.remaining == ^maker.remaining)
      |> Repo.update_all(set: [remaining: remaining, status: status, closed_at: if(status == :filled, do: now), updated_at: now])

    {buyer, seller, buy_order, sell_order} =
      if taker.side == :buy,
        do: {taker.character_id, maker.character_id, taker.id, maker.id},
        else: {maker.character_id, taker.character_id, maker.id, taker.id}

    Repo.insert!(%MarketTrade{
      item_id: maker.item_id,
      unit_price: price,
      quantity: q,
      total: total,
      fee: cut,
      buy_order_id: buy_order,
      sell_order_id: sell_order,
      buyer_id: buyer,
      seller_id: seller,
      at: now
    })

    name = s.item_name.(maker.item_id)

    mails =
      if maker.side == :sell do
        Mailer.deliver(maker.character_id, :commodity,
          settings: s,
          now: now,
          credits: net,
          subject: "Sold: #{q} x #{name}",
          message:
            "Your sell order sold #{q} x #{name} at #{money(price)} each (#{money(total)}). The exchange kept #{money(cut)}."
        )
      else
        Mailer.deliver(maker.character_id, :commodity,
          settings: s,
          now: now,
          items: [{maker.item_id, q}],
          subject: "Bought: #{q} x #{name}",
          message:
            "Your buy order bought #{q} x #{name} at #{money(price)} each (#{money(total)})."
        )
      end

    after_fill = %{maker | remaining: remaining, status: status}

    %{
      fill: %{maker_order_id: maker.id, maker_id: maker.character_id, quantity: q, price: price, total: total, cut: cut, net: net},
      cut: cut,
      net: net,
      buyer_id: buyer,
      seller_id: seller,
      quantity: q,
      price: price,
      mails: mails,
      notices: [{maker.character_id, if(status == :filled, do: :order_removed, else: :order_partial), %{order: after_fill, type: :fill}}],
      events: [
        {:market_trade,
         %{
           character_id: taker.character_id,
           participant_character_ids: [maker.character_id],
           item_id: maker.item_id,
           quantity: q,
           unit_price: price,
           amount: total,
           fee: cut,
           buyer_character_id: buyer,
           seller_character_id: seller,
           buy_order_id: buy_order,
           sell_order_id: sell_order
         }},
        {:market_fee, %{character_id: seller, item_id: maker.item_id, kind: :commodity_cut, amount: cut, sink: :market}}
      ]
    }
  end

  # What the incoming order receives from its fills: the items it bought or the proceeds it sold for.
  defp deliver_taker(_order, [], _s, _now), do: []

  defp deliver_taker(order, applied, s, now) do
    q = Enum.reduce(applied, 0, &(&1.quantity + &2))
    name = s.item_name.(order.item_id)

    if order.side == :buy do
      spent = Enum.reduce(applied, 0, &(&1.quantity * &1.price + &2))

      Mailer.deliver(order.character_id, :commodity,
        settings: s,
        now: now,
        items: [{order.item_id, q}],
        subject: "Bought: #{q} x #{name}",
        message: "You bought #{q} x #{name} for #{money(spent)}."
      )
    else
      net = Enum.reduce(applied, 0, &(&1.net + &2))
      fees = Enum.reduce(applied, 0, &(&1.cut + &2))

      Mailer.deliver(order.character_id, :commodity,
        settings: s,
        now: now,
        credits: net,
        subject: "Sold: #{q} x #{name}",
        message: "You sold #{q} x #{name}. The exchange kept #{money(fees)}."
      )
    end
  end

  @doc """
  Cancel an open order. Only its owner may, unless `admin: true`. The unfilled
  part comes back by mail: the held credits of a buy order (the tax stays
  paid), the items of a sell order. `{:error, :not_found}` when there is no such
  open order of that character (already filled, cancelled or expired).
  """
  @spec cancel_order(integer(), integer() | :any, keyword()) :: result()
  def cancel_order(order_id, character_id, opts \\ [])

  def cancel_order(order_id, _character_id, _opts) when not is_integer(order_id) or order_id < 0 or order_id > @max_id,
    do: {:error, :not_found}

  def cancel_order(order_id, character_id, opts) do
    s = Keyword.get(opts, :settings, %Settings{})
    now = Keyword.get(opts, :now, DateTime.utc_now())
    reason = Keyword.get(opts, :reason, :cancelled)

    transaction(fn ->
      order =
        from(o in MarketOrder, where: o.id == ^order_id and o.status == :open, lock: "FOR UPDATE")
        |> then(fn q -> if character_id == :any, do: q, else: where(q, [o], o.character_id == ^character_id) end)
        |> Repo.one()

      if is_nil(order), do: rollback(:not_found)
      close_order!(order, reason, s, now, Keyword.take(opts, [:admin_account_id]))
    end)
  end

  @doc "Cancel any open order (portal GM action): refund as a cancel does."
  @spec admin_cancel_order(integer(), keyword()) :: result()
  def admin_cancel_order(order_id, opts \\ []), do: cancel_order(order_id, :any, opts)

  # Close an open, locked order as cancelled or expired and mail back what it held.
  defp close_order!(order, reason, s, now, extra) do
    status = if reason == :expired, do: :expired, else: :cancelled
    name = s.item_name.(order.item_id)

    {1, _} =
      from(o in MarketOrder, where: o.id == ^order.id and o.status == :open)
      |> Repo.update_all(set: [status: status, closed_at: now, updated_at: now])

    mails =
      if order.side == :buy do
        Mailer.deliver(order.character_id, :commodity,
          settings: s,
          now: now,
          credits: order.remaining * order.unit_price,
          subject: "#{label(status)}: buy order for #{name}",
          message:
            "Your buy order for #{order.remaining} x #{name} at #{money(order.unit_price)} each was #{status}. The credits it held are returned."
        )
      else
        Mailer.deliver(order.character_id, :commodity,
          settings: s,
          now: now,
          items: [{order.item_id, order.remaining}],
          subject: "#{label(status)}: sell order for #{name}",
          message:
            "Your sell order for #{order.remaining} x #{name} at #{money(order.unit_price)} each was #{status}. The items are returned."
        )
      end

    closed = %{order | status: status, closed_at: now}

    %{
      order: closed,
      mails: mails,
      refund_credits: if(order.side == :buy, do: order.remaining * order.unit_price, else: 0),
      refund_items: if(order.side == :sell, do: order.remaining, else: 0),
      notices: [{order.character_id, :order_removed, %{order: closed, type: if(status == :expired, do: :expire, else: :cancel)}}],
      events: [
        {if(status == :expired, do: :market_order_expired, else: :market_order_cancelled),
         %{
           character_id: order.character_id,
           item_id: order.item_id,
           order_id: order.id,
           side: order.side,
           remaining: order.remaining,
           unit_price: order.unit_price,
           amount: order.remaining * order.unit_price,
           admin_account_id: Keyword.get(extra, :admin_account_id)
         }}
      ]
    }
  end

  defp label(:expired), do: "Expired"
  defp label(_), do: "Cancelled"

  @doc """
  Expire open orders whose time is up: each in its own transaction (a crash in
  the middle leaves the rest for the next sweep), at most `limit` per call.
  Returns the results of `close_order!` for the orders closed.
  """
  @spec expire_orders(keyword()) :: [map()]
  def expire_orders(opts \\ []) do
    s = Keyword.get(opts, :settings, %Settings{})
    now = Keyword.get(opts, :now, DateTime.utc_now())
    limit = Keyword.get(opts, :limit, 100)
    hook = Keyword.get(opts, :after_each)

    ids =
      from(o in MarketOrder, where: o.status == :open and o.expires_at <= ^now, order_by: o.expires_at, limit: ^limit, select: o.id)
      |> Repo.all()

    Enum.flat_map(ids, fn id ->
      result =
        transaction(fn ->
          order = from(o in MarketOrder, where: o.id == ^id and o.status == :open and o.expires_at <= ^now, lock: "FOR UPDATE SKIP LOCKED") |> Repo.one()
          if is_nil(order), do: rollback(:gone)
          close_order!(order, :expired, s, now, [])
        end)

      if hook, do: hook.(id)

      case result do
        {:ok, closed} -> [closed]
        {:error, _} -> []
      end
    end)
  end

  @doc """
  One commodity's open book in one query: the open, unexpired orders of both
  sides grouped by side and unit price (remaining units summed, earliest listed
  and expiry). Returns the units and the three average prices (best 1, 10 and
  50 units) per side and its best `n` price levels, ordered as the client
  shows them (buy highest first, sell lowest first).
  """
  @spec commodity_book(integer(), DateTime.t(), pos_integer()) :: map()
  def commodity_book(item_id, now \\ DateTime.utc_now(), n \\ 10) do
    rows =
      from(o in MarketOrder,
        where: o.item_id == ^item_id and o.status == :open and o.expires_at > ^now and o.remaining > 0,
        group_by: [o.side, o.unit_price],
        select: {o.side, o.unit_price, sum(o.remaining), min(o.listed_at), min(o.expires_at)}
      )
      |> Repo.all()

    levels =
      for {side, price, qty, listed, expires} <- rows do
        %{side: side, unit_price: price, quantity: to_int(qty), listed_at: listed, expires_at: expires}
      end

    buys = sort_levels(levels, :buy)
    sells = sort_levels(levels, :sell)

    %{
      item_id: item_id,
      buy_units: total_units(buys),
      sell_units: total_units(sells),
      buy_prices: Matching.top_prices(:buy, as_orders(buys)),
      sell_prices: Matching.top_prices(:sell, as_orders(sells)),
      buy_levels: Enum.take(buys, n),
      sell_levels: Enum.take(sells, n)
    }
  end

  # Each price level is a single resting order for the average calculation:
  # Matching reads only unit_price, remaining and id, and levels at one price
  # are interchangeable there.
  defp as_orders(levels), do: Enum.map(levels, &%{id: 0, unit_price: &1.unit_price, remaining: &1.quantity})
  defp total_units(levels), do: Enum.reduce(levels, 0, &(&1.quantity + &2))

  defp sort_levels(levels, :buy), do: levels |> Enum.filter(&(&1.side == :buy)) |> Enum.sort_by(&{-&1.unit_price, &1.listed_at})
  defp sort_levels(levels, :sell), do: levels |> Enum.filter(&(&1.side == :sell)) |> Enum.sort_by(&{&1.unit_price, &1.listed_at})

  @doc """
  What the exchange shows for a commodity: units and the three average prices
  (best 1, 10 and 50 units) per side, from open orders that have not expired.
  """
  @spec commodity_stats(integer(), DateTime.t()) :: map()
  def commodity_stats(item_id, now \\ DateTime.utc_now()) do
    book = commodity_book(item_id, now)

    %{
      item_id: item_id,
      buy_units: book.buy_units,
      sell_units: book.sell_units,
      buy_prices: book.buy_prices,
      sell_prices: book.sell_prices
    }
  end

  @doc "The best `n` price levels of a commodity per side as `%{side, unit_price, quantity}` (for the client's order list)."
  @spec price_levels(integer(), DateTime.t(), pos_integer()) :: [map()]
  def price_levels(item_id, now \\ DateTime.utc_now(), n \\ 10) do
    book = commodity_book(item_id, now, n)
    book.buy_levels ++ book.sell_levels
  end

  @doc "A character's open orders, oldest first."
  @spec owned_orders(integer(), DateTime.t()) :: [MarketOrder.t()]
  def owned_orders(character_id, now \\ DateTime.utc_now()) do
    from(o in MarketOrder, where: o.character_id == ^character_id and o.status == :open and o.expires_at > ^now, order_by: o.id)
    |> Repo.all()
  end

  @doc "An order by id (any status), or nil."
  def get_order(id) when is_integer(id) and id >= 0 and id <= @max_id, do: Repo.get(MarketOrder, id)
  def get_order(_id), do: nil

  @doc """
  Trades of a commodity from `since`, summed per `bucket` (`"hour"` or `"day"`):
  `[%{at, trades, units, volume, avg_price, low, high}]`, oldest first.
  """
  @spec price_history(integer() | nil, DateTime.t(), String.t()) :: [map()]
  def price_history(item_id, since, bucket \\ "hour") when bucket in ["hour", "day", "minute"] do
    %{columns: cols, rows: rows} =
      Repo.query!(
        """
        SELECT date_trunc('#{bucket}', at) AS at, count(*) AS trades, sum(quantity) AS units, sum(total) AS volume,
               (sum(total) / nullif(sum(quantity), 0)) AS avg_price, min(unit_price) AS low, max(unit_price) AS high
        FROM market_trades
        WHERE at >= $1 AND ($2::int IS NULL OR item_id = $2)
        GROUP BY 1 ORDER BY 1
        """,
        [since, item_id]
      )

    for row <- rows do
      cols |> Enum.map(&String.to_atom/1) |> Enum.zip(Enum.map(row, &num/1)) |> Map.new()
    end
  end

  @doc "Most recent trades (newest first), optionally of one item."
  @spec recent_trades(keyword()) :: [MarketTrade.t()]
  def recent_trades(opts \\ []) do
    q = from(t in MarketTrade, order_by: [desc: t.id], limit: ^Keyword.get(opts, :limit, 50))
    q = if item = opts[:item_id], do: where(q, [t], t.item_id == ^item), else: q
    Repo.all(q)
  end

  @doc "A character's most recent commodity trades (as buyer or seller), newest first."
  @spec character_trades(integer(), pos_integer()) :: [MarketTrade.t()]
  def character_trades(character_id, limit \\ 20) do
    from(t in MarketTrade, where: t.buyer_id == ^character_id or t.seller_id == ^character_id, order_by: [desc: t.id], limit: ^limit)
    |> Repo.all()
  end

  @doc "Open commodity orders for the portal, newest first. Options: `:item_id`, `:character_id`, `:side`, `:limit`, `:offset`."
  @spec list_orders(keyword()) :: [MarketOrder.t()]
  def list_orders(opts \\ []) do
    from(o in MarketOrder, where: o.status == :open, order_by: [desc: o.id], limit: ^Keyword.get(opts, :limit, 100), offset: ^Keyword.get(opts, :offset, 0), preload: [:character])
    |> filter_orders(opts)
    |> Repo.all()
  end

  defp filter_orders(q, opts) do
    Enum.reduce(opts, q, fn
      {:item_id, v}, q when not is_nil(v) -> where(q, [o], o.item_id == ^v)
      {:character_id, v}, q when not is_nil(v) -> where(q, [o], o.character_id == ^v)
      {:side, v}, q when not is_nil(v) -> where(q, [o], o.side == ^v)
      _, q -> q
    end)
  end

  # ============================================================================
  # Auction house
  # ============================================================================

  @doc """
  List an item for auction.

  `params`: `seller_id`, `item` (an attachment map: `item_id`, `quantity`,
  `max_stack`, `durability`, `max_durability`, `bound`, `charges`, `random_seed`,
  `enchant_id`, `gem_ids`, `circuit`, `runes`, `imbuement_progress`, the copy's
  own `copy_level`, `copy_quality` and `prime_tier`, plus the search fields `family`, `category`, `type`, `quality`, `level`), `min_bid`
  (at least 1), `buyout` (0: none; otherwise at least `min_bid`), `fee` (the
  listing fee in copper, computed by the caller).

  Options: `:settings`, `:now`, `:listing_limit` (open listings the seller may
  have), `:escrow` (run inside the transaction: takes the item from the
  seller's bags; `:ok` or `{:error, reason}`).

  The listing fee is taken and never refunded. Errors: `:too_many_orders`,
  `:not_enough_cash`, `:bid_too_high` (a buyout below the minimum bid),
  `:item_bad_id`, `{:escrow, reason}`.
  """
  @spec post_auction(map(), keyword()) :: result()
  def post_auction(params, opts \\ []) do
    s = Keyword.get(opts, :settings, %Settings{})
    now = Keyword.get(opts, :now, DateTime.utc_now())

    transaction(fn ->
      %{seller_id: seller, item: item, min_bid: min_bid, buyout: buyout, fee: fee} = params

      cond do
        min_bid < 1 -> rollback(:bid_too_low)
        min_bid > @max_amount or buyout > @max_amount -> rollback(:bid_too_high)
        buyout != 0 and buyout < min_bid -> rollback(:bid_too_high)
        item.quantity < 1 -> rollback(:item_bad_id)
        true -> :ok
      end

      case Keyword.get(opts, :listing_limit) do
        nil -> :ok
        max -> if open_listings(seller, now) >= max, do: rollback(:too_many_orders)
      end

      balance =
        case Mail.adjust_credits(seller, -fee) do
          {:ok, balance} -> balance
          {:error, :insufficient_funds} -> rollback(:not_enough_cash)
        end

      case Keyword.get(opts, :escrow) do
        fun when is_function(fun, 0) ->
          case fun.() do
            :ok -> :ok
            {:error, reason} -> rollback({:escrow, reason})
          end

        _ ->
          :ok
      end

      attrs =
        item
        |> Map.take([
          :item_id, :quantity, :max_stack, :durability, :max_durability, :bound, :charges, :random_seed, :enchant_id,
          :gem_ids, :circuit, :runes, :imbuement_progress, :copy_level, :copy_quality, :prime_tier
        ])
        |> Map.merge(%{
          seller_id: seller,
          item_family: Map.get(item, :family, 0),
          item_category: Map.get(item, :category, 0),
          item_type: Map.get(item, :type, 0),
          item_quality: Map.get(item, :quality, 0),
          item_level: Map.get(item, :level, 0),
          min_bid: min_bid,
          buyout: buyout,
          fee_paid: fee,
          listed_at: now,
          expires_at: DateTime.add(now, s.auction_days * 86_400, :second)
        })

      {:ok, auction} = %MarketAuction{} |> MarketAuction.changeset(attrs) |> Repo.insert()

      %{
        auction: auction,
        fee: fee,
        debits: fee,
        balance: balance,
        mails: [],
        notices: [],
        events: [
          {:market_auction_listed, %{character_id: seller, item_id: auction.item_id, auction_id: auction.id, quantity: auction.quantity, min_bid: min_bid, buyout: buyout, amount: fee}},
          {:market_fee, %{character_id: seller, item_id: auction.item_id, kind: :listing, amount: fee, auction_id: auction.id, sink: :market}}
        ]
      }
    end)
  end

  @doc """
  Bid on an auction, or buy it out. `amount` equal to the auction's buyout is a
  buyout; anything else is a bid.

  A bid must be at least the minimum bid and above the leading bid, and not
  above the buyout. The bidder's credits (all of the bid) are held by the
  auction; the bidder they displace gets theirs back by mail at once. A buyout
  ends the auction: the seller is mailed the price less the cut, the buyer the
  item, an outbid leader the bid back.

  Options: `:settings`, `:now`, `:bid_limit` (auctions the bidder may lead at
  once). Errors: `:not_found` (gone, sold, ended), `:own_item`, `:already_has_bid`
  (already the leading bidder), `:bid_too_low`, `:bid_too_high`, `:too_many_bids`,
  `:not_enough_cash`.
  """
  @spec bid(integer(), integer(), non_neg_integer(), keyword()) :: result()
  def bid(auction_id, bidder_id, amount, opts \\ [])

  def bid(auction_id, _bidder_id, _amount, _opts) when not is_integer(auction_id) or auction_id < 0 or auction_id > @max_id,
    do: {:error, :not_found}

  def bid(_auction_id, _bidder_id, amount, _opts) when amount > @max_amount, do: {:error, :bid_too_high}

  def bid(auction_id, bidder_id, amount, opts) do
    s = Keyword.get(opts, :settings, %Settings{})
    now = Keyword.get(opts, :now, DateTime.utc_now())

    transaction(fn ->
      auction =
        from(a in MarketAuction, where: a.id == ^auction_id and a.status == :open and a.expires_at > ^now, lock: "FOR UPDATE")
        |> Repo.one()

      if is_nil(auction), do: rollback(:not_found)

      buyout? = auction.buyout > 0 and amount == auction.buyout
      leading? = auction.top_bidder_id == bidder_id

      cond do
        auction.seller_id == bidder_id -> rollback(:own_item)
        leading? and not buyout? -> rollback(:already_has_bid)
        auction.buyout > 0 and amount > auction.buyout -> rollback(:bid_too_high)
        not buyout? and (amount < auction.min_bid or amount <= auction.current_bid) -> rollback(:bid_too_low)
        true -> :ok
      end

      if not buyout? do
        case Keyword.get(opts, :bid_limit) do
          nil -> :ok
          max -> if leading_count(bidder_id, now) >= max, do: rollback(:too_many_bids)
        end
      end

      # A leader who buys out only pays the difference: their own bid is already held.
      charge = if leading?, do: amount - auction.current_bid, else: amount

      balance =
        case Mail.adjust_credits(bidder_id, -charge) do
          {:ok, balance} -> balance
          {:error, :insufficient_funds} -> rollback(:not_enough_cash)
        end

      name = s.item_name.(auction.item_id)

      {refund_mails, outbid} =
        if auction.top_bidder_id && not leading? && auction.current_bid > 0 do
          mails =
            Mailer.deliver(auction.top_bidder_id, :auction,
              settings: s,
              now: now,
              credits: auction.current_bid,
              subject: "Outbid: #{name}",
              message:
                "You were outbid on #{auction.quantity} x #{name}. Your bid of #{money(auction.current_bid)} is returned."
            )

          {mails, auction.top_bidder_id}
        else
          {[], nil}
        end

      outbid_notice = if outbid, do: [{outbid, :auction_outbid, %{auction: auction}}], else: []

      if buyout? do
        sold = settle!(auction, bidder_id, amount, s, now)

        %{
          auction: sold.auction,
          kind: :buyout,
          outbid: outbid,
          debits: charge,
          balance: balance,
          mails: refund_mails ++ sold.mails,
          notices: outbid_notice ++ sold.notices,
          events:
            [{:market_auction_bid, %{character_id: bidder_id, item_id: auction.item_id, auction_id: auction.id, amount: amount, buyout: true}}] ++
              sold.events
        }
      else
        {1, _} =
          from(a in MarketAuction, where: a.id == ^auction.id and a.status == :open)
          |> Repo.update_all(set: [current_bid: amount, top_bidder_id: bidder_id, bid_count: auction.bid_count + 1, updated_at: now])

        updated = %{auction | current_bid: amount, top_bidder_id: bidder_id, bid_count: auction.bid_count + 1}

        %{
          auction: updated,
          kind: :bid,
          outbid: outbid,
          debits: charge,
          balance: balance,
          mails: refund_mails,
          notices: outbid_notice ++ [{auction.seller_id, :auction_bid_posted, %{auction: updated}}],
          events: [
            {:market_auction_bid, %{character_id: bidder_id, participant_character_ids: Enum.reject([auction.seller_id, outbid], &is_nil/1), item_id: auction.item_id, auction_id: auction.id, amount: amount, buyout: false}}
          ]
        }
      end
    end)
  end

  # The auction ends with a buyer: the seller gets the price less the cut, the buyer the item.
  defp settle!(auction, winner_id, price, s, now) do
    cut = Settings.cut(s, price)
    net = price - cut
    name = s.item_name.(auction.item_id)

    {1, _} =
      from(a in MarketAuction, where: a.id == ^auction.id and a.status == :open)
      |> Repo.update_all(set: [status: :sold, current_bid: price, top_bidder_id: winner_id, closed_at: now, updated_at: now])

    sold = %{auction | status: :sold, current_bid: price, top_bidder_id: winner_id, closed_at: now}

    seller_mails =
      Mailer.deliver(auction.seller_id, :auction,
        settings: s,
        now: now,
        credits: net,
        subject: "Sold: #{name}",
        message:
          "Your #{auction.quantity} x #{name} sold for #{money(price)}. The auction house kept #{money(cut)}."
      )

    buyer_mails =
      Mailer.deliver(winner_id, :auction,
        settings: s,
        now: now,
        items: [MarketAuction.attachment(auction)],
        subject: "Won: #{name}",
        message: "You won #{auction.quantity} x #{name} for #{money(price)}."
      )

    %{
      auction: sold,
      mails: seller_mails ++ buyer_mails,
      cut: cut,
      net: net,
      notices: [{auction.seller_id, :auction_won, %{auction: sold}}, {winner_id, :auction_won, %{auction: sold}}],
      events: [
        {:market_auction_sold,
         %{
           character_id: winner_id,
           participant_character_ids: [auction.seller_id],
           item_id: auction.item_id,
           auction_id: auction.id,
           quantity: auction.quantity,
           amount: price,
           fee: cut,
           buyer_character_id: winner_id,
           seller_character_id: auction.seller_id,
           bids: auction.bid_count
         }},
        {:market_fee, %{character_id: auction.seller_id, item_id: auction.item_id, kind: :auction_cut, amount: cut, auction_id: auction.id, sink: :market}}
      ]
    }
  end

  @doc """
  Cancel a listing. The seller may only while it has no bid (`:already_has_bid`
  otherwise, as the client expects); `admin: true` cancels it whatever its
  state and returns the bid to the leader. The item comes back to the seller by
  mail; the listing fee is not refunded.
  """
  @spec cancel_auction(integer(), integer() | :any, keyword()) :: result()
  def cancel_auction(auction_id, seller_id, opts \\ [])

  def cancel_auction(auction_id, _seller_id, _opts) when not is_integer(auction_id) or auction_id < 0 or auction_id > @max_id,
    do: {:error, :not_found}

  def cancel_auction(auction_id, seller_id, opts) do
    s = Keyword.get(opts, :settings, %Settings{})
    now = Keyword.get(opts, :now, DateTime.utc_now())
    admin? = seller_id == :any

    transaction(fn ->
      auction =
        from(a in MarketAuction, where: a.id == ^auction_id and a.status == :open, lock: "FOR UPDATE")
        |> then(fn q -> if admin?, do: q, else: where(q, [a], a.seller_id == ^seller_id) end)
        |> Repo.one()

      cond do
        is_nil(auction) -> rollback(:not_found)
        not admin? and (auction.bid_count > 0 or not is_nil(auction.top_bidder_id)) -> rollback(:already_has_bid)
        # DateTime.compare/2: `<=` on two structs compares their fields, the day first, so an auction that ends
        # in the next month (1 Jan) counted as over on 25 Dec.
        not admin? and DateTime.compare(auction.expires_at, now) != :gt -> rollback(:not_found)
        true -> :ok
      end

      close_unsold!(auction, :cancelled, s, now, Keyword.take(opts, [:admin_account_id]))
    end)
  end

  @doc "Cancel any open listing (portal GM action)."
  @spec admin_cancel_auction(integer(), keyword()) :: result()
  def admin_cancel_auction(auction_id, opts \\ []), do: cancel_auction(auction_id, :any, opts)

  # Close an open, locked auction that is not sold: a leader (if any) gets the bid back, the seller the item.
  defp close_unsold!(auction, status, s, now, extra) do
    name = s.item_name.(auction.item_id)

    {1, _} =
      from(a in MarketAuction, where: a.id == ^auction.id and a.status == :open)
      |> Repo.update_all(set: [status: status, closed_at: now, updated_at: now])

    closed = %{auction | status: status, closed_at: now}

    refund =
      if auction.top_bidder_id && auction.current_bid > 0 && character_exists?(auction.top_bidder_id) do
        Mailer.deliver(auction.top_bidder_id, :auction,
          settings: s,
          now: now,
          credits: auction.current_bid,
          subject: "Refund: #{name}",
          message:
            "The auction for #{auction.quantity} x #{name} was #{status}. Your bid of #{money(auction.current_bid)} is returned."
        )
      else
        []
      end

    back =
      Mailer.deliver(auction.seller_id, :auction,
        settings: s,
        now: now,
        items: [MarketAuction.attachment(auction)],
        subject: "#{if status == :expired, do: "Expired", else: "Cancelled"}: #{name}",
        message:
          if(status == :expired,
            do: "Your auction for #{auction.quantity} x #{name} ended with no bids. The item is returned.",
            else: "Your auction for #{auction.quantity} x #{name} was cancelled. The item is returned."
          )
      )

    notices =
      if status == :expired,
        do: [{auction.seller_id, :auction_expired, %{auction: closed}}],
        else: []

    %{
      auction: closed,
      mails: refund ++ back,
      refund_credits: if(refund == [], do: 0, else: auction.current_bid),
      notices: notices,
      events: [
        {if(status == :expired, do: :market_auction_expired, else: :market_auction_cancelled),
         %{
           character_id: auction.seller_id,
           participant_character_ids: List.wrap(auction.top_bidder_id),
           item_id: auction.item_id,
           auction_id: auction.id,
           quantity: auction.quantity,
           amount: auction.current_bid,
           admin_account_id: Keyword.get(extra, :admin_account_id)
         }}
      ]
    }
  end

  @doc """
  End auctions whose time is up, each in its own transaction (a crash mid-sweep
  leaves the rest for the next one), at most `limit` per call. With a leading
  bid the leader wins at that bid (seller paid less the cut, leader mailed the
  item); with none the item goes back to the seller. A leader whose character
  no longer exists forfeits: the item returns to the seller and the bid is
  destroyed with the character.
  """
  @spec expire_auctions(keyword()) :: [map()]
  def expire_auctions(opts \\ []) do
    s = Keyword.get(opts, :settings, %Settings{})
    now = Keyword.get(opts, :now, DateTime.utc_now())
    limit = Keyword.get(opts, :limit, 100)
    hook = Keyword.get(opts, :after_each)

    ids =
      from(a in MarketAuction, where: a.status == :open and a.expires_at <= ^now, order_by: a.expires_at, limit: ^limit, select: a.id)
      |> Repo.all()

    Enum.flat_map(ids, fn id ->
      result =
        transaction(fn ->
          auction = from(a in MarketAuction, where: a.id == ^id and a.status == :open and a.expires_at <= ^now, lock: "FOR UPDATE SKIP LOCKED") |> Repo.one()
          if is_nil(auction), do: rollback(:gone)

          if auction.top_bidder_id && auction.current_bid > 0 && character_exists?(auction.top_bidder_id) do
            settle!(auction, auction.top_bidder_id, auction.current_bid, s, now)
          else
            close_unsold!(auction, :expired, s, now, [])
          end
        end)

      if hook, do: hook.(id)

      case result do
        {:ok, closed} -> [closed]
        {:error, _} -> []
      end
    end)
  end

  @doc "An auction by id (any status), or nil."
  def get_auction(id) when is_integer(id) and id >= 0 and id <= @max_id, do: Repo.get(MarketAuction, id)
  def get_auction(_id), do: nil

  @doc "A character's open auctions as seller and the ones they lead (the client's \"my auctions\"), with the time left unchecked."
  @spec owned_auctions(integer(), DateTime.t()) :: [MarketAuction.t()]
  def owned_auctions(character_id, now \\ DateTime.utc_now()) do
    from(a in MarketAuction,
      where: a.status == :open and a.expires_at > ^now and (a.seller_id == ^character_id or a.top_bidder_id == ^character_id),
      order_by: a.id
    )
    |> Repo.all()
  end

  @doc """
  Search open auctions.

  Options: `:item_ids`, `:family`, `:category`, `:type` (an item selector; `0`
  or `nil` is no constraint), `:quality` (`{min, max}`), `:level` (`{min, max}`),
  `:buyout_max`, `:sort` (`:min_bid | :buyout | :time_left | :property`),
  `:reverse?`, `:page` (0-based), `:page_size` (30), `:post_filter` (a function
  on an auction, for the filters the database cannot evaluate), `:sort_key` (a
  function on an auction, for a sort the database cannot do; both work on at
  most 2000 candidates), `:now`.

  Returns `{total, auctions_of_the_page}`.
  """
  @spec search_auctions(keyword()) :: {non_neg_integer(), [MarketAuction.t()]}
  def search_auctions(opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    page = max(Keyword.get(opts, :page, 0), 0)
    size = Keyword.get(opts, :page_size, 30)
    post = Keyword.get(opts, :post_filter)

    base =
      from(a in MarketAuction, where: a.status == :open and a.expires_at > ^now)
      |> search_filters(opts)

    ordered = sorted(base, Keyword.get(opts, :sort, :min_bid), Keyword.get(opts, :reverse?, false))

    key = Keyword.get(opts, :sort_key)

    if post || key do
      rows = ordered |> limit(2000) |> Repo.all() |> Enum.filter(post || fn _ -> true end)

      rows =
        if key do
          sorted = Enum.sort_by(rows, &{key.(&1), &1.id})
          if Keyword.get(opts, :reverse?, false), do: Enum.reverse(sorted), else: sorted
        else
          rows
        end

      {length(rows), rows |> Enum.drop(page * size) |> Enum.take(size)}
    else
      total = Repo.aggregate(base, :count)
      {total, ordered |> limit(^size) |> offset(^(page * size)) |> Repo.all()}
    end
  end

  defp search_filters(q, opts) do
    Enum.reduce(opts, q, fn
      {:item_ids, [_ | _] = ids}, q -> where(q, [a], a.item_id in ^ids)
      {:family, v}, q when is_integer(v) and v > 0 -> where(q, [a], a.item_family == ^v)
      {:category, v}, q when is_integer(v) and v > 0 -> where(q, [a], a.item_category == ^v)
      {:type, v}, q when is_integer(v) and v > 0 -> where(q, [a], a.item_type == ^v)
      {:quality, {min, max}}, q -> where(q, [a], a.item_quality >= ^min and a.item_quality <= ^max)
      {:level, {min, max}}, q -> where(q, [a], a.item_level >= ^min and a.item_level <= ^max)
      {:buyout_max, v}, q when is_integer(v) and v > 0 -> where(q, [a], a.buyout > 0 and a.buyout <= ^v)
      _, q -> q
    end)
  end

  defp sorted(q, :min_bid, rev), do: order_by(q, [a], [{^dir(rev), fragment("GREATEST(?, ?)", a.min_bid, a.current_bid)}, {^dir(rev), a.id}])
  defp sorted(q, :buyout, rev), do: order_by(q, [a], [{^dir(rev), fragment("CASE WHEN ? = 0 THEN 9223372036854775807 ELSE ? END", a.buyout, a.buyout)}, {^dir(rev), a.id}])
  defp sorted(q, :time_left, rev), do: order_by(q, [a], [{^dir(rev), a.expires_at}, {^dir(rev), a.id}])
  defp sorted(q, :property, rev), do: order_by(q, [a], [{^dir(rev), a.item_level}, {^dir(rev), a.id}])
  defp sorted(q, _other, rev), do: sorted(q, :min_bid, rev)

  defp dir(true), do: :desc
  defp dir(_), do: :asc

  @doc "Open auctions for the portal, newest first. Options: `:item_id`, `:seller_id`, `:limit`, `:offset`."
  @spec list_auctions(keyword()) :: [MarketAuction.t()]
  def list_auctions(opts \\ []) do
    q = from(a in MarketAuction, where: a.status == :open, order_by: [desc: a.id], limit: ^Keyword.get(opts, :limit, 100), offset: ^Keyword.get(opts, :offset, 0), preload: [:seller])
    q = if v = opts[:item_id], do: where(q, [a], a.item_id == ^v), else: q
    q = if v = opts[:seller_id], do: where(q, [a], a.seller_id == ^v), else: q
    Repo.all(q)
  end

  # ============================================================================
  # Totals (conservation checks, the portal)
  # ============================================================================

  @doc "Names of characters by id, `%{id => name}` (the portal)."
  @spec character_names([integer()]) :: %{integer() => String.t()}
  def character_names([]), do: %{}

  def character_names(ids) do
    from(c in Character, where: c.id in ^ids, select: {c.id, c.name}) |> Repo.all() |> Map.new()
  end

  @doc """
  What the marketplace holds right now: `credits` (open buy orders' escrow plus
  open auctions' leading bids), `items` (`%{item_id => units}` in open sell
  orders and auctions), and the counts of open orders and auctions. Used by the
  conservation tests and shown in the portal.
  """
  @spec holdings() :: map()
  def holdings do
    buy_escrow =
      from(o in MarketOrder, where: o.status == :open and o.side == :buy, select: coalesce(sum(o.remaining * o.unit_price), 0))
      |> Repo.one()
      |> to_int()

    bids = from(a in MarketAuction, where: a.status == :open, select: coalesce(sum(a.current_bid), 0)) |> Repo.one() |> to_int()

    sell_items =
      from(o in MarketOrder, where: o.status == :open and o.side == :sell, group_by: o.item_id, select: {o.item_id, sum(o.remaining)})
      |> Repo.all()

    auction_items =
      from(a in MarketAuction, where: a.status == :open, group_by: a.item_id, select: {a.item_id, sum(a.quantity)})
      |> Repo.all()

    items =
      Enum.reduce(sell_items ++ auction_items, %{}, fn {id, n}, acc -> Map.update(acc, id, to_int(n), &(&1 + to_int(n))) end)

    %{
      credits: buy_escrow + bids,
      buy_escrow: buy_escrow,
      bids: bids,
      items: items,
      open_orders: Repo.aggregate(from(o in MarketOrder, where: o.status == :open), :count),
      open_auctions: Repo.aggregate(from(a in MarketAuction, where: a.status == :open), :count)
    }
  end

  # ============================================================================
  # helpers
  # ============================================================================

  defp transaction(fun) do
    case Repo.transaction(fun) do
      {:ok, value} -> {:ok, value}
      {:error, reason} -> {:error, reason}
    end
  end

  defp rollback(reason), do: Repo.rollback(reason)

  defp lock_commodity!(item_id) do
    Repo.query!("SELECT pg_advisory_xact_lock($1, $2)", [@lock_namespace, item_id])
    :ok
  end

  defp lock_book(item_id, opposite, incoming, limit, now) do
    price_filter = if incoming == :buy, do: dynamic([o], o.unit_price <= ^limit), else: dynamic([o], o.unit_price >= ^limit)
    order = if incoming == :buy, do: [asc: :unit_price, asc: :id], else: [desc: :unit_price, asc: :id]

    from(o in MarketOrder,
      where: o.item_id == ^item_id and o.side == ^opposite and o.status == :open and o.expires_at > ^now and o.remaining > 0,
      where: ^price_filter,
      order_by: ^order,
      limit: @book_depth,
      lock: "FOR UPDATE"
    )
    |> Repo.all()
  end

  defp open_count(character_id, side, now) do
    Repo.aggregate(from(o in MarketOrder, where: o.character_id == ^character_id and o.side == ^side and o.status == :open and o.expires_at > ^now), :count)
  end

  defp open_listings(seller_id, now) do
    Repo.aggregate(from(a in MarketAuction, where: a.seller_id == ^seller_id and a.status == :open and a.expires_at > ^now), :count)
  end

  defp leading_count(bidder_id, now) do
    Repo.aggregate(from(a in MarketAuction, where: a.top_bidder_id == ^bidder_id and a.status == :open and a.expires_at > ^now), :count)
  end

  defp character_exists?(id), do: Repo.exists?(from(c in Character, where: c.id == ^id))

  # Copper as a mail's text says it, in the client's coins: 100 copper a silver, 100 silver a gold, 100 gold a platinum
  # (CraftingGrid.lua, HelperStringMoneyConvert: "12345678 = 12p 34g 56s 78c"). Coins there are none of are left out.
  defp money(copper) do
    [{1_000_000, "p"}, {10_000, "g"}, {100, "s"}, {1, "c"}]
    |> Enum.map_reduce(copper, fn {size, coin}, left ->
      {{div(left, size), coin}, rem(left, size)}
    end)
    |> elem(0)
    |> Enum.reject(fn {count, _coin} -> count == 0 end)
    |> case do
      [] -> "0c"
      coins -> Enum.map_join(coins, " ", fn {count, coin} -> "#{count}#{coin}" end)
    end
  end

  defp opposite(:buy), do: :sell
  defp opposite(:sell), do: :buy

  defp to_int(nil), do: 0
  defp to_int(%Decimal{} = d), do: Decimal.to_integer(d)
  defp to_int(n) when is_integer(n), do: n

  defp num(%Decimal{} = d), do: if(Decimal.integer?(d), do: Decimal.to_integer(d), else: d |> Decimal.round(0) |> Decimal.to_integer())
  defp num(other), do: other
end
