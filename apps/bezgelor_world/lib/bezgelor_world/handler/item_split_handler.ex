defmodule BezgelorWorld.Handler.ItemSplitHandler do
  @moduledoc """
  ClientItemSplit (0x017D), NexusForever `ClientItemSplitHandler` ->
  `Inventory.ItemSplit`: ServerItemAdd for the new stack (NoReason), then
  ServerItemStackCountUpdate for the source. A place the item could not be moved to
  is refused like the move, with ServerItemError; other invalid requests are ignored,
  as NexusForever's InvalidPacketValueException.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientItemSplit
  alias BezgelorProtocol.Packets.World.ServerItemError
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Inventory

  @impl true
  def handle(payload, state) do
    case ClientItemSplit.read(PacketReader.new(payload)) do
      {:ok, %ClientItemSplit{} = split, _reader} ->
        InventoryHandler.run(state, "ClientItemSplit", fn model ->
          # The place of the stack, in the bags or in the bank.
          source = Inventory.get_item_by_guid(model, split.guid)

          with :ok <- Access.check(state.session_data, [source, split.location]),
               {:ok, model} <-
                 Inventory.split(
                   model,
                   split.guid,
                   {split.location.location, split.location.bag_index},
                   split.count
                 ) do
            {:ok, model}
          else
            {:error, reason} when reason in [:player_busy, :item_not_valid_for_slot] ->
              {:error, %ServerItemError{item_guid: split.guid, error_code: reason}}

            {:error, reason} ->
              {:ignore, reason}
          end
        end)

      {:error, reason} ->
        {:error, reason}
    end
  end
end
