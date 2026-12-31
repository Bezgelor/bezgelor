defmodule BezgelorWorld.VendorGenesisKeyTest do
  @moduledoc """
  The first Genesis Keys (42222, 42223) are not sold: retail took the key off the Elder Gem vendors on
  30 March 2016, and quests 10498 and 10499 give the later one (83766, 83765). The archived pages of the
  four vendors are older than that change.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Vendor

  @first_keys [42_222, 42_223]
  @later_keys [83_765, 83_766]
  # Merchant Gigax and Supplier Prophex (Illium), Merchant Viktosak and Supplier Bohdana (Thayd), with the
  # number of items their page lists.
  @elder_gem_vendors %{55_030 => 168, 70_008 => 38, 55_031 => 168, 70_007 => 38}

  test "no vendor sells a Genesis Key, in the stock or in the generated records" do
    for vendor <- Store.get_all_vendors(), {:ok, %{items: items}} <- [Vendor.stock(vendor.creature_id)] do
      sold = for %{item_id: id} <- items, id in (@first_keys ++ @later_keys), do: id
      assert sold == [], "vendor #{vendor.creature_id} sells #{inspect(sold)}"
    end

    for record <- stock_records(), item <- record["items"], do: refute(item["item_id"] in @first_keys)
  end

  # (the pattern: `BezgelorWorld.VendorUnopenedBagsTest`)
  test "the four Elder Gem vendors lost only the key and the Corrupted Primal Pattern, and their basis says why" do
    for record <- stock_records(), listed = @elder_gem_vendors[record["creature_id"]] do
      assert length(record["items"]) == listed - 2
      assert record["basis"] =~ "the patch notes of 30 March 2016"
      assert record["provenance"] == "reference"
      record["creature_id"]
    end
    |> then(&assert length(&1) == 4)
  end

  test "the client marks the first keys as deprecated, and the later ones not" do
    deprecated? = fn id ->
      {:ok, item} = Store.get(:items, id)
      Bitwise.band(item.flags, 0x4000) != 0
    end

    assert Enum.all?(@first_keys, deprecated?)
    refute Enum.any?(@later_keys, deprecated?)
  end

  defp stock_records do
    :bezgelor_data
    |> Application.app_dir("priv/data/vendor_stock.json")
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("vendor_stock")
  end
end
