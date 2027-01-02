# AMP effects that change other spells

Which effects an AMP's augment spell carries that change what other spells do, which of them the server applies, and which
it does not. This answers the roadmap sentence "The effects of the AMPs that change other spells are not yet applied" with
the data. Counts are over the AMPs a class can take (`EldanAugmentation` categories 1 to 6, 908 rows) that have an augment
spell (781). An AMP in the active set has its augment spell on the player as a lasting aura
(`BezgelorWorld.Zone.SpecHooks.aura_spells/3`); what that aura does depends on its `Spell4Effects` rows.

## The kinds, and where each stands

| Kind (effect type) | AMPs | What it changes | Before | After |
|---|---|---|---|---|
| UnitPropertyModifier (11), Assault and Support Rating, crit, avoid, armour pierce, `DamageDealtMultiplier` Physical, Tech, Magic (141 to 143), crit severity, shield, health, ... | most of the 441 rows | the caster's numbers, which every spell's damage reads | applied (`Spell.PropertyModifiers`, read by `Spell.DamageCalculator`) | unchanged |
| UnitPropertyModifier 136 `CooldownReductionModifier` | 18 (-0.05 per rank on a 1.0 default) | the cooldown of the caster's spells tagged Assault, Support or Utility | **not read** | **applied**: the spell's own cooldown times the property |
| UnitPropertyModifier 135 `FocusCostModifier` | 9 (-0.02 per rank) | what spells cost in Focus | **not read** | **applied**: Focus costs times the property |
| UnitPropertyModifier 162 `HealingMultiplierOutgoing` | 2 (x1.01) | what a Heal restores, by the healer | **not read** | **applied** |
| UnitPropertyModifier 163 `HealingMultiplierIncoming` | 4 (+0.02, +0.1) | what a Heal restores, to the healed unit | **not read** | **applied** |
| UnitPropertyModifier 111 `HealToShieldConversion` | 1 (+0.2, Reserve Power) | the share of a Heal its target takes as shield | **not read** | **applied** |
| UnitPropertyModifier 165 `CCDurationModifier` | 18 (-0.05 per rank) | crowd-control duration | not read | **applied** (1.1.3): the CC the holder suffers, with CC resilience (`Spell.CCResilience`) |
| UnitPropertyModifier 117 `SpellMechanicEnergyRegenOrDecayMultiplier` | 1 (-0.2) | a class resource's decay | not read | not read (needs a decision) |
| UnitPropertyModifier 138, 139, 140 `DamageDealtMultiplier` Melee, Ranged, Spell | 3 | damage dealt, by weapon kind | not read (the calculator reads 141 to 143 only) | not read (needs a decision) |
| Proc (14) | 63 AMPs hold a handled trigger, 175 an unhandled one (some both) | an extra spell cast when something happens | 63 AMPs: triggers 0, 12, 16, 44, 51, 217, 218 run; 175 AMPs hold triggers nobody has named | unchanged (needs a decision) |
| Proxy (26), Fluff (17), Damage (8), VitalModifier (1) | 33, 83, 8, 5 | a cast of another spell, visuals, own damage | applied | unchanged |
| ModifySpell (55) | 8 (211 to 213, 277, 612, 852 to 854) | a number of another spell, through `Spell4Modification` | not run | **applied** for the rows checked against a tooltip (`Spell.SpellModification`): 277 and 852 to 854, and the wheel AMPs 443, 654 and 865, which reach their 55 rows through their procs; 211 to 213 and 612 not run |
| ModifySpellEffect (56) | 13 (104, 401 to 403, 568 to 570, 574 to 576, 609 to 611) | a number of another spell's effect, through `Spell4EffectModification` | not run | **applied** for the rows checked against a tooltip (`Spell.SpellModification`, `@effect_rows`), the others not run |
| ModifySpellCooldown (73), lasting | 1 (881, Stalker) | cooldowns, while the AMP is active | runs once on running cooldowns at the cast of the aura, then nothing | **applied** when matching personal and shared cooldowns start, for as long as the aura is active |
| DelayDeath (121) | 6 (71, 409, 489, 822, 925, 926) | delays death or saves the holder, depending on the mode | not run | dispatched by mode; individual follow-ups need separate verification |

The first four property kinds are the "AMP effect that changes other spells" that the data defines without a guess: the
property's name, its default (1.0) and the sign of the AMP's value (a negative amount on a multiplier that defaults to 1.0)
say what it is. The client shows 135 as a percentage in its Character window (`Character.lua`, "Utility", the value times
100) and reads 136 through `Unit:GetCooldownReductionModifier`.

## What now happens

* **Cooldown (136).** When a cast starts the own cooldown of a spell tagged 1, 2 or 7 (Assault, Support, Utility), the
  table's `Spell4.cooldown` is multiplied by the caster's property 136 and rounded. Other spells (gadgets, potions, innates,
  path abilities) keep the table's time, as in the client (0x1404823c0). Three ranks (AMPs 95, 96, 97) leave 0.85: Warrior Atomic Surge's 20 s becomes 17 s, and
  `ServerSpellCooldownStart` carries 17000. A result of 0 starts no cooldown. An ability charge's recharge is
  scaled too, whatever the spell's tags, each time one starts, with a floor of 1 s: the client multiplies its recharge bar by the same property
  (WildStar64.exe 0x1405a6e32 and 0x1405a7160), so Punish's 15 s becomes 12.75 s at 0.85. The global cooldown and
  `ModifySpellCooldown` effects are not scaled. A charge-release spell (Charged Shot) whose window is closed by
  the clock rather than a release keeps the table's cooldown (the close has no caster unit to read the property from).
* **Focus cost (135).** A Focus cost is multiplied by the property when the cast is checked and when it is paid. Other
  vitals are not scaled: the property's name says Focus and no table says it reaches the class resources.
* **Healing (162, 163).** What a Heal effect restores is multiplied by the healer's 162 and the healed unit's 163 after the
  crit. Shield heals (HealShields) and absorbs are left alone.
* **Heal to shield (111).** Reserve Power (AMP 61, augment 59165, row 141838) gives a Warrior 0.2; the rule is its tooltip's
  (text 530923). That share of each Heal, of its Multi-Heal and of each tick of a heal over time goes to the player's shield
  as far as the shield has room, and the rest stays health. Test: `test/combat/heal_to_shield_conversion_test.exs`.

The multipliers change nothing at their default of 1.0, nor does 111 at its default of 0, so a character with none of these
AMPs casts and is healed as before. Where: `Spell.Caster` (`start_cooldown/4`, the cast's `costs`), `Spell.Vital.scale_costs/2`,
`Spell.DamageCalculator.heal/4`, for 111 `Spell.SupportEffects` (`heal_to_shield/3`). Tests:
`test/spell/amp_property_effects_test.exs` (the calculation; 7 of its 9 fail without the change, the other two are the
identity controls) and `test/e2e/amp_spell_modifiers_session_test.exs` (over the wire: a level 15 Warrior with AMPs 95 to 97
casts Atomic Surge and is told 17000; without them 20000).

* **Stealth Mastery (881).** Its augment spell carries a lasting type 73 effect for shared cooldown group 182.
  It takes three seconds off matching personal and shared cooldowns while the aura is active. It does not change
  global cooldowns or charge recharge. Other lasting self-applied type 73 rows use the same aura mechanism,
  apart from finite shared-group resets to zero, which retain their separate deadline until a SpellForceRemove names their spell.

## Needs a decision

1. **ModifySpell (55) and ModifySpellEffect (56).** The numbers are not in `Spell4Effects`. They hang off the effect row in two
   client tables the extractor does not yet write: `Spell4Modification` (331 rows) and `Spell4EffectModification` (417 rows),
   both in `client-data/DB`. Read for this note (not committed): a `Spell4Modification` row has `spell4EffectsId` (the 55
   row), `modificationParameterEnum`, `priority`, `modificationTypeEnum` and `data00` to `data03`. The AMP rows are:

   | AMP | `dataBits01` | parameter, type | data00, 01, 02, 03 |
   |---|---|---|---|
   | 211, 212, 213 (shared, Support) | 27 | 13, 2 | 0.98, 0.96, 0.94 |
   | 852, 853, 854 (shared, Utility) | 327 | 8, 1 | 0.98, 0.96, 0.94, then 1, 1, 0 |
   | 277 (Spellslinger inlaid) | 458 | 3, 0 | 0.83, 0, 0, 1 |
   | 612 (Engineer, deprecated) | 452 | 3, 0 | 0.8, 0, 0, 1 |

   The ModifySpellEffect rows (`Spell4EffectModification`: `effectTypeEnum`, parameter 7, 8 or 9, type 0) carry 1.0 and a
   step of 0.01 to 0.02 with a cap of 1.1 to 5.0 (Toughness, Provocation Boost, Empowered Eradication, Hardened Armor) and
   0.8 on parameters 7 and 8 for effect type 1 (Can't Stop, Won't Stop). What is not established from any source we have:
   what `dataBits01` (27, 327, 458, 452) or `dataBits00` of the 56 row (104981 is not a `Spell4Effects` id) selects, what
   the parameter enum values mean, and how type 0 to 2 combine `data00` to `data03`. `docs/research/2026-10-28-nexusforeverbots-review.md`
   gives a reading ("parameter enum 0 to 21; type 0 adds `(d0 - 1) x base + d1`, 1 multiplies, 2 clamps, 3 sets") that is not
   checked against the client. A search of the Ghidra workspace for the evaluator (the manager's maps at `+0x6d8` and `+0x6f8`,
   filled by `FUN_1405666e0` and `FUN_140566810`, keyed by the effect id) did not find the reader; it is still to be found.
   Update: the evaluator is found (0x1403d4210, each row's delta 0x1403d6d70; `Spell.SpellModification` and
   `docs/design/designed-values.md`, "ModifySpell"), `Spell4Modification` is extracted, and ModifySpell runs for
   the rows checked against a tooltip: the Stalker's Utility AMPs 852 to 854 and the Spellslinger's AMP 277 among
   the AMPs. ModifySpellEffect (type 56, `Spell4EffectModification`) runs the same way for its checked rows,
   among them the Warrior's Combat Tactics and Can't Stop, Won't Stop and the Engineer's Hardened Armor,
   Provocation Boost and Empowered Eradication.
   * Extract both tables, find the evaluator in the client and implement the 21 AMP rows (and the roughly 250 + 90 rows of ability
     tiers that use the same tables, which would then change spells for everyone).
   * Leave them: the sentence on the roadmap stays true for these 16 AMPs.

   The two class-wheel AMPs whose tooltip prints the numbers of a 55 row (#2590) run through it: 148126 (Unfair
   Advantage's stealth buff 60985, AMP 865: Suit Power costs -8, at least 1, group 327) and 208792 (Inspirational
   Charge's Empower 57753, AMP 443: Telekinetic Strike and Mind Over Body 0.25 s faster, group 609). Test:
   `test/combat/amp_spell_modifications_test.exs`, each from the AMP's proc to the cost or cast time in a zone.

   Verified tier rows can have scoped support without interpreting the general modification tables. Build 16042
   tooltip 515178 and row 188986
   identify Nano Field's two-second free second press. The server skips only that press's Suit Power cost while its
   self aura is active, and the existing second-press effect removes the aura. The named type-56 targets do not establish
   their missing values or the evaluation mode.

   Build 16042 tooltip 640563 and modification rows 526 and 527 show that Barrier's Tier 4 helper 87437 removes
   the next Crisis Wave's cast time and two-Actuator cost for five seconds. Focus still applies. The successful
   modified cast invokes the table's cleanup spell 87439 to remove the helper.

   Runic Healing's On Start helpers (87470 and 69864) establish a 15% boost to its primary health heal and a
   six-Focus discount per paid phase at displayed Tier 8. They require the caster to be stationary (prerequisite
   35860). The zone uses the existing 500 ms position-settling window for this spell only. Each phase uses the
   latest accepted movement, so the heal and discount can change during a cast. No general movement proc or
   effect-modification dispatch is enabled.
2. **DelayDeath (121).** The shared handler holds a lethally hit player at one health and handles the follow-up by mode.
   Last Stand (AMP 822) is covered separately through purchase and set selection. Its mode-0 row holds the Stalker for
   three seconds, starts the periodic heal, and applies a two-minute marker that blocks another save. The zone tests
   verify that the save rearms after the marker expires. This does not verify the other AMPs' follow-ups.
3. **CCDurationModifier (165).** Settled (1.1.3, #450): it scales the crowd control the holder suffers. The client's own
   routine (0x140466000, behind `Unit:GetCCDurationModifier` and the Character window) takes CC resilience (GameFormula
   1274 on property 64, at most 40 %) from property 165 and clamps the result to 0..2.0; `Spell.CCResilience` does the same.
4. **Proc triggers.** 175 AMPs hold a proc whose trigger (`dataBits00`) the server does not know: 87 (9 AMPs), 10 (14), 145
   (13), 20 (18), 27 (10), 40 (9), 124 (11) and 49 more. No source names them (see `spell/procs.ex`). Evidence from the
   spells each proc casts, or the client, would name them.
5. **Weapon-kind damage multipliers (138, 139, 140)** and **resource decay (117)**: which attacks count as Melee, Ranged or
   Spell, and which class resource the decay multiplier scales, are not in the tables.

## Rerunning the survey

The tables above are computed from `EldanAugmentation.json`, `Spell4Effects.json` and `UnitProperty2.json`; the property
rows are the type 11 rows of each AMP's `spell4IdAugment`, read as `dataBits00` (property), `dataBits02` (percentage) and
`dataBits03` (flat), the same fields `Spell.PropertyModifiers.from_effect/1` reads.
