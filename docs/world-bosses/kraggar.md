# Kraggar the Earth-Render

World boss. Labels: **derived** = client tables, **reference** = public record (URL), **guess** = extrapolation. See [the raids README](../raids/README.md). Data: `apps/bezgelor_data/priv/data/instances/world-bosses.json` (slug `kraggar`).

## Summary

| | | Label |
|---|---|---|
| Public event | **169** "Kraggar the Earth-Render [GROUP 20+]" (min level 47, flags 256, reward rotation 31) | derived (PublicEvent 169) |
| World | 51 `Map\Eastern` | derived |
| Zone | Rockridge Hollow (27) < ? (460) < Algoroc (13) | derived (WorldZone) |
| Boss location | WorldLocation2 20146 (3536.9, -928.1, -3314.5), radius 44.2 | derived |
| Location (public record) | Rockridge Hollow, Algoroc, just outside Thayd's northern gate. Dominion come from the north-west corner of Galeras. | reference: jabbithole.com (archived 2014-15 NPC pages); https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html; http://dulfy.net/2014/07/24/wildstar-world-boss-raid-attunement-guide/ (archive 20140727195600) |
| Boss creature | 26732 "Kraggar the Earth-Render" (Raid Prime (20 Man), tier 6, level 50) | derived (Creature2) |
| Est. health | 16,781,287 | derived (the creature formula: BaseHealth' + 14 x Stamina', level 50, Creature2 26732) |
| Progenitor Data Cache | creature 71753 at (3575.7, -925.7, -3303.4); **75 Progenitor Access Particles** (item 81325) force-spawn the boss; resets for **3600000 ms** (1 h) after a kill | derived (PublicEventObjective type 7/13) |
| Arrival countdown | 120000 ms ("Kraggar the Earth-Render is coming…") | derived; the 2-minute value was normalized on 12/09/2015, reference: https://wildstar.fandom.com/wiki/Patch_12/09/2015 |
| Natural respawn | 1-2 days after a kill (post-Reloaded) | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Group | balanced for 20: 1-2 tanks, 2-3 healers, the rest DPS; no hard limit | reference: http://www.wildstar-online.com/en/news/2015-11-12-world-bosses/ (via web.archive.org) |
| Contract / achievement | Alizar Annihilations / "Crushing Kraggar" (10 points), title "The Rock Climber" | reference: https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html |

## History

- Pre-Reloaded: level 11, 1,371,100 HP. (reference)
- https://wildstar.fandom.com/wiki/Patch_07/01/2014: "failure time removed so that he will remain up until defeated or 1 week has passed at which time he will reset"; Dominion can now take part. (reference)
- https://wildstar.fandom.com/wiki/Patch_03/17/2015: damage retuned for the Scalable Creature system. (reference)
- https://www.youtube.com/watch?v=6I5EYTvDU6U (recording, 2015-02-26): an earlier version of the earthquake: "Earthquake" at about 25% health, a 30 s cast bar with interrupt armor 8 for at least its first 8-10 s; the raid waits it out. The client still has a 30 s duration on all four quakes (Spell4 `duration`) and an earthquake Moment of Opportunity (83016). (reference, older version)
- https://www.youtube.com/watch?v=BGRNFpSWN8Q (recording, 2018-04-07): all four quakes show infinite interrupt armor (the padlock) on the target frame for their whole bar, and their bars run 7, 8, 9 and 10 s (Micro Quake to Giga Quake); at 1:51 "Earthquake" is 0.9 s into an 8.0 s bar at about 65-70% health. (reference)

## Strategy (reference)

Some of his attacks kill a level 50 quickly, so dodge; "stay out of the red" (http://dulfy.net/2014/07/24/wildstar-world-boss-raid-attunement-guide/ (archive 20140727195600), https://www.gaiscioch.com/tavern/wildstar_discussion/post_238862.html).

## Abilities (derived)

Spell4 rows whose internal description names this boss. Telegraph params follow NF `Telegraph.cs`: circle [radius]; cone [inner, radius, angle]; rect/square [half-width, height, length]; ring [inner, outer].

| Ability | Spell4 | Telegraph | Timing | Internal / effects |
|---|---|---|---|---|
| Pulverize | 64925 | cone[0.0, 20.0, 140.0] 0-2450ms; circle[4.0, 20.0, 80.0] 0-2450ms | cast 2.5s | [WB] Algoroc - Kraggar - Pulverize — Damage, NpcExecutionDelay |
| Rock Toss | 64967 | circle[2.0] 0-1200ms | cast 1.0s, channel 6s | [WB] Algoroc - Kraggar - Rock Toss — Fluff, NpcExecutionDelay, Proxy |
| Rock Toss | 64993 | circle[2.0] 0-1200ms; ring[5.0, 7.0] 1200-2200ms (+1) | cast 1.2s, channel 6s | [WB] Algoroc - Kraggar - Rock Toss Proxy — Damage, Fluff |
| Earth Surge | 66675 | circle[2.5] 0-1500ms; circle[2.5] 1500-1600ms (+3) | cast 1.5s, channel 4s | [WB] Algoroc - Kraggar-  Earth Surge — Damage, NpcExecutionDelay |
| Seismic Wave | 66691 | circle[4.0, 0.0, 2.0]; circle[4.0, 0.0, 2.0] | cast 2.0s, channel 180s | [WB] Algoroc - Kraggar - Seismic Wave - Aura — Damage, Fluff |
| Micro Quake | 66694 | - | cast 3.0s, channel 7s | [WB] Algoroc - Kraggar - Earthquake Phase 1 — Damage, Fluff |
| Boulderdash | 66702 | circle[4.0] 0-1200ms; circle[4.0] 1200-1700ms | cast 3.7s, channel 6s | [WB] Algoroc - Kraggar - Boulderdash — ForcedMove, NpcExecutionDelay, Proxy |
| Boulderdash | 66706 | circle[4.0] 0-400ms; circle[4.0] 400-1600ms (+1) | channel 6s | [WB] Algoroc - Kraggar - Boulderdash Proxy — Damage |
| Moment of Opportunity | 83016 | - | - | [WB] Algoroc - Kraggar MoO - 5s - Ignore CC - Earthquake — CCStateSet, Proc; CC Vulnerability |
| Boulder Collapse | 83021 | circle[8.0] 0-1100ms; cone[10.0, 15.0, 270.0] 1150-2100ms (+6) | cast 8.1s | [WB] Algoroc - Kraggar - Collapse — Damage, Proxy |
| Rending Tremor | 83030 | - | - | [WB] Algoroc - Kraggar - Rending Tremor - Raid Dmg — Damage |
| Seismic Wave | 83033 | circle[200.0] | - | [WB] Algoroc - Kraggar - Seismic Wave - Movement Targeting Spell — RavelSignal |
| Moment of Opportunity | 83048 | - | - | [WB] Algoroc - Kraggar MoO - 4s - Ignore CC - Collapse — CCStateSet, Proc; CC Vulnerability |
| Rock Toss | 83052 | circle[2.0] 0-1200ms | cast 1.0s, channel 6s | [WB] Algoroc - Kraggar - Rock Toss 3 person target — Fluff, NpcExecutionDelay, Proxy |
| Earthquake | 83056 | - | cast 3.0s, channel 8s | [WB] Algoroc - Kraggar - Earthquake Phase 2 — Damage, Fluff |
| Mega Quake | 83057 | - | cast 3.0s, channel 9s | [WB] Algoroc - Kraggar - Earthquake Phase 3 — Damage, Fluff |
| Giga Quake | 83058 | - | cast 3.0s, channel 10s | [WB] Algoroc - Kraggar - Earthquake Phase 4 — Damage, Fluff |
| Seized Earth | 83070 | circle[4.0] 0-45000ms | - | [WB] Algoroc - Kraggar - Seized Earth - Rock Toss Field — CCStateSet, Damage, Fluff; CC Snare |
| Tectonic Fracture | 83073 | cone[7.0, 60.0, 20.0] 0-1500ms | cast 1.5s | [WB] Algoroc - Kraggar - Tectonic Fracture - Wave Destruction Phase Change Spell — Damage, NpcExecutionDelay, RavelSignal |
| Tectonic Fracture | 83075 | - | - | [WB] Algoroc - Kraggar - Tectonic Fracture Target Collection — RavelSignal, UnitPropertyModifier |
| [DNT] Tectonic Fracture Miss | 83076 | - | - | [WB] Algoroc - Kraggar - [DNT] Tectonic Fracture Miss — E51, Proxy |

## Mapping public-record mechanics to spells

| Mechanic | Spell4 / creature | Public description | Label |
|---|---|---|---|
| Earthquake escalation | 66694 Micro Quake → 83056 Earthquake → 83057 Mega Quake → 83058 Giga Quake ("Phase 1"-"Phase 4" in the descriptions) | four phases | derived; the thresholds are a guess (75/50/25%) |

## Adds and helpers (derived)

- 72079 "Landslide": [WB] Algoroc - Kraggar - Landslide (Raid Minion (20 Man))
- 72117 "$(creature=26732)": [WB] Algoroc - Kraggar - Siezed Earth PPAE Unit (Raid Prime (20 Man))
- 26762 "Kraggar Cloud": [WB] Algoroc - Kraggar Cloud - Invisible Creature - Flavor (Grunt)

## Implementation notes

- Drive it with public event 169. Objectives: 506 type 0 "Defeat $(creature=26732) in Rockridge Hollow"; 507 type 13 "$(creature=26732) is reforming!" 120000ms; 4997 type 13 "The $(creature=71753) is resetting. Once this timer is compl" 3600000ms; 4998 type 7 "Place $m(item=81325) into the $(creature=71753) or wait for ".
- State machine (**guess**, built from the objective types): `idle (respawn timer 24-48h)` or `cache filled (75 PAP)` → `arrival countdown` → `active (kill objective)` → `defeated` → `cache reset 1h` → idle. Pick the natural respawn uniformly in 24-48h, from the official "1-2 days".
- Spawn the boss at the boss location above and the Data Cache at its location. Open tagging and reward bags for all participants (https://wildstar.fandom.com/wiki/Patch_10/21/2015).
- Ability cadences aren't published. Start with the cast times above and **guess** cooldowns of 15-30s for single-target abilities and 45-60s for raid-wide ones.

## Implementation (F3, 2026-10-11)

Built on the scripting layer: the `script` block of `kraggar` in
`world-bosses.json` drives `BezgelorWorld.Scripts.WorldBoss` (lifecycle) and
`BezgelorWorld.Script.Encounter` (phases at 75/50/25% opened by Tectonic
Fracture, each with its own quake; Pulverize, Rock Toss, Earth Surge,
Boulderdash and Boulder Collapse on timers). Cadences and thresholds are
labelled guesses there. See `docs/research/2026-10-11-scripting.md`.

## Level 2 and 3 (2026-10-12)

`BezgelorWorld.Scripts.Kraggar` (an encounter module, `script.module` in
`world-bosses.json`) adds what the Spell4 rows imply and the generic runner
could not do; the simulator (`EncounterSim`, `world_boss: "kraggar"`) tuned him
for 20. Full account: `docs/research/2026-10-12-kraggar.md`; the run:
`docs/community/test-reports/kraggar-sim-2026-10-12.md`.

| Mechanic | Spell4 | How | Label |
|---|---|---|---|
| Interrupt armor | 83021 | infinite, 5 while Boulder Collapse is cast | derived (it has its own MoO spell), guess (the number) |
| The earthquakes cannot be interrupted | 66694 / 83056 / 83057 / 83058 | armor stays infinite for the whole bar; the earthquake MoO 83016 is not cast | reference (2018 recording) |
| Moment of Opportunity on an interrupt | 83048 (4 s, Collapse) | cast on himself | derived |
| Earthquake pulses | the quakes: 1.2 x assault power, range 30; the channel's pulses, from 3 s once a second to the end of the bar (7-10 s) | dealt by the script, armor applied (#182) | derived values, designed delivery |
| Rending Tremor | 83030: 3.5 x assault power, range 200 (whoever is in the fight; a bystander within 40 m) | on a completed Collapse | derived values, designed delivery |
| Seized Earth | 83070: circle 4 m, 45 s, 2.0 x assault power per 0.5 s, snare | under each Rock Toss; invisible cloud 26762 casts it, the script ticks | derived values, designed delivery |
| Level 50 on spawn, health 16,781,287 | Creature2 26732, the creature formula: (CreatureLevel 50 BaseHealth + 14 x Stamina) x Raid Prime x tier 6 (14,264,587 before 2026-10-12) | scripted spawns had a random level (he was level 11) | derived |
| Damage scale 0.4, leash 100 | | simulator (20 bots: 6:32 kill, 6 deaths) | guess |

Not built: Seismic Wave (66691, 83033), Landslide adds (72079), the Seized Earth
unit (72117) (#180); the Data Cache summon and a respawn timer that survives a
restart (#181); engine support for telegraph-less self-cast AoE spells and
long ground telegraphs (#182).

## Open questions

- Ability cooldowns and phase thresholds (every cadence is a guess; no guide gives one).
- Exact natural respawn distribution.
- Loot tables (not in client data).
- Retail kill time and deaths for a 20-player group (none published; the simulator's 6:32 is a target, not a measurement).
- What Seismic Wave's "Movement Targeting Spell" selects, and when Landslides appear (#180).
