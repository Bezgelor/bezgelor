defmodule BezgelorWorld.Quest.ItemRewardsTest do
  @moduledoc "Quest item rewards through the inventory port (database)."
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Inventory, Realms}
  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.{ServerItemAdd, ServerItemDelete}
  alias BezgelorWorld.Quest.ItemRewards

  @stackable 987

  setup do

    {:ok, account} =
      Accounts.create_account("rewards#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "R", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Rewarded#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1
      })

    {:ok, character: character}
  end

  test "a reward item is created in the bag and the client is told (reason Quest)", %{
    character: character
  } do
    assert [%ServerItemAdd{reason: :quest} = add] = ItemRewards.handle(:item, character.id, @stackable, 2)
    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(:server_item_add, ClientOracle.encode(ServerItemAdd, add)))
    assert [%{item_id: @stackable, quantity: 2}] = Inventory.get_items(character.id)

    # Reclaiming a pushed item deletes it.
    assert [%ServerItemDelete{}] = ItemRewards.handle(:take_item, character.id, @stackable, 2)
    assert Inventory.get_items(character.id) == []
  end

  test "a reward that doesn't fit the bags is mailed, not lost", %{character: character} do
    for _ <- 1..16, do: {:ok, _} = Inventory.add_item(character.id, 1, 1, %{max_stack: 1})

    assert [] = ItemRewards.handle(:item, character.id, @stackable, 2)
    assert length(Inventory.get_items(character.id)) == 16

    assert [%{subject: "Your quest reward", sender_name: "Quest Rewards", attachments: [att]}] =
             BezgelorDb.Mail.list_inbox(character.id)

    assert {att.item_id, att.quantity} == {@stackable, 2}
  end

  test "a public event's item has a line in the loot chat (reason Loot), and is mailed when the bags are full", %{
    character: character
  } do
    assert [%ServerItemAdd{reason: :loot}] = ItemRewards.handle(:event_item, character.id, @stackable, 2)
    for _ <- 1..15, do: {:ok, _} = Inventory.add_item(character.id, 1, 1, %{max_stack: 1})

    assert [] = ItemRewards.handle(:event_item, character.id, 83_755, 1)
    assert [%{attachments: [%{item_id: 83_755, quantity: 1}]}] = BezgelorDb.Mail.list_inbox(character.id)
  end

  test "other items (kill drops) that don't fit still just error", %{character: character} do
    for _ <- 1..16, do: {:ok, _} = Inventory.add_item(character.id, 1, 1, %{max_stack: 1})

    assert [%BezgelorProtocol.Packets.World.ServerItemError{error_code: :item_inventory_full}] =
             ItemRewards.handle(:quest_drop, character.id, @stackable, 1)

    assert BezgelorDb.Mail.count(character.id) == 0
  end
end
