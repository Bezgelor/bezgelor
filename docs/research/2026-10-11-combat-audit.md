# Combat audit: retail WildStar against bezgelor (2026-10-11)

The user asked for the combat loop to be "overtested": research retail
behaviour, compare it with bezgelor, fix what the evidence supports, and test
far more deeply. This document is the audit. Each behaviour lists the retail
evidence, bezgelor's behaviour before the audit, a verdict and the action
taken.

**Labels** (as in `docs/raids/README.md`):
- **reference**: the public record. Carbine patch notes (the Fandom wiki keeps
  all 108 pages verbatim), archived official posts, Carbine developer comments,
  the shipped UI Lua and its strings, and fan wikis and guides.
- **derived**: the client's own tables or decompiled code.
- **guess**: our own extrapolation.

**Sources**, shortened in the tables:
- `PN-<date>`: `https://wildstar.fandom.com/wiki/Patch_<MM/DD/YYYY>`, fetched
  through `api.php?action=parse&prop=wikitext`.
- `DEEPDIVE`: the "Deep Dive: Combat Stat Revamp" post (22 Jul 2015),
  `http://www.wildstar-online.com/en/news/2015-07-22-deep-dive-combat-stat-revamp/`
  (archived).
- `RE-rating`: the client's decompiled rating routine, `RatingToValue` at
  `0x140453b60`, with its state twin at `0x140453c50`. The registration table
  for the Lua `Unit` methods is at `0x140c5a780`.
- `UI`: Carbine's shipped addons and LuaDocData under
  `$XDG_DATA_HOME/bezgelor/client-data/ui_addons/UI/`.
- Reddit permalinks were recovered through the pullpush archive. Accounts
  named `CRB_` are Carbine developers.

The full research notes, with every quote and source, are kept with the
session's research. The key URLs are given inline below.

## Summary

| Verdict | Count |
|---|---|
| Matches retail | 26 |
| Differed, now fixed (including 6 bugs the new tests found; #37 and #61 since #111) | 22 |
| Differs, filed (#97-#101) or left out of scope | 9 |
| Unknown (no retail evidence; designed value kept) | 11 |
| **Behaviours audited** | **68** |

### Fixes from this audit

1. **Ratings to chances use the client's own formula.** NexusForever read the
   rating's percentage as a fraction (100x too large) and had no soft cap.
   Armor is now on the client's curve. Source: RE-rating, derived.
2. **Strikethrough** takes from deflect, and any excess becomes **armor
   pierce**. **Armor pierce**, **deflect critical hit** and **critical
   mitigation** are applied. Sources: DEEPDIVE, reference; the GameFormula
   rows are derived.
3. **Moment of Opportunity.** An interrupted creature cast stops for its
   viewers, and the creature is Vulnerable for 4 s: it doesn't act and takes
   50% more damage, which the combat log flags.
4. **An evading creature is immune.** Damage can't drag it back into combat.
   It loses the fight's auras and gets its interrupt armor back.
5. **Interrupt armor recharges** a point per recharge interval after the last
   point was taken (5 s when the creature has no value of its own).
6. **Taunt and Pacify diminish:** at most 3 in any rolling 10 s, each 25%
   shorter than the last.
7. **Respawn times** are random ranges by rank (normal creatures 45-75 s),
   replacing the importer's 5-minute placeholder.
8. **Aggro range shrinks with the player's level advantage.** Creatures that
   are grey to the player (4 or more levels below) don't aggro.
9. **Creatures stand still to cast** spells that have a cast time.

From the follow-up (#111): 16. **Heals and absorbs generate threat** (absorbs at
half), split among the creatures that list the healed unit. 17. **Kill XP is
none at a level difference of -4 or lower**, the client's grey con (it was
-6), and follows the client's nine bands.

Bugs found by the new tests, all fixed:

10. A **dead player's cast** stayed pending forever, and a queued cast could
    fire after resurrection. Casts are now cancelled on death, with
    CasterCannotBeDead.
11. A **creature's cast landed after it died or evaded**, including on a player
    it had leashed away from.
12. **Engineer bots never attacked.** They have no model auto-attack; they now
    use their own "Engineer - Pet - <Bot> - Auto Attack" spells. The Bruiser
    Bot's Crush has no telegraph and now hits its target.
13. **A creature couldn't crowd-control itself.** This blocked the Moment of
    Opportunity spell's Vulnerability on itself.
14. **A negative ShieldMitigationMax or glance amount added damage.** Rating
    values are now clamped.
15. **An interrupted creature cast bar ran on** in the client. The cast now
    sends ServerSpellFinish.

## Player combat

| # | Behaviour | Retail evidence | bezgelor before | Verdict | Action |
|---|---|---|---|---|---|
| 1 | Global cooldown | Set per ability: Spell4 `spellCoolDownIdGlobal` points to SpellCoolDown. 1.25 s is the norm ("some Medic global cooldowns were using a 1.5s GCD instead of a 1.25s GCD", PN-07/31/2014); some abilities are off the GCD. | Per spell from SpellCoolDown; channel 0 shared, channel 2 for the default attack. | matches | none |
| 2 | Player auto-attack | Players had no auto-attack; builders are pressed (engadget 2014-01-21, gaming-age 2014-03). The client still has a Class default attack (spell4IdAttackPrimary00) bound to a key. | Client-driven ClientCastDefaultAttack, 1 s own channel. | matches (the client drives it) | none |
| 3 | Cast telegraphs resolve at cast end; channels hit continuously | "will only have an effect once the cast time ends" (`wildstar.fandom.com/wiki/Telegraph`, open beta). The enum CodeEnumCombatResult has NeedsTelegraphEvaluation (UI). | Player telegraphs are placed at execution. Creature telegraphs are placed at cast start and resolved at execution. Channels pulse. | matches | Property tests on telegraph geometry |
| 4 | Partial overlap: a unit's radius crossing the edge counts | Hit boxes are referred to in patches ("distance became misleading on larger creatures with large hit boxes", PN-08/15/2016). No explicit rule. | NF: half the unit's hit radius is added; players get an edge test on cones. | unknown | Kept. Edge cases are tested at the zone level. Client check C1. |
| 5 | Facing | No general rule; only per encounter (PN-09/29/2015). | Cones follow the caster's yaw. | unknown | none |
| 6 | Deflect is a full miss | "avoiding all damage from that attack" (`wildstar.fandom.com/wiki/Stat`); CombatLogDeflect, result Avoid (UI). | Same. | matches | none |
| 7 | Strikethrough reduces the victim's deflect | final deflect = target deflect − attacker strikethrough (`wildstar.fandom.com/wiki/Strikethrough`; DEEPDIVE). | Ignored. | **fixed** | `DamageCalculator.calculate/4` |
| 8 | Excess strikethrough becomes armor pierce (Reloaded) | "converted into Armor Piercing" (DEEPDIVE). | Ignored. | **fixed** | same |
| 9 | Rating to percent | The client routine: linear to the soft cap, then a cosine-damped curve, plus base, capped (RE-rating, derived). Glance's soft cap of 60 matches "Glance Chance softcap is now 60%" (PN-08/15/2016). | NF: the percent read as a fraction (1500 crit rating at level 50 gave 375%), no soft cap. | **fixed** | `rating_value/4`. Unit tests check the client's level-50 values. |
| 10 | Base crit severity 150% | UnitProperty2 127 = 1.5 (derived); "By default, the severity is 150%" (`greenyneko.com/2017/12/damage-calculation-in-wildstar.html`). | Same. | matches | none |
| 11 | Critical mitigation counters crit severity | DEEPDIVE. The client maps it to GameFormula **1242** (RE-rating), not NF's 1236. | Ignored. | **fixed** (the multiplicative reading is a guess) | `crit/4` |
| 12 | Deflect critical hit lowers crit chance (launch stat) | DEEPDIVE (removed from gear at Reloaded; the property remains). | Ignored. | **fixed** | `crit/4` |
| 13 | Glance: a reduction on a normal hit; 30% at base; no base chance (Aug 2016) | PN-08/15/2016; CombatLog `nGlanceAmount` (UI). | Base glance amount 0.3; chance 0. | matches | none |
| 14 | Armor mitigation cap 75%, armor on a curve | GameFormula 1234 dataint01 75 (derived). The client's armor routine applies the curve from rating 0 (RE-rating). | Linear, capped at 75%. | **fixed** | `mitigation/2` |
| 15 | Armor pierce: `1 − resist × (1 − ARP)` | Player model (greenyneko, 2017; medium). | None. | **fixed** | `calculate/4` |
| 16 | Level difference | "Players now take more damage from monsters which are higher level" (Winter Beta 4); higher creatures "deflect hits... a lot more" (players). The client has no attacker-versus-victim term (RE-rating), but the retail server had one: recordings of the live game show a player's side dealing about 5 % less for each level the target stands above and 5 % more for each below, measured from one level above to three below (corrected 2026-12-25; this row said there was none). | Creature stats come from CreatureLevel by level, plus difficulty and tier; no term for the difference. | **fixed** (the limit, larger differences and the size against players are designed; the deflect bonus is not modelled) | `DamageCalculator.level_factor/2`, [designed-values](../design/designed-values.md) |
| 17 | Multi-hit, vigor, lifesteal, intensity, reflect (Reloaded stats) | DEEPDIVE, PN-09/29/2015. | Not modelled. | differs | #97 |
| 18 | Interrupt armor: each CC strips a point, the next lands | `wildstar.fandom.com/wiki/Combat`; the Carbine forum IA guide (archived). | Same. | matches | Property test |
| 19 | Interrupt armor regenerates quickly | "IA regenerates very quickly... dump your CC all at once" (fan wiki, Carbine loading tip). Creature2OverrideProperties RechargeTime is mostly 5000 ms (derived). | Full only when the creature's CC ended or it left combat. | **fixed** | `Creatures.recharge_armor/2` |
| 20 | Moment of Opportunity | Interrupting a cast: the creature is stunned and takes +50% damage (Spell4 30332-30337 apply CCState 9; tooltip "takes 50% extra damage", derived). 2-6 s per spell. | Not modelled. Creatures couldn't CC themselves. | **fixed** | `Zone.CombatHooks`, `@cc_incapacitate`. Zone test. |
| 21 | CC types | 28 states in CodeEnumCCState (UI, CCStates.tbl). | Same enum. | matches | none |
| 22 | CC breakout: tap a direction key to escape a stun; dash out of a knockdown | CrowdControlGameplay.lua (ActivateCCStateStun, UpdateCCStateStun progress). | Not modelled: a stun lasts its full duration. | differs | #98 |
| 23 | Diminishing returns | Categories exist per CC (CCStateDiminishingReturns.tbl). Only rule published: "Pacify and Taunt... 3 times within a rolling 10 second window but lose 25% duration on each application" (PN-07/31/2014). | None. | **fixed** (Taunt, Pacify); others unknown | `Spell.DiminishingReturns`. Property test. |
| 24 | In/out of combat timer | No evidence. | In combat while on a creature's threat list, which keeps a player only while blows pass between them or the creature is running after them (10 s threat timeout, designed). | unknown | `test/combat/threat_timeout_test.exs` |
| 25 | Health regenerates only out of combat | "regenerates slowly out of combat" (client string 149418). | Out of combat only, 0.5% per 0.25 s (NF rate). | matches (rate unknown) | none |
| 26 | Shields: reboot after no damage, then regenerate per tick, by the shield item | Client stat tooltips; UnitProperty2 defaults 2500 / 500 / 0.25 (derived). | Same, from item properties. | matches | Property tests on shield bounds |
| 27 | Resources decay out of combat (Volatility, Psi, Kinetic Energy); Actuators refill | Client strings 149435-149439; fan wiki. | `Vital.decay` out of combat. | matches | none |
| 28 | Sprint in combat: hold to sprint, endurance drain, Daze if hit while sprinting | Client strings 456301 and 454691; spell 40364 "Generic - Daze - Sprint" (2 s). | Sprint is server-side: in combat Sprint 1316 (+50%, 25 Endurance per 0.25 s, no Endurance regeneration); out of combat Sprint - Tier 2 (free); Daze comes from 1316's took-damage proc, not yet client-tested (docs/research/2026-10-13-sprint-and-dash.md). | **fixed** (Daze to check) | #99, #363 |
| 29 | Death dialog: Wake Here costs credits and has a cooldown; Holocrypt; service-token Wake Here | Death.lua (UI); "Free players may use Wake Here again after 1 hour, Signature players... 30 minutes" (PN-09/29/2015). | Wake Here free, no cooldown, no Holocrypt. | differs | #100 (needs holocrypt locations and a cost design) |
| 30 | Durability loss on death | "minor durability loss" (client string 453205). | 10% per equipped item. | matches qualitatively | none |
| 31 | Resurrection sickness | Spell 1842 exists (5 min, ×0.75 health and damage) but there's no proof it was live. | None. | unknown | Client check C9 |
| 32 | Health on Wake Here | No evidence. Focus ≥ 50% (PN-09/29/2015). | 50% health (NF). | unknown | none |
| 33 | A cast dies with its caster | Implicit in "Players will no longer be stuck in combat after dying" (PN-07/01/2014); every MMO. | The cast stayed pending, and a queued cast could fire after waking. | **fixed** (bug) | `cancel_casts_on_death/2` |
| 34 | Casting while moving interrupts cast-time spells | Not documented. The client has `Spell:IsMovingInterrupted` (Spell4 propertyFlags 0x200, remapped to runtime 0x40; read as table 0x40 until 2026-12-03). | Every cast method follows the flag (the tooltip's Mobile/Stationary). | derived | Zone test. Client check C3. |
| 35 | Threat: tank stance +275% | "Tank stances now generate 275% additional threat" (PN-11/21/2014). | ThreatMultiplier property from the stance's data. | matches (the data gives it) | none |
| 36 | Taunt forces the target without changing threat | "will not push your threat to the top but simply forces the computer target to attack you" (`tankingnexus.wordpress.com`); fan wiki. | Same. | matches | Zone test |
| 37 | Heals generate threat; absorbs generate 50% less | PN-07/31/2014 ("absorbs generate 50% less threat"). The Heal (0x0A, 3,098 rows), Absorption (0x1D, 581) and HealShields (0x76, 262) rows of Spell4Effects each carry a `threatMultiplier` (derived): 2,689 heals at 1.0, 62 at 0.5, 45 at 0.25, 36 at 0.35; 409 absorbs at 1.0, 119 at 0.35. Retail scaled heal threat per effect. The client's creature AI editor has an "On Heal Other ... Decrease Threat" trigger (en-US 97602). Split among enemies and no threat for overheal are the genre's rule (WoW; no WildStar source found). | Heals and absorbs made no threat. | **fixed** (#111). Rate and split are designed. | `Zone.HealThreat`. Unit tests, a zone test, a caster test. Client check C12. |
| 38 | Falling damage | Exists (DamageType_Fall, CombatLogFallingDamage, UI). | Not modelled server-side. | differs | Out of combat scope; noted. |

## Creature combat

| # | Behaviour | Retail evidence | bezgelor before | Verdict | Action |
|---|---|---|---|---|---|
| 39 | Aggro radius | No official open-world number. Players report about 20 yards; a boss was "Reduced aggro radius to 20m" (PN-09/29/2015); radii were cut at Reloaded. | 15 units plus hit radii. | unknown | Kept (designed) |
| 40 | Aggro shrinks with level advantage; grey creatures don't aggro | "Creatures will now aggro less often if you are of a much higher level" (Closed Beta 3 notes); "run through lvl 10 mobs on your level 50" (`reddit.com/r/WildStar/comments/5ozhhz/_/dcnvqh4`). Grey is ≤ −4 (TargetFrame.lua `karConInfo`). | None. | **fixed** | `CreatureCombat.level_factor/2` |
| 41 | "Aware" stage before aggro | OnAware/OnUnaware events (Creature2Action, derived); "aggro players that hang out in his aware radius for too long" (PN-09/29/2015). | Immediate aggro. | differs | #101 |
| 42 | Neutral creatures only fight back | PN-05/05/2015 and PN-09/29/2015. | Same. | matches | none |
| 43 | Primes have a very small aggro radius | One player report. | Same radius as others. | unknown | none |
| 44 | Stealth vs aggro; some creatures see through stealth | Players report it; 432 creatures have SeeThroughStealth (derived). | Stealthed players are never aggroed or kept. | differs (see-through not modelled) | Zone test for stealth. Overrides not extracted. |
| 45 | Social aggro / packs | Clusters exist (GetClusterUnits, UI); no general assist radius found. | None. | unknown | none |
| 46 | Leash from the start point; damage doesn't extend it | "It's based on distance from their starting point, you can't keep them on you with damage" (`reddit.com/r/WildStar/comments/439ekj/_/czh3zmb`). | Leash from where combat began, but a hit during evade re-entered combat and moved the leash point: a creature could be dragged anywhere. | **fixed** | Evade immunity. Zone tests. |
| 47 | Leash distance | "Short" (players); no number. | 40 units. | unknown | Kept |
| 48 | Evade: home, full health, cooldowns cleared | "All cooldowns on NPC's should now be properly being cleared on evasion" (PN-09/29/2015); players report full health. | Home and full health; auras and casts kept. | **fixed** | Auras cleared, armor restored, casts dropped. |
| 49 | Evade on timeout or path failure, with the "Evade" floater | `UnitEvaded` reasons 2/5/6 (LuaDocData); NF saw ServerGenericFloaterComplex 0x5F95C "Evade". | Leash, and a timeout: a creature drops a player it has exchanged nothing with, and made no progress toward, for 10 s and evades with no one left (an unreachable target counts; one it is chasing does not). No path failure as such, no floater. | partial | #101 (path failure needs F8 navigation); `test/combat/threat_timeout_test.exs` |
| 50 | Chase speed | MoveSpeedMultiplier 1.0 by default, overridden on 924 creatures (derived). | Creature2ModelInfo runLand speed. | matches | none |
| 51 | Creature auto-attacks aren't telegraphed | "Everytime the creature is going to cast an impactful ability, a red decal is placed" (CRB_Clynch); all 57 auto-attacks have cast time 0 and no telegraph (derived). | Same. | matches | none |
| 52 | Telegraphed creature casts take 1.5-4.5 s | Spell4 castTime for `[TELEGRAPH]` rows, median 2.6 s (derived). | From the data. | matches | none |
| 53 | Creatures stand still to cast | NF "non-player entities will be stood still to cast"; retail video. | Script casts only; a GM or attack cast with a cast time chased. | **fixed** | `casting_until` for cast-time attacks |
| 54 | Swing interval | No data. | At least 2.5 s (client test). | unknown | Kept |
| 55 | Respawn | Randomised ranges: "from 4-6 minutes to 30-60 seconds", "15 minutes to 1-2 minutes" (PN-02/03/2015, PN-05/05/2015). Normal mobs about every minute (player). Raid trash 4 h (CRB_Timetravel). | 300 s on every spawn (the importer's placeholder). | **fixed** | `Zone.Respawn` |
| 56 | Corpse duration | One example: a 20 s corpse with a 30 s respawn (PN-09/29/2015). | min(30 s, respawn / 2). | matches the example | none |
| 57 | Tagging: open, credit by contribution | CRB_Merkal (`reddit.com/r/WildStar/comments/1r60cj/_/cdjyvao`); soft kill vs closed (UI IsSoftKill). | Soft kill for solo ranks, closed for group (Loot F5); full XP and credit to each contributor. | matches (loot); differs (XP share) | Noted |
| 58 | Loot pinatas and vacuum | PinataLoot, Vacuum Loot (UI, CB3 notes). | Same. | matches | e2e test |
| 59 | Out-of-combat creature regeneration | CreatureLevel HealthRegenMultiplier 0.2 (derived). | Full heal on evade only. | differs (minor) | #101 |
| 60 | Ranks and multipliers | Creature2Difficulty (derived); CRB_Beepz's XP figures match. | CreatureProperties from the tables. | matches | none |
| 61 | Grey (≤ −4) kills give no XP | TargetFrame.lua `karConInfo`: a level differential (`GetLevelDifferential`, creature minus player) of −4 or lower is "Trivial", "No XP"; −3 "very reduced", −2 "reduced", −1 "slightly reduced", 0 "standard", +1 "slightly more", +2 "increased", +3 "highly increased", +4 and up "greatly increased". LevelDifferentialAttribute.tbl has the same nine bands −4..+4 (en-US 295458-295469: "XP Award: None, Minimal, Minor, Low, Normal, Improved, High, Major, Superior"). Confirmed against the client's data. | No XP from 6 levels below; −10% per level below; capped at +5 above. | **fixed** (#111). The band edges are the client's; the percentages are designed. | `KillExperience`: none at −4 or lower, −20% per level below, +10% per level above to +4. Unit tests. Client check C6. |
| 62 | Target dies: the next on the threat list, else reset | PN-08/27/2014; TargetThreatListUpdated (UI). | Same. | matches | Zone tests |
| 63 | No fleeing at low health | No evidence of fleeing. | None. | matches | none |
| 64 | A creature's cast ends with it (death, evade) | Implied by evade "reset" and death. | The cast landed from a corpse or after the leash. | **fixed** (bug) | `Caster.execute/5` |
| 65 | Class pets fight | Engineer bots attack ("Bot Attack"); "Engineer - Pet - Artillery Bot - Auto Attack" spells (derived). | Engineer bots never attacked (no model auto-attack). | **fixed** (bug) | `Pets.bot_attack/1`; telegraph-less creature spells hit their target |
| 66 | Interrupted creature cast bar stops | The client needs a stop message. | The client's cast bar ran on. | **fixed** | ServerSpellFinish on interrupt |
| 67 | A creature's self-applied CC (MoO) | Data: MoO spells target the caster (derived). | Refused (CC needed a hostile target). | **fixed** | `AuraEffects.self_cc?/2` |
| 68 | Pets aggro (Engineer bot pulls; Passive stance doesn't draw NPCs) | PN-09/29/2015. | Pets never draw aggro; creatures fight the owner. | matches (designed) | none |

## Tests added

| Kind | File | Count |
|---|---|---|
| Property (damage pipeline) | `test/combat/damage_properties_test.exs` | 12 properties |
| Property (telegraph geometry) | `apps/bezgelor_core/test/telegraph_properties_test.exs` | 8 properties |
| Property (auras, IA, shields, absorbs, threat, DR) | `test/combat/combat_state_properties_test.exs` | 7 properties |
| Unit (client rating formula, strikethrough, pierce, crit mitigation, vulnerability) | `test/spell/damage_calculator_test.exs` | 8 tests |
| Zone scenarios | `test/combat/scenarios_test.exs` | 11 tests |
| Zone: evade and interrupt armor | `test/combat/evade_and_armor_test.exs` | 4 tests |
| Zone: Moment of Opportunity | `test/combat/moment_of_opportunity_test.exs` | 1 test |
| Zone: every class's level 1-15 kit | `test/combat/class_kits_test.exs` | 6 tests (112 abilities) |
| Soak (50 players, 500 creatures) | `test/combat/soak_test.exs` (`--include soak`) | 1 test |
| Headless e2e, oracle-checked | `test/e2e/combat_loop_session_test.exs` | 3 tests (Warrior, Esper, Spellslinger) |
| Oracle | `apps/bezgelor_protocol/test/client_oracle/combat_packets_test.exs` | +2 |

`BezgelorWorld.CombatCase` (`test/support/combat_case.ex`) is the scenario
harness. It starts a zone, enters players with fake connections, spawns
creatures, and oracle-checks every packet sent. `assert_consistent/2` checks:
- no negative health and none over the maximum;
- dead creatures hold no auras, threat or target;
- creatures in combat have a threat list of known units;
- idle creatures have no threat;
- no stuck player combat flags;
- no expired auras lingering;
- dead players have ghosts and no pending casts.

## Soak results

`mix test test/combat/soak_test.exs --include soak` puts 50 players (every
class, level 15) and 500 hostile creatures (levels 11-15, some with interrupt
armor) in one zone. The oracle is off for the soak, as the shared-host rules
require.

| Run | Ticks | p50 | p95 | p99 | max | Mailbox max | Zone heap (first → last sample) | Casts | Wake-ups |
|---|---|---|---|---|---|---|---|---|---|
| 60 s | 240 | 8.6 ms | 27.4 ms | 37.6 ms | 95 ms | 61 | 7.3 → 9.1 MB | 1,621 | 240 |
| 300 s (machine loaded) | 1,187 | 7.4 ms | 21.9 ms | 35.0 ms | 116 ms | 64 | 7.3 → 7.4 MB | 7,775 | 1,332 |
| 300 s, under `scripts/limited.sh` (4 schedulers, 400% CPU) | 1,190 | 6.9 ms | 19.8 ms | 22.6 ms | 109 ms | 66 | 7.3 → 9.1 MB | 7,820 | 1,312 |
| 300 s, `scripts/limited.sh`, published (`docs/community/test-reports/soak-2026-10-11.json`) | 1,194 | 6.4 ms | 19.9 ms | 22.7 ms | 107 ms | 59 | 7.3 → 9.1 MB | 7,536 | 1,480 |

In every run:
- the zone never crashed and the combat state was consistent at every
  10-second check;
- the VM's process count returned to its starting level once the players left;
- the tick stayed well inside its 250 ms budget.

The first 300-second run found a real crash: a dead player whose ghost
couldn't be built (the database was unreachable) took the zone down on
leaving. It is fixed and has a regression test. Issue #93 (Alizar's p95 of
about 400 ms with one player) is about idle AI across a whole continent, which
this soak doesn't model.

## Open questions for the client (checklist)

Test as Exile Warrior "Tester" (level 3, Northern Wilds). GM commands:
`!character level`, `!item add`, `!teleport`, `!creature attack`.

- **C1 Telegraph edges.** Stand so a yeti is at the very tip of Kick's cone,
  about 7 m plus half its body. Does the client show a hit where the server
  hits? Report misses that the client draws as hits.
- **C2 Moment of Opportunity.** `!character level 10`, then `!creature attack
  3943` on a targeted yeti; it now casts a 3 s charged attack. Kick it
  mid-cast. Check:
  - the cast bar stops;
  - its health bar turns purple;
  - it stands still about 4 s;
  - your hits show the vulnerable flourish and about 1.5x numbers.
- **C3 Casting while moving.** As an Esper, start Telekinetic Strike and
  strafe. Is it interrupted ("You can't do that while moving")? Turning on the
  spot shouldn't interrupt it.
- **C4 Evade.** Pull a yeti and run more than 40 m from where the fight
  began. Check:
  - it runs home;
  - your hits on it show "Immune" (or the client's evade text);
  - it arrives at full health with its debuffs gone.
- **C5 Aggro by level.** At level 3, walk near level 1-2 hostile creatures:
  they should notice you closer than equal-level ones. `!character level 8`:
  level 3-4 hostiles shouldn't aggro at all.
- **C6 Grey XP.** At level 8, kill a level 4 creature (−4): its level number is
  grey and the tooltip says "No XP"; you get 0 XP. A level 5 creature (−3,
  "Very reduced XP") gives a little. Check that the tooltip's wording
  ("Very reduced", "Reduced", "Slightly reduced", "Standard", ...) rises with
  the XP you actually get, and that nothing above +4 pays more than +4.
- **C12 Heal threat.** Group with a second character (or use a duel dummy), pull
  a creature with the tank, then heal the tank (any Medic heal or Esper
  absorb): the healer appears on the creature's threat list (the target frame's
  threat bar) without having done damage, with about half as much per point
  for an absorb as for a heal. Pull two creatures: the healing is split
  between them. Heal a lot while the tank does little: does the creature
  turn on the healer? Heal with no one in combat: nothing happens.
- **C7 Respawn.** Kill a normal creature and time its return. It should be
  45-75 s; the corpse goes first, at about half that.
- **C8 Interrupt armor.** On a creature with interrupt armor pips, use one CC.
  A pip goes, and about 5 s later it comes back. Does the client's pip display
  agree?
- **C9 Death.** Die and use Wake Here: you return at 50% health. Retail
  charged credits and had a cooldown: note what the dialog shows.
- **C10 Engineer bots.** As an Engineer, summon the Artillerybot and target a
  creature: the bot fires at it every 2.5 s. The Bruiser Bot crushes in melee.
- **C11 Taunt.** As a level 14 Warrior, use Atomic Surge (a 4 s taunt) on a
  creature, then Plasma Blast (5 s) on it within 10 s. The second taunt should
  last about 3.75 s (75%); watch the creature's target. The cooldowns don't
  allow a 4th taunt from one player inside the window.

## Designed values added or changed

See `docs/design/designed-values.md`:
- Combat: player: the rating formula, strikethrough and pierce, crit deflect
  and mitigation, Vulnerability, the clamps.
- Spells: auras and effects: interrupt armor recharge, Moment of Opportunity,
  creature self-CC, Taunt/Pacify diminishing returns.
- Combat: creatures: evade immunity, level-scaled aggro, standing still to
  cast, the Engineer bot attacks, telegraph-less creature spells.
- Death, corpses, respawn: respawn ranges by rank.
- Spells: threat from healing and absorbs (#37, #111).
- Experience and progression: kill XP now follows the client's level
  differential bands (#61, #111).
