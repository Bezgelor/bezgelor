defmodule BezgelorProtocol.NetworkItemLevelTest do
  @moduledoc """
  An item is sent with its Item2 PowerLevel as EffectiveItemLevel. The client averages that over an
  inspected player's equipped items for `Unit:GetEffectiveItemLevel` (WildStar64 `0x1403deff0`), so
  with 0 every other player read item level 0.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.NetworkItem

  # A starter chest piece, PowerLevel 2.
  @chest 81_359

  defp stored(item_id),
    do: %{id: 1, item_id: item_id, container_type: :equipped, slot: 0, quantity: 1, charges: 0, durability: 100}

  test "an item carries its power level as its effective item level" do
    {:ok, %{power_level: level}} = BezgelorData.Store.get(:items, @chest)
    assert level > 0
    assert NetworkItem.from_db(stored(@chest)).effective_item_level == level
  end

  # Artisan's Prototype Brand, a crafted weapon: PowerLevel 42.
  @brand 81_446
  # Weak Ferrocite Power Core: PowerLevel 8.
  @weak_core 84_106

  test "an item crafted with a power core carries the core's level, which its stats go by" do
    circuit = %{"props" => [5, 34, 0, 0, 0], "mults" => [1.0, 1.0], "apsp" => 0, "apsp_max" => 1}
    crafted = &Map.put(stored(@brand), :circuit, Map.merge(circuit, &1))

    assert NetworkItem.from_db(stored(@brand)).effective_item_level == 42
    item = NetworkItem.from_db(crafted.(%{"core" => @weak_core, "level" => 8}))
    assert item.effective_item_level == 8
    assert item.core_item_id == @weak_core

    # The same outside the bags (a guild bank item is written with these fields), and for one stored without the level.
    for stored <- [%{"core" => @weak_core, "level" => 8}, %{"core" => @weak_core}] do
      assert NetworkItem.from_db(crafted.(stored)).effective_item_level == 8

      assert %{core_item_id: @weak_core, effective_item_level: 8} =
               stored |> crafted.() |> Map.put(:runes, nil) |> NetworkItem.state_fields()
    end

    # One made without a core has its own level.
    assert NetworkItem.from_db(crafted.(%{"core" => 0, "level" => 0})).effective_item_level == 42
  end

  test "an unknown item gets 0" do
    assert NetworkItem.item_level(999_999_999) == 0
  end
end
