defmodule BezgelorWorld.CreaturePropertiesTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Spell.DamageCalculator

  # Creature2 30515 (a Northern Wilds hostile): archetype, difficulty and tier rows.
  @creature 30515

  defp multiplier(table, id, property) do
    {:ok, %{multipliers: m}} = Store.get(table, id)
    Enum.at(m, property)
  end

  defp default(creature, level, property) do
    {:ok, c} = Store.get(:creatures, creature)
    {:ok, %{values: row}} = Store.get(:creature_levels, level)

    Enum.at(row, property) * multiplier(:creature_archetypes, c.archetype_id, property) *
      multiplier(:creature_difficulties, c.difficulty_id, property) *
      multiplier(:creature_tiers, c.tier_id, property)
  end

  test "level properties x archetype x difficulty x tier" do
    for p <- [0, 35, 40, 42] do
      assert_in_delta CreatureProperties.property(@creature, 4, p), default(@creature, 4, p), 1.0e-6
    end
  end

  test "max health is BaseHealth plus 14 x Stamina" do
    expected = default(@creature, 4, 7) + 14 * default(@creature, 4, 40)

    assert_in_delta CreatureProperties.property(@creature, 4, 7), expected, 1.0e-6
    assert CreatureProperties.max_health(@creature, 4) == trunc(expected)
  end

  # The Health stat the retail servers sent (NexusForever world database captures,
  # final live era) and archived Jabbithole pages: docs/design/semantic-registry.md.
  test "max health equals the retail captures" do
    # Creature 30515 captured at level 21 and 22 (12 spawns each)
    assert CreatureProperties.max_health(@creature, 21) == 6705
    assert CreatureProperties.max_health(@creature, 22) == 7220
  end

  test "a BaseHealth override replaces the default, without multipliers" do
    # 58835 (difficulty 3, archetype 25) has BaseHealth 1200 in
    # Creature2OverrideProperties; captured at level 38 with 3937 health.
    assert CreatureProperties.max_health(58_835, 38) == 3937
    stamina = default(58_835, 38, 40)
    assert_in_delta CreatureProperties.property(58_835, 38, 7), 1200 + 14 * stamina, 1.0e-6
  end

  test "Stormtalon's Lair bosses match the archived normal-mode health" do
    # Jabbithole (Drop 5): Stormtalon 225,000, Blade-Wind 117,590, Aethros 137,250 at level 20
    assert CreatureProperties.max_health(17_163, 20) == 225_000
    assert CreatureProperties.max_health(17_160, 20) == 117_590
    assert CreatureProperties.max_health(17_166, 20) == 137_250
  end

  test "a creature's own interrupt armor and recharge values replace the default" do
    # Stormtalon: -1 (he can't be interrupted outside his windows), the row gives 2
    assert CreatureProperties.property(17_163, 20, 44) == -1.0
    assert_in_delta default(17_163, 20, 44), 2.0, 0.01

    # Kythria (59545): 3 armor, all 3 back after 10 s; the row gives 5 s and 2 points
    assert for(p <- [44, 45, 46], do: CreatureProperties.property(59_545, 50, p)) == [3.0, 10_000.0, 3.0]
    assert default(59_545, 50, 45) == 5_000.0
    assert_in_delta default(59_545, 50, 46), 2.0, 0.01
  end

  # docs/research/2026-12-22-creature-armor-overrides.md
  describe "armor (42)" do
    test "a creature's own armor of 0 replaces the default" do
      # Phageborn Plasma Leech 49695, the Terminite Genetic Mutation 50843
      for creature <- [49_695, 50_843] do
        assert CreatureProperties.property(creature, 50, 42) == 0.0
        assert CreatureProperties.properties(creature, 50)[42] == 0.0
        assert default(creature, 50, 42) > 4_000
      end
    end

    test "an own armor above 0 is held: every such creature keeps the default" do
      held = for %{id: id, properties: list} <- Store.list(:creature_overrides), [42, own] <- list, own > 0, do: {id, own}
      assert length(held) > 400
      # Darkspur Goon 23808, below the default
      assert Enum.any?(held, &match?({23_808, _}, &1))

      for {creature, _own} <- held, {:ok, _} <- [Store.get(:creatures, creature)] do
        table = CreatureProperties.table_value(creature, 50, 42)
        assert CreatureProperties.property(creature, 50, 42) == table, "creature #{creature}"
        assert CreatureProperties.properties(creature, 50)[42] == table, "creature #{creature}"
      end

      assert_in_delta CreatureProperties.table_value(23_808, 50, 42), default(23_808, 50, 42), 1.0e-6
    end

    test "seven adventure bosses whose own armor would halve their fight keep the default, their own shield counts" do
      # Hycrest: the Field Intelligence Agent, Arsenax Severus (twice); the Siege: the Exile Warbot, the FCON Defense
      # Tank, Sergeant Berog; War of the Wilds: Lord Hoarfrost, Glaciax
      bosses = [{18_445, 15}, {17_928, 15}, {48_373, 15}, {21_544, 30}, {21_547, 30}, {21_549, 30}, {25_967, 25}, {25_968, 25}]

      for {creature, level} <- bosses do
        assert CreatureProperties.own_value(creature, 42) < default(creature, level, 42) * 0.6
        assert_in_delta CreatureProperties.property(creature, level, 42), default(creature, level, 42), 1.0e-3
        assert_in_delta CreatureProperties.properties(creature, level)[42], default(creature, level, 42), 1.0e-3
      end

      assert CreatureProperties.property(21_549, 30, 41) == 119_000.0
    end

    test "a creature without its own armor keeps the default" do
      # The Tentacle of Ohmna and another Genetic Mutation, in the same fight as the two above
      for creature <- [49_684, 50_841] do
        assert_in_delta CreatureProperties.property(creature, 50, 42), default(creature, 50, 42), 1.0e-6
        assert CreatureProperties.property(creature, 50, 42) > 4_000
      end
    end

    test "the Ultimate Symbiote keeps the default, as retail combat logs show" do
      assert CreatureProperties.own_value(56_185, 42) == 3000.0
      assert_in_delta CreatureProperties.property(56_185, 50, 42), default(56_185, 50, 42), 1.0e-6
      assert_in_delta CreatureProperties.properties(56_185, 50)[42], default(56_185, 50, 42), 1.0e-6
    end

    test "the Dominion's champions of War of the Wilds keep the default armor, on veteran too" do
      # Krule, Umbra, Healos and a Phantasmal Clone
      for creature <- [25_711, 25_714, 25_704, 44_269] do
        assert CreatureProperties.own_value(creature, 42) > 3_000
        assert_in_delta CreatureProperties.property(creature, 25, 42), default(creature, 25, 42), 1.0e-6
        assert_in_delta CreatureProperties.properties(creature, 25)[42], default(creature, 25, 42), 1.0e-6
        assert CreatureProperties.property(creature, 25, 41) == CreatureProperties.own_value(creature, 41)
      end

      # Lectro on veteran
      assert CreatureProperties.own_value(52_433, 42) == 13_500.0
      assert_in_delta CreatureProperties.property(52_433, 50, 42), default(52_433, 50, 42), 1.0e-6
    end

    test "damage against the Plasma Leech and the Tentacle of Ohmna differs as in the retail logs" do
      # Five retail raids: the Leech takes 1.25 to 1.45 times the damage of the Tentacle.
      [leech, tentacle] =
        for creature <- [49_695, 49_684] do
          unit = %{level: 50, properties: CreatureProperties.properties(creature, 50)}
          1.0 - DamageCalculator.mitigation(unit, 1)
        end

      assert leech == 1.0
      assert_in_delta leech / tentacle, 1.35, 0.1
    end
  end

  test "an XpMultiplier override replaces the default, at any level" do
    # Dominion Ultrabot (a Superior, 1.75): 0.4 of its own.
    for level <- [1, 6, 50] do
      assert_in_delta CreatureProperties.property(12_526, level, 131), 0.4, 1.0e-6
      assert_in_delta CreatureProperties.properties(12_526, level)[131], 0.4, 1.0e-6
    end

    # Pinewrath Branchsnapper, a Superior without one.
    assert CreatureProperties.property(61_576, 11, 131) == 1.75
  end

  test "overrides of other properties are not applied yet" do
    # Move speed (#240), Lightning Two-Toes: the value stands in the creature's row, the property keeps the default
    own = CreatureProperties.own_value(8_151, 100)
    default = CreatureProperties.property(8_151, 20, 100)
    assert is_number(own) and abs(own - default) > 0.01
  end

  test "properties from 100 up use the last CreatureLevel row" do
    last = length(Store.list(:creature_levels))
    {:ok, %{values: row}} = Store.get(:creature_levels, last)
    {:ok, c} = Store.get(:creatures, @creature)

    expected =
      Enum.at(row, 1) * multiplier(:creature_archetypes, c.archetype_id, 101) *
        multiplier(:creature_difficulties, c.difficulty_id, 101) *
        multiplier(:creature_tiers, c.tier_id, 101)

    assert_in_delta CreatureProperties.property(@creature, 4, 101), expected, 1.0e-6
  end

  test "properties/2 agrees with property/3" do
    all = CreatureProperties.properties(@creature, 4)
    assert map_size(all) == 200

    for p <- [0, 7, 35, 40, 42, 101, 141, 175] do
      assert_in_delta all[p], CreatureProperties.property(@creature, 4, p), 1.0e-9
    end

    for p <- [7, 40, 44] do
      assert_in_delta CreatureProperties.properties(58_835, 38)[p], CreatureProperties.property(58_835, 38, p), 1.0e-9
    end
  end

  test "health grows with level" do
    assert CreatureProperties.max_health(@creature, 10) >
             CreatureProperties.max_health(@creature, 4)
  end
end
