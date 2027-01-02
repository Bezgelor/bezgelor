# Datascape

WildStar's 40-player raid, cut to 20 players in February 2015. The client data
is the final, 20-player version: every boss is "Raid Prime (20 Man)", difficulty
18. It has a hub with three branches of elemental wings, challenge rooms and
elemental pairs, ending with Avatus.

Labels: **derived** = client tables (table and row id), **reference** = public
record (URL), **guess** = extrapolation with reasoning. See [README](README.md).
Data: `apps/bezgelor_data/priv/data/instances/datascape.json`, with every derived
ability, telegraph and effect. This doc lists the key ones.

## Overview

| | | Label |
|---|---|---|
| World | **1333** `Map\Datascape`, type 9, flags 1, veteranTierScalingType 4. World 3042 "BAD" reuses `Map\Datascape` (a test copy). Root zone **1301**. | derived (World 1333/3042) |
| Zones | 1349 Halls of the Infinite Mind (with 2375/2376 Upper/Lower Infinite Generator Core); 2377 The Oculus; wings 1590 Earthen Biomes, 1592 Glacial Fortress, 1594 Obsidian Wastes, 2371-2373 Contemplations on Perspective; 1602 Limbo Infomatrix; 1607 Quantum Maelstrom; 1609 Corrupted Assembly Corridor (sections 4209-4214); 1610 Volatility Lattice; 1603/1604/1605 Elemental Vortex Alpha/Beta/Delta. 460 WorldLocation2 rows. | derived (WorldZone, WorldLocation2) |
| Public event | **157 "Reconstructive Memory Dive"** (type 1). It holds every kill, room, meter and challenge objective; there are 100 objectives in total. | derived (PublicEvent 157) |
| Size | 40 at launch (June 2014). Cut to 20 in patch 1.2.0 / Drop 4, 3 Feb 2015 (announced 14 Nov 2014). 40-player achievements became "Galactic Hotshots". | reference: https://mein-mmo.de/en/wildstar-datascape-raid-shrinks-from-40-to-20-was-too-stressful,21970 ; https://wildstar.fandom.com/wiki/Patch_02/03/2015 |
| Entrance | Biomech Facility Alpha, Western Grimvault: "The Antechamber" (world 1061, zone 2834). Portal creature **59189** "Enter the Datascape" (InstancePortal 131) at **(123.6, -869.2, -4095.9)**. The Caretaker (42811) is at (70, -865, -4096) and offers teleports into the instance (from 31 Jul 2014). Vendors 38285-38287 are nearby. | derived (nf-worlddb `Isigrol/WesternGrimvault.sql`; InstancePortal 131); reference: https://wildstar.fandom.com/wiki/Biomech_Facility_Alpha ; https://wildstar.fandom.com/wiki/Patch_07/31/2014 |
| Progression teleporters | Spells 75061-75090 teleport to each wing (WorldLocation2 47449-47472). This is the Caretaker's menu. | derived (Spell4 Teleport effects) |
| Attunement | Genesis Key: … Over the Gorge → **Ohmna-Potent** (kill Dreadphage Ohmna) → Partial to Patterns (Primal Patterns, 300, then 100 from 11 Sep 2014) → **The Datascape Opens** (talk to the Caretaker). Cut to four quests on 29 Sep 2015. From 30 Mar 2016 the key comes from Drusera's "Just the Beginning". Client quest 9491 "The Datascape Opens": "Make your way to Grimvault and speak with the Caretaker." | reference: https://web.archive.org/web/20150623184327/http://www.jabbithole.com/items/genesis-key-42223 ; https://wildstar.fandom.com/wiki/Patch_09/29/2015 ; https://wildstar.fandom.com/wiki/Patch_03/30/2016 ; derived (Quest2 9491) |
| Lockout | Weekly, Wednesday 2am PST. Trash respawns in 4h. Branch layouts and pairs are randomized weekly. | reference: https://wildstar.fandom.com/wiki/Raid ; https://wildstar.fandom.com/wiki/Datascape |

**Sources.**
- Client tables.
- Origination guides, 20-player era, archived Nov 2017:
  - https://web.archive.org/web/20171128114710/https://www.origination-jabbit.com/index.php/Guides/--ds/-ds-short/
  - and the per-boss pages linked below.
- Fandom wiki boss pages and patch notes, via the MediaWiki API.
- RaidCore: https://github.com/Immemor/RaidCore/tree/master/Encounters/DS
- LUI-BossMods: https://github.com/laserloui/LUI-BossMods/tree/master/Encounters/DS

**Internal codes** (`Spell4`/`Creature2` descriptions, **derived**):
- e385 System Daemons
- e387/e388/e389 Earth/Water/Fire rooms
- e390 Maelstrom Authority ("Air Boss")
- e391 Escher (logic) room
- e392 Limbo Infomatrix ("Void Desert")
- e393 Gloomclaw
- e394 Volatility Lattice ("WDB")
- e395 Elemental Pairs
- e399 Avatus

**Anchor check.** The RaidCore Avatus room centre (618.21, -174.2) matches the
Oculus memory-core anchor 24071 (618, -196, -174). The System Daemons pillar
grid centres on the objective-385 anchor (133, -226, -175). So the objective
anchors are encounter centres here too.

## Layout and progression

```
Antechamber (Western Grimvault) → Halls of the Infinite Mind ── System Daemons (133,-226,-175); generator rooms below (y -333)
                                         │
                                    The Oculus (hub; memory core 618,-196,-174; probes P2-Z/TX-67/ED-1)
              ┌──────────────────────────┼──────────────────────────┐
     Earthen Biomes (3002,-794,3402)  Glacial Fortress (3463,-723,-3532)  Obsidian Wastes (-4013,-906,2576)   ← elemental wings, minibosses
     Contemplations on Perspective     Quantum Maelstrom (7368,-250,-13012)                                    ← logic wing / Maelstrom
     Corrupted Assembly Corridor (4312,-569,-16754) Limbo Infomatrix (~-9800,-720,-16400)  Volatility Lattice (16801,-357,-17825)
     Elemental Vortex Alpha (-14308,-552,17876)   Beta (-4052,-578,17879)   Delta (9742,-526,17874)        ← pairs
                                    Avatus (Oculus centre, after all else)
```

Coordinates are **derived** (objective anchors and teleport targets).

Assignments disagree between sources:
- The archive wiki gives a fixed wing per boss: Megalith wing = Limbo, Glacial,
  Maelstrom, Vortex Alpha; Hydroflux wing = Lattice, Obsidian, Vortex Beta;
  Visceralus wing = Earthen, Gloomclaw, Contemplations, Vortex Delta.
- The official wiki says branch layouts are randomized weekly.

Sources: https://wildstaronline-archive.fandom.com/wiki/Datascape ;
https://wildstar.fandom.com/wiki/Datascape. **Guess:** the vortex-to-pair
mapping is fixed (Megalith = Alpha, Hydroflux = Beta, Visceralus = Delta, per
https://wildstar.fandom.com/wiki/Elemental_Guardians), and the floating
elementals and the challenge-room placement rotate.

**20-player clear order (reference, Origination short guide):**
1. System Daemons.
2. One of Limbo Infomatrix (Maelstrom on the way), Volatility Lattice or Gloomclaw.
3. Three elemental pairs: Earth, Water and Life fixed, each paired with Fire, Air or Logic, so 9 weekly combinations.
4. Avatus.

## Encounters

HP estimates (**guess**, formula as in [Genetic Archives](genetic-archives.md)):
- tier 11 bosses (Daemons): 19.4M
- tier 13 (Maelstrom, Gloomclaw, elementals): 20.5M
- tier 14 (Avatus): 21.7M

Wiki values (**reference**) are 40-player for most infoboxes and 20-player for
the elementals and Avatus.

### 1. System Daemons (e385)

- **Creatures:**
  - Binary System Daemon **30496** ("North") and Null System Daemon **30495** ("South").
  - Generator 42693, Teleporter "Quantum Physics" 42661, Teleporter Generator 45065, Firewall 43825.
  - Data Mine 43102, Tractor Beam 43081, Enhancement Module 43504.
  - Holdout minibosses: Defragmentation Unit 43024, Radiation Dispersion Unit 43036.

  **derived**. Wiki HP 24,230,000 each (40-player infobox). **reference**: https://wildstar.fandom.com/wiki/System_Daemons
- **Anchor:** objective 385 → 23393 (132.6, -226.2, -175.0). Disconnect target: lower generator core 34196 (87, -336, 211); upper core around 24361 (83, -333, -523). **derived**
- **Pillar sets:** phase 1 (N1-N3, S1-S3) and phase 2 (N1-N4, S1-S4), e.g. N1 (133.2, -225.9, -207.7), S1 (133.2, -225.9, -141.0). **reference** (RaidCore `SystemDaemons.lua`)
- **Composition:** 3 tanks, 3-5 healers, 12-14 DPS. **reference** (https://web.archive.org/web/20171128114753/https://www.origination-jabbit.com/index.php/Guides/--ds/System-daemons/)

| Ability | Spell4 | Telegraph (derived) | Timing | Notes | Label |
|---|---|---|---|---|---|
| Disconnect | **43377** (cast 5.2s; teleports to 34196) | - | first 41s, then 60s; 85s after an enhancement phase | Sends the top-threat tank downstairs ("INVALID SIGNAL. DISCONNECTING") | derived; reference (RaidCore, OJ) |
| Memory Wipe | 43370 (cast 4.5s) | - | after Disconnect | Threat reset | derived; reference |
| Power Surge | **43011** (cast 3s) | - | - | Interrupt. If it completes, Firewall +10%. | derived; reference |
| Purge | **44006**/44013/44015 (cast 2s) | - | 27s per Daemon | Spreading AoE (debuff 79399 per RaidCore). Stand still; double-jump to shrink it. | derived; reference |
| Overload | 43012 | - | stacking | DoT that cuts threat; removed downstairs | derived; reference |
| Upload / Download | 43469, 43478 / 43455, 43477 | circle r10 | after the 2nd pillar phase | Ring knockbacks | derived; reference |
| System Restore / Syncing / Synchronized | 43002, 45361 / 43338 / 43339 | - | HP gap >5%; Daemons <~62-67 m apart | HP sync; raid damage when they get close. System Restore heals its caster 1% of maximum health a second (43002: 20s; 45361: 4s). No source says how far it heals or when it stops, so the script sets the health (4% below the other) and casts the spell without its Heal row. | derived; reference |
| Power / Armor Enhancement | 43350, 43884 / 43585, 43885 | - | pillar phases at **70%** and **30%** | "COMMENCING ENHANCEMENT SEQUENCE" | derived; reference |
| Meltdown | 43583/43587 (cast 3.5s) | circle r16 | pillar death | Removes 5 Enhancement stacks | derived; reference |
| Laser (pillar wall) | 43889 (cast 5s) | square 6 x 100 | pillar phase | - | derived |
| Black IC | 43987-43989 | - | every 30s | Defragmentation Unit add | derived; reference |
| Data Drain, Data Wipe, Scramble, Hack and Slash, Fluctuation, Data Spike, Extract, Data Sniffer, Self-Destruct | 43443, 43080, 43099, 43102, 43103, 43104, 43106, 44001, 43964 | cones and circles 3-13 m | adds | Generator-room add waves (15s, 50s, then 90-110s) | derived; reference (RaidCore) |
| Fully Charged Firewall | 70430 | - | Firewall 100% | Wipe (adds reaching the back raise Firewall Power, objective 1465) | derived; reference |

- **Enrage:** none documented. The Firewall acts as a soft enrage. Challenge "Avatus's Wi-Fi Password is 1234" (2503). **reference + derived**

### 2. Maelstrom Authority (e390, "Air Boss")

- **Creatures:**
  - Boss **30497**.
  - Galeforce Weather Station 45941, Atmospheric Generator (tether point) 44868, Wind Wall 45383, Ice Field 46249.
  - Deep Freeze 45805, Frost Leash 49428, Shifting Current target 46628.
  - Platforms 31147; supply crate 47307.

  **derived**. Wiki HP ~52.8M (40-player). **reference**: https://wildstar.fandom.com/wiki/Maelstrom_Authority
- **Anchor:** 23394 (7367.5, -250.0, -13011.7), Quantum Maelstrom. There are 105 WorldLocation2 rows in this zone: platform sets, **guess**. **derived**
- **Composition:** 3 tanks, 3 healers, 14 DPS. Players get extra actions: **Sky Hook** 45519/45520 (platform jump) and **Grapply Hook** 45522/45523 (pull a player). **reference** (https://web.archive.org/web/20171128115115/https://www.origination-jabbit.com/index.php/Guides/--ds/Maelstrom-authority/); **derived** spell ids.

| Ability | Spell4 | Telegraph (derived) | Timing | Notes | Label |
|---|---|---|---|---|---|
| Shatter | **45503** (cast 8s) | circle r70 | fight starts here; "JUMP" 7s | Destroys the platform; jump to the next one | derived; reference |
| Activate Weather Cycle | **45104** (cast 3s) | - | Air → Ice → Lightning, no repeats | Spawns Weather Stations: 25s after the start, 13s after each cycle | derived; reference (RaidCore) |
| Accelerate Weather | 65240/65241/78319 (cast 8s) | - | stations | Interrupt. Challenge "75, Sunny, Blue Skies" (2504). | derived; reference |
| Wind Wall | 44416/44417/45331 (cast 3s) | square 5 x 40 | Air | Wind columns under players | derived; reference |
| Typhoon | 44395/44525/44526; knockback 45164-45166 | circle r10 | Air, at 30/60/90% of the cycle bar | Knocks up to 5 off the platform | derived; reference |
| Galeforce | 44414 (cast 1.8s) | square 8 x 120 | - | - | derived |
| Shifting Currents | 44923/45505/45506 (cast 2.8s) | square 120 x 120 | - | - | derived |
| Ice Breath | **44496**/44510/46166 | rect 12 x 70 | Ice | 360° rotating breath from the tanks | derived; reference |
| Crystallize | **44501**/44504/45263 (cast 2s) | circle r40 | Ice | Pulls 5 players together and encases them in ice; hook them apart first | derived; reference |
| Freeze / Slick Footing / Icicle Chain | 44377/45071/45326 (circle r4) / 44508 / 44507 | - | Ice | Sliding puddles | derived; reference |
| Static Bombshell / Static Fallout | 44392/44393 (circle r80) / 44394 (ring 10-45) | - | Lightning | Shareable shock | derived; reference |
| Lightning Strike / Conduction / Lightning Rod | 44362 (circle r3.5) / 44347 / 44323 (20s) | - | Lightning | - | derived; reference |

### 3. Limbo Infomatrix (e392, challenge room "Void Desert")

- **Creatures:** Keeper of Sands **48041** (×N, mirages), Infomatrix Antlion 48058, Giant Sandworm 48096, Digestive System 48064, Intestinal Wall 48283, Pain Rain unit 48143. **derived**
- **Anchor:** no kill objective. Objective 392: "Kill Keepers of Sands to dispel their mirages and escape". Room anchors: 19784 (-9805, -462, -16409) and teleport 47455 (-9817, -723, -16404). **derived**
- **Composition:** 3 groups following 3 tanks through tornadoes. **reference** (https://web.archive.org/web/20171128114925/https://www.origination-jabbit.com/index.php/Guides/--ds/Limbo-infomatrix/)

| Ability | Spell4 | Telegraph | Notes | Label |
|---|---|---|---|---|
| Exhaust → Desiccate | **46355** (circle r40, cast 2s) → **46356** (circle r40, cast 8s) | circles | Knockback, then a group wipe unless interrupted | derived; reference |
| Sand Shatter | 74340 | square 6 x 6 | Antlion wave | derived; reference |
| Desert Call / Wormsign / Wormquake! | 46358/78281, 72996 (cast 21s), 74591 | - | Worms erupt | derived; reference |
| Thrash | 46561 (cast 6s, circle r50) | circle | Antlion; interrupt for a MoO | derived; reference |
| Consume → Gastric Juices | 46408/46648 → 46364 | - | The worm swallows a group; break the intestinal wall | derived; reference |
| Sand Trap / Awaken Matrix / Summon Remnants / Desert Swarm / Dehydrate | 66419 (r5) / 66431 (3 x 18) / 66439 / 74376 (r3.3), 74377/74378 spin / 46353 | - | Keeper abilities. Desert Swarm is **not cast yet:** the unit that marks its area for 2 s (67771) is not built | derived; reference |

- Challenge "Havok in Limbo": kill 9+ Antlions (2521). Dehydration meter: objective 2609 (640 points). Patch 03/03/2015: 2 Antlions per cycle (was 3); Desert Swarm and Sand Trap damage −30%. **derived + reference**

### 4. Gloomclaw (e393)

- **Creatures:** boss **30498**, Corruption Pool 45310, Manifestation of Fear 45331. Adds include Strain Parasites, Corrupted Fraz, Gloomclaw Skurge, Corrupted Ravager and Volatile Maulers. **derived**. Wiki HP 54.6M, cut to 48M on 10/02/2014. **reference**
- **Anchor:** 23396 (4311.7, -569.5, -16753.9), Corrupted Assembly Corridor (6 sections, 4209-4214). **derived**
- **Sections:** WorldLocation2 24136 (4214, z -16650.8), 24137 (4213, -16722.9), 24138 (4212, -16811.3), 24139
  (4211, -16901.5), 24140 (4210, -16998.4), 24141 (4209, -17069.1): one radius-1 point per section WorldZone on
  the corridor's axis (x 4310.5). He comes up at 24136, then 24138-24141 (`Datascape.Gloomclaw`); the order is
  ours. Before December 2026 the sections were guessed 105 m apart along z, which put the last one about 105 m
  past the corridor's end. **derived** (points), **guess** (order)
- **Composition:** 3 tanks, 3-5 healers, 12-14 DPS. **reference** (https://web.archive.org/web/20171128115239/https://www.origination-jabbit.com/index.php/Guides/--ds/Gloomclaw/)

| Ability | Spell4 | Telegraph (derived) | Timing | Notes | Label |
|---|---|---|---|---|---|
| Rupture | **44171**/66628 (cast 4s) | circle r400 | first ~35s, then 39-43s | Raid-wide; sets the fight back a phase. Interrupt armor 8 (was 10). | derived; reference (RaidCore, patch 03/17/2015) |
| Corrupting Rays | 44042 (cast 11.5s) | - | - | - | derived |
| Plague Smash | 44043 (cast 1.5s) | square 10 x 100 | - | Knockdown columns | derived; reference |
| Corruption Pool | 44322/44326/44368 | circle r5 | - | Pools on the tank | derived; reference |
| Manifest Corruption | 44440/44442/44445 | square 100 x 200 | final phase | Tethers players to eggs | derived; reference |
| Manifest Fear / Blinding Fear | 44018/44605/44606 / 44375/44376/44607 (circle r5) | - | - | - | derived; reference |
| Burrow | 44281/44925 (cast 8.5s), knockback 45362 | - | phase change | Moves to the next essence (**guess** at the mapping) | derived |
| Repair Essence / Essence Shard | 44647/45035/45036, 44604/44639 | - | - | Heal the two Logic Essences (meters 1570/1571, 1582/1583) to 100% | derived; reference |
| Concentrated Essence | 77583 | circle r6 | add deaths | Healing-boost pools | derived; reference |
| Wall of Corruption | 45048/45049/45083 (cast 3.5s) | - | Corrupted Ravager | Interrupt armor 2 | derived; reference |

- **Phases:** Corruption Shield thresholds 100/85/65/45/25/16/0% (objective 1557). Corruption timer: objective 1572, "Full corruption" ~106-111s. **reference (RaidCore) + derived**
- **Challenge:** "Defy Corruption" (2505).

### 5. Volatility Lattice (e394, challenge room)

- **Creatures:** Avatus (WDB) **48213** (untargetable), Laser Gun 48783, Omega Laser 48984. Data Devourers spawn during the fight. **derived**
- **Anchor:** objective 394 "Escape Avatus' attention" → 22042 (16801, -357, -17825). **derived**
- **Composition:** 2 tanks, 3-5 healers, 13-15 DPS. **reference** (https://web.archive.org/web/20171128115205/https://www.origination-jabbit.com/index.php/Guides/--ds/Volatility-lattice/)

| Ability | Spell4 | Telegraph | Timing | Notes | Label |
|---|---|---|---|---|---|
| Disintegration Sequence / Mark of Enmity | **46725**/46727 (cast 3s, circle r5) / 47160 | moving circle | beam 44s / 58s | "Avatus sets his focus on X!" | derived; reference (RaidCore) |
| Null and Void | **69485** (cast 10s, circle r150) | - | pillars every 45-75s, 10s timeout | "Avatus prepares to delete all data!" Turn off 4 pillars or wipe. | derived; reference |
| Data Devour | **47012** (cast 10s) | square 5 | devourers every 10-68s | Destroys a floor block. Challenge "Malware Byter" (2522). | derived; reference |
| Format C:\ | **47023** (cast 15s) | square 60 x 60 | 40% and 80% Exit Power | Shield intermission; the floor goes on some 12 m beyond the square on every side, and who runs there is safe | derived; reference |
| Vertical Locomotion / Omega Laser | 46838/70715 / **47161**/47162/47431 (rect 25 x 200) | - | 20% and 60% Exit Power | Jump-pad laser walls | derived; reference |
| Obliterate | **46870**/72778 (cast 5s, rect 270 x 230) | - | after each intermission | Hide behind the Logic Wall, or behind Avatus: the field is the half of the room he looks at | derived; reference; designed (7 m round a wall is safe) |
| Nullify / Data Buffer | 46925/46929/70611 (circle r35) / 46909 | - | adds | - | derived; reference |

- **Exit Power** (objective 1817): 100 points to escape. **Enrage: 576s.** **derived + reference (RaidCore)**

### 6. Elemental Pairs (e395)

- **Creatures (each Raid Prime 20, tier 13, est. 20.5M):**
  - Megalith (Earth) **30499**
  - Hydroflux (Water) **30500**
  - Visceralus (Life) **30501**
  - Aileron (Air) **30502**
  - Pyrobane (Fire) **30503**
  - Mnemesis (Logic) **30504**
  - Essence of Life (Life-with-Logic combo) 49896

  **derived**
- **Wiki 20-player HP (reference):** Megalith 14.0-17.5M, Hydroflux 16-20M, Visceralus 12-18.8M, Aileron 12-16.7M, Pyrobane 12.5-17.5M, Mnemesis 16.2-20M. Source: https://wildstar.fandom.com/wiki/Megalith and the other boss pages.
- **Anchors:** objectives 395/396/397 → Vortex Alpha 23398 (-14307.6, -551.8, 17876.1), Beta 23399 (-4052, -578, 17879), Delta 23400 (9742, -526, 17874). **derived**
- **Pairing:**
  - Fixed: Megalith in Alpha, Hydroflux in Beta, Visceralus in Delta.
  - Rotating each week: Aileron, Pyrobane, Mnemesis.
  - The guardians take 90% less damage when close together (05/19/2015).
  - Life pairs share a health pool.

  **reference**: https://wildstar.fandom.com/wiki/Elemental_Guardians ; https://wildstar.fandom.com/wiki/Patch_05/19/2015
- **Enrage pattern:** "Time to die, sapients!" (Avatus incoming), then 34s to the wipe. **Avatus-incoming times** (RaidCore/LUI):

  | Pair | Seconds |
  |---|---|
  | Earth + Air | 280 |
  | Earth + Logic | 310 |
  | Water + Fire | 380 |
  | Water + Logic | 421 |
  | Earth + Fire | 425 |
  | Life + Logic | 480 |
  | Air + Life | 500 |
  | Water + Air, Life + Fire, Earth + Air (RC) | not given |

  Spell **78363/78370/78371 "Obliteration"** ([DS] e395 e396 e397) is the enrage cast, **guess**. **reference + derived**

| Pair | Key abilities (Spell4, derived) | Mechanics and timers (reference, OJ pairs guide and RaidCore `Ep*.lua`) | Challenge (derived objective) |
|---|---|---|---|
| Earth + Air | Fierce Swipe 49884/49885/50300 (cone 10-26, 80°), Superquake 53076/73196/73205, Momentum 51350, Rockfall 49916, Supercell 73285/83232, Surging Wind 46800-46802, Walls of Wind 46874, Twirl 46774 | Supercell 65s, then 80s; tornado 16-17s; Fierce Swipe ~16s; Raw Power 60s | Deep Impact (2506) |
| Earth + Fire | Superquake, Momentum, Rock Smash 50078, Flame Wave 49869, Mine Trigger 50234 / Knock Lava Mine 51355, **Ragnarok 49890** (cast 30s), Blaze 49886, Pool of Superheated Magma 54214 | Lava floor at ~94s, then 89s (lasts 28s); obsidian every 11-14s | The Floor Is Lava (2507) |
| Earth + Logic | Snake (Snake Snack 74570/80118), Defragment 52006/52007/70001, Alphanumeric Hash 47587/47589/47677, Crystalline Matrix 52292, Cloud Computing 52571 | Defrag 10s, then 40s; data caches every 60s; snake retargets every 20s | Cloud Computing (2508) |
| Water + Fire | Drenched 52874 / Engulfed 52876, Raging Rapid 47326, Geyser 47067, Watery Grave 53192 / Funeral Pyre 53196, Flame Wave, Lava Mine | Bombs every 30s (explode after 10s); Ice Tomb 26s, then 15s. **Built** (`Datascape.WaterFire`): the Frost and Fire Bombs (75058, 75059: four players each, who get rid of them in pairs), the stacks of Drenched and Engulfed (every 4 s within 60 m) and the Ice Tombs (64790, 74326). Not built: the push as a pair gets rid of its bombs (52984), the circles the client draws round the bearers (52977, 52982), and the edge of the two auras (73201, 52978) | Heat Transfer (2510; ≤13 stacks), lost at the 14th |
| Water + Air | Geyser, Raging Rapid, **Tsunami 53243** (cast 30s), **Glacial Icestorm 46307/46308/79338**, Frozen Shard 47104, Twirl, Surging Wind | Midphase 60s, then 88s; tombs every 30s; icestorm 15s | Whiteout (2509) |
| Water + Logic | Imprison 51744/51745, Defragment, Alphanumeric Hash, Derez 47741, Electrolyzed Defragmentation 47757, Memory Buffer 70017 | Logic starts with 500 interrupt armor, −20 per Hydro orb; midphase 75s, then 85s; Imprison 33s, then 25s | Escaping the Crystalline (2511) |
| Life + Fire | Blinding Light 47593 (cast 8.5s, 5 cones; in the client they turn by a third, ours stand still), Life Orbs 48518, Detonate 48520, Thorns 70455 / Primal Entanglement 73178, Hives 74391-74394, Meteor 70702, **Inferno Wave 73185/73215/73216**, Wildfire 53029 | Midphase every 90s | Fire Dancer (2524) |
| Life + Air | Blinding Light, Life Orbs, Thorns, Healing Presence 74619, Annihilation Orb 53769, Twirl | Midphase 90s (lasts 35s); thorns 15-35s; healing tree 30-35s | Annihilation Averted (2523) |
| Life + Logic | Blinding Light, Snake, Defragment, Alphanumeric Hash, **Combinatorial Genomics 47900-47902**, Vibromatic Synthesis 47543/47544, Derezzify 47739 | Defrag 21s, then 50s; thorns 30s | Combinatorial Genomics (2525; midphase ≤40s) |

- **Implementation notes:**
  - One pair script per vortex. Choose the floating partner each week from a seeded RNG, keyed on the lockout week, so every instance agrees.
  - The Avatus-incoming enrage timer depends on the pair (table above).
  - The proximity damage reduction (90%) is a pair-wide aura check.

### 7. Avatus (e399)

- **Creatures:**
  - Avatus **30505** (tier 14, est. 21.7M). Wiki 20-player HP **72,000,016**, so the multiplier formula **underestimates by 3.3x** here. Use the wiki value. **reference** (https://wildstar.fandom.com/wiki/Avatus)
  - Phase god units 48907 (P0), 46320 (multiphase), 48719 (Soldier P3), 48720 (Settler P4), 48724 (Scientist P5), 48725 (Explorer P6).
  - Holo Hand 48977, Lateral Shot Cannon 47771.
  - Color-room bosses: Mobius Physics Constructor 46267 (yellow, Explorer), Unstoppable Object Simulation 32272 (green, Settler), Excessive Force Protocol 46268 (red, Soldier), Infinite Logic Loop 46266 (blue, Scientist).
  - Clashing Forces 45779 (final showdown), The Caretaker 32378.

  **derived**
- **Anchor:** objective 398's memory core 24071 (618, -196, -174) = RaidCore room centre (618.21, -174.2). **derived + reference**
- **Composition:** 3 tanks, 3 healers, 14 DPS. Two tanks need intimidates, and everyone carries 1-2 interrupts. **reference** (https://web.archive.org/web/20171128115439/https://www.origination-jabbit.com/index.php/Guides/--ds/Avatus/)

| Ability | Spell4 | Telegraph (derived) | Timing | Notes | Label |
|---|---|---|---|---|---|
| Obliteration Beam | **45892**/45897; spin 46172 CCW / 46173 CW | rotating beams | first 26s, then ~37s | Two big rotating cannon beams. **Not built yet, so he does not cast it:** 45897 draws the strips for 4 s, then 45892 burns in them for 12 s while he turns a third of a circle. | derived; reference (RaidCore) |
| Gun Grid / Laser Grid / Threat Deterrent Grid | 44498 (cast 0.4s, lane 5 x 90), 44799 (2s, 8 x 100), 44582 and 44583 (channels) / 46047, 46066 | grid | first 21s; interval 112 / 112 / 81s by main phase | "SECURITY PROTOCOL: Gun Grid Activated." Targeted, Trampoline, Grid and Spew variants. **The Gun Grid is not built yet**: phase 1 has no grid. (45321, cast for it before, is the client's "Explorer Phase Laser Grid": it covers the whole floor for eight seconds.) The names of 46047 ("Medic Clone Telegraph") and 46066 ("Medic Clone Proxy Move") say that they are not the grids of phases 2 and 3 either. | derived; reference |
| Annihilation | **44785** (cast 2.8s, circle r12) | - | - | Huge hit on top threat | derived; reference |
| Burning Exhaust | 44726/44727 | rear circle | - | Lasers behind him | derived; reference |
| Binding Strike | **45051**/45055/45061 | cone 13-55, 100° | - | Big stun; one player CC-breaking frees all | derived; reference |
| Disruption Beam | 44545/44546/44649 | square 6 | - | Narrow targeted beams | derived; reference |
| Phase Punch | **45371**/69858 (cast 1.8s; 3.3s after 01/20/2015) | - | - | Sends a player to the maze; never the tank | derived; reference |
| Holo Hands: Smack / Crushing Blow / Strikethrough / Electric Field / Holo-Crush | 46747-46753 / 44537, 45859, 64886 (circle r5, interrupt) / 44519, 44522 (rect 6 x 32) / 44473, 44474 / 44452 | - | Hands or Cannons 22s after the phase start | Hand HP 6M → 5.5M | derived; reference |
| Holo Cannons: Shock Bola / Energized Bombardment / Energized Shrapnel / Cannon Blast | 45222-45235 / 45113-45176 / 45119-45134 (8 angles) / 45265 | circles | active 93 / 93 / 64s | Cannon HP 2M → 1.85M. **Not built yet:** Shock Bola with its cast (45236, 9 s). The Shrapnel comes only with the Bombardment (45113), not by itself: 45222 and 45119 are hits without a warning. | derived; reference |
| Portals | 44704 Giant Red Beam, 44707 Giant Green Beam, matrices 44858-44985 | - | **75% and 50%** | "Avatus' power begins to surge! Portals have opened!" Max 10 players per colour. | derived; reference |
| Final Showdown | Clashing Forces 45779; Caretaker 32378 | - | **25%** | Avatus vs the Caretaker. Destroy cannons every 23s. Don't kill Fragmented Data Chunks (challenge 2512). | derived; reference |

- **Colour rooms (reference: OJ Avatus):**
  - **Yellow:** Mobius Physics Constructor. Sinking platforms; blind every 29s. Challenge "Treading Carefully" (2513). His Laser Grid (45321) is held back until the room with its platforms is built.
  - **Green:** Unstoppable Object Simulation. Tower defence. Challenge "The Best Defense": fewer than 18 towers (2516).
  - **Red:** Excessive Force Protocol. Clones; time limit 135000 ms. Challenge "Tactical Strike" (2515).
  - **Blue:** Infinite Logic Loop. Matrix dispels in order. Challenge "Reduced Row Echelon" (2514).

  The objective ids and the 135000 ms timer are **derived** (PublicEventObjective 2513-2516).
- **Enrage:** none documented.

## Minibosses and wings

All Raid Prime 20, tier 11 (est. 19.4M), **derived**. Mechanics are
**reference**: https://web.archive.org/web/20171128120531/https://www.origination-jabbit.com/index.php/Guides/--ds/Ds-minibosses/

| Miniboss | Id | Anchor (derived) | Mechanics (reference) |
|---|---|---|---|
| Optimized Memory Probes P2-Z / TX-67 / ED-1 (Oculus) | 31667 / 61818 / 61819 (objectives 648 / 649 / 650), Fragmented Memory 48826 | 22028 (619, -205, -508) / 22029 (952, -205, -174) / 22030 (619, -205, 159) | Induced Latency, Fragmented Memory Purge, Obliteration Beam at 75/50/25% |
| Bio-Enhanced Broodmother (Earth) | 31885 | 39122 (3002, -794, 3402) | spider; Toxic Web |
| Fully-Optimized Canimid (Earth) | 48168 | 39123 (3463, -817, 3282) | Terra Spike |
| Logic Guided Rockslide (Earth) | 48171 | 39124 (3585, -792, 3544) | Fissure Challenge "Seismic Stomper": plug 3 fissures in 60s (2517, 60000 ms) |
| Frost-Boulder Avalanche ×2 (Water) | 31677, 56200 | 23451 (3463, -723, -3532) | Frost Bite, Clobber, Icicle Storm, Cyclone at ~80/50%. "Cool Running": kill in <2 min (2518). |
| Frostbringer Warlock (Water) | 31674 | 23451 | Exploding Ice, Piercing Ice, Frost Waves, Glaciate |
| Warmongers Agratha / Chuna / Talarii (Fire) | 48295, 48916, 48917 | 39125 / 39126 / 39127 (around -4013…-4353, -906, 2401-2583) | Bombs, Conflagration, Totems, Incinerate, Fire Elementals. Heat meter. **Not built yet:** Conflagration (47663, 2.9 s cast, then circles drawn for 2 s, 72275, then their fire 47664), the Totems, the Heat meter and Incinerate (71436, 6.5 s cast: roots up to six players 71464, then the beams 71438 and their hit 71467). |
| Grand Warmonger Tar'gresh (Fire) | 48177, 49665 | 39128 (-4369, -825, 2683); boss teleports 39785/39784 | Meteor Storm, Pulverize. "Firewalker" (2519). |
| Abstract Augmentation Algorithm / Hyper-Accelerated Skeledroid / Augmented Herald of Avatus (Logic, "Escher room") | 49985, 48065, 48374 | - | Data Deconstruction, Amplify, Quantum Scramble / Crush, Devastating Smash / Cube Smash, Essence Siphon. "Defy Perspective": all three in 25 min (2526, 1500000 ms). "Timed Out": the wing in 50 min (2520, 3000000 ms). |

**Missing from the Abstract Augmentation Algorithm:** the Quantum Processing Units (Creature2 54748, "[DS] Miniboss - e1888
Summons - Escher Room"). In retail the boss amplifies one of them, which puts a nearly room-wide damaging telegraph on it
(**reference**, the guide above). Amplification is Spell4 61203: at once, a heal of 100 % of the target's health and twice its
size for 60 s (**derived**). The units are not in our room, so our boss does not cast it; on itself it would be a full heal.
Still to do: the units' number, places and timing (unknown), and their own spells: Processor Damage Aura 61178, amplified 61208, and
auto attack 61271. The guide also gives Quantum Scramble (61215) to the units; our boss casts it until they are there.

## Trash

31 `[DS] Trash` creatures (Oculus Firewall Core Protector 31670 and others; Water,
Fire and Oculus packs) with 103 trash abilities, all in the JSON. **derived**
Patch 07/31/2014 trimmed the basepop clusters and gave the Oculus "Anti-Viral
Core Protectors" faster cleaves and an Anti-Virus Protocol snare. **reference**

## Loot notes

- Datascape gear is ilvl 116/120; ilvl 96 is recommended to enter. Source: https://www.thecomfywizard.com/posts/wildstar-gear-progression-guide-f2p-edition
- Avatus mount "Data Drifter" (11 Sep 2014). Artifact-weapon chain starts with a rare Avatus drop (Feb 2015).
- Challenge modes can drop legendary accessories (03/17/2015).
- Elemental pairs drop essences again from 22 Mar 2017.

All **reference** (patch notes). There are no loot tables in client data.

## Build status (2026-10-13)

Built from this doc (`docs/research/2026-10-13-datascape.md`): `Scripts.Datascape`
(map 1333) and the encounter modules `Datascape.SystemDaemons / MaelstromAuthority /
LimboInfomatrix / Gloomclaw / VolatilityLattice / ElementalGuardian / Avatus` with the
`script` blocks of `datascape.json` (written by `tools/research/datascape.py`). Simulated
with 20 bots (`docs/community/test-reports/datascape-sim-2026-10-14.md`, #331): Gloomclaw (at 7,000,000 health,
7:53, no deaths) and the Maelstrom Authority (at 4,500,000, 5:27, 6 deaths) are Level 3; the System Daemons, the
Volatility Lattice and Avatus were not killed by the bot raid; the Limbo Infomatrix and
the elemental pairs were not simulated. Since 1.2.14 everything has the original game's health (21,000,014 and
28,350,000 for those two; "Datascape" in docs/design/designed-values.md).

| Encounter | Level | Built | Not built |
|---|---|---|---|
| Entry, lockout, event | 1 | portal 59189 (Western Grimvault), start WL 47472 (the Halls teleporter's destination), event 157 (Daemons, the three pairs, the datacores, Avatus), weekly lockout of every boss and miniboss (Limbo and the pairs by the script), the Teleporter and Console, the weekly roster, the Avatus seal, exit portal 65316, challenges | the client's action-bar menu, the Caretaker attunement, the wings' randomisation beyond the pairs |
| System Daemons | 2 | pull together, Synchronized and System Restore, Disconnect with the generator room, Power Surge and the Firewall, Black ICs, the enhancement sequences at 70 and 30 % with pillars, Meltdown, Laser, Upload/Download | the generator room's holdout minibosses and adds |
| Maelstrom Authority | 3 | platforms and Shatter, the weather cycle with its stations, Accelerate Weather, Typhoon at 30/60/90 % | Sky Hook, Grapply Hook, the Ice and Lightning mechanics beyond their spells |
| Limbo Infomatrix | 2 | three Keepers, Exhaust and Desiccate, antlion waves, the worm and the wall, Dehydration, the clear | Wormquake! eruptions, water nodes, the boundary shield |
| Gloomclaw | 3 | shield thresholds as burrows with waves, the sections, Rupture and armor 8, the corruption clock, essences | Manifest Corruption's eggs, Concentrated Essence pools |
| Volatility Lattice | 2 | Exit Power, Null and Void, Data Devourers, Format C:\ and Obliterate, Omega Laser, the 576 s enrage | Mark of Enmity's moving circle, the jump-pad lasers, line of sight |
| Elemental Pairs | 1+ | pairing, the pairing's kit with its published timers, proximity, shared Life pool, Avatus incoming and the wipe | the own mechanics of eight of the nine pairings (Water + Fire has its bombs, stacks and tombs) |
| Avatus | 2 | grids, Hands or Cannons, portals at 75 and 50 % with the color-room bosses, the Final Showdown at 25 % | the maze, the color rooms as arenas, the data chunks |
| Minibosses (13), trash (31 kits, 13 packs) | 1 | kits on timers, phases of the probes and the Avalanche, tuning, kill credit | the bespoke mechanics, places from a capture |

**Chosen values** are in `docs/design/designed-values.md` ("Datascape (raid,
Levels 1-3)"). **Retail evidence for timings** is RaidCore's (the Daemons'
Disconnect 41/60/85 s and pillar sequences at 70/30 %, Gloomclaw's Rupture and
shield thresholds, the Lattice's 576 s, Avatus's beam and grid timers, the pairs'
Avatus-incoming times) and the Jabbithole health; no guide gives the other
cooldowns or a kill time.

## Open questions

- Was the branch layout fixed or random in the final build? This matters for the instance generator.
- 40-player mechanics (the client only has 20-player tuning).
- Ability cadences other than the addon timers above. Enrage for Daemons, Maelstrom, Gloomclaw and Avatus.
- Spawn positions for Limbo and Lattice adds, Maelstrom platform layouts (105 anchors in zone 1607 to classify), and Avatus's colour-room arenas (zones 2371-2373 and Avatus helper units).
- Avatus HP: the formula gives 21.7M against the wiki's 72M; the archived Jabbithole page agrees with the wiki, so the data uses 72,000,016. The corrected creature formula (BaseHealth + 14 x Stamina, with Creature2OverrideProperties; #229/#230) now gives 72,000,014, so the 3.3 times is explained.
