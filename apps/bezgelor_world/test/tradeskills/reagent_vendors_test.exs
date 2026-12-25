defmodule BezgelorWorld.Tradeskills.ReagentVendorsTest do
  @moduledoc """
  The basic crafting reagents (wiring, framework, composite, thread and catalysts, tiers 1 to 5)
  are on sale at the U-Craft vendbots at the client's price, on top of the stock
  `vendor_stock.json` gives them (`designed_vendor_stock.json`). Without a vendor, a gear crafter
  had only the one-time starter quest's materials, and nothing sold the reagents of tiers 3 to 5.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Vendor

  # item id => credits (the client's Item2 vendor price, copper)
  @reagents for {ids, copper} <- [
                  {[81_866, 81_867, 81_868, 81_869, 84_010], 100},
                  {[81_870, 81_871, 81_872, 81_873, 84_011], 500},
                  {[81_874, 81_875, 81_876, 81_877, 84_012], 2_500},
                  {[81_878, 81_879, 81_880, 81_881, 84_013], 12_500},
                  {[81_882, 81_883, 81_884, 81_885, 84_014], 62_500}
                ],
                id <- ids,
                into: %{},
                do: {id, copper}

  # U-Craft Lite, Express, U-Craft, Plus and Ultimate (two creatures)
  @vendbots [35_997, 36_130, 36_131, 36_132, 36_133, 67_549]

  test "every U-Craft vendbot offers the twenty-five reagents once, after its own stock" do
    for creature <- @vendbots do
      assert {:ok, shop} = Vendor.stock(creature)
      offered = Enum.map(shop.items, & &1.item_id)

      for item <- Map.keys(@reagents) do
        assert Enum.count(offered, &(&1 == item)) == 1, "vendbot #{creature}: item #{item}"
      end

      assert Enum.map(shop.items, & &1.index) == Enum.to_list(1..length(shop.items))
      assert length(shop.items) > map_size(@reagents)
    end
  end

  # The Ultimate Vendbot of the housing Crafting Kiosk has an archived page of its own ("u-craft-ultimate-vendbot-60",
  # Housing Skymap): 116 items, all but one of them on the open world one's page too.
  test "the Crafting Kiosk's vendbot sells its own archived list" do
    [housing, world] =
      for creature <- [67_549, 36_133] do
        record =
          Enum.find(BezgelorData.Store.list(:vendor_inventories), &(&1.creature_id == creature))

        assert record.provenance == "reference", "vendbot #{creature}: #{record.provenance}"

        # What the server adds of its own (`designed_vendor_stock.json`): the reagents and the five Weak cores.
        for %{item_id: item} <- record.items,
            not Map.has_key?(@reagents, item),
            item not in 84_106..84_110,
            do: item
      end

    assert length(housing) == 116
    assert List.first(housing) == 14_247
    assert housing -- world == [42_478]
  end

  test "each costs the client's vendor price in credits" do
    for {item, copper} <- @reagents do
      assert Enum.filter(Vendor.buy_price(item), fn {currency, _} -> currency != 0 end) == [
               {1, copper}
             ]
    end
  end

  test "no other vendor was given them" do
    assert {:ok, shop} = Vendor.stock(312)
    refute Enum.any?(shop.items, &Map.has_key?(@reagents, &1.item_id))
  end
end
