defmodule BezgelorData.CreatureDisplayGroupsTest do
  @moduledoc """
  Creature2 names display and outfit *groups*; ServerEntityCreate carries one
  Creature2DisplayInfo / Creature2OutfitInfo id of the group. Sending the group
  id drew script-spawned creatures as the client's placeholder symbol.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store

  test "a display group resolves to its Creature2DisplayInfo" do
    # Fierce Yeti Icefang (36331), a holdout wave creature: group 24971
    {:ok, yeti} = BezgelorData.get_creature(36_331)
    assert yeti.display_group_id == 24_971
    assert Store.display_info_for_group(24_971) == 22_384

    # the copper money pinata (19830): group 28680
    assert Store.display_info_for_group(28_680) == 26_461
  end

  test "no group or an unknown group is 0" do
    assert Store.display_info_for_group(0) == 0
    assert Store.display_info_for_group(nil) == 0
    assert Store.display_info_for_group(9_999_999) == 0
    assert Store.outfit_info_for_group(0) == 0
  end

  test "a group of several picks by weight" do
    # group 28040: 25453 and 30744, weight 1 each
    assert Store.display_info_for_group(28_040, 0.0) == 25_453
    assert Store.display_info_for_group(28_040, 0.49) == 25_453
    assert Store.display_info_for_group(28_040, 0.5) == 30_744
    assert Store.display_info_for_group(28_040, 1.0) == 25_453
  end

  # Group 24147 (the Damaged Skywatch Battlebot, 2368) names display 21560 alone, which the client's
  # Creature2DisplayInfo does not have: sent to a client, it stops the game for an error report.
  test "a display the client does not have is not given" do
    {:ok, battlebot} = BezgelorData.get_creature(2368)
    assert battlebot.display_group_id == 24_147
    assert {:ok, %{entries: [[21_560, 1]]}} = Store.get(:creature_display_groups, 24_147)

    refute Store.display_info?(21_560)
    assert Store.display_info_for_group(24_147) == 0
    assert Store.display_info_or_none(21_560) == 0
  end

  test "a display the client has, and none, are given as they are" do
    assert Store.display_info?(25_001)
    assert Store.display_info_or_none(25_001) == 25_001
    assert Store.display_info_or_none(0) == 0
  end

  test "an outfit group resolves to its Creature2OutfitInfo" do
    assert Store.outfit_info_for_group(8170) == 7475
  end
end
