defmodule BezgelorWorld.RepairTest do
  @moduledoc "Repairing items on the inventory model (no database): single, all, refusals, free."
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.{
    ServerItemDurabilityUpdate,
    ServerItemError,
    ServerRepairCompleted
  }

  alias BezgelorWorld.{Durability, Inventory, Repair}

  # Tester's chest (value 75), his sword (value 84), the shield generator (no
  # durability), and a bag stack.
  @chest 81359
  @sword 81346
  @shield 8534
  @stackable 987

  defp stored(id, item_id, container, slot, durability) do
    %{
      id: id,
      item_id: item_id,
      container_type: container,
      slot: slot,
      quantity: 1,
      max_stack: 1,
      durability: durability,
      bound: false
    }
  end

  defp model do
    Inventory.new(1, [
      stored(2, @chest, :equipped, 0, 0),
      stored(5, @sword, :equipped, 16, 50),
      stored(4, @shield, :equipped, 15, 0),
      stored(9, @sword, :bag, 3, 100),
      stored(10, @chest, :bag, 4, 40),
      stored(11, @stackable, :bag, 5, 10)
    ])
  end

  test "what can be repaired: damaged Armor and Weapon items, equipped or in the bags" do
    assert [2, 5, 10] = Repair.repairable(model()) |> Enum.map(& &1.id)
  end

  # GitHub #2923: a broken weapon or armour piece gives no stats, so repairing a worn one must
  # refresh the wearer's properties (the handlers do when Inventory.equipment_changed?/1).
  test "repairing a broken worn item changes the equipment; a worn item that only wore down doesn't" do
    assert {:ok, repaired, _, _} = Repair.repair(model(), %{1 => 100}, 2)
    assert Inventory.equipment_changed?(repaired)

    assert {:ok, repaired, _, _} = Repair.repair(model(), %{1 => 100}, 5)
    refute Inventory.equipment_changed?(repaired)

    assert {:ok, repaired, _, _} = Repair.repair(model(), %{1 => 100}, 10)
    refute Inventory.equipment_changed?(repaired)
  end

  test "the repair-all cost is the sum of the client's per-item costs" do
    # chest at 0%: 19; sword at 50%: 11; bag chest at 40%: 0.25 * 0.6 * 75 = 11.25 -> 11
    assert Durability.repair_cost(@chest, 0) == 19
    assert Durability.repair_cost(@sword, 50) == 11
    assert Durability.repair_cost(@chest, 40) == 11
    assert Repair.repair_all_cost(model()) == 41
  end

  test "repair all restores 100% and charges once" do
    assert {:ok, repaired, [{1, -41}], [%ServerRepairCompleted{}]} =
             Repair.repair(model(), %{1 => 100}, 0)

    assert Repair.repairable(repaired) == []

    updates =
      for %ServerItemDurabilityUpdate{} = p <- repaired.packets, do: {p.item_guid, p.durability}

    assert Enum.sort(updates) == [{2, 1.0}, {5, 1.0}, {10, 1.0}]

    # the model carries the new durability to the database
    assert {:durability, _, 100} =
             Enum.find(Inventory.changes(repaired), &match?({:durability, %{id: 2}, _}, &1))
  end

  test "repair one item by its guid" do
    assert {:ok, repaired, [{1, -11}], [%ServerRepairCompleted{}]} =
             Repair.repair(model(), %{1 => 100}, 5)

    assert [2, 10] = Repair.repairable(repaired) |> Enum.map(& &1.id)
  end

  test "not enough credits: nothing changes, VendorNotEnoughCash" do
    assert {:error, %ServerItemError{error_code: :vendor_not_enough_cash}} =
             Repair.repair(model(), %{1 => 40}, 0)

    assert {:error, %ServerItemError{error_code: :vendor_not_enough_cash}} =
             Repair.repair(model(), %{1 => 18}, 2)

    assert {:ok, _, [{1, -19}], _} = Repair.repair(model(), %{1 => 19}, 2)
  end

  test "undamaged, undurable and unknown items are ignored" do
    assert {:ignore, {:nothing_to_repair, 9}} = Repair.repair(model(), %{1 => 100}, 9)
    assert {:ignore, {:nothing_to_repair, 4}} = Repair.repair(model(), %{1 => 100}, 4)
    assert {:ignore, {:nothing_to_repair, 11}} = Repair.repair(model(), %{1 => 100}, 11)
    assert {:ignore, {:no_item, 999}} = Repair.repair(model(), %{1 => 100}, 999)
  end

  test "nothing damaged: nothing to repair" do
    clean = Inventory.new(1, [stored(2, @chest, :equipped, 0, 100)])
    assert {:ignore, :nothing_to_repair} = Repair.repair(clean, %{1 => 100}, 0)
  end

  test "a free repair (the admin action) charges nothing" do
    assert {:ok, repaired, [%ServerRepairCompleted{}]} = Repair.repair_free(model())
    assert Repair.repairable(repaired) == []
    assert {:ignore, :nothing_to_repair} = Repair.repair_free(repaired)
  end

  test "durability changes are persisted as durability changes only" do
    {:ok, repaired, _, _} = Repair.repair(model(), %{1 => 100}, 5)
    assert [{:durability, %{id: 5}, 100}] = Inventory.changes(repaired)
  end
end
