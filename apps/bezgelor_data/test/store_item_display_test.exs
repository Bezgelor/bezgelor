defmodule BezgelorData.StoreItemDisplayTest do
  @moduledoc """
  Item displays resolved as NexusForever ItemInfo.GetDisplayId does: items
  with an itemSourceId take the ItemDisplaySourceEntry row for their
  item2TypeId (and power level when there are several), others their own
  display id.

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
end
