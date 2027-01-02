# Redmoon Terror

20-player raid aboard Mordechai Redmoon's Marauder ship. It has seven bosses and
fifteen minibosses, and shipped in two phases in 2016. Labels:
**derived** = client tables (table and row id), **reference** = public record
(URL), **guess** = extrapolation with reasoning. See [README](README.md).
Machine-readable data: `apps/bezgelor_data/priv/data/instances/redmoon-terror.json`.

## Overview

| | | Label |
|---|---|---|
| World | **3032** `Map\RedMoonTerror`, "Redmoon Terror", type 9, flags 1, veteranTierScalingType 3. Root zone 4353. Also present: 3102 `Map\RedMoonTerror40man` (public event 650 "Redmoon Terror: Mutiny", zone 4473 "Redmoon Terror 40") and 3524 (a second `Map\RedMoonTerror` row with no events). | derived (World, PublicEvent 650) |
| Public event | **705 "Redmoon Terror"** (type 22). 57 objectives, including a 100-point Oxygen meter (4653) and a 600-point Engine Heat meter (5269). | derived (PublicEvent 705) |
| Released | Phase 1 "Redmoon Rising" (4 bosses) on 17 Aug 2016, patch 1.6.0. Phase 2 "Redmoon Mutiny" (3 bosses, the minibosses, Laveka) on 16 Nov 2016, patch 1.6.3. | reference: https://wildstar.fandom.com/wiki/Redmoon_Rising ; https://wildstar.fandom.com/wiki/Patch_11/16/2016 |
| Size | 20 players, level 50 | reference: https://wildstar.fandom.com/wiki/Redmoon_Terror |
| Intro | Episode "Mordechai Returns" from Ish'amel the Bloodied (Illium, Conqueror's Square / Thayd, Spaceport Horizon). Quests: "So, Ye Wanna Be a Pirate", "Walk Like a Pirate Day" (via the Owanee Basin transit terminal to **Palaver Point**), "The Great Parley". It rewards a "Teleport Console (Palaver Point)" decor item. The game called it an intro, not an attunement. | reference: https://wildstar.fandom.com/wiki/So,_Ye_Wanna_Be_a_Pirate ; https://wildstar.fandom.com/wiki/Walk_Like_a_Pirate_Day ; https://wildstar.fandom.com/wiki/The_Great_Parley |
| Entrance | Palaver Point, world **3519** `Map\MordechaiReturns`, zone 6016. InstancePortal **267** "Redmoon Terror", creature **75506** "Redmoon Terror Teleportation Console" (internal "Palaver Point - Redmoon Terror Instance Portal"). The decor teleport (Spell4 87529) lands at WorldLocation2 53138 (715, 0, -962). | derived (InstancePortal 267, Creature2 75506, Spell4 87529) |
| Exit | InstancePortal 268 "Disembark from the Redmoon Terror", creature 75507 | derived |
| 40-man | There is no public record of a 40-man RMT. Map 3102 and event 650 look like unused leftovers. | reference (absence): https://wildstar.fandom.com/wiki/Raid ; **guess** |

**Sources.**
- Client tables.
- RaidCore: https://github.com/Immemor/RaidCore/tree/master/Encounters/RMT (commit 48173d4).
- LUI-BossMods: https://github.com/laserloui/LUI-BossMods/tree/master/Encounters/RMT.
- Patch notes on the fandom wiki.
- The Origination-Jabbit guides, seen only through search-engine summaries and marked [OJ].

The addon encounter coordinates match our objective anchors exactly: the Laveka
room centre (-723.72, 186.83, -265.19) equals WorldLocation2 51601, and Alpha
Cassus (-76.78, -95, 356.81) equals WorldLocation2 51708. So **objective
anchors can be used as boss spawn points**.

## Layout and progression

Progression teleporters (Spell4 87891-87896) show the hub-and-spoke order.
Sub-zones are in `WorldZone` (5974 Lockjaw's Brig, 5975 The Shredder, 5976 Waste
Relocation Tunnels, 5977 Bowels of the Ship, 5978 Main Engineering Core, 5982
Gho'Deke's Greenhouse, and others). **derived**

| # | Step | Anchor (WorldLocation2, position) | Objective | Label |
|---|---|---|---|---|
| 0 | Hub: Lockjaw's Brig. "Find a way into the Redmoon Terror", then "Fight your way through the Brig" (10 kills), then miniboss **Chief Warden Lockjaw** (75214) "to escape the Brig" | 49167 (17, 640, -336); 53059 (-36, 624, -580); hub teleporter 53208 (-36, 626, -269) | 4605, 4591, 4590 | derived |
| 1 | **Swabbie Ski'Li** (the Shredder), reached via "Investigate the Shredder" | 48981 (-21, 598, -896) | 4547, 4558 | derived |
| 2 | Sneak in via the Waste Relocation Shafts, then **Robomination** in the Bowels of the Ship | 47627 (-4, -203, -1335); teleporter 53209 (90, -152, -1408) | 4604, 4549 | derived |
| 3 | "Find a way to the Engineering Compartment". Minibosses **Assistant Technician Skooty** and **Chief Engine Scrubber Thrag**, then **Chief Engineer Wilbargh and Head Engineer Orvulgh** in the Main Engineering Core | 53053 (332, -196, -1063), 53052 (447, -196, -1062), 48983 (375, -212, -894) | 4611, 4552, 4553, 4550 | derived |
| 4 | Crew Quarters (phase 2): "Secure the Crew Quarters" (4). Minibosses Fry-Cook Yagar (kitchen), Mixmaster Kino (bar), Cropper Gho'Deke (hydroponics), Rackmaster Antru (interrogation), Lootwatcher Korgh (treasure), Bilgebreath (showers) | 48984 (59, -167, -567); 49178, 53066, 49177, 49180, 49181, 49182 | 4612, 4551, 4592-4597 | derived |
| 5 | Torpedo bay: Munitions Specialist Luk'ki and Torpedo Technician Dud'li, then "Survive the Elevator Ride", then **Mordechai Redmoon** at the airlock | 49183 (23, 4, 36); 49172; 48987 (109, 354, 195) | 4598, 4599, 4600, 4554 | derived |
| 6 | Deck: destroy 7 Anti-Boarding Turrets (75645), then **Star-Eater the Voracious** | - ; PTR teleport "Space Octog" lands at 51547 (-82, 351, 393), Marauder's Flight Deck | 4555, 4556 | derived; spawn is a guess (PTR teleport target) |
| 7 | "Break back into the Redmoon Terror" (bridge 50039 (-5, 203, 1002)), then the Bridge Officers (Ensign Tibargh, Navigator Luco, Lieutenant La'fet, Commander Be'ket) | 50039 | 4557, 4617 | derived |
| 8 | Find the Navigation Core, then the **Starmap** simulation | 51708 (-77, -95, 357) | 4619, 4620 | derived |
| 9 | Medbay and Morgue: Bonedoctor Muburu, Headshrinker W'gasa, Untombed Horror, Tiny | 53163, 53164, 53000, 53001 | 4613, 4623, 4625, 5141 | derived |
| 10 | **Laveka the Dark-Hearted** in the Lair of the Necroshaman | 51601 (-724, 187, -265) | 4621 (+ 5268 "Defeat Laveka after awakening her Spirit Form", hard-mode flavour) | derived |

The public order is Swabbie, Robomination, Engineers, Mordechai (phase 1), then
Star-Eater, Navigation Core, Laveka (phase 2). **reference** (wiki; RaidCore
table of contents)

## Encounters

Timers are the addon values, observed in play. Phase percentages are the HP
markers the addons draw. The internal encounter codes come from the
Spell4/Creature2 descriptions (**derived**).

### 1. Swabbie Ski'Li ("the Shredder"), e4558

- **Creatures (derived):**
  - Boss 68655 (Raid Prime 20, tier 15, est. 22.8M).
  - Adds: Risen Redmoon Cadet 69110, Grunt 69111, Plunderer 69113, Infected Redmoon Zombiething 69112, Noxious Nabber 68614, Bilious Brute 68632, Putrid Pouncer 68634.
  - Miniboss Regor the Rancid 68633.
  - Props: Shredding Blades 68515, Platform 68564, Platform Flame 68562, Fan pull unit 68545.
- **Path:** walks the bridge from (-20.05, 597.66, -809.43) to (-20.50, 597.89, -973.21). Add waves come at 11%, 45% and 66% of the walk. At the end: "WARNING: THE SHREDDER IS STARTING!". **reference** (RaidCore `Shredder.lua` START_POSITION/END_POSITION)

| Ability | Spell4 (derived) | Telegraph (derived) | Timing | Notes | Label |
|---|---|---|---|---|---|
| Swabbie Swoop | 86929 | cast 3s | - | - | derived/reference |
| Risen Repellent | 85488, 85649, 86882 | circle r17.5 | - | Knockback | derived/reference |
| Scrubber Bubbles | 77715, 83925, 83944 | channel 5s | - | Bubbles kill adds and launch players into the Shredder [OJ] | derived/reference |
| Shredder Intake / Shredder Wind | 77717/85557, 85487 | circle r200 | Shredder phase | Pulls everyone toward the Shredder | derived |
| Clean Sweep | 86850 | square 80 x 450; cast 5s | - | The lane saw. RaidCore draws 60 m lines in the W/mid/E lanes. | derived; reference |
| Junk Trap | 85738, 85745, 86752 | square 3 x 40; cast 3s | - | Hazard | derived/reference |
| Oozing Bile | 84321 | - | stacking | RaidCore warns at 8 stacks | derived/reference |
| Necrotic Lash (Noxious Nabber) | 84320 | cone r50, 20°; cast 2s | - | Interrupt | derived/reference |
| Deathwail / Gravedigger | 86782 / 86783 | cast 3.5s | - | Miniboss interrupts | derived/reference |
| Necrotic Ooze, Bile Blight, Bilerush, Bile Blast, Frenzied Pounce, Shredding Solvent, Oil Bubbles | 84317, 84326/84327, 84382, 84386, 85462/86862, 86798, 87499 | various small circles and squares | - | Add abilities | derived |

Roles [OJ]: 2 tanks, 2-3 healers, 15-16 DPS; a DPS check.

### 2. Robomination

- **Creatures (derived):** boss 66085 (tier 17, est. 25.2M), Cannon Arm 66084, Flailing Arm 66083.

| Ability | Spell4 | Telegraph | Timing | Notes | Label |
|---|---|---|---|---|---|
| Crush | 75108, 75120, 84025, 84026 | square 8.1; cast 10s | 7.5s first, then 17.5s | "Robomination tries to crush X!". A trail that follows the target. | derived; timing reference (RaidCore) |
| Incineration Laser / Melted Armor | 75496, 75618, 75626 / 83814 | rect 6 x 200; channel 10s | 18.5s after the midphase, then 42.5s | - | derived; reference |
| Noxious Belch | 83824 | channel 4s | 15.6s first, then 31.75s; 10s after the midphase | - | derived; reference |
| Cannon Fire | 83825 | cross; cast 1.9s | Arms every 45s | Interrupt | derived; reference |
| Summon Cannon / Summon Flail | 85486 / 85485 | - | every 45s | - | derived; reference |
| The Sky Is Falling | 75126, 84008 | circle r2.5 | - | - | derived; reference (patch 09/14/2016) |
| Vile Revulsion | 83941 | rect 2 x 50; cast 3s | - | - | derived |
| Decomposition | 84118-84120 | circle r3; cast 3s | - | - | derived |
| Seismic Smash | 75666 | cast 2s | - | - | derived |
| Midphase (maze) | Trash Compactor spells (56 "Compactor" spells), Tractor Beam 75623 | squares | Boss at **75% and 50%** | "The Robomination sinks down into the trash". Raid runs a maze past a Scanning Eye. | derived; reference |

### 3. Redmoon Engineers, e4550

- **Creatures (derived):**
  - Chief Engineer Wilbargh 65758 (hammer/sword, "Warrior") and Head Engineer Orvulgh 65759 (gun, "Engineer"), both tier 17, est. 25.2M.
  - Engine cores (all d18): Spark Plug 66050, Fusion Core 73111, Cooling Turbine 73112, Lubricant Nozzle 73113.
  - Wilbargh's Enhancement Field Generator 68501, Jumpstart Charge 68475, Flame Vortex 68530, Tech Prism 68650.
- **Start:** Warrior on the Spark Plug, Engineer on the Cooling Turbine. Cores start around 30% and are critical at 15%. The Insulation buff (83987) marks an inactive core. **reference** (RaidCore)
- **Engine Heat** (objective 5269, 600 points): "Engine Heat increases over time based on the health of the engine cores". Challenge 5350: keep heat under 60%. **derived**

| Ability | Spell4 | Telegraph | Timing | Notes | Label |
|---|---|---|---|---|---|
| Electroshock (Orvulgh) | 83796, 84127; debuff 83798 | rect 6 x 70; cast 1.5s | 11s first, then 18s; 12s after a jump | Target swaps platforms | derived; reference |
| Liquidate (Wilbargh) | 83810, 83812, 83813 | cast 1.1s | 12s first, then 22s | Stack on the Warrior | derived; reference |
| Rocket Jump | 83783 | cast 1.5s | - | Boss moves platforms | derived/reference |
| Discharged Plasma / Atomic Attraction | 84071 / 84052, 84053 | circle r3 | 21s after landing on the Fusion Core, then 24s | Fixating orb, kite it | derived; reference |
| Ion Clash | 84050, 84051, 84131 | circle r9 (RaidCore) | - | AoE on the debuffed player | derived; reference |
| Fire Vent | 75227 | circle r9; cast 4.5s | - | - | derived |
| Carve / Quick Shot | 75313-75314 / 75315 | cone r16 90° / rect 7 x 40 | - | Cleaves; LUI draws ±50° sword lines | derived |
| Overdrive | 83911 (Gun), 83912 (Hammer) | cast 4s | - | Teleports to (411, -200, -754) / (333, -200, -754) | derived |
| Jumpstart / Supercharger / Rampant Voltage | 84012-84015 / 84153 / 84043 | Rampant Voltage circle r45 | - | - | derived |
| Ignition Spark / Air Current | 84038-84041 / 84028-84031 | - | - | Core abilities (Spark Plug, Cooling Turbine) | derived; reference (patch 08/31/2016) |

### 4. Mordechai Redmoon, e4554

- **Creatures (derived):** boss 65800 (tier 17), Airlock Anchors 66056/66076, Redmoon Turret 66077, Kinetic Orb 66090, Airlock 65846/66079, Junk 65999/66000.
- **Anchor positions (reference: RaidCore `Mordechai.lua`):** (93.85, 353.87, 209.71), (93.85, 353.87, 179.71), (123.85, 353.87, 209.71), (123.85, 353.87, 179.71). LUI stack point: (108.63, 353.87, 175.49).

| Ability | Spell4 | Telegraph | Timing | Notes | Label |
|---|---|---|---|---|---|
| Airlock / Decompression | 75340, 86826 (Depressurize, rect 20 x 100) | - | at **85/60/35/10%** | Four anchors (Anchor Lockdown 85601); Decompression pulls the raid out | derived; reference |
| Shatter Shock / Shocking Attraction | 86749, 86755, 86762, 86770 / 86861 | cone; cast 0.5s | 11s first, then 22s | - | derived; reference |
| Cross Shot | 75463, 75473, 78026 | cast 3s | - | - | derived |
| Vicious Barrage | 85622, 85623, 87501, 87502 | cone r60 40°; cast 10.5s | 19s first, then 44s | Stack | derived; reference |
| Kinetic Discharge / Orb / Link / Fixation / Nullified | 75701, 85644-85646 / 86796-86797 / 85566, 86805 / 85613-85614 | - | 22s first, then 27s; 15s after an airlock | - | derived; reference |
| Hurtling Junk | 75500, 75510, 85586 | aura 2.5 | Airlock | - | derived |

### 5. Star-Eater the Voracious ("Octog"), e4556

- **Creatures (derived):** boss 72758 (tier 17), Tether Bomb 65808. The Squirglings and Astral Shards are summoned.
- **Spawn (guess):** the Marauder's Flight Deck, near the PTR teleport target 51547 (-82, 351, 393). There's no objective anchor for this boss.

| Ability | Spell4 | Telegraph | Timing | Notes | Label |
|---|---|---|---|---|---|
| Hookshot | 85447, 85448 | cast 1.5s | 10s first, then 30s | Pull | derived; reference |
| Flamethrower / Space Fire | 85544, 86851, 86858, 87059 / 87159 | cone r75 30°; cast 2s | 40s | Interrupt; leaves a DoT | derived; reference |
| Shred (Rend) | 85445 | circle r9 | - | Tank stacks | derived; reference |
| Summon Squirglings / Squirgling Smasher | 85597, 85598, 85706, 85707 / 86804 | cast 2.5s | - | +5% damage and healing per stack | derived; reference |
| Noxious Ink / Flaming Ink Pool / Inksplosion | 85530-85540 / 85547 / 85702, 85710 | pools grow 5.5→17.5 every 7.5s | - | - | derived; reference |
| Chaos Orb / Tether / Amplifier / Nova | 85578-85580, 87046 / 85583-85584 / 86876 / 85585 | circle r15; cast 5s | first at 85%, then ~80-85s | The Nova (85585) is the detonation of an orb and reaches the whole deck. **Not cast yet:** our orbs cannot be destroyed; they leave after 30 s and hurt nobody. | derived; reference |
| Supernova / Astral Shield / Astral Shard | 85642, 85705 / 85643, 85656, 85679 / 85610-85625 | cast 25s | midphase at **65/35/5%** | Wipe 25s after the cast | derived; reference |
| Jetpack / 30mm Cannons | 85427-86807 / 85406 | rect 20 x 90 | - | Deck ships | derived |

### 6. Navigation Core ("Starmap")

- **Creatures (derived):**
  - Navigation Core 73622; sun Alpha Cassus 66154 at (-76.78, -95, 356.81).
  - Planet Cassus 66165 ("periodically resurrects fallen allies", objective 5309).
  - Cosmic Debris 66231, Rogue Asteroid 66233, World Ender 66234.
- **Orbits (reference: RaidCore):** Aldinari r16-23, Cassus r36-44, Vulpes Nix r53-65, outer ring r84. Cardinal points N (-76.75, -96.21, 309.26), S (-76.55, 405.18), E (-30.00, 357.03), W (-124.81, 356.96). Wormhole at (-47.13, -96.21, 356.96).

| Ability | Spell4 | Telegraph | Timing | Notes | Label |
|---|---|---|---|---|---|
| Solar Flare | 84300 | rect 8 x 110; cast 3s | - | Alternates between tanks and "collectors" | derived; reference |
| Catastrophic Solar Event | 87545-87547 | rect 8 x 110 | midphase at **75/45/12%** | - | derived; reference |
| Solar Winds | 84298, 84299, 87536, 87537 | circle r95; cast 6s | ticks every 4s | Reset at about 7 stacks | derived; reference |
| Irradiated Armor / Burning Atmosphere | 84305 / 84301 | - | - | - | derived/reference |
| Accumulating Mass → Critical Mass | 84344 → 84345 | - | - | - | derived/reference |
| World Ender / Rogue Asteroid | creatures 66234 / 66233 | lines | 52s first, then 78s / 26s | - | derived; reference |
| Pulsar / Wormhole / Black Hole | 84049, 87541-87543 / 84340-84350 / 85457, 85565 | Black Hole circle r100 | - | - | derived/reference |
| Planet Collision, Deep Impact, Comet, Proton Storm, Gravity Field | 75776-75786, 75728, 75716, 84388-84395, 75691/75700 | Deep Impact circle r30 | - | - | derived |

### 7. Laveka the Dark-Hearted

- **Creatures (derived):** boss 65997 (tier 18, est. 26.4M), Tortured Apparition 65998.
- **Room centre:** (-723.72, 186.83, -265.19) = WorldLocation2 51601. Bait points NE (-697.46, 189, -291), NW (-750.67, -291), SE (-697.46, -238.5), SW (-750.67, -238.5). **reference** (RaidCore `Laveka.lua`), **derived**
- **Two realms:** things that die in the Realm of the Living (75440) go to the Realm of the Dead (75528), so adds must be killed twice. Echoes of the Afterlife (75525) stacks downstairs every 10s. **reference** [OJ]; derived spell ids.

| Ability | Spell4 | Telegraph | Timing | Notes | Label |
|---|---|---|---|---|---|
| Soulfire / Spirit of Soulfire / Spreading Soulfire | 75574, 75575 / 75576 / 87795 | circle r2 | "Laveka sets X's soul ablaze!" | Cleanse, but no faster than every 5s [OJ] | derived; reference |
| Expulsion of Souls | 75550, 87901 | circle r12; cast 6s | - | Stack | derived; reference |
| Devour Souls | 75652 | cast 14s | - | - | derived |
| Animate Bones / Boneclaw Gaze | 75584 / 85609, 85729 | cast 5s | - | Risen Boneclaws | derived; reference |
| Necrotic Breath / Bulwark / Manifest | 75600, 75608, 87763 / 75611 / 87082 | cone r120 40° / circle r14 / cast 8s | Risen Titan: 35s first, then 90s (75s near the midphase) | - | derived; reference |
| Essence Void → Essence Surge | 75524 / 75651 | circle; cast 6s / 3s | - | Interrupt; interrupt armor 1 [OJ] | derived; reference |
| Soul Eater | 86819-86822 | circle r1.5; cast 2s | 76s first, then 61s | Six orbiting orbs, radius 6-36 | derived; reference |
| Cacophony of Souls | 75591, 87778-87780 | cast 10s | - | Damages the living realm | derived; reference |
| Barrier of Souls | 87774 | - | midphase at **75/50/25%** | - | derived; reference |
| Rend the Spirit Veil / Soul Rip / Consuming Fire / Wail of the Lost Souls / Spirit Ire | 75595 / 75507 / 75526 / 75541, 75542 / 87766, 87767 | - | - | - | derived |

## Minibosses

All Raid Prime 20, tier 16 (est. 24.0M HP), from Creature2 (**derived**).
Abilities are from RaidCore `miniboss/`:
https://github.com/Immemor/RaidCore/tree/master/Encounters/RMT/miniboss
(**reference**). Spell ids are in the JSON.

| Miniboss | Id | Area | Abilities |
|---|---|---|---|
| Chief Warden Lockjaw | 75214 | Brig | Blaze Shackles (interrupt) |
| Assistant Technician Skooty | 72872 | Engineering | Pulse Cannon, Jumpstart Charge |
| Chief Engine Scrubber Thrag | 72873 | Engineering | Gigavolt |
| Fry-Cook Yagar | 72876 | Kitchen | Sauce Glob, Garbage Disposal, Grease Fire, Roasting Cubig |
| Mixmaster Kino | 72875 | Bar | Drop the Bass (40s); "sick beats" that speed up |
| Cropper Gho'Deke | 72874 | Hydroponics | Rotten Rootbrute, Scorching Stumpkin |
| Rackmaster Antru | 72879 | Interrogation | - |
| Lootwatcher Korgh | 72878 | Treasure room | health clamps at every 10% (spells "CQ Treasure 90%…20% Clamp") |
| Bilgebreath | 72877 | Showers | Odiferous Remnant |
| Munitions Specialist Luk'ki / Torpedo Technician Dud'li | 72880 / 72881 | Torpedo bay | Caustic and Incendiary Warheads / Flashbang and Radioactive Warheads (21s first, then 42s) |
| Ensign Tibargh, Navigator Luco, Lieutenant La'fet, Commander Be'ket | 72884-72887 | Bridge | (objective 4617, 4 kills) |
| Bonedoctor Muburu, Headshrinker W'gasa | 72888, 72889 | Medbay | - |
| Untombed Horror, Tiny | 72890, 72891 | Morgue | - |

## Trash

22 `[RMT] Trash` creatures (Freebooter, Deckthumper, Eeklu Hammer, Oghra Healer,
Slimesucker, Medibot, Bilge Slank, Spacewalker and others), with 37 trash
spells. All listed in the JSON. **derived**

## Loot notes

Cursed Coins and The Bloodied reputation, spent at the Triploon vendor.
**reference** (https://wildstar.fandom.com/wiki/Patch_03/08/2017). Loot tables
aren't in client data.

## Implementation notes (F3 scripting layer)

- Instance script creates PE 705 and tracks two meters: Oxygen (4653) and Engine Heat (5269).
- Spawn bosses at the derived objective anchors (validated against the addons for Laveka and Starmap). Star-Eater's position is still a guess.
- Several encounters run on the boss's position rather than HP: Shredder (walk progress) and Engineers (platforms and cores). These need scripted movement along fixed points: START/END for Swabbie, four core platforms for the Engineers.
- Laveka needs a two-realm system: a client-side phase or `ChangePhase` effect, which the client spells use (realm buffs 75440/75528).
- The minibosses are optional. Bridge Officers count as one objective.

## Build status (2026-10-13)

Built from this doc (`docs/research/2026-10-13-redmoon-terror.md`): `Scripts.RedmoonTerror` (map 3032),
the encounter modules `RedmoonTerror.Swabbie / Robomination / Engineers / Mordechai / StarEater / Starmap /
Laveka` and the `script` blocks of `redmoon-terror.json` (written by `tools/research/redmoon_terror.py`).
All seven bosses are Level 3: tuned with a 20-bot raid (`docs/community/test-reports/redmoon-terror-sim-2026-10-14.md`, #331), each killed in five to eight minutes with no deaths.

| Encounter | Level | Built | Not built |
|---|---|---|---|
| Entry, lockout, event | 1 | console 75506 on Palaver Point, start on the deck (WL 52907), event 705 (Lockjaw, the bosses in order, turrets), weekly lockout of every boss and miniboss, the Teleportation Console and return panels, the Brig seal, the Navigation Core's start of the simulation, exit ship 75507, challenges | the loot tables, the Triploon vendor, the intro quests |
| Swabbie Ski'Li | 3 | the walk (legs), add waves at 11/45/66 %, two saws with a safe lane, Scrubber Bubbles launching Risen | the Shredder's pull, Oozing Bile, the Grund champion's interrupts; the simulator killed him at 15,000,000 health (6:58) |
| Robomination | 3 | Crush, laser, belch, the arms every 45 s, the maze at 75 and 50 % (designed); the simulator killed it at 6,000,000 health, the arms and Eye at the same ratio (5:35) | the compactor rows and columns of the maze |
| Redmoon Engineers | 3 | platforms, cores, Engine Heat, Rev Up, Rocket Jump, the Supercharger; health 10,000,000 each (6:03) | Electroshock's swap, the fire orb, Ion Clash, Insulation, the cores' spells |
| Mordechai Redmoon | 3 | the four airlocks, anchors, junk, the void, the orb discharge, the 4-minute clock; health set by the simulator (5,000,000; 5:55, no deaths) | Decompression's pull, orb link/fixation, Shocking Attraction |
| Star-Eater the Voracious | 3 | Chaos Orbs, the Supernova with the Astral Shield and Shards, the wipe, the 18 s interrupt; the simulator killed him at 11,000,000 health (7:47) | Tether Bombs, jetpacks, the Oxygen meter, the ink pools' growth |
| Navigation Core (Starmap) | 3 | the simulation's start, asteroids and World Enders, Deep Impact, the sun killing planets; the simulator killed it at 8,000,000 health (6:36) | orbits, resurrections, wormholes, the black hole, Solar Winds stacks |
| Laveka | 3 | barriers with 25 Apparitions, adds, Soul Eater, Expulsion, Essence Void; the simulator killed her at 7,000,000 health (5:35) | the two realms, Echoes of the Afterlife, the orbs' orbits, the Shade (hard mode) |
| Minibosses (15), trash (22 kits, 15 packs) | 1 | kits on timers, tuning, kill credit | the bespoke mechanics, places from a capture |

**Chosen values** are in `docs/design/designed-values.md` ("Redmoon Terror (raid, Levels 1-3)").
**Retail evidence for timings** is RaidCore's (read in full at commit 48173d4: every timer in the tables above,
the Shredder's legs and lanes, the airlock phase, the Supernova wipe); no guide gives the other cooldowns, an
enrage or a kill time. No enrage was found in RaidCore or the patch notes: the wipes are mechanics (the
Shredder's saws, the Supernova, the Engine Heat meltdown, a missed airlock).

New facts from RaidCore: the Shredder is a walk that turns round (the legs and the saw lanes above),
Mordechai's airlock has no timer in the addon (it opens at the thresholds and "has been closed" by a datachron),
and Star-Eater's midphases are 85 (orbs), 65, 35 and 5 %.

## Open questions

- Enrage timers (none found: see above).
- Did the planned phase-3 hard mode ever ship? (Announced at https://mein-mmo.de/en/wildstar-redmoon-terror-raid,101507/; nothing seen in the patch notes.)
- Exact spawn points for minibosses: their objectives have anchors, but we don't know whether those are the miniboss spawns or the room centres.
- Star-Eater arena coordinates.
