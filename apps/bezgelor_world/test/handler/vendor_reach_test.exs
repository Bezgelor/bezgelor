defmodule BezgelorWorld.Handler.VendorReachTest do
  @moduledoc """
  Buying from a vendor, selling to it, Sell Junk and buying back need the vendor's unit within
  reach of the player, as a repair does (`BezgelorWorld.Interaction`). The vendor a connection
  opened stays its selected vendor after the window closes and through a teleport, so without the
  check a shop opened once serves from anywhere. Out of reach the server answers
  ServerGenericError VendorTooFar and changes nothing.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Inventory, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.Packets.World.{ServerGenericError, ServerVendorItemsUpdated}
  alias BezgelorProtocol.PacketWriter

  alias BezgelorWorld.Handler.{
    NpcHandler,
    VendorBuybackHandler,
    VendorPurchaseHandler,
    VendorSellHandler,
    VendorSellJunkHandler
  }

  alias BezgelorWorld.Vendor
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # Mazzu, whose stock is published: item 1 of the list (13179) costs 525 credits.
  @mazzu 24_491
  # Junk (Item2Category 94).
  @junk 7_437

  @beside {3.0, 0.0, 0.0}
  @far {500.0, 0.0, 0.0}

  setup do
    {_account, character} = account_with_character()
    {:ok, _} = Inventory.modify_currency(character.id, :gold, 2_000)

    world_id = 931_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    zone = {world_id, 1}

    guid = EntityId.player(character.id)
    entity = %Entity{guid: guid, type: :player, name: character.name, level: 1, position: @beside}
    connection = spawn_link(fn -> Process.sleep(:infinity) end)
    :ok = Instance.enter(zone, entity, Map.put(character, :appearance, nil), connection)

    vendor = spawn_creature(world_id, {0.0, 0.0, 0.0}, creature_id: @mazzu, faction: 219)

    session = %{
      character_id: character.id,
      character_name: character.name,
      world_id: world_id,
      instance_id: 1,
      entity_guid: guid,
      entity: entity
    }

    # The connection's vendor session lives in this process, as in a connection process.
    Vendor.reset_session()
    :ok = NpcHandler.handle_vendor(self(), vendor, zone)
    assert_receive {:send_packet, %ServerVendorItemsUpdated{guid: ^vendor}}
    assert Vendor.selected_unit() == vendor

    {:ok, character: character, beside: %{session_data: session}, vendor: vendor}
  end

  defp at(state, position), do: put_in(state.session_data.entity.position, position)

  defp bytes(w), do: w |> PacketWriter.flush_bits() |> PacketWriter.to_binary()

  defp location(w, location, index),
    do: w |> PacketWriter.write_bits(location, 9) |> PacketWriter.write_uint32(index)

  defp purchase(index, quantity),
    do: PacketWriter.new() |> PacketWriter.write_uint32(index) |> PacketWriter.write_uint32(quantity) |> bytes()

  defp sell(bag_index, quantity),
    do: PacketWriter.new() |> location(1, bag_index) |> PacketWriter.write_uint32(quantity) |> bytes()

  defp buyback(unique_id), do: PacketWriter.new() |> PacketWriter.write_uint32(unique_id) |> bytes()

  defp opcodes({:reply_multi_world_encrypted, packets, _state}), do: Enum.map(packets, &elem(&1, 0))
  defp opcodes({:ok, _state}), do: []

  # The one packet of a refusal: ServerGenericError VendorTooFar.
  defp assert_too_far(result) do
    {:ok, writer} =
      ServerGenericError.write(
        %ServerGenericError{error: ServerGenericError.vendor_too_far()},
        PacketWriter.new()
      )

    too_far = PacketWriter.to_binary(writer)
    assert {:reply_multi_world_encrypted, [{:server_generic_error, ^too_far}], _state} = result
  end

  defp gold(character), do: Inventory.get_currency(character.id, :gold)

  defp junk(character, slot) do
    {:ok, item} =
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: character.id,
        item_id: @junk,
        container_type: :bag,
        bag_index: 0,
        slot: slot,
        quantity: 2,
        max_stack: 100
      })
      |> Repo.insert()

    item
  end

  test "beside the vendor a purchase, a sale and a buyback go through", ctx do
    %{character: character, beside: state} = ctx

    assert :server_item_add in opcodes(VendorPurchaseHandler.handle(purchase(1, 1), state))
    assert gold(character) == 1_475
    assert %{item_id: 13_179} = bought = Inventory.get_item_at(character.id, :bag, 0, 0)

    assert :server_item_delete in opcodes(VendorSellHandler.handle(sell(0, 1), state))
    assert Inventory.get_item(character.id, bought.id) == nil
    assert gold(character) > 1_475

    assert :server_item_add in opcodes(VendorBuybackHandler.handle(buyback(1), state))
    assert gold(character) == 1_475
  end

  test "out of reach a purchase is refused with VendorTooFar and takes nothing", ctx do
    %{character: character, beside: state} = ctx

    assert_too_far(VendorPurchaseHandler.handle(purchase(1, 1), at(state, @far)))

    assert gold(character) == 2_000
    assert Inventory.get_item_at(character.id, :bag, 0, 0) == nil
  end

  test "out of reach a sale and Sell Junk are refused and keep the items", ctx do
    %{character: character, beside: state} = ctx
    item = junk(character, 0)

    assert_too_far(VendorSellHandler.handle(sell(0, 1), at(state, @far)))
    assert_too_far(VendorSellJunkHandler.handle(<<>>, at(state, @far)))

    assert %{quantity: 2} = Inventory.get_item(character.id, item.id)
    assert gold(character) == 2_000
    assert Vendor.session().buyback == []
  end

  test "out of reach a buyback is refused and the item stays on the buyback list", ctx do
    %{character: character, beside: state} = ctx
    item = junk(character, 0)

    assert :server_item_delete in opcodes(VendorSellHandler.handle(sell(0, 2), state))
    assert Inventory.get_item(character.id, item.id) == nil
    sold_for = gold(character)
    assert [%{unique_id: unique_id}] = Vendor.session().buyback

    assert_too_far(VendorBuybackHandler.handle(buyback(unique_id), at(state, @far)))

    assert gold(character) == sold_for
    assert [%{unique_id: ^unique_id}] = Vendor.session().buyback
  end

  test "in another zone, where the vendor's unit is not, a purchase is refused", ctx do
    %{character: character, beside: state} = ctx

    elsewhere = 931_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(elsewhere, 1, %{id: elsewhere, name: "Elsewhere"})
    on_exit(fn -> InstanceSupervisor.stop_instance(elsewhere, 1) end)

    # The same coordinates as beside the vendor, in a zone that does not have it.
    state = put_in(state.session_data.world_id, elsewhere)
    assert_too_far(VendorPurchaseHandler.handle(purchase(1, 1), state))
    assert gold(character) == 2_000
  end

  test "with no vendor opened Sell Junk is still passed over quietly", ctx do
    %{character: character, beside: state} = ctx
    item = junk(character, 0)
    Vendor.reset_session()

    assert {:ok, _} = VendorSellJunkHandler.handle(<<>>, at(state, @far))
    assert %{quantity: 2} = Inventory.get_item(character.id, item.id)
  end
end
