defmodule BezgelorWorld.Marketplace do
  @moduledoc """
  The commodity exchange (CX) and the auction house (AH) as the player's
  connection runs them (docs/research/2026-10-12-marketplace.md). NexusForever
  has the packet models and nothing else; the rules are designed from the
  client's tables, its decompiled code and its Lua UI.

  Each operation takes a `ctx` (`%{character_id, character_name, account_id,
  access?}`, where `access?` is a function from `:commodity | :auction` to "that
  window is open with its broker in reach", see `Marketplace.Access`) and the
  parsed request, and returns the packet structs to reply with, in order.

  Every money and item movement is **one database transaction**
  (`BezgelorDb.Marketplace`): credits and bag items leave the player in the
  same transaction that creates the row holding them (a sell order, a buy
  order, an auction, a bid), and what comes back (proceeds, refunds, bought and
  returned items) is mailed in the transaction that closes the row. Nothing is
  held in a process. After the commit this module emits the events
  (`market.*`, `currency.changed`, `item.removed` with `sink: market`), tells
  the other players online (`Notifier`) and replies.

  The numbers (fees, durations, the largest order) come from the client's
  GameFormula rows (`Rules.settings/0`); the limits on orders, listings and
  bids are the account's reward properties, as the client shows them.
  """

  alias Bezgelor.Events
  alias BezgelorData.ScaledItems
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Marketplace
  alias BezgelorProtocol.Packets.World.{
    MarketplaceWire,
    ServerAuctionBidResult,
    ServerAuctionCancelResult,
    ServerAuctionPostResult,
    ServerAuctionSearchResults,
    ServerCombatReward,
    ServerCommodityAuctionRemoved,
    ServerCommodityInfoResults,
    ServerCommodityOrderResult,
    ServerMarketplaceStatus,
    ServerOwnedCommodityOrders,
    ServerOwnedItemAuctions
  }

  alias BezgelorWorld.Account.{Entitlements, Tier}
  alias BezgelorWorld.EconomyEvents
  alias BezgelorWorld.Inventory, as: Bags
  alias BezgelorWorld.Marketplace.{Notifier, PriceMemory, Rules, Wire}
  alias BezgelorWorld.Runecrafting
  alias BezgelorWorld.SupplySatchel

  require Logger

  # CurrencyType.Credits
  @credits 1
  # The status flag set the client is told (ServerMarketplaceStatus): kept in the application env
  @status_key :marketplace_disabled

  @type ctx :: %{
          required(:character_id) => integer(),
          required(:character_name) => String.t(),
          required(:account_id) => integer(),
          required(:access?) => (:commodity | :auction -> boolean())
        }

  # ============================================================================
  # on / off
  # ============================================================================

  @doc "The names the marketplace's mail comes from."
  @spec sender_names() :: [String.t()]
  def sender_names do
    s = Rules.settings()
    [s.mail_sender_commodity, s.mail_sender_auction]
  end

  @doc "Which exchanges are switched off: a list of `:commodities` and `:auctions` (empty: both on)."
  @spec disabled() :: [:commodities | :auctions]
  def disabled, do: Application.get_env(:bezgelor_world, @status_key, [])

  @doc """
  Switch the exchanges: `disabled` is the list of `:commodities` and `:auctions`
  to turn off (`[]` turns both on). Every connected client is told
  (ServerMarketplaceStatus: its windows close and refuse); orders and
  listings already open are untouched and keep expiring.
  """
  @spec set_disabled([:commodities | :auctions]) :: :ok
  def set_disabled(disabled) do
    Application.put_env(:bezgelor_world, @status_key, Enum.uniq(disabled))
    Logger.info("[Marketplace] switched off: #{inspect(disabled)}")
    Events.emit(:market_status_changed, %{disabled: Enum.map(disabled, &Atom.to_string/1)})

    packet = status_packet()

    for %{connection_pid: pid} when is_pid(pid) <- Map.values(BezgelorWorld.WorldManager.list_sessions()) do
      Notifier.transmit(pid, packet)
    end

    :ok
  end

  @doc "The status packet for the current switches."
  @spec status_packet() :: ServerMarketplaceStatus.t()
  def status_packet do
    %ServerMarketplaceStatus{
      auctions_disabled: :auctions in disabled(),
      commodities_disabled: :commodities in disabled()
    }
  end

  @doc "Packets for a character entering the world: only when something is switched off."
  @spec login_packets() :: [struct()]
  def login_packets, do: if(disabled() == [], do: [], else: [status_packet()])

  # ============================================================================
  # Commodity exchange
  # ============================================================================

  @doc "ClientRequestCommodityInfo: units and the top 1/10/50 prices per side, and the best price levels."
  @spec commodity_info(ctx(), map()) :: [struct()]
  def commodity_info(_ctx, %{item_id: item_id}) do
    now = DateTime.utc_now()
    clock = System.monotonic_time(:millisecond)

    book =
      if Rules.commodity_item?(item_id) do
        PriceMemory.fetch(item_id, clock, fn -> Marketplace.commodity_book(item_id, now) end)
      else
        Marketplace.commodity_book(item_id, now)
      end

    levels =
      Enum.map(book.buy_levels ++ book.sell_levels, fn l ->
        %{
          order_id: 0,
          item_id: item_id,
          quantity: l.quantity,
          price_per_unit: l.unit_price,
          price: l.quantity * l.unit_price,
          buy?: l.side == :buy,
          listed_at: l.listed_at,
          expires_at: l.expires_at
        }
      end)

    [
      %ServerCommodityInfoResults{
        item_id: item_id,
        buy_count: book.buy_units,
        buy_prices: book.buy_prices,
        sell_count: book.sell_units,
        sell_prices: book.sell_prices,
        orders: levels
      }
    ]
  end

  @doc "ClientRequestOwnedCommodityOrders."
  @spec owned_orders(ctx()) :: [struct()]
  def owned_orders(ctx) do
    orders = Marketplace.owned_orders(ctx.character_id) |> Enum.map(&Wire.order/1)
    [%ServerOwnedCommodityOrders{orders: orders}]
  end

  @doc """
  ClientCommoditySellOrderSubmit (buy and sell orders both; see
  `BezgelorDb.Marketplace.place_order/2` for the rules). Replies with the
  purse (when credits moved), the bag changes (when items were sold) and the
  result.
  """
  @spec place_order(ctx(), map()) :: [struct()]
  def place_order(ctx, req) do
    now = DateTime.utc_now()
    side = if req.buy?, do: :buy, else: :sell
    echo = Wire.requested_order(req, now)

    with :ok <- check_open(ctx, :commodity),
         :ok <- check_item(Rules.commodity_item?(req.item_id)),
         :ok <- check_item(side == :buy or not BezgelorWorld.Trade.Rules.soulbound?(req.item_id)) do
      s = Rules.settings()
      {tier, ents} = account(ctx)

      escrow_ref = make_ref()

      escrow =
        if side == :sell,
          do: fn -> escrow_items(ctx.character_id, req.item_id, req.quantity, escrow_ref) end

      params = %{
        character_id: ctx.character_id,
        item_id: req.item_id,
        side: side,
        quantity: req.quantity,
        unit_price: req.price_per_unit,
        immediate?: req.force_immediate?
      }

      opts = [settings: s, now: now, order_limit: Rules.order_limit(tier, ents), escrow: escrow]

      # Whatever comes of it, the client's next request reads the book anew: a refusal can mean that an
      # offer it still shows has ended, and a lost answer that the order was placed after all.
      placed =
        try do
          after_flush(ctx, fn -> Marketplace.place_order(params, opts) end)
        after
          PriceMemory.forget(req.item_id)
        end

      case placed do
        {:ok, r} ->
          {inventory_packets, deltas} = Process.delete(escrow_ref) || {[], []}
          after_commit(ctx, r, deltas, :commodity)

          Logger.info(
            "[Marketplace] #{ctx.character_name} (#{ctx.character_id}) #{side} order for #{req.quantity} x #{req.item_id} " <>
              "at #{req.price_per_unit}: filled #{r.filled}, rests #{r.rests}, tax #{r.tax}"
          )

          :telemetry.execute([:bezgelor, :marketplace, :order_placed], %{count: 1, filled: r.filled, rests: r.rests}, %{
            side: side,
            item_id: req.item_id,
            immediate: req.force_immediate?
          })

          purse(r) ++
            inventory_packets ++
            [
              %ServerCommodityOrderResult{
                result: :ok,
                order: result_order(r, req),
                cost: r.tax
              }
            ]

        {:error, reason} ->
          Process.delete(escrow_ref)
          refuse(ctx, :place_order, reason, "#{side} #{req.quantity} x #{req.item_id} at #{req.price_per_unit}")
          [%ServerCommodityOrderResult{result: error_code(reason), order: echo, cost: 0}]
      end
    else
      {:error, reason} ->
        refuse(ctx, :place_order, reason, "#{side} #{req.quantity} x #{req.item_id}")
        [%ServerCommodityOrderResult{result: reason, order: echo, cost: 0}]
    end
  end

  # What the client is told was posted: the resting order, or (id 0) what filled at once.
  defp result_order(%{order: %{} = resting}, req), do: Wire.order(resting, quantity: req.quantity, immediate?: req.force_immediate?)

  defp result_order(%{posted: posted}, req) do
    Wire.order(posted, quantity: req.quantity, order_id: 0, immediate?: req.force_immediate?)
  end

  # Take `quantity` unbound units of the item out of the bags, then what the bags lack out of the
  # supply satchel (designed: the client's Sell tabs list commodity items from the inventory and the
  # supply satchel, MarketplaceCommodity.lua `Unit:GetSupplySatchelItems`; report 1871), inside the
  # order's transaction. The bag and satchel packets are left for the reply (in the process
  # dictionary under `ref`).
  defp escrow_items(character_id, item_id, quantity, ref) do
    model = Bags.load(character_id)

    stacks =
      model
      |> Bags.items()
      |> Enum.filter(&(&1.item_id == item_id and &1.location == 1 and not Map.get(&1.stored, :bound, false)))
      |> Enum.sort_by(& &1.index)

    in_bags = Enum.sum(Enum.map(stacks, & &1.quantity))
    from_satchel = max(quantity - in_bags, 0)
    {satchel, material} = satchel_stock(character_id, item_id, from_satchel)

    if in_bags + Map.get(satchel, material, 0) < quantity do
      {:error, :not_enough_to_fill_quantity}
    else
      {model, _left} =
        Enum.reduce_while(stacks, {model, min(quantity, in_bags)}, fn
          _stack, {model, 0} ->
            {:halt, {model, 0}}

          stack, {model, left} ->
            if stack.quantity > left do
              {:cont, {Bags.set_stack_count(model, stack, stack.quantity - left, :auction), 0}}
            else
              {:ok, model} = Bags.delete(model, {stack.location, stack.index}, :auction)
              {:cont, {model, left - stack.quantity}}
            end
        end)

      with {:ok, packets} <- Bags.commit(model, emit: false),
           {:ok, satchel_packets} <- take_from_satchel(character_id, satchel, material, from_satchel) do
        Process.put(ref, {packets ++ satchel_packets, Bags.item_deltas(model)})
        :ok
      end
    end
  end

  # The satchel and the item's material slot, when the order needs units from it (else empty).
  defp satchel_stock(character_id, item_id, needed) do
    material = needed > 0 && SupplySatchel.material_id(item_id)

    if material do
      # The character lock every satchel spender takes before reading it (crafting, salvage, moves,
      # plug payment, quest turn-ins), so a turn-in in flight is not overwritten (review 4, C2).
      BezgelorDb.Tradeskills.lock_character!(character_id)
      {SupplySatchel.load(character_id), material}
    else
      {%{}, nil}
    end
  end

  defp take_from_satchel(_character_id, _satchel, _material, 0), do: {:ok, []}

  defp take_from_satchel(character_id, satchel, material, n) do
    case SupplySatchel.take(satchel, material, n) do
      {:ok, left} -> {:ok, SupplySatchel.save(character_id, satchel, left)}
      {:error, :not_enough} -> {:error, :not_enough_to_fill_quantity}
    end
  end

  @doc "ClientCommodityOrderCancel: the unfilled part is mailed back."
  @spec cancel_order(ctx(), map()) :: [struct()]
  def cancel_order(ctx, %{order_id: order_id}) do
    case Marketplace.cancel_order(order_id, ctx.character_id, settings: Rules.settings()) do
      {:ok, r} ->
        PriceMemory.forget(r.order.item_id)
        after_commit(ctx, r, [], :commodity)
        Logger.info("[Marketplace] #{ctx.character_name} cancelled commodity order #{order_id}")
        :telemetry.execute([:bezgelor, :marketplace, :order_cancelled], %{count: 1}, %{item_id: r.order.item_id})
        # the client removes the order when it hears of it
        [%ServerCommodityAuctionRemoved{order: Wire.order(r.order), type: :cancel}]

      {:error, reason} ->
        refuse(ctx, :cancel_order, reason, "order #{order_id}")
        # already filled, expired or not theirs: send the list so the window catches up
        owned_orders(ctx)
    end
  end

  # ============================================================================
  # Auction house
  # ============================================================================

  @doc "ClientRequestOwnedItemAuctions: the player's listings and the auctions they lead."
  @spec owned_auctions(ctx()) :: [struct()]
  def owned_auctions(ctx) do
    now = DateTime.utc_now()
    [%ServerOwnedItemAuctions{auctions: ctx.character_id |> Marketplace.owned_auctions(now) |> Enum.map(&Wire.auction(&1, now))}]
  end

  @doc "ClientAuctionsByFilterRequest: one page of results (always answered: the window waits for it)."
  @spec search(ctx(), map()) :: [struct()]
  def search(ctx, request) do
    now = DateTime.utc_now()

    if :auctions in disabled() do
      [%ServerAuctionSearchResults{total: 0, page: request.page, auctions: []}]
    else
      {total, auctions} = request |> Rules.search_opts() |> Keyword.put(:now, now) |> Marketplace.search_auctions()

      :telemetry.execute([:bezgelor, :marketplace, :search], %{count: 1, results: total}, %{sort: request.sort})
      Logger.debug("[Marketplace] #{ctx.character_name} searched: #{total} result(s), page #{request.page}")

      [%ServerAuctionSearchResults{total: total, page: request.page, auctions: Enum.map(auctions, &Wire.auction(&1, now))}]
    end
  end

  @doc "ClientAuctionSellOrderSubmit: list an item (the listing fee is taken, the item held)."
  @spec post_auction(ctx(), map()) :: [struct()]
  def post_auction(ctx, req) do
    now = DateTime.utc_now()
    model = Bags.load(ctx.character_id)
    item = Bags.get_item_by_guid(model, req.item_guid)
    blank = fn id -> Wire.blank_auction(id) end

    with :ok <- check_open(ctx, :auction),
         true <- (item != nil and item.location == 1) || {:error, :item_bad_id},
         true <- Rules.auctionable?(item.stored) || {:error, :item_bad_id} do
      s = Rules.settings()
      {tier, ents} = account(ctx)
      fee = Rules.listing_fee(item.item_id, item.quantity)
      escrow_ref = make_ref()

      params = %{
        seller_id: ctx.character_id,
        item: attachment(item),
        min_bid: req.min_bid,
        buyout: req.buyout,
        fee: fee
      }

      escrow = fn -> take_listed_item(ctx.character_id, item, escrow_ref) end

      opts = [settings: s, now: now, listing_limit: Rules.listing_limit(tier, ents), escrow: escrow]

      case after_flush(ctx, fn -> Marketplace.post_auction(params, opts) end) do
        {:ok, r} ->
          {inventory_packets, deltas} = Process.delete(escrow_ref) || {[], []}
          after_commit(ctx, r, deltas, :auction)

          Logger.info(
            "[Marketplace] #{ctx.character_name} (#{ctx.character_id}) listed #{item.quantity} x #{item.item_id} " <>
              "(auction #{r.auction.id}) min #{req.min_bid} buyout #{req.buyout}, fee #{fee}"
          )

          :telemetry.execute([:bezgelor, :marketplace, :auction_listed], %{count: 1, fee: fee}, %{item_id: item.item_id})
          purse(r) ++ inventory_packets ++ [%ServerAuctionPostResult{result: :ok, auction: Wire.auction(r.auction, now)}]

        {:error, reason} ->
          Process.delete(escrow_ref)
          refuse(ctx, :post_auction, reason, "item #{item.item_id}")
          [%ServerAuctionPostResult{result: error_code(reason), auction: blank.(item.item_id)}]
      end
    else
      {:error, reason} ->
        refuse(ctx, :post_auction, reason, "item guid #{req.item_guid}")
        [%ServerAuctionPostResult{result: reason, auction: blank.(if(item, do: item.item_id, else: 0))}]
    end
  end

  defp attachment(item) do
    stored = item.stored

    %{
      item_id: item.item_id,
      quantity: item.quantity,
      max_stack: item.info.max_stack,
      durability: Map.get(stored, :durability) || 100,
      max_durability: Map.get(stored, :max_durability) || 100,
      bound: Map.get(stored, :bound) || false,
      charges: Map.get(stored, :charges),
      random_seed: Map.get(stored, :random_seed),
      enchant_id: Map.get(stored, :enchant_id),
      gem_ids: Map.get(stored, :gem_ids) || [],
      circuit: Map.get(stored, :circuit),
      runes:
        Runecrafting.kept_runes(
          Map.merge(ScaledItems.carry(stored), %{id: item.id, item_id: item.item_id}),
          Map.get(stored, :runes)
        ),
      imbuement_progress: Map.get(stored, :imbuement_progress) || 0,
      # (`item_level` and `item_quality` are the listing's search fields.)
      copy_level: Map.get(stored, :item_level),
      copy_quality: Map.get(stored, :item_quality),
      prime_tier: Map.get(stored, :prime_tier)
    }
    |> Map.merge(Rules.search_fields(item.item_id))
  end

  # Take the listed stack out of the bags, inside the listing's transaction: the stored row, locked, and only when it
  # is still what the listing says (all that `attachment/1` holds).
  defp take_listed_item(character_id, listed, ref) do
    with %{} = row <- DbInventory.get_item_for_update(character_id, listed.id),
         {:ok, model, taken} <- character_id |> Bags.new([row]) |> Bags.take_whole(listed.id, :auction),
         true <- plain(attachment(taken)) == plain(attachment(listed)),
         {:ok, packets} <- Bags.commit(model, emit: false) do
      Process.put(ref, {packets, Bags.item_deltas(model)})
      :ok
    else
      _ -> {:error, :item_bad_id}
    end
  end

  # As the database gives it back: the maps of an item made a moment ago still have atoms for keys.
  defp plain(attachment), do: attachment |> Jason.encode!() |> Jason.decode!()

  @doc """
  ClientAuctionBuyOrderSubmit: bid on an auction, or buy it out when the amount is its buyout.
  """
  @spec bid(ctx(), map()) :: [struct()]
  def bid(ctx, req) do
    now = DateTime.utc_now()
    before = Marketplace.get_auction(req.auction_id)

    with :ok <- check_open(ctx, :auction) do
      {tier, ents} = account(ctx)

      opts = [settings: Rules.settings(), now: now, bid_limit: Rules.bid_limit(tier, ents)]

      case after_flush(ctx, fn -> Marketplace.bid(req.auction_id, ctx.character_id, req.amount, opts) end) do
        {:ok, r} ->
          after_commit(ctx, r, [], :auction)

          Logger.info(
            "[Marketplace] #{ctx.character_name} (#{ctx.character_id}) #{r.kind} #{req.amount} on auction #{req.auction_id}"
          )

          :telemetry.execute([:bezgelor, :marketplace, :bid], %{count: 1, amount: req.amount}, %{kind: r.kind})
          purse(r) ++ [%ServerAuctionBidResult{result: :ok, auction: Wire.auction(r.auction, now)}]

        {:error, reason} ->
          refuse(ctx, :bid, reason, "auction #{req.auction_id} amount #{req.amount}")
          [%ServerAuctionBidResult{result: error_code(reason), auction: auction_wire(before, req, now)}]
      end
    else
      {:error, reason} ->
        refuse(ctx, :bid, reason, "auction #{req.auction_id}")
        [%ServerAuctionBidResult{result: reason, auction: auction_wire(before, req, now)}]
    end
  end

  @doc "ClientAuctionCancel: only with no bid on it; the item is mailed back (the fee is not)."
  @spec cancel_auction(ctx(), map()) :: [struct()]
  def cancel_auction(ctx, req) do
    now = DateTime.utc_now()
    before = Marketplace.get_auction(req.auction_id)

    case Marketplace.cancel_auction(req.auction_id, ctx.character_id, settings: Rules.settings(), now: now) do
      {:ok, r} ->
        after_commit(ctx, r, [], :auction)
        Logger.info("[Marketplace] #{ctx.character_name} cancelled auction #{req.auction_id}")
        :telemetry.execute([:bezgelor, :marketplace, :auction_cancelled], %{count: 1}, %{item_id: r.auction.item_id})
        [%ServerAuctionCancelResult{result: :ok, auction: Wire.auction(r.auction, now)}]

      {:error, reason} ->
        refuse(ctx, :cancel_auction, reason, "auction #{req.auction_id}")
        [%ServerAuctionCancelResult{result: error_code(reason), auction: auction_wire(before, req, now)}]
    end
  end

  defp auction_wire(%{} = auction, _req, now), do: Wire.auction(auction, now)
  defp auction_wire(nil, req, _now), do: Wire.blank_auction(Map.get(req, :item_id, 0), req.auction_id)

  # ============================================================================
  # Expiry
  # ============================================================================

  @doc """
  End what is due: commodity orders past their seven days go back to their
  owners by mail, auctions past their time are won by the leading bidder or go
  back to the seller. One call handles at most `:limit` (default 100) of each;
  each is its own transaction, so a crash in the middle loses nothing and the
  next call carries on. Safe to call at any time and from any number of
  callers (rows are locked with `SKIP LOCKED`); the one process that does it
  every few seconds is `BezgelorWorld.Marketplace.Sweeper`. Returns the counts.
  """
  @spec sweep(keyword()) :: %{orders: non_neg_integer(), auctions: non_neg_integer()}
  def sweep(opts \\ []) do
    started = System.monotonic_time(:millisecond)

    base =
      [settings: Rules.settings(), now: Keyword.get(opts, :now, DateTime.utc_now())] ++
        Keyword.take(opts, [:limit, :after_each])

    orders = Marketplace.expire_orders(base)
    for result <- orders, do: PriceMemory.forget(result.order.item_id)
    auctions = Marketplace.expire_auctions(base)

    for result <- orders ++ auctions, do: after_commit(%{}, result, [], :sweep)

    counts = %{orders: length(orders), auctions: length(auctions)}

    if counts.orders + counts.auctions > 0 do
      Logger.info("[Marketplace] sweep ended #{counts.orders} order(s) and #{counts.auctions} auction(s)")

      :telemetry.execute(
        [:bezgelor, :marketplace, :sweep],
        %{orders: counts.orders, auctions: counts.auctions, duration_ms: System.monotonic_time(:millisecond) - started},
        %{}
      )
    end

    counts
  end

  # ============================================================================
  # Admin
  # ============================================================================

  @doc """
  Cancel any open commodity order (the portal's GM action): the unfilled part
  is mailed to its owner and they are told. `{:ok, result}` or `{:error, :not_found}`.
  """
  @spec admin_cancel_order(integer(), integer()) :: {:ok, map()} | {:error, term()}
  def admin_cancel_order(order_id, admin_account_id) do
    case Marketplace.admin_cancel_order(order_id, settings: Rules.settings(), admin_account_id: admin_account_id) do
      {:ok, r} ->
        PriceMemory.forget(r.order.item_id)
        after_commit(%{character_id: nil}, r, [], :commodity)
        Logger.info("[Marketplace] staff #{admin_account_id} cancelled commodity order #{order_id}")
        {:ok, r}

      error ->
        error
    end
  end

  @doc "Cancel any open auction (the portal's GM action): a leader gets their bid back, the seller the item."
  @spec admin_cancel_auction(integer(), integer()) :: {:ok, map()} | {:error, term()}
  def admin_cancel_auction(auction_id, admin_account_id) do
    case Marketplace.admin_cancel_auction(auction_id, settings: Rules.settings(), admin_account_id: admin_account_id) do
      {:ok, r} ->
        after_commit(%{character_id: nil}, r, [], :auction)
        # the seller's window closes the listing as cancelled
        Notifier.send_to(r.auction.seller_id, [%ServerAuctionCancelResult{result: :ok, auction: Wire.auction(r.auction, DateTime.utc_now())}])
        Logger.info("[Marketplace] staff #{admin_account_id} cancelled auction #{auction_id}")
        {:ok, r}

      error ->
        error
    end
  end

  # ============================================================================
  # helpers
  # ============================================================================

  @doc """
  What an operation does once its transaction has committed: the events, the
  credit and item movements on the stream, the notices and the new mail.
  Also used by the sweeper (`ctx` with no character).
  """
  @spec after_commit(map(), map(), list(), :commodity | :auction) :: :ok
  def after_commit(ctx, result, item_deltas, _kind) do
    cid = Map.get(ctx, :character_id)

    for {name, attrs} <- Map.get(result, :events, []) do
      Events.emit(name, attrs)
      module_event(name, attrs)
    end

    if cid do
      debits = Map.get(result, :debits, 0)
      if debits > 0, do: EconomyEvents.currency(cid, @credits, -debits, Map.get(result, :balance), :market)
      EconomyEvents.items(cid, item_deltas, :market)
    end

    Notifier.push(result)
  end

  # What the server modules hear of the market (hooks `market_listed` and `market_traded`, design 5.4): the
  # events a transaction produced, as hook payloads. A call is a table read when no module listens.
  defp module_event(:market_auction_listed, a) do
    Bezgelor.Hooks.emit(:market_listed, %Bezgelor.Hooks.MarketListed{
      kind: :auction,
      item_id: a.item_id,
      character_id: a.character_id,
      quantity: a.quantity,
      price: a.buyout,
      auction_id: a.auction_id,
      min_bid: a.min_bid,
      buyout: a.buyout
    })
  end

  defp module_event(:market_order_placed, %{rests: rests} = o) when rests > 0 do
    Bezgelor.Hooks.emit(:market_listed, %Bezgelor.Hooks.MarketListed{
      kind: :order,
      item_id: o.item_id,
      character_id: o.character_id,
      quantity: rests,
      price: o.unit_price,
      side: o.side,
      order_id: o.order_id
    })
  end

  defp module_event(:market_trade, t) do
    Bezgelor.Hooks.emit(:market_traded, %Bezgelor.Hooks.MarketTraded{
      kind: :trade,
      item_id: t.item_id,
      quantity: t.quantity,
      amount: t.amount,
      fee: t.fee,
      buyer_character_id: t.buyer_character_id,
      seller_character_id: t.seller_character_id
    })
  end

  defp module_event(:market_auction_sold, t) do
    Bezgelor.Hooks.emit(:market_traded, %Bezgelor.Hooks.MarketTraded{
      kind: :auction,
      item_id: t.item_id,
      quantity: t.quantity,
      amount: t.amount,
      fee: t.fee,
      buyer_character_id: t.buyer_character_id,
      seller_character_id: t.seller_character_id
    })
  end

  defp module_event(_name, _attrs), do: :ok

  # The purse update when credits left it.
  defp purse(%{debits: debits, balance: balance}) when debits > 0 and is_integer(balance),
    do: [ServerCombatReward.currency(@credits, balance)]

  defp purse(_), do: []

  defp account(ctx) do
    tier = Tier.of(ctx.account_id)
    {tier, Entitlements.counts(%{account_id: ctx.account_id, character_id: ctx.character_id})}
  end

  # The player's queued write-behind writes (loot, credits) land first, before the transaction.
  defp after_flush(ctx, fun), do: BezgelorDb.WriteBehind.after_flush(ctx.character_id, fun)

  defp check_open(ctx, kind) do
    group = if kind == :commodity, do: :commodities, else: :auctions

    cond do
      group in disabled() -> {:error, if(kind == :commodity, do: :commodity_disabled, else: :item_auction_disabled)}
      not ctx.access?.(kind) -> {:error, :not_ready}
      not access_property?(ctx, kind) -> {:error, :missing_entitlement}
      true -> :ok
    end
  end

  defp access_property?(ctx, kind) do
    {tier, ents} = account(ctx)
    Rules.access?(kind, tier, ents)
  end

  # A sell order of a bind-on-pickup item (`Trade.Rules.soulbound?/2`, as mail, auctions and the guild
  # bank) is refused like an unknown item, as `post_auction/2` refuses one: the client's Sell tabs
  # list only non-soulbound items, so only a modified client sends it (review 4, finding C1).
  defp check_item(true), do: :ok
  defp check_item(false), do: {:error, :item_bad_id}

  # A database refusal as the client's result code; one it has no code for (a stack that changed
  # while the order was placed, say) is a DbFailure.
  defp error_code({:escrow, reason}), do: error_code(reason)
  defp error_code(reason), do: if(reason in MarketplaceWire.atoms(), do: reason, else: :db_failure)

  defp refuse(ctx, op, reason, detail) do
    Logger.warning("[Marketplace] #{ctx.character_name} #{op} refused: #{inspect(reason)} (#{detail})")
    :telemetry.execute([:bezgelor, :marketplace, :refused], %{count: 1}, %{op: op, reason: reason_name(reason)})
  end

  defp reason_name({reason, _}), do: reason
  defp reason_name(reason), do: reason
end
