defmodule BezgelorDb.InventoryTest do
  use BezgelorDb.DataCase

  alias BezgelorDb.{Inventory, Repo}

  setup do
    {account, character} = account_with_character()

    # Initialize bags
    {:ok, _} = Inventory.init_bags(character.id)

    {:ok, account: account, character: character}
  end

  describe "bags" do
    test "init_bags creates backpack", %{character: character} do
      bags = Inventory.get_bags(character.id)
      assert length(bags) == 1
      assert hd(bags).bag_index == 0
      assert hd(bags).size == 16
    end

    test "equip_bag adds bag to slot", %{character: character} do
      {:ok, bag} = Inventory.equip_bag(character.id, 1, 12345, 20)

      assert bag.bag_index == 1
      assert bag.item_id == 12345
      assert bag.size == 20
    end

    test "total_capacity sums all bag sizes", %{character: character} do
      Inventory.equip_bag(character.id, 1, 100, 12)
      Inventory.equip_bag(character.id, 2, 101, 16)

      # Backpack (16) + bag1 (12) + bag2 (16) = 44
      assert Inventory.total_capacity(character.id) == 44
    end
  end

  describe "add_item" do
    test "adds non-stackable item to first empty slot", %{character: character} do
      {:ok, [item]} = Inventory.add_item(character.id, 1001, 1)

      assert item.item_id == 1001
      assert item.quantity == 1
      assert item.bag_index == 0
      assert item.slot == 0
    end

    test "adds multiple non-stackable items to different slots", %{character: character} do
      {:ok, _} = Inventory.add_item(character.id, 1001, 1)
      {:ok, [item2]} = Inventory.add_item(character.id, 1002, 1)

      assert item2.slot == 1
    end

    test "auto-stacks stackable items", %{character: character} do
      # Add 50 of a stackable item (max stack 100)
      {:ok, _} = Inventory.add_item(character.id, 2001, 50, %{max_stack: 100})

      # Add 30 more - should stack with existing
      {:ok, items} = Inventory.add_item(character.id, 2001, 30, %{max_stack: 100})

      # No new items created (all went to existing stack)
      assert items == []

      # Total should be 80
      assert Inventory.count_item(character.id, 2001) == 80
    end

    test "creates new stacks when max exceeded", %{character: character} do
      # Add 150 of item with max stack 100
      {:ok, items} = Inventory.add_item(character.id, 2001, 150, %{max_stack: 100})

      # Should create 2 stacks
      assert length(items) == 2

      # First should be full (100), second partial (50)
      all_items = Inventory.get_items(character.id)
      quantities = Enum.map(all_items, & &1.quantity) |> Enum.sort(:desc)
      assert quantities == [100, 50]
    end

    test "returns error when inventory full", %{character: character} do
      # Fill all 16 slots of backpack
      for i <- 0..15 do
        {:ok, _} = Inventory.add_item(character.id, 1000 + i, 1)
      end

      # Try to add one more
      assert {:error, :inventory_full} = Inventory.add_item(character.id, 9999, 1)
    end
  end

  describe "remove_item" do
    test "removes quantity from single stack", %{character: character} do
      Inventory.add_item(character.id, 2001, 50, %{max_stack: 100})

      {:ok, removed} = Inventory.remove_item(character.id, 2001, 20)

      assert removed == 20
      assert Inventory.count_item(character.id, 2001) == 30
    end

    test "removes item when quantity matches", %{character: character} do
      Inventory.add_item(character.id, 1001, 1)

      {:ok, removed} = Inventory.remove_item(character.id, 1001, 1)

      assert removed == 1
      assert Inventory.count_item(character.id, 1001) == 0
    end

    test "returns error for insufficient quantity", %{character: character} do
      Inventory.add_item(character.id, 2001, 10, %{max_stack: 100})

      assert {:error, :insufficient_quantity} = Inventory.remove_item(character.id, 2001, 50)
    end
  end

  describe "move_item" do
    test "moves item to empty slot", %{character: character} do
      {:ok, [item]} = Inventory.add_item(character.id, 1001, 1)

      {:ok, moved} = Inventory.move_item(item, :bag, 0, 5)

      assert moved.slot == 5
    end

    test "returns error when destination occupied", %{character: character} do
      {:ok, [item1]} = Inventory.add_item(character.id, 1001, 1)
      {:ok, _} = Inventory.add_item(character.id, 1002, 1)

      # item2 is at slot 1, try to move item1 there
      assert {:error, :slot_occupied} = Inventory.move_item(item1, :bag, 0, 1)
    end
  end

  describe "swap_items" do
    test "swaps two items", %{character: character} do
      {:ok, [item1]} = Inventory.add_item(character.id, 1001, 1)
      {:ok, [item2]} = Inventory.add_item(character.id, 1002, 1)

      # Item1 at slot 0, Item2 at slot 1
      assert item1.slot == 0
      assert item2.slot == 1

      {:ok, {swapped1, swapped2}} = Inventory.swap_items(item1, item2)

      # Now swapped
      assert swapped1.slot == 1
      assert swapped2.slot == 0
    end
  end

  describe "stack_items" do
    test "combines partial stacks", %{character: character} do
      # Create two partial stacks manually
      {:ok, [item1]} = Inventory.add_item(character.id, 2001, 30, %{max_stack: 100})
      # Add to slot 1 specifically by filling slot 0 first
      {:ok, [item2]} =
        BezgelorDb.Repo.transaction(fn ->
          attrs = %{
            character_id: character.id,
            item_id: 2001,
            container_type: :bag,
            bag_index: 0,
            slot: 1,
            quantity: 40,
            max_stack: 100
          }

          %BezgelorDb.Schema.InventoryItem{}
          |> BezgelorDb.Schema.InventoryItem.changeset(attrs)
          |> BezgelorDb.Repo.insert!()
        end)
        |> case do
          {:ok, item} -> {:ok, [item]}
        end

      {:ok, {source, target}} = Inventory.stack_items(item1, item2)

      # Source should be nil (fully merged)
      assert source == nil
      # Target should have combined quantity
      assert target.quantity == 70
    end

    test "returns error for different items", %{character: character} do
      {:ok, [item1]} = Inventory.add_item(character.id, 1001, 1)
      {:ok, [item2]} = Inventory.add_item(character.id, 1002, 1)

      assert {:error, :cannot_stack} = Inventory.stack_items(item1, item2)
    end
  end

  describe "utility functions" do
    test "count_item returns total quantity", %{character: character} do
      Inventory.add_item(character.id, 2001, 100, %{max_stack: 100})
      Inventory.add_item(character.id, 2001, 50, %{max_stack: 100})

      assert Inventory.count_item(character.id, 2001) == 150
    end

    test "has_item? checks quantity", %{character: character} do
      Inventory.add_item(character.id, 2001, 50, %{max_stack: 100})

      assert Inventory.has_item?(character.id, 2001, 30)
      assert Inventory.has_item?(character.id, 2001, 50)
      refute Inventory.has_item?(character.id, 2001, 51)
    end

    test "find_empty_slot finds first available", %{character: character} do
      # First empty should be slot 0
      assert {0, 0} = Inventory.find_empty_slot(character.id)

      # Fill slot 0
      Inventory.add_item(character.id, 1001, 1)

      # Now should be slot 1
      assert {0, 1} = Inventory.find_empty_slot(character.id)
    end
  end

  describe "NexusForever flat inventory" do
    defp insert!(character, attrs) do
      {:ok, item} =
        %BezgelorDb.Schema.InventoryItem{}
        |> BezgelorDb.Schema.InventoryItem.changeset(
          Map.merge(%{character_id: character.id, bag_index: 0, quantity: 1}, attrs)
        )
        |> Repo.insert()

      item
    end

    test "capacity is 16 plus equipped bags (EquippedItem 17-20)", %{character: character} do
      assert Inventory.capacity(character.id) == 16
      insert!(character, %{item_id: 500, container_type: :equipped, slot: 17, max_stack: 8})
      insert!(character, %{item_id: 501, container_type: :equipped, slot: 20, max_stack: 10})
      # Not a bag slot
      insert!(character, %{item_id: 502, container_type: :equipped, slot: 16, max_stack: 1})
      assert Inventory.capacity(character.id) == 34
      assert Inventory.capacity(character.id, :bank) == 32
    end

    test "find_empty_slot uses flat indexes past 16 when bags are equipped", %{character: character} do
      for i <- 0..15, do: insert!(character, %{item_id: 1000 + i, container_type: :bag, slot: i})
      assert Inventory.find_empty_slot(character.id) == nil

      insert!(character, %{item_id: 500, container_type: :equipped, slot: 17, max_stack: 4})
      assert Inventory.find_empty_slot(character.id) == {0, 16}
    end

    test "apply_changes swaps, restacks, deletes and inserts atomically", %{character: character} do
      a = insert!(character, %{item_id: 1, container_type: :bag, slot: 0})
      b = insert!(character, %{item_id: 2, container_type: :equipped, slot: 16})
      c = insert!(character, %{item_id: 3, container_type: :bag, slot: 1, quantity: 5, max_stack: 20})
      d = insert!(character, %{item_id: 4, container_type: :bag, slot: 2})

      assert {:ok, [new]} =
               Inventory.apply_changes([
                 {:place, a, :equipped, 16},
                 {:place, b, :bag, 0},
                 {:quantity, c, 3},
                 {:delete, d},
                 {:insert, %{character_id: character.id, item_id: 3, container_type: :bag,
                    bag_index: 0, slot: 2, quantity: 2, max_stack: 20}}
               ])

      assert %{container_type: :equipped, slot: 16} = Inventory.get_item(character.id, a.id)
      assert %{container_type: :bag, slot: 0} = Inventory.get_item(character.id, b.id)
      assert %{quantity: 3} = Inventory.get_item(character.id, c.id)
      assert Inventory.get_item(character.id, d.id) == nil
      assert %{slot: 2, quantity: 2} = new
    end

    test "checks all stacks before deleting any of them", %{character: character} do
      a = insert!(character, %{item_id: 3, slot: 0})
      b = insert!(character, %{item_id: 4, slot: 1})
      changes = [{:check_stack, b}, {:check_stack, a}, {:delete, b}, {:delete, a}]

      for stale <- [%{a | quantity: 2}, %{b | character_id: b.character_id + 1}] do
        assert {:error, :stale_stack} = Inventory.apply_changes([{:check_stack, stale} | changes])
        assert length(Inventory.get_items(character.id)) == 2
      end

      assert {:ok, []} = Inventory.apply_changes([{:check_stack, a} | changes])
      assert Inventory.get_items(character.id) == []
    end

    test "does not create a destination for a split of a stale source", %{character: character} do
      source = insert!(character, %{item_id: 3, slot: 0, quantity: 2, max_stack: 20})
      assert {:ok, []} = Inventory.apply_changes([{:quantity, source, 1}])

      assert {:error, :stale_stack} =
               Inventory.apply_changes([
                 {:check_stack, source},
                 {:quantity, source, 1},
                 {:insert, %{character_id: character.id, item_id: 3, slot: 1, quantity: 1}}
               ])

      id = source.id
      assert [%{id: ^id, quantity: 1}] = Inventory.get_items(character.id)
    end

    # A plan is made from a character's inventory as it was read. A row that has another owner by the time
    # the plan is written (a trade committed in between) is not that character's to change.
    test "a change planned for an item that now belongs to another character is refused and changes nothing",
         %{character: character} do
      {_account, other} = account_with_character()

      plans = [
        fn item -> [{:place, item, :bank, 3}] end,
        fn item -> [{:quantity, item, 1}] end,
        fn item -> [{:max_stack, item, 30}] end,
        fn item -> [{:durability, item, 40}] end,
        fn item -> [{:attrs, item, %{charges: 3}}] end,
        fn item -> [{:delete, item}] end,
        # a split: the rest of the stack must not appear either
        fn item ->
          [
            {:quantity, item, 1},
            {:insert,
             %{character_id: character.id, item_id: 3, slot: 1, quantity: 4, max_stack: 20}}
          ]
        end
      ]

      for plan <- plans do
        item = insert!(character, %{item_id: 3, slot: 0, quantity: 5, max_stack: 20})

        traded = item |> Ecto.Changeset.change(character_id: other.id) |> Repo.update!()

        assert {:error, :stale_item} = Inventory.apply_changes(plan.(item))
        assert Repo.get!(BezgelorDb.Schema.InventoryItem, item.id) == traded
        assert Inventory.get_items(character.id) == []

        Repo.delete!(traded)
      end
    end

    test "a change planned for an item that is gone is refused", %{character: character} do
      item = insert!(character, %{item_id: 3, slot: 0, quantity: 5, max_stack: 20})
      Repo.delete!(item)

      for change <- [
            {:place, item, :bank, 3},
            {:quantity, item, 1},
            {:durability, item, 40},
            {:delete, item}
          ] do
        assert {:error, :stale_item} = Inventory.apply_changes([change])
      end
    end

    # Loot does not wait for a craft, so both may plan from the same count. Each writes its own change.
    test "two plans made from the same count both change the stack", %{character: character} do
      item = insert!(character, %{item_id: 3, slot: 0, quantity: 50, max_stack: 250})

      for order <- [[10, 53], [53, 10]] do
        for n <- order, do: assert({:ok, []} = Inventory.apply_changes([{:quantity, item, n}]))
        assert %{quantity: 13} = Inventory.get_item(character.id, item.id)
        item |> Repo.reload!() |> Ecto.Changeset.change(quantity: 50) |> Repo.update!()
      end
    end

    test "deleting a stack leaves what came to it since the plan", %{character: character} do
      item = insert!(character, %{item_id: 3, slot: 0, quantity: 50, max_stack: 250})
      assert {:ok, []} = Inventory.apply_changes([{:quantity, item, 53}])

      assert {:ok, []} = Inventory.apply_changes([{:delete, item}])
      assert %{quantity: 3, slot: 0} = Inventory.get_item(character.id, item.id)
    end

    test "a plan that takes the last units of a stack removes it", %{character: character} do
      item = insert!(character, %{item_id: 3, slot: 0, quantity: 50, max_stack: 250})
      assert {:ok, []} = Inventory.apply_changes([{:quantity, item, 10}])
      assert {:ok, []} = Inventory.apply_changes([{:quantity, item, 40}])
      assert Inventory.get_items(character.id) == []
    end

    test "a plan that takes more than the stack still holds is refused and changes nothing",
         %{character: character} do
      item = insert!(character, %{item_id: 3, slot: 0, quantity: 50, max_stack: 250})
      other = insert!(character, %{item_id: 4, slot: 1})
      assert {:ok, []} = Inventory.apply_changes([{:quantity, item, 10}])

      # all of it for a mail; 20 of it for a craft
      for change <- [{:delete, item}, {:quantity, item, 30}] do
        assert {:error, :stale_stack} = Inventory.apply_changes([{:delete, other}, change])
        assert [%{quantity: 10}, %{quantity: 1}] = Inventory.get_items(character.id)
      end
    end

    test "write_changes names the stacks that ended at another count than planned",
         %{character: character} do
      %{id: id} = item = insert!(character, %{item_id: 3, slot: 0, quantity: 50, max_stack: 250})

      %{id: other} =
        second = insert!(character, %{item_id: 4, slot: 1, quantity: 9, max_stack: 250})

      assert {:ok, [], []} = Inventory.write_changes([{:quantity, item, 53}])

      assert {:ok, [], [{^id, 10}]} =
               Inventory.write_changes([{:quantity, item, 10}, {:quantity, second, 5}])

      assert {:ok, [], [{^id, 0}, {^other, 9}]} =
               Inventory.write_changes([
                 {:delete, %{item | quantity: 12}},
                 {:quantity, %{second | quantity: 8}, 9}
               ])

      assert [%{quantity: 1}, %{quantity: 6}] = Inventory.get_items(character.id)
    end

    # Loot does not wait for a craft, so the stack it was planned for may be used up by then.
    test "what was planned for a stack that is gone is a new stack in the first free place",
         %{character: character} do
      %{id: id} = item = insert!(character, %{item_id: 3, slot: 1, quantity: 50, max_stack: 250})
      insert!(character, %{item_id: 4, slot: 0})
      assert {:ok, []} = Inventory.apply_changes([{:delete, item}])

      # The place the same plan puts something in stays that item's.
      new = %{character_id: character.id, item_id: 5, slot: 1, quantity: 1}

      assert {:ok, [%{item_id: 5, slot: 1}, %{id: stack, slot: 2}], [{^id, 53}, {stack, 0}]} =
               Inventory.write_changes([{:quantity, item, 53}, {:insert, new}])

      assert %{item_id: 3, quantity: 3, max_stack: 250, container_type: :bag} =
               Inventory.get_item(character.id, stack)
    end

    test "two gains planned from the same count fill the stack, and the rest is a new one",
         %{character: character} do
      %{id: id} = item = insert!(character, %{item_id: 3, slot: 0, quantity: 240, max_stack: 250})
      assert {:ok, [], []} = Inventory.write_changes([{:quantity, item, 247}])

      assert {:ok, [%{id: rest, slot: 1}], [{^id, 248}, {rest, 0}]} =
               Inventory.write_changes([{:quantity, item, 248}])

      assert [%{id: ^id, quantity: 250}, %{id: ^rest, quantity: 5, max_stack: 250}] =
               Inventory.get_items(character.id)

      # A full stack takes nothing more.
      assert {:ok, [%{id: other, slot: 2, quantity: 1}], [{^id, 241}, {other, 0}]} =
               Inventory.write_changes([{:quantity, item, 241}])
    end

    test "a new item whose place was taken goes to the first free place", %{character: character} do
      insert!(character, %{item_id: 4, slot: 0})
      [id] = Inventory.reserve_item_ids(1)
      new = %{id: id, character_id: character.id, item_id: 3, slot: 0, quantity: 2, max_stack: 20}

      assert {:ok, [%{id: ^id, slot: 1}], [{^id, :moved}]} = Inventory.write_changes([{:insert, new}])
      assert [%{item_id: 4, slot: 0}, %{id: ^id, slot: 1, quantity: 2}] = Inventory.get_items(character.id)
    end

    test "with no place free nothing is written, or the caller brings it another way",
         %{character: character} do
      %{id: id} = item = insert!(character, %{item_id: 3, slot: 0, quantity: 50, max_stack: 250})
      assert {:ok, []} = Inventory.apply_changes([{:delete, item}])
      [other | _] = for slot <- 0..15, do: insert!(character, %{item_id: 4, slot: slot, max_stack: 9})
      changes = [{:quantity, other, 2}, {:quantity, item, 53}]

      assert {:error, :item_inventory_full} = Inventory.write_changes(changes)
      assert Repo.reload!(other).quantity == 1

      test = self()
      no_room = fn attrs -> send(test, {:no_room, attrs}) end
      assert {:ok, [], [{^id, 53}]} = Inventory.write_changes(changes, no_room: no_room)
      assert_received {:no_room, %{item_id: 3, quantity: 3}}
      assert Repo.reload!(other).quantity == 2
      assert length(Inventory.get_items(character.id)) == 16
    end

    test "money maps currency columns to CurrencyType ids", %{character: character} do
      assert Inventory.money(character.id) == %{}
      {:ok, _} = Inventory.modify_currency(character.id, :gold, 1234)
      {:ok, _} = Inventory.modify_currency(character.id, :renown, 5)
      money = Inventory.money(character.id)
      assert money[1] == 1234
      assert money[2] == 5
      assert Inventory.currency_field(3) == :elder_gems
    end
  end
end
