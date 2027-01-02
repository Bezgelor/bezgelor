defmodule BezgelorWorld.Combat.CreatureRulesTest do
  @moduledoc """
  The pure creature rules from the combat audit: respawn times by rank
  (`Zone.Respawn`) and aggro range by level advantage
  (`CreatureCombat.level_factor/2`).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data
  use ExUnitProperties

  alias BezgelorWorld.Zone.{CreatureCombat, Respawn}

  describe "respawn" do
    test "the importer's 300 s placeholder becomes a range by rank" do
      assert Respawn.range(nil) == {45_000, 75_000}
      for d <- 1..4, do: assert(Respawn.range(d) == {45_000, 75_000})
      assert Respawn.range(5) == {90_000, 150_000}
      assert Respawn.range(6) == {180_000, 360_000}
      for d <- 7..12, do: assert(Respawn.range(d) == {240_000, 360_000})
      for d <- 13..24, do: assert(Respawn.range(d) == {14_400_000, 14_400_000})
    end

    property "a placeholder spawn respawns within its rank's range; any other time is kept" do
      check all(difficulty <- StreamData.one_of([StreamData.constant(nil), StreamData.integer(1..24)]),
                other <- StreamData.integer(1..10_000_000),
                other != 300_000) do
        {low, high} = Respawn.range(difficulty)
        delay = Respawn.delay(300_000, difficulty)
        assert delay >= low and delay <= high
        assert Respawn.delay(other, difficulty) == other
        assert Respawn.delay(nil, difficulty) == nil
      end
    end
  end

  describe "aggro by level" do
    test "the full range up to three levels above the creature; grey (4+): none" do
      assert CreatureCombat.level_factor(10, 10) == 1.0
      assert CreatureCombat.level_factor(10, 5) == 1.0
      for level <- 11..13, do: assert(CreatureCombat.level_factor(10, level) == 1.0)
      assert CreatureCombat.level_factor(10, 14) == 0.0
      assert CreatureCombat.level_factor(1, 50) == 0.0
      assert CreatureCombat.level_factor(nil, 5) == 1.0
    end

    property "the range never grows with the player's level" do
      check all(creature <- StreamData.integer(1..60), a <- StreamData.integer(1..60), b <- StreamData.integer(1..60)) do
        {low, high} = {min(a, b), max(a, b)}
        assert CreatureCombat.level_factor(creature, high) <= CreatureCombat.level_factor(creature, low)
        f = CreatureCombat.level_factor(creature, a)
        assert f >= 0.0 and f <= 1.0
      end
    end
  end
end
