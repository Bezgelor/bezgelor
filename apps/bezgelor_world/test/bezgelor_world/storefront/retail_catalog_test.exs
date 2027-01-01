defmodule BezgelorWorld.Storefront.RetailCatalogTest do
  @moduledoc "The store's catalog as retail sold it (`priv/data/store_catalog.json`, `Catalog.build_retail/1`)."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Storefront.Catalog

  setup_all do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/store_catalog.json")
    {:ok, catalog: path |> File.read!() |> Jason.decode!() |> Catalog.build_retail()}
  end

  test "the retail categories, under the client's root 26, with Featured hidden from the navigation", %{catalog: c} do
    ids = MapSet.new(c.categories, & &1.id)
    # StoreLink: Pets 78, Mounts 31, Dyes 39, Signature Packs 206; Featured 76; Beginner Basics 212.
    for id <- [78, 31, 39, 206, 76, 212], do: assert(id in ids)
    assert Enum.all?(c.categories, &(&1.parent_id == 26 or &1.parent_id in ids))
    refute Enum.find(c.categories, &(&1.id == 76)).visible
  end

  test "every offer is listed in a known category and sells account items", %{catalog: c} do
    ids = MapSet.new(c.categories, & &1.id)

    for o <- Map.values(c.offers) do
      assert o.group.categories != [] and Enum.all?(o.group.categories, fn {cat, _} -> cat in ids end)
      assert o.items != [] and Enum.all?(o.items, &(&1.account_item_id > 0 and &1.amount > 0))
    end

    assert map_size(c.offers) == 480
  end

  test "Title: Smart Shopper is in Beginner Basics for 1 Omnibit and no Protobucks (Learning to Shop)", %{catalog: c} do
    offer = c.offers[2278]
    assert offer.name == "Title: Smart Shopper"
    assert offer.alternative_price == 1 and offer.premium_price == nil
    assert {212, _} = List.keyfind(offer.group.categories, 212, 0)
  end

  test "a discounted bundle costs its sale price, the list price shown beside it", %{catalog: c} do
    offer = c.offers[2140]
    assert offer.premium_price == 1590 and offer.list_premium_price == 2560
    assert {2, discount} = offer.discounts[11]
    assert_in_delta discount, 37.891, 0.01
  end

  test "the Housewarming Party Bundle is sold for Protobucks and for Omnibits, each marked down by 25.1 %", %{catalog: c} do
    offer = c.offers[2572]
    assert offer.name == "Housewarming Party Bundle"
    assert offer.premium_price == 1190 and offer.alternative_price == 595
    assert {2, protobucks} = offer.discounts[11]
    assert {2, omnibits} = offer.discounts[6]
    assert_in_delta protobucks, 25.1, 0.01
    assert_in_delta omnibits, 25.1, 0.01
  end

  test "a group of several offers keeps them together (the Fortune Coin packs)", %{catalog: c} do
    packs = for o <- Map.values(c.offers), o.group.id == 1533, do: o.id
    assert 1534 in packs and 1535 in packs
  end
end
