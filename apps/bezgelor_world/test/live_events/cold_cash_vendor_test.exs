defmodule BezgelorWorld.LiveEvents.ColdCashVendorTest do
  @moduledoc """
  The ColdCash vendor of Winterfest: the Holiday Merchandise Salesbot (Creature2 72585) sells the
  holiday goods the client prices in ColdCash (Item2VendorPrice, currencyTypeId0 9) at those
  prices, a purchase takes ColdCash and gives the item, and the unit stands beside Papa Phineas in
  both capitals only while Winterfest is on (docs/design/live-events.md).

  The stock is a designed list (`designed_vendor_stock.json`: the client has the prices, no source
  has the shop's contents), the position beside Papa Phineas a designed one.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerVendorItemsUpdated
  alias BezgelorWorld.{LiveEvents, Vendor}
  alias BezgelorWorld.Handler.VendorPurchaseHandler
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor, LiveEventHooks}

  @vendor 72_585
  @cold_cash 9
  @illium 22
  @thayd 51

  # Papa Phineas in each capital (world 22 and 51) and the salesbot's designed spot beside him.
  # In Thayd both face the room: half a turn from the marker's facing (2.4673), after the owner's test.
  # In Illium both keep the quest marker 49200's own facing (-1.57999, rounded to -1.58): the half-turn
  # (1.5616) was tried and rejected by the owner in play (the units faced away from the room).
  @phineas %{
    @illium => {68_648, {-3485.07, -884.964, -991.752}, -1.58},
    @thayd => {68_652, {3717.6, -837.912, -1638.79}, -0.6743}
  }

  # How much higher the salesbot stands than Papa Phineas: in Illium the plug of the plaza lays a teleporter's disc
  # there, and the salesbot stands on its top (-884.845) instead of 14 cm deep in its rim.
  @higher %{@illium => 0.119, @thayd => 0.0}

  # Item2VendorPrice: every item the client prices in ColdCash (currencyTypeId0 = 9 for all 67).
  # 85109 and 85293 are Winterfest goods with no client buy price; the shop sells them at our own
  # price (`designed_vendor_stock.json`, "prices"), before the 67 (see "the last good"). 85125 (the Sky Remodel, which unlocks
  # sky 205) is held off sale until it is shown to change the plot's sky end to end (owner, 2026-12-19). 92114 (the second Orbitron, with the name of 85293) is not sold.
  @stock ~w(
    85114 50426 50430 50451 85108 50422 50424 50425 50427 50428 50429 50435 50437 50438 50439
    50445 50446 50447 50448 50449 50450 50457 83678 83680 83682 83683 83684 83685 83686 83691
    83692 83694 85112 85111 50423 50431 50432 50433 50434 50436 50453 83679 83687 84814 84815
    84820 84821 85128 85113 50452 84812 84813 84818 84819 50634 84810 84811 84816 84817 85120
    85121 85122 85123 86392 86463 92787 92788
  ) |> Enum.map(&String.to_integer/1)

  # Our own ColdCash prices: the Proto-Present Turret 5 (as the Proto-Bow, the same kind of item)
  # and the Orbitron ground mount 100 (as the mount flair and the pets, the top client price).
  @own_prices %{85_109 => 5, 85_293 => 100}
  @own_stock [85_109, 85_293]
  @decor [50_455, 92_056, 92_057, 92_058, 92_094, 92_095, 92_096, 92_097, 92_098, 92_099]

  # The client's ColdCash price of each item.
  @prices %{
    85_114 => 1,
    50_426 => 5,
    50_430 => 5,
    50_451 => 5,
    85_108 => 5,
    50_422 => 10,
    50_424 => 10,
    50_425 => 10,
    50_427 => 10,
    50_428 => 10,
    50_429 => 10,
    50_435 => 10,
    50_437 => 10,
    50_438 => 10,
    50_439 => 10,
    50_445 => 10,
    50_446 => 10,
    50_447 => 10,
    50_448 => 10,
    50_449 => 10,
    50_450 => 10,
    50_457 => 10,
    83_678 => 10,
    83_680 => 10,
    83_682 => 10,
    83_683 => 10,
    83_684 => 10,
    83_685 => 10,
    83_686 => 10,
    83_691 => 10,
    83_692 => 10,
    83_694 => 10,
    85_112 => 10,
    85_111 => 20,
    50_423 => 25,
    50_431 => 25,
    50_432 => 25,
    50_433 => 25,
    50_434 => 25,
    50_436 => 25,
    50_453 => 25,
    83_679 => 25,
    83_687 => 25,
    84_814 => 25,
    84_815 => 25,
    84_820 => 25,
    84_821 => 25,
    85_128 => 25,
    85_113 => 30,
    50_452 => 50,
    84_812 => 50,
    84_813 => 50,
    84_818 => 50,
    84_819 => 50,
    50_634 => 75,
    84_810 => 75,
    84_811 => 75,
    84_816 => 75,
    84_817 => 75,
    85_120 => 100,
    85_121 => 100,
    85_122 => 100,
    85_123 => 100,
    86_392 => 100,
    86_463 => 100,
    92_787 => 100,
    92_788 => 100
  }

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :live_event_calendar_on)
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)

    :ok
  end

  defp cold_cash(character_id), do: Map.get(Inventory.money(character_id), @cold_cash, 0)

  # priv/data, the files' home (BezgelorData.DataDir.designed/0). Read as data, not resolved through
  # the extracted directory: no client table has these names.
  defp designed_path(file), do: Path.join(BezgelorData.DataDir.designed(), file)

  describe "the stock" do
    test "the salesbot sells the 67 items the client prices in ColdCash and our two" do
      # The stock record is the designed list (`designed_vendor_stock.json`).
      assert {:ok, %{items: stock}} =
               BezgelorData.Store.get_vendor_inventory_for_creature(@vendor)

      # (then the holiday's decor no source tells of: BezgelorData.DecorSources)
      assert Enum.map(stock, & &1.item_id) == @own_stock ++ @stock ++ @decor

      # The shop the client is sent offers them in the same order, index 1..69, and the decor while the holiday is on.
      assert {:ok, %{items: items}} = Vendor.stock(@vendor)
      assert Enum.map(items, & &1.item_id) == @own_stock ++ @stock
      assert Enum.map(items, & &1.index) == Enum.to_list(1..69)
      assert length(@stock) == 67
      assert map_size(@prices) == 67

      # The list is our design, and says so.
      additions =
        "designed_vendor_stock.json"
        |> designed_path()
        |> File.read!()
        |> Jason.decode!()
        |> Map.fetch!("additions")

      addition = Enum.find(additions, &(&1["creature_id"] == @vendor))
      assert addition["provenance"] == "derived"
      assert addition["basis"] =~ "ColdCash"
      assert addition["item_ids"] == @own_stock ++ @stock
    end

    test "the last good the client draws is one it prices in ColdCash, so the window keeps its ColdCash balance" do
      # The client's vendor window (Vendor.lua `DrawListItem`) sets its alternate-currency box, the
      # player's ColdCash balance, from each item it draws and keeps what the last one set; a list
      # sent in index order (no categories) draws the last item last. A good whose client price is
      # not ColdCash (our two own-priced goods) drawn last clears the box.
      assert {:ok, %{items: items}} = Vendor.stock(@vendor)
      last = List.last(items).item_id

      assert last in @stock,
             "the last good of the shop is #{last}, which the client does not price in ColdCash"
    end

    test "the two prices of our own are designed, and say so" do
      prices =
        "designed_vendor_stock.json"
        |> designed_path()
        |> File.read!()
        |> Jason.decode!()
        |> Map.fetch!("prices")
        |> Enum.filter(&(&1["currency_type_id"] == @cold_cash))

      assert Enum.sort(Enum.map(prices, & &1["item_id"])) == Enum.sort(@own_stock)

      for price <- prices do
        assert price["amount"] == Map.fetch!(@own_prices, price["item_id"])
        assert price["provenance"] == "guess"
        assert price["basis"] =~ "ColdCash"
      end
    end

    test "every item it sells costs the client's ColdCash price" do
      for item <- @stock do
        price = Enum.filter(Vendor.buy_price(item), fn {currency, _} -> currency != 0 end)
        assert price == [{@cold_cash, Map.fetch!(@prices, item)}], "item #{item}"
      end
    end

    test "the two goods without a client price cost our price in ColdCash, never credits or nothing" do
      for {item, amount} <- @own_prices do
        assert Vendor.buy_price(item) == [{@cold_cash, amount}, {0, 0}], "item #{item}"
      end
    end

    test "every item id of the stock is an item of the data" do
      for item <- @own_stock ++ @stock do
        assert {:ok, _item} = BezgelorData.Store.get(:items, item), "item #{item}"
      end
    end

    test "the second Orbitron (92114) and the Sky Remodel (85125) are not sold" do
      {:ok, %{items: items}} = Vendor.stock(@vendor)
      sold = MapSet.new(items, & &1.item_id)

      refute MapSet.member?(sold, 92_114), "item 92114 is on sale"
      refute MapSet.member?(sold, 85_125), "item 85125 (the Sky Remodel) is on sale"
      assert Enum.sort(Enum.map(sold, & &1)) == Enum.sort(@own_stock ++ @stock)
    end
  end

  describe "a purchase at the salesbot" do
    setup do
      {_account, character} = account_with_character(%{level: 50})
      world = 960_000 + System.unique_integer([:positive])
      zone = {world, 1}
      guid = EntityId.player(character.id)

      {:ok, _} = InstanceSupervisor.start_instance(world, 1, %{id: world, name: "Vendor test"})

      on_exit(fn -> InstanceSupervisor.stop_instance(world, 1) end)

      player = %Entity{
        guid: guid,
        type: :player,
        name: character.name,
        level: 50,
        position: {0.0, 0.0, 0.0}
      }

      assert :ok = Instance.enter(zone, player, Map.put(character, :appearance, nil), self())
      assert {:ok, vendor_unit} = Instance.spawn_creature(zone, 1, {0.0, 0.0, 0.0})

      assert :ok =
               Instance.update_creature(
                 zone,
                 vendor_unit,
                 &put_in(&1.entity.creature_id, @vendor)
               )

      assert {:ok, %{items: items}} = Vendor.open(@vendor, vendor_unit)

      %{
        character: character,
        guid: guid,
        vendor_unit: vendor_unit,
        state:
          BezgelorWorld.VendorStand.beside(
            %{
              session_data: %{
                character_id: character.id,
                world_id: world,
                instance_id: 1,
                entity_guid: guid
              }
            },
            vendor_unit
          ),
        items: items
      }
    end

    test "takes the price in ColdCash and gives the item", ctx do
      # Winterfest Cider: 1 ColdCash
      item = 85_114
      price = Map.fetch!(@prices, item)
      assert {:ok, _} = Characters.add_currency(ctx.character.id, :cold_cash, price + 4)
      assert cold_cash(ctx.character.id) == price + 4

      index = Enum.find(ctx.items, &(&1.item_id == item)).index
      payload = <<index::little-32, 1::little-32>>

      state = ctx.state

      assert {:reply_multi_world_encrypted, _packets, ^state} =
               VendorPurchaseHandler.handle(payload, state)

      assert cold_cash(ctx.character.id) == 4
      assert Enum.any?(Inventory.get_items(ctx.character.id), &(&1.item_id == item))
    end

    test "a purchase of a dearer item takes its own price", ctx do
      item = 85_120
      price = Map.fetch!(@prices, item)
      assert {:ok, _} = Characters.add_currency(ctx.character.id, :cold_cash, price)
      assert cold_cash(ctx.character.id) == price

      index = Enum.find(ctx.items, &(&1.item_id == item)).index
      payload = <<index::little-32, 1::little-32>>

      state = ctx.state

      assert {:reply_multi_world_encrypted, _packets, ^state} =
               VendorPurchaseHandler.handle(payload, state)

      assert cold_cash(ctx.character.id) == 0
      assert Enum.any?(Inventory.get_items(ctx.character.id), &(&1.item_id == item))
    end

    for {item, price} <- @own_prices do
      test "item #{item}, at our price of #{price} ColdCash, is bought for exactly that", ctx do
        item = unquote(item)
        price = unquote(price)
        assert {:ok, _} = Characters.add_currency(ctx.character.id, :cold_cash, price)

        index = Enum.find(ctx.items, &(&1.item_id == item)).index
        payload = <<index::little-32, 1::little-32>>

        state = ctx.state

        assert {:reply_multi_world_encrypted, _packets, ^state} =
                 VendorPurchaseHandler.handle(payload, state)

        assert cold_cash(ctx.character.id) == 0
        assert Enum.any?(Inventory.get_items(ctx.character.id), &(&1.item_id == item))
      end

      test "item #{item} is refused for one ColdCash less than #{price}, and takes nothing",
           ctx do
        item = unquote(item)
        price = unquote(price)
        assert {:ok, _} = Characters.add_currency(ctx.character.id, :cold_cash, price - 1)

        index = Enum.find(ctx.items, &(&1.item_id == item)).index
        payload = <<index::little-32, 1::little-32>>

        state = ctx.state
        assert {:ok, ^state} = VendorPurchaseHandler.handle(payload, state)
        assert cold_cash(ctx.character.id) == price - 1
        refute Enum.any?(Inventory.get_items(ctx.character.id), &(&1.item_id == item))
      end

      test "item #{item} is not given for nothing: no ColdCash, no item", ctx do
        item = unquote(item)
        index = Enum.find(ctx.items, &(&1.item_id == item)).index
        payload = <<index::little-32, 1::little-32>>

        state = ctx.state
        assert {:ok, ^state} = VendorPurchaseHandler.handle(payload, state)
        refute Enum.any?(Inventory.get_items(ctx.character.id), &(&1.item_id == item))
      end
    end

    for {item, price} <- @own_prices do
      test "item #{item} bought three at a time takes three times #{price} ColdCash, as before its window showed the price",
           ctx do
        item = unquote(item)
        price = unquote(price)
        index = Enum.find(ctx.items, &(&1.item_id == item)).index
        payload = <<index::little-32, 3::little-32>>
        state = ctx.state

        # One ColdCash short of three: refused, nothing taken.
        assert {:ok, _} = Characters.add_currency(ctx.character.id, :cold_cash, 3 * price - 1)
        assert {:ok, ^state} = VendorPurchaseHandler.handle(payload, state)
        assert cold_cash(ctx.character.id) == 3 * price - 1

        # Exactly three prices: bought, and nothing left.
        assert {:ok, _} = Characters.add_currency(ctx.character.id, :cold_cash, 1)

        assert {:reply_multi_world_encrypted, _packets, ^state} =
                 VendorPurchaseHandler.handle(payload, state)

        assert cold_cash(ctx.character.id) == 0
      end
    end

    test "with too little ColdCash it is refused and takes nothing", ctx do
      item = 85_120
      price = Map.fetch!(@prices, item)
      assert {:ok, _} = Characters.add_currency(ctx.character.id, :cold_cash, price - 1)

      index = Enum.find(ctx.items, &(&1.item_id == item)).index
      payload = <<index::little-32, 1::little-32>>

      state = ctx.state
      assert {:ok, ^state} = VendorPurchaseHandler.handle(payload, state)
      assert cold_cash(ctx.character.id) == price - 1
      refute Enum.any?(Inventory.get_items(ctx.character.id), &(&1.item_id == item))
    end
  end

  # The vendor window draws a price from the client's own item row unless the packet gives the item an
  # extra cost (`Vendor.open/2`, WildStar64 0x14047aba0), so our two own-priced goods, which have no client
  # buy price, showed 1 copper. Their packet entries carry the designed price as a currency cost; of the other
  # vendors' goods only the trade goods and the dye crates do.
  describe "the vendor window's price of the two goods of our own" do
    defp packet(creature), do: elem(Vendor.open(creature, 1), 1)

    # What `Vendor.open/2` makes the shop of: the published vendor of the creature, else its stock list.
    defp source_items(creature) do
      case BezgelorData.Store.get_entity_vendor(creature) do
        {:ok, vendor} ->
          vendor.items

        :error ->
          case Vendor.stock(creature) do
            {:ok, shop} -> shop.items
            :error -> []
          end
      end
    end

    defp encode(packet) do
      assert {:ok, writer} = ServerVendorItemsUpdated.write(packet, PacketWriter.new())
      PacketWriter.to_binary(writer)
    end

    test "each carries its designed price as a ColdCash extra cost, in the first slot only" do
      items = packet(@vendor).items

      for {item, price} <- @own_prices do
        entry = Enum.find(items, &(&1.item_id == item))

        assert Map.get(entry, :extra_cost1) == %{
                 type: 2,
                 quantity: price,
                 item_or_currency_id: @cold_cash
               },
               "item #{item}: #{inspect(entry)}"

        refute Map.has_key?(entry, :extra_cost2), "item #{item} has a second extra cost"
      end
    end

    test "the 67 goods the client prices in ColdCash carry none" do
      items = packet(@vendor).items
      assert length(items) == length(@own_stock ++ @stock)

      for item <- items, item.item_id in @stock do
        refute Map.has_key?(item, :extra_cost1), "item #{item.item_id} carries an extra cost"
        refute Map.has_key?(item, :extra_cost2), "item #{item.item_id} carries an extra cost"
      end
    end

    test "the stock a purchase reads (the session's) carries no extra cost, which would be charged once, not per quantity" do
      _ = packet(@vendor)
      stock = Vendor.stock(@vendor) |> elem(1)

      for item <- stock.items do
        refute Map.has_key?(item, :extra_cost1), "item #{item.item_id}"
      end
    end

    test "across every vendor, only the goods with a designed price differ from the stock the shop is made of" do
      creatures =
        for table <- [:vendor_inventories, :entity_vendors],
            vendor <- BezgelorData.Store.list(table),
            creature = Map.get(vendor, :creature_id),
            creature != nil,
            uniq: true,
            do: creature

      assert length(creatures) > 100

      changed =
        for creature <- creatures,
            {:ok, opened} <- [Vendor.open(creature, 1)],
            source = source_items(creature),
            item <- opened.items,
            Enum.find(source, &(&1.index == item.index)) != item,
            do: {creature, item.item_id}

      # The housing decor of our own rule (`housing/decor_vendor_test.exs`).
      decor = BezgelorData.DecorSources.prices()
      {decor, changed} = Enum.split_with(changed, fn {_creature, item} -> is_map_key(decor, item) end)
      assert decor != []

      # The trade goods priced in credits (`schematic_prices_test.exs`) are sold by many vendors.
      {trade_goods, own} =
        Enum.split_with(changed, fn {_creature, item} ->
          match?({:ok, {1, _}}, BezgelorData.Store.designed_vendor_price(item))
        end)

      assert trade_goods != []

      # Four dye crates have the price their vendor's page shows (`dye_crate_prices_test.exs`): all four at the four
      # Renown vendors, two of them at the four Elder Gem vendors.
      {crates, own} =
        Enum.split_with(own, fn {_creature, item} -> item in [37_097, 37_106, 37_107, 37_108] end)

      assert length(crates) == 24

      # Merchant Joka's 120 and Merchant Zaraak's 144 pieces of raid armor cost an imprint (`imprint_prices_test.exs`).
      {armor, own} =
        Enum.split_with(own, fn {creature, _item} -> creature in [70_002, 70_004] end)

      assert Enum.frequencies_by(armor, &elem(&1, 0)) == %{70_002 => 120, 70_004 => 144}

      # The five runecrafting bags at the four Renown vendors (`tradeskills/rune_bag_vendors_test.exs`).
      {bags, own} = Enum.split_with(own, fn {_creature, item} -> item in 83_755..83_759 end)

      assert Enum.sort(bags) ==
               for(creature <- [40_534, 51_882, 68_423, 68_424], bag <- 83_755..83_759, do: {creature, bag})

      # The Pure and the Divine one at the two Glory vendors, and the seven fragments at the two Rune Exchangers
      # (`tradeskills/rune_exchange_test.exs`).
      {glory, own} = Enum.split_with(own, fn {_creature, item} -> item in 83_761..83_762 end)
      assert Enum.sort(glory) == for(creature <- [70_005, 70_006], bag <- 83_761..83_762, do: {creature, bag})
      {traded, own} = Enum.split_with(own, fn {_creature, item} -> item in 78_097..78_103 end)
      assert Enum.sort(traded) == for(creature <- [72_973, 72_974], item <- 78_097..78_103, do: {creature, item})

      assert Enum.sort(own) == Enum.sort(for item <- @own_stock, do: {@vendor, item}),
             "window entries that differ from the shop's stock: #{inspect(own)}"
    end

    test "another vendor's packet is byte for byte the one its stock gives" do
      creature =
        BezgelorData.Store.list(:vendor_inventories)
        |> Enum.map(& &1.creature_id)
        |> Enum.find(&(&1 != @vendor and match?({:ok, %{items: [_ | _]}}, Vendor.stock(&1))))

      assert creature
      assert {:ok, shop} = Vendor.stock(creature)

      plain = %ServerVendorItemsUpdated{
        guid: 1,
        categories: shop.categories,
        items: shop.items,
        sell_price_multiplier: shop.sell_price_multiplier,
        buy_price_multiplier: shop.buy_price_multiplier
      }

      assert encode(packet(creature)) == encode(plain)
    end

    test "the salesbot's packet differs from its plain stock only in the two entries' extra cost bits" do
      assert {:ok, shop} = Vendor.stock(@vendor)

      plain = %ServerVendorItemsUpdated{
        guid: 1,
        categories: shop.categories,
        items: shop.items,
        sell_price_multiplier: shop.sell_price_multiplier,
        buy_price_multiplier: shop.buy_price_multiplier
      }

      with_costs = encode(packet(@vendor))
      without = encode(plain)

      assert byte_size(with_costs) == byte_size(without)
      assert with_costs != without

      # The same packet with the two costs written back into the plain items is the packet.
      costs =
        for {item, price} <- @own_prices,
            into: %{},
            do: {item, %{type: 2, quantity: price, item_or_currency_id: @cold_cash}}

      rebuilt = %{
        plain
        | items:
            Enum.map(
              plain.items,
              &if(c = costs[&1.item_id], do: Map.put(&1, :extra_cost1, c), else: &1)
            )
      }

      assert encode(rebuilt) == with_costs
    end
  end

  describe "where it stands" do
    # (Papa Phineas is the SuperMall's unit: he stands there with the mall open.)
    test "only while Winterfest is on, beside Papa Phineas' place in both capitals" do
      LiveEvents.override("supermall", :on)

      for {world, {phineas, phineas_position, yaw}} <- @phineas do
        refute @vendor in Enum.map(LiveEvents.spawn_defs(world), & &1.creature_id)

        LiveEvents.override("winterfest", :on)
        defs = LiveEvents.spawn_defs(world)
        phineas_def = Enum.find(defs, &(&1.creature_id == phineas))
        vendor_def = Enum.find(defs, &(&1.creature_id == @vendor))

        assert phineas_def, "Papa Phineas #{phineas} is not placed in world #{world}"
        assert vendor_def, "the ColdCash vendor is not placed in world #{world}"

        assert phineas_def.position == Enum.map(Tuple.to_list(phineas_position), &(&1 * 1.0))

        # 3 metres to the side, on the same floor, facing the same way.
        assert_in_delta Enum.at(vendor_def.position, 1),
                        Enum.at(phineas_def.position, 1) + @higher[world],
                        0.001

        assert distance(vendor_def.position, phineas_def.position) |> Float.round(1) == 3.0,
               "world #{world}: #{inspect(vendor_def.position)}"

        assert vendor_def.rotation == [yaw, 0.0, 0.0]
        assert vendor_def.rotation == phineas_def.rotation

        LiveEvents.override("winterfest", :off)
        refute @vendor in Enum.map(LiveEvents.spawn_defs(world), & &1.creature_id)
      end
    end

    test "the placed units really spawn: the salesbot stands beside Papa Phineas, facing his way" do
      LiveEvents.override("winterfest", :on)
      LiveEvents.override("supermall", :on)

      for {world, {phineas, _position, yaw}} <- @phineas do
        # The units of an open world's zone, spawned as the event's hooks spawn them.
        state = %{
          zone_id: world,
          instance_id: 1,
          zone_creatures: %Creatures{world_id: world}
        }

        {state, _added} = LiveEventHooks.sync(state)
        units = state.zone_creatures.creatures |> Map.values()

        vendor = Enum.find(units, &(&1.entity.creature_id == @vendor))
        giver = Enum.find(units, &(&1.entity.creature_id == phineas))

        assert vendor, "the ColdCash vendor is not spawned in world #{world}"
        assert giver, "Papa Phineas is not spawned in world #{world}"

        # It is a vendor to the client: the create packet's HasInteractionPrereq.
        assert vendor.spawn_def[:vendor]

        assert_in_delta elem(vendor.entity.position, 1),
                        elem(giver.entity.position, 1) + @higher[world],
                        0.001

        assert vendor.entity.rotation == {yaw, 0.0, 0.0}
        assert vendor.entity.rotation == giver.entity.rotation
      end
    end
  end

  defp distance([x1, y1, z1], [x2, y2, z2]) do
    :math.sqrt(:math.pow(x1 - x2, 2) + :math.pow(y1 - y2, 2) + :math.pow(z1 - z2, 2))
  end
end
