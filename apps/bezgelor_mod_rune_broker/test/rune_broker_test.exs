defmodule BezgelorMod.RuneBrokerTest do
  use ExUnit.Case, async: true

  alias Bezgelor.Hooks.VendorStock
  alias BezgelorData.{Runes, Store}
  alias BezgelorMod.RuneBroker, as: Mod

  defp settings(overrides \\ %{}),
    do: Map.merge(Bezgelor.Module.Settings.defaults(Mod.settings()), Map.new(overrides))

  defp stock(creature_id, items \\ []), do: %VendorStock{creature_id: creature_id, items: items}
  defp run(payload, s), do: Mod.filter(:vendor_stock, payload, %{settings: s})
  defp ids(%VendorStock{items: items}), do: Enum.map(items, & &1.item_id)

  defp elements(id), do: Runes.rune_elements(id)
  defp level(id), do: elem(Store.get(:items, id), 1).required_level

  test "it filters the vendor_stock hook" do
    assert Mod.hooks() == [filter: [vendor_stock: 50]]
  end

  test "a vendor that is not listed is left as it is" do
    p = stock(5, [%{index: 1, item_id: 10, category_index: 0}])
    assert run(p, settings(vendors: "6,7")) == p
    assert run(p, settings()) == p
  end

  test "a listed vendor keeps its own items and gains runes, every one of them a rune" do
    own = [%{index: 1, item_id: 10, category_index: 0}]
    out = run(stock(6, own), settings(vendors: "6"))
    assert hd(out.items) == hd(own)
    added = tl(ids(out))
    assert added != []
    assert Enum.all?(added, &(elements(&1) != nil))
    assert length(added) == length(Enum.uniq(added))
  end

  test "the level band, the elements and the cap narrow the runes" do
    out =
      run(
        stock(6),
        settings(vendors: "6", min_level: 20, max_level: 30, elements: "fire", max_items: 5)
      )

    added = ids(out)
    assert added != [] and length(added) <= 5

    for id <- added do
      assert level(id) in 20..30
      assert 4 in elements(id)
    end
  end

  test "a rune the vendor already offers is not added twice" do
    first = hd(ids(run(stock(6), settings(vendors: "6"))))
    out = run(stock(6, [%{index: 1, item_id: first, category_index: 0}]), settings(vendors: "6"))
    assert Enum.count(ids(out), &(&1 == first)) == 1
  end

  test "an element it does not know adds nothing" do
    assert ids(run(stock(6), settings(vendors: "6", elements: "mud"))) == []
  end
end
