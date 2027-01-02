defmodule BezgelorWorld.Handler.ItemDeleteHandler do
  @moduledoc """
  ClientItemDelete (0x0149), NexusForever `ClientItemDeleteHandler` ->
  `Inventory.ItemDelete(From)`: ServerItemDelete with reason Loot
  (NexusForever's default). A missing item is ignored; an equipped bag whose
  items fit nowhere else is refused with ItemBagMustBeEmpty.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientItemDelete
  alias BezgelorProtocol.Packets.World.ServerItemError
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Inventory

  @impl true
  def handle(payload, state) do
    case ClientItemDelete.read(PacketReader.new(payload)) do
      {:ok, %ClientItemDelete{from: from}, _reader} ->
        gate = Access.check(state.session_data, [from])

        InventoryHandler.run(state, "ClientItemDelete", fn model ->
          with :ok <- gate,
               {:ok, model} <- Inventory.delete(model, {from.location, from.bag_index}) do
            {:ok, model}
          else
            {:error, reason} when reason in [:player_busy, :item_not_valid_for_slot] ->
              {:error, %ServerItemError{item_guid: 0, error_code: reason}}

            {:error, :item_bag_must_be_empty} ->
              bag = Inventory.get_item(model, from.location, from.bag_index)
              {:error, %ServerItemError{item_guid: bag.id, error_code: :item_bag_must_be_empty}}

            {:error, reason} ->
              {:ignore, reason}
          end
        end)

      {:error, reason} ->
        {:error, reason}
    end
  end
end
