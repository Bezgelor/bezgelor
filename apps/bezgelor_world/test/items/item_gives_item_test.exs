defmodule BezgelorWorld.Items.ItemGivesItemTest do
  @moduledoc """
  An item whose own spell gives another one and which is used up with it: the Retrosaur Gilding Catalyst (Item2 91016,
  one charge, Spell4 87478: GiveItemToPlayer 90837), and four more mounts' catalysts. With the bags full the mount was
  refused and the catalyst gone. It comes by mail.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [soon?: 1, soon?: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @catalyst 91_016
  @mount 90_837
  # The three mounts it gilds: the spell asks for all of them (Prerequisite 43763).
  @gilded [90_834, 90_835, 90_836]
  # An item with no use spell and no quest.
  @filler 17_581
  # Past the bag's last slot, so that the used catalyst leaves no room behind it.
  @past_the_bag 90
  @position {1000.0, 10.0, 1000.0}

  setup do
    {_account, character} = account_with_character()
    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    guid = EntityId.player(character.id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 50,
      position: @position,
      health: 10_000,
      max_health: 10_000
    }

    :ok = Instance.enter({world_id, 1}, player, Map.merge(character, %{appearance: nil, level: 50}), connection())

    session = %{character_id: character.id, world_id: world_id, instance_id: 1, entity_guid: guid}
    {:ok, state: %{session_data: session}, id: character.id}
  end

  defp connection do
    test = self()
    spawn_link(fn -> forward(test) end)
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {:sent, opcode})
      _other -> :ok
    end

    forward(test)
  end

  defp fill_bags(id, model \\ nil) do
    model = model || Inventory.load(id)

    case Inventory.create(model, @filler, 1, :loot) do
      {:ok, model} -> fill_bags(id, model)
      {:error, :item_inventory_full} -> {:ok, _} = Inventory.commit(model)
    end
  end

  defp put(id, item_id, slot) do
    %InventoryItem{}
    |> InventoryItem.changeset(%{
      character_id: id,
      item_id: item_id,
      container_type: :bag,
      bag_index: 0,
      slot: slot,
      quantity: 1,
      max_stack: 1
    })
    |> Repo.insert!()
  end

  # ClientItemUse for the Inventory's `slot`.
  defp use_item(state, slot) do
    packet =
      PacketWriter.new()
      |> PacketWriter.write_uint32(77)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(slot)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    assert {:ok, _state} = ItemUseHandler.handle(packet, state)
  end

  defp in_bags(id), do: for(i <- BezgelorDb.Inventory.get_items(id, :bag), i.item_id != @filler, do: i.item_id)
  defp mailed(id), do: for(mail <- BezgelorDb.Mail.list_all(id), a <- mail.attachments, do: {a.item_id, a.quantity})

  test "with the bags full the mount of a used catalyst comes by mail", %{state: state, id: id} do
    for {item, slot} <- Enum.with_index(@gilded), do: put(id, item, slot)
    fill_bags(id)
    put(id, @catalyst, @past_the_bag)
    use_item(state, @past_the_bag)

    assert soon?(fn -> @catalyst not in in_bags(id) end, 5_000), "the catalyst was not used up"
    assert soon?(fn -> mailed(id) == [{@mount, 1}] end), "mailed: #{inspect(mailed(id))}"
  end

  test "a catalyst in the last free slot of full bags gives its mount once, in the bags or by mail", %{state: state, id: id} do
    for {item, slot} <- Enum.with_index(@gilded), do: put(id, item, slot)
    put(id, @catalyst, 3)
    fill_bags(id)
    use_item(state, 3)

    given = fn -> Enum.count(in_bags(id), &(&1 == @mount)) + length(mailed(id)) end
    assert soon?(fn -> @catalyst not in in_bags(id) and given.() == 1 end, 5_000), "given: #{given.()}"
    Process.sleep(300)
    assert given.() == 1
  end

  test "with room it goes to the bags and nothing is mailed", %{state: state, id: id} do
    for {item, slot} <- Enum.with_index(@gilded), do: put(id, item, slot)
    put(id, @catalyst, 3)
    use_item(state, 3)

    assert soon?(fn -> @mount in in_bags(id) and @catalyst not in in_bags(id) end, 5_000), "in the bags: #{inspect(in_bags(id))}"
    assert mailed(id) == []
  end

  test "a gift of a spell that uses nothing up is refused with the bags full, not mailed", %{state: state, id: id} do
    fill_bags(id)
    %{world_id: world, entity_guid: guid} = state.session_data
    # 55643 "Give Item - Atom Neutralizer Gun", from the Soldier's Weapon Locker: it can be asked for again.
    Instance.cast_spell({world, 1}, guid, %{spell4_id: 55_643, target_id: guid, client_cast_id: 5})

    assert_receive {:sent, :server_item_error}, 5_000
    assert 37_259 not in in_bags(id) and mailed(id) == []
  end
end
