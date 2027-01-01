defmodule BezgelorWorld.Quest.VoucherPurchaseTest do
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorWorld.Handler.VendorPurchaseHandler
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Vendor
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @quest 9_448
  @vendor 47_172
  @other_vendor 51_714
  @item 54_409

  test "walking into Seagarden's quest marker does not achieve the quest" do
    assert {:ok, %{worldId: 51, position0: x, position1: y, position2: z}} =
             Store.get_world_location(45_699)

    {info, packets} = PlayerQuests.moved(quest_info(), 51, {x, y, z})
    assert QuestLog.quest_state(info.quests, @quest) == QuestLog.state(:accepted)
    assert packets == []
  end

  test "talking to Seagarden, buying another item, or buying from another vendor gives no credit" do
    info = quest_info()
    assert {_, []} = PlayerQuests.interacted(info, @vendor)
    assert {_, []} = PlayerQuests.purchased(info, @vendor, 40_721)
    assert {_, []} = PlayerQuests.purchased(info, @other_vendor, @item)
  end

  test "only a successfully saved Wrangler purchase from Seagarden achieves the quest" do
    world = 930_000 + System.unique_integer([:positive])
    zone = {world, 1}
    {_account, character} = account_with_character(%{level: 15})
    assert :ok = MemoryStore.save_quest(character.id, accepted_quest())
    guid = EntityId.player(character.id)
    position = {0.0, 0.0, 0.0}
    {:ok, _} = InstanceSupervisor.start_instance(world, 1, %{id: world, name: "Test"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world, 1)
      MemoryStore.reset(character.id)
    end)

    player = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 15,
      position: position
    }

    assert :ok = Instance.enter(zone, player, Map.put(character, :appearance, nil), self())
    assert {:ok, vendor_unit} = Instance.spawn_creature(zone, 1, position)

    assert :ok =
             Instance.update_creature(zone, vendor_unit, &put_in(&1.entity.creature_id, @vendor))

    assert {:ok, %{items: items}} = Vendor.open(@vendor, vendor_unit)
    assert %{index: index} = Enum.find(items, &(&1.item_id == @item))

    assert [{currency, price}] =
             Enum.filter(Vendor.buy_price(@item), fn {_, price} -> price > 0 end)

    state =
      BezgelorWorld.VendorStand.beside(
        %{
          session_data: %{
            character_id: character.id,
            world_id: world,
            instance_id: 1,
            entity_guid: guid
          }
        },
        vendor_unit
      )

    payload = <<index::little-32, 1::little-32>>
    assert {:ok, ^state} = VendorPurchaseHandler.handle(payload, state)
    # A call after the purchase handler's casts synchronizes with the zone.
    Instance.get_entity(zone, guid)
    assert [%{state: 1, objectives: [0]}] = MemoryStore.load(character.id)
    refute Enum.any?(Inventory.get_items(character.id), &(&1.item_id == @item))

    assert {:ok, _} =
             Characters.add_currency(character.id, Inventory.currency_field(currency), price)

    assert {:reply_multi_world_encrypted, _, ^state} =
             VendorPurchaseHandler.handle(payload, state)

    Instance.get_entity(zone, guid)
    assert Enum.any?(Inventory.get_items(character.id), &(&1.item_id == @item))
    assert [%{state: 2, objectives: [1]}] = MemoryStore.load(character.id)
  end

  defp quest_info do
    %{character: %{id: nil, level: 15}, quests: QuestLog.new([accepted_quest()]), guid: 1}
  end

  defp accepted_quest do
    %{id: @quest, state: QuestLog.state(:accepted), flags: 2, objectives: [0], reset: nil}
  end
end
