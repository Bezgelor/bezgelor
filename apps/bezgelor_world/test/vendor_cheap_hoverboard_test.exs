defmodule BezgelorWorld.VendorCheapHoverboardTest do
  @moduledoc """
  Issue #1432: Hoverboard (Flux) 19183 had no client price, so the server sold it for about 20s 98c while the
  client sells its twin 49468 for 10g. Both activate the same spell (53790), so no vendor sells 19183 any more
  and both capitals still sell 49468 at the client's price. A character that already owns 19183 keeps it, and
  can sell it and buy it back.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.{Inventory, Vendor}

  @cheap 19_183
  @flux 49_468
  # Velocitus (Illium) and Shopkeeper Vic (Thayd): the two vendors that sold 19183
  @capital_vendors [40_654, 6_520]
  # Supply Officer Mazzu: any open vendor will do for selling and buying back
  @mazzu 24_491

  defp model(items) do
    Inventory.new(
      1,
      for {id, item_id, slot, qty} <- items do
        %{
          id: id,
          item_id: item_id,
          container_type: :bag,
          slot: slot,
          quantity: qty,
          max_stack: 1,
          durability: 100,
          bound: false
        }
      end
    )
  end

  test "both items give the same mount: one spell, one prerequisite" do
    for item <- [@cheap, @flux] do
      assert %{spell4IdOnActivate: 53_790, prerequisiteIdGeneric00: 38_413} =
               Store.get_item_special(item)
    end
  end

  test "no vendor sells 19183, in the stock or in the generated records" do
    for vendor <- Store.get_all_vendors() do
      case Vendor.stock(vendor.creature_id) do
        {:ok, %{items: items}} ->
          refute @cheap in Enum.map(items, & &1.item_id),
                 "vendor #{vendor.creature_id} sells 19183"

        _ ->
          :ok
      end
    end

    for record <- stock_records(),
        do: refute(@cheap in Enum.map(record["items"], & &1["item_id"]))
  end

  test "both capital vendors still sell 49468, at the client's 10g" do
    for creature <- @capital_vendors do
      assert {:ok, %{items: items}} = Vendor.stock(creature)
      assert @flux in Enum.map(items, & &1.item_id), "vendor #{creature} does not sell 49468"
    end

    assert [{1, 100_000}, {0, 0}] = Vendor.buy_price(@flux)
  end

  test "the vendors that lost 19183 say so in their basis" do
    lost = Enum.filter(stock_records(), &(&1["creature_id"] in @capital_vendors))
    assert length(lost) == 2

    for record <- lost do
      assert record["basis"] =~ "19183 is not sold"
      assert record["provenance"] == "reference"
    end
  end

  test "a character that owns 19183 can still sell it, and buy it back" do
    {:ok, _} = Vendor.open(@mazzu, 77)

    assert {:ok, after_sale, [{1, paid}], [%{item: item}]} =
             Vendor.sell(model([{5, @cheap, 2, 1}]), %{location: 1, bag_index: 2}, 1)

    assert paid >= 1
    assert %{unique_id: 1, item_id: @cheap, quantity: 1} = item
    assert after_sale.packets != []

    assert {:ok, bought, [{1, cost}], [_removed]} =
             Vendor.buyback(model([]), %{1 => 1_000_000}, 1)

    assert cost == -paid
    assert [{:item_add, _, :no_reason}] = bought.packets
  end

  defp stock_records do
    :bezgelor_data
    |> Application.app_dir("priv/data/vendor_stock.json")
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("vendor_stock")
  end
end
