defmodule BezgelorWorld.Tradeskills.RuneBagVendorsTest do
  @moduledoc """
  The Renown vendors sell five runecrafting bags, Lesser to High, for 200 to 1,000 Renown (a retail screenshot of
  Sergeant Syrrus's window), listed under "Runecrafting"; no vendor buys one ("Runecrafting Bags can no longer be
  sold to vendors", the update of 21 October 2015). Two Glory vendors sell the Pure and the Divine one.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.ChallengeBags
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter

  alias BezgelorProtocol.Packets.World.{
    ServerGenericError,
    ServerItemError,
    ServerVendorItemsUpdated
  }

  alias BezgelorWorld.Crafting.LootBags
  alias BezgelorWorld.{Inventory, Vendor}
  alias BezgelorWorld.Trade.Rules

  @renown 2
  # Lesser, Normal, Greater, Refined and High Runecrafting Bag
  @prices %{83_755 => 200, 83_756 => 400, 83_757 => 600, 83_758 => 800, 83_759 => 1_000}
  @bags @prices |> Map.keys() |> Enum.sort()

  # The Pure and the Divine bag, for Glory (a retail screenshot of Supplier Kruko's window, who stands nowhere in our
  # world), at Supplier Krystof in Thayd and at Supplier Exina in Illium
  @glory 7
  @glory_prices %{83_761 => 300, 83_762 => 500}
  @glory_vendors [70_005, 70_006]

  # Sergeant Syrrus and Agent Tetch, in the capitals and as holograms at a residence
  @vendors [51_882, 40_534, 68_423, 68_424]
  @heading 451_464

  defp open(vendor) do
    assert {:ok, %ServerVendorItemsUpdated{} = shop} = Vendor.open(vendor, 1)
    shop
  end

  defp entry(shop, bag), do: Enum.find(shop.items, &(&1.item_id == bag))

  defp full_bags do
    model = Inventory.new(1, [])

    Enum.reduce_while(1..500, model, fn _, model ->
      case Inventory.create(model, 83_755, 1) do
        {:ok, model} -> {:cont, model}
        {:error, _} -> {:halt, model}
      end
    end)
  end

  test "each of the four lists the same five bags, each with its price in Renown" do
    for vendor <- @vendors do
      shop = open(vendor)

      assert for(%{item_id: id} <- shop.items, ChallengeBags.runecrafting?(id), do: id) == @bags,
             "vendor #{vendor}"

      for {bag, price} <- @prices do
        assert %{type: 2, quantity: ^price, item_or_currency_id: @renown} =
                 entry(shop, bag).extra_cost1,
               "bag #{bag} at vendor #{vendor}"
      end

      assert {:ok, _} = ServerVendorItemsUpdated.write(shop, PacketWriter.new())
    end
  end

  test "they stand together under the heading Runecrafting" do
    assert {:ok, "Runecrafting"} = BezgelorData.get_text(@heading)

    for vendor <- @vendors do
      shop = open(vendor)
      assert %{index: index} = Enum.find(shop.categories, &(&1.localised_text_id == @heading))
      assert for(%{category_index: ^index, item_id: id} <- shop.items, do: id) == @bags
    end
  end

  test "nobody else sells a runecrafting bag" do
    sellers =
      for vendor <- Store.get_all_vendors(),
          {:ok, shop} <- [Vendor.stock(vendor.creature_id)],
          Enum.any?(shop.items, &ChallengeBags.runecrafting?(&1.item_id)),
          do: vendor.creature_id

    assert sellers |> Enum.uniq() |> Enum.sort() == Enum.sort(@vendors ++ @glory_vendors)
  end

  test "each of these vendors stands in the capitals" do
    for vendor <- [51_882, 40_534 | @glory_vendors],
        do: assert(Store.get_spawns_for_creature(vendor) != [], "vendor #{vendor}")
  end

  test "the two Glory vendors sell the Pure and the Divine bag for 300 and 500 Glory" do
    for vendor <- @glory_vendors do
      shop = open(vendor)
      assert %{index: group} = Enum.find(shop.categories, &(&1.localised_text_id == @heading))
      assert for(%{category_index: ^group, item_id: id} <- shop.items, do: id) == [83_761, 83_762]

      for {bag, price} <- @glory_prices do
        assert %{
                 index: index,
                 extra_cost1: %{type: 2, quantity: ^price, item_or_currency_id: @glory}
               } =
                 entry(shop, bag)

        empty = Inventory.new(1, [])

        assert {:ignore, :cannot_afford} =
                 Vendor.purchase(empty, %{1 => 1_000_000_000, @glory => price - 1}, index, 1)

        assert {:ok, model, [{@glory, taken}], []} =
                 Vendor.purchase(empty, %{@glory => price}, index, 1)

        assert taken == -price
        assert Inventory.item_count(model, bag) == 1
      end
    end
  end

  test "a Glory bag's fragments, signs and Focus sell for a few silver at most" do
    for {bag, price} <- @glory_prices do
      {:runecrafting, fragment, fragments, signs, pool} = ChallengeBags.rule(bag)
      worth = fn id -> id |> Vendor.sell_price() |> hd() |> elem(1) end
      focus = ChallengeBags.set_foci()[fragment] |> Enum.map(worth) |> Enum.max()

      best =
        fragments.last * worth.(fragment) + signs.last * (pool |> Enum.map(worth) |> Enum.max()) +
          focus

      assert best <= 2 * price, "bag #{bag} holds up to #{best} copper"
    end
  end

  test "a purchase takes the Renown once, and nothing else" do
    for vendor <- @vendors, {bag, price} <- @prices do
      index = entry(open(vendor), bag).index
      empty = Inventory.new(1, [])

      assert {:ignore, :cannot_afford} =
               Vendor.purchase(empty, %{1 => 1_000_000_000, @renown => price - 1}, index, 1)

      assert {:ok, model, [{@renown, taken}], []} =
               Vendor.purchase(empty, %{@renown => price}, index, 1)

      assert taken == -price
      assert Inventory.item_count(model, bag) == 1
    end
  end

  test "with full bags nothing is bought and nothing is taken" do
    index = entry(open(51_882), 83_759).index

    assert {:error, %ServerItemError{error_code: :item_inventory_full}} =
             Vendor.purchase(full_bags(), %{@renown => 1_000}, index, 1)
  end

  test "a bag is bound from the moment it is picked up" do
    for bag <- @bags, do: assert(Rules.soulbound?(bag), "bag #{bag}")
  end

  test "a bag from the vendor opens into its own rune fragments and signs" do
    for {bag, fragment} <- Enum.zip(@bags, 78_096..78_100) do
      assert {:runecrafting, ^fragment, _, _, _} = LootBags.contents(bag).challenge
    end
  end

  test "no vendor buys a runecrafting bag, in whatever number it is offered, and it stays in the bags" do
    refused = ServerGenericError.vendor_i_wont_buy_that()
    assert refused == 0x17

    # (0 is the client's "the whole stack")
    for bag <- @bags ++ [83_760, 83_761, 83_762, 85_146], count <- [0, 1, 2] do
      open(51_882)
      {:ok, model} = Inventory.create(Inventory.new(1, []), bag, 1)
      [%{location: location, index: index}] = Inventory.items(model)

      assert {:error, %ServerGenericError{error: ^refused}} =
               Vendor.sell(model, %{location: location, bag_index: index}, count)

      assert Vendor.session().buyback == []
    end
  end

  test "Sell Junk leaves the bags where they are" do
    open(51_882)

    model =
      Enum.reduce(@bags, Inventory.new(1, []), fn bag, model ->
        {:ok, model} = Inventory.create(model, bag, 1)
        model
      end)

    refute Enum.any?(@bags, &Vendor.junk?/1)
    assert {:ok, ^model} = Vendor.sell_junk(model)
  end

  # Fragments and signs can be sold. What the best opening of a bag holds is worth a few copper, so no bag is a way to
  # make money of Renown: under a tenth of a copper for each Renown, where other goods of the same vendors bring more.
  test "what a bag holds sells for next to nothing" do
    for {bag, price} <- @prices do
      {:runecrafting, fragment, fragments, signs, pool} = ChallengeBags.rule(bag)
      worth = fn id -> id |> Vendor.sell_price() |> hd() |> elem(1) end

      best =
        fragments.last * worth.(fragment) + signs.last * (pool |> Enum.map(worth) |> Enum.max())

      assert best * 10 <= price, "bag #{bag} holds up to #{best} copper"
    end
  end
end
