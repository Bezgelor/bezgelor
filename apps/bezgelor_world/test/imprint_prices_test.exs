defmodule BezgelorWorld.ImprintPricesTest do
  @moduledoc """
  Merchant Joka (70002) and Merchant Zaraak (70004) ask one imprint for each piece of raid armor (`vendor_stock.json`,
  "retail_costs"): the imprint of the piece's slot, armor weight and raid. The vendor window carries it, a purchase
  takes it for each piece bought and no currency, and neither of them sells an imprint.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerVendorItemsUpdated
  alias BezgelorWorld.{Inventory, Vendor}

  @vendors [70_002, 70_004]
  @imprints 60_399..60_434
  # More of every currency than anything costs.
  @rich Map.new(1..20, &{&1, 1_000_000_000})

  # {item level (100 Genetic Archives, 120 Datascape), armor weight (1 light, 2 medium, 3 heavy)} => the imprints of
  # the chest, legs, head, shoulder, feet and hands (ItemSlot 1 to 6).
  @imprint_of %{
    {100, 1} => [60_401, 60_402, 60_399, 60_400, 60_404, 60_403],
    {100, 2} => [60_407, 60_408, 60_405, 60_406, 60_410, 60_409],
    {100, 3} => [60_413, 60_414, 60_411, 60_412, 60_416, 60_415],
    {120, 1} => [60_419, 60_420, 60_417, 60_418, 60_422, 60_421],
    {120, 2} => [60_425, 60_426, 60_423, 60_424, 60_428, 60_427],
    {120, 3} => [60_431, 60_432, 60_429, 60_430, 60_434, 60_433]
  }

  defp imprint(item_id) do
    {:ok, item} = Store.get(:items, item_id)
    {:ok, type} = Store.get(:item_types, item.type_id)

    @imprint_of
    |> Map.fetch!({item.power_level, item.category_id})
    |> Enum.at(type.itemSlotId - 1)
  end

  # Opens the vendor for this process; its goods as the window shows them.
  defp goods(vendor) do
    assert {:ok, %ServerVendorItemsUpdated{} = shop} = Vendor.open(vendor, 1)
    shop.items
  end

  defp bags(item_id, count) do
    {:ok, model} = Inventory.create(Inventory.new(1, []), item_id, count)
    model
  end

  test "Joka sells 120 pieces and Zaraak 144, and neither sells an imprint" do
    for {vendor, count} <- [{70_002, 120}, {70_004, 144}] do
      ids = Enum.map(goods(vendor), & &1.item_id)
      assert length(ids) == count
      assert ids == Enum.uniq(ids)
      refute Enum.any?(ids, &(&1 in @imprints)), "vendor #{vendor} sells an imprint"
    end
  end

  # (A price in the client's own row would win and take the imprint off the window: `Vendor.stock/1`.)
  test "the window shows the piece's own imprint as its only price" do
    for vendor <- @vendors do
      for item <- goods(vendor) do
        wanted = %{type: 1, quantity: 1, item_or_currency_id: imprint(item.item_id)}
        assert item.extra_cost1 == wanted, "piece #{item.item_id} at vendor #{vendor}"
        refute Map.has_key?(item, :extra_cost2)
      end

      {:ok, shop} = Vendor.open(vendor, 1)
      assert {:ok, _} = ServerVendorItemsUpdated.write(shop, PacketWriter.new())
    end
  end

  test "the right imprint buys the piece, is gone, and no currency is taken" do
    for vendor <- @vendors, %{item_id: piece, index: index} <- goods(vendor) do
      own = imprint(piece)

      assert {:ok, model, [], []} = Vendor.purchase(bags(own, 1), @rich, index, 1),
             "piece #{piece} at vendor #{vendor}"

      assert {Inventory.item_count(model, piece), Inventory.item_count(model, own)} == {1, 0}
    end
  end

  test "without the piece's own imprint it is refused, whatever else the player has" do
    for vendor <- @vendors, %{item_id: piece, index: index} <- goods(vendor) do
      assert {:ignore, :missing_cost_items} =
               Vendor.purchase(Inventory.new(1, []), @rich, index, 1)

      # Every other slot, armor weight and raid.
      for other <- @imprints, other != imprint(piece) do
        assert {:ignore, :missing_cost_items} = Vendor.purchase(bags(other, 1), @rich, index, 1),
               "piece #{piece} at vendor #{vendor} for imprint #{other}"
      end
    end
  end

  test "two pieces take two imprints, and are refused for one" do
    for vendor <- @vendors, %{item_id: piece, index: index} <- goods(vendor) do
      own = imprint(piece)
      assert {:ignore, :missing_cost_items} = Vendor.purchase(bags(own, 1), @rich, index, 2)
      assert {:ok, model, [], []} = Vendor.purchase(bags(own, 2), @rich, index, 2)
      assert {Inventory.item_count(model, piece), Inventory.item_count(model, own)} == {2, 0}
    end
  end

  test "with full bags the piece takes the place of its imprint" do
    for vendor <- @vendors, %{item_id: piece, index: index} <- goods(vendor) do
      own = imprint(piece)
      # (another piece of the same list: none of them stacks)
      filler = Enum.find([69_808, 69_809], &(&1 != piece))
      model = bags(own, 1)
      free = Inventory.free_slots(model, 1)
      {:ok, model} = Inventory.create(model, filler, free)
      assert Inventory.free_slots(model, 1) == 0

      assert {:ok, model, [], []} = Vendor.purchase(model, @rich, index, 1)
      assert {Inventory.item_count(model, piece), Inventory.item_count(model, own)} == {1, 0}
      assert Inventory.item_count(model, filler) == free
    end
  end

  test "no other vendor sells an imprint or one of the pieces, or asks an item as its price" do
    pieces = for vendor <- @vendors, item <- goods(vendor), into: MapSet.new(), do: item.item_id

    for %{creature_id: id} <- Store.get_all_vendors(),
        id not in @vendors,
        {:ok, shop} <- [Vendor.stock(id)],
        item <- shop.items do
      refute item.item_id in @imprints, "vendor #{id} sells imprint #{item.item_id}"
      refute item.item_id in pieces, "vendor #{id} sells piece #{item.item_id}"
      refute Enum.any?(item[:costs] || [], &(&1.type == 1)), "vendor #{id}, item #{item.item_id}"
    end
  end
end
