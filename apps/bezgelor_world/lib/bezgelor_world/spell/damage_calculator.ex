defmodule BezgelorWorld.Spell.DamageCalculator do
  @moduledoc """
  Spell damage, ported from NexusForever `DamageCalculator`, with the base
  value as the client computes it (`base_value/3`, checked against the
  client's own function by the semantic registry's client differential).

  Order: deflect roll -> base damage (stat parameters + entity parameters, scaled
  by the effect's multiplier and the attacker's damage-dealt multiplier) ->
  variance (95-102%), Vigor and Tenacity -> armor mitigation -> crit -> glance -> shield absorb.

  Units are maps:

      %{level: 3, health: 500, max_health: 500, shield: 0, max_shield: 0,
        properties: %{property_id => value}}

  Properties missing from `:properties` take their UnitProperty2 default.

  Ratings become chances with the client's own formula (`rating_value/3`,
  decompiled from the client's shared rating routine at 0x140453b60, see
  docs/research/2026-10-11-combat-audit.md): linear up to the GameFormula's
  soft cap (datafloat02), then a diminishing curve set by datafloat03, plus
  the base property, capped at dataint01 percent.

  Deviations from NexusForever, each a fix to an evident bug there or a
  retail rule it lacks:

    * The rating formula: NF treats the rating's percentage as a fraction
      (100x too large: 1500 crit rating at level 50 gave +375% instead of
      +3.75%) and has no soft cap. Armor (GameFormula 1234) is on the curve
      from the first point, with resists added, as the client computes it.
    * Physical damage uses DamageMitigationPctOffsetPhysical (NF reads the
      Magic offset for both Physical and Magic).
    * Crit severity starts from CriticalHitSeverityMultiplier (UnitProperty2
      default 1.5); NF's base is 0, so a crit would deal no damage.
    * Strikethrough (1230) takes from the victim's deflect, and what is left
      over becomes armor pierce (Reloaded "Deep Dive: Combat Stat Revamp");
      armor pierce (1269) cuts mitigation: `1 - resist * (1 - pierce)`.
    * Deflect critical hit (1236) takes from the attacker's crit chance;
      critical mitigation (1242) shrinks the crit bonus (designed reading:
      bonus x (1 - mitigation)).
    * A victim under Vulnerability (CCState 9, Moment of Opportunity) takes
      50% more damage (the MoO spells' tooltip: "takes 50% extra damage"),
      and the combat log says so (`target_vulnerable`).
    * An effect that is a share of the target's health (parameter type 7, 19 or
      21, `health_share?/1`) pierces as much armor as its row's own armor pierce
      (`dataBits04`, a float: `row_pierce/1`). Retail footage of Protogames
      Academy: Invulnotron's failed Shield and Destroy (76164, 50%, pierce 1.0)
      landed at its full share, Super-Invulnotron's pillar Explosion (77139, 50%,
      no pierce) at the share less the victim's mitigation (1,487 of 2,365 at
      35.84%). Such a hit does not crit (designed, a tester's decision,
      2026-12-10: no retail footage shows one), but for a row that always does.
    * A Damage row with `dataBits06` 10000 is always a critical hit (`always_critical?/1`).
    * A spell's own rule on crits and deflects (Spell4Base `spell4HitResultId`, `hit_rules/1`): some never
      crit, some always do, some cannot be deflected.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, PersonalSpellModifiers, ThreatControl}

  # SpellEffectType
  @transference 0x05
  @damage 0x08
  @heal 0x0A
  @distance_dependent_damage 0x0C
  @distributed_damage 0x21
  @heal_shields 0x76
  @damage_shields 0x8A
  @absorption 0x1D

  # SpellEffectParameterType
  @brutality 1
  @finesse 2
  @tech 3
  @moxie 4
  @insight 5
  @target_max_health 7
  @caster_max_health 8
  @per_level 10
  @grit 11
  @assault_power 12
  @support_power 13
  @caster_shield_capacity 14
  @target_shield_capacity 15
  @caster_max_shield_capacity 16
  @target_max_shield_capacity 17
  @item_budget 18
  @target_current_health 19
  @target_missing_health 21
  @target_missing_shields 22
  @caster_current_health 23
  @caster_missing_health 25
  @caster_missing_shields 26

  # UnitProperty2 values a client unit holds (ids 0..196).
  @property_count 197
  @entity_type_player 20
  @entity_type_ghost 23

  @target_health_parameters [@target_max_health, @target_current_health, @target_missing_health]
  @stat_parameters [@brutality, @finesse, @tech, @moxie, @insight, @grit, @assault_power, @support_power]

  # Property
  @strength 0
  @dexterity 1
  @technology 2
  @magic 3
  @wisdom 4
  @rating_lifesteal 25
  @rating_multi_hit_chance 29
  @rating_multi_hit_amount 60
  @base_multi_hit_amount 112
  @base_multi_hit_chance 154
  @resist_physical 26
  @resist_tech 27
  @resist_magic 28
  @rating_avoid_reduce 32
  @rating_avoid_increase 33
  @rating_crit_chance_increase 34
  @assault_rating 35
  @support_rating 36
  @stamina 40
  @rating_critical_mitigation 37
  @rating_intensity 56
  @rating_vigor 57
  @armor 42
  @rating_crit_chance_decrease 43
  @rating_crit_severity_increase 47
  @rating_armor_pierce 59
  @rating_glance_chance 58
  @rating_glance_amount 61
  @base_avoid_chance 101
  @base_crit_chance 102
  @damage_mitigation_pct_offset 103
  @base_avoid_reduce_chance 104
  @base_avoid_crit_chance 105
  @ignore_armor_base 122
  @critical_hit_severity_multiplier 127
  @base_lifesteal 137
  @melee_damage_dealt 138
  @ranged_damage_dealt 139
  @spell_damage_dealt 140
  @attack_category_properties [@melee_damage_dealt, @ranged_damage_dealt, @spell_damage_dealt]
  @base_critical_mitigation 157
  @base_intensity 158
  @damage_mitigation_physical 144
  @damage_mitigation_tech 145
  @damage_mitigation_magic 146
  @base_glance_chance 164
  @shield_mitigation_max 175
  @base_glance_amount 195
  @base_vigor 196
  @base_tenacity 147
  @rating_tenacity 168

  # DamageType
  @physical 1
  @tech_damage 2
  @magic_damage 3

  # Spell4Base.school identifies the attack category, not the damage type.
  @school_spell 0
  @school_melee 1
  @school_ranged 2
  # Smackdown's nine ranks proxy their main hit to the same school-zero base.
  # That child also has other callers, so only inherit from Smackdown's root.
  @melee_proxy_roots %{15_997 => 37_482}

  # Build 16042 damage owners with tooltip-backed dataBits04 armor penetration.
  @armor_pierce_bases [
    # surged Charged Shot C2-C4
    20_727,
    20_728,
    20_729,
    # True Shot
    21_650,
    21_651,
    21_652,
    21_653,
    21_677,
    21_681,
    # surged Wild Barrage
    20_744,
    # Breaching Strikes
    47_155,
    26_562,
    # Telekinetic Storm
    19_038,
    19_041,
    19_042,
    19_043,
    19_044,
    # Blade Dance, and its Tier 8 tick on channel end
    19_166,
    35_491,
    # Shred (first and second press), Impale (from the front, from behind or stealth)
    23_150,
    23_799,
    23_758,
    23_759,
    # Savage Strikes, Flak Cannon
    36_861,
    47_512,
    # Bellow (Warrior class gadget)
    34_512
  ]
  # Most 1.0 rows are unverified. The Stalker Risen Murder rune explicitly pierces 100%.
  @full_armor_pierce_effects [228_151]
  @full_pierce_bits 0x3F80_0000

  # Damage rows whose tooltip calls dataBits05 a shield pierce: Bolt Caster's Tier 8 in-band row
  # ("pierces $(eff=179055.data05pct) shields", text 489703).
  @shield_pierce_effects [179_055]
  # Damage owners whose tooltip states a shield pierce that dataBits05 holds: Charged Shot's stages, from
  # Tier 4 on ("C1: Pierces ... shield", text 506145). The other rows are unverified.
  @shield_pierce_bases [
    # C1, C2, C3
    20_686,
    20_688,
    22_175,
    # surged C1, C2, C3
    55_352,
    20_728,
    20_729
  ]

  # Spell4HitResults: row => flags, for the rows with a flag we read. 0x01 (row 5, one test spell) and 0x08 (row 2,
  # one test spell) are not known.
  @hit_result_flags %{3 => 0x20, 4 => 0x10, 6 => 0x02, 7 => 0x04, 8 => 0x20, 9 => 0x20, 10 => 0x02, 11 => 0x04, 12 => 0x24}
  @flag_no_deflect 0x02
  @flag_no_crit 0x04
  @flag_always_crit 0x10
  @flag_plain_hit 0x20
  @no_hit_rules %{deflect: true, crit: :rolled}

  # CombatResult
  @critical 1
  @hit 2

  # CCState Vulnerability (Moment of Opportunity): +50% damage taken.
  @cc_vulnerability 9
  @vulnerability_multiplier 1.5

  @type unit :: map()
  @type description :: %{
          optional(:shield_pierce) => float(),
          damage_type: non_neg_integer(),
          combat_result: non_neg_integer(),
          raw_damage: non_neg_integer(),
          raw_scaled_damage: non_neg_integer(),
          adjusted_damage: non_neg_integer(),
          shield_absorb_amount: non_neg_integer(),
          absorbed_amount: non_neg_integer(),
          glance_amount: non_neg_integer()
        }

  @doc """
  Damage `effect` (a Spell4Effects row) from `attacker` deals to `victim`.

  Returns `:deflect` or `{:hit, description}`. `opts[:random]` is
  `fn low, high -> integer end` with C# `Random.Next` semantics (high
  exclusive); tests pass a fixed one.

  `opts[:defer_shield]` leaves the rolled damage unsplit for a delayed hit.
  Apply `apply_shield/2` to the target's snapshot at impact.

  `opts[:no_deflect]` skips the deflect rolls (the usual one and Preparation's own) and nothing else.

  `opts[:exact]` lands the effect's own value (times `opts[:share]`), rounded
  up, and nothing else: no deflect, spread, armor, taken multiplier,
  vulnerability, Multi-Hit, crit, glance or shield share. For a gathering
  tool's pulse on its node (`BezgelorWorld.Harvest.Tools`), whose timing is the
  client's share of health a pulse. With `opts[:down]` it is rounded down (a hoverbike's wear, `BezgelorWorld.Zone.RunOver`).

  `opts[:target_max_health]` replaces the target's maximum health in a share of
  it. With `opts[:rolls]` too, that share is rolled as a hit is: the usual spread
  (95-103%), the attacker's critical hit (its severity, 1.5 at base) and its
  Multi-Hit chance, whose extra hit is half the hit (`@tool_multi_hit_share`).
  Armor, deflect, glance and the shield's share still do not apply. Retail
  showed a gathering tool's pulses spread (383 to 410 on one node), crit (593,
  about 1.5 times) and Multi-Hit (188 beside a hit of 397, about half), read
  from a recording by a community tester.
  """
  @spec calculate(unit(), unit(), map(), keyword()) :: :deflect | {:hit, description()}
  def calculate(attacker, victim, effect, opts \\ []) do
    cond do
      not Keyword.get(opts, :exact, false) ->
        rolled(attacker, victim, effect, opts)

      Keyword.get(opts, :rolls, false) ->
        victim = exact_victim(victim, opts)
        {:hit, exact_rolled(attacker, victim, effect, Keyword.get(opts, :share, 1.0), opts)}

      true ->
        {:hit, exact(attacker, exact_victim(victim, opts), effect, Keyword.get(opts, :share, 1.0), opts[:down])}
    end
  end

  # `opts[:target_max_health]`: the maximum health a share of the target's is taken of, in place of the
  # target's own (a gathering tool's pulse: the node kind's base health, Harvest.Tools.base_health/1).
  defp exact_victim(victim, opts) do
    case Keyword.get(opts, :target_max_health) do
      n when is_number(n) and n > 0 -> Map.put(victim, :max_health, n)
      _ -> victim
    end
  end

  # A gathering tool's Multi-Hit: half the hit (retail: 188 beside 397; designed from that reading).
  @tool_multi_hit_share 0.5

  defp exact_rolled(attacker, victim, effect, share, opts) do
    random = Keyword.get(opts, :random, &next/2)
    d = exact(attacker, victim, effect, share)
    base = d.raw_damage
    damage = trunc(base * (random.(95, 103) / 100))
    chance = rating_percent(attacker, @rating_multi_hit_chance)

    multi =
      if chance > 0 and success?(chance, random) do
        %{
          raw_damage: round(base * @tool_multi_hit_share),
          raw_scaled_damage: round(damage * @tool_multi_hit_share)
        }
      end

    {damage, result} = crit(attacker, victim, damage, random)
    d = %{d | adjusted_damage: damage, combat_result: result}
    if multi, do: Map.put(d, :multi_hit, multi), else: d
  end

  # Rounded up, after trimming the float32 tail of the parameter (0.15 reads as 0.1500000059):
  # truncated, 25% of 2310 would need a fifth pulse where the client's figures need four.
  defp exact(attacker, victim, effect, share, down? \\ nil) do
    value = (base_value(attacker, victim, effect) * share) |> max(0.0) |> Float.round(2)
    amount = if down?, do: trunc(value), else: ceil(value)

    %{
      damage_type: field(effect, :damageType),
      combat_result: @hit,
      raw_damage: amount,
      raw_scaled_damage: amount,
      adjusted_damage: amount,
      shield_absorb_amount: 0,
      absorbed_amount: 0,
      glance_amount: 0,
      target_vulnerable: false
    }
  end

  defp rolled(attacker, victim, effect, opts) do
    random = Keyword.get(opts, :random, &next/2)
    damage_type = field(effect, :damageType)

    deflect = rating_percent(victim, @rating_avoid_increase)
    strikethrough = rating_percent(attacker, @rating_avoid_reduce)

    # (Blunder, on the attacker: `Spell.ForcedAction`)
    blunder = Map.get(attacker, :deflected_chance, 0.0)
    rules = hit_rules(effect)

    deflected? =
      case if(opts[:no_deflect], do: false, else: rules.deflect) do
        true -> success?(max(deflect - strikethrough, 0.0) + blunder, random) or extra_roll?(victim, :deflect, random)
        :blinded -> blunder > 0 and success?(blunder, random)
        false -> false
      end

    if deflected? do
      :deflect
    else
      base =
        attacker
        |> base_with_fallback(victim, effect, attack_category_multiplier(attacker, effect, opts))
        # A DistributedDamage row's share for this unit (`opts[:share]`, Spell.Caster).
        |> then(&round(&1 * Keyword.get(opts, :share, 1.0)))
        |> creature_scaled(attacker, victim)
        |> swing_scaled(attacker, victim, effect)

      damage = trunc(base * (random.(95, 103) / 100) * vigor_factor(attacker) * tenacity_factor(attacker, victim))
      # Strikethrough beyond the victim's deflect pierces armor.
      pierce =
        min(
          rating_percent(attacker, @rating_armor_pierce) + max(strikethrough - deflect, 0.0) +
            effect_armor_pierce(effect),
          1.0
        )

      # A share of the target's health pierces as much armor as its row says (dataBits04).
      mitigated =
        if health_share?(effect),
          do: mitigation(victim, damage_type) * (1 - row_pierce(effect)),
          else: mitigation(victim, damage_type)

      damage = round(damage * (1 - mitigated * (1 - pierce)))
      damage = round(damage * taken_multiplier(victim, damage_type) * area_multiplier(attacker, victim, effect))
      spells = [opts[:spell4_id], opts[:root_spell4_id]]

      personal =
        personal_multiplier(attacker, victim, damage_type, fn mod ->
          launch_personal_mod?(mod) and in_scope?(mod, spells)
        end)

      damage = round(damage * personal)
      vulnerable? = vulnerable?(victim)
      damage = if vulnerable?, do: round(damage * @vulnerability_multiplier), else: damage
      # A Multi-Hit is a second, smaller hit: a share of the hit before the crit.
      # Damage-over-time ticks do not Multi-Hit (designed).
      multi = if Keyword.get(opts, :periodic, false), do: nil, else: multi_hit(attacker, victim, effect, rules, base, damage, random)
      # Lethal's attack from stealth, or a cast that used a "next cast crits" buff (`Spell.ForcedAction`).
      forced_crit? =
        (opts[:lethal_stealth_crit] == true or opts[:forced_crit] == true) and opts[:periodic] != true and
          opts[:periodic_origin] != true

      # A share of the target's health does not crit (a tester, 2026-12-10: a Flameling's 25% landed as a 975 crit),
      # unless its row asks for it.
      {damage, result} =
        cond do
          always_critical?(effect) or rules.crit == :always -> crit(attacker, victim, damage, random, true)
          rules.crit == :never or health_share?(effect) -> {damage, @hit}
          true -> crit(attacker, victim, damage, random, forced_crit?)
        end
      {damage, glance} = glance(victim, damage, random)

      d = %{
        damage_type: damage_type,
        combat_result: result,
        raw_damage: base,
        raw_scaled_damage: base,
        adjusted_damage: damage,
        shield_absorb_amount: 0,
        absorbed_amount: 0,
        glance_amount: glance,
        target_vulnerable: vulnerable?
      }

      d = if multi, do: Map.put(d, :multi_hit, multi), else: d
      d = put_shield_pierce(d, effect)
      d = if opts[:defer_hit], do: d, else: apply_hit_modifiers(d, attacker, victim, opts)
      {:hit, if(opts[:defer_shield], do: d, else: apply_shield(victim, d))}
    end
  end

  # An Engineer's bot and an Esper's Geist (`Zone.Pets.hurtable?/1`) take a tenth of a hit that is not
  # aimed at them: a damage row whose targetFlags have no primary target (0x2), as a telegraph's.
  # Creatures' auto-attacks have it (94 of the 95 damage rows of `creature_auto_attacks`). Between players
  # the Geist takes such a hit whole: from a player or a player's pet. Designed (docs/design/designed-values.md).
  @target_primary 0x02
  @pet_area_damage 0.1
  defp area_multiplier(attacker, %{hurtable_pet?: true} = pet, effect) do
    cond do
      Bitwise.band(field(effect, :targetFlags) || 0, @target_primary) != 0 -> 1.0
      not Map.get(pet, :bot?, false) and (Map.get(attacker, :type) == :player or owned?(attacker)) -> 1.0
      true -> @pet_area_damage
    end
  end

  defp area_multiplier(_attacker, _victim, _effect), do: 1.0

  @doc false
  def apply_hit_modifiers(d, attacker, victim, opts) do
    at = hit_time(opts)

    factor =
      personal_multiplier(attacker, victim, d.damage_type, fn mod ->
        Map.get(mod, :at_impact, false) and not Auras.expired?(mod, at)
      end)

    d
    |> apply_threat_control(attacker, victim, opts)
    |> scale_hit_damage(factor)
    |> apply_class_personal_damage(attacker, victim, opts, at)
  end

  defp apply_threat_control(d, attacker, victim, opts) do
    case Keyword.get(opts, :threat_control, Map.get(attacker, :threat_control, [])) do
      [] ->
        d

      auras ->
        factor = ThreatControl.damage_factor(auras, Map.get(victim, :guid), hit_time(opts))
        if factor < 1.0, do: scale_hit_damage(d, factor), else: d
    end
  end

  defp hit_time(opts), do: Keyword.get_lazy(opts, :now, fn -> System.monotonic_time(:millisecond) end)

  defp apply_class_personal_damage(d, attacker, victim, opts, at) do
    attacker =
      case Keyword.fetch(opts, :attacker_personal_modifiers) do
        {:ok, auras} -> Map.put(attacker, :personal_damage_modifiers, auras)
        :error -> attacker
      end

    spells = [opts[:spell4_id], opts[:root_spell4_id]]
    factor = PersonalSpellModifiers.damage_factor(attacker, victim, d.damage_type, spells, at)
    scale_hit_damage(d, factor)
  end

  defp scale_hit_damage(d, 1.0), do: d

  defp scale_hit_damage(d, factor) do
    d = %{
      d
      | adjusted_damage: round(d.adjusted_damage * factor),
        glance_amount: round(d.glance_amount * factor)
    }

    case d do
      %{multi_hit: multi} ->
        %{d | multi_hit: %{multi | raw_scaled_damage: round(multi.raw_scaled_damage * factor)}}

      _ ->
        d
    end
  end

  # The roll carries its row's shield pierce, for a delayed hit too (`apply_shield/2` at impact).
  defp put_shield_pierce(d, %{effectType: @damage, dataBits05: bits} = effect)
       when is_integer(bits) and bits > 0 do
    if shield_piercing?(effect),
      do: Map.put(d, :shield_pierce, bits |> bits_to_float() |> max(0.0) |> min(1.0)),
      else: d
  end

  defp put_shield_pierce(d, _effect), do: d

  defp shield_piercing?(%{id: id}) when id in @shield_pierce_effects, do: true

  defp shield_piercing?(effect) do
    case effect_base(effect) do
      {:ok, base} -> base in @shield_pierce_bases
      _ -> false
    end
  end

  @doc """
  Split an unsplit main roll between the victim's ordinary shield and the remaining damage.
  A roll's `:shield_pierce` takes that part of the shield's share to health instead.
  """
  @spec apply_shield(unit(), description()) :: description()
  # A temporarily disabled shield does not absorb hits or spend its stored capacity.
  def apply_shield(victim, d) do
    shielded = shield_part(victim, d, field(victim, :shield), d.adjusted_damage)
    %{d | adjusted_damage: d.adjusted_damage - shielded, shield_absorb_amount: shielded}
  end

  # What a shield with `left` in it takes of `damage`, a part of the roll `d`.
  defp shield_part(%{shield_overloaded?: true}, _d, _left, _damage), do: 0

  defp shield_part(victim, d, left, damage) do
    # ShieldMitigationMax stays within 0-100% so a debuff cannot add damage or
    # a stacked modifier take more than the hit.
    share = property(victim, @shield_mitigation_max) |> max(0.0) |> min(1.0)
    share = share * (1.0 - Map.get(d, :shield_pierce, 0.0))
    min(max(left, 0), trunc(damage * share))
  end

  # A creature's shield takes its share of a Multi-Hit too, from what the hit left of it: in retail combat logs
  # every extra hit on a shielded creature is split like the hit (docs/research/2026-12-22-creature-shields.md).
  # A player's shield does not (designed).
  defp multi_hit_shielded(%{type: :creature} = victim, d, damage),
    do: shield_part(victim, d, field(victim, :shield) - Map.get(d, :shield_absorb_amount, 0), damage)

  defp multi_hit_shielded(_victim, _d, _damage), do: 0

  @doc """
  A creature's hit on a player (or a player's pet), scaled by the realm's
  `config :bezgelor_world, creature_damage_multiplier: x` (1.0 leaves it as is).
  Designed, not retail: a knob to make the world's creatures hit harder. A
  player's pet hitting anything, and creatures hitting each other, are not
  scaled. It scales the base, so armor, crits, glances and the shield's share
  all work on the bigger number.
  """
  @spec creature_scaled(non_neg_integer(), unit(), unit()) :: non_neg_integer()
  def creature_scaled(base, attacker, victim) do
    multiplier = creature_damage_multiplier()

    if multiplier != 1.0 and npc?(attacker) and not owned?(attacker) and
         (not npc?(victim) or owned?(victim)),
       do: max(round(base * multiplier), 0),
       else: base
  end

  # An ordinary creature: Creature2Difficulty up to Superior.
  @ordinary_ranks 1..5

  @doc """
  An ordinary creature's auto-attack on a player in the open world, times `swing_factor/1`. Its abilities, its hits on a
  pet, group creatures, and creatures of instances stay as they are.
  """
  @spec swing_scaled(non_neg_integer(), unit(), unit(), map()) :: non_neg_integer()
  def swing_scaled(base, attacker, victim, effect) do
    if npc?(attacker) and not owned?(attacker) and not npc?(victim) and
         field(attacker, :level) > 5 and swing?(attacker, effect) and ordinary?(attacker) and
         BezgelorWorld.Instances.Rules.kind(Map.get(victim, :world_id)) == :open,
       do: round(base * swing_factor(field(attacker, :level))),
       else: base
  end

  @doc "How much harder an ordinary creature of `level` swings: 1.0 up to level 5, a tenth more a level, 1.5 from 10 on."
  @spec swing_factor(non_neg_integer()) :: float()
  def swing_factor(level), do: 1.0 + 0.1 * (level |> min(10) |> max(5) |> Kernel.-(5))

  defp swing?(%{creature_id: id} = attacker, effect) when is_integer(id),
    do: field(effect, :spellId) in BezgelorWorld.Zone.CreatureCombat.auto_attacks(id, Map.get(attacker, :display_info))

  defp swing?(_attacker, _effect), do: false

  defp ordinary?(%{creature_id: id}) do
    case Store.get_creature_full(id) do
      {:ok, row} -> Map.get(row, :creature2DifficultyId) in @ordinary_ranks
      _ -> false
    end
  end

  @doc "The realm's creature damage multiplier (`creature_scaled/3`); 1.0 when unset."
  @spec creature_damage_multiplier() :: float()
  def creature_damage_multiplier do
    case Application.get_env(:bezgelor_world, :creature_damage_multiplier, 1.0) do
      x when is_number(x) and x >= 0 -> x / 1
      _ -> 1.0
    end
  end

  # A class pet (Zone.Pets) has its owner's guid.
  defp owned?(unit), do: Map.get(unit, :owner_guid) not in [nil, 0]


  # The extra hit rolls its own critical hit ("each Multi-Hit also has a chance to crit": the Steam guide "Wildstar
  # Stats: An Overview"; the 2017 player damage model says the same). Designed: what makes the first hit a critical
  # (its spell's rule, a "next cast crits" buff) does not carry over, and a health share crits no more than the first.
  defp multi_hit(attacker, victim, effect, rules, base, damage, random) do
    case multi_hit_severity(attacker, random) do
      nil ->
        nil

      amount ->
        extra = round(damage * amount)

        {extra, result} =
          if rules.crit == :rolled and not health_share?(effect),
            do: crit(attacker, victim, extra, random),
            else: {extra, @hit}

        %{raw_damage: round(base * amount), raw_scaled_damage: extra, combat_result: result}
    end
  end

  @doc """
  What a spell's Spell4HitResults row (Spell4Base `spell4HitResultId`) says of its hits:

    * `crit`: `:always`, `:never` or `:rolled`;
    * `deflect`: `true` (it can be), `false` (never) or `:blinded` (only by the attacker's own Blind or Blunder).

  The flags have no names in the client. They are read from the spells that carry them:

    * 0x20 (rows 3, 8, 9, 12) a plain hit, no critical and no deflect: Gravity Swell (62736, row 12) "is now a forced
      hit and can no longer crit" (patch notes 2014-07-01); the Stalker's Collapse and Stagger (39373, 38781, row 3)
      "Can no longer critically hit" (2015-02-03); the Avatus' Phase Punch (45371) and Tornado Alley (39982), row 12;
    * 0x10 (row 4) always a critical: Coup de Grace (35175) "always results in a critical", spells named "Force Crit"
      (55202, 36384), and all 26 Damage rows that `always_critical?/1` reads. That it is not deflected is ours;
    * 0x02 (rows 6, 10) no deflect: Dual Fire, Dual Shock, Shield Surge and Pyrokinetic Flame, "Cannot be Deflected
      (unless Blinded)" (2015-10-21), every tier of them row 10;
    * 0x04 (rows 7, 11, and 12 beside 0x20) no critical: derived, row 12's spells are the forced hits above.
  """
  @spec hit_rules(map()) :: %{deflect: boolean() | :blinded, crit: :always | :never | :rolled}
  def hit_rules(effect) do
    with {:ok, base} <- effect_base(effect),
         {:ok, %{spell4HitResultId: row}} <- Store.get_spell4_base(base),
         flags when is_integer(flags) <- @hit_result_flags[row] do
      set? = &(Bitwise.band(flags, &1) != 0)

      %{
        deflect:
          cond do
            set?.(@flag_plain_hit) or set?.(@flag_always_crit) -> false
            set?.(@flag_no_deflect) -> :blinded
            true -> true
          end,
        crit:
          cond do
            set?.(@flag_always_crit) -> :always
            set?.(@flag_plain_hit) or set?.(@flag_no_crit) -> :never
            true -> :rolled
          end
      }
    else
      _ -> @no_hit_rules
    end
  end

  defp multi_hit_severity(attacker, random) do
    chance = rating_percent(attacker, @rating_multi_hit_chance)

    if chance > 0 and success?(chance, random),
      do: rating_percent(attacker, @rating_multi_hit_amount)
  end

  @doc "Roll a Multi-Heal share using the caster's Multi-Hit stats."
  @spec roll_multi_heal_severity(unit(), non_neg_integer(), keyword()) :: number() | nil
  def roll_multi_heal_severity(caster, amount, opts) when amount > 0 do
    random = Keyword.get(opts, :random, &next/2)
    multi_hit_severity(caster, random)
  end

  def roll_multi_heal_severity(_caster, _amount, _opts), do: nil

  @doc "Is the unit under Vulnerability (CCState 9, a Moment of Opportunity)?"
  @spec vulnerable?(map()) :: boolean()
  def vulnerable?(unit), do: @cc_vulnerability in (Map.get(unit, :cc_states) || [])

  @doc "The active absorb pool followed by the pools that can replace it."
  @spec absorb_pools(map()) :: [pos_integer()]
  def absorb_pools(%{absorb_pools: pools}), do: pools
  def absorb_pools(%{absorb: amount}) when is_integer(amount) and amount > 0, do: [amount]
  def absorb_pools(_victim), do: []

  @doc "Debit only the active absorb for this strike, exposing the next pool if depleted."
  @spec spend_absorb([pos_integer()], non_neg_integer()) :: {non_neg_integer(), [pos_integer()]}
  def spend_absorb([left | reserves], amount) when amount < left,
    do: {amount, [left - amount | reserves]}

  def spend_absorb([left | reserves], _amount), do: {left, reserves}
  def spend_absorb([], _amount), do: {0, []}

  @doc """
  What a hit (`calculate/4`'s description) does to `victim`: the active absorb
  takes its part, then health takes what is left, never more than the victim has.
  A Multi-Hit is a separate strike and may use the next absorb pool.

  Returns `{description, dealt}`: the description with `adjusted_damage` after
  the absorb, `absorbed_amount`, `overkill_amount` (damage beyond the health
  left) and `killed_target`; `dealt` is the health actually lost, so
  `dealt + overkill_amount == adjusted_damage`.
  """
  @spec land(map(), description()) :: {map(), non_neg_integer()}
  def land(victim, d) do
    {absorbed, pools} = spend_absorb(absorb_pools(victim), d.adjusted_damage)
    health = max(Map.get(victim, :health, 0) || 0, 0)
    adjusted = d.adjusted_damage - absorbed
    dealt = min(adjusted, health)

    d =
      Map.merge(d, %{
        adjusted_damage: adjusted,
        absorbed_amount: absorbed,
        overkill_amount: adjusted - dealt,
        killed_target: health > 0 and adjusted >= health
      })

    land_multi_hit(victim, d, dealt, pools, health - dealt)
  end

  # The Multi-Hit lands after the hit, on what the absorb and health have left: `dealt`
  # counts both, and the extra hit carries its own amounts after the shield and the absorb.
  # It does not glance (designed).
  defp land_multi_hit(victim, %{multi_hit: %{raw_scaled_damage: m} = multi} = d, dealt, pools, health)
       when m > 0 do
    shielded = multi_hit_shielded(victim, d, m)
    {absorbed, _pools} = spend_absorb(pools, m - shielded)
    left = m - shielded - absorbed
    multi_dealt = min(left, health)

    multi =
      Map.merge(multi, %{
        adjusted_damage: left,
        absorbed_amount: absorbed,
        shield_absorb_amount: shielded,
        overkill_amount: left - multi_dealt,
        killed_target: health > 0 and left >= health
      })

    {%{
       d
       | multi_hit: multi,
         killed_target: d.killed_target or multi.killed_target
     }, dealt + multi_dealt}
  end

  defp land_multi_hit(_victim, d, dealt, _pools, _health), do: {d, dealt}

  # DamageType Heal (NexusForever DamageType.Heal = 4).
  @heal_damage_type 4

  @doc """
  What a Heal (or Absorption, HealShields) effect restores: the client's
  effect value (`base_value/3`: Heal and HealShields use dataBits00 / 01 as
  multiplier and base, Absorption no dataBits) -> variance (95-102%) -> crit
  (the healer's crit chance and severity). Nothing mitigates a heal: no
  deflect, armor, glance or shield. NexusForever has no heal handler;
  WildStar heals could crit.

  Returns a description like `calculate/4`'s, with damage type Heal and the
  amount in `adjusted_damage`. Absorption effects pass `crit: false` and add
  `absorb_flat/1`.
  """
  @spec heal(unit(), unit(), map(), keyword()) :: description()
  def heal(caster, target, effect, opts \\ []) do
    random = Keyword.get(opts, :random, &next/2)
    multiplier = BezgelorWorld.Spell.RunicHealing.heal_multiplier(effect, caster)
    base = base_damage(caster, target, effect, multiplier)
    amount = trunc(base * (random.(95, 103) / 100))

    # A certain critical heal (Surgical's Empower on Triage, `Spell.ForcedAction`); a tick is none, as for damage.
    forced_crit? = opts[:forced_crit] == true and opts[:periodic] != true and opts[:periodic_origin] != true

    rule = hit_rules(effect).crit

    {amount, result} =
      if Keyword.get(opts, :crit, true) and rule != :never,
        do: crit(caster, %{}, amount, random, forced_crit? or rule == :always),
        else: {amount, @hit}

    amount = healing_scaled(caster, target, effect, amount)
    amount = trunc(amount * personal_heal_multiplier(caster, target))

    %{
      damage_type: @heal_damage_type,
      combat_result: result,
      raw_damage: base,
      raw_scaled_damage: base,
      adjusted_damage: amount,
      shield_absorb_amount: 0,
      absorbed_amount: 0,
      glance_amount: 0
    }
  end

  # UnitProperty2 162 HealingMultiplierOutgoing (on the healer) and 163 HealingMultiplierIncoming
  # (on the one healed), both defaulting to 1.0. AMPs add to or scale them (the Support rows of the
  # Warrior's Bolstering ranks and the shared "Healing" ranks). They scale what a Heal effect
  # restores, after the crit; shield heals and absorbs are not "healing" in the tables' words and are
  # left alone.
  @healing_outgoing 162
  @healing_incoming 163

  defp healing_scaled(caster, target, effect, amount) do
    if field(effect, :effectType) == @heal do
      factor =
        (1.0 + intensity(caster)) * max(property(caster, @healing_outgoing), 0.0) *
          max(property(target, @healing_incoming), 0.0)

      if factor == 1.0, do: amount, else: trunc(amount * factor)
    else
      amount
    end
  end

  @doc """
  An Absorption effect's flat amount: dataBits01 as a float (all 241 rows
  with a non-zero dataBits01 hold a float there: 650.0, 1500.0, ...). The
  client's formula doesn't read it (`base_value/3`), but tooltips show it as
  the amount: "Grants $(eff=70396.data01raw) Absorb" (1500, effect 70396).
  """
  @spec absorb_flat(map()) :: non_neg_integer()
  def absorb_flat(effect) do
    if field(effect, :effectType) == @absorption,
      do: max(trunc(bits_to_float(field(effect, :dataBits01))), 0),
      else: 0
  end

  @doc "Base damage before variance and mitigation: `base_value/3`, truncated, never below 0."
  @spec base_damage(unit(), unit(), map()) :: non_neg_integer()
  def base_damage(attacker, victim, effect), do: base_damage(attacker, victim, effect, 1.0)

  defp base_damage(attacker, victim, effect, multiplier),
    do: max(trunc(base_value(attacker, victim, effect) * multiplier), 0)

  # Read the category from the spell that owns the effect, independently of its
  # damage type. Keep the client EffectValue formula and creature damage unchanged.
  defp attack_category_multiplier(attacker, effect, opts) do
    properties = Map.get(attacker, :properties) || %{}

    with false <- npc?(attacker),
         true <- Enum.any?(@attack_category_properties, &(Map.get(properties, &1, 1.0) != 1)),
         {:ok, base} <- effect_base(effect),
         {:ok, %{school: school}} <- Store.get_spell4_base(base),
         property when is_integer(property) <-
           attack_category_property(school, base, opts[:root_spell4_id]),
         # EffectValue already reads property 140 for damage type 0.
         false <- property == @spell_damage_dealt and field(effect, :damageType) == 0,
         value when is_number(value) <- Map.get(properties, property) do
      max(value, 0.0)
    else
      _ -> 1.0
    end
  end

  defp attack_category_property(@school_melee, _base, _root), do: @melee_damage_dealt
  defp attack_category_property(@school_ranged, _base, _root), do: @ranged_damage_dealt

  defp attack_category_property(@school_spell, base, root) do
    if melee_proxy?(base, root), do: @melee_damage_dealt, else: @spell_damage_dealt
  end

  defp attack_category_property(_school, _base, _root), do: nil

  defp melee_proxy?(child_base, root) when is_integer(root) and root > 0 do
    with parent_base when is_integer(parent_base) <- Map.get(@melee_proxy_roots, child_base),
         {:ok, %{base_spell_id: ^parent_base}} <- Store.get(:spells, root) do
      match?({:ok, %{school: @school_melee}}, Store.get_spell4_base(parent_base))
    else
      _ -> false
    end
  end

  defp melee_proxy?(_child_base, _root), do: false

  defp effect_armor_pierce(%{effectType: @damage, dataBits04: bits} = effect)
       when is_integer(bits) and bits > 0 and bits <= @full_pierce_bits do
    eligible =
      if bits == @full_pierce_bits do
        Map.get(effect, :id) in @full_armor_pierce_effects
      else
        case effect_base(effect) do
          {:ok, base} -> base in @armor_pierce_bases
          _ -> false
        end
      end

    if eligible, do: bits_to_float(bits), else: 0.0
  end

  defp effect_armor_pierce(_effect), do: 0.0

  defp effect_base(%{spellId: spell_id}) when is_integer(spell_id) and spell_id > 0 do
    case Store.get(:spells, spell_id) do
      {:ok, %{base_spell_id: base}} -> {:ok, base}
      _ -> :error
    end
  end

  defp effect_base(_effect), do: :error

  @doc """
  An effect's base value as the client computes it (WildStar64.exe
  1.7.8.16042 `EffectValue`, 0x140565600, which ability tooltips use for
  `$(eff=N.input0actual)`; checked against it by
  `test/semantics/effect_differential_test.exs`):

      multiplier * (stat_part + (type_base + unit_part) * type_multiplier)

    * `stat_part` (0x140566d40): the primary stats, Grit, Assault and Support
      Power times their parameter values, rounded half away from zero;
    * `unit_part` (0x140566ad0): health, shields, level and the level budget
      (parameter type 18, `level_budget/1` at the caster's level) times their
      values;
    * `type_multiplier` and `type_base`: dataBits00 (a float) and dataBits01
      for Damage, Heal, DistanceDependentDamage, DistributedDamage,
      HealShields and DamageShields; dataBits02 and 03 for Transference; 1
      and 0 for anything else, Absorption included;
    * a caster that isn't a player (entity type other than 20 and 23) has
      its stat part capped by GameFormula 712 (`npc_normalise/4`);
    * `multiplier`: the caster's DamageDealtMultiplier for the damage type
      (UnitProperty2 140 + damageType), at least 1 for every type but Damage,
      Transference and DamageShields.

  A creature's held attack is lowered by a scale of ours on top (`Script.HeldHazards`).

  The value is a float; `base_damage/1` truncates it (the client's tooltip
  rounds; what the server did is not known).
  """
  @spec base_value(unit(), unit(), map()) :: float()
  def base_value(attacker, victim, effect) do
    type = field(effect, :effectType)
    stat_part = stat_part(attacker, effect)
    unit_part = entity_damage(attacker, victim, effect)

    {type_multiplier, type_base} =
      case type do
        @transference ->
          {bits_to_float(field(effect, :dataBits02)), field(effect, :dataBits03)}

        type
        when type in [
               @damage,
               @heal,
               @distance_dependent_damage,
               @distributed_damage,
               @heal_shields,
               @damage_shields
             ] ->
          {bits_to_float(field(effect, :dataBits00)), field(effect, :dataBits01)}

        _ ->
          {1.0, 0}
      end

    typed = (type_base + unit_part) * type_multiplier

    {stat_part, typed} =
      if npc?(attacker), do: npc_normalise(attacker, effect, stat_part, typed), else: {stat_part, typed}

    hurts? = type in [@damage, @transference, @damage_shields]
    floor = if hurts?, do: 0.0, else: 1.0
    held = if hurts?, do: held(attacker, effect), else: 1.0
    index = field(effect, :damageType) + 140
    dealt_multiplier = if index < @property_count, do: property(attacker, index), else: 0.0
    max(floor, dealt_multiplier) * held * (stat_part + typed)
  end

  # The scale of a creature's attack that is held (`Spell.Unit`, `held_attacks`), which is no client rule; 1.0 for any other.
  defp held(%{held_attacks: %{} = scales}, effect), do: Map.get(scales, Map.get(effect, :spellId), 1.0)
  defp held(_attacker, _effect), do: 1.0

  # The client's EffectValue skips the normalisation for players and ghosts
  # (unit entity type 20 / 23); a unit map without an entity type is a player
  # unless its `type` says creature.
  defp npc?(%{entity_type: type}) when is_integer(type),
    do: type not in [@entity_type_player, @entity_type_ghost]

  defp npc?(%{type: :creature}), do: true
  defp npc?(_unit), do: false

  # GameFormula 712 (datafloat0 70, 01 100, 02 1, 03 1): the stat part of a
  # non-player caster is capped at (level * 70 + 100) times the mean of its
  # stat parameters' values; above the cap it grows as
  # cap * (1 + (1 - e^-(excess / cap)) * datafloat02), so at most doubles.
  # Both parts are divided by datafloat03.
  defp npc_normalise(attacker, effect, stat_part, typed) do
    f = formula(712)
    per_level = (Map.get(f, :datafloat0) || 70.0) / 1
    offset = (Map.get(f, :datafloat01) || 100.0) / 1
    growth = (Map.get(f, :datafloat02) || 1.0) / 1
    divisor = (Map.get(f, :datafloat03) || 2.0) / 1

    stat_values = for {t, v} <- parameters(effect), t in @stat_parameters, do: v
    mean = if stat_values == [], do: 0.0, else: abs(Enum.sum(stat_values) / length(stat_values))
    cap = (combat_level(attacker) * per_level + offset) * mean
    div = fn x -> if divisor == 0.0, do: 0.0, else: x / divisor end

    stat_part =
      if stat_part <= cap do
        div.(stat_part)
      else
        e = if cap == 0.0, do: 0.0, else: (stat_part - cap) / cap
        ((1.0 - :math.exp(-e)) * growth + 1.0) * div.(cap)
      end

    {stat_part, div.(typed)}
  end

  @doc """
  The level budget parameter type 18 (ItemBudget) multiplies: the client's
  0x14041f1b0, `f0 * e^(f1 * x) + f2 * x^f3` with x the level less the
  formula's dataint0, from GameFormula 991 below level 50 (65's dataint0),
  65 below 130 (253's dataint0) and 253 above: 5 + 0.3 * level up to 49,
  then 20 * e^(0.01 * (level - 50)), then 47.2 * e^(0.006 * (level - 130)).
  """
  @spec level_budget(non_neg_integer()) :: float()
  def level_budget(level) do
    mid = formula(65)
    high = formula(253)

    {f, x} =
      cond do
        level < (mid.dataint0 || 0) -> {formula(991), level - (formula(991).dataint0 || 0)}
        level < (high.dataint0 || 0) -> {mid, level - (mid.dataint0 || 0)}
        true -> {high, level - (high.dataint0 || 0)}
      end

    f0 = (f.datafloat0 || 0.0) / 1
    f1 = (f.datafloat01 || 0.0) / 1
    f2 = (f.datafloat02 || 0.0) / 1
    f3 = (f.datafloat03 || 0.0) / 1
    f0 * :math.exp(f1 * x) + f2 * pow(x / 1, f3)
  end

  defp formula(id) do
    case Store.get_game_formula(id) do
      {:ok, f} -> f
      :error -> %{dataint0: 0, datafloat0: 0.0, datafloat01: 0.0, datafloat02: 0.0, datafloat03: 0.0}
    end
  end

  # C powf: 0^0 = 1, a negative base only with an integral exponent.
  defp pow(_x, y) when y == 0.0, do: 1.0
  defp pow(x, _y) when x == 0.0, do: 0.0
  defp pow(x, y) when x < 0 and y != trunc(y), do: 0.0
  defp pow(x, y), do: :math.pow(x, y)

  # The client's stat part (0x140566d40): primary stats, Grit, Assault and
  # Support Power (GameFormula 1266 scales the ratings) times the parameter
  # values, rounded half away from zero (NexusForever's
  # CalculateBasePropertyDamage rounds up).
  @doc "The stat part of `base_value/3` (see there), before any normalisation."
  @spec stat_part(unit(), map()) :: float()
  def stat_part(caster, effect) do
    {ap_scale, sp_scale} = power_scales()

    value =
      parameters(effect)
      |> Enum.reduce(0.0, fn {type, scale}, acc ->
        stat =
          case type do
            @brutality -> property(caster, @strength)
            @finesse -> property(caster, @dexterity)
            @tech -> property(caster, @technology)
            @moxie -> property(caster, @magic)
            @insight -> property(caster, @wisdom)
            @grit -> property(caster, @stamina)
            @assault_power -> property(caster, @assault_rating) * ap_scale
            @support_power -> support_power(caster, sp_scale)
            _ -> 0.0
          end

        acc + stat * scale
      end)

    if value >= 0, do: Float.floor(value + 0.5), else: Float.ceil(value - 0.5)
  end

  @doc "Support Power from the unit's effective Support Rating, before damage rounding."
  @spec support_power(unit()) :: float()
  def support_power(unit) do
    {_ap_scale, sp_scale} = power_scales()
    support_power(unit, sp_scale)
  end

  defp support_power(unit, scale), do: property(unit, @support_rating) * scale

  defp power_scales do
    case Store.get_game_formula(1266) do
      {:ok, f} -> {f.datafloat0, f.datafloat01}
      :error -> {0.25, 0.25}
    end
  end

  # The client's unit part (0x140566ad0; NexusForever
  # CalculateBaseEntityDamage): health, shields, level and the level budget.
  defp entity_damage(caster, target, effect) do
    parameters(effect)
    |> Enum.reduce(0.0, fn {type, scale}, acc ->
      value =
        case type do
          @target_max_health -> field(target, :max_health)
          @caster_max_health -> field(caster, :max_health)
          @caster_shield_capacity -> field(caster, :shield)
          @target_shield_capacity -> field(target, :shield)
          @caster_max_shield_capacity -> field(caster, :max_shield)
          @target_max_shield_capacity -> field(target, :max_shield)
          @item_budget -> level_budget(combat_level(caster))
          @target_current_health -> field(target, :health)
          @target_missing_health -> field(target, :max_health) - field(target, :health)
          @target_missing_shields -> field(target, :max_shield) - field(target, :shield)
          @caster_current_health -> field(caster, :health)
          @caster_missing_health -> field(caster, :max_health) - field(caster, :health)
          @caster_missing_shields -> field(caster, :max_shield) - field(caster, :shield)
          @per_level -> level(caster)
          _ -> 0
        end

      acc + value * scale
    end)
  end

  @doc """
  Is the effect's amount a share of the target's health (parameter type 7
  target maximum health, 19 current health or 21 missing health), and nothing
  else (a row that mixes a share with stat parameters is an ordinary hit)? Such a hit
  pierces only as much armor as its row's own pierce (`row_pierce/1`) and does
  not crit, unless its row always does (`calculate/4`).
  """
  @spec health_share?(map()) :: boolean()
  def health_share?(effect) do
    # Only a row made of shares alone: 14 rows mix a share with stat parameters (Aethros's Tempest 39682,
    # Dreadphage Ohmna's Devour and Consume 60925) and keep their armor and crit as before (review of 2026-12-12).
    case for({type, value} <- parameters(effect), value != 0.0, do: type) do
      [] -> false
      types -> Enum.all?(types, &(&1 in @target_health_parameters))
    end
  end

  @doc """
  The share of armor a Damage row pierces by itself: `dataBits04` as a float, kept
  within 0 and 1 (0 when the row holds none). Tooltips name it ("pierces $(eff=...)
  armor"); read for a share of the target's health (`calculate/4`): Invulnotron's
  failed Shield and Destroy 76164 holds 1.0 and lands unmitigated on retail,
  Super-Invulnotron's Explosion 77139 holds none and lands mitigated.
  """
  @spec row_pierce(map()) :: float()
  def row_pierce(effect) do
    case field(effect, :dataBits04) do
      bits when is_integer(bits) and bits > 0 -> bits |> bits_to_float() |> max(0.0) |> min(1.0)
      _ -> 0.0
    end
  end

  @doc """
  The share of a hit of `damage_type` the victim's armor mitigates (0 to the
  75% cap): the client's armor routine, rating Armor + the school's Resist,
  base DamageMitigationPctOffset + the school's offset, through GameFormula
  1234 (soft cap 0, so on the diminishing curve from the first point).
  """
  @spec mitigation(map(), non_neg_integer()) :: float()
  def mitigation(victim, damage_type) do
    {resist, offset} =
      case damage_type do
        @physical -> {@resist_physical, @damage_mitigation_physical}
        @tech_damage -> {@resist_tech, @damage_mitigation_tech}
        @magic_damage -> {@resist_magic, @damage_mitigation_magic}
        _ -> {nil, nil}
      end

    rating = property(victim, @armor) + if(resist, do: property(victim, resist), else: 0.0)
    base = property(victim, @damage_mitigation_pct_offset) + if(offset, do: property(victim, offset), else: 0.0)
    rating_value(1234, level(victim), rating, base)
  end

  # A Damage row whose dataBits06 is 10000 (of 10000: a chance) always crits. 25 of the 26 such rows take 110 % or more
  # of their target's maximum health ("Gib Death", "Generic Target Gib", "Road Kill"); the last, 68371 of "Gib Explosion"
  # (34523), is ordinary damage. The client bursts a body (FinishingMoveDeathVisual) only for a killing blow that is
  # critical and above 5 % of the maximum health (GameFormula 487; the client's 0x1405d7f3a). Retail footage of
  # "Get Along Little Dawngrazer" (64892, 300 % of the maximum health) shows the burst in three kills of three. The other
  # values of the field (1 to 28273, 31 rows) are not read: nothing says what they are of.
  @always_critical 10_000
  defp always_critical?(effect),
    do:
      Map.get(effect, :effectType) == @damage and Map.get(effect, :dataBits06) == @always_critical

  defp crit(attacker, victim, damage, random, forced? \\ false) do
    rate = rating_percent(attacker, @rating_crit_chance_increase) - rating_percent(victim, @rating_crit_chance_decrease)

    if forced? or (rate > 0 and success?(rate, random)) or extra_roll?(attacker, :crit, random) do
      # A crit never deals less than the hit (severity at least 100%);
      # critical mitigation shrinks the bonus.
      severity = max(rating_percent(attacker, @rating_crit_severity_increase), 1.0)
      bonus = (severity - 1.0) * (1.0 - rating_percent(victim, @rating_critical_mitigation))
      {round(damage * (1.0 + bonus)), @critical}
    else
      {damage, @hit}
    end
  end

  # An "additional opportunity" at a crit or a deflect (the Stalker's Preparation buff,
  # `Spell.ForcedAction.extra_rolls/2`): a second roll at its own chance when the usual one failed.
  # Neither Strikethrough nor the victim's crit avoidance lowers it (designed).
  defp extra_roll?(unit, kind, random) do
    case unit do
      %{extra_rolls: %{^kind => chance}} -> success?(chance, random)
      _ -> false
    end
  end

  defp glance(victim, damage, random) do
    chance = rating_percent(victim, @rating_glance_chance)

    if chance > 0 and success?(chance, random) do
      glanced = round(damage * (1 - rating_percent(victim, @rating_glance_amount)))
      {glanced, damage - glanced}
    else
      {damage, 0}
    end
  end

  # {GameFormula, base property} per rating property (the client's per-stat
  # functions; NexusForever GetRatingPercentMod / GetBasePercentMod, with
  # critical mitigation at 1242 as the client has it, not 1236).
  @rating_formulas %{
    @rating_avoid_reduce => {1230, @base_avoid_reduce_chance},
    @rating_crit_chance_increase => {1231, @base_crit_chance},
    @rating_crit_severity_increase => {1232, @critical_hit_severity_multiplier},
    @rating_lifesteal => {1233, @base_lifesteal},
    @rating_avoid_increase => {1235, @base_avoid_chance},
    @rating_crit_chance_decrease => {1236, @base_avoid_crit_chance},
    @rating_critical_mitigation => {1242, @base_critical_mitigation},
    @rating_glance_chance => {1245, @base_glance_chance},
    @rating_multi_hit_chance => {1240, @base_multi_hit_chance},
    @rating_multi_hit_amount => {1270, @base_multi_hit_amount},
    @rating_armor_pierce => {1269, @ignore_armor_base},
    @rating_glance_amount => {1271, @base_glance_amount}
  }

  # The victim's Damage Taken Multiplier for the hit's damage type (UnitProperty2 159 Physical,
  # 160 Tech, 161 Magic: damageType + 158, as Damage Dealt is damageType + 140; 1.0 by default).
  # A debuff that raises it makes the unit take more, a buff that lowers it less; never below 0.
  defp taken_multiplier(victim, damage_type) when damage_type in [@physical, @tech_damage, @magic_damage],
    do: max(property(victim, damage_type + 158), 0.0)

  defp taken_multiplier(_victim, _damage_type), do: 1.0

  defp vigor_factor(attacker) do
    max_health = field(attacker, :max_health)
    rating = property(attacker, @rating_vigor)
    base = property(attacker, @base_vigor)

    if max_health > 0 and (rating != 0 or base != 0) do
      health_fraction = (field(attacker, :health) / max_health) |> max(0.0) |> min(1.0)
      # Build 16042's GetVigor displays the bonus above GameFormula 1244's neutral 1.0.
      bonus = rating_value(1244, level(attacker), rating, base) - 1.0
      1.0 + health_fraction * bonus
    else
      1.0
    end
  end

  # "Your damage is increased up to this percent, based on your target's current missing health" (client text 767919,
  # the character sheet's Tenacity). GameFormula 2378 has the curve and cap of Vigor's 1244 without its neutral 100%.
  # The linear scale is Vigor's.
  defp tenacity_factor(attacker, victim) do
    max_health = field(victim, :max_health)
    rating = property(attacker, @rating_tenacity)
    base = property(attacker, @base_tenacity)

    if max_health > 0 and (rating != 0 or base != 0) do
      missing = (1.0 - field(victim, :health) / max_health) |> max(0.0) |> min(1.0)
      1.0 + missing * rating_value(2378, level(attacker), rating, base)
    else
      1.0
    end
  end

  @doc """
  The PersonalDmgHealMod factor of a hit of `damage_type` (1 physical, 2 technology, 3 magic) from
  `attacker` to `victim` (Spell.AuraEffects): the victim's mods the attacker put on it for damage it
  takes from them (code 5 + type), times the attacker's mods the victim put on it for damage it
  deals to them (code 2 + type). 1.0 when there are none. A mod limited to a spell group is left out:
  the hit's spell is not known here.
  """
  @spec personal_multiplier(map(), map(), integer()) :: float()
  def personal_multiplier(attacker, victim, damage_type),
    do: personal_multiplier(attacker, victim, damage_type, &in_scope?(&1, []))

  defp personal_multiplier(attacker, victim, damage_type, include?) when damage_type in 1..3 do
    taken = mods_factor(victim, damage_type + 5, Map.get(attacker, :guid), include?)
    dealt = mods_factor(attacker, damage_type + 2, Map.get(victim, :guid), include?)
    taken * dealt
  end

  defp personal_multiplier(_attacker, _victim, _damage_type, _include?), do: 1.0

  defp launch_personal_mod?(mod), do: not Map.get(mod, :at_impact, false)

  # A mod that names a spell group (Tier 8 Nerve Induction) scales only the hits of that group's spells.
  defp in_scope?(mod, spells),
    do: PersonalSpellModifiers.group_matches?(Map.get(mod, :group, 0), spells)

  # Healing `caster` gives `target`: the target's code 12 mods that caster put on it.
  defp personal_heal_multiplier(caster, target),
    do: mods_factor(target, 12, Map.get(caster, :guid), fn _ -> true end)

  defp mods_factor(_unit, _code, nil, _include?), do: 1.0

  defp mods_factor(unit, code, other, include?) do
    for %{code: ^code, caster: ^other, multiplier: m} = mod <- Map.get(unit, :personal_mods) || [],
        include?.(mod),
        reduce: 1.0,
        do: (acc -> acc * m)
  end

  @doc """
  A unit's lifesteal: the share (a fraction) of the damage it deals that heals it
  (RatingLifesteal 25 over BaseLifesteal 137, GameFormula 1233: the value the
  client's character sheet shows, `Unit:GetLifesteal`).
  """
  @spec lifesteal(map()) :: float()
  def lifesteal(unit), do: rating_percent(unit, @rating_lifesteal)

  @doc """
  A unit's Intensity as a fraction. Build 16042's GetIntensity helper (0x140462af0)
  uses GameFormula 1243 and properties 56 and 158. Client text 711607 describes
  the outgoing healing increase.
  """
  @spec intensity(map()) :: float()
  def intensity(unit) do
    rating = property(unit, @rating_intensity)
    base = property(unit, @base_intensity)

    if rating == 0.0 and base == 0.0, do: 0.0, else: rating_value(1243, level(unit), rating, base)
  end

  @doc "A unit's chance or amount (a fraction) for a rating property (`@rating_formulas`)."
  @spec rating_percent(map(), non_neg_integer()) :: float()
  def rating_percent(unit, rating) do
    {formula_id, base_property} = Map.fetch!(@rating_formulas, rating)
    rating_value(formula_id, level(unit), property(unit, rating), property(unit, base_property))
  end

  @doc """
  The client's rating routine (0x140453b60) for GameFormula `formula_id`: with
  `k = datafloat0 / level * datafloat01` percent per rating point and the soft
  cap starting at `t = (datafloat02 - dataint0) / k` rating,

      pct = dataint0 + k * rating                          (rating < t)
      pct = datafloat02 + k * e * cos(e / (e + datafloat03) * pi / 2),  e = rating - t

  and the value is `min(pct / 100 + base, dataint01 / 100)`, never below 0.
  `level` is the unit's own level (the client has no attacker-versus-victim term).
  """
  @spec rating_value(non_neg_integer(), pos_integer(), number(), number()) :: float()
  def rating_value(formula_id, level, rating, base) do
    {:ok, f} = Store.get_game_formula(formula_id)
    offset = (f.dataint0 || 0) / 1
    soft_cap = (f.datafloat02 || 0.0) / 1
    k = (f.datafloat0 || 0.0) / max(level, 1) * (f.datafloat01 || 0.0)

    pct =
      cond do
        k <= 0 ->
          offset

        rating < (soft_cap - offset) / k ->
          offset + k * rating

        true ->
          e = rating - (soft_cap - offset) / k
          denominator = e + ((f.datafloat03 || 0.0) / 1)
          scale = if denominator > 0, do: :math.cos(e / denominator * :math.pi() / 2), else: 1.0
          soft_cap + k * e * scale
      end

    (pct / 100 + base / 1) |> min((f.dataint01 || 0) / 100) |> max(0.0)
  end

  # NexusForever IsSuccessfulChance: Random.Next(1, 10000) <= pct * 10000.
  defp success?(pct, random), do: random.(1, 10_000) <= pct * 10_000

  defp next(low, high), do: low + :rand.uniform(high - low) - 1

  # A creature's damage row with nothing to compute from (no parameter at all, so its value is 0
  # whatever the creature's stats: 12,488 rows of non-player spells; a yeti's skill hit for 0)
  # hits as hard as the creature's own auto-attack, times 1.5. Designed (2026-12-02): the values
  # retail's server used for these rows are not in the client.
  @parameterless_factor 1.5

  defp base_with_fallback(attacker, victim, effect, multiplier) do
    case base_damage(attacker, victim, effect, multiplier) do
      0 ->
        if npc?(attacker) and parameters(effect) == [],
          do: auto_attack_damage(attacker, victim),
          else: 0

      base ->
        base
    end
  end

  @doc """
  What a creature's auto-attack would hit `victim` for before variance and mitigation (its first
  damage row that has parameters), times 1.5: the damage of a creature's parameterless damage
  row (`calculate/4`). 0 for a unit that isn't a creature or has no such attack.
  """
  @spec auto_attack_damage(unit(), unit()) :: non_neg_integer()
  def auto_attack_damage(attacker, victim) do
    with id when is_integer(id) <- Map.get(attacker, :creature_id),
         [spell4_id | _] <-
           BezgelorWorld.Zone.CreatureCombat.auto_attacks(id, Map.get(attacker, :display_info)),
         %{} = row <-
           Enum.find(
             Store.get_spell4_effects(spell4_id),
             &(field(&1, :effectType) == @damage and parameters(&1) != [])
           ) do
      round(base_damage(attacker, victim, row) * @parameterless_factor)
    else
      _ -> 0
    end
  end

  defp parameters(effect) do
    for i <- 0..3,
        type = field(effect, :"parameterType0#{i}"),
        type != 0,
        do: {type, field(effect, :"parameterValue0#{i}") / 1}
  end

  defp property(unit, id) do
    case unit |> Map.get(:properties, %{}) |> Map.fetch(id) do
      {:ok, value} -> value / 1
      :error -> Store.unit_property_default(id)
    end
  end

  # Spell4Effects rows are sparse (absent = 0); units may omit vitals too.
  defp field(map, key), do: Map.get(map, key) || 0

  # A scaled player's effective level (`BezgelorWorld.LevelScaling`, `:combat_level`),
  # else its level.
  defp combat_level(unit), do: Map.get(unit, :combat_level) || field(unit, :level)
  defp level(unit), do: max(combat_level(unit), 1)

  # DataBits hold a float's raw bits; NaN/Infinity patterns count as 0.
  defp bits_to_float(bits) do
    case <<bits::unsigned-32>> do
      <<value::float-32>> -> value
      _ -> 0.0
    end
  end
end
