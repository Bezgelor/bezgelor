defmodule BezgelorWorld.WriteBehind.RefusedForLocksTest do
  @moduledoc """
  A request PostgreSQL ended for its locks (`BezgelorDb.WriteBehind.refuse_locked/1`) is refused: the player is told,
  the connection goes on, and the bags, the wallet, the satchel and the buyback list are what they were, saved and in
  memory. Made again, it works.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.WriteBehind
  alias BezgelorWorld.Crafting.Salvage
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.{Inventory, MailFixtures, MetLocks, SupplySatchel, Vendor, VendorStand}

  @moduletag :capture_log

  @merchant_gigax 55_030
  @junk 7437
  # Salvaged into materials.
  @sword 5465

  setup do
    p = MailFixtures.player("Refused", level: 10, credits: 1_000)
    id = p.character.id
    # The bags are kept in memory for as long as the character is in the world.
    WriteBehind.open_session(id)
    on_exit(fn -> WriteBehind.close_session(id) end)
    item = MailFixtures.give(p, @junk, 5, 100)
    {_shop, state} = VendorStand.open(%{session_data: %{character_id: id}}, @merchant_gigax)
    {:ok, p: p, id: id, item: item, state: state}
  end

  # What is saved, what the server has in memory, and what the vendor window offers.
  defp has(p) do
    id = p.character.id
    rows = for i <- MailFixtures.bag_items(p), do: {i.id, i.item_id, i.quantity, i.container_type, i.slot}
    model = for i <- Inventory.items(Inventory.load(id)), do: {i.id, i.item_id, i.quantity, i.location, i.index}
    {Enum.sort(rows), Enum.sort(model), MailFixtures.credits(p), SupplySatchel.load(id), Vendor.session()}
  end

  defp sell(state, item) do
    InventoryHandler.run_vendor(state, "ClientSellItemToVendor", fn model ->
      %{location: location, index: index} = Inventory.get_item_by_guid(model, item.id)
      Vendor.sell(model, %{location: location, bag_index: index}, 0)
    end)
  end

  defp buy_back(state, unique_id) do
    InventoryHandler.run_vendor(state, "ClientBuybackItemFromVendor", &Vendor.buyback(&1, &2, unique_id))
  end

  defp told({:reply_multi_world_encrypted, packets, _state}), do: Enum.map(packets, &elem(&1, 0))

  test "a sale", %{p: p, item: item, state: state} do
    before = has(p)
    MetLocks.next("inventory_items")

    assert [:server_chat] = state |> sell(item) |> told()
    assert has(p) == before

    sell(state, item)
    assert [%{item_id: @junk, quantity: 5, currencies: [{1, price}]}] = Vendor.session().buyback
    assert MailFixtures.credits(p) == 1_000 + price
    assert MailFixtures.bag_items(p) == []
  end

  test "a buyback", %{p: p, item: item, state: state} do
    sell(state, item)
    assert [%{unique_id: unique_id}] = Vendor.session().buyback
    before = has(p)
    MetLocks.next("inventory_items")

    assert [:server_chat] = state |> buy_back(unique_id) |> told()
    assert has(p) == before

    buy_back(state, unique_id)
    assert Vendor.session().buyback == []
    assert MailFixtures.credits(p) == 1_000
    assert [%{item_id: @junk, quantity: 5}] = MailFixtures.bag_items(p)
  end

  test "a move in the bags", %{p: p, item: item, state: state} do
    move = fn ->
      InventoryHandler.run(state, "ClientItemMove", fn model ->
        {:ok, Inventory.move(model, Inventory.get_item_by_guid(model, item.id), {1, 7})}
      end)
    end

    before = has(p)
    MetLocks.next("inventory_items")
    assert [:server_chat] = told(move.())
    assert has(p) == before

    move.()
    assert [%{slot: 7}] = MailFixtures.bag_items(p)
  end

  test "a salvage", %{p: p, id: id} do
    sword = MailFixtures.give(p, @sword, 1)
    before = has(p)
    salvage = fn -> Salvage.salvage(%{id: id, name: p.character.name}, sword.id) end
    MetLocks.next("inventory_items")

    assert {:error, :timeout} = salvage.()
    assert has(p) == before

    assert {:ok, _packets, [_ | _]} = salvage.()
    refute Enum.any?(MailFixtures.bag_items(p), &(&1.id == sword.id))
  end
end
