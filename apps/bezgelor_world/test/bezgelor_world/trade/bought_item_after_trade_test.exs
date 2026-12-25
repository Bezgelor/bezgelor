defmodule BezgelorWorld.Trade.BoughtItemAfterTradeTest do
  @moduledoc """
  The other side of `BezgelorWorld.Trade.StalePlanAfterTradeTest`: an item write names the row by its id and by the
  character the plan read it for, and a trade changes that character. What the buyer does with the item right after
  the trade must go through, also when the buyer's inventory was cached before it (`BezgelorDb.Inventory.seed_session/1`).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.{Repo, Trades, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Inventory

  # A stackable item (max stack above 1).
  @stackable 987
  @bag 1

  setup do
    {_account, seller} = account_with_character()
    {_account, buyer} = account_with_character()

    owner = self()

    for c <- [seller, buyer] do
      Db.seed_session(c.id)
      on_exit(fn -> WriteBehind.close_session(c.id, owner) end)
    end

    {:ok, stack} =
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: seller.id,
        item_id: @stackable,
        container_type: :bag,
        bag_index: 0,
        slot: 0,
        quantity: 12,
        max_stack: 20
      })
      |> Repo.insert()

    Db.items_changed([seller.id])

    # Both inventories are in memory before the trade.
    assert %{} = Inventory.get_item(Inventory.load(seller.id), @bag, 0)
    refute Inventory.get_item(Inventory.load(buyer.id), @bag, 0)

    assert {:ok, _} =
             Trades.execute(
               %{character_id: seller.id, item_ids: [stack.id], credits: 0},
               %{character_id: buyer.id, item_ids: [], credits: 0}
             )

    {:ok, buyer: buyer, stack: stack}
  end

  defp row(stack), do: Repo.get(InventoryItem, stack.id)

  for write_behind <- [false, true] do
    @opts [write_behind: write_behind]

    test "the buyer moves, spends from and deletes it (#{inspect(@opts)})", %{
      buyer: buyer,
      stack: stack
    } do
      assert WriteBehind.enabled?()
      model = Inventory.load(buyer.id)
      item = Inventory.get_item(model, @bag, 0)
      assert {:ok, _} = model |> Inventory.move(item, {@bag, 7}) |> Inventory.commit(@opts)
      WriteBehind.flush(buyer.id)
      assert %{slot: 7, quantity: 12} = row(stack)
      assert row(stack).character_id == buyer.id

      assert {:ok, _} =
               buyer.id
               |> Inventory.load()
               |> Inventory.remove_count(@stackable, 5)
               |> Inventory.commit(@opts)

      WriteBehind.flush(buyer.id)
      assert %{quantity: 7} = row(stack)

      {:ok, plan} = buyer.id |> Inventory.load() |> Inventory.delete({@bag, 7})
      assert {:ok, _} = Inventory.commit(plan, @opts)
      WriteBehind.flush(buyer.id)
      refute row(stack)
    end
  end
end
