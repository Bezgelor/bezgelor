defmodule BezgelorWorld.InventoryTest do
  @moduledoc "NexusForever Inventory logic on the in-memory model (no database)."
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.{
    ServerItemAdd,
    ServerItemDelete,
    ServerItemMove,
    ServerItemStackCountUpdate,
    ServerItemSwap
  }

  alias BezgelorWorld.Handler.ItemMoveHandler
  alias BezgelorWorld.Inventory

  # Real Item2 ids: Tester's starting Warrior gear, another chest piece, a
  # stackable item (max 20) and bags (4 and 6 slots).
  @chest 81359
  @weapon 81346
  @shield 8534
  @other_chest 447
  @stackable 987
  @bag4 4753
  @bag6 4754

  defp stored(id, item_id, container_type, slot, quantity \\ 1) do
    %{
      id: id,
      item_id: item_id,
      container_type: container_type,
      slot: slot,
      quantity: quantity,
      max_stack: 1,
      durability: 100,
      bound: false
    }
  end

  defp tester(extra \\ []) do
    Inventory.new(
      1,
      [
        stored(2, @chest, :equipped, 0),
        stored(5, @weapon, :equipped, 16),
        stored(4, @shield, :equipped, 15)
      ] ++ extra
    )
  end

  defp loc(location, bag_index), do: %{location: location, bag_index: bag_index}

  defp move(model, {fl, fi}, {tl, ti}), do: ItemMoveHandler.move(model, loc(fl, fi), loc(tl, ti))

  # Where the client has each item (id => {location, index}) after it handled `packets`, as its own handlers
  # do it. A move sets the new slot, refused if it is taken, and clears the old one, so a move to the slot the
  # item is in loses it (WildStar64.exe 0x1403b7300). A swap needs one item to go to the other's slot
  # (0x1403b74e0).
  defp client_places(model, packets) do
    places = for {l, bag} <- model.bags, {i, item} <- bag.items, into: %{}, do: {item.id, {l, i}}

    Enum.reduce(packets, places, fn
      %ServerItemMove{guid: id, location: l, bag_index: i}, places ->
        if {l, i} in Map.values(places),
          do: Map.delete(places, id),
          else: Map.put(places, id, {l, i})

      %ServerItemSwap{to: a, from: b}, places ->
        {a_goal, b_goal} = {{a.location, a.bag_index}, {b.location, b.bag_index}}

        if places[b.guid] == a_goal or places[a.guid] == b_goal,
          do: Map.merge(places, %{a.guid => a_goal, b.guid => b_goal}),
          else: places

      _packet, places ->
        places
    end)
  end

  defp assert_client_agrees(before, model) do
    assert client_places(before, model.packets) == client_places(model, [])
  end

  test "loot takes a released vendor lock promptly and runs its callback once" do
    id = System.unique_integer([:positive])
    parent = self()

    loot =
      Inventory.with_write_lock(id, fn ->
        task =
          Task.async(fn ->
            # OTP 28's default first retry would sleep for 234 ms with this seed.
            :rand.seed(:exsss, {1, 2, 1})
            send(parent, :waiting)

            Inventory.with_write_lock(id, fn ->
              send(parent, :awarded)
              :aborted
            end)
          end)

        assert_receive :waiting, 1_000
        assert Task.yield(task, 10) == nil
        refute_received :awarded
        task
      end)

    assert Task.await(loot, 150) == :aborted
    assert_received :awarded
    refute_received :awarded
  end

  test "item info follows Item2/Item2Family/ItemSlot" do
    assert %{bag?: true, max_stack: 4, stackable?: false} = Inventory.item_info(@bag4)
    assert %{stackable?: true, max_stack: 20} = Inventory.item_info(@stackable)
    # ItemSlot 20 (WeaponPrimary) fits EquippedItem 16 only
    assert Inventory.item_info(@weapon).slot_flags == Bitwise.bsl(1, 16)
  end

  describe "ItemMove" do
    test "unequip into an empty inventory slot sends ServerItemMove" do
      assert {:ok, model} = move(tester(), {0, 16}, {1, 3})
      assert model.packets == [%ServerItemMove{guid: 5, location: 1, bag_index: 3}]
      assert [{:place, %{id: 5}, :bag, 3}] = Inventory.changes(model)
      assert Inventory.equipment_changed?(model)
    end

    test "equipping over an equipped item swaps them" do
      model = tester([stored(9, @other_chest, :bag, 3)])
      assert {:ok, model} = move(model, {1, 3}, {0, 0})

      assert model.packets == [
               %ServerItemSwap{
                 to: %{guid: 9, location: 0, bag_index: 0},
                 from: %{guid: 2, location: 1, bag_index: 3}
               }
             ]

      assert Enum.sort(Inventory.changes(model)) ==
               Enum.sort([
                 {:place, stored(9, @other_chest, :bag, 3), :equipped, 0},
                 {:place, stored(2, @chest, :equipped, 0), :bag, 3}
               ])
    end

    test "a bind-on-equip item binds when put on, once (the client stops asking)" do
      alias BezgelorProtocol.Packets.World.ServerItemFlags
      # Item2 1138: a chest piece (type 15, as the tester's) with bind_flags 0x10 (bind on equip).
      model = tester([stored(9, 1138, :bag, 3)])

      assert {:ok, model} = move(model, {1, 3}, {0, 0})
      assert %ServerItemFlags{guid: 9, flags: 0x01} in model.packets
      assert Enum.any?(Inventory.changes(model), &match?({:attrs, %{id: 9}, %{bound: true}}, &1))

      # Off and on again: already bound, nothing more to tell.
      assert {:ok, model} = move(model, {0, 0}, {1, 5})
      assert {:ok, model} = move(model, {1, 5}, {0, 0})
      assert Enum.count(model.packets, &match?(%ServerItemFlags{}, &1)) == 1

      # Bind on pickup gear (the tester's, bind_flags 0x08) is not bound by equipping.
      model = tester([stored(10, @other_chest, :bag, 3)])
      assert {:ok, model} = move(model, {1, 3}, {0, 0})
      refute Enum.any?(model.packets, &match?(%ServerItemFlags{}, &1))
    end

    test "moving within the inventory doesn't touch equipment" do
      model = tester([stored(9, @other_chest, :bag, 3)])
      assert {:ok, model} = move(model, {1, 3}, {1, 7})
      assert model.packets == [%ServerItemMove{guid: 9, location: 1, bag_index: 7}]
      refute Inventory.equipment_changed?(model)
    end

    test "invalid destinations send ServerItemError with the item guid" do
      model = tester([stored(9, @other_chest, :bag, 3), stored(10, @stackable, :bag, 4, 5)])

      # a chest in the weapon slot, a stackable in the chest slot
      assert {:error, %{item_guid: 9, error_code: :item_not_valid_for_slot}} =
               move(model, {1, 3}, {0, 16})

      assert {:error, %{item_guid: 10, error_code: :item_not_valid_for_slot}} =
               move(model, {1, 4}, {0, 0})

      # past the 16 inventory slots, and an unknown location
      assert {:error, %{error_code: :item_not_valid_for_slot}} = move(model, {1, 3}, {1, 16})
      assert {:error, %{error_code: :item_not_valid_for_slot}} = move(model, {1, 3}, {9, 0})
    end

    test "a swap may not put the displaced item in a slot it doesn't fit" do
      model = tester([stored(10, @stackable, :bag, 4, 5)])
      # dragging the weapon onto the stack would put the stack in the weapon slot
      assert {:error, %{item_guid: 5, error_code: :item_not_valid_for_slot}} =
               move(model, {0, 16}, {1, 4})
    end

    test "missing source item is ignored" do
      assert {:ignore, _} = move(tester(), {1, 0}, {1, 1})
    end

    test "moving a stack to its own slot does not merge it with itself" do
      model = tester([stored(10, @stackable, :bag, 0, 5)])
      assert {:ok, ^model} = move(model, {1, 0}, {1, 0})
    end

    test "stacks merge, deleting the emptied stack" do
      model = tester([stored(10, @stackable, :bag, 0, 5), stored(11, @stackable, :bag, 1, 7)])
      assert {:ok, model} = move(model, {1, 0}, {1, 1})

      assert model.packets == [
               %ServerItemStackCountUpdate{guid: 11, stack_count: 12},
               %ServerItemDelete{guid: 10, reason: :loot}
             ]

      assert Enum.sort(Inventory.changes(model)) ==
               Enum.sort([
                 {:check_stack, stored(10, @stackable, :bag, 0, 5)},
                 {:check_stack, stored(11, @stackable, :bag, 1, 7)},
                 {:delete, stored(10, @stackable, :bag, 0, 5)},
                 {:quantity, stored(11, @stackable, :bag, 1, 7), 12}
               ])
    end

    test "stacks merge up to the max stack, leaving the rest" do
      model = tester([stored(10, @stackable, :bag, 0, 15), stored(11, @stackable, :bag, 1, 18)])
      assert {:ok, model} = move(model, {1, 0}, {1, 1})

      assert model.packets == [
               %ServerItemStackCountUpdate{guid: 11, stack_count: 20},
               %ServerItemStackCountUpdate{guid: 10, stack_count: 13}
             ]

      assert Enum.sort(Inventory.changes(model)) ==
               Enum.sort([
                 {:check_stack, stored(10, @stackable, :bag, 0, 15)},
                 {:check_stack, stored(11, @stackable, :bag, 1, 18)},
                 {:quantity, stored(10, @stackable, :bag, 0, 15), 13},
                 {:quantity, stored(11, @stackable, :bag, 1, 18), 20}
               ])
    end

    test "a bound stack and a free one of the same item swap, and never merge" do
      bound = %{stored(10, @stackable, :bag, 0, 5) | bound: true}
      model = tester([bound, stored(11, @stackable, :bag, 1, 7)])
      assert {:ok, model} = move(model, {1, 0}, {1, 1})
      assert [%ServerItemSwap{}] = model.packets
      assert %{id: 11, quantity: 7} = Inventory.get_item(model, 1, 0)
      assert %{id: 10, quantity: 5} = Inventory.get_item(model, 1, 1)

      # Two bound ones merge as two free ones do.
      model = tester([bound, %{stored(11, @stackable, :bag, 1, 7) | bound: true}])
      assert {:ok, model} = move(model, {1, 0}, {1, 1})
      assert %{id: 11, quantity: 12} = Inventory.get_item(model, 1, 1)
    end

    test "a new item tops up the stacks of its own kind, bound or free" do
      model = tester([%{stored(10, @stackable, :bag, 0, 5) | bound: true}, stored(11, @stackable, :bag, 1, 7)])

      assert {:ok, free} = Inventory.create(model, @stackable, 2, :loot)
      assert %{quantity: 5} = Inventory.get_item(free, 1, 0)
      assert %{quantity: 9} = Inventory.get_item(free, 1, 1)

      assert {:ok, bound} = Inventory.create(model, @stackable, 2, :account_item, attrs: %{bound: true})
      assert %{quantity: 7} = Inventory.get_item(bound, 1, 0)
      assert %{quantity: 7} = Inventory.get_item(bound, 1, 1)
    end

    test "a full inventory still allows swaps" do
      full = for i <- 0..15, do: stored(100 + i, @other_chest, :bag, i)
      assert {:ok, model} = move(tester(full), {1, 0}, {0, 0})
      assert [%ServerItemSwap{}] = model.packets
    end
  end

  describe "bags" do
    test "equipping a bag grows the inventory" do
      model = tester([stored(20, @bag4, :bag, 0), stored(9, @other_chest, :bag, 2)])
      assert {:error, %{error_code: :item_not_valid_for_slot}} = move(model, {1, 2}, {1, 19})
      assert {:ok, model} = move(model, {1, 0}, {0, 17})

      # Bags bind on equip (Item2 bind_flags 0x10): the client is told it is soulbound.
      assert model.packets == [
               %ServerItemMove{guid: 20, location: 0, bag_index: 17},
               %BezgelorProtocol.Packets.World.ServerItemFlags{guid: 20, flags: 0x01}
             ]

      assert model.bags[1].slots == 20
      assert {:max_stack, _, 4} = List.keyfind(Inventory.changes(model), :max_stack, 0)
      assert {:ok, _} = move(model, {1, 2}, {1, 19})
    end

    test "unequipping a bag needs room for its slots" do
      # 16 + 4 slots; 17 items fill all but 3
      items = for i <- 0..16, do: stored(100 + i, @other_chest, :bag, i)
      model = tester([stored(20, @bag4, :equipped, 17) | items])
      assert model.bags[1].slots == 20

      assert {:error, %{item_guid: 20, error_code: :item_bag_must_be_empty}} =
               move(model, {0, 17}, {1, 18})
    end

    test "unequipping a bag moves items out of the removed slots" do
      model = tester([stored(20, @bag4, :equipped, 17), stored(21, @other_chest, :bag, 18)])
      assert {:ok, model} = move(model, {0, 17}, {1, 5})

      assert model.packets == [
               %ServerItemMove{guid: 21, location: 1, bag_index: 0},
               %ServerItemMove{guid: 20, location: 1, bag_index: 5}
             ]

      assert model.bags[1].slots == 16
    end

    # GitHub #3000 (report 3510): right-clicking an equipped bag sent it to the first slot, and an item
    # of the removed slots went there too. The two shared the slot, and the item was gone.
    test "unequipping a bag to the slot an item of the removed slots would take keeps both" do
      model = tester([stored(20, @bag4, :equipped, 17), stored(21, @other_chest, :bag, 18)])
      assert {:ok, model} = move(model, {0, 17}, {1, 0})

      assert model.packets == [
               %ServerItemMove{guid: 21, location: 1, bag_index: 1},
               %ServerItemMove{guid: 20, location: 1, bag_index: 0}
             ]

      assert %{id: 20} = Inventory.get_item(model, 1, 0)
      assert %{id: 21} = Inventory.get_item(model, 1, 1)
      refute Enum.any?(Inventory.changes(model), &match?({:delete, _}, &1))
    end

    test "unequipping a bag loses nothing, whichever free slot it goes to" do
      items = for i <- [1, 3, 4, 16, 17, 19], do: stored(100 + i, @other_chest, :bag, i)
      model = tester([stored(20, @bag4, :equipped, 17) | items])
      ids = Enum.sort([20 | Enum.map(items, & &1.id)])

      for slot <- 0..19, Inventory.get_item(model, 1, slot) == nil do
        assert {:ok, after_move} = move(model, {0, 17}, {1, slot})
        held = after_move.bags[1].items
        assert held |> Map.values() |> Enum.map(& &1.id) |> Enum.sort() == ids, "slot #{slot}"
        assert Enum.all?(Map.keys(held), &(&1 in 0..15)), "slot #{slot}"
        assert after_move.bags[1].slots == 16
        assert_client_agrees(model, after_move)
      end
    end

    test "a bag dropped on a slot that goes with it is told its place once" do
      model = tester([stored(20, @bag4, :equipped, 17), stored(21, @other_chest, :bag, 16)])
      assert {:ok, moved} = move(model, {0, 17}, {1, 17})

      assert moved.packets == [
               %ServerItemMove{guid: 21, location: 1, bag_index: 1},
               %ServerItemMove{guid: 20, location: 1, bag_index: 0}
             ]

      assert_client_agrees(model, moved)
    end

    test "a smaller bag from a slot that goes takes the bigger one's place, both ways round" do
      items = [stored(21, @other_chest, :bag, 0), stored(23, @other_chest, :bag, 19)]

      model =
        tester([stored(20, @bag6, :equipped, 17), stored(22, @bag4, :bag, 21) | items])

      for {from, to} <- [{{1, 21}, {0, 17}}, {{0, 17}, {1, 21}}] do
        assert {:ok, moved} = move(model, from, to)
        assert moved.bags[1].slots == 20
        assert %{id: 22} = Inventory.get_item(moved, 0, 17)
        assert Enum.sort(Enum.map(Map.values(moved.bags[1].items), & &1.id)) == [20, 21, 23]
        assert Enum.all?(Map.keys(moved.bags[1].items), &(&1 < 20))
        assert_client_agrees(model, moved)
      end
    end

    test "unequipping a bag needs a slot for the bag too" do
      # 16 + 4 slots, 16 items: the items fit in what is left, the bag does not.
      items = for i <- 0..15, do: stored(100 + i, @other_chest, :bag, i)
      model = tester([stored(20, @bag4, :equipped, 17) | items])

      for slot <- 16..19 do
        assert {:error, %{item_guid: 20, error_code: :item_bag_must_be_empty}} =
                 move(model, {0, 17}, {1, slot})
      end

      # In the bank it takes none of them.
      assert {:ok, moved} = move(model, {0, 17}, {2, 0})
      assert moved.bags[1].slots == 16
    end

    test "an equipped bag goes to the bank only when the inventory's items still fit" do
      items = for i <- 0..16, do: stored(100 + i, @other_chest, :bag, i)
      model = tester([stored(20, @bag4, :equipped, 17) | items])

      assert {:error, %{error_code: :item_bag_must_be_empty}} = move(model, {0, 17}, {2, 0})
    end

    test "an equipped bag put in a bank bag slot takes its slots along" do
      model = tester([stored(20, @bag4, :equipped, 17), stored(21, @other_chest, :bag, 18)])
      bank = model.bags[2].slots
      before = model
      assert {:ok, model} = move(model, {0, 17}, {0, 21})
      assert_client_agrees(before, model)
      assert model.bags[1].slots == 16
      assert model.bags[2].slots == bank + 4
      assert %{id: 21} = Inventory.get_item(model, 1, 0)
    end

    test "a bag of the inventory and one of the bank that change places take their slots along" do
      model =
        tester([
          stored(20, @bag6, :equipped, 17),
          stored(22, @bag4, :equipped, 21),
          stored(21, @other_chest, :bag, 21)
        ])

      bank = model.bags[2].slots
      before = model
      assert {:ok, model} = move(model, {0, 17}, {0, 21})
      assert_client_agrees(before, model)
      assert model.bags[1].slots == 20
      assert model.bags[2].slots == bank + 2
      assert %{id: 21} = Inventory.get_item(model, 1, 0)
    end

    test "swapping an equipped bag for a bigger one resizes by the difference" do
      model = tester([stored(20, @bag4, :equipped, 17), stored(22, @bag6, :bag, 3)])
      assert {:ok, model} = move(model, {1, 3}, {0, 17})
      assert model.bags[1].slots == 22

      assert [
               %ServerItemSwap{to: %{guid: 22, location: 0, bag_index: 17}},
               %BezgelorProtocol.Packets.World.ServerItemFlags{guid: 22, flags: 0x01}
             ] = model.packets

      # and back again, dragging the equipped bag onto the inventory bag
      model = %{model | packets: []}
      assert {:ok, model} = move(model, {0, 17}, {1, 3})
      assert model.bags[1].slots == 20
    end

    test "swapping an equipped bag for a smaller one needs room only for the difference" do
      # 6 slots equipped (22 in all); the 4-slot bag in the inventory takes its place. The 17 items
      # (with the bag) leave 5 free: the displaced 6 slots are not all needed, the 2 lost are.
      items = for i <- 0..16, i != 3, do: stored(100 + i, @other_chest, :bag, i)
      model = tester([stored(20, @bag6, :equipped, 17), stored(22, @bag4, :bag, 3) | items])
      assert model.bags[1].slots == 22

      assert {:ok, model} = move(model, {1, 3}, {0, 17})
      assert model.bags[1].slots == 20
    end

    test "swapping an equipped bag for a smaller one is refused when the items would not fit" do
      # 21 items fill the 22 slots: after the 4-slot bag takes the place of the 6, 20 slots remain.
      items = for i <- 0..20, i != 3, do: stored(100 + i, @other_chest, :bag, i)
      model = tester([stored(20, @bag6, :equipped, 17), stored(22, @bag4, :bag, 3) | items])

      # the dragged bag (22) is the item the refusal names
      assert {:error, %{item_guid: 22, error_code: :item_bag_must_be_empty}} =
               move(model, {1, 3}, {0, 17})
    end
  end

  describe "ItemSplit" do
    test "creates a stack and reduces the source" do
      model = tester([stored(10, @stackable, :bag, 0, 12)])
      assert {:ok, model} = Inventory.split(model, 10, {1, 6}, 5)

      assert [{:item_add, ref, :no_reason}, %ServerItemStackCountUpdate{guid: 10, stack_count: 7}] =
               model.packets

      assert [
               {:check_stack, %{id: 10, quantity: 12}},
               {:quantity, _, 7},
               {:insert, %{slot: 6, quantity: 5, item_id: @stackable}}
             ] = Inventory.changes(model)

      assert {:new, _} = ref
    end

    test "rejects invalid splits like NexusForever" do
      model = tester([stored(10, @stackable, :bag, 0, 12), stored(11, @stackable, :bag, 1, 3)])
      assert {:error, :count} = Inventory.split(model, 10, {1, 6}, 12)
      assert {:error, :occupied} = Inventory.split(model, 10, {1, 1}, 2)
      assert {:error, :not_stackable} = Inventory.split(model, 2, {1, 6}, 1)
      assert {:error, :no_item} = Inventory.split(model, 999, {1, 6}, 1)
      assert {:error, :bad_location} = Inventory.split(model, 10, {1, 16}, 1)
    end

    test "puts the new stack only where a move could put the item" do
      model = tester([stored(10, @stackable, :bag, 0, 12)])
      item = Inventory.get_item_by_guid(model, 10)
      free = for i <- 0..(model.bags[0].slots - 1), Inventory.get_item(model, 0, i) == nil, do: i
      assert free != []

      for index <- free do
        assert reason = Inventory.can_move_item(model, item, 0, index)
        assert {:error, ^reason} = Inventory.split(model, 10, {0, index}, 5)
      end
    end
  end

  describe "ItemDelete" do
    test "deletes with reason Loot" do
      assert {:ok, model} = Inventory.delete(tester(), {0, 15})
      assert model.packets == [%ServerItemDelete{guid: 4, reason: :loot}]
      assert [{:delete, %{id: 4}}] = Inventory.changes(model)
      assert Inventory.equipment_changed?(model)
      assert {:error, :no_item} = Inventory.delete(tester(), {1, 0})
    end

    test "an equipped bag goes only when the items of its slots fit in the others" do
      bag = stored(20, @bag4, :equipped, 17)
      items = for i <- 0..14, do: stored(100 + i, @other_chest, :bag, i)

      # 16 items in 20 slots, one of them in the bag's own: slot 15 is free for it.
      assert {:ok, model} =
               Inventory.delete(
                 tester([bag, stored(30, @other_chest, :bag, 18) | items]),
                 {0, 17}
               )

      assert model.bags[1].slots == 16
      assert %{id: 30} = Inventory.get_item(model, 1, 15)

      assert [{:delete, %{id: 20}}] =
               Enum.filter(Inventory.changes(model), &match?({:delete, _}, &1))

      full = [stored(31, @other_chest, :bag, 19), stored(30, @other_chest, :bag, 18) | items]
      assert {:error, :item_bag_must_be_empty} = Inventory.delete(tester([bag | full]), {0, 17})

      # A bag that lies in the inventory has no slots of its own there.
      assert {:ok, model} =
               Inventory.delete(tester([stored(20, @bag4, :bag, 15) | items]), {1, 15})

      assert model.bags[1].slots == 16
    end

    test "nor a bank bag whose items the rest of the bank cannot hold" do
      bag = stored(20, @bag4, :equipped, 21)
      items = for i <- 0..32, do: stored(100 + i, @other_chest, :bank, i)
      assert {:error, :item_bag_must_be_empty} = Inventory.delete(tester([bag | items]), {0, 21})
      assert {:ok, model} = Inventory.delete(tester([bag | tl(items)]), {0, 21})
      assert %{id: 132} = Inventory.get_item(model, 2, 0)
    end
  end

  test "ServerItemAdd packets for split stacks get their database guid on commit" do
    # commit/1 maps {:item_add, ref, reason} to ServerItemAdd.from_db/2
    assert %ServerItemAdd{guid: 77, location: :bag, bag_index: 6, stack_count: 5} =
             ServerItemAdd.from_db(%{
               id: 77,
               item_id: @stackable,
               container_type: :bag,
               slot: 6,
               quantity: 5,
               charges: nil,
               durability: 100
             })
  end
end
