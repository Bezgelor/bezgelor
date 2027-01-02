defmodule BezgelorWorld.Marketplace.Rules do
  @moduledoc """
  The rules of the commodity exchange and auction house that depend on game
  data: the numbers the client reads from GameFormula (fees, durations, the
  largest order), which items may be traded, the listing fee, how many orders,
  listings and bids a player may hold, and how the auction search filters and
  sorts. Pure: callers pass the facts (the account tier and entitlements).

  Every constant is the client's own where the client has one (the Lua
  `MarketplaceLib.k*` values are read from GameFormula rows 1074, 1075, 1081,
  1095, 1130); the rest is in `docs/design/designed-values.md`, area
  "Marketplace". `config :bezgelor_world, :marketplace, key: value` overrides any
  `BezgelorDb.Marketplace.Settings` field.
  """

  import Bitwise, only: [band: 2, bor: 2]

  alias BezgelorCore.ItemClass
  alias BezgelorData.{ScaledItems, Store}
  alias BezgelorDb.ItemNumber
  alias BezgelorDb.Marketplace.Settings
  alias BezgelorDb.Schema.MarketAuction
  alias BezgelorWorld.Account.Rewards
  alias BezgelorWorld.ItemProperties

  # RewardPropertyType
  @commodity_orders 15
  @auction_bids 16
  @auction_listings 17
  @auction_access 18
  @commodity_access 19

  # What a free account has when the table has no row (RewardPropertyPremiumModifier: 3, 3, 3)
  @default_limit 3

  # MarketplaceLib.kAuctionSearchPageSize (a literal in the client: 30)
  @page_size 30

  # ItemFlags.Depreciated
  @flag_depreciated 0x4000

  # ItemFlags.DestroyOnLogout and DestroyOnZone: `Item:IsAuctionable()` (WildStar64.exe
  # 1.7.8.16042, 0x14041cc50) answers false for either bit (`flags & 0xc0`), so the
  # auction window never lists such an item.
  @flags_destroyed 0xC0

  # Of the flags of an item's kind: a commodity (0x8000) that can be traded (0x80).
  @kind_commodity 0x8080

  # Item2 bindFlags: bind on pickup
  @bind_on_pickup 0x08

  # GameFormula 1049: the auction listing fee (`GetItemAuctionCost`): dataint0 is the
  # smallest fee in copper, datafloat0 the share of the item's value.
  @fee_formula 1049
  @default_fee_min 100
  @default_fee_share 0.25

  # -- settings ------------------------------------------------------------------------

  @doc "The settings the marketplace runs with: the client's values from GameFormula, then the config overrides."
  @spec settings() :: Settings.t()
  def settings do
    base = %Settings{
      rake_pct: formula(1075, :dataint01, 12),
      buy_tax_ppm: round(formula(1130, :datafloat0, 0.02) * 1_000_000),
      buy_tax_min: formula(1130, :dataint0, 500),
      order_days: round(formula(1074, :datafloat01, 7.0)),
      auction_days: round(formula(1074, :datafloat0, 7.0)),
      max_quantity: formula(1081, :dataint02, 200),
      max_stack: &max_stack/1,
      item_name: &item_name/1
    }

    struct(base, Application.get_env(:bezgelor_world, :marketplace, []))
  end

  @doc "The auction search page size (the client's literal `kAuctionSearchPageSize`)."
  def page_size, do: @page_size

  defp formula(id, field, default) do
    case Store.get_game_formula(id) do
      {:ok, row} -> Map.get(row, field) || default
      _ -> default
    end
  end

  @doc "Stack size of an item (1 for an unknown one)."
  @spec max_stack(non_neg_integer()) :: pos_integer()
  def max_stack(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> max(Map.get(item, :max_stack_count) || 1, 1)
      :error -> 1
    end
  end

  @doc "An item's name for a mail subject."
  @spec item_name(non_neg_integer()) :: String.t()
  def item_name(item_id) do
    with {:ok, item} <- Store.get(:items, item_id),
         {:ok, name} <- BezgelorData.get_text(Map.get(item, :name_text_id, 0)) do
      name
    else
      _ -> "item #{item_id}"
    end
  end

  # -- what may be traded ------------------------------------------------------------------

  @doc """
  May this item be traded on the commodity exchange? The client's own rule (WildStar64.exe 1.7.8.16042,
  0x1406197b0): its kind (the flags of Item2Family, Item2Category and Item2Type together) is a commodity
  (0x8000) and one that can be traded (0x80), it does not bind on pickup, does not vanish on logout or on a
  zone change, and is not retired. How many fit in a stack does not count: most dyes come one by one.
  (The client also asks for no expirationTimeMinutes; no commodity has one.)
  """
  @spec commodity_item?(non_neg_integer()) :: boolean()
  def commodity_item?(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} ->
        band(kind_flags(item), @kind_commodity) == @kind_commodity and
          band(Map.get(item, :bind_flags) || 0, @bind_on_pickup) == 0 and
          not destroyed?(item) and not depreciated?(item)

      :error ->
        false
    end
  end

  defp kind_flags(item) do
    for {table, key} <- [
          item_families: :family_id,
          item_categories: :category_id,
          item_types: :type_id
        ],
        {:ok, row} <- [Store.get(table, Map.get(item, key) || 0)],
        reduce: 0 do
      flags -> bor(flags, Map.get(row, :flags) || 0)
    end
  end

  @doc """
  May this inventory row go on the auction house? Any item that is not retired,
  does not vanish on logout or on a zone change, and is not soulbound (the `bound`
  flag of the row, or the bind-on-pickup bit), a stack as a whole. The client lists
  only what its own `Item:IsAuctionable()` accepts, and refuses more (it also reads
  flags of the item's family); this is the part of that rule the server checks too.
  """
  @spec auctionable?(map()) :: boolean()
  def auctionable?(%{item_id: item_id} = stored) do
    case Store.get(:items, item_id) do
      {:ok, item} ->
        not depreciated?(item) and not destroyed?(item) and
          not BezgelorWorld.Trade.Rules.soulbound?(item_id, Map.get(stored, :bound, false) == true)
      :error -> false
    end
  end

  @doc """
  Is `item_id` a retired item: Item2 `flags` 0x4000, the client's `Item:IsDeprecated()`? Never on
  the marketplace, in a drop pool or in a vendor's stock. False for an unknown item.
  """
  @spec retired_item?(non_neg_integer()) :: boolean()
  def retired_item?(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> depreciated?(item)
      :error -> false
    end
  end

  defp depreciated?(item), do: band(Map.get(item, :flags) || 0, @flag_depreciated) != 0
  defp destroyed?(item), do: band(Map.get(item, :flags) || 0, @flags_destroyed) != 0

  @doc "The item fields an auction row needs: the search classes of an item."
  @spec search_fields(non_neg_integer()) :: map()
  def search_fields(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} ->
        %{
          family: Map.get(item, :family_id, 0),
          category: Map.get(item, :category_id, 0),
          type: Map.get(item, :type_id, 0),
          quality: Map.get(item, :quality_id, 0),
          level: Map.get(item, :required_level, 0)
        }

      :error ->
        %{family: 0, category: 0, type: 0, quality: 0, level: 0}
    end
  end

  # -- the listing fee --------------------------------------------------------------------

  @doc """
  The fee to list `quantity` of an item on the auction house, in copper, as the
  client's `GetItemAuctionCost` shows it: a share (GameFormula 1049: 25%) of the
  item's sell price in credits (`BezgelorWorld.Vendor.sell_price/1`), truncated and
  raised to the minimum (100 copper) per item, then times the stack: the client
  (`0x140760820` -> `0x1403e01c0`) applies the minimum before it multiplies by the
  count, so 40 items that sell for 10 copper show 40 x 100. Taken when the item is
  listed and never refunded.
  """
  @spec listing_fee(non_neg_integer(), pos_integer(), keyword()) :: pos_integer()
  def listing_fee(item_id, quantity, opts \\ []) do
    sell =
      Keyword.get_lazy(opts, :sell, fn -> credits(BezgelorWorld.Vendor.sell_price(item_id)) end)

    min = formula(@fee_formula, :dataint0, @default_fee_min)
    share = formula(@fee_formula, :datafloat0, @default_fee_share)
    max(min, trunc(sell * share)) * quantity
  end

  @doc """
  The credits part of a sell price (`[{currency_type, amount}, ...]`, `Vendor.sell_price/1`):
  an item that sells only for another currency (renown, prestige, ...) has no credits share,
  so its listing pays the minimum.
  """
  @spec credits([{non_neg_integer(), non_neg_integer()}]) :: non_neg_integer()
  def credits(prices) do
    Enum.find_value(prices, 0, fn
      {1, amount} -> amount
      _ -> nil
    end)
  end

  # -- limits (reward properties, as the client shows them) -----------------------------------------

  @doc "How many orders of each side (buy, sell) the account may have open: RewardProperty CommodityOrders."
  @spec order_limit(non_neg_integer(), Rewards.entitlements()) :: non_neg_integer()
  def order_limit(tier, entitlements), do: limit(tier, entitlements, @commodity_orders)

  @doc "How many auctions the account may list at once: RewardProperty AuctionListings."
  @spec listing_limit(non_neg_integer(), Rewards.entitlements()) :: non_neg_integer()
  def listing_limit(tier, entitlements), do: limit(tier, entitlements, @auction_listings)

  @doc "How many auctions the account may lead at once: RewardProperty AuctionBids."
  @spec bid_limit(non_neg_integer(), Rewards.entitlements()) :: non_neg_integer()
  def bid_limit(tier, entitlements), do: limit(tier, entitlements, @auction_bids)

  @doc "May the account use the exchange (`:commodity`) or the auction house (`:auction`)? RewardProperty CommodityAccess / AuctionAccess."
  @spec access?(:commodity | :auction, non_neg_integer(), Rewards.entitlements()) :: boolean()
  def access?(kind, tier, entitlements) do
    property = if kind == :commodity, do: @commodity_access, else: @auction_access
    Rewards.value(tier, entitlements, property, 1) != 0
  end

  defp limit(tier, entitlements, property),
    do: tier |> Rewards.value(entitlements, property, @default_limit) |> trunc() |> max(0)

  # -- search ---------------------------------------------------------------------------------

  @doc """
  The options of `BezgelorDb.Marketplace.search_auctions/1` for a parsed
  `ClientAuctionsByFilterRequest`: the item selector, the filters the database
  can decide (quality, level, buyout) and, for the rest (property range, rune
  slots, equippable by) and for the property sort, functions over the auction.

  A property filter or sort uses the properties of the listed item, with its level, its crafted
  and its random stats (`BezgelorWorld.ItemProperties`); a rune slot filter matches nothing but a
  minimum of 0 (counting the slots of the listed item is not built).
  """
  @spec search_opts(map()) :: keyword()
  def search_opts(request) do
    filters = request.filters

    db =
      Enum.flat_map(filters, fn
        {:quality, min, max} -> [quality: {min, max}]
        {:level, min, max} -> [level: {min, max}]
        {:buyout_max, price} -> [buyout_max: price]
        _ -> []
      end)

    post = post_filters(filters)

    base = [
      item_ids: request.item_ids,
      family: request.family_id,
      category: request.category_id,
      type: request.type_id,
      sort: request.sort,
      reverse?: request.reverse?,
      page: request.page,
      page_size: @page_size
    ]

    base = if post == [], do: base, else: Keyword.put(base, :post_filter, fn auction -> Enum.all?(post, & &1.(auction)) end)

    base =
      if request.sort == :property,
        do: Keyword.put(base, :sort_key, fn auction -> property_value(auction, request.sort_property) end),
        else: base

    base ++ db
  end

  defp post_filters(filters) do
    Enum.flat_map(filters, fn
      {:property_min, property, value} -> [fn a -> property_value(a, property) >= value end]
      {:property_max, property, value} -> [fn a -> property_value(a, property) <= value end]
      {:rune_slot, _kind, min} when min > 0 -> [fn _ -> false end]
      {:equippable_by, race, class, faction, level} -> [fn a -> equippable_by?(a.item_id, race, class, faction, level) end]
      _ -> []
    end)
  end

  # Of the item that is listed. (Its runes are left out, as before.)
  defp property_value(auction, property) do
    %{item_id: item_id, circuit: circuit} = item = MarketAuction.attachment(auction)

    item_id
    |> ItemProperties.properties(circuit, nil, ScaledItems.saved(item), ItemNumber.of(item))
    |> Map.get(property, 0.0)
  end

  @doc "Could a character of this race, class and faction at this level equip the item? 0 means any."
  @spec equippable_by?(non_neg_integer(), integer(), integer(), integer(), integer()) :: boolean()
  def equippable_by?(item_id, race, class, faction, level) do
    case Store.get(:items, item_id) do
      {:ok, item} ->
        class_met?(class, Map.get(item, :class_required, 0)) and requirement_met?(Map.get(item, :race_required, 0), race) and
          requirement_met?(Map.get(item, :faction_required, 0), faction) and Map.get(item, :required_level, 0) <= level

      :error ->
        false
    end
  end

  # The item's class requirement is a mask (BezgelorCore.ItemClass); a filter value of 0 is no class filter.
  defp class_met?(0, _mask), do: true
  defp class_met?(class, mask), do: ItemClass.allows?(mask, class)

  # A requirement of 0 is none; a filter value of 0 is none too.
  defp requirement_met?(0, _), do: true
  defp requirement_met?(_, 0), do: true
  defp requirement_met?(required, wanted), do: required == wanted
end
