defmodule BezgelorData.PathAbilityTiersTest do
  @moduledoc """
  GitHub #2549: a path grants its abilities again at higher tiers (PathReward type 0, the level's
  Spell4), and the character held them at tier 1 for good.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths

  # Soldier: Back into the Fray, Bail Out!, Combat Supply Drop.
  @fray 46_781
  @bail_out 46_794
  @supply_drop 46_773

  test "an ability is held at the highest tier the path level has granted" do
    assert Paths.ability_tiers(0, 3) == %{}
    assert Paths.ability_tiers(0, 13) == %{@fray => 1, @bail_out => 1, @supply_drop => 1}
    assert Paths.ability_tiers(0, 14) == %{@fray => 2, @bail_out => 1, @supply_drop => 1}
    assert Paths.ability_tiers(0, 23) == %{@fray => 2, @bail_out => 2, @supply_drop => 2}
  end

  test "at level 30 every path holds its three-tier abilities at tier 3" do
    for path <- 0..3 do
      tiers = Paths.ability_tiers(path, 30)
      assert Enum.count(tiers, fn {_, tier} -> tier == 3 end) == if(path == 1, do: 2, else: 3)
    end
  end
end
