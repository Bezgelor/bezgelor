defmodule BezgelorWorld.DyeCratePricesTest do
  @moduledoc """
  The dye crates cost what the archived vendor pages show (`vendor_stock.json`, "retail_costs"): Renown at the Renown
  vendors, Elder Gems at the Elder Gem vendors. The client's rows of these four crates name no currency. The vendor
  window carries the price, and a purchase takes it for each crate bought.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerVendorItemsUpdated
  alias BezgelorWorld.{Inventory, Vendor}

  @renown 2
  @elder_gems 3

  # Duffel Bag of Distinguished Dyes, Case of Coordinated Colors, Trunk of Tarnished Tints, Pouch of Pristine Pigments
  @renown_prices %{37_097 => 15_000, 37_106 => 2_000, 37_107 => 500, 37_108 => 250_000}
  @gem_prices %{37_097 => 30, 37_108 => 450}

  @vendors %{
    # Agent Tetch and Sergeant Syrrus, in the capitals and in the housing zone
    40_534 => {@renown, @renown_prices},
    51_882 => {@renown, @renown_prices},
    68_423 => {@renown, @renown_prices},
    68_424 => {@renown, @renown_prices},
    # Merchant Gigax, Merchant Viktosak, Supplier Bohdana and Supplier Prophex
    55_030 => {@elder_gems, @gem_prices},
    55_031 => {@elder_gems, @gem_prices},
    70_007 => {@elder_gems, @gem_prices},
    70_008 => {@elder_gems, @gem_prices}
  }

  defp entry(shop, item), do: Enum.find(shop.items, &(&1.item_id == item))

  test "each vendor shows its own price of a crate, in its own currency" do
    for {vendor, {currency, prices}} <- @vendors do
      assert {:ok, %ServerVendorItemsUpdated{} = shop} = Vendor.open(vendor, 1)

      for {crate, price} <- prices do
        assert %{type: 2, quantity: ^price, item_or_currency_id: ^currency} =
                 entry(shop, crate).extra_cost1,
               "crate #{crate} at vendor #{vendor}"

        refute Map.has_key?(entry(shop, crate), :extra_cost2)
      end

      assert {:ok, _} = ServerVendorItemsUpdated.write(shop, PacketWriter.new())
    end
  end

  test "no other vendor sells one of the four" do
    sellers =
      for vendor <- Store.get_all_vendors(),
          {:ok, shop} <- [Vendor.stock(vendor.creature_id)],
          Enum.any?(shop.items, &is_map_key(@renown_prices, &1.item_id)),
          do: vendor.creature_id

    assert sellers |> Enum.uniq() |> Enum.sort() == @vendors |> Map.keys() |> Enum.sort()
  end

  test "every list with one of the four carries a price of its own" do
    lists =
      for vendor <- Store.get_all_vendors(),
          {:ok, shop} <- [Vendor.stock(vendor.creature_id)],
          item <- shop.items,
          is_map_key(@renown_prices, item.item_id),
          do: {vendor.creature_id, item}

    assert length(lists) >= 24

    for {vendor, item} <- lists,
        do: assert([_] = item[:costs], "#{item.item_id} at vendor #{vendor}")
  end

  test "a purchase takes the price once for each crate, and nothing in credits" do
    for {vendor, {currency, prices}} <- @vendors, {crate, price} <- prices, count <- [1, 3] do
      {:ok, shop} = Vendor.open(vendor, 1)
      index = entry(shop, crate).index
      bags = Inventory.new(1, [])
      cost = price * count

      assert {:ignore, :cannot_afford} =
               Vendor.purchase(bags, %{1 => 1_000_000_000, currency => cost - 1}, index, count)

      assert {:ok, model, [{^currency, taken}], []} =
               Vendor.purchase(bags, %{currency => cost}, index, count)

      assert taken == -cost
      assert Inventory.item_count(model, crate) == count
    end
  end

  # Madame Fay's Dyebag and the Shade's Eve Devilish Dye Pack: the client's rows of both have no amount.
  test "the two dye bags of the live events stand on no vendor's list" do
    for bag <- [81_223, 84_766], vendor <- Store.get_all_vendors() do
      lists = [Vendor.stock(vendor.creature_id), Store.get_entity_vendor(vendor.creature_id)]

      for {:ok, list} <- lists,
          do:
            refute(
              Enum.any?(list.items, &(&1.item_id == bag)),
              "#{bag} at vendor #{vendor.creature_id}"
            )
    end
  end

  # The later copies of the crates (73717 to 73722) have a price in the client's own row: it stays, with nothing extra in
  # the packet.
  test "a crate the client prices keeps the client's price" do
    for {vendor, crate, currency, price} <- [
          {40_534, 73_722, @renown, 250},
          {55_030, 73_719, @elder_gems, 30}
        ] do
      {:ok, shop} = Vendor.open(vendor, 1)
      refute Map.has_key?(entry(shop, crate), :extra_cost1)

      assert {:ok, _model, [{^currency, taken}], []} =
               Vendor.purchase(
                 Inventory.new(1, []),
                 %{currency => price},
                 entry(shop, crate).index,
                 1
               )

      assert taken == -price
    end
  end
end
