defmodule BezgelorWorld.BankRequestsTest do
  @moduledoc """
  Every message with which a player takes an item out of the bank, puts one in or uses one up there
  needs the bank open, from the client's bytes to what is stored: one rule for all of them
  (`BezgelorWorld.Bank.Access.check/2`).
  And the new stack of a split goes only where a move could put it.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Bank.Access

  alias BezgelorWorld.Handler.{
    AccountHandler,
    HousingHandler,
    ItemBankOperationHandler,
    ItemDeleteHandler,
    ItemMoveHandler,
    ItemSplitHandler,
    ItemUseHandler,
    NpcHandler,
    TradeskillHandler,
    VendorSellHandler
  }

  alias BezgelorWorld.{Housing, TestHelpers, Vendor}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # A stackable item, food (its use casts at once), gear a vendor buys, a satchel material, a decor
  # item, a dye.
  @stackable 987
  @food 18_059
  @gear 13_179
  @material 14_700
  @decor 15_083
  @dye 29_004

  @depositron 34_606
  @vendor 24_491
  @position {100.0, 0.0, 100.0}
  @away {200.0, 0.0, 100.0}

  # A free place in the bags (the next one is too), and one in the bank.
  @bag_slot 9
  @bank_slot 5

  @busy 0x02
  @not_valid_for_slot 0x1F

  # The client's id of its cast.
  @casting_id 77

  setup do
    {account, character} = account_with_character(%{level: 14})
    {:ok, _} = Housing.ensure_residence(character)

    world_id = 970_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    zone = {world_id, 1}

    open_vendor(zone, @position)
    {:ok, banker} = Instance.spawn_creature(zone, 1, @position)
    Instance.update_creature(zone, banker, &put_in(&1.entity.creature_id, @depositron))

    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character_name: character.name,
        character: character,
        in_world: true,
        entity_guid: EntityId.player(character.id),
        entity: %{position: @position},
        world_id: world_id,
        instance_id: 1
      }
    }

    {:ok, character: character, closed: state, open: open(state, banker), banker: banker}
  end

  # -- fixtures and messages ------------------------------------------------------------------

  # A vendor sells and buys within reach of its unit only (`BezgelorWorld.Interaction`).
  defp open_vendor(zone, position) do
    {:ok, unit} = Instance.spawn_creature(zone, 1, position)
    Instance.update_creature(zone, unit, &put_in(&1.entity.creature_id, @vendor))
    {:ok, _} = Vendor.open(@vendor, unit)
  end

  defp put_item(character, item_id, container, slot) do
    Repo.insert!(%InventoryItem{
      character_id: character.id,
      item_id: item_id,
      container_type: container,
      slot: slot,
      quantity: if(item_id in [@stackable, @food, @material], do: 12, else: 1),
      max_stack: 100
    })
  end

  defp place(w, {location, index}),
    do: w |> PacketWriter.write_bits(location, 9) |> PacketWriter.write_uint32(index)

  defp u64(w, value), do: PacketWriter.write_bits(w, value, 64)
  defp u32(w, value), do: PacketWriter.write_bits(w, value, 32)

  defp payload(fun),
    do: PacketWriter.new() |> fun.() |> PacketWriter.flush_bits() |> PacketWriter.to_binary()

  defp open(state, unit) do
    payload =
      payload(&(&1 |> PacketWriter.write_uint32(unit) |> PacketWriter.write_bits(0x42, 7)))

    case NpcHandler.handle(payload, state) do
      {:ok, state} -> state
      {:reply_multi_world_encrypted, _, state} -> state
    end
  end

  # The item each request is about, and the request for it as the client sends it.
  defp item_of(:sell), do: @gear
  defp item_of(:to_satchel), do: @material
  defp item_of(:to_crate), do: @decor
  defp item_of(:use_dye), do: @dye
  defp item_of(_), do: @stackable

  # Guid, the new stack's place in the bags, count.
  defp request(:split, item, _from, state) do
    payload = payload(&(&1 |> u64(item.id) |> place({1, @bag_slot + 1}) |> u32(4)))
    ItemSplitHandler.handle(payload, state)
  end

  defp request(:move, _item, from, state),
    do: ItemMoveHandler.handle(payload(&(&1 |> place(from) |> place({1, @bag_slot + 1}))), state)

  defp request(:delete, _item, from, state),
    do: ItemDeleteHandler.handle(payload(&place(&1, from)), state)

  defp request(:right_click, item, _from, state) do
    payload = payload(&(&1 |> u64(item.id) |> PacketWriter.write_bits(0, 1)))
    ItemBankOperationHandler.handle(payload, state)
  end

  defp request(:sell, _item, from, state),
    do: VendorSellHandler.handle(payload(&(&1 |> place(from) |> u32(1))), state)

  defp request(:to_satchel, item, _from, state) do
    payload = payload(&(&1 |> u64(item.id) |> u32(4)))
    TradeskillHandler.handle(:client_item_move_to_supply_satchel, payload, state)
  end

  defp request(:to_crate, item, _from, state),
    do:
      HousingHandler.handle(:client_housing_add_item_to_crate, payload(&u64(&1, item.id)), state)

  defp request(:use_dye, _item, from, state),
    do: AccountHandler.GenericUnlock.handle(payload(&place(&1, from)), state)

  # CastingId, the item's place, target unit, target place, position.
  defp use_item(from, state) do
    payload =
      payload(fn w ->
        w = w |> u32(@casting_id) |> place(from) |> u32(0) |> place({0, 0})
        Enum.reduce(1..3, w, fn _, w -> PacketWriter.write_float32(w, 0.0) end)
      end)

    ItemUseHandler.handle(payload, state)
  end

  defp errors({:ok, _state}), do: []

  defp errors({:reply_multi_world_encrypted, packets, _state}) do
    for {:server_item_error, <<_guid::little-64, code::little-32, _::binary>>} <- packets,
        do: code
  end

  # Where the character's items are: everything but the equipment.
  defp stored(character) do
    for %{container_type: container} = item when container != :equipped <-
          DbInventory.get_items(character.id),
        into: MapSet.new(),
        do: {item.id, item.item_id, container, item.slot, item.quantity}
  end

  # -- the rule ---------------------------------------------------------------------------------

  for kind <- [:split, :move, :delete, :right_click, :sell, :to_satchel, :to_crate, :use_dye] do
    describe "#{kind} of an item in the bank" do
      @describetag kind: kind

      test "is refused with the bank closed, and nothing changes", ctx do
        item = put_item(ctx.character, item_of(ctx.kind), :bank, @bank_slot)
        before = stored(ctx.character)

        assert [@busy] = errors(request(ctx.kind, item, {2, @bank_slot}, ctx.closed))
        assert stored(ctx.character) == before
      end

      test "is refused out of the banker's reach", ctx do
        item = put_item(ctx.character, item_of(ctx.kind), :bank, @bank_slot)
        before = stored(ctx.character)
        open = ctx.open
        away = put_in(open.session_data.entity.position, @away)
        # A sale is asked for its vendor first, so that one stands where the player is.
        open_vendor({open.session_data.world_id, 1}, @away)

        assert [@busy] = errors(request(ctx.kind, item, {2, @bank_slot}, away))
        assert stored(ctx.character) == before
      end

      test "goes through with the bank open", ctx do
        item = put_item(ctx.character, item_of(ctx.kind), :bank, @bank_slot)
        before = stored(ctx.character)

        assert [] = errors(request(ctx.kind, item, {2, @bank_slot}, ctx.open))
        refute stored(ctx.character) == before
      end
    end
  end

  for kind <- [:split, :move, :delete, :sell, :to_satchel, :to_crate, :use_dye] do
    @tag kind: kind
    test "#{kind} of an item in the bags needs no bank", ctx do
      item = put_item(ctx.character, item_of(ctx.kind), :bag, @bag_slot)
      before = stored(ctx.character)

      assert [] = errors(request(ctx.kind, item, {1, @bag_slot}, ctx.closed))
      refute stored(ctx.character) == before
    end
  end

  describe "using an item in the bank" do
    test "is refused with the bank closed or out of reach, and the client's cast ends", ctx do
      put_item(ctx.character, @food, :bank, @bank_slot)
      before = stored(ctx.character)
      open = ctx.open
      away = put_in(open.session_data.entity.position, @away)

      for state <- [ctx.closed, away] do
        assert {:reply_multi_world_encrypted, [{:server_spell_cast_result, answer}], _} =
                 use_item({2, @bank_slot}, state)

        # The client's cast, and no spell of ours: the item was not looked at.
        assert {:ok, @casting_id, reader} = PacketReader.read_uint32(PacketReader.new(answer))
        assert {:ok, 0, _} = PacketReader.read_bits(reader, 18)
        assert stored(ctx.character) == before
      end
    end

    test "uses it up with the bank open", ctx do
      put_item(ctx.character, @food, :bank, @bank_slot)
      session = ctx.open.session_data

      player = %Entity{
        guid: session.entity_guid,
        type: :player,
        name: ctx.character.name,
        level: 14,
        position: @position
      }

      character = Map.put(ctx.character, :appearance, nil)
      :ok = Instance.enter({session.world_id, 1}, player, character, self())

      assert {:ok, _} = use_item({2, @bank_slot}, ctx.open)

      TestHelpers.wait_until(fn ->
        Enum.any?(stored(ctx.character), &match?({_, @food, :bank, @bank_slot, 11}, &1))
      end)
    end
  end

  test "a stack in the bags cannot be split into a closed bank", ctx do
    item = put_item(ctx.character, @stackable, :bag, @bag_slot)
    before = stored(ctx.character)
    payload = payload(&(&1 |> u64(item.id) |> place({2, @bank_slot}) |> u32(4)))

    assert [@busy] = errors(ItemSplitHandler.handle(payload, ctx.closed))
    assert stored(ctx.character) == before

    assert [] = errors(ItemSplitHandler.handle(payload, ctx.open))
    refute stored(ctx.character) == before
  end

  for {place, slot} <- [{"a weapon slot", 16}, {"a bag slot", 17}, {"a bank bag slot", 21}] do
    @tag slot: slot
    test "a stack cannot be split into #{place}, as it cannot be moved there", ctx do
      DbInventory.get_items(ctx.character.id)
      |> Enum.filter(&(&1.container_type == :equipped))
      |> Enum.each(&Repo.delete!/1)

      item = put_item(ctx.character, @stackable, :bag, @bag_slot)
      move = payload(&(&1 |> place({1, @bag_slot}) |> place({0, ctx.slot})))
      split = payload(&(&1 |> u64(item.id) |> place({0, ctx.slot}) |> u32(4)))

      assert [@not_valid_for_slot] = errors(ItemMoveHandler.handle(move, ctx.open))
      assert [@not_valid_for_slot] = errors(ItemSplitHandler.handle(split, ctx.open))

      assert [%{id: id, container_type: :bag, slot: @bag_slot, quantity: 12}] =
               DbInventory.get_items(ctx.character.id)

      assert id == item.id
    end
  end

  test "a place may be a message's or the inventory item itself, and no item touches nothing" do
    session = %{character_id: 1, character_name: "Nobody"}

    assert {:error, :player_busy} = Access.check(session, [%{location: 2, index: 0}])
    assert {:error, :player_busy} = Access.check(session, [%{location: 0, index: 21}])
    assert {:error, :player_busy} = Access.check(session, [nil, %{location: 2, bag_index: 0}])
    assert :ok = Access.check(session, [nil, %{location: 1, index: 3}])
  end
end
