# Initialization Core Y-83

A single-boss 20-player raid: three Prime Evolutionary Operants ("Augmentors").
Labels: **derived** = client tables (table and row id), **reference** = public
record (URL), **guess** = our extrapolation with reasoning. See [README](README.md).
Machine-readable data: `apps/bezgelor_data/priv/data/instances/initialization-core-y83.json`.

## Overview

| | | Label |
|---|---|---|
| World | **3040** `Map\AugmentorsRaid`, "Augmentor's Raid". World type 9, flags 65, primeLevelMax 1, veteranTierScalingType 6. Root zone 4362 "Initialization Core Y-83". | derived (World 3040, WorldZone 4362) |
| Sub-zones | 4749 External Access Chamber, 4750 Central Access Corridor, 4751 Quarantined Core. The raid has only 8 WorldLocation2 rows. | derived (WorldZone, WorldLocation2) |
| Public event | **595 "Corrupted WiFi"** (type 1), with objectives 2681-2684 and 4633-4637 | derived (PublicEvent 595) |
| Released | Invasion: Nexus (Drop 5), patch 1.3.0.8518, 5 May 2015 | reference: https://wildstar.fandom.com/wiki/Patch_05/05/2015 |
| Size, level | 20 players, level 50 | reference: https://wildstar.fandom.com/wiki/Initialization_Core_Y-83 |
| Entrance | The Defile (Southern Grimvault). InstancePortal **202** "Enter Initilization Core Y-83" (sic), creature **70314** "Augmentor's Teleporter" (internal note "Q9960 … The Defile"). The decor teleporter spell 79904 sends players to WorldLocation2 **49911**: world 1061, Promenade of Ruin, (4425, -910, -4410). | derived (InstancePortal 202, Creature2 70314, Spell4 79904); reference for the zone: wiki above |
| Exit | InstancePortal 203, creature 70392 "Exit Panel" | derived |
| Attunement | None. There is an optional prologue quest line in the Defile. | reference: https://worthplaying.com/article/2015/4/8/news/95535-wildstar-invasion-nexus-dlc-adds-20-player-raids-screens/ ; https://www.elijaa.org/gaming_subdomain/2015/04/wildstar-drop-5-initialization-core-y-83.html |
| Prime | Patch 1.7.2 (7 June 2017) added "Initialization Core Y-83 Prime Level 1", the first Prime raid | reference: https://wildstar.fandom.com/wiki/Patch_06/07/2017 |
| Format | "Boss in a box", under 30 minutes. It was originally planned as part of Genetic Archives. | reference: https://www.gamewatcher.com/news/2015-08-04-carbine-studios-discuss-new-upcoming-20-player-raid-in-mmo-wildstar |

**Sources used.**
- Client tables: World, WorldZone, WorldLocation2, PublicEvent(Objective), Creature2, Spell4, Spell4Effects, Spell4Telegraph, TelegraphDamage.
- RaidCore: https://github.com/Immemor/RaidCore/blob/master/Encounters/Y83/PrimeEvolutionaryOperant.lua (commit 48173d4, Feb 2017).
- LUI-BossMods: https://github.com/laserloui/LUI-BossMods/blob/master/Encounters/Y83/Augmentors.lua.
- Patch notes as mirrored on the fandom wiki.

The addon spell ids match our Spell4 ids: for example 48735 Compromised
Circuitry, 50075 Nanostrain Infusion and 71188 Radiation Bath. This is the same
cross-check as in Genetic Archives.

## Layout and progression

1. **External Access Chamber** (zone 4749). Zone-in at WorldLocation2 45914, (1269.3, -762.7, 1372.2). **derived**
2. **Central Access Corridor** (zone 4750). Trash: Phagetouched Freebots 68859 and Phagetouched Drillbots 69130. Objective 4633 "Kill the Phagetouched Freebots" (4 kills, location 49903, (1268.5, -746.0, 1172.5)). Then objective 2681: activate 6 Control Panels (68824), and objective 2682: open the Quarantine Door 66047 at (1268.5, -765.1, 1059.1). **derived** (PublicEventObjective 4633/2681/2682)
3. **Quarantined Core** (zone 4751): the boss room. Objective 2683 "Contain the Strain by defeating the Prime Evolutionary Operants" is anchored at (1268.2, -800.6, 922.0). **derived**

## Encounter: Prime Evolutionary Operants

### Creatures

| Id | Name | Role | Est. HP | Label |
|---|---|---|---|---|
| 50472 | Prime Evolutionary Operant | one of the 3 bosses (Raid Prime 20, tier 9) | 17.3M | derived; HP is a guess (multipliers) |
| 50423 | Prime Phage Distributor | the "compromised" Operant. Same tier; it carries Compromised Circuitry. | 17.3M | derived; role is reference (RaidCore header) |
| 50979 | Augmenters God Unit | encounter controller | - | derived |
| 50425 | Sternum Buster ("Chestacabra") | add that bursts from Strain Incubation victims | 0.57M | derived; behaviour is reference |
| 50428 | Augment Pool | - | 16.6M | derived |
| 65780 / 70784 / 65932 | Organic Incinerator (laser ball / invisible caster / panel) | hard-mode object in the centre | - | derived |
| 61597 | Circuit Breaker | the "links" that Digitize must hit (**guess**: the name fits and it is a 1-1 invisible unit) | - | derived |
| 50746 | Corruption Wave Invis Unit | Fallout/maze helper | - | derived |

Public estimates put the boss HP at about 14.9M-23.9M (from a Jabbithole
search summary, unverified), and the patch notes give "~24m" per Operant in hard
mode (https://wildstar.fandom.com/wiki/Patch_05/05/2015). Our formula gives
17.3M in normal mode and 27.7M with the hard-mode +60%. That is close enough to
use the multiplier formula as is. **guess**

### Spawn positions

| Unit | Position | Label |
|---|---|---|
| Operant 1 (north) | (1268.16, -800.51, 830.32) | reference: LUI `Aug[1]` |
| Operant 2 (west) | (1227.63, -800.51, 900.47) | reference: LUI `Aug[2]` |
| Operant 3 (east) | (1308.60, -800.51, 900.56) | reference: LUI `Aug[3]` |
| Organic Incinerator | (1268, -800, 876) | reference (RaidCore `ORGANIC_INCINERATOR`); matches WorldLocation2 47530/49795 (1268.1, -800.2, 877.1), **derived** |
| Strain Incubation regroup points | W (1238.0, 894.5), N (1268.2, 842.3), E (1298.2, 894.6) | reference: RaidCore `INCUBATION_REGROUP_ZONE` |

The addons recorded these positions from live units, so they are retail world
coordinates. RaidCore also hard-codes 22 "static lines", the beam paths from the
walls to each Operant.

### Abilities

| Ability | Spell4 | Telegraph (derived) | Timing / phase | Notes | Label |
|---|---|---|---|---|---|
| Cleave | auto-attack | 15 m frontal line drawn by RaidCore | always | Keep Operants faced away | reference (RaidCore) |
| Digitize | 48699 (base), 71279 (circuit proxy) | rect, half-width 11, length 80, two layers; cast 3.0s, channel 6s | Tank-aimed beam | Tanks aim the beam into the links (Circuit Breakers). Hitting a link removes it and stops Nanostrain Infusion stacks. Damage cut 15% on 21 Oct 2015. | derived (spell); reference for the mechanic: https://wildstar.fandom.com/wiki/Patch_10/21/2015 ; OJ guide via search |
| Corruption Spike | 71282 (base), 71283, 71281/75417/75418 (target select) | 3 parallel rects (1.2 x 110), offsets -4/0/+4; cast 1.5s, channel 6s | - | Lines at a selected target | derived |
| Strain Injection | 48599/71446/75143 (base), 71280 (AE) | circle r5; cast 1.5s | - | Players hit need cleansing | derived; reference (OJ via search) |
| Strain Incubation | 49303 | - | - | Player DoT. When it is removed (Radiation Bath or Transmission), a Sternum Buster spawns. | derived; reference (RaidCore `DEBUFF_STRAIN_INCUBATION`) |
| Radiation Bath | 71164 (base), 71165 (damage field), 71188 (removal field) | 3 cones (6-15 m, 45°) at 0/120/240° plus a circle r3.8; cast 5s, channel 4.5-10s | First at about 27s, then every 26-28s, and 40s after a Transmission | Datachron "X is being irradiated". Standing in it clears Strain Incubation. | derived; timings are reference (RaidCore timers 27/26/40) |
| Compromised Circuitry | 48735 | - | Moves at **60% and 20%** | Marks the Prime Phage Distributor, the DPS target | derived; reference (RaidCore header) |
| Nanostrain Infusion | 50075, 80483 | - | Stacks from wall beams that Digitize doesn't block | At 15 stacks: "A Prime Purifier has been corrupted!" | derived; reference (RaidCore) |
| Transmission (Engaging Technophage Transmission) | 71356 (cast 12s), 75352 (cast 8s, stun), 71468 (group pull), 71470 | circle r4.2 plus 3 cones r41 at 45°; ~1.5s | At the boss switches | Purges Compromised Circuitry and Strain Incubation; pulls the raid in | derived; reference (RaidCore datachron) |
| Fallout | 75194/75195 (cast 3s), 71335-71349/75182 (transmission proxies), 75183-75188 (persistent), 75189-75193 (spin) | rings of three 40-50° cone segments at radii 6-10, 12-17, 19-24, 26-32, 34-40 | Transitions | The "maze" that rotates and shrinks as HP falls | derived; reference (patch 06/23/2015; OJ via search) |
| Expulsion | 71355 | circle r40; cast 0.5s | - | Fallout AoE burst | derived |
| Volatile Contagion | 75326 (base), 75346/75351/75606/75607 (AE) | cross (1.8, 10, 7) / rect 2 x 25 | - | A spreading AoE pattern | derived |
| Chest Burst / Gut Reaction / Swell / Bite | 48608, 48640, 48691, 48832/59427, 50072 | Gut Reaction circle r2.5, cast 3s | Sternum Buster add | The add swells (30s channel), then self-destructs | derived |
| Circuit Corruption | 71262 | cast 5s, channel 180s | - | - | derived |
| Ruptured Organs | 71423, 77630 | - | - | - | derived |
| Disintegrate (hard mode) | 75258 (cast 5s), 75259 (aura), 80501 | rect 8 x 90 plus circle r5 | Organic Incinerator beam; RaidCore draws a 65 m rotating line | Interrupting it gives the raid Pain Suppressors and makes the beam harmless for 5s | derived; reference (patch 06/02/2015, RaidCore) |
| Spin Laser | 75291 | - | - | Rotates the Incinerator beam | derived |
| Degeneration (hard mode) | 79892, 81783 | cast 0.3s | 7s from the Incinerator, 15s from an Operant | RaidCore treats 81783 as "Pain Suppressors"; the client calls both spells "Degeneration". Damage cut 20% on 21 Oct 2015. | derived; reference |
| Disintegration Resistant Coating (hard mode) | 79895 | - | Applied when hard mode is on | +60% HP, +5% deflect, +20% crit severity | derived; reference (patch 05/05/2015, 10/21/2015) |
| System Reboot | 80412 | cast 20s | - | **guess**: a reset or wipe mechanic, since it has no damage effect | derived |

### Phases

1. **100-60%.** Two Operants are tanked. One is compromised (the Prime Phage Distributor) and all DPS go on it. Radiation Bath every ~26s, Strain Incubation, Digitize, Corruption Spike. **reference** (RaidCore, OJ)
2. **60%: Transmission.** The raid is pulled in, then the Fallout maze runs. Compromised Circuitry moves to another Operant. **reference**
3. **60-20%.** As phase 1, on the new Distributor. **reference**
4. **20%: second Transmission and switch.** **reference**
5. **Final: "INITIATING DECONTAMINATION SEQUENCE".** The guides say the Operants should be at 1-3% when this starts. **reference** (OJ via search; RaidCore datachron)

Since the switch happens per Operant at 60% and 20%, the encounter is mainly a
balanced-damage check across the three Operants. **guess**

### Enrage

No source gives one. **Guess:** 10 minutes, based on "under 30 minutes" for the
whole raid and typical Carbine enrage lengths. Mark it configurable.

### Hard mode

Activate the Organic Incinerator panel (65932) before the pull. That casts
Disintegration Resistant Coating on the Operants and enables the Disintegrate
beam. The option comes back on every reset. Challenge objective 4636 is
"Evolutionary Revolutions" (renamed from "Smooth Operator" on 23 June 2015).
**derived** (PublicEventObjective 4636); **reference**
(https://wildstar.fandom.com/wiki/Patch_06/23/2015)

### Roles (reference: OJ via search)

2 tanks, 4-5 healers, 13-14 DPS. Tanks aim Digitize. Healers handle Radiation
Bath and cleanse Strain Injection. Players with Strain Incubation stack at the
regroup point for their Operant.

### Implementation notes (F3 scripting layer)

- One `ContentMapScript` per world (as NF does with `EventBaseContentMapScript`) creates public event 595. The objectives drive the door: kill 4 Freebots (4633), use 6 panels (2681), open the door (2682).
- The encounter script owns 3 Operant units at the LUI positions. A shared `distributor` index tracks which one is compromised. Swap at 60% and 20% of **that unit's** HP, and cast Transmission (71356) from the god unit (50979). This is a guess at the control flow.
- Timers: Radiation Bath at 27s, then every 26s (±1s jitter), and 40s after a Transmission. Other abilities have no public timers. **Guess:** Digitize every 20s per tank Operant, and Corruption Spike every 15s.
- Hard-mode flag on the instance: set by interacting with 65932 before combat, and cleared on reset.
- The Operants don't move, so no pathing is needed. Use `NpcForceFacing` or fixed facing only.

## Trash

| Id | Name | Abilities (derived) |
|---|---|---|
| 68859 | Phagetouched Freebot (Raid Superior) | Grinder 77970/77937 (rect line), Wind Up 77961, Mega Punch 78204 (circle r20, root), Shredded 78169 (DoT) |
| 69130 | Phagetouched Drillbot | Recursive Reaction 78265 (squares plus ring, distributed damage), Recursive Overload 78268, Tainted Suppression Field 78286/78287 (rect 6 x 30), Pop Corpse 78632-78634 |
| 69224, 69776-69780 | Infested Corpse (Warrior, Engineer, Medic, Stalker, Spellslinger, Esper) | Burst 78311: knockdown, and summons a Sternum Buster 50425 |
| 68824 | Control Panel | The objective 2681 interactable |

## Loot notes

Base mode drops decor, gear and rune sets. Hard mode adds exclusive decor, better
runes and a "Techno-Phage Cache" (decor "Techno-Phage Platform"). Decor drops
were raised on 9 Nov 2016. **reference** (elijaa; https://wildstar.fandom.com/wiki/Patch_11/09/2016).
Loot tables are not in client data (master plan).

## Findings from the build (2026-10-14)

New facts, all **derived** from the Spell4 rows (`docs/research/2026-10-14-initialization-core-y83.md`):

- Compromised Circuitry (48735) is a Disguise as Creature2 50423 plus the damage-taken multipliers (properties 159-161) set to
  1.25: the compromised Operant takes 25 % more damage. Ruptured Organs (71423) is the same property at 1.0 + 0.25 (stacking) with a physical DoT (77630).
- Nanostrain Infusion (50075) adds 3 % per stack to avoid-reduce and armor-ignore.
- Disintegration Resistant Coating (79895): maximum health x 1.6, damage dealt +20 %, crit severity +20 %, avoid +5 %.
- Transmission (71356) is a 12 s cast that stuns its caster, plays Group Pull (71468) and the Fallout proxies and ends in
  Expulsion (71355, circle r40). The Fallout casts 75194 (two rings: 6-10 and 19-24 m) and 75195 (all five rings) are the
  maze's telegraphs; the persistent proxies 75183-75188 and their spin proxies 75189-75193 are rings that a positional unit
  (65752) turns.
- Strain Incubation (49303) is a 40 s physical DoT (77674) that ends in Chest Burst (48608).
- The Jabbithole pages of the Operants list the same kit for the Operant and the Distributor (Digitize, Corruption Spike,
  Strain Injection, Strain Incubation, Chest Burst, Degeneration, Fallout, Expulsion), so the kit is the unit's, not the
  compromised Operant's; retail health is 14,963,560 (23,941,696 in hard mode, matching the patch note).
- The datachron text is RaidCore's "ENGAGING TECHNOPHAGE TRASMISSION" (sic).

## Build status (2026-10-14)

Built from this doc (`docs/research/2026-10-14-initialization-core-y83.md`): `Scripts.InitializationCoreY83` (map 3040),
the encounter modules `InitializationCoreY83.Operants / Controller` and the `script` blocks of
`initialization-core-y83.json` (written by `tools/research/initialization_core_y83.py`). Level 3 for the Operants (a 20-bot raid;
`docs/community/test-reports/initialization-core-y83-sim-2026-10-14.md`).

| Part | Level | Built | Not built |
|---|---|---|---|
| Entry, lockout, event | 1 | the Defile's teleporter 70314, start in the External Access Chamber (WL 45914), event 595 (Freebots, six Control Panels, the Quarantine Door, the Operants), weekly lockout, exit panels, Immortal and the hard mode's challenge | loot tables, the prologue quests, achievements |
| The tracker | 1 | Immortal (2684), Evolutionary Revolutions (4636) and "Challenge 2" (4637) show with the Operants' objective, after the Quarantine Door (`reveal`, guess, `docs/design/designed-values.md`, "Revealing per instance") | |
| Trash | 1 | Freebots, Drillbots and Infested Corpses with their kits on timers, four packs, tuning | places from a capture, Pop Corpse, Wind Up |
| Prime Evolutionary Operants | 3 | three units, the compromised one, the 60 / 20 % switches, Transmission with the Fallout maze and Expulsion, Radiation Bath, Strain Injection and Incubation with Sternum Busters, Digitize and the links, Nanostrain Infusion, the System Reboot at a corrupted Purifier and at the enrage, the hard mode's coating | the Disguise, the damage-taken stat, a drawn turning maze, the hard mode's beam, Ruptured Organs, Volatile Contagion |

**Chosen values** are in `docs/design/designed-values.md` ("Initialization Core Y-83 (raid, Levels 1-3)"). **Retail evidence for
timings** is RaidCore's (read in full at commit 48173d4): the Radiation Bath timers (27 s, 26 s, 40 s after a Transmission),
the 60 / 20 % switches, the 15 stacks; no source gives an enrage or a kill time.

## Open questions

- Enrage timer (built: a System Reboot at 15 minutes, a guess).
- Ability cooldowns other than Radiation Bath.
- Which unit casts Fallout, and how fast it rotates (75189-75193 are forced-move spin proxies).
- How the Prime levels scale health and damage. `World.primeLevelMax` is 1 in this client build, so later Prime levels may not be present.
- The addons disagree on map ids (RaidCore continent 91/map 475, LUI 8/78). This only matters for addon compatibility.
