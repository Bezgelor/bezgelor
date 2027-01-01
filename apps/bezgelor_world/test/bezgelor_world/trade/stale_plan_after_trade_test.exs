defmodule BezgelorWorld.Trade.StalePlanAfterTradeTest do
  @moduledoc """
  A trade runs in `BezgelorWorld.Trade.Server`, beside the two players' connections. A connection
  plans an inventory change from the inventory as it read it, and writes the plan a moment later
  (`BezgelorWorld.Inventory.commit/2`). When the trade commits in between, the plan is about a row
  that now belongs to the other player.

  Each test makes the plan, runs the trade, then commits the plan: the order of a lost race. The
  plan must be refused and nothing may change. Before, the write found the row by its id alone: a
  delete destroyed the stack the buyer had paid for, and taking the item for a mail or an auction
  deleted the buyer's row while the seller's mail or listing carried the item.
  """
  use BezgelorDb.DataCase

  import Ecto.Query

  alias BezgelorDb.{Repo, Trades}
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Inventory

  # A stackable item (max stack above 1).
  @stackable 987
  @bag 1

  setup do
    {_account, seller} = account_with_character()
    {_account, buyer} = account_with_character()
    {:ok, _} = Db.modify_currency(buyer.id, :gold, 1_000)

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

    {:ok, seller: seller, buyer: buyer, stack: stack}
  end

  # The seller's stack for the buyer's 1,000 credits.
  defp trade!(%{seller: seller, buyer: buyer, stack: stack}) do
    assert {:ok, _} =
             Trades.execute(
               %{character_id: seller.id, item_ids: [stack.id], credits: 0},
               %{character_id: buyer.id, item_ids: [], credits: 1_000}
             )

    assert %{quantity: 12} = Db.get_item(buyer.id, stack.id)
    assert Db.get_currency(seller.id, :gold) == 1_000
  end

  defp rows(character),
    do: Repo.all(from(i in InventoryItem, where: i.character_id == ^character.id, order_by: i.id))

  test "a delete planned before the trade does not destroy the buyer's stack", ctx do
    {:ok, plan} = ctx.seller.id |> Inventory.load() |> Inventory.delete({@bag, 0})
    trade!(ctx)
    bought = rows(ctx.buyer)

    assert {:error, :stale_item} = Inventory.commit(plan)

    assert rows(ctx.buyer) == bought
  end

  # What a mail attachment, an auction posting and a guild bank deposit start with: the item leaves the
  # bags and the mail or listing is made from what `take_whole/3` returned.
  test "an item taken for a mail or an auction before the trade stays the buyer's", ctx do
    {:ok, plan, taken} =
      ctx.seller.id |> Inventory.load() |> Inventory.take_whole(ctx.stack.id, :mail)

    assert taken.quantity == 12
    trade!(ctx)
    bought = rows(ctx.buyer)

    assert {:error, :stale_item} = Inventory.commit(plan)

    assert rows(ctx.buyer) == bought
  end

  # What crafting and a quest's delivery do: so many of an item leave the bags.
  test "items spent by a plan made before the trade are not taken from the buyer's stack", ctx do
    plan = ctx.seller.id |> Inventory.load() |> Inventory.remove_count(@stackable, 5)
    trade!(ctx)
    bought = rows(ctx.buyer)

    assert {:error, :stale_item} = Inventory.commit(plan)

    assert rows(ctx.buyer) == bought
  end

  # A split already checks its source stack (`:check_stack`): it was refused before this change too.
  test "a split planned before the trade is refused", ctx do
    {:ok, plan} =
      ctx.seller.id |> Inventory.load() |> Inventory.split(ctx.stack.id, {@bag, 1}, 11)

    trade!(ctx)
    bought = rows(ctx.buyer)

    assert {:error, :stale_stack} = Inventory.commit(plan)

    assert rows(ctx.buyer) == bought
    assert rows(ctx.seller) == []
  end

  test "a move planned before the trade does not move the buyer's stack", ctx do
    model = Inventory.load(ctx.seller.id)
    plan = Inventory.move(model, Inventory.get_item(model, @bag, 0), {@bag, 7})
    trade!(ctx)
    bought = rows(ctx.buyer)

    assert {:error, :stale_item} = Inventory.commit(plan)

    assert rows(ctx.buyer) == bought
  end

  test "the same plans commit when no trade came between", ctx do
    {:ok, plan} =
      ctx.seller.id |> Inventory.load() |> Inventory.split(ctx.stack.id, {@bag, 1}, 11)

    assert {:ok, _packets} = Inventory.commit(plan)
    assert [%{quantity: 1, slot: 0}, %{quantity: 11, slot: 1}] = rows(ctx.seller)

    model = Inventory.load(ctx.seller.id)
    plan = Inventory.move(model, Inventory.get_item(model, @bag, 1), {@bag, 7})
    assert {:ok, _packets} = Inventory.commit(plan)

    assert {:ok, _packets} =
             ctx.seller.id
             |> Inventory.load()
             |> Inventory.remove_count(@stackable, 5)
             |> Inventory.commit()

    assert [%{quantity: 7, slot: 7}] = rows(ctx.seller)

    {:ok, plan} = ctx.seller.id |> Inventory.load() |> Inventory.delete({@bag, 7})
    assert {:ok, _packets} = Inventory.commit(plan)
    assert rows(ctx.seller) == []
  end
end
