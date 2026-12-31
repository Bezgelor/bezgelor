defmodule BezgelorWorld.WriteBehind.LostLootAnswerTest do
  @moduledoc """
  Loot is written as an addition to what is stored. When the connection is cut at the commit, so that the loot is stored
  and the server sees a failure, the next try finds the write made (`BezgelorDb.WriteBehind.Receipts`) and adds nothing.
  With real commits, through the relay of `BezgelorWorld.RealCommits.lost_answers/0`.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.{Repo, Tradeskills, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.{Inventory, RealCommits, SupplySatchel}

  @moduletag :database
  @moduletag :capture_log

  # Iron Chunk: Item2 81821, TradeskillMaterial 165.
  @iron 81_821
  @iron_material 165

  setup do
    :ok = RealCommits.setup()
    RealCommits.lost_answers()
    {:ok, id: RealCommits.player().id}
  end

  defp stacks(id) do
    Repo.all(
      from(i in InventoryItem,
        where: i.character_id == ^id and i.item_id == @iron,
        order_by: i.slot,
        select: i.quantity
      )
    )
  end

  test "loot for a stack in the bags is added once", %{id: id} do
    {:ok, model} = Inventory.create(Inventory.load(id), @iron, 50, :loot)
    {:ok, _} = Inventory.commit(model, emit: false)

    RealCommits.lose_answer("inventory_items")
    {:ok, _} = Inventory.add_loot(id, @iron, 3, :loot)
    :ok = WriteBehind.flush(id)
    assert RealCommits.answer_lost?()
    assert stacks(id) == [53]

    # The next loot is added to that.
    {:ok, _} = Inventory.add_loot(id, @iron, 4, :loot)
    :ok = WriteBehind.flush(id)
    assert stacks(id) == [57]
  end

  test "loot for the supply satchel is added once", %{id: id} do
    Tradeskills.put_satchel(id, %{@iron_material => 10})

    loot = fn count ->
      before = SupplySatchel.load(id)
      {now, ^count, 0} = SupplySatchel.add(before, @iron, count)
      SupplySatchel.save(id, before, now, write_behind: true)
      :ok = WriteBehind.flush(id)
    end

    RealCommits.lose_answer("character_supply_satchel")
    loot.(3)
    assert RealCommits.answer_lost?()
    assert Tradeskills.satchel(id) == %{@iron_material => 13}

    loot.(4)
    assert Tradeskills.satchel(id) == %{@iron_material => 17}
  end
end
