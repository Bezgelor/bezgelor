defmodule BezgelorWorld.VendorStockRowsTest do
  @moduledoc """
  What one purchase hands over is worth no more to a vendor than its price, in the same currency, at any vendor.
  A purchase costs the price once and gives the item's purchase stack count; each unit has its vendor value.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.{Durability, Vendor}

  # [{vendor creature id, item id}] over the stock lists and the captured vendor.
  defp offered do
    from_lists =
      for vendor <- Store.get_all_vendors(),
          {:ok, shop} <- [Vendor.stock(vendor.creature_id)],
          entry <- shop.items,
          do: {vendor.creature_id, entry.item_id}

    captured =
      for vendor <- Store.get_all_vendors(),
          {:ok, %{items: items}} <- [Store.get_entity_vendor(vendor.creature_id)],
          entry <- items,
          do: {vendor.creature_id, entry.item_id}

    Enum.uniq(from_lists ++ captured)
  end

  # What the stack of one purchase is worth to a vendor, in credits (or any currency), per currency.
  defp stack_value(item_id) do
    stack = Vendor.buy_stack_count(item_id)

    for {type, amount} <- Vendor.sell_price(item_id), type != 0 and amount > 0, reduce: %{} do
      acc ->
        unit =
          if type == 1,
            do: Durability.sell_price(item_id, amount, 1.0, 100),
            else: amount

        Map.update(acc, type, unit * stack, &(&1 + unit * stack))
    end
  end

  defp cost(item_id) do
    for {type, amount} <- Vendor.buy_price(item_id), type != 0, reduce: %{} do
      acc -> Map.update(acc, type, amount, &(&1 + amount))
    end
  end

  test "no vendor offers an item whose stack is worth more than its price" do
    pairs = offered()
    assert length(pairs) > 1_000

    out_of_line =
      pairs
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()
      |> Enum.filter(fn item_id ->
        cost = cost(item_id)

        Enum.any?(stack_value(item_id), fn {type, got} ->
          paid = Map.get(cost, type, 0)
          paid > 0 and got > paid
        end)
      end)
      |> Enum.sort()

    assert out_of_line == []
  end
end
