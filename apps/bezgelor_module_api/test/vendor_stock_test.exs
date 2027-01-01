defmodule Bezgelor.Hooks.VendorStockTest do
  use ExUnit.Case, async: true

  alias Bezgelor.Hooks.VendorStock

  test "sanitize keeps entries with a positive integer item id and drops the rest" do
    p = %VendorStock{
      creature_id: 1,
      items: [
        %{item_id: 5, index: 1, category_index: 0},
        %{item_id: "6"},
        %{item_id: 0},
        %{item_id: 7},
        :junk,
        %{}
      ]
    }

    assert [%{item_id: 5}, %{item_id: 7}] = VendorStock.sanitize(p).items
  end

  test "sanitize turns a list that is not a list into an empty shop" do
    assert %{items: []} = VendorStock.sanitize(%VendorStock{creature_id: 1, items: :nope})
  end
end
