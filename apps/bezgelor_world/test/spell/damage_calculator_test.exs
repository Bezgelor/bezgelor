defmodule BezgelorWorld.Spell.DamageCalculatorTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DamageCalculator}
  alias BezgelorWorld.Test.SpellPacketDecode

  # Kick's damage effect (Spell4Effects 140383): multiplier 1.0 (dataBits00 =
  # 1.0f), AssaultPower x 0.0656 + SupportPower x 0.0656 + PerLevel x 4.16.
  # No spell (0): Kick itself (58591) is a forced hit (`hit_rules/1`), and these tests roll crits and deflects.
  @kick_damage %{
    id: 140_383,
    spellId: 0,
    targetFlags: 4,
    effectType: 8,
    damageType: 1,
    dataBits00: 1_065_353_216,
    parameterType00: 12,
    parameterType01: 13,
    parameterType02: 10,
    parameterValue00: 0.0656,
    parameterValue01: 0.0656,
    parameterValue02: 4.16
  }

  @player %{level: 3, health: 300, max_health: 300, properties: %{}}
  @mob %{level: 3, health: 250, max_health: 250, shield: 0, max_shield: 0, properties: %{}}

  # Variance roll 100% and every chance roll fails.
  defp fixed(variance \\ 100, chance_roll \\ 9_999) do
    fn
      95, 103 -> variance
      1, 10_000 -> chance_roll
    end
  end

  defp hit_damage(attacker, victim, effect, opts \\ []) do
    opts = Keyword.put(opts, :random, fixed())

    assert {:hit, %{adjusted_damage: amount}} =
             DamageCalculator.calculate(attacker, victim, effect, opts)

    amount
  end

  test "base damage follows the effect's parameters" do
    # round(0 AP + 0 SP) + (0 + 3 x 4.16) x 1.0 = 12.48 -> 12
    assert DamageCalculator.base_damage(@player, @mob, @kick_damage) == 12

    strong = %{@player | properties: %{35 => 1_000.0}}
    # The client rounds the stat part half away from zero (EffectValue,
    # 0x140566d40): round(1000 x 0.25 x 0.0656 = 16.4) = 16; 16 + 12.48 = 28.48 -> 28
    assert DamageCalculator.base_damage(strong, @mob, @kick_damage) == 28
  end

  test "a plain hit" do
    assert {:hit, d} = DamageCalculator.calculate(@player, @mob, @kick_damage, random: fixed())

    assert d == %{
             damage_type: 1,
             combat_result: 2,
             raw_damage: 12,
             raw_scaled_damage: 12,
             adjusted_damage: 12,
             shield_absorb_amount: 0,
             absorbed_amount: 0,
             glance_amount: 0,
             target_vulnerable: false
           }
  end

  test "Vigor adds rating and base, then scales damage by the attacker's current health" do
    effect = %{@kick_damage | parameterValue02: 20.0}
    # At level 50, GameFormula 1244 gives 17.5 points for this rating, plus 7.5 from BaseVigor.
    attacker = %{@player | level: 50, properties: %{57 => 6_250, 196 => 0.075}}
    opts = [random: fixed()]

    for {health, expected} <- [{300, 1_250}, {150, 1_125}, {0, 1_000}] do
      assert {:hit, %{raw_damage: 1_000, adjusted_damage: ^expected}} =
               DamageCalculator.calculate(%{attacker | health: health}, @mob, effect, opts)
    end

    assert {:hit, %{adjusted_damage: 1_000}} =
             DamageCalculator.calculate(%{attacker | properties: %{}}, @mob, effect, opts)

    assert {:hit, %{adjusted_damage: 1_000}} =
             DamageCalculator.calculate(%{attacker | max_health: 0}, @mob, effect, opts)
  end

  test "Tenacity adds rating and base, then scales damage by the target's missing health" do
    effect = %{@kick_damage | parameterValue02: 20.0}
    # At level 50, GameFormula 2378 gives 17.5 points for this rating, plus 7.5 from BaseTenacity.
    attacker = %{@player | level: 50, properties: %{168 => 6_250, 147 => 0.075}}
    mob = %{@mob | health: 200, max_health: 200}

    for {health, expected} <- [{200, 1_000}, {100, 1_125}, {0, 1_250}] do
      assert {:hit, %{raw_damage: 1_000, adjusted_damage: ^expected}} =
               DamageCalculator.calculate(attacker, %{mob | health: health}, effect, random: fixed())
    end

    assert hit_damage(%{attacker | properties: %{}}, %{mob | health: 1}, effect) == 1_000
    assert hit_damage(attacker, %{mob | health: 0, max_health: 0}, effect) == 1_000
  end

  describe "the spell's rule on crits and deflects (Spell4HitResults)" do
    # Every roll that has a chance succeeds.
    @sure [random: &__MODULE__.sure/2]
    @crits %{102 => 1.0, 127 => 1.5}
    @deflects %{101 => 1.0}

    def sure(95, 103), do: 100
    def sure(1, 10_000), do: 1

    defp of(spell4_id), do: %{@kick_damage | spellId: spell4_id}

    test "a spell without a rule rolls both" do
      # Quick Draw 49040 (row 1).
      assert DamageCalculator.hit_rules(of(49_040)) == %{deflect: true, crit: :rolled}
      attacker = %{@player | properties: @crits}
      assert {:hit, %{combat_result: 1}} = DamageCalculator.calculate(attacker, @mob, of(49_040), @sure)
      victim = %{@mob | properties: @deflects}
      assert DamageCalculator.calculate(attacker, victim, of(49_040), @sure) == :deflect
    end

    test "a forced hit neither crits nor is deflected, not even with a certain crit" do
      attacker = %{@player | properties: @crits}
      victim = %{@mob | properties: @deflects}

      # Gravity Swell (row 12), Collapse and Stagger (row 3), Tornado Alley, Phase Punch.
      for id <- [62_736, 39_373, 38_781, 39_982, 45_371] do
        assert {:hit, %{combat_result: 2}} = DamageCalculator.calculate(attacker, victim, of(id), @sure)

        assert {:hit, %{combat_result: 2}} =
                 DamageCalculator.calculate(attacker, victim, of(id), [forced_crit: true] ++ @sure)

        blind = Map.put(attacker, :deflected_chance, 1.0)
        assert {:hit, _} = DamageCalculator.calculate(blind, victim, of(id), @sure)
      end
    end

    test "Dual Fire, Dual Shock, Shield Surge and Pyrokinetic Flame are deflected only when blinded" do
      attacker = %{@player | properties: @crits}
      victim = %{@mob | properties: @deflects}

      for id <- [49_568, 47_805, 60_314, 43_973] do
        assert {:hit, %{combat_result: 1}} = DamageCalculator.calculate(attacker, victim, of(id), @sure)
        blind = Map.put(attacker, :deflected_chance, 1.0)
        assert DamageCalculator.calculate(blind, victim, of(id), @sure) == :deflect
      end
    end

    test "a spell that never crits can still be deflected" do
      # Thunderfoot's Pulverize (row 11).
      attacker = %{@player | properties: @crits}
      assert {:hit, %{combat_result: 2}} = DamageCalculator.calculate(attacker, @mob, of(36_283), @sure)

      assert DamageCalculator.calculate(attacker, %{@mob | properties: @deflects}, of(36_283), @sure) ==
               :deflect
    end

    test "a spell that always crits does so without a crit chance" do
      # "Savage Strikes - Damage - Force Crit" (row 4).
      victim = %{@mob | properties: @deflects}
      assert {:hit, %{combat_result: 1}} = DamageCalculator.calculate(@player, victim, of(55_202), random: fixed())
    end

    test "a heal follows its rule too" do
      heal = &%{of(&1) | effectType: 10, damageType: 4}
      healer = %{@player | properties: @crits}
      assert %{combat_result: 1} = DamageCalculator.heal(healer, @mob, heal.(49_040), @sure)
      assert %{combat_result: 2} = DamageCalculator.heal(healer, @mob, heal.(38_781), @sure)
    end
  end

  test "the extra hit rolls its own critical hit" do
    effect = %{@kick_damage | parameterValue02: 20.0}
    properties = %{154 => 1.0, 112 => 0.5, 102 => 0.5, 127 => 2.0}
    attacker = %{@player | level: 50, properties: properties}

    # The order of the rolls: deflect, multi-hit, the extra hit's crit, the hit's crit, glance.
    rolls = fn list ->
      {:ok, agent} = Agent.start_link(fn -> list end)

      fn
        95, 103 -> 100
        1, 10_000 -> Agent.get_and_update(agent, fn [h | t] -> {h, t} end)
      end
    end

    calc = &DamageCalculator.calculate(attacker, @mob, &1, random: rolls.(&2))

    assert {:hit, %{combat_result: 2, adjusted_damage: 1_000, multi_hit: multi}} = calc.(effect, [9_999, 1, 1, 9_999])
    assert %{combat_result: 1, raw_damage: 500, raw_scaled_damage: 1_000} = multi

    assert {:hit, %{combat_result: 1, adjusted_damage: 2_000, multi_hit: multi}} = calc.(effect, [9_999, 1, 9_999, 1])
    assert %{combat_result: 2, raw_scaled_damage: 500} = multi
  end

  test "Vigor scales the extra hit and periodic damage without scaling heals or exact damage" do
    effect = %{@kick_damage | parameterValue02: 20.0}

    attacker = %{
      @player
      | level: 50,
        health: 150,
        properties: %{196 => 0.2, 154 => 1.0, 112 => 0.5}
    }

    opts = [random: fixed()]

    assert {:hit, %{adjusted_damage: 1_100, multi_hit: %{raw_scaled_damage: 550}}} =
             DamageCalculator.calculate(attacker, @mob, effect, opts)

    periodic_opts = Keyword.put(opts, :periodic, true)

    assert {:hit, %{adjusted_damage: 1_100} = tick} =
             DamageCalculator.calculate(attacker, @mob, effect, periodic_opts)

    refute Map.has_key?(tick, :multi_hit)

    assert {:hit, %{adjusted_damage: 250}} =
             DamageCalculator.calculate(attacker, @mob, effect, exact: true, share: 0.25)

    heal = %{effect | effectType: 10, damageType: 4}
    assert %{adjusted_damage: 1_000} = DamageCalculator.heal(attacker, @mob, heal, opts)
  end

  test "the victim's Damage Taken Multiplier (159-161) changes a hit of its own damage type only" do
    attacker = %{@player | properties: %{35 => 10_000.0}}
    {:hit, plain} = DamageCalculator.calculate(attacker, @mob, @kick_damage, random: fixed())

    hit = fn properties ->
      {:hit, d} = DamageCalculator.calculate(attacker, %{@mob | properties: properties}, @kick_damage, random: fixed())
      d.adjusted_damage
    end

    # Kick is Physical (1): property 159.
    assert hit.(%{159 => 0.5}) == round(plain.adjusted_damage * 0.5)
    assert hit.(%{159 => 1.25}) == round(plain.adjusted_damage * 1.25)
    assert hit.(%{160 => 0.5}) == plain.adjusted_damage
    assert hit.(%{159 => -1.0}) == 0
  end

  test "variance scales the damage between 95% and 102%" do
    attacker = %{@player | properties: %{35 => 10_000.0}}
    base = DamageCalculator.base_damage(attacker, @mob, @kick_damage)

    {:hit, low} = DamageCalculator.calculate(attacker, @mob, @kick_damage, random: fixed(95))
    {:hit, high} = DamageCalculator.calculate(attacker, @mob, @kick_damage, random: fixed(102))

    assert low.adjusted_damage == trunc(base * 0.95)
    assert high.adjusted_damage == trunc(base * 1.02)
  end

  test "armor mitigates (50 / level x 0.008 x armor / 100, capped at 75%)" do
    armored = %{@mob | properties: %{42 => 300.0}}
    attacker = %{@player | properties: %{35 => 10_000.0}}
    base = DamageCalculator.base_damage(attacker, armored, @kick_damage)

    {:hit, d} = DamageCalculator.calculate(attacker, armored, @kick_damage, random: fixed())
    # 50 / 3 x 0.008 x 300 / 100 = 0.4
    assert d.adjusted_damage == round(base * 0.6)

    tank = %{@mob | properties: %{42 => 100_000.0}}
    {:hit, d} = DamageCalculator.calculate(attacker, tank, @kick_damage, random: fixed())
    assert d.adjusted_damage == round(base * 0.25)
  end

  test "a share of the target's health whose row pierces all armor is not mitigated" do
    # Bomb-O-Tron (Spell4 76342): 75% of the target's maximum health, armor pierce 1.0 (dataBits04).
    share = %{
      id: 1,
      spellId: 76_342,
      targetFlags: 4,
      effectType: 8,
      damageType: 1,
      dataBits00: 1_065_353_216,
      dataBits04: 1_065_353_216,
      parameterType00: 7,
      parameterValue00: 0.75
    }

    armored = %{@mob | max_health: 4_000, health: 4_000, properties: %{42 => 300.0}}
    assert DamageCalculator.health_share?(share)
    refute DamageCalculator.health_share?(@kick_damage)

    {:hit, d} = DamageCalculator.calculate(@player, armored, share, random: fixed())
    assert d.adjusted_damage == 3_000

    # Kick on the same victim is still mitigated.
    attacker = %{@player | properties: %{35 => 10_000.0}}
    base = DamageCalculator.base_damage(attacker, armored, @kick_damage)
    {:hit, kick} = DamageCalculator.calculate(attacker, armored, @kick_damage, random: fixed())
    assert kick.adjusted_damage == round(base * 0.6)
  end

  test "a share of the target's health with no armor pierce of its own is mitigated" do
    # Super-Invulnotron's Explosion (Spell4 77139): 50% of the target's maximum health, no dataBits04.
    # Retail: 1,116 + 371 shield on a level 10 character with 4,730 health and 35.84% mitigation.
    blast = %{id: 1, spellId: 77_139, targetFlags: 4, effectType: 8, damageType: 2, dataBits00: 1_065_353_216, parameterType00: 7, parameterValue00: 0.5}
    armored = %{@mob | max_health: 4_000, health: 4_000, properties: %{42 => 300.0}}
    mitigated = DamageCalculator.mitigation(armored, 2)

    assert DamageCalculator.row_pierce(blast) == 0.0
    assert mitigated > 0.0
    {:hit, d} = DamageCalculator.calculate(@player, armored, blast, random: fixed())
    assert d.adjusted_damage == round(2_000 * (1 - mitigated))

    # Half the row's pierce leaves half the mitigation.
    half = Map.put(blast, :dataBits04, 1_056_964_608)
    assert DamageCalculator.row_pierce(half) == 0.5
    {:hit, d} = DamageCalculator.calculate(@player, armored, half, random: fixed())
    assert d.adjusted_damage == round(2_000 * (1 - mitigated * 0.5))
  end

  test "a row that mixes a share of health with stat parameters is an ordinary hit" do
    # Aethros's Tempest (Spell4 39682): 80% of maximum health plus 2.0 assault power.
    mixed = %{id: 1, spellId: 39_682, targetFlags: 4, effectType: 8, damageType: 3, dataBits00: 1_065_353_216, parameterType00: 7, parameterValue00: 0.8, parameterType01: 12, parameterValue01: 2.0}
    refute DamageCalculator.health_share?(mixed)
  end

  test "a share of the target's health does not crit" do
    # Flameling Detonate (Spell4 76781): 25% of the target's maximum health.
    share = %{id: 1, spellId: 76_781, targetFlags: 4, effectType: 8, damageType: 3, dataBits00: 1_065_353_216, parameterType00: 7, parameterValue00: 0.25}
    critter = %{@player | properties: %{102 => 0.5, 35 => 10_000.0}}
    victim = %{@mob | max_health: 4_000, health: 4_000}

    assert {:hit, %{combat_result: result, adjusted_damage: 1_000}} =
             DamageCalculator.calculate(critter, victim, share, random: fixed(100, 1))

    refute result == 1
  end

  test "a row that always crits does, a share of the target's health too" do
    # Insta-Gib (Spell4 64892): 300 % of the target's maximum health, dataBits06 10000; the attacker has no crit chance.
    gib = %{
      id: 1,
      spellId: 64_892,
      targetFlags: 2,
      effectType: 8,
      damageType: 2,
      dataBits00: 1_065_353_216,
      dataBits04: 1_065_353_216,
      dataBits06: 10_000,
      parameterType00: 7,
      parameterValue00: 3.0
    }

    victim = %{@mob | max_health: 4_000, health: 4_000}

    assert {:hit, %{combat_result: 1, adjusted_damage: amount}} =
             DamageCalculator.calculate(@player, victim, gib, random: fixed())

    # (the critical hit's severity, 150 % by default)
    assert amount == 18_000

    # Another value of the field says nothing of a critical hit (the spell's own rule does: row 4, `hit_rules/1`).
    assert {:hit, %{combat_result: 2, adjusted_damage: 12_000}} =
             DamageCalculator.calculate(@player, victim, %{gib | dataBits06: 3, spellId: 0}, random: fixed())
  end

  test "both Breaching Strikes hits bypass 20% of known armor" do
    attacker = %{@player | level: 50, properties: %{35 => 10_000.0}}
    unarmored = %{@mob | level: 50}
    armored = put_in(unarmored.properties[42], 6_000.0)
    mitigation = DamageCalculator.mitigation(armored, 1)
    assert_in_delta mitigation, 0.364, 0.001

    # The two base-rank children each advertise 20%, not one bonus on the parent.
    for id <- [177_393, 96_242] do
      assert {:ok, %{damageType: 1, dataBits04: 1_045_220_557} = effect} =
               Store.get(:spell4_effects, id)

      without_pierce = %{effect | dataBits04: 0}
      base = hit_damage(attacker, unarmored, without_pierce)
      assert base > 0
      assert hit_damage(attacker, unarmored, effect) == base
      assert hit_damage(attacker, armored, without_pierce) == round(base * (1 - mitigation))
      assert hit_damage(attacker, armored, effect) == round(base * (1 - mitigation * 0.8))

      # The existing Armor Pierce base (122) stacks additively, capped at 100%.
      piercing = put_in(attacker.properties[122], 0.25)
      assert hit_damage(piercing, armored, effect) == round(base * (1 - mitigation * 0.55))
      assert hit_damage(put_in(attacker.properties[122], 0.9), armored, effect) == base
    end
  end

  test "the Warrior gadget Bellow bypasses its documented 50% of armor" do
    assert {:ok, %{damageType: 1, dataBits04: 1_056_964_608} = effect} =
             Store.get(:spell4_effects, 124_416)

    armored = %{@mob | properties: %{42 => 300.0}}
    mitigation = DamageCalculator.mitigation(armored, 1)
    base = hit_damage(@player, @mob, effect)
    assert base > 0

    assert hit_damage(@player, armored, %{effect | dataBits04: 0}) ==
             round(base * (1 - mitigation))

    assert hit_damage(@player, armored, effect) == round(base * (1 - mitigation * 0.5))
  end

  test "an unverified 1.0 damage row does not bypass armor" do
    # Effect 6512 (spell 161) has a nonzero damage base and an unconfirmed 1.0 field. It is not a share of
    # the target's health: such a row pierces as much armor as its row says (Protogames Academy, PR #1590),
    # which the Loftite Railgun's 45735 (a 100% health share) used here before now does.
    assert {:ok, %{damageType: 1, dataBits04: 1_065_353_216} = effect} =
             Store.get(:spell4_effects, 6_512)

    refute DamageCalculator.health_share?(effect)

    armored = %{@mob | properties: %{42 => 300.0}}
    armor_hit = hit_damage(@player, armored, effect)
    assert armor_hit == hit_damage(@player, armored, %{effect | dataBits04: 0})
    assert armor_hit < hit_damage(@player, @mob, effect)
  end

  test "the documented 100% Stalker rune bypasses armor even on a periodic tick" do
    assert {:ok, %{damageType: 1, dataBits04: 1_065_353_216} = effect} =
             Store.get(:spell4_effects, 228_151)

    attacker = %{@player | properties: %{35 => 10_000.0}}
    armored = %{@mob | properties: %{42 => 300.0}}
    opts = [periodic: true]
    base = hit_damage(attacker, @mob, effect, opts)
    assert hit_damage(attacker, armored, effect, opts) == base
    assert hit_damage(attacker, armored, %{effect | dataBits04: 0}, opts) < base
  end

  test "attack category and damage school select separate outgoing multipliers" do
    attacker = %{@player | level: 50, properties: %{0 => 100.0, 35 => 10_000.0}}
    modifiers = %{138 => 1.5, 139 => 1.75, 140 => 2.0, 141 => 1.25, 142 => 1.125, 143 => 1.375}
    empowered = %{attacker | properties: Map.merge(attacker.properties, modifiers)}

    # Relentless Strikes, Pulse Blast, Gamma Rays, Charged Shot C1, Quick Draw,
    # Concentrated Blade and an unarmed auto-attack.
    for {id, damage_type, category_factor, school_factor} <- [
          {177_056, 1, 1.5, 1.25},
          {79_090, 1, 1.75, 1.25},
          {69_127, 2, 1.75, 1.125},
          {83_529, 3, 1.75, 1.375},
          {99_526, 1, 2.0, 1.25},
          {103_005, 3, 2.0, 1.375},
          {12_570, 1, 1.0, 1.25}
        ] do
      assert {:ok, %{damageType: ^damage_type} = effect} = Store.get(:spell4_effects, id)
      base = DamageCalculator.base_value(attacker, @mob, effect)
      assert base > 0
      assert hit_damage(empowered, @mob, effect) == trunc(base * school_factor * category_factor)
    end
  end

  test "Smackdown's main proxy uses Melee instead of Spell only under its own root" do
    assert {:ok, %{id: root}} = Store.get_spell4_for_tier(37_482, 1)
    effect = Enum.find(Store.get_spell4_effects(29_541), &(&1.effectType == 8))
    attacker = %{@player | properties: %{35 => 10_000.0, 138 => 1.5, 140 => 2.0}}
    base = DamageCalculator.base_value(attacker, @mob, effect)
    assert base > 0
    assert hit_damage(attacker, @mob, effect, root_spell4_id: root) == trunc(base * 1.5)
    assert hit_damage(attacker, @mob, effect) == trunc(base * 2.0)
  end

  test "a Spell-category type-zero hit does not apply property 140 twice" do
    assert {:ok, effect} = Store.get(:spell4_effects, 99_526)
    type_zero = %{effect | damageType: 0}
    attacker = %{@player | properties: %{35 => 10_000.0}}
    empowered = put_in(attacker.properties[140], 1.5)
    base = DamageCalculator.base_value(attacker, @mob, type_zero)
    assert base > 0
    assert hit_damage(empowered, @mob, type_zero) == trunc(base * 1.5)
  end

  test "deflect" do
    dodgy = %{@mob | properties: %{101 => 0.5}}

    assert :deflect ==
             DamageCalculator.calculate(@player, dodgy, @kick_damage, random: fixed(100, 1))
  end

  test "crit uses the 150% severity multiplier" do
    critter = %{@player | properties: %{102 => 0.5, 35 => 10_000.0}}
    base = DamageCalculator.base_damage(critter, @mob, @kick_damage)

    assert {:hit, %{combat_result: 1, adjusted_damage: dmg}} =
             DamageCalculator.calculate(critter, @mob, @kick_damage, random: fixed(100, 1))

    assert dmg == round(base * 1.5)
  end

  test "shields absorb up to ShieldMitigationMax of the damage" do
    shielded = %{@mob | shield: 5, properties: %{175 => 0.5}}

    {:hit, d} = DamageCalculator.calculate(@player, shielded, @kick_damage, random: fixed())
    assert d.shield_absorb_amount == 5
    assert d.adjusted_damage == 7
  end

  test "a delayed roll spends only the impact shield and absorb before reporting damage" do
    caster =
      Map.merge(@player, %{
        guid: 1,
        type: :player,
        pvp_team: 0,
        pvp_active: true,
        properties: %{48 => 120}
      })

    target = Map.merge(@mob, %{guid: 2, type: :player, shield: 100, properties: %{175 => 1.0}})
    effect = %{@kick_damage | parameterValue02: 100.0}

    assert {:hit, %{adjusted_damage: 300, shield_absorb_amount: 0} = roll} =
             DamageCalculator.calculate(caster, target, effect,
               random: fixed(),
               defer_shield: true
             )

    hit = %{
      roll: roll,
      caster: caster,
      effect: effect,
      spell4: %{id: effect.spellId},
      source: %{spell4_id: effect.spellId, root_spell4_id: 0},
      announce_cast_id: 17
    }

    # The launch shield is gone for the first hit. For the second, the live
    # shield takes 25% and PvP scaling affects the remainder, not its debit.
    for {live_shield, share, team, absorb, shield_used, dealt} <- [
          {0, 1.0, nil, 200, 0, 100},
          {200, 0.25, 1, 80, 75, 190}
        ] do
      target =
        Map.merge(target, %{
          shield: live_shield,
          properties: %{175 => share},
          absorb: absorb,
          pvp_team: team,
          pvp_active: true
        })

      actions = Caster.resolve_hit(target, hit)

      assert [{:to_all, :server_spell_effect_result_announce, packet}] =
               Enum.filter(
                 actions,
                 &match?({:to_all, :server_spell_effect_result_announce, _}, &1)
               )

      assert %{
               results: [
                 %{
                   adjusted_damage: ^dealt,
                   shield_absorb_amount: ^shield_used,
                   absorbed_amount: ^absorb
                 }
               ]
             } = SpellPacketDecode.effect_result_announce(packet)

      assert {:absorb_hit, 2, absorb, hit.source} in actions
      assert {:consume_absorb, 2, absorb} in actions
      damage_source = Map.merge(hit.source, %{damage_type: 1, periodic: false})
      assert {:damage, 2, dealt, damage_source} in actions

      assert for({:consume_shield, 2, amount} <- actions, do: amount) ==
               if(shield_used > 0, do: [shield_used], else: [])
    end
  end

  test "effects without a damage multiplier deal only their stat damage" do
    effect = %{effectType: 4, damageType: 1}
    assert DamageCalculator.base_damage(@player, @mob, effect) == 0
  end

  # -- the client's rating routine (0x140453b60) ------------------------------------

  describe "rating values (the client's formula)" do
    test "crit: 0.0025 x 50 / level percent per point, linear to the 30% soft cap" do
      # Level 50: 1500 rating is 3.75 percentage points (NexusForever: 375%).
      assert_in_delta DamageCalculator.rating_value(1231, 50, 1_500, 0.0), 0.0375, 1.0e-9
      # The soft cap is reached at 12000 rating (30%).
      assert_in_delta DamageCalculator.rating_value(1231, 50, 12_000, 0.0), 0.30, 1.0e-9
      # Lower levels get more per point.
      assert_in_delta DamageCalculator.rating_value(1231, 10, 100, 0.05), 0.05 + 0.0125, 1.0e-9
    end

    test "above the soft cap returns diminish and level off" do
      at_cap = DamageCalculator.rating_value(1231, 50, 12_000, 0.0)
      above = DamageCalculator.rating_value(1231, 50, 20_000, 0.0)
      far = DamageCalculator.rating_value(1231, 50, 1_000_000, 0.0)
      assert above > at_cap
      # Linear would be 50%; the curve gives less.
      assert above < 0.50
      # It levels off at 30 + k x pi x 7000 / 2 percent = 57.49%.
      assert_in_delta far, (30 + 0.0025 * :math.pi() * 7000 / 2) / 100, 0.005
    end

    test "armor is on the curve from the first point (soft cap 0), capped at 75%" do
      # The values the client's character sheet shows at level 50.
      assert_in_delta DamageCalculator.rating_value(1234, 50, 1_500, 0.0), 0.116, 0.001
      assert_in_delta DamageCalculator.rating_value(1234, 50, 6_000, 0.0), 0.364, 0.001
      assert_in_delta DamageCalculator.rating_value(1234, 50, 12_000, 0.0), 0.535, 0.001
      assert DamageCalculator.rating_value(1234, 1, 1_000_000, 0.0) == 0.75
    end

    test "a value never goes below 0 or above its hard cap" do
      assert DamageCalculator.rating_value(1235, 10, -50_000, 0.0) == 0.0
      assert DamageCalculator.rating_value(1235, 1, 50_000_000, 0.9) == 1.0
    end
  end

  describe "strikethrough, armor pierce, crit deflect and mitigation, vulnerability" do
    defp only_rolls(chance_roll), do: fn
      95, 103 -> 100
      1, 10_000 -> chance_roll
    end

    test "strikethrough takes from the victim's deflect" do
      dodgy = %{@mob | properties: %{101 => 0.10}}
      # Roll 900 of 10000: under 10% deflect, deflected.
      assert :deflect == DamageCalculator.calculate(@player, dodgy, @kick_damage, random: only_rolls(900))
      # 6% strikethrough leaves 4%: the same roll hits.
      striker = %{@player | properties: %{104 => 0.06}}
      assert {:hit, _} = DamageCalculator.calculate(striker, dodgy, @kick_damage, random: only_rolls(900))
    end

    test "a hit that cannot be deflected lands whatever the roll" do
      dodgy = %{@mob | properties: %{101 => 1.0}}
      assert :deflect == DamageCalculator.calculate(@player, dodgy, @kick_damage, random: only_rolls(1))
      assert {:hit, _} = DamageCalculator.calculate(@player, dodgy, @kick_damage, random: only_rolls(1), no_deflect: true)
    end

    test "a Blundering attacker is deflected that much more often, whatever its strikethrough" do
      # (Dirty Tricks' Blunder, 15%) Roll 1,400 of 10,000: under it, deflected; roll 1,600 is not.
      blundering = Map.put(@player, :deflected_chance, 0.15)
      roll = &DamageCalculator.calculate(blundering, @mob, @kick_damage, random: only_rolls(&1))

      assert roll.(1_400) == :deflect
      assert {:hit, _} = roll.(1_600)
    end

    test "strikethrough beyond the victim's deflect pierces armor" do
      armored = %{@mob | properties: %{42 => 300.0, 101 => 0.0}}
      attacker = %{@player | properties: %{35 => 10_000.0, 102 => 0.0}}
      {:hit, plain} = DamageCalculator.calculate(attacker, armored, @kick_damage, random: only_rolls(9_999))

      piercer = put_in(attacker.properties[104], 0.5)
      {:hit, pierced} = DamageCalculator.calculate(piercer, armored, @kick_damage, random: only_rolls(9_999))

      base = DamageCalculator.base_damage(attacker, armored, @kick_damage)
      mitigation = DamageCalculator.mitigation(armored, 1)
      assert plain.adjusted_damage == round(base * (1 - mitigation))
      assert pierced.adjusted_damage == round(base * (1 - mitigation * 0.5))
    end

    test "critical mitigation shrinks the crit bonus; crit deflect takes from crit chance" do
      critter = %{@player | properties: %{102 => 0.5, 35 => 10_000.0}}
      base = DamageCalculator.base_damage(critter, @mob, @kick_damage)
      tough = %{@mob | properties: %{157 => 0.5}}

      {:hit, d} = DamageCalculator.calculate(critter, tough, @kick_damage, random: only_rolls(1))
      assert d.combat_result == 1
      assert d.adjusted_damage == round(base * 1.25)

      # 50% crit chance less 50% crit deflect: never crits.
      deflector = %{@mob | properties: %{105 => 0.5}}
      {:hit, d} = DamageCalculator.calculate(critter, deflector, @kick_damage, random: only_rolls(1))
      assert d.combat_result == 2
    end

    test "a vulnerable victim (Moment of Opportunity) takes 50% more, and the log says so" do
      attacker = %{@player | properties: %{35 => 10_000.0, 102 => 0.0}}
      {:hit, plain} = DamageCalculator.calculate(attacker, @mob, @kick_damage, random: only_rolls(9_999))
      vulnerable = Map.put(@mob, :cc_states, [9])
      {:hit, d} = DamageCalculator.calculate(attacker, vulnerable, @kick_damage, random: only_rolls(9_999))

      assert d.target_vulnerable
      refute plain.target_vulnerable
      assert d.adjusted_damage == round(plain.adjusted_damage * 1.5)
    end
  end

  describe "the client's effect value formula (EffectValue 0x140565600)" do
    # Proven by the client differential (test/semantics/effect_differential_test.exs);
    # these pin each rule on its own.

    test "the stat part rounds half away from zero" do
      effect = %{effectType: 8, damageType: 1, dataBits00: 1_065_353_216, parameterType00: 12, parameterValue00: 1.0}
      # 0.25 per Assault Rating point: 65.6 -> 16.4 -> 16, 66 -> 16.5 -> 17
      assert DamageCalculator.stat_part(%{@player | properties: %{35 => 65.6}}, effect) == 16.0
      assert DamageCalculator.stat_part(%{@player | properties: %{35 => 66.0}}, effect) == 17.0
    end

    test "Absorption reads no dataBits in the formula; dataBits01 is a flat float amount" do
      # Spell4Effects 70396: "Grants $(eff=70396.data01raw) Absorb" = 1500
      # (dataBits00 1.0f, dataBits01 1500.0f, no parameters).
      effect = %{effectType: 29, damageType: 0, dataBits00: 1_065_353_216, dataBits01: 1_153_138_688}
      assert DamageCalculator.base_value(@player, @player, effect) == 0.0
      assert DamageCalculator.absorb_flat(effect) == 1500
      # Before: (1_153_138_688 + 0) x 1.0 absorb.
      refute DamageCalculator.base_damage(@player, @player, effect) > 1500
    end

    test "heals use at least 1x the caster's damage dealt multiplier; damage doesn't" do
      heal = %{effectType: 10, damageType: 0, dataBits00: 1_065_353_216, dataBits01: 100}
      damage = %{heal | effectType: 8}
      weak = %{@player | properties: %{140 => 0.5}}
      assert DamageCalculator.base_value(weak, @mob, heal) == 100.0
      assert DamageCalculator.base_value(weak, @mob, damage) == 50.0
    end

    test "parameter type 18 multiplies the level budget" do
      assert_in_delta DamageCalculator.level_budget(1), 5.3, 1.0e-6
      assert_in_delta DamageCalculator.level_budget(20), 11.0, 1.0e-6
      assert_in_delta DamageCalculator.level_budget(50), 20.0, 1.0e-6
      effect = %{effectType: 8, damageType: 1, dataBits00: 1_065_353_216, parameterType00: 18, parameterValue00: 2.0}
      # Before: the parameter's value squared (4).
      assert_in_delta DamageCalculator.base_value(%{@player | level: 20}, @mob, effect), 22.0, 1.0e-6
    end

    test "a creature's stat part is capped by GameFormula 712; a player's isn't" do
      effect = %{effectType: 8, damageType: 1, dataBits00: 1_065_353_216, parameterType00: 12, parameterValue00: 1.0}
      # level 1: cap = (1 x 70 + 100) x 1.0 = 170; stat part 0.25 x 2000 = 500
      creature = %{type: :creature, level: 1, properties: %{35 => 2000.0}}
      player = Map.put(creature, :type, :player)
      assert DamageCalculator.base_value(player, @mob, effect) == 500.0
      expected = (1 + (1 - :math.exp(-(500 - 170) / 170))) * 170
      assert_in_delta DamageCalculator.base_value(creature, @mob, effect), expected, 1.0e-6
    end
  end
end
