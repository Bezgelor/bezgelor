defmodule BezgelorWorld.Vendor do
  @moduledoc """
  NPC vendors, ported from NexusForever: opening (`ClientEntityInteractionHandler.HandleVendor`
  -> `VendorInfo.Build`), purchase, sell and buyback (`Handler/Vendor/*`),
  `BuybackManager`, and vendor prices (`ItemInfo.CalculateVendorBuyAmount` /
  `CalculateVendorSellAmount`).

  Vendor stock, in order of authority: NexusForever's world database
  (`BezgelorData.Store.get_entity_vendor/1`, keyed by creature id; retail
  captures, one vendor), then the lists of `vendor_stock.json` (built by
  `tools/vendor_inventory_generator.py`): an archived Jabbithole page (provenance
  `reference`), and where there is no page the filtered generated list
  (provenance `guess`). A vendor with none opens an empty shop.

  The selected vendor and the buyback list live with the connection (the
  process dictionary of the connection process, where handlers run), like
  NexusForever's `Player.SelectedVendorInfo`. NexusForever keeps buyback per
  character for the server's lifetime; here it lasts while one character is in
  the world: a character select starts it empty (`reset_session/0`), as the
  client starts its own list empty on every entry from character select (the
  pre-game ServerChangeWorld builds a new client session), so the two lists
  agree and one character never sees or buys back another's sales. A teleport
  keeps it, on both sides. Items expire after 30 minutes, checked whenever the
  list is used.
  """

  alias BezgelorCore.ChallengeBags
  alias BezgelorData.{ScaledItems, Store}
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.Reputations

  alias BezgelorProtocol.Packets.World.{
    ServerBuybackItemRemoved,
    ServerBuybackItems,
    ServerBuybackItemUpdated,
    ServerCombatReward,
    ServerGenericError,
    ServerVendorItemsUpdated
  }

  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Crafting.Materials
  alias BezgelorWorld.{Durability, Inventory, LiveEvents, SupplySatchel}
  alias BezgelorWorld.Marketplace.Rules
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Vendor.PathGoods

  require Logger

  @credits 1
  @war_coin 15
  # ItemFlags.Unknown200: explicit price is in war coins
  @flag_war_coin 0x200
  # ItemExtraCostType
  @extra_none 0
  @extra_item 1
  @extra_currency 2

  @buyback_lifetime_ms 1_800_000
  # Item2Category 94 "Junk": what the Vendor window's Sell Junk button counts (Vendor.lua
  # UpdateSellJunkButton: itemInBag:GetItemCategory() == Item.CodeEnumItem2Category.Junk, over
  # GetInventoryItems, the bags).
  @junk_category 94
  @bags 1
  # Bounds one Sell Junk request (the bags hold far fewer items than this).
  @max_junk_per_sale 256
  @session_key {__MODULE__, :session}
  # How soon after a purchase the client's own repeat of it comes (`repeated?/1`).
  @repeat_ms 100

  # -- prices (NexusForever ItemInfo, checked against the client's) -----------------
  #
  # The client builds an item's price entries in its ItemInfo constructor
  # (WildStar64 `0x14040d16f`): the buy and sell entries are the table's when the
  # row names a currency (either of the two), otherwise credits computed from
  # the item's *value* (`calculated_amount/1`, `0x14040bee0`): buy = value, sell
  # = max(1, trunc(value x GameFormula 1026 datafloat0)). The value is also kept
  # on its own (`item_value/1`) and is what a repair cost scales with.

  @doc "`[{currency_type_id, amount}, ...]` (two entries) an item is bought for."
  @spec buy_price(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def buy_price(item_id) do
    explicit = explicit_price(item_id, :buy)
    {:ok, item} = Store.get(:items, item_id)

    designed = Store.designed_vendor_price(item_id)

    cond do
      # (a client row may name a currency and ask nothing: our price, where we have one, stands in for it)
      Enum.any?(explicit, fn {type, amount} -> type != 0 and (amount > 0 or designed == :error) end) ->
        [{t0, a0}, second] = explicit
        t0 = if Bitwise.band(item.flags || 0, @flag_war_coin) != 0, do: @war_coin, else: t0
        [{t0, a0}, second]

      # A good the client gives no buy price but we sell anyway (`designed_vendor_stock.json`,
      # "prices"): our own price, never the credits of its value (a ColdCash good must not be free).
      match?({:ok, _}, designed) ->
        {:ok, {type, amount}} = designed
        [{type, amount}, {0, 0}]

      true ->
        [{@credits, calculated_amount(item)}, {0, 0}]
    end
  end

  @doc """
  `[{currency_type_id, amount}, ...]` an item sells to a vendor for. `saved` is the copy's own level
  (`BezgelorData.ScaledItems.saved/1`): the client's price goes by the level and quality it worked the
  copy out at (WildStar64 `0x14040d160`), not by the item's row.
  """
  @spec sell_price(non_neg_integer(), ScaledItems.saved() | nil) :: [
          {non_neg_integer(), non_neg_integer()}
        ]
  def sell_price(item_id, saved \\ nil) do
    explicit = explicit_price(item_id, :sell)
    {:ok, item} = Store.get(:items, item_id)
    item = ScaledItems.row(item, saved)

    if Enum.any?(explicit, fn {type, _} -> type != 0 end) do
      explicit
    else
      {:ok, f1026} = Store.get_game_formula(1026)

      sell =
        trunc(
          Durability.f32(
            Durability.f32(calculated_amount(item)) * Durability.f32(f1026.datafloat0)
          )
        )

      [{@credits, max(sell, 1)}, {@credits, 0}]
    end
  end

  @doc """
  The item's value in copper, whatever its table prices say: the client's
  calculated amount (`calculated_amount/1`). What `BezgelorWorld.Durability`
  scales a repair cost with (the client keeps it at ItemInfo +0x88).
  """
  @spec item_value(non_neg_integer(), ScaledItems.saved() | nil) :: non_neg_integer()
  def item_value(item_id, saved \\ nil) do
    case Store.get(:items, item_id) do
      {:ok, item} -> item |> ScaledItems.row(saved) |> calculated_amount()
      :error -> 0
    end
  end

  @doc """
  Has the client no buy price for the item: does its row name a currency and ask nothing (`buy_price/1`)? A row that
  names none counts as the credits of the item's value, 1 copper at least.
  """
  @spec unpriced_in_client?(non_neg_integer()) :: boolean()
  def unpriced_in_client?(item_id) do
    explicit = explicit_price(item_id, :buy)
    Enum.any?(explicit, fn {type, _} -> type != 0 end) and Enum.all?(explicit, fn {_, amount} -> amount == 0 end)
  end

  @doc "Purchase stack size (Item2 buyFromVendorStackCount)."
  def buy_stack_count(item_id) do
    case Store.get(:item_vendor_prices, item_id) do
      {:ok, p} -> max(p.buyFromVendorStackCount || 1, 1)
      :error -> 1
    end
  end

  defp explicit_price(item_id, kind) do
    case Store.get(:item_vendor_prices, item_id) do
      {:ok, p} when kind == :buy ->
        [{p.currencyTypeId0, p.currencyAmount0}, {p.currencyTypeId1, p.currencyAmount1}]

      {:ok, p} ->
        [
          {p.currencyTypeId0SellToVendor, p.currencyAmount0SellToVendor},
          {p.currencyTypeId1SellToVendor, p.currencyAmount1SellToVendor}
        ]

      :error ->
        [{0, 0}, {0, 0}]
    end
  end

  @doc """
  The item's calculated value in copper, as the client computes it
  (`ItemInfo.CalculateVendorAmount`, GameFormula 1078; WildStar64
  `0x14040bee0`): `max(1, trunc(curve(power level) x quality x multipliers))`
  in single precision, a quality of 0 counting as 1. NexusForever floors without
  the minimum of 1 (so cheap items cost and sold for nothing) and multiplies by
  a quality of 0.
  """
  @spec calculated_amount(map()) :: pos_integer()
  def calculated_amount(item) do
    {:ok, f} = Store.get_game_formula(1078)
    v15 = (item.power_level || 0) - f.datafloat0
    v14 = :math.pow(:math.exp(1), v15 * f.datafloat01)
    curve = Durability.f32(v14 * f.datafloat0 + pow(v15, f.datafloat03) * f.datafloat02)
    quality = if (item.quality_id || 0) == 0, do: 1.0, else: item.quality_id * 1.0
    factor = Durability.f32(quality * multiplier(item))

    max(trunc(Durability.f32(curve * factor)), 1)
  end

  # Category x family x type vendor multipliers, in single precision.
  defp multiplier(item) do
    m = fn table, id ->
      case Store.get(table, id) do
        {:ok, row} -> Durability.f32((Map.get(row, :vendorMultiplier) || 0) / 1)
        :error -> 0.0
      end
    end

    Durability.f32(
      Durability.f32(m.(:item_families, item.family_id) * m.(:item_categories, item.category_id)) *
        m.(:item_types, item.type_id)
    )
  end

  defp pow(base, exponent) when base < 0 and exponent != trunc(exponent), do: 0.0
  defp pow(base, exponent), do: :math.pow(base, exponent)

  # -- session (selected vendor, buyback) ------------------------------------------

  @doc false
  def session, do: Process.get(@session_key, %{vendor: nil, buyback: [], next_id: 1})

  @doc "The unit guid of the vendor the connection last opened, or nil."
  @spec selected_unit() :: non_neg_integer() | nil
  def selected_unit, do: session()[:unit]

  @doc "The Item2 id the open vendor offers at `vendor_index`, or nil."
  @spec item_at(non_neg_integer()) :: non_neg_integer() | nil
  def item_at(vendor_index) do
    with %{items: items} <- session().vendor,
         %{item_id: item_id} <- Enum.find(items, &(&1.index == vendor_index)) do
      item_id
    else
      _ -> nil
    end
  end

  defp put_session(session), do: Process.put(@session_key, session)

  @doc false
  def restore_session(session), do: put_session(session)

  @doc """
  Forget the selected vendor and the buyback list: a character was selected and enters the
  world (`BezgelorProtocol.Handler.CharacterSelectHandler`), with a client whose list is empty.
  """
  @spec reset_session() :: :ok
  def reset_session do
    Process.delete(@session_key)
    :ok
  end

  @doc """
  Drop expired buyback items; returns the ServerBuybackItemRemoved packets
  (NexusForever `BuybackManager.Update`).
  """
  def expire_buyback(now \\ System.monotonic_time(:millisecond)) do
    s = session()
    {expired, live} = Enum.split_with(s.buyback, &(now - &1.sold_at >= @buyback_lifetime_ms))
    put_session(%{s | buyback: live})
    Enum.map(expired, &%ServerBuybackItemRemoved{unique_id: &1.unique_id})
  end

  @doc """
  The whole buyback list for a vendor being opened (ServerBuybackItems), expired items dropped
  first. The client replaces its list with this one; it is sent after ServerVendorItemsUpdated on
  every vendor open. Expired items are not sent as ServerBuybackItemRemoved here: the client
  fails on a removal for an item its list lacks and drops the player to the login screen.
  """
  @spec buyback_list(integer()) :: struct()
  def buyback_list(now \\ System.monotonic_time(:millisecond)) do
    _removed = expire_buyback(now)
    %ServerBuybackItems{items: session().buyback}
  end

  # -- open ----------------------------------------------------------------------

  @doc """
  Open the vendor of `creature_id` (unit `guid`): select it and return the
  ServerVendorItemsUpdated packet.

  Stock comes from NexusForever's world database where it was published (one
  vendor), else from `stock/1` (the archived retail list, or the filtered
  generated list when there is no page). The client only asks to open creatures
  it knows are vendors, so any other creature opens an empty shop (designed):
  nothing to buy, but selling, buyback and repair work at every vendor. `:error`
  for an unknown creature.

  With the buyer's `character_id`, a good of the Path Hoard-O-Tron they may not buy yet names its requirement
  (`BezgelorWorld.Vendor.PathGoods`): the window shows it and keeps the Buy button off.
  """
  @spec open(non_neg_integer(), non_neg_integer(), integer() | nil) :: {:ok, struct()} | :error
  def open(creature_id, guid, character_id \\ nil) do
    with {:ok, vendor} <- resolve_stock(creature_id) do
      vendor = module_stock(creature_id, vendor)
      put_session(session() |> Map.put(:vendor, vendor) |> Map.put(:unit, guid))
      unmet = unmet_path_goods(vendor, character_id)

      {:ok,
       %ServerVendorItemsUpdated{
         guid: guid,
         categories: vendor.categories,
         items: Enum.map(vendor.items, &(&1 |> packet_item() |> put_unmet(unmet))),
         sell_price_multiplier: vendor.sell_price_multiplier,
         buy_price_multiplier: vendor.buy_price_multiplier
       }}
    end
  end

  # The `vendor_stock` filter of a server module (design 5.5). What it returns is made safe here: an entry
  # without a row in the client's item table, a retired item and a repeat are dropped, at most
  # `VendorStock.max_items/0` entries stay, and the list is renumbered (index = position, 1-based). Prices are
  # the client's (`buy_price/1`), whatever a filter does.
  defp module_stock(creature_id, %{items: items} = vendor) do
    payload = %Bezgelor.Hooks.VendorStock{creature_id: creature_id, realm_id: BezgelorCore.Realm.id(), items: items}

    case Bezgelor.Hooks.filter(:vendor_stock, payload, %{realm_id: payload.realm_id}) do
      %{items: ^items} ->
        vendor

      %{items: filtered} ->
        kept =
          filtered
          |> Enum.filter(&(match?({:ok, _}, Store.get(:items, &1.item_id)) and not Rules.retired_item?(&1.item_id)))
          |> Enum.uniq_by(& &1.item_id)
          |> Enum.take(Bezgelor.Hooks.VendorStock.max_items())
          |> Enum.with_index(1)
          |> Enum.map(fn {entry, index} -> entry |> Map.put(:index, index) |> Map.put_new(:category_index, 0) end)

        %{vendor | items: kept}
    end
  end

  # The window draws an item's price from the client's own item row, so a good the client gives no buy
  # price but we sell at a designed one (`buy_price/1`, `designed_vendor_stock.json` "prices") showed the
  # credits of its value (1 copper) while the purchase took the designed price in its currency. Its entry
  # in the packet carries that price as the first extra cost: the client builds the entry for such a slot
  # from the cost itself (a currency entry of the amount; WildStar64 `0x14047aba0` for an item id), where a
  # slot of type 0 keeps the row's own. Only the packet carries it: the stock the purchase reads from the
  # session stays without, as `purchase_cost/3` charges a listed extra cost once, not per quantity.
  #
  # A good with a price of this vendor (`:costs`, `stock/1`) is sent the same way, with one or two costs.
  defp packet_item(%{costs: [first | rest]} = item) do
    item = item |> Map.delete(:costs) |> Map.put(:extra_cost1, first)
    if rest == [], do: item, else: Map.put(item, :extra_cost2, hd(rest))
  end

  defp packet_item(%{item_id: item_id} = item) do
    with false <- Map.has_key?(item, :extra_cost1),
         {:ok, {currency, amount}} <- Store.designed_vendor_price(item_id),
         false <- client_priced?(item_id) do
      Map.put(item, :extra_cost1, %{
        type: @extra_currency,
        quantity: amount,
        item_or_currency_id: currency
      })
    else
      _ -> item
    end
  end

  # The Path Hoard-O-Tron sells what `PathGoods` says, marked so that the purchase asks for the path level.
  defp resolve_stock(creature_id) do
    with {:ok, vendor} <- listed_stock(creature_id) do
      if creature_id in PathGoods.merchants() do
        goods = Enum.filter(vendor.items, &PathGoods.on_sale?(&1.item_id))
        {:ok, vendor |> Map.put(:items, goods) |> Map.put(:path_goods, true)}
      else
        {:ok, vendor}
      end
    end
  end

  # Published stock, the table list, or an empty shop for a creature that is in the tables.
  defp listed_stock(creature_id) do
    with :error <- Store.get_entity_vendor(creature_id),
         :error <- stock(creature_id) do
      case Store.get_creature_full(creature_id) do
        {:ok, _creature} -> {:ok, shop([])}
        :error -> :error
      end
    end
  end

  @doc """
  The stock of a vendor from `vendor_stock.json`, as a shop (`{:ok, vendor}`), or `:error`
  when the vendor has no usable list. The archived retail pages (`reference`) and their derivatives
  (`derived`) are offered as they are, and a `guess` record offers its filtered generated stock: the
  generator has dropped the client rows retail never sold ("Deprecated", "zz", "TEST", "[PH]") and
  the rows it cannot price, and the basis says what was filtered. A retired item (Item2 `flags`
  0x4000, `Marketplace.Rules.retired_item?/1`) is never offered, whatever the list says (designed,
  issue 1264). An empty list gives `:error` and so an empty shop.

  The page names no categories, so the items carry category 0 and no tabs are sent: the client files
  an item whose group it does not know under "General" (`Vendor:ArrangeGroups`). Index = position on
  the page, 1-based. Price multipliers are 1.0 as for the captured vendor; prices are the client's
  (`buy_price/1`), not the archived ones. Only a good the client gives no buy price, and the page a price in
  another currency or in items (`retail_costs`), carries that as `:costs`: it is what this vendor sells it for.
  Two vendors may ask different prices for one good (Renown at one, Elder Gems at the other).

  A good of `designed_vendor_stock.json` or of the housing decor (`BezgelorData.DecorSources`) may name a `:group`,
  the LocalizedText id of the heading it is listed under (the vendor's categories, 1-based, in the order of its
  goods). The decor may name more: a `:prerequisite_id`, the standing it asks for (`purchase/4` checks it as the
  client does); an `:event`, the live event it is sold in.
  """
  @spec stock(non_neg_integer()) :: {:ok, map()} | :error
  def stock(creature_id) do
    case Store.get_vendor_inventory_for_creature(creature_id) do
      {:ok, %{provenance: provenance, items: [_ | _] = items}}
      when provenance in ["reference", "derived", "guess"] ->
        goods =
          Enum.reject(items, fn item ->
            Rules.retired_item?(item.item_id) or
              (item[:event] != nil and not LiveEvents.active?(item.event))
          end)

        groups = goods |> Enum.map(&(&1[:group] || 0)) |> Enum.uniq() |> List.delete(0)
        groups = Enum.with_index(groups, 1)
        category = Map.new(groups)

        entries =
          goods
          |> Enum.with_index(1)
          |> Enum.map(fn {item, index} ->
            entry = %{index: index, item_id: item.item_id, category_index: Map.get(category, item[:group], 0)}
            entry = if id = item[:prerequisite_id], do: Map.put(entry, :prerequisite_id, id), else: entry
            put_costs(entry, item)
          end)

        {:ok, %{shop(entries) | categories: Enum.map(groups, fn {id, i} -> %{index: i, localised_text_id: id} end)}}

      _ ->
        :error
    end
  end

  defp shop(items) do
    %{categories: [], items: items, sell_price_multiplier: 1.0, buy_price_multiplier: 1.0}
  end

  # -- offered as a vendor --------------------------------------------------------

  @doc """
  Whether the client is told that `creature_id` is a vendor (ServerEntityCreate's
  HasInteractionPrereq, which alone gives the client's "Vendor" activation and nameplate):
  a creature in the vendor tables, except a service NPC with nothing to sell.

  A service NPC is one whose Creature2 `activationFlags` gives it an activation of its own
  (bit 0 the bank, 0x8000 the guild bank, 0x20000 the commodities broker, 0x40000 the auction
  house, 0x2000000 the CREDD exchange). The vendor tables list 34 of them (bankers, guild
  bankers, auctioneers, brokers, CREDD) with an empty stock; flagged as vendors, they offered
  "Vendor" first, so using one opened an empty shop instead of its own window (production
  report 767: "Using the bank gives a traders view and not the bank tab"). A service NPC that
  does sell something (an ability trainer) stays a vendor.

  A stylist (activation 0x1000, the client's appearance change window; the seven
  "Protostar Appearance Modificator" rows of the vendor tables) is not a vendor unless its
  stock is known (an entity vendor list, or one of `reference` or `derived` provenance). The
  vendor tables give it only a `guess` list of bags, chosen by its vendor type, so offered as
  a vendor it opened that shop instead of the appearance window.
  """
  @spec offered?(non_neg_integer()) :: boolean()
  def offered?(creature_id) do
    match?({:ok, _}, Store.get_vendor_by_creature(creature_id)) and
      not (service_npc?(creature_id) and nothing_to_sell?(creature_id)) and
      not (window_npc?(creature_id) and not known_stock?(creature_id)) and
      not (stylist?(creature_id) and not known_stock?(creature_id))
  rescue
    # (the tables not loaded)
    ArgumentError -> false
  end

  # Creature2 activationFlags 0x1000: the appearance change (stylist) activation.
  @stylist_activation 0x1000

  @doc "Whether `creature_id` is a stylist (Creature2 activationFlags 0x1000)."
  @spec stylist?(non_neg_integer()) :: boolean()
  def stylist?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{activationFlags: flags}} when is_integer(flags) ->
        Bitwise.band(flags, @stylist_activation) != 0

      _ ->
        false
    end
  end

  defp service_npc?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{activationFlags: flags}} when is_integer(flags) -> flags != 0
      _ -> false
    end
  end

  # Creature2 activationFlags of the service windows (bank 0x1, guild bank 0x8000, commodities
  # broker 0x20000, auction house 0x40000, CREDD exchange 0x2000000, shared realm bank 0x10000000).
  # Their window is the service; a list of goods that is only guessed does not make a shop of it.
  @window_activations 0x1206_8001

  defp window_npc?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{activationFlags: flags}} when is_integer(flags) ->
        Bitwise.band(flags, @window_activations) != 0
      _ -> false
    end
  end

  # A stock taken from a source (an entity vendor list, or a `reference` or `derived` list),
  # not one guessed from the vendor's type.
  defp known_stock?(creature_id) do
    case Store.get_entity_vendor(creature_id) do
      {:ok, %{items: [_ | _]}} ->
        true

      _ ->
        match?(
          {:ok, %{provenance: provenance, items: [_ | _]}}
          when provenance in ["reference", "derived"],
          Store.get_vendor_inventory_for_creature(creature_id)
        )
    end
  end

  defp nothing_to_sell?(creature_id) do
    case Store.get_entity_vendor(creature_id) do
      {:ok, %{items: [_ | _]}} -> false
      _ -> stock(creature_id) == :error
    end
  end

  # The archived page's price of one unit, as extra costs (`packet_item/1` shows them, `purchase_cost/3` charges
  # them per quantity). The client's own price always wins.
  defp put_costs(entry, %{retail_costs: [_ | _] = costs}) do
    if client_priced?(entry.item_id),
      do: entry,
      else: Map.put(entry, :costs, Enum.map(costs, &extra_cost/1))
  end

  defp put_costs(entry, _item), do: entry

  defp extra_cost(%{currency: id, amount: amount}),
    do: %{type: @extra_currency, quantity: amount, item_or_currency_id: id}

  defp extra_cost(%{item: id, amount: amount}),
    do: %{type: @extra_item, quantity: amount, item_or_currency_id: id}

  # A client row may name a currency and ask nothing: that is no price.
  defp client_priced?(item_id),
    do: Enum.any?(explicit_price(item_id, :buy), fn {type, amount} -> type != 0 and amount > 0 end)

  # -- purchase ----------------------------------------------------------------------

  @doc """
  NexusForever `ClientVendorPurchaseHandler`. Returns `{:ok, model, currency_deltas, []}`,
  `{:error, packet}` or `{:ignore, reason}`.

  A price in items is taken from the supply satchel first, then from the bags, as for a craft (`Crafting.Materials`):
  the client's vendor window counts both (`GetBackpackCount`, WildStar64 `0x1403ac840`). `satchel` gives its content
  and is asked for such a price only; what it pays is a delta `{{:satchel, material_id}, -count}`.

  A purchase names at least one item. The vendor window never asks for none.
  """
  def purchase(model, money, vendor_index, qty, satchel \\ fn -> %{} end) do
    with true <- (is_integer(qty) and qty >= 1) || {:ignore, :no_quantity},
         %{} = vendor <- session().vendor || {:ignore, :no_vendor},
         %{} = entry <-
           Enum.find(vendor.items, &(&1.index == vendor_index)) || {:ignore, :no_item},
         {:ok, _item} <- Store.get(:items, entry.item_id),
         :ok <- check_path_good(vendor, model.character_id, entry),
         :ok <- check_prerequisite(model.character_id, entry) do
      {currency, items} = purchase_cost(entry, vendor, qty)

      with true <- affordable?(money, currency) || {:ignore, :cannot_afford},
           {:ok, paid} <- items_plan(model, items, satchel) do
        model = Enum.reduce(paid.bags, model, fn {id, n}, m -> Inventory.remove_count(m, id, n) end)

        case Inventory.create(model, entry.item_id, qty * buy_stack_count(entry.item_id)) do
          {:ok, model} ->
            from_satchel = Enum.map(paid.satchel, fn {material, n} -> {{:satchel, material}, -n} end)
            {:ok, model, Enum.map(currency, fn {type, cost} -> {type, -cost} end) ++ from_satchel, []}

          {:error, code} ->
            {:error,
             %BezgelorProtocol.Packets.World.ServerItemError{item_guid: 0, error_code: code}}
        end
      end
    else
      {:error, reason} when reason in [:path_level_too_low, :prerequisite] ->
        {:error, %ServerGenericError{error: ServerGenericError.vendor_failed_pre_req()}}

      {:ignore, _} = ignore ->
        ignore

      :error ->
        {:ignore, :unknown_item}
    end
  end

  @doc """
  Is this purchase the client's own repeat of the one before it?

  The vendor window buys, then shows the price of the item's row (Vendor.lua, `FinalizeBuy`). For a good without one
  (`unpriced_in_client?/1`) that fails, so the click that bought it (a right or a double click) is never marked as dealt
  with, and the client handles it a second time: one click sends two purchases in the same instant. The second one is the
  same good, though not always the same quantity, as the window has set that back. Seen in a client: two messages for
  each click, 10 to 25 ms apart with the first purchase's work between them.

  True once for each purchase, within #{@repeat_ms} ms of its end (designed: well under the time between two clicks of a
  hand). docs/design/designed-values.md, "Inventory and vendors".
  """
  @spec repeated?(non_neg_integer()) :: boolean()
  def repeated?(vendor_index) do
    s = session()

    case s[:bought] do
      {^vendor_index, unit, at} ->
        put_session(Map.delete(s, :bought))
        item_id = item_at(vendor_index)

        unit == s[:unit] and is_integer(item_id) and unpriced_in_client?(item_id) and
          System.monotonic_time(:millisecond) - at <= @repeat_ms

      _ ->
        false
    end
  end

  @doc "A purchase request for the good at `vendor_index` was dealt with (`repeated?/1`)."
  @spec bought(non_neg_integer()) :: :ok
  def bought(vendor_index) do
    s = session()
    put_session(Map.put(s, :bought, {vendor_index, s[:unit], System.monotonic_time(:millisecond)}))
    :ok
  end

  # The path level a good of the Path Hoard-O-Tron asks for, asked again as it is bought.
  defp check_path_good(%{path_goods: true}, character_id, %{item_id: item_id}) do
    if PathGoods.unmet(character_id, [item_id]) == %{},
      do: :ok,
      else: {:error, :path_level_too_low}
  end

  defp check_path_good(_vendor, _character_id, _entry), do: :ok

  # item id => the client's Prerequisite row, of the listed goods this buyer may not buy yet.
  defp unmet_path_goods(%{path_goods: true, items: items}, character_id) when is_integer(character_id),
    do: PathGoods.unmet(character_id, Enum.map(items, & &1.item_id))

  defp unmet_path_goods(_vendor, _character_id), do: %{}

  # Only a requirement the buyer lacks is sent: the client's rows ask for the active path, we don't.
  defp put_unmet(%{item_id: item_id} = item, unmet) do
    case unmet do
      %{^item_id => row} -> Map.put(item, :prerequisite_id, row)
      _ -> item
    end
  end

  # The standing a reputation vendor's good asks for.
  defp check_prerequisite(character_id, %{prerequisite_id: id}) do
    if Prerequisite.met?(id, %{reputation: Reputations.amounts(character_id)}),
      do: :ok,
      else: {:error, :prerequisite}
  end

  defp check_prerequisite(_character_id, _entry), do: :ok

  # Where the items of a price come from.
  defp items_plan(_model, [], _satchel), do: {:ok, %{satchel: %{}, bags: %{}}}

  defp items_plan(model, items, satchel) do
    needs = Materials.needs(items, 1)
    bags = Map.new(needs, fn {id, _} -> {id, Inventory.item_count(model, id)} end)

    with {:error, _} <- Materials.plan(needs, bags, satchel.(), &SupplySatchel.material_id/1),
      do: {:ignore, :missing_cost_items}
  end

  # This vendor's own price (`stock/1`), per quantity
  defp purchase_cost(%{costs: costs}, _vendor, qty) do
    {items, currency} = Enum.split_with(costs, &(&1.type == @extra_item))
    charge = fn list -> Enum.map(list, &{&1.item_or_currency_id, &1.quantity * qty}) end
    {charge.(currency), charge.(items)}
  end

  defp purchase_cost(entry, vendor, qty) do
    extra = [Map.get(entry, :extra_cost1), Map.get(entry, :extra_cost2)] |> Enum.reject(&is_nil/1)

    if Enum.all?(extra, &(&1.type == @extra_none)) do
      currency =
        for {type, amount} <- buy_price(entry.item_id), type != 0 do
          cost = amount * qty
          cost = if type == @credits, do: cost * ceil(vendor.buy_price_multiplier), else: cost
          {type, cost}
        end

      {currency, []}
    else
      # Extra costs are charged as listed (not per quantity), as NexusForever.
      Enum.reduce(extra, {[], []}, fn
        %{type: @extra_item} = c, {cur, items} ->
          {cur, items ++ [{c.item_or_currency_id, c.quantity}]}

        %{type: @extra_currency} = c, {cur, items} ->
          {cur ++ [{c.item_or_currency_id, c.quantity}], items}

        %{type: @extra_none}, acc ->
          acc

        # AccountCurrency: account currencies aren't modelled; refuse
        c, {cur, items} ->
          {cur ++ [{{:account, c.item_or_currency_id}, c.quantity}], items}
      end)
    end
  end

  defp affordable?(money, costs) do
    Enum.all?(costs, fn
      {_type, 0} -> true
      {type, cost} when is_integer(type) -> Map.get(money, type, 0) >= cost
      _ -> false
    end)
  end

  # -- sell ------------------------------------------------------------------------

  @doc """
  NexusForever `ClientVendorSellHandler`: credit the sell price times the
  vendor's multiplier and quantity, delete the item (reason Vendor) and add it
  to the buyback list (ServerBuybackItemUpdated, returned in `after`).

  Deviations: only the item's sell price is credited (NexusForever also adds
  `GetVendorSellAmount(0)` credits on top of an explicit price, paying credits
  twice), and selling part of a stack reduces the stack instead of deleting
  all of it. The amount follows the client's own price (`sale_currency/3`):
  a damaged item fetches less by its repair cost.

  An item that `account_id`, the seller's account, can claim again from a Multi-Claim account item is refused
  with the client's "Item cannot be sold" (`refused?/3`) and stays in the bags.

  A runecrafting bag is refused with the client's "Item cannot be sold" and stays in the bags ("Runecrafting
  Bags can no longer be sold to vendors", the update of 21 October 2015). The client gives them no sale price.
  """
  def sell(model, location, quantity, account_id \\ nil) do
    with %{} = vendor <- session().vendor || {:ignore, :no_vendor},
         %{} = item <-
           Inventory.get_item(model, location.location, location.bag_index) || {:ignore, :no_item},
         false <- ChallengeBags.runecrafting?(item.item_id),
         quantity =
           if(quantity == 0 or quantity > item.quantity, do: item.quantity, else: quantity),
         currency = sale_currency(item, vendor.sell_price_multiplier, quantity),
         false <- refused?(item.item_id, currency, account_id) do
      model =
        if quantity < item.quantity do
          Inventory.set_stack_count(model, item, item.quantity - quantity, :vendor)
        else
          {:ok, model} = Inventory.delete(model, {item.location, item.index}, :vendor)
          model
        end

      s = session()

      buyback = %{
        unique_id: s.next_id,
        item_id: item.item_id,
        quantity: quantity,
        currencies: buyback_currency(currency),
        durability: item.stored.durability,
        # The state the item comes back with; NexusForever's buyback list holds the sold Item itself.
        stored:
          Map.take(item.stored, [
            :durability,
            :bound,
            :max_durability,
            :charges,
            :random_seed,
            :enchant_id,
            :gem_ids,
            :circuit,
            :runes,
            :imbuement_progress
            | ScaledItems.fields()
          ]),
        sold_at: System.monotonic_time(:millisecond)
      }

      put_session(%{s | buyback: s.buyback ++ [buyback], next_id: s.next_id + 1})
      {:ok, model, currency, [%ServerBuybackItemUpdated{item: buyback}]}
    else
      true ->
        {:error, %ServerGenericError{error: ServerGenericError.vendor_i_wont_buy_that()}}

      {:ignore, _} = ignore ->
        ignore
    end
  end

  # A Multi-Claim account item stays in the account inventory when taken, so its item could be sold,
  # taken again and sold for ever. Our choice (docs/design/designed-values.md): no vendor pays for one
  # that can be claimed again (`Account.Items.claimable_again?/2`).
  # Refused rather than bought for 0, because the client shows its own price (`sale_currency/3`)
  # and the player would lose the item for nothing. An item that sells for nothing anyway still goes.
  defp refused?(_item_id, [], _account_id), do: false
  defp refused?(item_id, _currency, account_id), do: Items.claimable_again?(item_id, account_id)

  # A sale that pays nothing (a worn-down item at 0%) is bought back as 0 credits, the same shape as
  # a sale that pays a copper. With no currency, BuybackItem.write pads the slots as type 0 and the
  # client may find no sell price: the suspected cause of ui\Vendor\Vendor.lua:1224 (issue 914),
  # not confirmed in a client.
  defp buyback_currency([]), do: [{@credits, 0}]
  defp buyback_currency(currency), do: currency

  @doc """
  The Vendor window's Sell Junk button (ClientSellJunkToVendor, 0x0167): sell every junk item in
  the bags (Item2Category 94, the set the button counts) to the open vendor, each whole stack as
  `sell/4` sells it: the same credit, the same item deletion (reason Vendor) and one buyback entry
  per stack. A junk item the vendor would pay nothing for (no sell price, or worn down to 0) is
  kept, so nothing is thrown away, and so is one it refuses (`sell/4`). The credits are summed per currency. Nothing to sell is a quiet
  no-op (`{:ok, model}`): the auto-sell option sends this on every vendor open. No open vendor is
  ignored, as for a single sale. NexusForever has no handler for the message; the behaviour is the
  button's, read from the client (designed where the client says nothing).
  """
  def sell_junk(model, account_id \\ nil) do
    with %{} = vendor <- session().vendor || {:ignore, :no_vendor} do
      model
      |> Inventory.items()
      |> Enum.filter(
        &(&1.location == @bags and junk?(&1.item_id) and
            sale_currency(&1, vendor.sell_price_multiplier, &1.quantity) != [])
      )
      |> Enum.sort_by(& &1.index)
      |> Enum.take(@max_junk_per_sale)
      |> Enum.reduce({:ok, model, [], []}, fn item, {:ok, model, currency, packets} ->
        case sell(model, %{location: item.location, bag_index: item.index}, item.quantity, account_id) do
          {:ok, model, sold, after_packets} ->
            {:ok, model, add_currency(currency, sold), packets ++ after_packets}

          {kept, _} when kept in [:ignore, :error] ->
            {:ok, model, currency, packets}
        end
      end)
      |> case do
        {:ok, model, [], []} -> {:ok, model}
        sold -> sold
      end
    end
  end

  @doc "Whether an Item2 id is junk: Item2Category 94, what the Sell Junk button counts."
  @spec junk?(non_neg_integer()) :: boolean()
  def junk?(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> Map.get(item, :category_id) == @junk_category
      :error -> false
    end
  end

  defp add_currency(total, sold) do
    Enum.reduce(sold, total, fn {type, amount}, acc ->
      case List.keyfind(acc, type, 0) do
        {^type, have} -> List.keyreplace(acc, type, 0, {type, have + amount})
        nil -> acc ++ [{type, amount}]
      end
    end)
  end

  @doc """
  What selling `quantity` of a stored item to a vendor with `multiplier` pays,
  `[{currency_type_id, amount}]`, as the client prices it (`Item:GetSellPrice`,
  WildStar64 `0x14041bcc0`): per unit and per sell entry, credits are
  `trunc(amount * multiplier)` less the item's repair cost at its current
  durability, not below 0; other currencies pay their amount as listed. The
  total is the unit price times the quantity.
  """
  @spec sale_currency(map(), number(), pos_integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def sale_currency(item, multiplier, quantity) do
    percent = Durability.percent(item.stored)
    saved = item.stored |> Map.put(:item_id, item.item_id) |> ScaledItems.saved()

    for {type, amount} <- sell_price(item.item_id, saved),
        type != 0 and amount > 0,
        unit = unit_sale(item.item_id, type, amount, multiplier, percent, saved),
        unit > 0,
        do: {type, unit * quantity}
  end

  defp unit_sale(item_id, @credits, amount, multiplier, percent, saved),
    do: Durability.sell_price(item_id, amount, multiplier, percent, saved)

  defp unit_sale(_item_id, _type, amount, _multiplier, _percent, _saved), do: amount

  # -- buyback ---------------------------------------------------------------------

  @doc """
  NexusForever `ClientBuybackItemFromVendorHandler`: needs a free Inventory
  slot (ItemInventoryFull otherwise, sent as ServerItemError where
  NexusForever sends ServerGenericError) and the sale's currency back.
  """
  def buyback(model, money, unique_id) do
    s = session()

    with %{} = item <- Enum.find(s.buyback, &(&1.unique_id == unique_id)) || {:ignore, :no_item} do
      cond do
        Inventory.free_slots(model, 1) < 1 ->
          {:error,
           %BezgelorProtocol.Packets.World.ServerItemError{
             item_guid: 0,
             error_code: :item_inventory_full
           }}

        not affordable?(money, item.currencies) ->
          {:ignore, :cannot_afford}

        true ->
          {:ok, model} =
            Inventory.add(model, item.item_id, item.quantity, :no_reason, buyback_attrs(item))

          put_session(%{s | buyback: Enum.reject(s.buyback, &(&1.unique_id == unique_id))})

          {:ok, model, Enum.map(item.currencies, fn {type, amount} -> {type, -amount} end),
           [%ServerBuybackItemRemoved{unique_id: unique_id}]}
      end
    else
      {:ignore, _} = ignore -> ignore
    end
  end

  # The second clause is for an entry sold before a hot deploy of this module: it has no `stored`.
  defp buyback_attrs(%{stored: %{} = stored}), do: stored
  defp buyback_attrs(item), do: %{durability: item.durability}

  # -- currency (NexusForever CurrencyManager) ---------------------------------------

  @doc """
  Apply currency deltas (`{currency_type_id, delta}`) for a character; returns
  ServerCombatReward packets with each currency's new total
  (`CurrencyManager.CurrencyAmountUpdate`). Currencies we don't store are
  skipped with a warning. Raises (rolling back an enclosing transaction) when
  a currency would go negative.
  """
  def apply_currency(character_id, deltas, reason \\ :vendor) do
    {packets, changes} = stage_currency(character_id, deltas)
    publish_currency(character_id, changes, reason)
    packets
  end

  @doc "Apply deltas and return client packets and event data without emitting it yet."
  def stage_currency(character_id, deltas, opts \\ []) do
    changes =
      Enum.flat_map(deltas, fn {type, delta} ->
        case Db.currency_field(type) do
          nil ->
            Logger.warning("[Vendor] currency #{inspect(type)} isn't stored, skipped")
            []

          field ->
            {:ok, currency} = Db.modify_currency(character_id, field, delta, opts)
            [{type, delta, Map.fetch!(currency, field)}]
        end
      end)

    {Enum.map(changes, fn {type, _delta, total} -> ServerCombatReward.currency(type, total) end),
     changes}
  end

  @doc "Emit the currency events for a committed vendor operation."
  def publish_currency(character_id, changes, reason) do
    Enum.each(changes, fn {type, delta, total} ->
      BezgelorWorld.EconomyEvents.currency(character_id, type, delta, total, reason)
    end)
  end
end
