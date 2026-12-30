defmodule BezgelorWorld.InventoryOneStepTest do
  @moduledoc """
  Several changes of the bags stored in one step (`Inventory.commit/2`): the client is told of a new stack once, as the
  step leaves it, whatever happened to the stack in between.
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerItemAdd, ServerItemStackCountUpdate}
  alias BezgelorWorld.Inventory

  # Iron Chunk: a crafting material, which stacks.
  @iron 81_821

  setup do
    {_account, character} = account_with_character()
    {:ok, cid: character.id}
  end

  defp commit!(model) do
    {:ok, packets} = Inventory.commit(model)
    for %module{} = packet <- packets, do: {:ok, _} = module.write(packet, PacketWriter.new())
    packets
  end

  defp stacks(cid),
    do:
      for(
        row <- BezgelorDb.Inventory.get_items(cid),
        row.item_id == @iron,
        do: {row.id, row.quantity}
      )

  test "the same item given twice is one new stack of both", %{cid: cid} do
    {:ok, model} = Inventory.create(Inventory.load(cid), @iron, 3, :quest)
    {:ok, model} = Inventory.create(model, @iron, 4, :quest)

    assert [%ServerItemAdd{guid: guid, stack_count: 7}] = commit!(model)
    assert stacks(cid) == [{guid, 7}]
  end

  test "a stack that was there before is told its new count", %{cid: cid} do
    {:ok, model} = Inventory.create(Inventory.load(cid), @iron, 3, :quest)
    assert [%ServerItemAdd{guid: guid}] = commit!(model)

    {:ok, model} = Inventory.create(Inventory.load(cid), @iron, 1, :quest)
    {:ok, model} = Inventory.create(model, @iron, 1, :quest)

    assert %ServerItemStackCountUpdate{guid: ^guid, stack_count: 5} = List.last(commit!(model))
    assert stacks(cid) == [{guid, 5}]
  end

  test "a stack made and used up in the same step is not told", %{cid: cid} do
    {:ok, model} = Inventory.create(Inventory.load(cid), @iron, 3, :quest)

    assert commit!(Inventory.remove_count(model, @iron, 3, :quest)) == []
    assert stacks(cid) == []
  end
end
