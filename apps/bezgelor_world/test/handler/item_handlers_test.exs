defmodule BezgelorWorld.Handler.ItemHandlersTest do
  @moduledoc """
  ClientItemMove / ClientItemSplit / ClientItemDelete end to end: packet bytes
  in, database changes, reply packets, and the zone's equipment refresh.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Inventory, Realms, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.PacketWriter

  alias BezgelorWorld.Handler.{
    ItemBankOperationHandler,
    ItemDeleteHandler,
    ItemMoveHandler,
    ItemSplitHandler
  }

  alias BezgelorWorld.Test.ModuleStub
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @chest 81359
  @weapon 81346
  @other_chest 447
  @stackable 987

  setup do
    {:ok, account} =
      Accounts.create_account(
        "items#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "ItemRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Itemtester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1
      })

    item = fn item_id, container, slot, quantity ->
      {:ok, item} =
        %InventoryItem{}
        |> InventoryItem.changeset(%{
          character_id: character.id,
          item_id: item_id,
          container_type: container,
          bag_index: 0,
          slot: slot,
          quantity: quantity,
          max_stack: 20
        })
        |> Repo.insert()

      item
    end

    items = %{
      chest: item.(@chest, :equipped, 0, 1),
      weapon: item.(@weapon, :equipped, 16, 1),
      other_chest: item.(@other_chest, :bag, 3, 1),
      stack: item.(@stackable, :bag, 0, 12)
    }

    world_id = 930_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 1,
      position: {0.0, 0.0, 0.0}
    }

    :ok =
      Instance.enter(
        {world_id, 1},
        entity,
        Map.put(character, :appearance, nil),
        fake_connection()
      )

    state = %{
      session_data: %{
        character_id: character.id,
        world_id: world_id,
        instance_id: 1,
        entity_guid: guid
      }
    }

    {:ok, character: character, items: items, state: state, zone: {world_id, 1}, guid: guid}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {:sent, opcode})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp location(w, location, index),
    do: w |> PacketWriter.write_bits(location, 9) |> PacketWriter.write_uint32(index)

  defp bytes(w), do: w |> PacketWriter.flush_bits() |> PacketWriter.to_binary()

  defp opcodes({:reply_multi_world_encrypted, packets, _state}),
    do: Enum.map(packets, &elem(&1, 0))

  defp default_attack(zone, guid) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))
    state.player_info[guid].default_attack
  end

  test "equip swap, then unequipping the weapon switches the default attack", ctx do
    %{items: items, state: state, character: character} = ctx

    payload = PacketWriter.new() |> location(1, 3) |> location(0, 0) |> bytes()
    assert [:server_item_swap] = opcodes(ItemMoveHandler.handle(payload, state))

    assert %{container_type: :equipped, slot: 0} =
             Inventory.get_item(character.id, items.other_chest.id)

    assert %{container_type: :bag, slot: 3} = Inventory.get_item(character.id, items.chest.id)
    assert_receive {:sent, :server_entity_visual_update}

    assert default_attack(ctx.zone, ctx.guid) == 55543
    payload = PacketWriter.new() |> location(0, 16) |> location(1, 9) |> bytes()
    assert [:server_item_move] = opcodes(ItemMoveHandler.handle(payload, state))
    assert %{container_type: :bag, slot: 9} = Inventory.get_item(character.id, items.weapon.id)
    assert_receive {:sent, :server_entity_visual_update}
    assert default_attack(ctx.zone, ctx.guid) == 26434

    # the visual update shows the weapon gone (no class default gear stand-in)
    slots =
      BezgelorWorld.EquipmentRefresh.visual_update(ctx.guid, Map.put(character, :appearance, nil)).item_visuals
      |> Enum.map(&elem(&1, 0))

    refute 20 in slots
  end

  test "an invalid move answers ServerItemError and changes nothing", ctx do
    payload = PacketWriter.new() |> location(1, 0) |> location(0, 16) |> bytes()
    assert [:server_item_error] = opcodes(ItemMoveHandler.handle(payload, ctx.state))

    assert %{container_type: :bag, slot: 0} =
             Inventory.get_item(ctx.character.id, ctx.items.stack.id)
  end

  test "vendor purchase, sell and buyback move credits", ctx do
    %{state: state, character: character} = ctx
    {:ok, _} = Inventory.modify_currency(character.id, :gold, 2000)
    {_shop, state} = BezgelorWorld.VendorStand.open(state, 24491)

    # Mazzu's item 1 (13179) costs 525 credits
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_uint32(1)
      |> bytes()

    assert [:server_combat_reward, :server_item_add] =
             opcodes(BezgelorWorld.Handler.VendorPurchaseHandler.handle(payload, state))

    assert Inventory.get_currency(character.id, :gold) == 1475
    # first free slot after the stack (0) and the other chest (3)
    assert %{item_id: 13179} = bought = Inventory.get_item_at(character.id, :bag, 0, 1)

    payload = PacketWriter.new() |> location(1, 1) |> PacketWriter.write_uint32(1) |> bytes()

    assert [:server_combat_reward, :server_item_delete, :server_buyback_item_updated] =
             opcodes(BezgelorWorld.Handler.VendorSellHandler.handle(payload, state))

    assert Inventory.get_currency(character.id, :gold) == 1553
    assert Inventory.get_item(character.id, bought.id) == nil

    payload = PacketWriter.new() |> PacketWriter.write_uint32(1) |> bytes()

    assert [:server_combat_reward, :server_item_add, :server_buyback_item_removed] =
             opcodes(BezgelorWorld.Handler.VendorBuybackHandler.handle(payload, state))

    assert Inventory.get_currency(character.id, :gold) == 1475
    assert %{item_id: 13179} = Inventory.get_item_at(character.id, :bag, 0, 1)
  end

  test "Sell Junk (0x0167) sells the junk in the bags for credits and keeps everything else",
       ctx do
    %{state: state, character: character} = ctx
    {:ok, _} = Inventory.modify_currency(character.id, :gold, 100)

    # Junk (Item2Category 94) in two free bag slots beside the setup's stack (0) and chest (3)
    junk =
      for {item_id, slot, qty} <- [{7437, 5, 3}, {7438, 6, 1}] do
        {:ok, item} =
          %InventoryItem{}
          |> InventoryItem.changeset(%{
            character_id: character.id,
            item_id: item_id,
            container_type: :bag,
            bag_index: 0,
            slot: slot,
            quantity: qty,
            max_stack: 100
          })
          |> Repo.insert()

        item
      end

    # Not at a vendor: nothing happens
    BezgelorWorld.Vendor.restore_session(%{vendor: nil, buyback: [], next_id: 1})
    assert {:ok, _} = BezgelorWorld.Handler.VendorSellJunkHandler.handle(<<>>, state)
    assert Enum.all?(junk, &Inventory.get_item(character.id, &1.id))

    {_shop, state} = BezgelorWorld.VendorStand.open(state, 24491)

    assert [
             :server_combat_reward,
             :server_item_delete,
             :server_item_delete,
             :server_buyback_item_updated,
             :server_buyback_item_updated
           ] =
             opcodes(BezgelorWorld.Handler.VendorSellJunkHandler.handle(<<0>>, state))

    assert Inventory.get_currency(character.id, :gold) > 100
    assert Enum.all?(junk, &(Inventory.get_item(character.id, &1.id) == nil))
    assert %{item_id: @stackable} = Inventory.get_item_at(character.id, :bag, 0, 0)
    assert %{item_id: @other_chest} = Inventory.get_item_at(character.id, :bag, 0, 3)
    assert length(BezgelorWorld.Vendor.session().buyback) == 2

    # Pressed again with no junk left: a quiet no-op
    gold = Inventory.get_currency(character.id, :gold)
    assert {:ok, _} = BezgelorWorld.Handler.VendorSellJunkHandler.handle(<<>>, state)
    assert Inventory.get_currency(character.id, :gold) == gold
  end

  test "Sell Junk ignores whatever bytes it carries without crashing", ctx do
    {_shop, state} = BezgelorWorld.VendorStand.open(ctx.state, 24491)

    for size <- [0, 1, 7, 64, 4096] do
      result =
        BezgelorWorld.Handler.VendorSellJunkHandler.handle(
          :crypto.strong_rand_bytes(size),
          state
        )

      assert match?({:ok, _}, result) or match?({:reply_multi_world_encrypted, _, _}, result)
    end
  end

  test "split then delete", ctx do
    %{items: items, state: state, character: character} = ctx

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint64(items.stack.id)
      |> location(1, 5)
      |> PacketWriter.write_uint32(4)
      |> bytes()

    assert [:server_item_add, :server_item_stack_count_update] =
             opcodes(ItemSplitHandler.handle(payload, state))

    assert %{quantity: 8} = Inventory.get_item(character.id, items.stack.id)
    assert %{quantity: 4, item_id: @stackable} = Inventory.get_item_at(character.id, :bag, 0, 5)

    payload = PacketWriter.new() |> location(1, 5) |> bytes()
    assert [:server_item_delete] = opcodes(ItemDeleteHandler.handle(payload, state))
    assert Inventory.get_item_at(character.id, :bag, 0, 5) == nil
    refute_receive {:sent, :server_entity_visual_update}
  end

  # Issue #2309: the hook `may_equip`.
  describe "a server module that does not allow an item" do
    defp only(allowed) do
      test = self()

      ModuleStub.install(
        check: [
          may_equip: fn item ->
            send(test, {:asked, item})
            if item.item_id in allowed, do: :ok, else: {:deny, "Not this one."}
          end
        ]
      )
    end

    defp move(state, {from, from_index}, {to, to_index}) do
      payload =
        PacketWriter.new() |> location(from, from_index) |> location(to, to_index) |> bytes()

      opcodes(ItemMoveHandler.handle(payload, state))
    end

    test "is told how many runes are in it", ctx do
      runes = %{"slots" => [1, 2, 3], "installed" => [30_000, 0, 30_001]}
      ctx.items.other_chest |> InventoryItem.changeset(%{runes: runes}) |> Repo.update!()
      only([])
      move(ctx.state, {1, 3}, {0, 0})
      assert_received {:asked, %{item_id: @other_chest, runes: 2}}
    end

    test "keeps it in the bags, and says why", %{items: items, character: character} = ctx do
      only([])
      assert [:server_item_error, :server_chat] = move(ctx.state, {1, 3}, {0, 0})

      assert %{container_type: :bag, slot: 3} =
               Inventory.get_item(character.id, items.other_chest.id)

      assert %{container_type: :equipped, slot: 0} =
               Inventory.get_item(character.id, items.chest.id)

      refute_received {:sent, :server_entity_visual_update}

      id = character.id

      assert_received {:asked,
                       %{character_id: ^id, item_id: @other_chest, slot: 0, quality: 4} = asked}

      assert {asked.family_id, asked.category_id, asked.type_id} == {1, 3, 15}
    end

    test "a worn item dragged onto it does not put it on either", %{items: items} = ctx do
      only([@chest])
      assert [:server_item_error, :server_chat] = move(ctx.state, {0, 0}, {1, 3})

      assert %{container_type: :equipped, slot: 0} =
               Inventory.get_item(ctx.character.id, items.chest.id)

      assert_received {:asked, %{item_id: @other_chest, slot: 0}}
    end

    test "what it allows is worn as always", ctx do
      only([@other_chest])
      assert [:server_item_swap] = move(ctx.state, {1, 3}, {0, 0})
    end

    test "taking gear off and moving items in the bags asks nobody", ctx do
      only([])
      assert [:server_item_move] = move(ctx.state, {0, 16}, {1, 9})
      assert [:server_item_move] = move(ctx.state, {1, 0}, {1, 11})
      refute_received {:asked, _}
    end

    test "a stack split onto the equipment is refused too", %{items: items} = ctx do
      only([])

      payload =
        PacketWriter.new()
        |> PacketWriter.write_uint64(items.stack.id)
        |> location(0, 0)
        |> PacketWriter.write_uint32(4)
        |> bytes()

      assert [:server_item_error, :server_chat] =
               opcodes(ItemSplitHandler.handle(payload, ctx.state))

      assert_received {:asked, %{item_id: @stackable, slot: 0}}
      assert %{quantity: 12} = Inventory.get_item(ctx.character.id, items.stack.id)
    end
  end

  # GitHub #3000: an item of the slots a bag takes with it was overwritten by the bag and deleted.
  describe "taking a bag off" do
    # Bags of 4 slots: in the first bag slot (inventory slots 16 to 19) and the first bank bag slot
    # (bank slots 32 to 35), with a chest and a stack in the slots that go.
    @bag4 4753

    defp insert_item(character, item_id, container, slot, quantity) do
      Repo.insert!(
        InventoryItem.changeset(%InventoryItem{}, %{
          character_id: character.id,
          item_id: item_id,
          container_type: container,
          bag_index: 0,
          slot: slot,
          quantity: quantity,
          max_stack: 20
        })
      )
    end

    defp held(character),
      do: Map.new(Inventory.get_items(character.id), &{&1.id, {&1.item_id, &1.quantity}})

    # After a reload every item is there once, in a slot of its own that the container has.
    defp assert_all_kept(character, before) do
      assert held(character) == before
      model = BezgelorWorld.Inventory.load(character.id)
      items = Enum.flat_map(Map.values(model.bags), &Map.values(&1.items))
      assert length(items) == map_size(before)

      for {_location, bag} <- model.bags, {index, _item} <- bag.items do
        assert index < bag.slots
      end

      model
    end

    for {how, slot} <- [
          {"right-clicked to the first free slot", 1},
          {"dragged to a free slot", 2},
          {"dragged further back", 9},
          {"dragged to a slot that goes with it", 17}
        ] do
      test "#{how}, every item is there once after a reload", %{character: character} = ctx do
        bag = insert_item(character, @bag4, :equipped, 17, 1)
        insert_item(character, @stackable, :bag, 18, 7)
        insert_item(character, @other_chest, :bag, 19, 1)
        before = held(character)

        payload = PacketWriter.new() |> location(0, 17) |> location(1, unquote(slot)) |> bytes()
        # One for the bag and one for each item of the slots that go.
        packets = opcodes(ItemMoveHandler.handle(payload, ctx.state))
        assert packets == List.duplicate(:server_item_move, 3)

        model = assert_all_kept(character, before)
        assert model.bags[1].slots == 16
        assert %{location: 1} = BezgelorWorld.Inventory.get_item_by_guid(model, bag.id)
      end
    end

    test "with no slot left for the bag it is refused, and nothing changes", ctx do
      %{character: character} = ctx
      insert_item(character, @bag4, :equipped, 17, 1)

      for slot <- 0..15,
          slot not in [0, 3],
          do: insert_item(character, @other_chest, :bag, slot, 1)

      before = held(character)

      payload = PacketWriter.new() |> location(0, 17) |> location(1, 16) |> bytes()
      assert [:server_item_error] = opcodes(ItemMoveHandler.handle(payload, ctx.state))
      assert assert_all_kept(character, before).bags[1].slots == 20
    end

    test "a bank bag loses nothing either", %{character: character} do
      bag = insert_item(character, @bag4, :equipped, 21, 1)
      insert_item(character, @stackable, :bank, 33, 7)
      insert_item(character, @other_chest, :bank, 34, 1)
      before = held(character)

      assert {:ok, model} =
               character
               |> model()
               |> ItemMoveHandler.move(%{location: 0, bag_index: 21}, %{location: 2, bag_index: 0})

      assert {:ok, _packets} = BezgelorWorld.Inventory.commit(model)
      model = assert_all_kept(character, before)
      assert model.bags[2].slots == 32
      assert %{location: 2} = BezgelorWorld.Inventory.get_item_by_guid(model, bag.id)
    end
  end

  describe "right-click with the bank open (ClientItemBankOperation 0x00B6)" do
    defp bank_op(guid, to_bank) do
      PacketWriter.new()
      |> PacketWriter.write_uint64(guid)
      |> PacketWriter.write_bits(if(to_bank, do: 1, else: 0), 1)
      |> bytes()
    end

    defp model(character), do: BezgelorWorld.Inventory.load(character.id)

    test "a bag item goes to the first free bank slot", ctx do
      %{items: items, character: character} = ctx

      assert {:ok, moved} =
               ItemBankOperationHandler.operate(model(character), items.other_chest.id, :ok)

      assert %{location: 2, index: 0} =
               BezgelorWorld.Inventory.get_item_by_guid(moved, items.other_chest.id)
    end

    test "a bank item goes to the first free bag slot", ctx do
      %{items: items, character: character} = ctx
      {:ok, _} = Inventory.move_item(items.other_chest, :bank, 0, 4)

      assert {:ok, moved} =
               ItemBankOperationHandler.operate(model(character), items.other_chest.id, :ok)

      # slot 0 holds the stack, so slot 1 is the first free one
      assert %{location: 1, index: 1} =
               BezgelorWorld.Inventory.get_item_by_guid(moved, items.other_chest.id)
    end

    test "the bank gate applies: a closed bank is refused", ctx do
      %{items: items, character: character} = ctx

      assert {:error, %{error_code: :item_not_valid_for_slot}} =
               ItemBankOperationHandler.operate(
                 model(character),
                 items.other_chest.id,
                 {:error, :item_not_valid_for_slot}
               )
    end

    test "the handler answers ServerItemError when no bank is open", ctx do
      payload = bank_op(ctx.items.other_chest.id, true)
      assert [:server_item_error] = opcodes(ItemBankOperationHandler.handle(payload, ctx.state))

      assert %{container_type: :bag, slot: 3} =
               Inventory.get_item(ctx.character.id, ctx.items.other_chest.id)
    end
  end
end
