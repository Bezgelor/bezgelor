defmodule BezgelorWorld.Handler.ItemSplitHandler do
  @moduledoc """
  ClientItemSplit (0x017D), NexusForever `ClientItemSplitHandler` ->
  `Inventory.ItemSplit`: ServerItemAdd for the new stack (NoReason), then
  ServerItemStackCountUpdate for the source. Invalid requests are ignored, as
  NexusForever's InvalidPacketValueException.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientItemSplit
  alias BezgelorProtocol.Packets.World.ServerItemError
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Handler.{InventoryHandler, ItemMoveHandler}
  alias BezgelorWorld.{Inventory, ModuleChecks}

  @impl true
  def handle(payload, state) do
    case ClientItemSplit.read(PacketReader.new(payload)) do
      {:ok, %ClientItemSplit{} = split, _reader} ->
        gate = Access.check(state.session_data, [split.location])

        InventoryHandler.run(state, "ClientItemSplit", fn model ->
          with :ok <- gate,
               :ok <- may_wear(model, split, state.session_data),
               {:ok, model} <-
                 Inventory.split(
                   model,
                   split.guid,
                   {split.location.location, split.location.bag_index},
                   split.count
                 ) do
            {:ok, model}
          else
            {:deny, text} ->
              {:error, ItemMoveHandler.not_worn(split.guid, text)}

            {:error, :item_not_valid_for_slot} ->
              {:error, %ServerItemError{item_guid: split.guid, error_code: :item_not_valid_for_slot}}

            {:error, reason} ->
              {:ignore, reason}
          end
        end)

      {:error, reason} ->
        {:error, reason}
    end
  end

  # A stack split onto the equipment is worn as well (equipment is container 0).
  defp may_wear(model, %{location: %{location: 0, bag_index: slot}} = split, session) do
    case Inventory.get_item_by_guid(model, split.guid) do
      nil -> :ok
      item -> session |> ItemMoveHandler.wearer() |> ModuleChecks.equip(item, slot)
    end
  end

  defp may_wear(_model, _split, _session), do: :ok
end
