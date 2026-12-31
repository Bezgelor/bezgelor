defmodule BezgelorWorld.VendorUnopenedBagsTest do
  @moduledoc """
  The Bag of Infinite Frustration (42006) and the Corrupted Primal Pattern (47806) have no contents yet, so a player who
  bought one could not open it. No vendor sells them until they have (our choice; the archived pages list both).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Crafting.LootBags
  alias BezgelorWorld.Vendor

  @bags [42_006, 47_806]
  # Tordin Vex and Merchant Mountebank; Merchants Gigax and Viktosak, Suppliers Bohdana and Prophex
  @vendors %{
    40_622 => 42_006,
    59_445 => 42_006,
    55_030 => 47_806,
    55_031 => 47_806,
    70_007 => 47_806,
    70_008 => 47_806
  }

  test "no vendor sells a bag that has no contents yet" do
    # (when one of the two gets contents, it goes back on sale: tools/vendor_inventory_generator.py, REMOVED_ITEMS)
    for bag <- @bags, do: assert(LootBags.contents(bag) == nil)

    for vendor <- Store.get_all_vendors(),
        {:ok, %{items: items}} <- [Vendor.stock(vendor.creature_id)] do
      sold = for %{item_id: id} <- items, id in @bags, do: id
      assert sold == [], "vendor #{vendor.creature_id} sells #{inspect(sold)}"
    end
  end

  test "the six vendors who had one still sell the rest" do
    for {vendor, _bag} <- @vendors do
      assert {:ok, %{items: items}} = Vendor.stock(vendor)
      assert length(items) > 10, "vendor #{vendor}"
    end
  end
end
