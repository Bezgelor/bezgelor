defmodule BezgelorWorld.Items.LogoutItems do
  @moduledoc """
  Items that are gone after a logout: Item2 flag 0x40, which the client reads in `Item:IsDestroyOnLogout()`
  (the Soldier's grenades and tech weapons, the Settler's tech totems and depot gadgets).

  They are taken at the next login (`BezgelorProtocol.MapEntry`), before the items are read, so a
  connection that was cut counts as a logout too. A change of world is none.
  """

  import Bitwise, only: [band: 2]

  alias BezgelorData.Store
  alias BezgelorWorld.Inventory

  require Logger

  # ItemFlags.DestroyOnLogout
  @destroy_on_logout 0x40

  @doc "Is Item2 `item_id` destroyed when its owner logs out?"
  @spec destroyed?(non_neg_integer()) :: boolean()
  def destroyed?(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> band(Map.get(item, :flags) || 0, @destroy_on_logout) != 0
      :error -> false
    end
  end

  @doc "Takes these items from the character's bags, equipment and bank."
  @spec clear(integer()) :: :ok
  def clear(character_id) do
    model = Inventory.load(character_id)

    case for(i <- Inventory.items(model), destroyed?(i.item_id), do: i) do
      [] -> :ok
      items -> delete(model, items)
    end
  rescue
    error ->
      Logger.error("Items of the last session not taken: #{Exception.message(error)}",
        character_id: character_id
      )

      :ok
  end

  defp delete(model, items) do
    model =
      Enum.reduce(items, model, fn item, model ->
        {:ok, model} = Inventory.delete(model, {item.location, item.index})
        model
      end)

    with {:error, reason} <- Inventory.commit(model, reason: :logout) do
      Logger.error("Items of the last session not taken: #{inspect(reason)}",
        character_id: model.character_id
      )
    end

    :ok
  end
end
