defmodule BezgelorWorld.PagePricedGoodsTest do
  @moduledoc """
  The four pets and fourteen mount flairs the client gives no buy price are sold at the price the archived
  vendor pages show (`designed_vendor_stock.json`, "prices"): the vendor's packet carries it, and a purchase
  takes it.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorDb.Inventory
  alias BezgelorWorld.Handler.VendorPurchaseHandler
  alias BezgelorWorld.Vendor
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @prices %{
    40_405 => 30_239,
    40_409 => 30_239,
    40_410 => 30_239,
    40_411 => 30_239,
    40_424 => 30_239,
    40_425 => 30_239,
    40_426 => 30_239,
    40_430 => 30_239,
    40_431 => 30_239,
    40_432 => 30_239,
    40_433 => 30_239,
    40_434 => 30_239,
    40_435 => 30_239,
    40_446 => 43_826,
    53_776 => 750_000,
    53_832 => 100_000,
    53_856 => 100_000,
    53_873 => 250_000
  }

  # Pet-Tamer Valanna, the Path Hoard-O-Trons (Thayd, Illium), Merchant Weeboo and Importer Ardax
  @vendors [71_164, 65_986, 66_022, 59_455, 69_349]
  @valanna 71_164
  @vind 53_776

  # The prices hold for every vendor's list, also of one that is closed for now.
  setup do
    Application.put_env(:bezgelor_world, :closed_vendors, [])
    on_exit(fn -> Application.delete_env(:bezgelor_world, :closed_vendors) end)
  end

  test "each costs the page's price in credits, and sells back for less" do
    for {item, price} <- @prices do
      assert Vendor.buy_price(item) == [{1, price}, {0, 0}], "item #{item}"

      assert Enum.all?(Vendor.sell_price(item), fn {_, amount} -> amount < price end),
             "item #{item}"
    end
  end

  test "each price is one an archived page shows" do
    shown =
      for vendor <- Store.get_all_vendors(),
          {:ok, inventory} <- [Store.get_vendor_inventory_for_creature(vendor.creature_id)],
          %{item_id: item, retail_price_copper: price} <- inventory.items,
          into: MapSet.new(),
          do: {item, price}

    for good <- @prices, do: assert(good in shown, "no page shows #{inspect(good)}")
  end

  test "the vendor's packet carries the price of every one it sells" do
    sold =
      for creature <- @vendors,
          {:ok, shop} = Vendor.open(creature, 1),
          %{item_id: item} = entry <- shop.items,
          price = @prices[item],
          uniq: true do
        assert %{type: 2, quantity: ^price, item_or_currency_id: 1} = Map.get(entry, :extra_cost1)
        item
      end

    assert Enum.sort(sold) == @prices |> Map.keys() |> Enum.sort()
  end

  test "a purchase takes the page's price, and one copper less is refused" do
    {_account, character} = account_with_character()
    world = 970_000 + System.unique_integer([:positive])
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

    :ok = Instance.enter({world, 1}, player, Map.put(character, :appearance, nil), self())
    {:ok, unit} = Instance.spawn_creature({world, 1}, 1, {0.0, 0.0, 0.0})
    :ok = Instance.update_creature({world, 1}, unit, &put_in(&1.entity.creature_id, @valanna))
    {:ok, shop} = Vendor.open(@valanna, unit)

    session = %{character_id: character.id, world_id: world, instance_id: 1, entity_guid: guid}
    state = BezgelorWorld.VendorStand.beside(%{session_data: session}, unit)
    payload = <<Enum.find(shop.items, &(&1.item_id == @vind)).index::little-32, 1::little-32>>

    price = @prices[@vind]

    {:ok, _} =
      Inventory.modify_currency(
        character.id,
        :gold,
        price - 1 - Inventory.get_currency(character.id, :gold)
      )

    assert {:ok, ^state} = VendorPurchaseHandler.handle(payload, state)
    assert Inventory.get_currency(character.id, :gold) == price - 1

    {:ok, _} = Inventory.modify_currency(character.id, :gold, 1)

    assert {:reply_multi_world_encrypted, _, ^state} =
             VendorPurchaseHandler.handle(payload, state)

    assert Inventory.get_currency(character.id, :gold) == 0
    assert Enum.any?(Inventory.get_items(character.id), &(&1.item_id == @vind))
  end
end
