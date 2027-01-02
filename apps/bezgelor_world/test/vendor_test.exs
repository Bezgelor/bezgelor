defmodule BezgelorWorld.VendorTest do
  @moduledoc "NexusForever vendor logic on the inventory model (no database)."
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.{
    ServerBuybackItemRemoved,
    ServerBuybackItems,
    ServerBuybackItemUpdated,
    ServerItemDelete,
    ServerItemError,
    ServerVendorItemsUpdated
  }

  alias BezgelorWorld.{Inventory, Runecrafting, Vendor}
  alias BezgelorWorld.Trade.Rules

  # Supply Officer Mazzu (NexusForever world DB entity 263029)
  @mazzu 24491
  # Mazzu's first item: power level 5, quality 2, vendor multiplier 1.4
  @item 13179
  # A chest piece that binds when it is worn (Item2 bind_flags 0x10)
  @chest 1138

  defp model(items \\ []) do
    Inventory.new(
      1,
      for {id, item_id, slot, qty} <- items do
        %{
          id: id,
          item_id: item_id,
          container_type: :bag,
          slot: slot,
          quantity: qty,
          max_stack: 1,
          durability: 100,
          bound: false
        }
      end
    )
  end

  test "prices follow ItemInfo.CalculateVendorAmount (GameFormula 1078, 1026)" do
    # 7.5 x 5^2 x quality 2 x 1.4 = 525; sell x 0.15
    assert Vendor.buy_price(@item) == [{1, 525}, {0, 0}]
    assert Vendor.sell_price(@item) == [{1, 78}, {1, 0}]
    assert Vendor.buy_stack_count(@item) == 1
  end

  test "calculated prices are at least 1 copper, as the client computes them" do
    # PL 1, quality 2: 7.5 x 2 x the multipliers rounds down to 0 without the minimum
    assert [{1, buy}, _] = Vendor.buy_price(4_886)
    assert buy >= 1
    assert [{1, sell}, _] = Vendor.sell_price(4_886)
    assert sell >= 1
    assert Vendor.item_value(4_886) == buy
  end

  test "opening a vendor with NexusForever data" do
    assert {:ok, %ServerVendorItemsUpdated{guid: 77} = packet} = Vendor.open(@mazzu, 77)
    assert length(packet.categories) == 4
    assert length(packet.items) == 24
    assert %{index: 1, category_index: 1, item_id: @item} = hd(packet.items)
    assert Vendor.open(999_999_999, 77) == :error
    assert Vendor.selected_unit() == 77
  end

  test "a vendor without published stock opens an empty shop (sell, buyback and repair work)" do
    # Armorer Thaako in Gallow
    assert {:ok, %ServerVendorItemsUpdated{guid: 88, categories: [], items: []} = packet} =
             Vendor.open(21_264, 88)

    assert packet.sell_price_multiplier == 1.0
    assert Vendor.selected_unit() == 88

    assert {:ok, _model, [{1, 78}], _} =
             Vendor.sell(model([{5, @item, 2, 1}]), %{location: 1, bag_index: 2}, 1)
  end

  test "a vendor with an archived retail page opens exactly that stock (issue 213)" do
    # Amylee Silverstand (Creature2 312): Jabbithole listed 16 armor items; the old generated list had 100 others
    {:ok, inventory} = BezgelorData.Store.get_vendor_inventory_for_creature(312)
    assert inventory.provenance == "reference"
    page = Enum.map(inventory.items, & &1.item_id)
    assert length(page) == 16

    assert {:ok, %ServerVendorItemsUpdated{guid: 91} = packet} = Vendor.open(312, 91)
    assert packet.categories == []
    assert Enum.map(packet.items, & &1.item_id) == page
    assert Enum.map(packet.items, & &1.index) == Enum.to_list(1..16)
    assert Enum.all?(packet.items, &(&1.category_index == 0))
    assert Vendor.selected_unit() == 91
  end

  test "a Settler Tech-Totem vendor opens the three Tech-Totems, not the guessed settler list (issue 213)" do
    # Creature2 25931 and 26606, put up by the Settler improvement "Tech Totem Vendor" (Fort Vigilance,
    # Wilderrun, among others): Jabbithole saw none of them, but all ten vendors of the name it saw sold
    # Assault Power 14724, Health Recovery 14726 and Resistance 14727 Tech-Totem. The guessed list every
    # settler vendor shared had nine other items.
    for creature_id <- [25931, 26606] do
      {:ok, inventory} = BezgelorData.Store.get_vendor_inventory_for_creature(creature_id)
      assert inventory.provenance == "derived", inspect({creature_id, inventory.provenance})
      assert inventory.basis =~ "matched by stock"

      assert {:ok, %ServerVendorItemsUpdated{} = packet} = Vendor.open(creature_id, 93)
      assert packet.items |> Enum.map(& &1.item_id) |> Enum.sort() == [14724, 14726, 14727]
    end
  end

  test "a vendor never sells a retired item (Item2 flags 0x4000), and keeps the others (issue 1264)" do
    # U-Craft Lite Vendbot (Creature2 35997): its archived page lists Iron Chunk 12542 (flags
    # 16385, retired; the quest material is 81821) and item 12631 (flags 0).
    {:ok, inventory} = BezgelorData.Store.get_vendor_inventory_for_creature(35997)
    page = Enum.map(inventory.items, & &1.item_id)
    assert 12542 in page, inspect({inventory.vendor_id, inventory.provenance, page})
    assert 12631 in page

    assert {:ok, %{items: items}} = Vendor.stock(35997)
    sold = Enum.map(items, & &1.item_id)
    refute 12542 in sold
    assert 12631 in sold
    assert Enum.map(items, & &1.index) == Enum.to_list(1..length(items))
  end

  test "a guessed vendor opens its filtered generated stock, not an empty shop (issue 213)" do
    guessed =
      BezgelorData.Store.get_all_vendors()
      |> Enum.find(fn v ->
        match?(
          {:ok, %{provenance: "guess", items: [_ | _]}},
          BezgelorData.Store.get_vendor_inventory(v.id)
        ) and
          BezgelorData.Store.get_entity_vendor(v.creature_id) == :error and
          match?({:ok, _}, BezgelorData.Store.get_creature_full(v.creature_id))
      end)

    assert guessed

    {:ok, inventory} = BezgelorData.Store.get_vendor_inventory(guessed.id)
    assert inventory.provenance == "guess"
    assert inventory.items != []

    # The generated list was filtered of retail-only rows; the basis says so.
    assert inventory.basis =~ "was filtered"

    assert {:ok, %ServerVendorItemsUpdated{guid: 92} = packet} =
             Vendor.open(guessed.creature_id, 92)

    # A retired item (Item2 flags 0x4000) is never offered (issue 1264).
    offered =
      inventory.items
      |> Enum.map(& &1.item_id)
      |> Enum.reject(&BezgelorWorld.Marketplace.Rules.retired_item?/1)

    assert packet.categories == []
    assert Enum.map(packet.items, & &1.item_id) == offered
    assert Enum.map(packet.items, & &1.index) == Enum.to_list(1..length(offered))
    assert Enum.all?(packet.items, &(&1.category_index == 0))
    assert Vendor.selected_unit() == 92
  end

  test "a guessed vendor whose filtered stock is empty still opens an empty shop" do
    empty =
      BezgelorData.Store.get_all_vendors()
      |> Enum.find(fn v ->
        match?(
          {:ok, %{provenance: "guess", items: []}},
          BezgelorData.Store.get_vendor_inventory(v.id)
        ) and
          BezgelorData.Store.get_entity_vendor(v.creature_id) == :error and
          match?({:ok, _}, BezgelorData.Store.get_creature_full(v.creature_id))
      end)

    assert empty
    assert Vendor.stock(empty.creature_id) == :error

    assert {:ok, %ServerVendorItemsUpdated{items: [], categories: []}} =
             Vendor.open(empty.creature_id, 93)
  end

  test "buying from an archived vendor charges the client's price and creates the item" do
    {:ok, %ServerVendorItemsUpdated{items: [first | _]}} = Vendor.open(312, 91)
    [{1, price}, _] = Vendor.buy_price(first.item_id)

    assert {:ignore, :cannot_afford} = Vendor.purchase(model(), %{1 => price - 1}, first.index, 1)
    assert {:ok, model, [{1, cost}], []} = Vendor.purchase(model(), %{1 => price}, first.index, 1)
    assert cost == -price
    assert [{:item_add, _, :no_reason}] = model.packets
    assert {:ignore, :no_item} = Vendor.purchase(model(), %{1 => 1_000_000}, 17, 1)
  end

  test "an equipped bag is not sold while its items fit nowhere else" do
    {:ok, _} = Vendor.open(@mazzu, 77)
    item = %{quantity: 1, max_stack: 1, durability: 100, bound: false}
    bag = Map.merge(item, %{id: 20, item_id: 4753, container_type: :equipped, slot: 17})

    held =
      for i <- 0..16,
          do: Map.merge(item, %{id: 100 + i, item_id: @item, container_type: :bag, slot: i})

    equipped = %{location: 0, bag_index: 17}

    assert {:error, %ServerItemError{item_guid: 20, error_code: :item_bag_must_be_empty}} =
             Vendor.sell(Inventory.new(1, [bag | held]), equipped, 1)

    assert {:ok, model, _, _} = Vendor.sell(Inventory.new(1, [bag | tl(held)]), equipped, 1)
    assert model.bags[1].slots == 16
  end

  test "a damaged item sells for less: the repair cost comes off (the client's GetSellPrice)" do
    {:ok, _} = Vendor.open(@mazzu, 77)

    damaged = fn durability ->
      Inventory.new(1, [
        %{
          id: 5,
          item_id: @item,
          container_type: :bag,
          slot: 2,
          quantity: 1,
          max_stack: 1,
          durability: durability,
          bound: false
        }
      ])
    end

    # 78 copper new; the client shows 23 of its 25 points at 90% (repair 11), 13
    # points at 50% (repair 63) and none at 0% (repair 131, more than it fetches)
    assert {:ok, _, [{1, 78}], _} = Vendor.sell(damaged.(100), %{location: 1, bag_index: 2}, 1)
    assert {:ok, _, [{1, 67}], _} = Vendor.sell(damaged.(90), %{location: 1, bag_index: 2}, 1)
    assert {:ok, _, [{1, 15}], _} = Vendor.sell(damaged.(50), %{location: 1, bag_index: 2}, 1)
    assert {:ok, _, [], _} = Vendor.sell(damaged.(0), %{location: 1, bag_index: 2}, 1)
  end

  test "purchase charges credits and creates the item" do
    assert {:ignore, :no_vendor} = Vendor.purchase(model(), %{1 => 10_000}, 1, 1)
    {:ok, _} = Vendor.open(@mazzu, 77)

    assert {:ignore, :cannot_afford} = Vendor.purchase(model(), %{1 => 524}, 1, 1)
    assert {:ignore, :no_item} = Vendor.purchase(model(), %{1 => 10_000}, 99, 1)

    assert {:ok, model, [{1, -1050}], []} = Vendor.purchase(model(), %{1 => 10_000}, 1, 2)
    assert [{:item_add, _, :no_reason}, {:item_add, _, :no_reason}] = model.packets
  end

  test "a purchase names at least one item, and no more than there is money and room for" do
    # Goods priced in credits, in Elder Gems (Merchant Gigax) and in Glory (Supplier Krystof).
    for {vendor, item_id, currency} <- [
          {@mazzu, @item, 1},
          {55_030, 44_138, 3},
          {70_005, 83_761, 7}
        ] do
      {:ok, shop} = Vendor.open(vendor, 77)
      %{index: index} = Enum.find(shop.items, &(&1.item_id == item_id))

      rich = %{1 => 1_000_000_000_000, 3 => 1_000_000_000, 7 => 1_000_000_000}
      empty = model()

      assert {:ok, bought, [{^currency, price}], []} = Vendor.purchase(empty, rich, index, 1)
      assert price < 0 and bought.packets != []

      for count <- [0, -1, -4_294_967_296],
          do: assert({:ignore, :no_quantity} = Vendor.purchase(empty, rich, index, count))

      # The largest count the message can hold: too dear, or with money for it no room.
      most = 4_294_967_295
      assert {:ignore, :cannot_afford} = Vendor.purchase(empty, rich, index, most)
      all = Map.new(rich, fn {type, _} -> {type, most * 1_000_000_000} end)

      assert {:error, %ServerItemError{error_code: :item_inventory_full}} =
               Vendor.purchase(empty, all, index, most)
    end
  end

  test "purchase into a full inventory fails before charging" do
    {:ok, _} = Vendor.open(@mazzu, 77)
    full = model(for i <- 0..15, do: {100 + i, 447, i, 1})

    assert {:error, %ServerItemError{error_code: :item_inventory_full}} =
             Vendor.purchase(full, %{1 => 10_000}, 1, 1)
  end

  test "sell, then buy back" do
    {:ok, _} = Vendor.open(@mazzu, 77)

    assert {:ok, model, [{1, 78}], [%ServerBuybackItemUpdated{item: item}]} =
             Vendor.sell(model([{5, @item, 2, 1}]), %{location: 1, bag_index: 2}, 1)

    assert model.packets == [%ServerItemDelete{guid: 5, reason: :vendor}]
    assert %{unique_id: 1, item_id: @item, quantity: 1, currencies: [{1, 78}]} = item

    assert {:ignore, :cannot_afford} = Vendor.buyback(model(), %{1 => 10}, 1)

    assert {:ok, model, [{1, -78}], [%ServerBuybackItemRemoved{unique_id: 1}]} =
             Vendor.buyback(model(), %{1 => 100}, 1)

    assert [{:item_add, _, :no_reason}] = model.packets
    assert {:ignore, :no_item} = Vendor.buyback(model(), %{1 => 100}, 1)
  end

  # Buyback re-created the item with its durability alone: an item bound by wearing it came back
  # unbound (free to trade and auction), without its runes, circuit, charges and imbuements.
  test "an item bought back is still bound and keeps its runes, circuit, charges and imbuements" do
    {:ok, _} = Vendor.open(@mazzu, 77)

    state = %{
      durability: 80,
      max_durability: 90,
      bound: true,
      charges: 3,
      random_seed: 12,
      enchant_id: 34,
      gem_ids: [56],
      circuit: %{"stat" => 1},
      runes: %{"slots" => [1], "installed" => [78]},
      imbuement_progress: 2
    }

    place = %{id: 5, item_id: @chest, container_type: :bag, slot: 2, quantity: 1, max_stack: 1}
    sold = Inventory.new(1, [Map.merge(place, state)])

    assert {:ok, _, _, _} = Vendor.sell(sold, %{location: 1, bag_index: 2}, 1)
    assert {:ok, bought, _, _} = Vendor.buyback(model(), %{1 => 1_000_000}, 1)

    # The row that is written
    assert [{:insert, row}] = Inventory.changes(bought)
    assert Map.take(row, Map.keys(state)) == state

    # The chest binds when worn, not when picked up: only its row says that it is bound.
    refute Rules.soulbound?(@chest)
    assert Rules.soulbound?(@chest, row.bound)
  end

  test "an item without runes keeps its rune slots through a sale and a buyback" do
    {:ok, _} = Vendor.open(@mazzu, 77)
    %{slots: [_ | _] = slots} = Runecrafting.state(%{id: 5, item_id: @chest}, nil)

    assert {:ok, _, _, [%ServerBuybackItemUpdated{item: entry}]} =
             Vendor.sell(model([{5, @chest, 2, 1}]), %{location: 1, bag_index: 2}, 1)

    assert {:ok, bought, _, _} = Vendor.buyback(model(), %{1 => 1_000_000}, entry.unique_id)
    assert [{:insert, row}] = Inventory.changes(bought)
    assert row.runes == %{"slots" => slots, "installed" => List.duplicate(0, length(slots))}
  end

  # Issue 914: a sale that pays nothing (here a worn-down item at 0%) left the buyback record with no
  # currency, which the client writes as type 0 padding. Its Item then has no sell price, and buying
  # it back raises ui\Vendor\Vendor.lua:1224 (GetSellPrice():Multiply on nil) and closes every vendor.
  test "a sale that pays nothing is bought back as 0 credits, never as an empty currency (issue 914)" do
    {:ok, _} = Vendor.open(@mazzu, 77)

    worn =
      Inventory.new(1, [
        %{
          id: 5,
          item_id: @item,
          container_type: :bag,
          slot: 2,
          quantity: 1,
          max_stack: 1,
          durability: 0,
          bound: false
        }
      ])

    assert {:ok, _, [], [%ServerBuybackItemUpdated{item: item}]} =
             Vendor.sell(worn, %{location: 1, bag_index: 2}, 1)

    assert item.currencies == [{1, 0}]
    assert %ServerBuybackItems{items: [%{currencies: [{1, 0}]}]} = Vendor.buyback_list()

    assert {:ok, _, [{1, 0}], [%ServerBuybackItemRemoved{unique_id: 1}]} =
             Vendor.buyback(model(), %{1 => 0}, 1)
  end

  test "selling part of a stack keeps the rest" do
    {:ok, _} = Vendor.open(@mazzu, 77)

    assert {:ok, model, _, _} =
             Vendor.sell(model([{5, 987, 0, 12}]), %{location: 1, bag_index: 0}, 5)

    assert [%{guid: 5, stack_count: 7, reason: :vendor}] = model.packets
  end

  test "buyback items expire after 30 minutes" do
    {:ok, _} = Vendor.open(@mazzu, 77)
    {:ok, _, _, _} = Vendor.sell(model([{5, @item, 2, 1}]), %{location: 1, bag_index: 2}, 1)
    assert Vendor.expire_buyback() == []
    later = System.monotonic_time(:millisecond) + 1_800_000
    assert [%ServerBuybackItemRemoved{unique_id: 1}] = Vendor.expire_buyback(later)
    assert Vendor.session().buyback == []
  end

  # The client fails on a ServerBuybackItemRemoved for an item its list lacks and drops the player
  # to the login screen; on a vendor open the whole list goes instead, expired items left out.
  test "a vendor open sends the whole buyback list, without expired items" do
    {:ok, _} = Vendor.open(@mazzu, 77)
    {:ok, _, _, _} = Vendor.sell(model([{5, @item, 2, 1}]), %{location: 1, bag_index: 2}, 1)
    assert %ServerBuybackItems{items: [%{unique_id: 1}]} = Vendor.buyback_list()

    later = System.monotonic_time(:millisecond) + 1_800_000
    assert %ServerBuybackItems{items: []} = Vendor.buyback_list(later)
    assert Vendor.session().buyback == []
  end

  # Junk (Item2Category 94): Megatech Battlebot drops, stacks of up to 100.
  @junk_a 7437
  @junk_b 7438

  defp sale(model, location, index) do
    item = Inventory.get_item(model, location, index)
    Vendor.sale_currency(item, Vendor.session().vendor.sell_price_multiplier, item.quantity)
  end

  test "Sell Junk sells every junk stack in the bags, credits the sum and leaves the rest" do
    {:ok, _} = Vendor.open(@mazzu, 77)
    before = model([{5, @junk_a, 0, 3}, {6, @item, 2, 1}, {7, @junk_b, 4, 1}])
    assert Vendor.junk?(@junk_a) and Vendor.junk?(@junk_b) and not Vendor.junk?(@item)

    [{1, a}] = sale(before, 1, 0)
    [{1, b}] = sale(before, 1, 4)

    assert {:ok, model, [{1, total}], buyback_packets} = Vendor.sell_junk(before)
    assert total == a + b

    assert model.packets == [
             %ServerItemDelete{guid: 5, reason: :vendor},
             %ServerItemDelete{guid: 7, reason: :vendor}
           ]

    assert Inventory.get_item(model, 1, 2).item_id == @item
    assert Inventory.get_item(model, 1, 0) == nil and Inventory.get_item(model, 1, 4) == nil

    assert [
             %ServerBuybackItemUpdated{item: %{item_id: @junk_a, quantity: 3}},
             %ServerBuybackItemUpdated{item: %{item_id: @junk_b, quantity: 1}}
           ] = buyback_packets

    assert [
             %{item_id: @junk_a, currencies: [{1, ^a}]},
             %{item_id: @junk_b, currencies: [{1, ^b}]}
           ] =
             Vendor.session().buyback
  end

  test "Sell Junk with no junk is a quiet no-op, and without an open vendor it is ignored" do
    {:ok, _} = Vendor.open(@mazzu, 77)
    plain = model([{6, @item, 2, 1}])
    assert {:ok, ^plain} = Vendor.sell_junk(plain)
    assert Vendor.session().buyback == []

    Vendor.restore_session(%{vendor: nil, buyback: [], next_id: 1})
    assert {:ignore, :no_vendor} = Vendor.sell_junk(model([{5, @junk_a, 0, 3}]))
  end

  test "Sell Junk keeps a junk item the vendor would pay nothing for" do
    {:ok, _} = Vendor.open(@mazzu, 77)
    s = Vendor.session()
    Vendor.restore_session(%{s | vendor: %{s.vendor | sell_price_multiplier: 0.0}})

    worthless = model([{5, @junk_a, 0, 3}])
    assert sale(worthless, 1, 0) == []
    assert {:ok, ^worthless} = Vendor.sell_junk(worthless)
  end

  test "Sell Junk touches only the bags, not the bank" do
    {:ok, _} = Vendor.open(@mazzu, 77)

    banked =
      Inventory.new(1, [
        %{
          id: 5,
          item_id: @junk_a,
          container_type: :bank,
          slot: 0,
          quantity: 3,
          max_stack: 100,
          durability: 100,
          bound: false
        }
      ])

    assert {:ok, ^banked} = Vendor.sell_junk(banked)
  end

  describe "offered?/1 (the client's Vendor activation)" do
    # Creature2 activationFlags: bank 0x1, guild bank 0x8000, broker 0x20000, auction house
    # 0x40000, CREDD 0x2000000; each of these is in the vendor tables with an empty stock.
    @banker_fenri 45_021
    @depositron 45_057
    @guild_banker 52_533
    @auctioneer 45_058
    @broker 45_060
    @credd 64_793

    test "a banker, guild banker, auctioneer, broker or CREDD exchange with nothing to sell is not a vendor" do
      for id <- [@banker_fenri, @depositron, @guild_banker, @auctioneer, @broker, @credd] do
        assert {:ok, _} = BezgelorData.Store.get_vendor_by_creature(id)
        refute Vendor.offered?(id), "creature #{id} is offered as a vendor"
      end

      # Its own window still knows it: the bank needs the banker (BezgelorWorld.Bank).
      assert BezgelorWorld.Bank.banker?(@banker_fenri)
    end

    test "the Account Depositron (activation 0x10000000, the shared realm bank) is not a vendor" do
      # Its vendor row is a guessed list (vendor_type shared_realm_bank), so its own window
      # is the account bank, not a shop (production report 1270: "opens a vendor window").
      depositron = 75_889

      assert {:ok, %{provenance: "guess", items: [_ | _]}} =
               BezgelorData.Store.get_vendor_inventory_for_creature(depositron)

      refute Vendor.offered?(depositron), "the Account Depositron is offered as a vendor"
    end

    test "vendors stay vendors, with or without stock, and a service NPC that sells stays one" do
      # Mazzu (NexusForever stock); Merchant Jakka, an AMP vendor in the table with no stock
      # (an empty shop) and activationFlags 0
      assert Vendor.offered?(@mazzu)
      assert Vendor.offered?(53_335)
      # A M.A.C. ability trainer (activationFlags 0x10) with a stock list
      assert Vendor.offered?(29_067)
    end

    test "a stylist with only a guessed stock is not a vendor, so the client opens its appearance window" do
      # The seven "Protostar Appearance Modificator" rows of the vendor tables (vendor type
      # stylist, Creature2 activationFlags 0x1000) and their guessed list of bags.
      for id <- [51_913, 51_914, 65_347, 65_351, 65_465, 71_501, 71_502] do
        assert {:ok, _} = BezgelorData.Store.get_vendor_by_creature(id)

        assert {:ok, %{provenance: "guess", items: [_ | _]}} =
                 BezgelorData.Store.get_vendor_inventory_for_creature(id)

        assert Vendor.stylist?(id)
        refute Vendor.offered?(id), "stylist #{id} is offered as a vendor"
      end

      refute Vendor.stylist?(@mazzu)
    end

    test "a reputation vendor of the Deradune Watch is offered as a vendor (issue 1710)" do
      # Mika, Bloodfire Reputation Vendor (Deradune; Creature2 affiliation 548, "The Deradune
      # Watch"). Her row is in the tables with no interaction flags of her own, so only her
      # affiliation makes her a vendor; without one the client gets no Vendor activation.
      mika = 10_004

      assert {:ok, %{vendor_type: "deradune_rep"}} =
               BezgelorData.Store.get_vendor_by_creature(mika)

      assert Vendor.offered?(mika), "Mika (10004) is not offered as a vendor"
    end

    test "a merchant whose affiliation the client marks as a reputation vendor is offered, with a shop (issue 366)" do
      # MiniMapMarker VendorReputation on the affiliation: Merchant Holdster (The Algoroc Accord), Fenan
      # Sunstrider (The Whitevale Frontier), Melri Gladewalker (Protectors of Celestion) and the Coldburrow
      # Queen (Sim Core Incentivizer), none of them in tools/npc_vendors.py's affiliation map.
      for id <- [13_386, 35_432, 36_391, 53_376] do
        assert {:ok, %{vendor_type: "reputation"}} = BezgelorData.Store.get_vendor_by_creature(id)
        assert Vendor.offered?(id), "creature #{id} is not offered as a vendor"
        assert {:ok, _shop} = Vendor.stock(id)
      end
    end

    test "a creature that is no vendor is not offered" do
      refute Vendor.offered?(25_992)
      refute Vendor.offered?(999_999_999)
    end
  end
end
