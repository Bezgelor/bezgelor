defmodule BezgelorData.DecorSourcesTest do
  @moduledoc """
  The two lists of `BezgelorData.DecorSources` against the client's tables: every item they give is decor (or, from a
  challenge or a bag, a dye collection), a FABkit or an item that unlocks a plug or a remodel option, one the client
  still knows, and every good of ours has a price.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{DecorSources, Housing, Store}

  @retired 0x4000
  @dye_collections [349, 450]
  @deckard 26_949
  @reputation 5
  @fabkit 164
  # The achievement type "You consumed ...", and the Boom-Box
  @consumed 80
  @boom_box 44_359

  defp item!(id) do
    {:ok, item} = Store.get(:items, id)
    item
  end

  defp live?(id), do: Bitwise.band(item!(id).flags || 0, @retired) == 0
  defp decor?(id), do: Housing.item_decor(id) != nil

  # A FABkit that the price of a plug asks for (HousingContributionInfo type 2).
  defp kit?(id) do
    item!(id).type_id == @fabkit and
      Enum.any?(Store.list(:housing_contribution_info), fn row ->
        row.housingContributionTypeId == 2 and Enum.any?(0..4, &(row[:"item2IdTier0#{&1}"] == id))
      end)
  end

  # An item whose use completes an achievement that a plug or a remodel option asks for.
  defp unlocks?(id) do
    done =
      for %{objectId: ^id, achievementId: a} <- Store.list(:achievement_checklists),
          match?({:ok, %{achievementTypeId: @consumed}}, Store.get(:achievements, a)),
          do: a

    rows =
      for(w <- Store.list(:housing_wallpaper_info), do: w.prerequisiteIdUnlock) ++
        for p <- Store.list(:housing_plug_items),
            key <- [:prerequisiteId00, :prerequisiteId01, :prerequisiteId02, :prerequisiteIdUnlock],
            do: p[key]

    Enum.any?(rows, fn id ->
      match?({:ok, %{prerequisiteTypeId0: 7}}, Store.get_prerequisite(id || 0)) and
        elem(Store.get_prerequisite(id), 1).objectId0 in done
    end)
  end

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

  test "the FABkits of the world, of a creature of their own and of the matches are live and of a plug" do
    trogun = DecorSources.kit_creature(32_531)
    assert [{31_378, _}] = trogun.items

    for %{items: items} <- [DecorSources.kit_world(), DecorSources.kit_matches(), trogun], {id, weight} <- items do
      assert kit?(id) and live?(id), "item #{id}"
      assert weight > 0
    end

    # (the Test Lab's is not the open world's: its Eldan constructs have it in a list of their own)
    refute List.keymember?(DecorSources.kit_world().items, 31_384, 0)
  end

  test "the Boom-Box holds the four Elite FABkits, which nothing else gives" do
    held = for {id, _} <- Store.decor_chest(@boom_box).contents, do: id
    elite = [44_805, 44_806, 44_807, 44_808]
    assert Enum.all?(elite, &(&1 in held))
    assert Enum.all?(held, &(live?(&1) and (decor?(&1) or kit?(&1) or item!(&1).type_id in @dye_collections)))

    others =
      for(%{goods: goods} <- DecorSources.vendors(), good <- goods, do: good.item_id) ++
        for %{items: items} <- [DecorSources.kit_world(), DecorSources.kit_matches()], {id, _} <- items, do: id

    assert Enum.filter(elite, &(&1 in others)) == []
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
      for id <- 1..100_000,
          list <- [DecorSources.boss(id) || DecorSources.event(id), DecorSources.kit_creature(id)],
          list != nil,
          do: list.ratio

    assert length(ratios) > 80
    chances = [DecorSources.world().ratio, DecorSources.kit_world().ratio, DecorSources.kit_matches().chance | ratios]
    assert Enum.all?(chances, &(&1 > 0 and &1 <= 1.0))
  end

  test "every good is live decor, a FABkit or an unlock item, no vendor sells one twice, and a heading is a text of the client" do
    for %{goods: goods} = vendor <- DecorSources.vendors() do
      ids = Enum.map(goods, & &1.item_id)
      assert ids == Enum.uniq(ids), vendor.name
      assert Enum.reject(ids, &(live?(&1) and (decor?(&1) or kit?(&1) or unlocks?(&1)))) == [], vendor.name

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
