defmodule BezgelorWorld.Handler.ItemMoveHandler do
  @moduledoc """
  ClientItemMove (0x0182), NexusForever `ClientItemMoveHandler`: the item at
  `From` must exist; `Inventory.CanMoveItem` failing sends ServerItemError
  with the item's guid, otherwise `Inventory.ItemMove`.

  A move into or out of the bank, or into a bank bag slot, also needs the bank
  open and the slot unlocked (`BezgelorWorld.Bank.Access.check/2`): otherwise
  ServerItemError, and the client puts the item back.

  An item about to be worn is also put to the enabled server modules (`BezgelorWorld.ModuleChecks.equip/3`): the one
  that is moved onto the equipment, or the one a worn item is dragged onto and which would take its place. A refusal
  is ServerItemError and a line of chat with the reason. Bags are not asked about.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.{ClientItemMove, ServerItemError}
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.{Inventory, ModuleChecks}

  @equipped 0

  @impl true
  def handle(payload, state) do
    case ClientItemMove.read(PacketReader.new(payload)) do
      {:ok, %ClientItemMove{from: from, to: to}, _reader} ->
        gate = Access.check(state.session_data, [from, to])

        InventoryHandler.run(
          state,
          "ClientItemMove",
          &move(&1, from, to, gate, wearer(state.session_data))
        )

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "The character of a session, as the modules' checks are told of it."
  @spec wearer(map()) :: map()
  def wearer(session) do
    %{
      id: session[:character_id],
      name: session[:character_name],
      level: Map.get(session[:character] || %{}, :level)
    }
  end

  @doc false
  def move(model, from, to, gate \\ :ok, wearer \\ nil) do
    case Inventory.get_item(model, from.location, from.bag_index) do
      nil ->
        {:ignore, {:no_item, from}}

      item ->
        with :ok <- gate,
             nil <- Inventory.can_move_item(model, item, to.location, to.bag_index),
             :ok <- may_wear(model, item, to, wearer) do
          {:ok, Inventory.move(model, item, {to.location, to.bag_index})}
        else
          {:deny, text} -> {:error, not_worn(item.id, text)}
          {:error, error} -> {:error, %ServerItemError{item_guid: item.id, error_code: error}}
          error -> {:error, %ServerItemError{item_guid: item.id, error_code: error}}
        end
    end
  end

  @doc "The answer to an item a module does not let the player wear."
  @spec not_worn(non_neg_integer(), String.t()) :: [struct()]
  def not_worn(guid, text),
    do: [
      %ServerItemError{item_guid: guid, error_code: :item_not_valid_for_slot},
      ServerChat.system(text)
    ]

  # No wearer: a move that never puts anything on (the bank's).
  defp may_wear(_model, _item, _to, nil), do: :ok

  defp may_wear(model, item, to, wearer) do
    case put_on(model, item, to) do
      {worn, slot} -> ModuleChecks.equip(wearer, worn, slot)
      nil -> :ok
    end
  end

  # What would be worn that is not worn now, and where. Changing the slot of a worn item puts on nothing new.
  defp put_on(_model, %{location: @equipped}, %{location: @equipped}), do: nil
  defp put_on(_model, %{info: %{bag?: true}}, _to), do: nil
  defp put_on(_model, item, %{location: @equipped, bag_index: slot}), do: {item, slot}

  defp put_on(model, %{location: @equipped, index: slot}, to) do
    case Inventory.get_item(model, to.location, to.bag_index) do
      %{info: %{bag?: false}} = swapped -> {swapped, slot}
      _ -> nil
    end
  end

  defp put_on(_model, _item, _to), do: nil
end
