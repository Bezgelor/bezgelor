defmodule BezgelorWorld.KillExperienceTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.KillExperience

  # Famished Boreal Snowstalker: a Challenger (Creature2Difficulty 4, XpMultiplier 1.0).
  @snowstalker 11441
  # Yeti Frostclaw: a Grunt (XpMultiplier 0.5).
  @frostclaw 11948

  test "a same-level Challenger: retail's base for the creature's level (sniffs)" do
    assert KillExperience.for_kill(@snowstalker, 3, 3) == 45
    # Level 15: 278 of the level's 30,290 (0.92%; a measured level 15 kill: about 1% of the bar).
    assert KillExperience.level_span(15) == 30_290
    assert KillExperience.for_kill(@snowstalker, 15, 15) == 278
    assert KillExperience.for_kill(@snowstalker, 40, 40) == 3839
    assert KillExperience.base(50) == 6078 and KillExperience.base(51) == 0
  end

  test "the creature's rank scales it by its XpMultiplier (a Grunt is half a Challenger)" do
    assert KillExperience.for_kill(@frostclaw, 15, 15) == 139

    assert KillExperience.for_kill(@frostclaw, 15, 15) * 2 <=
             KillExperience.for_kill(@snowstalker, 15, 15) + 1
  end

  test "there is no kill XP at the level cap (the bar is Elder Points)" do
    assert KillExperience.level_span(50) == 0
    assert KillExperience.for_kill(@snowstalker, 50, 50) == 0
    assert KillExperience.for_kill(@snowstalker, 50, 49) == 6199
  end

  test "at the level cap a kill still counts for the guild, by the same formula" do
    assert KillExperience.for_kill(@snowstalker, 49, 49) == 5_820
    assert KillExperience.for_guild(@snowstalker, 50, 50) == 6_078
    assert KillExperience.for_guild(@frostclaw, 50, 50) == 3_039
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

  test "the modifier (retail sniffs): 50% at -3, 90% at -1, 100% at 0, +2% to +10% above, nothing from -4" do
    assert KillExperience.level_modifier(-9) == 0.0 and KillExperience.level_modifier(-4) == 0.0
    assert KillExperience.level_modifier(-3) == 0.5 and KillExperience.level_modifier(-2) == 0.7
    assert KillExperience.level_modifier(-1) == 0.9 and KillExperience.level_modifier(0) == 1.0
    assert KillExperience.level_modifier(2) == 1.04 and KillExperience.level_modifier(4) == 1.1
    assert KillExperience.level_modifier(9) == 1.1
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
