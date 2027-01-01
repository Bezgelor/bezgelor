defmodule BezgelorWorld.Repair do
  @moduledoc """
  Repairing items at a vendor (not in NexusForever, which has the message and
  the `ItemNeedsRepair` error but no handler). Pure operations on an inventory
  model, run by `BezgelorWorld.Handler.RepairHandler` through
  `BezgelorWorld.Handler.InventoryHandler.run/4`.

  What can be repaired: the player's durable items (Armor and Weapon) that are
  damaged, equipped or in the bags. A repair restores 100%, costs
  `BezgelorWorld.Durability.repair_cost/1` per item in credits (one charge for
  all, as the client's `GameLib.GetRepairAllCost()`), and answers a
  ServerItemDurabilityUpdate per item and a ServerRepairCompleted, which is
  what the Vendor window's repair banner waits for.

  Refusals (nothing changes):

    * nothing to repair (the whole request, or the named item undamaged / not
      durable / not the player's): ignored with a log line;
    * not enough credits: ServerItemError `VendorNotEnoughCash`.
  """

  alias BezgelorProtocol.Packets.World.{ServerItemError, ServerRepairCompleted}
  alias BezgelorWorld.{Durability, Inventory}

  @credits 1
  @equipped 0
  @bag 1

  @type result ::
          {:ok, Inventory.t(), [{pos_integer(), integer()}], [struct()]}
          | {:error, struct()}
          | {:ignore, term()}

  @doc "Items of the model that can be repaired now (damaged, durable, equipped or in the bags)."
  @spec repairable(Inventory.t()) :: [map()]
  def repairable(model) do
    model
    |> Inventory.items()
    |> Enum.filter(&(&1.location in [@equipped, @bag] and damaged?(&1)))
    |> Enum.sort_by(&{&1.location, &1.index})
  end

  @doc "What repairing everything would cost."
  @spec repair_all_cost(Inventory.t()) :: non_neg_integer()
  def repair_all_cost(model), do: model |> repairable() |> Enum.map(&cost/1) |> Enum.sum()

  @doc """
  Repair the item with database id `item_guid`, or everything when it is 0,
  paying from `money` (`%{currency_type_id => amount}`).
  """
  @spec repair(Inventory.t(), map(), non_neg_integer()) :: result()
  def repair(model, money, 0), do: run(model, money, repairable(model))

  def repair(model, money, item_guid) do
    case Inventory.get_item_by_guid(model, item_guid) do
      %{location: location} = item when location in [@equipped, @bag] ->
        if damaged?(item),
          do: run(model, money, [item]),
          else: {:ignore, {:nothing_to_repair, item_guid}}

      _ ->
        {:ignore, {:no_item, item_guid}}
    end
  end

  @doc """
  Repair everything for free (an admin action): the model and the packets, or
  `{:ignore, :nothing_to_repair}`.
  """
  @spec repair_free(Inventory.t()) :: {:ok, Inventory.t(), [struct()]} | {:ignore, atom()}
  def repair_free(model) do
    case repairable(model) do
      [] ->
        {:ignore, :nothing_to_repair}

      items ->
        model = Enum.reduce(items, model, &Inventory.set_durability(&2, &1, 100))
        {:ok, model, [%ServerRepairCompleted{}]}
    end
  end

  defp run(_model, _money, []), do: {:ignore, :nothing_to_repair}

  defp run(model, money, items) do
    cost = items |> Enum.map(&cost/1) |> Enum.sum()

    if Map.get(money, @credits, 0) < cost do
      {:error, %ServerItemError{item_guid: 0, error_code: :vendor_not_enough_cash}}
    else
      model = Enum.reduce(items, model, &Inventory.set_durability(&2, &1, 100))
      deltas = if cost > 0, do: [{@credits, -cost}], else: []
      {:ok, model, deltas, [%ServerRepairCompleted{}]}
    end
  end

  defp damaged?(%{item_id: item_id, stored: stored}),
    do: Durability.durable?(item_id) and Durability.percent(stored) < 100

  defp cost(%{item_id: item_id, stored: stored}),
    do: Durability.repair_cost(Map.put(stored, :item_id, item_id))
end
