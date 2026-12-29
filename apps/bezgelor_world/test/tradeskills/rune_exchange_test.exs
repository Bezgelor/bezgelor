defmodule BezgelorWorld.Tradeskills.RuneExchangeTest do
  @moduledoc """
  Runecrafter Darkbrand (Thayd) and Runecrafter Alta (Illium) trade rune fragments up, 2 to 12 of one level for one of
  the next (a retail screenshot of Darkbrand's window). The price is taken from the supply satchel and the bags, once
  for each trade. A Set Focus of a Divine or a Pure bag makes a set rune.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.ChallengeBags
  alias BezgelorData.Store
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerItemError, ServerVendorItemsUpdated}
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.Handler.VendorPurchaseHandler
  alias BezgelorWorld.Marketplace.Rules
  alias BezgelorWorld.{Crafting, Inventory, SupplySatchel, Tradeskills, Vendor}

  @exchangers [72_973, 72_974]
  @heading 451_464
  @lesser 78_096
  @normal 78_097
  # Normal to Divine: so many of the fragment one step below
  @rates %{
    78_097 => 2,
    78_098 => 3,
    78_099 => 4,
    78_100 => 5,
    78_101 => 8,
    78_102 => 10,
    78_103 => 12
  }
  @runecrafting 22

  # (`unit`: the vendor's; without one a trade asks for nobody beside the player)
  defp open(vendor \\ 72_973, unit \\ nil) do
    assert {:ok, %ServerVendorItemsUpdated{} = shop} = Vendor.open(vendor, unit)
    shop
  end

  defp index(item_id), do: Enum.find(open().items, &(&1.item_id == item_id)).index

  defp with_items(items) do
    Enum.reduce(items, Inventory.new(1, []), fn {item, n}, model ->
      {:ok, model} = Inventory.create(model, item, n)
      model
    end)
  end

  defp satchel_of(items) do
    Enum.reduce(items, %{}, fn {item, n}, satchel ->
      {satchel, ^n, 0} = SupplySatchel.add(satchel, item, n)
      satchel
    end)
  end

  describe "the window" do
    test "both list the seven fragments with their price, under Runecrafting" do
      for vendor <- @exchangers do
        shop = open(vendor)
        assert %{index: group} = Enum.find(shop.categories, &(&1.localised_text_id == @heading))
        listed = Enum.filter(shop.items, &(&1.category_index == group))
        assert Enum.map(listed, & &1.item_id) == Enum.sort(Map.keys(@rates))

        for entry <- listed do
          rate = @rates[entry.item_id]
          below = entry.item_id - 1
          assert %{type: 1, quantity: ^rate, item_or_currency_id: ^below} = entry.extra_cost1
        end

        assert {:ok, _} = ServerVendorItemsUpdated.write(open(vendor, 1), PacketWriter.new())
      end
    end

    test "both stand in the world" do
      for vendor <- @exchangers, do: assert(Store.get_spawns_for_creature(vendor) != [])
    end

    test "a rate is what one basic rune of the level costs in fragments" do
      for {fragment, rate} <- @rates do
        costs =
          for %{tradeSkillId: @runecrafting, item2IdMaterial01: ^fragment, item2IdMaterial02: 0} =
                s <-
                Store.list(:tradeskill_schematics),
              do: s.materialCost01

        assert Enum.uniq(costs) == [rate], "fragment #{fragment}: #{inspect(Enum.uniq(costs))}"
      end
    end

    test "nothing went off sale: the other goods stay, outside the heading" do
      for vendor <- @exchangers do
        {:ok, %{items: items}} = Store.get_vendor_inventory_for_creature(vendor)
        others = for %{item_id: id} <- items, not is_map_key(@rates, id), do: id
        assert length(others) == 9
        # (20759 and 20760 are retired items, which no vendor offers: `Vendor.stock/1`)
        assert Enum.filter(others, &Rules.retired_item?/1) == [20_759, 20_760]
        own = others -- [20_759, 20_760]
        assert for(%{category_index: 0, item_id: id} <- open(vendor).items, do: id) == own
      end
    end

    test "the trade goes one way: no vendor gives a fragment for one of its own level or above, or for money" do
      for vendor <- Store.get_all_vendors(),
          {:ok, shop} <- [Vendor.stock(vendor.creature_id)],
          %{item_id: item} = entry <- shop.items,
          item in 78_096..78_103 do
        assert vendor.creature_id in @exchangers
        assert [%{type: 1, item_or_currency_id: paid}] = entry.costs
        assert paid == item - 1
      end
    end
  end

  describe "a trade" do
    test "takes the fragments from the bags" do
      for {fragment, rate} <- @rates do
        model = with_items([{fragment - 1, rate + 1}])
        assert {:ok, model, [], []} = Vendor.purchase(model, %{}, index(fragment), 1)
        assert Inventory.item_count(model, fragment) == 1
        assert Inventory.item_count(model, fragment - 1) == 1
      end
    end

    test "with one too few takes nothing, however much money there is" do
      for {fragment, rate} <- @rates do
        model = with_items([{fragment - 1, rate - 1}])

        assert {:ignore, :missing_cost_items} =
                 Vendor.purchase(model, %{1 => 1_000_000_000, 2 => 100_000}, index(fragment), 1)
      end
    end

    test "several at once cost each its price" do
      at = index(78_103)

      assert {:ok, model, [], []} = Vendor.purchase(with_items([{78_102, 40}]), %{}, at, 3)
      assert Inventory.item_count(model, 78_103) == 3
      assert Inventory.item_count(model, 78_102) == 4

      assert {:ignore, :missing_cost_items} =
               Vendor.purchase(with_items([{78_102, 35}]), %{}, at, 3)
    end

    test "a price larger than a stack is taken from several" do
      assert {:ok, model, [], []} =
               Vendor.purchase(with_items([{78_102, 500}]), %{}, index(78_103), 25)

      assert Inventory.item_count(model, 78_102) == 200
      assert Inventory.item_count(model, 78_103) == 25
    end

    test "over a stack's limit the rest begins a new stack" do
      model = with_items([{@normal, 249}, {@lesser, 6}])
      assert {:ok, model, [], []} = Vendor.purchase(model, %{}, index(@normal), 3)

      assert for(%{item_id: @normal, quantity: n} <- Inventory.items(model), do: n) |> Enum.sort() ==
               [2, 250]

      assert Inventory.item_count(model, @lesser) == 0
    end

    test "with no room for the new stack nothing is taken" do
      full =
        Enum.reduce_while(1..500, with_items([{@lesser, 10}]), fn _, model ->
          case Inventory.create(model, 83_755, 1) do
            {:ok, model} -> {:cont, model}
            {:error, _} -> {:halt, model}
          end
        end)

      assert {:error, %ServerItemError{error_code: :item_inventory_full}} =
               Vendor.purchase(full, %{}, index(@normal), 1)
    end

    test "the satchel pays first, the bags the rest" do
      material = SupplySatchel.material_id(78_102)
      satchel = fn -> satchel_of([{78_102, 5}]) end

      assert {:ok, model, [{{:satchel, ^material}, -5}], []} =
               Vendor.purchase(with_items([{78_102, 8}]), %{}, index(78_103), 1, satchel)

      assert Inventory.item_count(model, 78_102) == 1

      assert {:ignore, :missing_cost_items} =
               Vendor.purchase(with_items([{78_102, 6}]), %{}, index(78_103), 1, satchel)
    end
  end

  describe "through the database" do
    setup do
      Vendor.reset_session()
      {_account, character} = account_with_character()

      session = %{
        character_id: character.id,
        character_name: character.name,
        character: character
      }

      {:ok, cid: character.id, state: %{session_data: session}, character: character}
    end

    defp put_satchel(cid, items), do: BezgelorDb.Tradeskills.put_satchel(cid, satchel_of(items))
    defp in_satchel(cid, item), do: SupplySatchel.count(SupplySatchel.load(cid), item)

    defp in_bags(cid, item),
      do: Enum.sum(for(i <- Db.get_items(cid), i.item_id == item, do: i.quantity))

    defp trade(ctx, item, count) do
      at = index(item)
      VendorPurchaseHandler.handle(<<at::little-32, count::little-32>>, ctx.state)
    end

    test "fragments in the satchel are taken there, and the bags hold what was traded for", ctx do
      put_satchel(ctx.cid, [{@lesser, 5}])
      trade(ctx, @normal, 2)
      assert {in_satchel(ctx.cid, @lesser), in_bags(ctx.cid, @normal)} == {1, 2}

      # too few left: nothing moves
      trade(ctx, @normal, 1)
      assert {in_satchel(ctx.cid, @lesser), in_bags(ctx.cid, @normal)} == {1, 2}
    end

    test "a double press trades twice only when there are fragments for two", ctx do
      put_satchel(ctx.cid, [{78_102, 23}])
      refute Vendor.unpriced_in_client?(78_103)
      trade(ctx, 78_103, 1)
      trade(ctx, 78_103, 1)
      assert {in_satchel(ctx.cid, 78_102), in_bags(ctx.cid, 78_103)} == {11, 1}
    end

    test "a trade names at least one fragment, and no more than there is a price for", ctx do
      put_satchel(ctx.cid, [{@lesser, 5}])

      for count <- [0, 3, 4_294_967_295] do
        trade(ctx, @normal, count)
        assert {in_satchel(ctx.cid, @lesser), in_bags(ctx.cid, @normal)} == {5, 0}
        assert Db.get_items(ctx.cid) |> Enum.filter(&(&1.quantity < 1)) == []
      end

      satchel = fn -> satchel_of([{@lesser, 5}]) end
      open()

      for count <- [0, -1, -5],
          do:
            assert(
              {:ignore, :no_quantity} =
                Vendor.purchase(with_items([{@lesser, 5}]), %{}, index(@normal), count, satchel)
            )

      trade(ctx, @normal, 1)
      assert {in_satchel(ctx.cid, @lesser), in_bags(ctx.cid, @normal)} == {3, 1}
    end

    test "with full bags the satchel keeps its fragments", ctx do
      model =
        Enum.reduce_while(1..500, Inventory.load(ctx.cid), fn _, model ->
          case Inventory.create(model, 83_755, 1) do
            {:ok, model} -> {:cont, model}
            {:error, _} -> {:halt, model}
          end
        end)

      {:ok, _} = Inventory.commit(model, emit: false)
      put_satchel(ctx.cid, [{@lesser, 4}])
      trade(ctx, @normal, 1)
      assert {in_satchel(ctx.cid, @lesser), in_bags(ctx.cid, @normal)} == {4, 0}
    end

    # Pure Alleviation, Pure Havoc, Divine Defiance and Divine Pulse: one rune for each Focus a bag can hold
    test "each Focus of the bags makes a set rune", ctx do
      character = %{id: ctx.cid, name: ctx.character.name, level: 50}
      Tradeskills.enter_world(ctx.cid, 50)
      craft = %{character: character, session: %{}, station_check: fn _, _, _ -> true end}

      foci = for {_bag, foci} <- ChallengeBags.set_foci(), focus <- foci, do: focus
      assert Enum.sort(foci) == [78_108, 78_109, 78_114, 78_115]

      for {focus, id} <- [{78_108, 3757}, {78_114, 3907}, {78_109, 3773}, {78_115, 3940}] do
        s = BezgelorData.Tradeskills.schematic(id)
        assert s.item2IdMaterial02 == focus

        put_satchel(ctx.cid, [
          {s.item2IdMaterial00, s.materialCost00},
          {s.item2IdMaterial01, s.materialCost01},
          {focus, 1}
        ])

        rune = s.item2IdOutput

        assert {:ok, packets} =
                 Crafting.auto_craft(craft, %{schematic_id: id, station_unit_id: 1, count: 1})

        assert Enum.any?(
                 packets,
                 &match?(%P.ServerCraftingFinish{pass: true, item_id: ^rune}, &1)
               )

        assert in_bags(ctx.cid, rune) == 1
        assert in_satchel(ctx.cid, focus) == 0
      end
    end
  end
end
