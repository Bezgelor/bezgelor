defmodule BezgelorWorld.Combat.CreatureFamilyAttackTest do
  @moduledoc """
  A creature strikes with the attack the client has for its family, and its model has an animation for it.

  The client names a family's attack after the creatures ("Stumpkin", "Ravenok", "Walatusk") and its model after something
  else (TreeElemental, Raptaruk, Krocorus). Where the two were not brought together the family struck with the claws of
  the humanoids, which most of their models have no animation for, so the hits landed with nothing to see, or with the
  humanoids' fists where the model shows them (tools/tbl_extractor, `AUTO_ATTACK_FAMILY_ALIASES`).

  Reads the extracted `creature_auto_attacks.json` and `creature_display_attacks.json`: on tables extracted before
  `AUTO_ATTACK_FAMILY_ALIASES` named these families most of these tests fail until the tables are extracted again. So
  does the Hyper-Helpful Helperbot's with a `ModelEvents.json` that does not list what each model plays (`plays`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.CreatureCombat

  # The hit of a ModelSequence (its event 2).
  @hit 2

  # {a creature, its Creature2DisplayInfo, the attack, whose it is}
  @attacks [
    {46_353, 21_583, 6146, "Vulcarrion: Dunbeak Scavenger"},
    {27_506, 21_480, 6916, "TreeElemental: Warpwood Splintertooth"},
    {9608, 22_471, 6961, "Long_Snout: Coastal Hookjaw"},
    {24_073, 22_940, 6961, "Piranha: Icetooth Piranha"},
    {24_071, 21_482, 6961, "Sunfish: Frostbite Sunfish"},
    {33_951, 21_628, 6263, "Krocorus: Celestial Razortusk"},
    {54_900, 28_829, 29_126, "EldanAugmentorBot: Corrupted Keeper"},
    {50_558, 21_753, 56_980, "FluxCreature: Energy Worm"},
    {23_302, 21_852, 6909, "FluxCritter: Toxic Frizlet"},
    {27_876, 23_775, 28_704, "Raptaruk: Mystwing Shredder"},
    {21_650, 21_328, 4699, "AgressorBot: Haywire Freebot"},
    {54_901, 28_909, 28_693, "EldanProtectorBot: Corrupted Warden"},
    {42_838, 28_641, 6323, "Meomoth: Augmented Bighorn"},
    {50_516, 28_678, 4040, "Gorgonoth: Augmented Skeletal Gorganoth"},
    {44_877, 24_783, 24_626, "Imperium_Warbot: Thayd Warbot Guard"},
    {45_809, 29_135, 5532, "SkugQueen: Big Birther"},
    {35_917, 28_521, 56_637, "Falkrin_F: Scourwind Priestess"}
  ]

  for {creature, display, attack, who} <- @attacks do
    test "#{who}" do
      [first | _] = attacks = CreatureCombat.auto_attacks(unquote(creature), unquote(display))
      assert first == unquote(attack)

      assert_shown(attacks, unquote(display))
    end
  end

  test "a creature with no model info has the attack of the model it is drawn with" do
    # Corrupted Augmentor (38074), EldanAugmentorBot
    assert Store.get_display_auto_attack(28_829) == 29_126
  end

  describe "a creature drawn with another model than its model info names" do
    test "has the attack of the model it is drawn with, when that one cannot show the other's" do
      # Levian Longsnout: the model info of a Jelibolli, drawn as a Long_Snout
      assert CreatureCombat.auto_attacks(50_812, 29_744) == [6961]
      assert_shown([6961], 29_744)
    end

    test "has a humanoid's when the drawn model has none of its own" do
      # Exile Shatterbot: an AgressorBot's model info, drawn as the Protostar's mining bot
      [first | _] = CreatureCombat.auto_attacks(61_851, 26_319)
      assert first == 5649
      assert_shown([first], 26_319)
    end

    test "has the drawn variant's, the female Falkrin's for a male's model info" do
      # Stormwing Cloudstriker
      assert [56_637 | _] = attacks = CreatureCombat.auto_attacks(61_721, 28_520)
      assert_shown(attacks, 28_520)
    end

    test "takes the drawn model's family's attack in place of a humanoid's it cannot show" do
      # Venombite Hatchling: a humanoid's one-handed sword in its model info, drawn as a Spider, whose own bite shows
      assert [6651 | _] = CreatureCombat.auto_attacks(24_051, 21_687)
    end

    test "with empty hands punches, where its family's shared attack is a two-handed swing" do
      # Bluff Murgh: the Murgh family's spells deal nothing, so it has the shared 2H attack, and holds nothing
      assert [5649 | _] = CreatureCombat.auto_attacks(47_972, 22_807)
    end

    test "keeps its attack when the drawn model can show it" do
      # Mystwing Shredder's model info (Raptaruk) on an Eldan Protector, whose blow is the same animation
      {model, _} = Store.display_model(28_909)
      assert Store.model_event_ms(model, Store.spell_sequence(28_704), @hit) > 0
      assert [28_704 | _] = CreatureCombat.auto_attacks(27_876, 28_909)
    end
  end

  test "an attack the drawn model has an animation for counts as shown, also one without a hit in the extracted data" do
    # Hyper-Helpful Helperbot: a Rat's model info, drawn as a Probebot
    {model, _} = Store.display_model(36_895)
    assert Store.model_event_ms(model, Store.spell_sequence(65_736), @hit) == 0
    assert [65_736 | _] = CreatureCombat.auto_attacks(68_286, 36_895)
  end

  test "keeps its attack when the drawn model shows neither that attack, nor its own, nor any humanoid's" do
    # NebMAM Corporate Vendor: a humanoid's model info, drawn as a Monkizooka
    assert [5960 | _] = CreatureCombat.auto_attacks(40_609, 22_507)
  end

  test "the Imperium Warbot's model info has the Warbot's attack" do
    # Thayd Warbot Guard, without a display: the model info's own row
    assert [24_626 | _] = CreatureCombat.auto_attacks(44_877)
  end

  test "a family with an attack of its own already keeps it" do
    # Creature2ModelInfo rows of Skug_01, BattleBot and Falkrin_M
    for {model_info, attack} <- [{30, 33_249}, {4, 4535}, {12, 5968}],
        do: assert(Store.get_creature_auto_attack(model_info) == attack)
  end

  defp assert_shown(attacks, display) do
    {model, _weapon} = Store.display_model(display)

    for spell <- attacks do
      assert Store.model_event_ms(model, Store.spell_sequence(spell), @hit) > 0,
             "model #{model} shows nothing for #{spell}"
    end
  end
end
