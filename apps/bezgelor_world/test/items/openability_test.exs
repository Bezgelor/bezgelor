defmodule BezgelorWorld.Items.OpenabilityTest do
  @moduledoc """
  The box audit's classification (`BezgelorWorld.Items.Openability`): which mechanism opens an item and
  whether the server has a rule for its contents. Pure data; the sweep (`test/sweep/box_sweep_test.exs`)
  proves the same through the handlers.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Items.Openability

  defp class(item_id) do
    {:ok, item} = Store.get(:items, item_id)
    Openability.classify(Map.put(item, :id, item_id))
  end

  test "a designed bag, a voucher and a dye box open; the loot bag mechanism names them" do
    for id <- [80_875, 84_949, 84_623, 50_028, 49_685, 84_620, 83_632] do
      assert %{mechanism: :loot_bag, openable: true} = class(id), "item #{id}"
    end
  end

  test "a loot bag, a PvP kit and a rune sack with no rule are blocked for want of contents" do
    for id <- [75_012, 91_009, 27_493, 74_048] do
      assert %{openable: false, cause: :no_contents} = class(id), "item #{id}"
    end

    assert %{mechanism: :salvage_container, kind: :rune_sack} = class(74_048)
  end

  test "a supply bag, a scrap box and a carcass open as the generic materials roll" do
    assert %{mechanism: :salvage_container, kind: :supply_bag, openable: true} = class(14_695)
    assert %{mechanism: :salvage_container, kind: :scrap_box, openable: true} = class(13_365)
    assert %{mechanism: :salvage_container, kind: :carcass, openable: true} = class(42_995)
  end

  test "an item whose spell gives something opens when the caster runs the effect, and not for a loot table" do
    # 28284 Test Scientist Pattern: GiveItemToPlayer; 44346 Elder Gemstone: GiveLootTableToPlayer (table not in the client)
    assert %{mechanism: :item_spell, kind: :give_item, openable: true} = class(28_284)
    assert %{mechanism: :item_spell, kind: :give_loot_table, openable: false, cause: :unhandled_effect} = class(44_346)
  end

  test "a quest's salvage item opens into what the quest collects" do
    # 32895 Unusable Crafting Prototype (pushed by Breaking it Down), 34057 Damaged Protostar Dye Collection
    # (Chromatic Magnificence tells the player to salvage it)
    assert %{mechanism: :salvage_container, openable: true} = class(32_895)
    assert %{mechanism: :salvage_container, kind: :dye_collection, openable: true} = class(34_057)
  end

  test "a dye collection opens: it rolls one dye of its quality" do
    # 33856 Protostar Promotional Collection (Chromatic Magnificence's reward, average), 29666 The Abraxas
    # Collection (superb)
    assert %{mechanism: :salvage_container, kind: :dye_collection, openable: true} = class(33_856)
    assert %{mechanism: :salvage_container, kind: :dye_collection, openable: true} = class(29_666)
  end

  test "gear is not a box" do
    assert class(1463) == nil
  end

  test "the table counts every class of box and its totals add up" do
    table = Openability.table()
    totals = Openability.totals(table)
    assert totals.items == totals.openable + totals.blocked
    assert totals.items > 3000
    assert Enum.all?(table, &(&1.items == &1.openable + &1.blocked))
  end
end
