defmodule BezgelorData.StoreItemDisplayTest do
  @moduledoc """
  Item displays resolved as the client's previews do: an item with a display id
  of its own shows that one, others with an itemSourceId take the
  ItemDisplaySourceEntry row for their item2TypeId (and power level when there
  are several).

  Regression for issue #70: the source index was built with the wrong field
  names and then cleared after loading, so every source-resolved item had no
  display. Warrior starter gear only showed through the class fallback, and
  the first item with a display of its own (quest reward gloves) switched
  that off.
  """
  use ExUnit.Case

  alias BezgelorData.Store

  test "Warrior starter gear (itemSourceId 75) resolves through ItemDisplaySourceEntry" do
    # Item => ItemDisplaySourceEntry (source 75, its item2TypeId, levels 1-3)
    assert Store.get_item_display_id(81359) == 3838
    assert Store.get_item_display_id(81344) == 3840
    assert Store.get_item_display_id(81381) == 530
    assert Store.get_item_display_id(81345) == 3841
    assert Store.get_item_display_id(81346) == 119
  end

  test "the reward gloves (itemSourceId 77) resolve" do
    # 30461 (source 77): the reward gloves.
    assert Store.get_item_display_id(30461) == 3706
  end

  test "an item's own display wins over its source's (the preview showed another model than the worn one)" do
    # {item, its own display, the only row of its source and type}
    for {item, own, source} <- [
          # Battleblade of The Defile, Shard of the Black Focus, Cinder
          {47857, 3036, 3492},
          {48840, 3505, 3492},
          {48943, 3492, 3486},
          # Protector of The Defile
          {47875, 4516, 4541}
        ] do
      assert {:ok, %{display_id: ^own, item_source_id: s}} = Store.get(:items, item)
      assert s > 0
      assert Store.get_item_display_id(item) == own
      refute Store.get_item_display_id(item) == source
    end
  end

  test "an own display made for another slot or kind of weapon gives way to the source's" do
    # {item, the type of its own display, its own display, what its source names}
    for {item, display_type, own, source} <- [
          # Blighthaven Hand Wraps name boots, Blighthaven Kickers gloves, Blisterbone Helm gloves
          {47_492, 5, 4056, 4353},
          {47_491, 6, 4058, 4098},
          {60_976, 13, 4327, 4041},
          # Resonators and a greatsword (level 43 of its source's 23 rows) that name a launcher
          {47_890, 204, 3688, 3656},
          {71_797, 204, 3427, 3468}
        ] do
      put_display_type(item, display_type)
      assert {:ok, %{display_id: ^own}} = Store.get(:items, item)
      assert Store.get_item_display_id(item) == source

      # Tables extracted before the field was kept: the item's own display.
      put_display_type(item, nil)
      assert Store.get_item_display_id(item) == own
    end
  end

  test "an own display of another type for the same slot stays" do
    # Claws whose display has the second type for claws, 348, and a display of the item's own type.
    for {item, display_type} <- [{8462, 348}, {47_857, 51}] do
      put_display_type(item, display_type)
      {:ok, %{display_id: own}} = Store.get(:items, item)
      assert own > 0
      assert Store.get_item_display_id(item) == own
    end
  end

  test "sharing display ranges keeps the source, type, level and explicit display distinct" do
    # Source 77, two types, then a second item of the first type with its own display.
    for {level, first, second} <- [
          {1, 0, 0},
          {3, 3856, 3847},
          {5, 3856, 3847},
          {6, 3708, 4123},
          {9, 3852, 4135}
        ] do
      assert Store.get_item_display_id(76381, level) == first
      assert Store.get_item_display_id(76382, level) == second
      assert Store.get_item_display_id(92197, level) == 4448
    end

    # The item's own level still applies after explicit levels. A single row ignores the level.
    assert Store.get_item_display_id(76381) == 3708
    assert Store.get_item_display_id(81359, 50) == 3838

    # Source 78, including the gap before the first range and both sides of each boundary.
    for {levels, display} <- [
          {1..4, 0},
          {5..19, 127},
          {20..29, 3223},
          {30..39, 3210},
          {40..49, 3478},
          {50..50, 3477}
        ],
        level <- levels do
      assert Store.get_item_display_id(81281, level) == display
    end
  end

  test "items carry item_source_id: a re-extract must not drop it" do
    # transform_item must keep itemSourceId. If the extractor stops emitting
    # it, get_item_display_id reads 0 and every level-scaled item falls back
    # to its own display id (both sides read the same field here, so assert
    # the stored row itself).
    {:ok, item} = Store.get(:items, 81359)
    assert Map.get(item, :item_source_id) == 75

    # A sample of the committed file: 31,821 of 71,918 items have one.
    nonzero =
      Enum.count(1..5000, fn id ->
        match?({:ok, %{item_source_id: s}} when s > 0, Store.get(:items, id))
      end)

    assert nonzero > 0
  end

  defp put_display_type(item_id, display_type) do
    {:ok, item} = Store.get(:items, item_id)
    table = :bezgelor_data_items
    [row] = :ets.lookup(table, item_id)
    on_exit(fn -> :ets.insert(table, row) end)

    item =
      if display_type,
        do: Map.put(item, :display_type_id, display_type),
        else: Map.delete(item, :display_type_id)

    :ets.insert(table, {item_id, item})
  end
end
