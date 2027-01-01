defmodule BezgelorWorld.Handler.ItemBankOperationHandler do
  @moduledoc """
  ClientItemBankOperation (0x00B6): the client's right-click on an item while
  the bank is open (`Msg_00b6_Unk_pack`, `Guid u64, ToBank bit`). The client sends no slot, so the server
  picks one: an item in the bank (or in a bank bag slot) goes to the bags, any
  other item in the bags goes to the bank. An existing stack of the same item
  with room is filled first, otherwise the first free slot is used; with none
  the answer is ServerItemError `item_inventory_full`.

  The direction comes from where the item is, not from the bit: the bit is
  ignored, so a client that sends it the other way round still moves the item
  out of the bank. Equipped items other than bank bags are left alone.

  The move is an ordinary `ClientItemMove` and goes through the same checks,
  including the open-bank gate (`BezgelorWorld.Bank.Access.check/2`).
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ClientItemBankOperation, ServerItemError}
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Handler.{InventoryHandler, ItemMoveHandler}
  alias BezgelorWorld.Inventory

  @equipped 0
  @bags 1
  @bank 2
  @bank_bag_slots 21..30

  @impl true
  def handle(payload, state) do
    case ClientItemBankOperation.read(PacketReader.new(payload)) do
      {:ok, %ClientItemBankOperation{guid: guid}, _reader} ->
        gate = fn locations -> Access.check(state.session_data, locations) end
        InventoryHandler.run(state, "ClientItemBankOperation", &operate(&1, guid, gate))

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Move the item `guid` across the bank boundary. `gate` is `:ok`, an
  `{:error, atom}` or a function from `[from, to]` to one of those.
  """
  def operate(model, guid, gate \\ :ok) do
    case Inventory.get_item_by_guid(model, guid) do
      nil ->
        {:ignore, {:no_item, guid}}

      item ->
        case target_location(item) do
          nil ->
            {:ignore, {:not_a_bank_move, item.location, item.index}}

          location ->
            case destination(model, item, location) do
              nil ->
                {:error, %ServerItemError{item_guid: item.id, error_code: :item_inventory_full}}

              index ->
                from = %{location: item.location, bag_index: item.index}
                to = %{location: location, bag_index: index}
                ItemMoveHandler.move(model, from, to, run_gate(gate, [from, to]))
            end
        end
    end
  end

  # Out of the bank, or out of a bank bag slot, to the bags; any bag item into the bank.
  defp target_location(%{location: @bank}), do: @bags
  defp target_location(%{location: @bags}), do: @bank

  defp target_location(%{location: @equipped, index: index}) when index in @bank_bag_slots,
    do: @bags

  defp target_location(_item), do: nil

  # A stack of the same item with room, else the first free slot.
  defp destination(model, item, location) do
    stack_with_room(model, item, location) || Inventory.first_free(model, location)
  end

  defp stack_with_room(_model, %{info: %{stackable?: false}}, _location), do: nil

  defp stack_with_room(model, item, location) do
    model.bags[location].items
    |> Map.values()
    |> Enum.filter(&(Inventory.stack_merge?(item, &1) and &1.quantity < &1.info.max_stack))
    |> Enum.min_by(& &1.index, fn -> nil end)
    |> case do
      nil -> nil
      stack -> stack.index
    end
  end

  defp run_gate(gate, locations) when is_function(gate, 1), do: gate.(locations)
  defp run_gate(gate, _locations), do: gate
end
