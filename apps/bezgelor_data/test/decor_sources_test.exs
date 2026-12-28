defmodule BezgelorData.DecorSourcesTest do
  @moduledoc """
  The two lists of `BezgelorData.DecorSources` against the client's tables: every item they give is decor (or, from a
  challenge or a bag, a dye collection) the client still knows, and every good of ours has a price.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{DecorSources, Housing, Store}

  @retired 0x4000
  @dye_collections [349, 450]
  @deckard 26_949
  @reputation 5

  defp item!(id) do
    {:ok, item} = Store.get(:items, id)
    item
  end

  defp live?(id), do: Bitwise.band(item!(id).flags || 0, @retired) == 0
  defp decor?(id), do: Housing.item_decor(id) != nil

  test "what creatures, content and matches give is live decor" do
    lists =
      [DecorSources.world(), DecorSources.matches()] ++
        Enum.map([24_486, 49_395, 17_163], &DecorSources.boss/1) ++
        Enum.map([419, 53, 173, 146, 158, 145, 161, 157, 595], &DecorSources.event/1)

    for %{items: items} <- lists, {id, weight} <- items do
      assert decor?(id) and live?(id), "item #{id}"
      assert weight > 0
    end
  end

  test "a challenge and a bag give live decor or a dye collection" do
    challenges = for id <- [631, 742, 1096], do: DecorSources.challenge(id).items
    bags = for id <- [31_477, 74_238], do: Enum.map(Store.decor_chest(id).contents, &elem(&1, 0))

    for id <- List.flatten([challenges, bags, DecorSources.home_challenge_items()]) do
      assert live?(id) and (decor?(id) or item!(id).type_id in @dye_collections), "item #{id}"
    end
  end

  test "a chance is a chance" do
    ratios =
      for id <- 1..100_000, list = DecorSources.boss(id) || DecorSources.event(id), do: list.ratio

    assert length(ratios) > 40
    assert Enum.all?([DecorSources.world().ratio | ratios], &(&1 > 0 and &1 <= 1.0))
  end

  test "every good is live decor, no vendor sells one twice, and a heading is a text of the client" do
    for %{goods: goods} = vendor <- DecorSources.vendors() do
      ids = Enum.map(goods, & &1.item_id)
      assert ids == Enum.uniq(ids), vendor.name
      assert Enum.all?(ids, &(decor?(&1) and live?(&1))), vendor.name

      for %{group: text_id} <- goods, do: assert({:ok, _} = BezgelorData.get_text(text_id))
    end
  end

  test "a reputation good asks for a standing the client has a row for" do
    ids =
      for %{provenance: "reference", goods: goods} <- DecorSources.vendors(),
          %{prerequisite_id: id} <- goods,
          uniq: true,
          do: id

    assert length(ids) > 20
    assert Enum.all?(ids, &reputation?/1)
  end

  # A row that asks for reputation, or for one of others that do.
  defp reputation?(id) do
    {:ok, row} = Store.get_prerequisite(id)

    case row.prerequisiteTypeId0 do
      @reputation -> true
      11 -> reputation?(row.objectId0) and reputation?(row.objectId1)
      _ -> false
    end
  end

  test "Vendor Deckard is a vendor with a stock of his own, under the client's decor categories" do
    assert {:ok, %{creature_id: @deckard}} = Store.get_vendor_by_creature(@deckard)
    assert {:ok, %{items: goods}} = Store.get_vendor_inventory_for_creature(@deckard)
    assert length(goods) > 600
    assert goods |> Enum.map(& &1.group) |> Enum.uniq() |> length() > 20
  end

  test "a list that is there already is only added to" do
    {:ok, own} =
      with {:ok, path} <- Store.vendor_inventory_source(),
           {:ok, records} <- Store.read_vendor_inventories(path),
           do:
             {:ok, Map.new(records, &{&1.creature_id, Enum.map(&1.items, fn i -> i.item_id end)})}

    for %{creature_id: id} <- DecorSources.vendors(), is_map_key(own, id) do
      {:ok, %{items: now}} = Store.get_vendor_inventory_for_creature(id)
      now = Enum.map(now, & &1.item_id)
      assert List.starts_with?(now, own[id])
      assert now == Enum.uniq(now)
    end
  end
end
