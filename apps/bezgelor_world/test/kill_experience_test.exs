defmodule BezgelorWorld.KillExperienceTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.{CreatureProperties, KillExperience}
  alias BezgelorWorld.Quest.KillCredit

  # Famished Boreal Snowstalker: a Challenger (Creature2Difficulty 4, XpMultiplier 1.0).
  @snowstalker 11441
  # Yeti Frostclaw: a Grunt (XpMultiplier 0.5).
  @frostclaw 11948
  # Two level 6 creatures of the Dominion camp at Camp Icefury: a Superior with an XpMultiplier of its
  # own (0.4, Creature2OverrideProperties) and a Challenger without one.
  @ultrabot 12_526
  @swordsman 11_951
  # Target Practice: a Challenger whose own XpMultiplier is 0.
  @target_practice 50_868
  # B-819 "Brawler" (Fragment Zero): archetype 27, whose XpMultiplier is 0, with 0.04 of its own.
  @brawler 67_516

  test "a same-level Challenger: retail's base for the creature's level (sniffs)" do
    assert KillExperience.for_kill(@snowstalker, 3, 3) == 45
    # Level 15: 278 of the level's 30,290 (0.92%; a measured level 15 kill: about 1% of the bar).
    assert KillExperience.level_span(15) == 30_290
    assert KillExperience.for_kill(@snowstalker, 15, 15) == 278
    assert KillExperience.for_kill(@snowstalker, 40, 40) == 3839
    assert KillExperience.base(50) == 6078
    # above the sniffs' last level: as at 50
    assert KillExperience.base(60) == 6078 and KillExperience.base(0) == 0
  end

  test "the creature's rank scales it by its XpMultiplier (a Grunt is half a Challenger)" do
    assert KillExperience.for_kill(@frostclaw, 15, 15) == 139

    assert KillExperience.for_kill(@frostclaw, 15, 15) * 2 <=
             KillExperience.for_kill(@snowstalker, 15, 15) + 1
  end

  test "a creature's own XpMultiplier replaces its rank's (retail: Dominion Ultrabot 48, Swordsman 120)" do
    # The recording pays 48 and 120 to a level 8 player, 0.4 : 1.0
    # (https://www.youtube.com/watch?v=oHHbHPAMOIE&t=1035); a Superior's 1.75 would be 210.
    # It pays twice the plain award (docs/research/2026-12-22-creature-xp-overrides.md).
    assert KillExperience.for_kill(@swordsman, 6, 8) * 2 == 120
    assert KillExperience.for_kill(@ultrabot, 6, 8) * 2 == 48
  end

  test "an own XpMultiplier of 0 gives nothing, one above 0 gives XP where the archetype has none" do
    assert KillExperience.for_kill(@target_practice, 10, 10) == 0
    # 461 x 0.04
    assert KillExperience.for_kill(@brawler, 20, 20) == 18
  end

  test "in an adventure a creature's own XpMultiplier does not count, elsewhere it does" do
    # Arsenax Severus of the Hycrest Insurrection (17.5 of his own, his rank's 25), Overbot of the Crimelords of
    # Whitevale (10 of 25).
    for {creature, level, world, own, rank} <- [{17_928, 15, 1149, 17.5, 25.0}, {23_809, 40, 1323, 10.0, 25.0}] do
      base = KillExperience.base(level)
      assert KillExperience.for_kill(creature, level, level, world) == trunc(base * rank)
      # The open world (Olyssia), a dungeon (Stormtalon's Lair), and where the world is not known.
      for other <- [22, 382, nil], do: assert(KillExperience.for_kill(creature, level, level, other) == trunc(base * own))
    end

    # The guild of a player at the level cap counts its own value everywhere.
    assert KillExperience.for_guild(23_809, 50, 50) == KillExperience.base(50) * 10

    # A creature without one is worth the same in both.
    assert KillExperience.for_kill(@snowstalker, 15, 15, 1149) == KillExperience.for_kill(@snowstalker, 15, 15)
  end

  test "the Dreadwatcher, who returns every hour, pays a tenth of what a world boss pays, to a guild at the cap too" do
    # Metal Maw, a world boss: the client's weight for both is 100 (Creature2Difficulty 18).
    {dreadwatcher, metal_maw} = {55_019, 24_740}

    for id <- [dreadwatcher, metal_maw],
        do: assert_in_delta(CreatureProperties.property(id, 50, 131), 100.0, 0.001)

    for level <- 46..49 do
      paid = KillExperience.for_kill(dreadwatcher, 50, level, 1061)
      assert paid > 0
      assert_in_delta KillExperience.for_kill(metal_maw, 50, level, 1061) / paid, 10, 0.001
    end

    assert KillExperience.for_kill(dreadwatcher, 50, 50, 1061) == 0

    assert_in_delta KillExperience.for_guild(metal_maw, 50, 50) /
                      KillExperience.for_guild(dreadwatcher, 50, 50),
                    10,
                    0.001

    # A kill of his still gives something: the group's Renown and the kill chain ask for no more.
    assert KillExperience.gives?(dreadwatcher, 50, 50, 1061)
    # What the quests and the challenges read of him has not changed.
    assert_in_delta KillCredit.weight(dreadwatcher), 100.0, 0.001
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

  test "gives?/4 at the level cap uses level 49's span" do
    assert KillExperience.gives?(@snowstalker, 50, 50, nil)
    refute KillExperience.gives?(@snowstalker, 46, 50, nil)
    assert KillExperience.gives?(@snowstalker, 47, 50, nil)
    refute KillExperience.gives?(999_999_999, 50, 50, nil)
  end
end
