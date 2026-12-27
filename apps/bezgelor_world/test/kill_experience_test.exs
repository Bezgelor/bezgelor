defmodule BezgelorWorld.KillExperienceTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.KillExperience

  # Famished Boreal Snowstalker: a Challenger (Creature2Difficulty 4, XpMultiplier 1.0).
  @snowstalker 11441
  # Yeti Frostclaw: a Grunt (XpMultiplier 0.5).
  @frostclaw 11948

  test "a same-level Challenger: 1% of the player's level (retail: about 1% of the bar)" do
    # XpPerLevel: level 3 needs 2860 - 1710 = 1150 to reach level 4.
    assert KillExperience.level_span(3) == 1150
    assert KillExperience.for_kill(@snowstalker, 3, 3) == 12
    # Level 15: 101,530 -> 131,820, about 1% = 303 (a measured level 15 kill: 1.00%).
    assert KillExperience.for_kill(@snowstalker, 15, 15) == 303
  end

  test "the creature's rank scales it by its XpMultiplier (a Grunt is half a Challenger)" do
    assert KillExperience.for_kill(@frostclaw, 15, 15) == 151

    assert KillExperience.for_kill(@frostclaw, 15, 15) * 2 <=
             KillExperience.for_kill(@snowstalker, 15, 15) + 1
  end

  test "there is no kill XP at the level cap (the bar is Elder Points)" do
    assert KillExperience.level_span(50) == 0
    assert KillExperience.for_kill(@snowstalker, 50, 50) == 0
  end

  test "at the level cap a kill still counts for the guild, as much as one at level 49" do
    # XpPerLevel: 23,862,010 -> 26,360,090, 1% of it.
    assert KillExperience.for_kill(@snowstalker, 49, 49) == 24_981
    assert KillExperience.for_guild(@snowstalker, 50, 50) == 24_981
    assert KillExperience.for_guild(@frostclaw, 50, 50) in 12_490..12_491
    # nothing for a creature that is grey to a level 50
    assert KillExperience.for_guild(@snowstalker, 47, 50) > 0
    assert KillExperience.for_guild(@snowstalker, 46, 50) == 0
    assert KillExperience.for_guild(nil, 50, 50) == 0
  end

  test "higher creatures are worth more, lower ones less, grey ones nothing" do
    same = KillExperience.for_kill(@snowstalker, 5, 5)
    assert KillExperience.for_kill(@snowstalker, 7, 5) > same
    assert KillExperience.for_kill(@snowstalker, 3, 5) < same
    assert KillExperience.for_kill(@snowstalker, 5, 11) == 0
    # The client's grey con starts four levels below.
    assert KillExperience.for_kill(@snowstalker, 5, 9) == 0
    assert KillExperience.for_kill(@snowstalker, 5, 8) > 0
  end

  test "the client's bands: -4 and below is \"No XP\", -3 is the smallest award, +4 the largest" do
    # Player level 10; creatures 10 + diff.
    xp = fn diff -> KillExperience.for_kill(@snowstalker, 10 + diff, 10) end

    assert xp.(-4) == 0
    assert xp.(-5) == 0
    assert xp.(-9) == 0
    assert xp.(-3) > 0
    assert KillExperience.grey?(-4)
    refute KillExperience.grey?(-3)

    # Strictly rising from -3 to +4 (the nine bands), then flat above the last.
    values = for diff <- -3..4, do: xp.(diff)
    assert values == Enum.sort(values)
    assert values == Enum.uniq(values)
    assert xp.(5) > 0
  end

  test "the modifier: 40% at -3, 80% at -1, 100% at 0, 140% from +4" do
    assert_in_delta KillExperience.level_modifier(-3), 0.4, 1.0e-9
    assert_in_delta KillExperience.level_modifier(-1), 0.8, 1.0e-9
    assert KillExperience.level_modifier(0) == 1.0
    assert_in_delta KillExperience.level_modifier(2), 1.2, 1.0e-9
    assert_in_delta KillExperience.level_modifier(4), 1.4, 1.0e-9
    assert_in_delta KillExperience.level_modifier(9), 1.4, 1.0e-9
  end

  test "a level 3 player gets nothing for level 3-4 creatures only above the grey line" do
    # A level 8 player killing level 4 creatures (-4): grey; level 5 (-3): small.
    assert KillExperience.for_kill(@snowstalker, 4, 8) == 0
    assert KillExperience.for_kill(@snowstalker, 5, 8) > 0
  end

  test "creatures without data are worth nothing" do
    assert KillExperience.for_kill(nil, 3, 3) == 0
    assert KillExperience.for_kill(999_999_999, 3, 3) == 0
  end
end
