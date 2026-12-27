# Gargantua

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `gargantua`).

## Summary

| | | Label |
|---|---|---|
| Public event | **852** "Gargantua [GROUP 20+]" (min level 50, flags 256, reward rotation 35) | derived (PublicEvent 852) |
| World | 1061 `Map\NewCentral` | derived |
| Zone | Promenade of Ruin (4185) < The Defile (2875) < The Defile (2228) < Grimvault (2033) | derived (WorldZone) |
| Boss location | WorldLocation2 43960 (4617.6, -955.3, -4526.8), radius 125.4 | derived |
| Location (public record) | The Defile, Promenade of Ruin, west of the transport arrival point, past a Dominion base (PvP flag risk). | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |
| Boss creature | 56829 "Gargantua" (Raid Prime (20 Man), tier 6, level 50) | derived (Creature2) |
| Est. health | 16,781,287 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 56829) |
| Progenitor Data Cache | creature 71753 at (4591.9, -955.2, -4559.1); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 120000 ms ("Gargantua is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | Lunar Liquidation / "Cramped Containment" | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- Level 50 already in Drop 4/5 (9,659,957 HP); quests "A Gargantuan Task [GROUP 20+]" (daily from https://wildstar.fandom.com/wiki/Patch_12/16/2014) and "Shirts vs. Strains". Listed as "New!" in the Nov 2015 post. (reference)
- https://wildstar.fandom.com/wiki/Patch_09/29/2015: Lethargic debuff fixed. https://wildstar.fandom.com/wiki/Patch_02/24/2016: "Cramped Containment" achievement fixed. (reference)

## Strategy (reference)

Kill the centre of his bubble and dodge his slow effect (https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html).

## Abilities (derived)

Spell4 rows whose internal description names this boss. Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Contaminated Containment | 82916 | circle[80.0] | cast 30.0s | [WB] Defile - Gargantua - Containment - Base — Fluff, ForcedMove, Proxy, RavelSignal |
| Languid Spores | 82917 | square[5.0, 20.0, 45.0] | - | [WB] Defile - Gargantua - Languid Spores - Aura — Damage, ForcedMove, Proxy |
| Blight | 82920 | circle[23.0] | - | [WB] Defile - Gargantua - Blight - Containment Target Proxy — Proxy |
| Blight | 82921 | circle[2.5] | cast 1.5s | [WB] Defile - Gargantua - Blight - GTAE Proxy — Damage, Fluff, Proxy |
| Lethargic | 82929 | - | - | [WB] Defile - Gargantua - Lethargic - Base — CCStateSet, RavelSignal, UnitPropertyModifier; CC Snare |
| Contaminated Containment | 82938 | circle[23.0] | - | [WB] Defile - Gargantua - Containment - Aura — Damage, Fluff |
| Forlorn Rage | 82939 | - | - | [WB] Defile - Gargantua - Forlorn Rage - Base — ForcedMove, Proxy |
| Isolation | 82940 | circle[6.0] | cast 2.0s | [WB] Defile - Gargantua - Isolation - Tracking — Proxy |
| Isolation | 82941 | circle[6.0] | - | [WB] Defile - Gargantua - Isolation - Aura — Fluff, Proxy |
| Forlorn Rage | 82944 | - | - | [WB] Defile - Gargantua - Forlorn Rage - Knockdown Proxy — CCStateSet, Damage; CC Knockdown |
| Upheaval | 82950 | circle[6.0]; ring[13.0, 17.0] (+3) | cast 2.5s | [WB] Defile - Gargantua - Upheaval - Base — Damage, Fluff, ForcedMove |
| Lethargic | 82964 | - | - | [WB] Defile - Gargantua - Lethargic - Dash Proc — Proc |
| Shake It Off | 82965 | - | - | [WB] Defile - Gargantua - Lethargic - Removal — SpellForceRemove |
| Neutralize | 82967 | cone[0.0, 6.0, 270.0] | cast 1.8s | [WB] Defile - Gargantua - Neutralize - Base — Damage, Fluff, Proxy |
| Lethargy | 82974 | circle[60.0] | - | [WB] Defile - Gargantua - Lethary - Base — Fluff, Proxy |
| Blight | 82976 | - | - | [WB] Defile - Gargantua - Blight - Buffer — Fluff |
| Blight | 82977 | - | - | [WB] Defile - Gargantua - Blight - Auto Target Proxy — Proxy |
| Euthanize | 82979 | circle[23.0] | cast 27.0s | [WB] Defile - Gargantua - Euthanize - Base — DespawnUnit, Fluff, RavelSignal |
| Languid Spores | 82980 | square[5.0, 20.0, 45.0] | cast 3.0s | [WB] Defile - Gargantua - Languid Spores - Base — Proxy |
| Isolation | 86781 | circle[6.0] | - | [WB] Defile - Gargantua - Isolation - Achievement Check - DNT — E92 |

## Mapping public-record mechanics to spells

| Mechanic | Spell4 / creature | Public description | Label |
|---|---|---|---|
| bubble | 82916 Contaminated Containment (30s cast, circle r80) + Containment Vein 71976 / Barrier 71978 | kill the centre (Vein) | guess |
| slow | 82929 Lethargic (Snare) / 82974 Lethargy (circle r60); Shake It Off 82965 | dodge the slow | derived |

## Adds and helpers (derived)

- 71976 "Containment Vein": [WB] Defile - Gargantua - Containment Vein (Raid Prime (20 Man))
- 71978 "Containment Barrier": [WB] Defile - Gargantua - Containment Barrier (None)
- 71981 "Isolation Barrier": [WB] Defile - Gargantua - Isolation Barrier (None)

## Implementation notes

- Drive it with public event 852. Objectives: 5037 type 13 "The $(creature=71753) is resetting. Once this timer is compl" 3600000ms; 5038 type 7 "Place $m(item=81325) into the $(creature=71753) or wait for "; 5039 type 13 "$(creature=56829) is coming..." 120000ms; 5040 type 0 "Defeat $(creature=56829)".
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Level 2 (2026-10-13)

`BezgelorWorld.Scripts.Gargantua` (an encounter module, `script.module` in `world-bosses.json`) on the
generic encounter runner, the `WorldBoss` map script for the lifecycle, and `Scripts.BossKit` for the
timed ground zones the modules share. Full account, sources and the client test checklist:
`docs/research/2026-10-13-world-bosses-level-2b.md`. Era: the target is the final live game (the
Reloaded build of 2015-09-29 and later); older facts are marked with their era.

**Level 1.** He spawns at his anchor (WorldLocation2 43960, the Promenade of Ruin) when public event 852 starts (summon, natural respawn 24 to 48 hours); the countdown is objective 5039, the kill objective 5040. Level 50, health 16,781,287 (formula); Jabbithole's Drop 5 page (archived, an older tuning) reads level 50 and 9,659,957. The kill ends the event with rewards for everyone; his gear comes from a list of his own (`loot/imbuements.json`). Real abilities, no phases or enrage (none is documented).

Reference: "kill the centre of his bubble and dodge his slow effect" (the Gaiscioch world boss thread); the Reloaded patch (2015-09-29) "Lethargic debuff now functions properly"; Jabbithole's page (Drop 5, archived) lists a different, older kit (Tainted Soul, Waves of Corruption, Corporal Punishment, Swipe, Pound, Putrid Pugilance, Noxious Breath) that the final tables replaced.

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Neutralize | 82967 -> 82929 | a 270 degree, 6 m cone round him (cast 1.75 s), magic damage, and Lethargic (a snare and less damage dealt); the pipeline's | derived |
| Upheaval | 82950 | a 6 m circle and four rings (13-17, 23-27, 33-37, 43-47 m) out from him (cast 2.5 s); the pipeline's; the jump that avoids them is #274 | derived |
| Forlorn Rage / Isolation | 82939 -> 82940 -> 82941, 82944 | a 6 m circle follows a player for 2 s, an Isolation Barrier (71981) stands there for 7.1 s, then a knockdown | derived; the barrier unit is designed delivery |
| Languid Spores | 82980 -> 82917 | a 10 m wide, 45 m long line of spores (cast 3.0 s) that burns for 30 s: magic damage every second (a zone) | derived values, designed delivery |
| Contaminated Containment | 82916 -> 82938 | a 30 s cast; a Containment Vein (71976, 450,014 health) and a Barrier (71978) come out 30 m away toward a player; the bubble is 23 m for 30 s, magic damage every 2 s and Lethargic inside | derived; the place is designed |
| Euthanize | 82979 | the Vein casts it (27 s); if it lives when the cast ends everyone in the bubble is euthanized (killed); killing the Vein ends the bubble at once | derived cast; the consequence is a guess |
| Lethargic | 82929 | no duration in the tables (retail: a dash removes it, Shake It Off 82965); here it wears off 10 s after the last time a player stood in the bubble | designed |
| Cadences | | Neutralize 20 s, Upheaval 35 s, Forlorn Rage 45 s, Languid Spores 50 s, Contaminated Containment 120 s | guess |
| Damage scale 0.4, leash 100 | | Kraggar's, not simulated (#278) | guess |

Leftovers: #289. Not built: the pull into the bubble and the jump that avoids the rings (#274), the dash that sheds Lethargic, the Isolation achievement check (86781), a warning before instant casts (#273), the Data Cache summon (#181).

## Open questions

- Ability cooldowns and phase thresholds.
- Exact natural respawn distribution.
- Loot tables (not in client data).
