defmodule BezgelorWorld.Spell.CreaturePlayableAttackTest do
  @moduledoc """
  A creature swings the shared humanoid attack that goes with what it holds and that its model can animate
  (`Zone.CreatureCombat`). What it holds is its Creature2 row's `itemIdDisplayItemRight`: read as holding nothing, most
  armed humanoids struck with their fists, the weapon gone meanwhile.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.Spell.HitTiming
  alias BezgelorWorld.Zone.CreatureCombat

  @sword_1h 5_960
  @two_handed 32_867
  @pistols 27_545
  @rifle 2_764
  @unarmed 5_649
  @claws 2_605
  @paddles 33_432
  @staff 34_062
  @melee_staff 30_756
  @polearm 35_385

  test "the extracted data says what the creatures hold" do
    # The ItemDisplay rows of ModelEvents.json ("itemweapons"), which an older extraction lacks.
    assert Store.list(:item_weapons) != [],
           "ModelEvents.json has no itemweapons: extract it again (tools/extract/extract_all.py --client-dir)"
  end

  describe "a creature's attack its model can animate" do
    test "the Granok Mercenaries and Crash Survivors, who hold nothing, strike with their fists" do
      # Their models (Granok model 7, human model 9) have no animation for the shared 1H Sword
      # attack 5960; the shared 2H attack 32867 plays (hit at 634 / 633 ms).
      # Their displays, outfits and Creature2 rows hold no weapon (Creature2DisplayInfo: body parts;
      # Creature2OutfitInfo: armour), so the unarmed attack 5649 (hit at 767 / 467 ms), not a 2H swing
      # on empty hands.
      for id <- [13_684, 11_172], do: assert(Store.held_weapon(id) == nil)
      assert [@unarmed | _] = CreatureCombat.auto_attacks(13_684, 26_054)
      assert [@unarmed | _] = CreatureCombat.auto_attacks(11_172, 26_011)
      # Without a display, as before; a family's own attack is left alone (the yetis').
      assert [@sword_1h | _] = CreatureCombat.auto_attacks(13_684)
      assert [33_251 | _] = CreatureCombat.auto_attacks(51_126, 24_971)
    end
  end

  describe "an armed creature" do
    test "strikes with its weapon, both swings of it" do
      # "Darkspur Karaoke" (7154): the recording (https://www.youtube.com/watch?v=e041yuvXYGU&t=8, 0:08 to 2:08)
      # shows the Loader's claws, the Hitman's pistols, the Butcher's greatsword and the Enforcer's two-handed hammer.
      assert CreatureCombat.auto_attacks(57_072, 26_092) == [@claws, 2_607]
      assert CreatureCombat.auto_attacks(57_073, 26_092) == [@pistols, 27_546]
      assert CreatureCombat.auto_attacks(57_074, 26_306) == [@two_handed, 32_868]
      assert CreatureCombat.auto_attacks(57_076, 24_356) == [@two_handed, 32_868]
    end

    test "each kind of weapon has its attack, the one its archived ability list has" do
      for {id, display, attack} <- [
            # Deadwind Jackal, one-handed sword; Dominion Sentry, greatsword; Shadeleaf Mystic, staff
            {23_450, 23_122, @sword_1h},
            {13_636, 22_986, @two_handed},
            {9_636, 25_811, @staff},
            # Doomtide Hail-Striker, scythe; Dominion Gunner, rifle; Crimson Gunmancer, heavy gun
            {26_097, 22_431, @staff},
            {11_953, 26_022, @rifle},
            {17_896, 26_285, @rifle},
            # Cartel Outlaw, pistols; Agent Zero, claws; Sunderstone Medic, resonators
            {17_429, 24_390, @pistols},
            {20_306, 26_104, @claws},
            # Steelfin Constrainer, claws of the other kind (Item2Type 48)
            {48_705, 25_556, @claws},
            {22_530, 26_022, @paddles}
          ] do
        assert hd(CreatureCombat.auto_attacks(id, display)) == attack, "creature #{id}"
        assert attack in CreatureAbilities.spell_ids(id), "creature #{id}'s list"
        # (its appearance not known yet: what it holds is)
        assert hd(CreatureCombat.auto_attacks(id)) == attack, "creature #{id} without a display"
      end
    end

    test "a one-handed weapon that is no sword is swung as one" do
      # Bartender Alemar (Item2Type 47): no list names a shared attack for such a holder.
      assert {47, 1} = Store.held_weapon(20_040)
      assert [@sword_1h | _] = CreatureCombat.auto_attacks(20_040, 28_577)
    end

    test "the Osun men and the Triton Guards thrust their polearms, up close" do
      # Voreth Gladiator and Vishal-Dagh Beastmaster, Osun men; Silverscale Cetacean, a Triton Guard, whose list names it.
      # Polearms and staves are one kind of item (Item2Type 50); on another model a staff can take the ranged staff attack
      # (25 m), as Darkwitch Hevika's does below.
      for {id, display} <- [{51_453, 23_274}, {35_690, 23_274}, {61_979, 28_946}] do
        assert {50, 3} = Store.held_weapon(id)
        assert CreatureCombat.auto_attacks(id, display) == [@polearm, 35_386], "creature #{id}"
      end

      assert @polearm in CreatureAbilities.spell_ids(61_979)
      assert {:ok, %{max_range: 5.0}} = Store.get(:spells, @polearm)
      # An Osun woman (Darkwitch Hevika) and her staff
      assert [@staff | _] = CreatureCombat.auto_attacks(22_355, 23_352)
    end

    test "whose list names the melee staff attack strikes with that one" do
      # Doomtide Disciple; Torine Raincaller, who has no model info: her attack comes from her appearance in a fight
      for id <- [26_122, 44_735] do
        assert @melee_staff in CreatureAbilities.spell_ids(id) and
                 @staff not in CreatureAbilities.spell_ids(id)
      end

      assert [@melee_staff | _] = CreatureCombat.auto_attacks(26_122, 22_436)
      assert [@melee_staff | _] = fight_attacks(44_735)

      # Doomtide Storm-Striker: its list names both staff attacks, and it shoots
      assert @melee_staff in CreatureAbilities.spell_ids(26_088) and
               @staff in CreatureAbilities.spell_ids(26_088)

      assert [@staff | _] = fight_attacks(26_088)
    end

    test "the Osun and the Triton Guards swing their hammers, with the attack made for them" do
      # Silverscale Behemoth, a Triton Guard; Forgemaster Trogun, an Osun. Their models have no animation for the shared
      # two-handed attack, and struck with their fists.
      assert CreatureCombat.auto_attacks(26_040, 28_945) == [28_998, 28_999]
      assert 28_998 in CreatureAbilities.spell_ids(26_040)
      assert CreatureCombat.auto_attacks(32_531, 29_203) == [28_998, 28_999]
    end

    test "a rifle's shot, which hits as it starts, is one its model can play" do
      {model, 0} = Store.display_model(26_285)
      sequence = Store.spell_sequence(@rifle)
      assert Store.model_event_ms(model, sequence, 2) == 0
      assert Store.model_plays?(model, sequence)
    end

    test "whose model cannot swing its weapon strikes in the nearest way it can" do
      # The pell have no two-handed swing (Thundercall Warrior); the mechari no pistol shot (Analyst Spector), but a
      # rifle's; the lopp no staff (Wigwalli Guard); the aurin neither a two- nor a one-handed swing (Road Warrior).
      assert [@sword_1h | _] = CreatureCombat.auto_attacks(16_613, 22_432)
      assert [@rifle] = CreatureCombat.auto_attacks(26_084, 26_606)
      assert [@two_handed | _] = CreatureCombat.auto_attacks(25_100, 28_129)
      assert [@unarmed | _] = CreatureCombat.auto_attacks(40_119, 27_037)
    end

    test "of a family with an attack of its own keeps that one" do
      # Bloodtalon Pummeler, a falkrin with a greatsword: the falkrin's own swing (5968).
      assert {51, 2} = Store.held_weapon(23_793)
      assert [5_968 | _] = CreatureCombat.auto_attacks(23_793, 22_751)
    end

    test "nine in ten of those whose archived list names a shared attack strike with that kind of weapon" do
      armed =
        for %{ID: id, creature2DisplayGroupId: group} <-
              Store.list(:creatures_full) |> Enum.map(&Map.put(&1, :ID, &1[:ID] || &1[:id])),
            Store.held_weapon(id) != nil,
            kinds = listed_kinds(id),
            kinds != [],
            [swing | _] <- [CreatureCombat.auto_attacks(id, Store.display_info_for_group(group))],
            # (one that swings its family's own attack strikes with none of them)
            do: kind(swing) in kinds

      assert length(armed) > 350
      assert Enum.count(armed, & &1) / length(armed) > 0.9
    end
  end

  test "a creature's animations are the ones of the weapon it holds" do
    unit = %{type: :creature, creature_id: 57_076, display_info: 24_356}
    {model, 0} = Store.display_model(24_356)
    assert HitTiming.caster_model(unit) == {model, 2}
    assert HitTiming.caster_model(%{unit | creature_id: 13_684}) == {model, 0}
    assert HitTiming.caster_model(Map.delete(unit, :creature_id)) == {model, 0}
  end

  # The attacks a spawned creature fights with (its profile when it enters a fight), as it was captured.
  defp fight_attacks(creature_id) do
    spawn =
      Enum.find_value(Store.get_all_spawn_zones(), fn zone ->
        Enum.find(Map.get(zone, :creature_spawns, []), &(&1.creature_id == creature_id))
      end)

    assert spawn, "no captured spawn of #{creature_id}"

    c = %{
      entity: %BezgelorCore.Entity{
        guid: 1,
        type: :creature,
        creature_id: creature_id,
        display_info: spawn.display_info,
        faction: spawn.faction1,
        level: 10,
        position: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100
      },
      ai: BezgelorCore.AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
      spawn_def: %{
        faction1: spawn.faction1,
        faction2: spawn.faction2,
        entity_type: spawn.entity_type
      }
    }

    CreatureCombat.entered_combat(
      %{c | ai: BezgelorCore.AI.enter_combat(c.ai, 10)},
      {0.0, 0.0, 0.0}
    ).profile.attacks
  end

  # What the shared attacks of a list are made with, by the names the designers gave them.
  defp listed_kinds(creature_id),
    do: for(id <- CreatureAbilities.spell_ids(creature_id), kind = kind(id), uniq: true, do: kind)

  defp kind(spell4_id) do
    with {:ok, %{description: d}} when is_binary(d) <- Store.get(:spells, spell4_id),
         true <- d =~ ~r/Humanoid Shared/ and d =~ ~r/auto.?attack/i do
      Enum.find_value(
        [
          {~r/Rifle|Crossbow/, :rifle},
          {~r/Pistols/, :pistols},
          {~r/Staff/, :staff},
          {~r/Claws/, :claws},
          {~r/Paddles/, :paddles},
          {~r/1H/, :one_handed},
          {~r/2H|Scythe/, :two_handed},
          {~r/Unarmed/, :unarmed}
        ],
        fn {pattern, kind} -> d =~ pattern && kind end
      )
    else
      _ -> nil
    end
  end
end
