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

  test "a creature's own XpMultiplier replaces its rank's (retail: Dominion Ultrabot 48, Swordsman 120)" do
    # The recording pays 48 and 120 to a level 8 player, 0.4 : 1.0
    # (https://www.youtube.com/watch?v=oHHbHPAMOIE&t=1035); a Superior's 1.75 would be 210.
    # XpPerLevel: level 6 needs 2,640, so a Challenger is worth 26.4 here.
    assert KillExperience.for_kill(@swordsman, 6, 6) == 26
    assert KillExperience.for_kill(@ultrabot, 6, 6) == 11
    assert_in_delta KillExperience.for_kill(@ultrabot, 6, 6) / KillExperience.for_kill(@swordsman, 6, 6),
                    48 / 120,
                    0.03
  end

  test "an own XpMultiplier of 0 gives nothing, one above 0 gives XP where the archetype has none" do
    assert KillExperience.for_kill(@target_practice, 10, 10) == 0
    # Level 20 needs 82,350: 823.5 x 0.04.
    assert KillExperience.for_kill(@brawler, 20, 20) == 33
  end

  test "in an adventure a creature's own XpMultiplier does not count, elsewhere it does" do
    # Arsenax Severus of the Hycrest Insurrection (17.5 of his own, his rank's 25), Overbot of the Crimelords of
    # Whitevale (10 of 25); XpPerLevel: 1% of level 15 is 302.9, of level 40 4,517.7.
    for {creature, level, world, own, rank} <- [{17_928, 15, 1149, 17.5, 25.0}, {23_809, 40, 1323, 10.0, 25.0}] do
      base = KillExperience.level_span(level) * 0.01
      assert KillExperience.for_kill(creature, level, level, world) == round(base * rank)
      # The open world (Olyssia), a dungeon (Stormtalon's Lair), and where the world is not known.
      for other <- [22, 382, nil], do: assert(KillExperience.for_kill(creature, level, level, other) == round(base * own))
    end

    # The guild of a player at the level cap counts its own value everywhere (at the span of level 49).
    base = KillExperience.level_span(49) * 0.01
    assert KillExperience.for_guild(23_809, 50, 50) == round(base * 10.0)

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

  # Player level 50. The guild's influence counts the same kill, except in an adventure.
  test "Elder Points of a kill at the cap: what the guild counts, but by the creature's rank in an adventure" do
    for level <- [47, 50, 54] do
      points = KillExperience.for_elder_points(@snowstalker, level, 50, nil)
      assert points > 0
      assert points == KillExperience.for_guild(@snowstalker, level, 50)
    end

    assert KillExperience.for_elder_points(@snowstalker, 46, 50, nil) == 0
    assert KillExperience.for_elder_points(999_999_999, 50, 50, nil) == 0
    assert KillExperience.for_elder_points(nil, 50, 50, nil) == 0

    # Overbot in Crimelords of Whitevale: 25 by his rank, 10 of his own.
    own = KillExperience.for_guild(23_809, 50, 50)
    assert KillExperience.for_elder_points(23_809, 50, 50, nil) == own
    assert_in_delta KillExperience.for_elder_points(23_809, 50, 50, 1323) / own, 2.5, 0.001
  end

  test "gives?/4 at the level cap uses level 49's span" do
    assert KillExperience.gives?(@snowstalker, 50, 50, nil)
    refute KillExperience.gives?(@snowstalker, 46, 50, nil)
    assert KillExperience.gives?(@snowstalker, 47, 50, nil)
    refute KillExperience.gives?(999_999_999, 50, 50, nil)
  end
end
