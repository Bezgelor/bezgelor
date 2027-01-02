defmodule BezgelorWorld.ItemUseUpTest do
  @moduledoc """
  What a use takes from an item without charges and without a stack (`Inventory.use_item/2`): a recipe goes with its one
  use; a toy, a quest device and the recipe that is a crafting material too stay.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.Packets.World.ServerItemDelete
  alias BezgelorWorld.Inventory

  # Item2 rows with maxCharges 0 and maxStackCount 1 whose spell teaches a schematic.
  @recipes [18_824, 18_846, 18_877, 28_280] ++
             Enum.to_list(28_311..28_313) ++ Enum.to_list(28_575..28_582) ++ [48_161, 49_742, 49_743, 49_744, 73_546]
  # Formula: 'Adventus' Prototype FT-3P: also a material (TradeskillSchematic2 3297).
  @material 49_348
  # Syringe of the Shades, Inoculation of the Angel: toys, used again and again.
  @toys [49_377, 49_425]

  # {what is left in the bag, the packets}
  defp use_one(item_id) do
    row = %InventoryItem{
      id: 1,
      character_id: 1,
      item_id: item_id,
      container_type: :bag,
      bag_index: 0,
      slot: 0,
      quantity: 1,
      max_stack: 1
    }

    model = Inventory.new(1, [row])
    {:ok, model} = Inventory.use_item(model, Inventory.get_item(model, 1, 0))
    {Inventory.get_item(model, 1, 0), model.packets}
  end

  test "a recipe without a charge of its own goes with its use, and the client is told" do
    for id <- @recipes do
      assert {nil, [%ServerItemDelete{}]} = use_one(id), "item #{id}"
    end
  end

  test "a toy and a recipe that is a material too stay" do
    for id <- [@material | @toys] do
      assert {%{item_id: ^id}, []} = use_one(id), "item #{id}"
    end
  end

  # The rule reads the client's rows; these are all it meets.
  test "the recipes without charges and without a stack are the ones above" do
    found =
      for item <- Store.list(:items),
          Map.get(item, :max_charges, 0) in [0, 0xFFFFFFFF],
          Map.get(item, :max_stack_count, 1) <= 1,
          Inventory.recipe?(item.id),
          do: item.id

    assert Enum.sort(found) == Enum.sort(@recipes)
  end
end
