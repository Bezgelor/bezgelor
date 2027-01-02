defmodule BezgelorWorld.DayOne.ScenarioKitTest do
  @moduledoc """
  The selection rule of the scenario kit: pure over item rows (the class, the level, the slot choice).
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.DayOne.ScenarioKit

  defp item(id, type, level, opts \\ []) do
    %{
      id: id,
      type_id: type,
      required_level: level,
      quality_id: Keyword.get(opts, :quality, 3),
      power_level: Keyword.get(opts, :power, 10),
      class_required: Keyword.get(opts, :class, 0),
      race_required: Keyword.get(opts, :race, 0),
      faction_required: Keyword.get(opts, :faction, 0)
    }
  end

  defp chosen(kit, slot), do: Enum.find_value(kit, &(&1.slot == slot && &1.item_id))

  test "a level at or below the veteran start level selects nothing" do
    items = [item(1, 1, 3), item(2, 1, 1)]
    assert ScenarioKit.select(7, 3, items) == []
    assert ScenarioKit.select(7, 1, items) == []
  end

  test "a class without a table selects nothing" do
    assert ScenarioKit.select(99, 12, [item(1, 1, 12)]) == []
  end

  test "slots follow the class: armor weight, weapon, support slots" do
    assert ScenarioKit.slots(7) |> Enum.map(&elem(&1, 0)) |> Enum.take(7) == [1, 2, 3, 4, 5, 6, 45]
    assert ScenarioKit.slots(1) |> Enum.map(&elem(&1, 0)) |> Enum.take(7) == [15, 16, 17, 18, 19, 20, 51]
    assert ScenarioKit.slots(5) |> Enum.map(&elem(&1, 0)) |> Enum.take(7) == [8, 9, 10, 11, 12, 13, 48]
    assert {45, 16} in ScenarioKit.slots(7)
    assert {53, 15} in ScenarioKit.slots(7)
  end

  test "armor of another weight and the weapon of another class are never chosen" do
    items = [item(1, 15, 10), item(2, 1, 10), item(3, 51, 10), item(4, 45, 10)]
    kit = ScenarioKit.select(7, 10, items)
    assert Enum.map(kit, & &1.item_id) == [2, 4]
    assert chosen(kit, 0) == 2
    assert chosen(kit, 16) == 4
  end

  test "the best power level in the window wins, then quality, then the lowest id" do
    items = [
      item(1, 1, 9, power: 10),
      item(2, 1, 10, power: 12, quality: 2),
      item(3, 1, 10, power: 12, quality: 3),
      item(4, 1, 10, power: 12, quality: 3)
    ]

    assert chosen(ScenarioKit.select(7, 10, items), 0) == 3
  end

  test "an obtainable item (quest reward or vendor) beats a stronger one nobody gets" do
    items = [item(1, 1, 10, power: 20), item(2, 1, 10, power: 10)]
    assert chosen(ScenarioKit.select(7, 10, items), 0) == 1
    assert chosen(ScenarioKit.select(7, 10, items, MapSet.new([2])), 0) == 2
  end

  test "the window is level-3..level; above the level and blue or better are out" do
    items = [
      item(1, 1, 11, power: 99),
      item(2, 1, 10, power: 5, quality: 4),
      item(3, 1, 6, power: 7),
      item(4, 1, 7, power: 6)
    ]

    # level 10: 11 is above, 2 is blue, 6 is below the window (7..10), so 4
    assert chosen(ScenarioKit.select(7, 10, items), 0) == 4
  end

  test "an empty window widens to level-6, and no further" do
    assert chosen(ScenarioKit.select(7, 12, [item(1, 1, 6)]), 0) == 1
    assert chosen(ScenarioKit.select(7, 12, [item(1, 1, 5)]), 0) == nil
  end

  test "class, race and faction restricted items and level-0 items are skipped" do
    items = [
      item(1, 1, 10, class: 1, power: 50),
      item(2, 1, 10, race: 3, power: 40),
      item(3, 1, 10, faction: 166, power: 30),
      item(4, 1, 0, power: 20),
      item(5, 1, 10, class: 64, power: 5)
    ]

    assert chosen(ScenarioKit.select(7, 10, items), 0) == 5
  end

  test "deterministic and in slot order, whatever the order of the rows" do
    items = for t <- [45, 6, 1, 3], i <- 1..3, do: item(t * 10 + i, t, 9, power: i)
    a = ScenarioKit.select(7, 9, items)
    assert a == ScenarioKit.select(7, 9, Enum.reverse(items))
    assert Enum.map(a, & &1.slot) == [0, 2, 5, 16]
  end

  test "moves pairs each kit entry with one bag item, lowest bag slot first" do
    kit = [%{item_id: 1, slot: 0}, %{item_id: 2, slot: 16}, %{item_id: 3, slot: 5}]
    bag = [%{item_id: 2, slot: 4}, %{item_id: 1, slot: 7}, %{item_id: 1, slot: 2}]
    assert ScenarioKit.moves(kit, bag) == [{%{item_id: 1, slot: 0}, 2}, {%{item_id: 2, slot: 16}, 4}]
  end

  test "label is item@slot" do
    assert ScenarioKit.label([%{item_id: 81_726, slot: 5}]) == ["81726@5"]
  end
end
