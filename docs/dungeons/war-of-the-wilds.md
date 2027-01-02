# War of the Wilds

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/war-of-the-wilds.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [AW] | https://web.archive.org/web/20230428191319/https://wildstaronline-archive.fandom.com/wiki/War_of_the_Wilds | Champions, shrine bosses, medals |
| [TTH] | https://web.archive.org/web/20250816051647/http://www.tentonhammer.com/guides/wildstar-adventures-war-of-the-wilds-guide | Map and route |
| [OC] | https://web.archive.org/web/20230430113511/https://www.ownedcore.com/forums/mmo/wildstar/wildstar-guides/480220-guide-veteran-war-of-wilds.html | Veteran, objective timers, 2014-06-17 patch |
| [JH] | https://web.archive.org/web/20250719204507/https://www.jabbithole.com/public-events/war-of-the-wilds-158 (and `the-short-straw-170/171`, `execute-commander-brezas-strategy-optional-175`) | Objective strings |

Videos: https://www.youtube.com/watch?v=vqfKcqkb0RU; Lord Hoarfrost (Pulse, veteran)
https://www.youtube.com/watch?v=lgdIJDelsek; veteran gold
https://www.youtube.com/watch?v=EzGrs6XBaJQ.

## Overview

**Client identity (derived):**

- World.tbl row 1393: asset `Map\AdventureNorthernWilds`, name "", type 6, flags 20, primeLevelMax 0, veteranTierScalingType 0, rewardRotationContentId 0.
- Chunk bounds [1088, 784, 1215, 895] (32-unit cells, origin cell 1024), so the playable box is roughly x 2048..6112, z -7680..-4128 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 84 `.area` files under `Map/AdventureNorthernWilds/`; the ones with real geometry (>20 KB) are: 3046 (93 KB), 3047 (121 KB), 3048 (121 KB), 3049 (121 KB), 304a (121 KB), 304b (114 KB), 3145 (485 KB), 3146 (2037 KB), 3147 (2457 KB), 3148 (2533 KB), 3149 (2282 KB), 314a (2242 KB), 314b (1677 KB), 3244 (952 KB), 3245 (2014 KB), 3246 (2553 KB), 3247 (2418 KB), 3248 (2144 KB), 3249 (2245 KB), 324a (2370 KB), 324b (2043 KB), 3344 (1486 KB), 3345 (1963 KB), 3346 (2288 KB), 3347 (2584 KB), 3348 (2613 KB), 3349 (2208 KB), 334a (2214 KB), 334b (2280 KB), 334c (40 KB), 3443 (30 KB), 3444 (1591 KB), 3445 (2403 KB), 3446 (2690 KB), 3447 (3596 KB), 3448 (3973 KB), 3449 (3438 KB), 344a (2772 KB), 344b (2832 KB), 344c (299 KB), 3543 (37 KB), 3544 (2417 KB), 3545 (2472 KB), 3546 (2991 KB), 3547 (3849 KB), 3548 (4396 KB), 3549 (3499 KB), 354a (3000 KB), 354b (3066 KB), 354c (76 KB), 3643 (37 KB), 3644 (2731 KB), 3645 (3415 KB), 3646 (4463 KB), 3647 (3704 KB), 3648 (3429 KB), 3649 (3191 KB), 364a (3119 KB), 364b (3249 KB), 364c (99 KB), 3743 (74 KB), 3744 (2671 KB), 3745 (3361 KB), 3746 (3924 KB), 3747 (3932 KB), 3748 (3565 KB), 3749 (3249 KB), 374a (2982 KB), 374b (3088 KB), 374c (393 KB), 3844 (49 KB), 3845 (235 KB), 3846 (177 KB), 3847 (36 KB), 3849 (83 KB), 384a (498 KB), 384b (307 KB), 0608 (239 KB), 0609 (256 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 35 "Northern Wilds"; 595 "" (parent 593); 597 "Northern Wilds" (parent 590); 604 "Coldburrow Cavern" (parent 597); 4354 "Coldburrow Village" (parent 2438); 4355 "Samu-Samu Run" (parent 2438); 4356 "Icefury Canyon" (parent 2438); 4357 "Glaciax's Rise" (parent 2438); 4360 "Coldburrow Cavern" (parent 4359); 4361 "Coldburrow Cavern" (parent 4359).
- MatchingGameMap 55: "War of the Wilds", game type 47 "Adventures - 25+" (team 5, level 25-50), recommended item level 25, achievement category 88.
- MatchingGameMap 56: "Veteran: War of the Wilds", game type 44 "Veteran Adventures - 50+" (team 5, level 50-50), recommended item level 60, achievement category 88.

- MOBA-style: side with the Skeech, capture control points, kill AI enemy
  champions, complete bonus objectives, destroy the Giant Moodie Totem before the
  Moodies destroy yours (reference,
  https://web.archive.org/web/20210418110937/https://wildstar.fandom.com/wiki/War_of_the_Wilds).
- Both factions; the intro "The Short Straw" has an Exile version (E170: Commander
  Breza, Professor Darven, kill the Dominion Warrior) and a Dominion version (E171:
  Colonel Rakaar, Director Gigasta, kill the Exile Warrior) (derived; reference
  [JH]).
- Entrance: Sim Core 52541 (InstancePortal 94) at (3313.9, -1017.6, -907.4) in
  Whitevale, world 51 (derived: NF world DB capture,
  `nf-worlddb/repo/Alizar/Whitevale.sql` line 51037).
- Level 25 normal, 50 veteran (veteran creatures are tier 3, derived).

## Layout and progression

- Main event 158 (type 13 AdventureNorthernWilds): bars 1658 Skeech Totem Health
  and 1659 Moodie Totem Health, 408 Destroy the Giant Moodie Totem (100-point
  bars), 462 Request Assistance (derived).
- A narrow horizontal map with 13 capturable totems; Moodies spawn from the
  Giant Moodie Totem's lair (reference, [TTH], which calls the lair "the far east" in one place and "the very
  West" in another; the client's anchors put the Giant Moodie Totem, WorldLocation2 19299 at x 3929, about 1000 units *west* of the Skeech
  base at x 4994: the anchors win). Holding totems
  weakens the Moodie Shaman on the Giant Totem and adds Skeech soldiers (reference,
  [AW]). Control points: "Building Skeech Totem" spells and promotions (Promote to
  Tribeguard, Skug Herder, Packmaster, Frost Shaman, Blood Shaman, Berserker,
  derived) upgrade your minions.
- Strategy objectives (sub-events 175 Exile / 176 Dominion, derived): Take 5
  Energy Nodes or Moodie Totems (180 s), Kill Dominion/Exile champions (4, 240 s),
  Kill 20 Moodies (240 s), Capture an Ancient Shrine (255 s), Don't Die (120 s), Kill
  the Targeted Champion (105 s), Capture 3 Energy Nodes (300 s) (derived timers).
  They appear at 10 and 15 totems on normal, 5 and 10 on veteran ([AW]); or 10
  minutes after the start and after the previous one, never repeating ([OC]).
- Optional sub-event 165 "Assist Your Ally!" (25 s) (derived).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 158 "War of the Wilds" (type 13, zone 35):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 408 | ResourcePool | 100 | TG2812 | WL19299 (3928.7, -695.3, -5313.6) r10 | 0 | main | Destroy the Giant Moodie Totem: Lead your Skeech allies to victory against the Moodies |
| 462 | Script | 1 | TG2812: 25952 |  | 0 | main | Request Assistance: (Optional) Request assistance from Allies |
| 1658 | ResourcePool | 100 | TG2812 |  | 0 | main | Skeech Totem Health |
| 1659 | ResourcePool | 100 | TG2812 | WL19299 (3928.7, -695.3, -5313.6) r10 | 0 | main | Moodie Totem Health |
| 5185 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the adventure: Guide the rookie through the adventure for extra rewards! |
| 5228 | Script | 1 |  |  | 0 | main |  |
| 5229 | Script | 1 |  |  | 0 | main |  |
| 5230 | Script | 1 |  |  | 0 | main |  |

Public event 165 "(Optional) Assist Your Ally!" (type 11, zone 35):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 443 | Script | 1 | TG2812: 25952 |  | 0 | main, 25s limit | Assist Your Ally!: An Ally has requested your assistance |

Public event 170 "The Short Straw" (type 11, zone 35):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 508 | TalkTo | 0 | TG6410 |  | 0 | main | Meet with $(creature=26867): Meet $(creature=26867) in the Skeech cave |
| 509 | Exterminate | 0 |  |  | 0 | main | Kill Rootbrutes: Kill Rootbrutes guarding the mysterious energy source |
| 510 | ActivateTargetGroup | 1 | TG2983 |  | 0 | main | Build a Skeech Totem: Build a Skeech Totem on the mysterious energy source |
| 511 | TalkTo | 0 | TG6410 | WL20285 (4781.5, -719.7, -5664.2) r4 | 0 | main | Observe Skeech: Observe the Skeech outside the cave |
| 512 | KillTargetGroup | 2 | TG2991: 26046, 52470 | WL20285 (4781.5, -719.7, -5664.2) r4 | 0 | main | Kill Moodies: Kill Moodies guarding the nearby control point |
| 513 | Script | 1 |  | WL20285 (4781.5, -719.7, -5664.2) r4 | 0 | main | Follow Professor Darven: Follow Professor Darven outside the cave |
| 514 | ActivateTargetGroup | 1 | TG2983 | WL20336 (4689.7, -731.5, -5644.2) r10 | 0 | main | Retake the Control Point: Retake the captured Control Point |
| 515 | Script | 1 |  | WL20341 (4692.1, -732.4, -5650.7) | 0 | main | Kill the Dominion Warrior |
| 516 | TalkTo | 1 | TG6411 | WL20344 (4717.9, -735.9, -5668.4) | 0 | main | Meet with $(creature=26868): Meet with $(creature=26868) near the cave entrance |
| 2473 | TimedWin | 1 | TG6411 | WL20344 (4717.9, -735.9, -5668.4) | 0 | main, 41s limit | Receive the Mission Briefing |

Public event 171 "The Short Straw" (type 11, zone 35):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 542 | TalkTo | 0 | TG6410 |  | 0 | main | Meet with $(creature=27056): Meet $(creature=27056) in the Skeech cave |
| 543 | Exterminate | 0 |  |  | 0 | main | Kill Rootbrutes: Kill Rootbrutes guarding the mysterious energy source |
| 544 | ActivateTargetGroup | 1 | TG2983 |  | 0 | main | Build a Skeech Totem: Build a Skeech Totem on the mysterious energy source |
| 545 | TalkTo | 0 | TG6410 | WL20285 (4781.5, -719.7, -5664.2) r4 | 0 | main | Observe Skeech: Observe Skeech outside the cave |
| 546 | KillTargetGroup | 2 | TG2991: 26046, 52470 | WL20336 (4689.7, -731.5, -5644.2) r10 | 0 | main | Kill Moodies: Kill Moodies guarding the nearby control point |
| 547 | Script | 1 |  | WL20285 (4781.5, -719.7, -5664.2) r4 | 0 | main | Follow Director Gigasta: Follow Director Gigasta outside the cave |
| 549 | ActivateTargetGroup | 1 | TG2983 | WL20336 (4689.7, -731.5, -5644.2) r10 | 0 | main | Retake the Control Point: Retake the captured Control Point |
| 550 | Script | 1 |  | WL20341 (4692.1, -732.4, -5650.7) | 0 | main | Kill the Exile Warrior |
| 551 | TalkTo | 1 | TG6411 | WL20344 (4717.9, -735.9, -5668.4) | 0 | main | Meet with $(creature=27057): Meet with $(creature=27057) near the cave entrance |
| 2474 | TimedWin | 1 | TG6411 | WL20344 (4717.9, -735.9, -5668.4) | 0 | main, 41s limit | Receive the Mission Briefing |

Public event 175 "(Optional) Execute Commander Breza's Strategy" (type 11, zone 35):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 566 | ActivateTargetGroup | 5 | TG2727 |  | 0 | main, 180s limit | Take 5 Energy Nodes or Moodie Totems: Capture 5 Energy Nodes |
| 567 | Script | 4 | TG7951: 52428, 52429, 52431, 52432, 52433, 52434, 52435, 52436 ... |  | 0 | main, 240s limit | Kill Dominion champions |
| 568 | KillTargetGroup | 20 | TG2778: 26046, 52470 |  | 0 | main, 240s limit | Kill 20 Moodies |
| 569 | ActivateTargetGroup | 1 | TG2895 | WL37995 (4349.4, -746.3, -5608.4) | 0 | main, 255s limit | Capture an Ancient Shrine: Capture one of the three Ancient Shrines |
| 570 | TimedWin | 1 |  |  | 0 | main, 120s limit | Don't Die: Keep all Team Members alive |
| 571 | Script | 1 |  |  | 0 | main, 105s limit | Kill the Targeted Champion: Kill the targeted Dominion champion |
| 2219 | ActivateTargetGroup | 3 | TG2727 |  | 0 | main, 300s limit | Capture 3 Energy Nodes |

Public event 176 "(Optional) Execute Colonel Rakaar's Strategy" (type 11, zone 35):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 572 | ActivateTargetGroup | 5 | TG2727 |  | 0 | main, 180s limit | Take 5 Energy Nodes or Moodie Totems: Capture 5 Energy Nodes |
| 573 | Script | 4 | TG7951: 52428, 52429, 52431, 52432, 52433, 52434, 52435, 52436 ... |  | 0 | main, 240s limit | Kill Exile champions |
| 574 | KillTargetGroup | 20 | TG2778: 26046, 52470 |  | 0 | main, 240s limit | Kill 20 Moodies |
| 575 | ActivateTargetGroup | 1 | TG2895 | WL37995 (4349.4, -746.3, -5608.4) | 0 | main, 255s limit | Capture an Ancient Shrine: Capture one of the three Ancient Shrines |
| 576 | TimedWin | 1 |  |  | 0 | main, 120s limit | Don't Die: Keep all Team Members alive |
| 577 | Script | 1 |  |  | 0 | main, 105s limit | Kill the Targeted Champion: Kill the targeted Exile champion |
| 2220 | ActivateTargetGroup | 3 | TG2727 |  | 0 | main, 300s limit | Capture 3 Energy Nodes |

## Encounters

**Neutral shrine bosses** (one ability per boss must be interrupted; killing one
upgrades your minions at a nearby totem) (reference, [AW]):

| Boss | Creature2 N / V (derived) | Abilities |
|---|---|---|
| Lord Hoarfrost (frost giant) | 25967 / 52497 | Rock Throw; Unearthing Smash (frontal knock-up + 6 rocks on a hexagon); Devastation (big knockback AoE; interrupt or he gets a 5 s snaring aura) |
| The Frozen Corrupter (ravager) | 25970 / 52499 | Frontal double smash; Strain Overgrowth (telegraph follows each player, then 5 s stun roots); Call of Darkness (adds; interrupt) |
| Glaciax (crystal guardian) | 25968 / 52498 | Ground Slam; Heavy Rain (leap, telegraph grows twice); Maelstrom (huge AoE on the tank; interrupt) |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Frost Orb | 31610 |   |  | dmg magic 1 | `Frost Orb - NWADV - Skeech - Basic Magic Attack [AA]` | derived |
| Frost Ball | 31626 |   | cd 4s | summon c13145, ->s31627, npc delay 3000ms | `Frost Ball - Skeech -  NWADV` | derived |
| Frost Ball - Proxy | 31627 |   |  | ->s31628 | `Frost Ball - Proxy - Skeech - NWADV` | derived |
| Frost Ball - Damage | 31628 |   | chan 3s | dmg phys 0 | `Frost Ball - Damage - Skeech - NWADV [O]` | derived |
| Frost Orb | 31640 |   |  | dmg magic 1 | `Frost Orb - NWADV - Moodie - Basic Magic Attack [AA]` | derived |
| Frost Ball | 31654 |   | cd 4s | summon c13145, ->s31655, npc delay 3000ms | `Frost Ball - Moodie -  NWADV` | derived |
| Frost Ball - Proxy | 31655 |   |  | ->s31656 | `Frost Ball - Proxy - Moodie - NWADV` | derived |
| Frost Ball - Damage | 31656 |   | chan 3s | dmg magic 0 | `Frost Ball - Damage - Moodie - NWADV [O]` | derived |
| Giant Frost Ball | 31710 |   | cast 3s | dmg magic 3.5 | `Giant Frost Ball - NWADV - Skeech Queen [S]` | derived |
| Ice Wave | 45098 | TD1724 (circle r3.5) |  | ->s38478 | `Ice Wave - NWADV - Ice Trail - Moodie -  GTAE Projectile` | derived |
| Ice Wave | 45099 | TD1725 (circle r3.5) |  | dmg magic 2, Knockdown 2s, forced move | `Ice Wave - NWADV - Moodie - Ice Trail -  AE Proxy [M]` | derived |
| Ice Wave | 45101 | TD4265 (circle r3.5) |  | ->s38478 | `Ice Wave - NWADV - Ice Trail - Skeech -  GTAE Projectile` | derived |
| Ice Wave | 45102 | TD4266 (circle r3.5) |  | dmg magic 2, Knockdown 2s, forced move | `Ice Wave - NWADV - Skeech - Ice Trail -  AE Proxy [M]` | derived |
| Unearthing Smash | 45387 | TD1737 (circle r7) | cast 2s, chan 3s | dmg phys 2.5, Knockdown 1.5s, ->s38494, ->s38495, ->s38496, ->s38497, ->s38499, ->s38493, npc delay 2000ms | `Witch Giant - Unearthing Smash - NWADV [M]` | derived |
| Devastation | 45389 | TD1674 (circle r17) | cast 2s | dmg magic 0.12, ->s38440, Snare 0.5s, npc delay 1000ms | `Witch Giant - Devastation - NWADV [O]` | derived |
| Ice Wave | 66220 | TD1724 (circle r3.5) |  | ->s69194 | `Ice Wave - NWADV - Ice Trail - Moodie -  GTAE Projectile` | derived |
| Ice Wave | 66221 | TD4265 (circle r3.5) |  | ->s69194 | `Ice Wave - NWADV - Ice Trail - Skeech -  GTAE Projectile` | derived |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Dark Energy | 31711 |   | cast 3s, cd 1s | dmg magic 1/0.35/0.5/0.65/0.8/0.95/1, prop163=0.25 | `Dark Energy - NWADV - Moodie Shaman [O]` | derived |
| Xenosurge | 31821 |   | cast 2s, cd 5s | npc delay 3000ms, ->s26926, ->s26927, ->s26928, ->s26929, ->s26930, ->s26931, ->s26932, ->s26933, ->s26934, ->s26935, ->s26936, ->s26937 | `Shadow Ravager - Summoned - NWADV` | derived |
| Call of Darkness | 45390 |   | cast 7s, chan 7s | summon c46709 | `Strain Ravager - Call of Darkness - Base n` | derived |
| Strain Overgrowth | 45500 |   | cast 2s | ->s62882, npc delay 2500ms | `Wilds Ravager - Strain Overgrowth - Base n` | derived |
| Power Surge | 45501 |   |  | dmg tech 2, ->s43862 | `Wilds Ravager - Power Surge - Proxy [M]` | derived |
| Strain Overgrowth | 62882 | TD2519 (circle r2) | cast 2s | ->s62883 | `NWADV - Strain Overgrowth - Single Target` | derived |
| Strain Overgrowth | 62883 | TD2518 (circle r2) |  | dmg tech 2, ->s62884 | `NWADV - Strain Overgrowth - Proxy [M]` | derived |
| Strain Overgrowth | 62884 |   |  | Stun 4s | `NWADV - Strain Overgrowth - Stun Proxy` | derived |
| Strain Overgrowth | 62885 |   | cast 2s | ->s62886, npc delay 2500ms | `Strain Overgrowth - NWADV - Power Surge - Base n` | derived |
| Strain Overgrowth | 62886 | TD2519 (circle r2) | cast 2s | ->s62887 | `Strain Overgrowth - NWADV - Power Surge - Single Target` | derived |
| Strain Overgrowth | 62887 | TD2518 (circle r2) |  | dmg tech 2, ->s62888 | `Strain Overgrowth - NWADV - Power Surge - Proxy [M]` | derived |
| Strain Overgrowth | 62888 |   |  | Stun 4s | `Strain Overgrowth - NWADV - Power Surge - Stun Proxy` | derived |
| Ravage | 66180 | TD3617+5 (circle r5 x6) | cast 3.6s, chan 3s | dmg phys 1.5/2/2.5, Knockdown 3s, npc delay 1500ms | `(at) NWADV Ravager - Ravage [S]` | derived |
| Swipe | 66181 | TD3664 (cone 17.5l 120deg) |  | dmg phys 1 | `(at) NWADV - Ravager - Auto-Attack #1 [AA]` | derived |
| Swipe | 66182 | TD3664 (cone 17.5l 120deg) |  | dmg phys 1 | `(at) NWADV - Ravager - Auto-Attack #2 [AA]` | derived |
| Call of Darkness | 66240 |   | cast 7s, chan 7s | summon c46709 | `Strain Ravager - Call of Darkness - Base n` | derived |
| Strain Overgrowth | 66403 |   | cast 2s | ->s69339, npc delay 2500ms | `Strain Overgrowth - NWADV - Power Surge - Base n` | derived |
| Strain Overgrowth | 69339 | TD2519 (circle r2) | cast 2s | ->s69340 | `Strain Overgrowth - NWADV - Power Surge - Single Target` | derived |
| Strain Overgrowth | 69340 | TD2518 (circle r2) |  | dmg tech 2, ->s69341 | `Strain Overgrowth - NWADV - Power Surge - Proxy` | derived |
| Strain Overgrowth | 69341 |   |  | Stun 4s | `Strain Overgrowth - NWADV - Power Surge - Stun Proxy` | derived |
| Dark Energy | 70999 |   | cast 3s, cd 1s | dmg magic 2/2/0.35/0.5/0.65/0.8/0.95, prop163=0.25 | `Dark Energy - NWADV - Skeech Queen [O]` | derived |

**Enemy champions** (reference, [AW]; ids derived): five AI champions, always
Flint or Panzera and at least two healers; Request Assistance teleports allies and
must be interrupted. Pairs (Exile name / Dominion name): Flint / Panzera 25710
(Warrior: Whirlwind, Leap, Grapple); Shadovin / Umbra 25714 (Stalker); Syke /
Empirius 25706 (Esper: Delusional turns you into a Jabbit for 4 s); Masterson /
Sarabella 25708; Mekka / Lectro 25707 (Engineer); Ardent / Ignacio 25709;
Greenshoots / Sagittaurus 25705 (Spellslinger); Adora / Zappo 25703; Doctor
Mendwell / Healos 25704. The ids given are the Dominion-named rows (25703-25714,
"NWADV"; veteran 52428-52438); the client also has Krule 25711 (Berserker
Stalker), not in the guide list. The Exile-named champions are separate rows
described "<class> - Exile - Northern Wilds Adventure" (for example 25719
Healer Spellslinger, 25720 Medic, 25721 DPS Spellslinger) (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Exile Disguise - Healer Spellslinger | 31349 |   |  |  | `Exile Disguise - Healer Spellslinger -  NWADV` | derived |
| Exile Disguise - Medic | 31350 |   |  |  | `Exile Disguise - Medic -  NWADV` | derived |
| Exile Disguise - DPS Spellslinger | 31351 |   |  |  | `Exile Disguise - DPS Spellslinger -  NWADV` | derived |
| Exile Disguise - CC Esper | 31352 |   |  |  | `Exile Disguise - CC Esper -  NWADV` | derived |
| Exile Disguise - Bot Engineer | 31353 |   |  |  | `Exile Disguise - Bot Engineer -  NWADV` | derived |
| Exile Disguise - Pet DPS Esper | 31354 |   |  |  | `Exile Disguise - Pet DPS Esper -  NWADV` | derived |
| Exile Disguise - Pyro Engineer | 31355 |   |  |  | `Exile Disguise - Pyro Engineer -  NWADV` | derived |
| Exile Disguise - Tank Warrior | 31356 |   |  |  | `Exile Disguise - Tank Warrior -  NWADV` | derived |
| Exile Disguise - Berserker Stalker | 31357 |   |  |  | `Exile Disguise - Berserker Stalker -  NWADV` | derived |
| Exile Disguise - Ganker Stalker | 31358 |   |  |  | `Exile Disguise - Ganker Stalker -  NWADV` | derived |
| Moodie Warrior | 31680 |   | cast 1s | scale, prop7=8140N, heal, prop42=1340N, AssaultRating=-955N, SupportRating=-955N, prop7=17850V, prop42=2000V, AssaultRating=-670V, SupportRating=-670V | `Moodie Warrior - NWADV - Disguise 1` | derived |
| Establish Rally Point | 32149 |   | cast 2s, cd 90s | summon c26719 | `Tank Warrior - Establish Rally Point - Northern Wilds Adventure` | derived |
| Battle Prowess | 42984 |   |  | AssaultRating=30, SupportRating=30, prop47=2.25, prop34=4, prop33=4, prop7=50 | `PC Engineer - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43007 |   |  | AssaultRating=30, SupportRating=30, prop47=2.25, prop34=4, prop33=4, prop7=50 | `PC Esper - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43008 |   |  | AssaultRating=30, SupportRating=30, prop47=2.25, prop34=4, prop33=4, prop7=50 | `PC Medic - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43009 |   |  | AssaultRating=30, SupportRating=30, prop47=2.25, prop34=4, prop33=4, prop7=50 | `PC Spellslinger - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43010 |   |  | AssaultRating=30, prop47=2.25, prop34=4, prop33=4, prop7=50 | `PC Stalker - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43013 |   |  | AssaultRating=30, SupportRating=30, prop47=2.25, prop34=4, prop33=4, prop7=50 | `PC Warrior - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43511 |   |  | prop7=144N, AssaultRating=8N, prop32=4N, prop34=3N, prop47=2N, SupportRating=18N, prop33=4N, prop43=3N, ->s43524, ->s43525, ->s43526, prop176=0.09, prop43=8, AssaultRating=35, prop32=20, SupportRating=300, prop178=-600, prop7=455V, AssaultRating=98V, prop32=9V, prop34=9V, prop47=6V, SupportRating=66V, prop33=9V, prop43=7V, prop43=12, AssaultRating=115, prop32=54, SupportRating=1130 | `NPC Pyro Engineer - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43512 |   |  | prop7=144N, AssaultRating=18N, prop32=4N, prop34=3N, prop47=2N, SupportRating=18N, prop33=4N, prop43=3N, ->s43629, ->s43630, ->s43631, SupportRating=32, AssaultRating=48, prop43=5, prop34=5, prop33=8, prop7=374V, AssaultRating=98V, prop32=9V, prop34=9V, prop47=6V, SupportRating=74V, prop33=9V, prop43=7V, SupportRating=110, AssaultRating=165, prop43=8, prop34=14, prop33=19 | `NPC Bot Engineer - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43513 |   |  | prop7=408N, AssaultRating=20N, prop32=4N, prop34=3N, prop47=2N, SupportRating=30N, prop33=2N, prop43=2N, ->s43632, ->s43633, ->s43634, prop7=1350V, AssaultRating=88V, prop32=9V, prop34=9V, prop47=6V, SupportRating=132V, prop33=5V, prop43=5V | `NPC CC Esper - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43515 |   |  | prop7=313N, AssaultRating=30N, prop32=3N, prop34=41N, prop47=2N, SupportRating=24N, prop33=2N, prop43=3N, ->s43635, ->s43636, ->s43637, prop7=1000V, AssaultRating=95V, prop32=7V, prop34=6V, prop47=6V, SupportRating=106V, prop33=5V, prop43=7V | `NPC Pet DPS Esper - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43516 |   |  | prop7=408N, AssaultRating=24N, prop32=3N, prop34=2N, prop47=4N, SupportRating=30N, prop33=3N, prop43=3N, ->s43638, ->s43639, ->s43640, prop7=1350V, AssaultRating=90V, prop32=7V, prop34=6V, prop47=12V, SupportRating=123V, prop33=7V, prop43=7V | `NPC Healer Medic - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43518 |   |  | prop7=338N, AssaultRating=30N, prop32=6N, prop34=3N, prop47=2N, SupportRating=18N, prop33=3N, prop43=4N, ->s43641, ->s43642, ->s43643, prop38=10, prop39=0.1, prop7=1110V, AssaultRating=132V, prop32=14V, prop34=9V, prop47=6V, SupportRating=85V, prop33=7V, prop43=9V | `NPC DPS Spellslinger - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43519 |   |  | prop7=408N, AssaultRating=24N, prop32=4N, prop34=3N, prop47=2N, SupportRating=30N, prop33=3N, prop43=4N, ->s43644, ->s43645, ->s43646, prop38=10, prop39=0.1, prop7=1360V, AssaultRating=124V, prop32=9V, prop34=12V, prop47=6V, SupportRating=89V, prop33=7V, prop43=9V | `NPC Healer Spellslinger - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43520 |   |  | prop7=144N, AssaultRating=30N, prop32=3N, prop34=4N, prop47=3N, SupportRating=18N, prop33=4N, prop43=3N, ->s43647, ->s43648, ->s43649, prop38=100, prop39=0.1, prop7=456V, AssaultRating=112V, prop32=7V, prop34=12V, prop47=9V, SupportRating=86V, prop33=9V, prop43=7V | `NPC Ganker Stalker - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43521 |   |  | prop7=144N, AssaultRating=18N, prop32=3N, prop34=3N, prop47=3N, SupportRating=18N, prop33=4N, prop43=3N, ->s43651, ->s43652, ->s43653, AssaultRating=24, SupportRating=48, prop33=4, prop7=200, prop32=2, prop7=537V, AssaultRating=98V, prop32=7V, prop34=9V, prop47=9V, SupportRating=87V, prop33=9V, prop43=7V, AssaultRating=80, SupportRating=193, prop33=10, prop7=559, prop32=7 | `NPC Berserker Stalker - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43522 |   |  | prop7=144N, AssaultRating=18N, prop32=2N, prop34=3N, prop47=4N, SupportRating=18N, prop33=4N, prop43=3N, ->s43654, ->s43655, ->s43656, AssaultRating=24, SupportRating=48, prop33=6, prop7=600, prop43=6, prop7=515V, AssaultRating=49V, prop32=5V, prop34=9V, prop47=12V, SupportRating=66V, prop33=7V, prop43=7V, AssaultRating=73, SupportRating=146, prop33=15, prop7=1560, prop43=9 | `NPC Tank Warrior - Battle Prowess - NWADV` | derived |
| Controlled Burn | 43524 |   |  |  | `Pyro Engineer - Milestone 1 - NWADV` | derived |
| Trail Blazer | 43525 |   |  |  | `Pyro Engineer - Milestone 2 - NWADV` | derived |
| Fire Catcher | 43526 |   |  |  | `Pyro Engineer - Milestone 3 - NWADV` | derived |
| Tech Support | 43629 |   |  |  | `Bot Engineer - Milestone 1 - NWADV` | derived |
| Expansion Pack | 43630 |   |  |  | `Bot Engineer - Milestone 2 - NWADV` | derived |
| Outsourcing | 43631 |   |  |  | `Bot Engineer - Milestone 3 - NWADV` | derived |
| Slowing Strikes | 43632 |   |  |  | `CC Esper - Milestone 1 - NWADV` | derived |
| Lethal Force | 43633 |   |  | proc | `CC Esper - Milestone 2 - NWADV` | derived |
| Guardian Angel | 43634 |   |  |  | `CC Esper - Milestone 3 - NWADV` | derived |
| Paranoia | 43635 |   |  | proc | `Pet DPS Esper - Milestone 1 - NWADV` | derived |
| Wild Imagination | 43636 |   |  |  | `Pet DPS Esper - Milestone 2 - NWADV` | derived |
| Delusional Ego | 43637 |   |  |  | `Pet DPS Esper - Milestone 3 - NWADV` | derived |
| Restorative Healing | 43638 |   |  | proc | `Healer Medic - Milestone 1 - NWADV` | derived |
| Radiant Light | 43639 |   |  | ->s43907 | `Healer Medic - Milestone 2 - NWADV` | derived |
| Quarantine | 43640 |   |  |  | `Healer Medic - Milestone 3 - NWADV` | derived |
| Sure Footed | 43641 |   |  | proc | `DPS Spellslinger - Milestone 1 - NWADV` | derived |
| Turn Up the Heat | 43642 |   |  |  | `DPS Spellslinger - Milestone 2 - NWADV` | derived |
| Hitman | 43643 |   |  |  | `DPS Spellslinger - Milestone 3 - NWADV` | derived |
| Cautious Combatant | 43644 |   |  |  | `Healer Spellslinger - Milestone 1 - NWADV` | derived |
| Purify | 43645 |   |  | proc | `Healer Spellslinger - Milestone 2 - NWADV` | derived |
| Healing Surge | 43646 |   |  |  | `Healer Spellslinger - Milestone 3 - NWADV` | derived |
| Open Wounds | 43647 |   |  | proc | `Ganker Stalker - Milestone 1 - NWADV` | derived |
| Smoke Screen | 43648 |   |  | proc | `Ganker Stalker - Milestone 2 - NWADV` | derived |
| Precision Strikes | 43649 |   |  |  | `Ganker Stalker - Milestone 3 - NWADV` | derived |
| Bloodthirst | 43651 |   |  | proc | `Berserker Stalker - Milestone 1 - NWADV` | derived |
| No Escape | 43652 |   |  |  | `Berserker Stalker - Milestone 2 - NWADV` | derived |
| Unstoppable Force | 43653 |   |  |  | `Berserker Stalker - Milestone 3 - NWADV` | derived |
| Reverberating Armor | 43654 |   |  | proc | `Tank Warrior - Milestone 1 - NWADV` | derived |
| Solid Footing | 43655 |   |  |  | `Tank Warrior - Milestone 2 - NWADV` | derived |
| Magnetic Personality | 43656 |   |  |  | `Tank Warrior - Milestone 3 - NWADV` | derived |
| Call for Gank | 45173 |   |  |  | `Call for Gank - NWADV - Champion Behaviors` | derived |
| Quick Slash | 45174 | TD4305+2 (cone 6l 120deg x3) |  | dmg phys 0.17, Stun 1.5s | `Ganker Stalker - [AA] - Quick Slash (Base) - NWAdv` | derived |
| Whiplash | 45190 | TD4308 (cone 8l 120deg) |  | ->s45191, ->s45192 | `Berserker Stalker - AA - Whiplash (Base) - NWAdv` | derived |
| Whiplash | 45191 | TD2077+2 (cone 6.5l 90deg; cone 6l 40deg x2) |  | dmg tech 0.11, ->s45193 | `Berserker Stalker - AA - Whiplash (Proxy 1) - NWAdv [O]` | derived |
| Whiplash | 45192 | TD2080+2 (cone 6.5l 90deg; cone 6l 40deg x2) |  | dmg tech 0.11 | `Berserker Stalker - AA - Whiplash (Proxy 2) - NWAdv [O]` | derived |
| Esper Health Evaluation Signal | 45199 |   |  |  | `Esper Health Evaluation Signal - NWADV - Individual AI Behavior` | derived |
| Guarded Strikes | 45203 |   |  | ->s45206, ->s45204 | `Tank Warrior - Guarded Strikes (Base) - NWAdv` | derived |
| Guarded Strikes | 45204 |   |  | ->s45206 | `Tank Warrior - Guarded Strikes (Proxy) - NWAdv` | derived |
| Guarded Strikes | 45205 |   |  | prop42=1.1 | `Tank Warrior - Guarded Strikes (Buff) - NWAdv` | derived |
| Guarded Strikes | 45206 |   |  | dmg phys 0.7, ->s45205 | `Tank Warrior - Guarded Strikes (Damage) - NWAdv [M]` | derived |
| Gain Healer Facility | 45280 |   |  |  | `Gain Healer Facility - NWADV - Team Fight` | derived |
| Veteran Bloodlust | 54816 |   |  | proc | `Veteran Bloodlust - Berserker Stalker - NWADV` | derived |
| Wounded | 54818 |   |  | dmg tech DoT 0.25, Snare 1s | `Wounded - Veteran Bloodlust - Berserker Stalker - NWADV [O]` | derived |
| Slipstream | 54821 |   |  | prop101=2 | `Slipstream - DPS Spellslinger - VETERAN - NWADV` | derived |
| Healing Bolt | 55107 |   |  | heal | `Healing Bolt - Medic Bot - NWADV` | derived |
| Dodge Deflection | 60447 |   |  | prop101=1 | `Dodge Deflection - DPS Spellslinger - Northern Wilds Adventure` | derived |

**Giant Moodie Totem** 25952 and Samu-Samu Chieftain 25958 (derived): the final
target is "a Moodie atop a skull" with heroes and Moodies spawning (reference,
[TTH]).

## Trash

Samu-Samu (Moodie) minions 26046 / 52470 (derived) stream along the lanes; the
Skeech army grows with captured totems (reference, [AW]).

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 26868 | Commander Breza | `Commander Breza - NWADV - Intro` | 25-50 | Group Prime | 20 (Tank) | 219 |
| 27057 | Colonel Rakaar | `Colonel Rakaar - NWADV - Intro` | 25-50 | Group Prime | 20 (Tank) | 219 |
| 52497 | Lord Hoarfrost | `Lord Hoarfrost - Frost Giant - VETERAN - Boss - NWADV` | 50 | Group Prime | 1 (Bruiser) | 897 |
| 52498 | Glaciax | `Glaciax - Crystal Guardian - VETERAN  - Boss - NWADV` | 50 | Group Prime | 20 (Tank) | 897 |
| 52499 | The Frozen Corrupter | `The Frozen Corrupter - Ravager - VETERAN - Boss - NWADV` | 50 | Group Prime | 14 (RangedDPS) | 897 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 25967 | Lord Hoarfrost | `Lord Hoarfrost - Frost Giant - Boss - NWADV` | 25-50 | Group Superior | 1 (Bruiser) | 897 |
| 25968 | Glaciax | `Glaciax - Crystal Guardian  - Boss - NWADV` | 25-50 | Group Superior | 20 (Tank) | 897 |
| 25970 | The Frozen Corrupter | `The Frozen Corrupter - Ravager - Boss - NWADV` | 25-50 | Group Superior | 14 (RangedDPS) | 897 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 25703 | Zappo | `Zappo - Healer Spellslinger - NWADV` | 25-50 | Group Minion | 13 (RangedDPS) | 170 |
| 25704 | Healos | `Healos - Healer Medic - NWADV` | 25-50 | Group Minion | 7 (DefensiveHealer) | 170 |
| 25705 | Sagittaurus | `Sagittaurus - DPS Spellslinger - NWADV` | 25-50 | Group Minion | 5 (OffensiveHealer) | 170 |
| 25706 | Empirius | `Empirius - CC Esper - NWADV` | 25-50 | Group Minion | 5 (OffensiveHealer) | 170 |
| 25707 | Lectro | `Lectro - Bot Engineer - NWADV` | 25-50 | Group Minion | 13 (RangedDPS) | 170 |
| 25708 | Sarabella | `Sarabella - DPS Esper - NWADV` | 25-50 | Group Minion | 5 (OffensiveHealer) | 170 |
| 25709 | Ignacio | `Ignacio - Pyromaniac - NWADV` | 25-50 | Group Minion | 21 (Tank) | 170 |
| 25710 | Panzera | `Panzera - Dominion Tank Warrior - NWADV` | 25-50 | Group Minion | 21 (Tank) | 170 |
| 25711 | Krule | `Krule - Berserker Stalker - NWADV` | 25-50 | Group Minion | 11 (MeleeDPS) | 170 |
| 25714 | Umbra | `Umbra - Ganker Stalker - NWADV` | 25-50 | Group Minion | 11 (MeleeDPS) | 170 |
| 25719 | Adora | `Healer Spellslinger - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 24 (Summoner) | 171 |
| 25720 | Doctor Mendwell | `Medic - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 7 (DefensiveHealer) | 171 |
| 25721 | Greenshoots | `DPS Spellslinger - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 5 (OffensiveHealer) | 171 |
| 25722 | Syke | `CC Esper - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 13 (RangedDPS) | 171 |
| 25729 | Mekka | `Bot Engineer - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 10 (MeleeDPS) | 171 |
| 25731 | Masterson | `Pet DPS Esper - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 10 (MeleeDPS) | 171 |
| 25732 | Ardent | `Pyro Engineer - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 20 (Tank) | 171 |
| 25733 | Flint | `Tank Warrior - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 19 (MeleeHeavy) | 171 |
| 25734 | Raizar | `Berserker Stalker - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 19 (MeleeHeavy) | 171 |
| 25735 | Shadovin | `Ganker Stalker - Exile - Northern Wilds Adventure` | 25-50 | Group Minion | 19 (MeleeHeavy) | 171 |
| 25782 | Rhok | `Rhok - Mammodin - DPS Esper Pet - NWADV` | 25-50 | Group Minion | 20 (Tank) | 170 |
| 25783 | Rex | `Rex - Dagun - DPS Esper Pet - NWADV` | 25-50 | Group Minion | 10 (MeleeDPS) | 170 |
| 25887 | Maimbot R4 | `Dominion - Maim Bot R4 - NWADV` | 25-50 | Group Minion | 10 (MeleeDPS) | 170 |
| 25890 | Maimbot R4 | `Exile - Maim Bot R4 - NWADV` | 25-50 | Group Minion | 10 (MeleeDPS) | 171 |
| 25952 | Giant Moodie Totem | `Giant Moodie Totem - NWAdv` | 25-50 | Group Grunt | 20 (Tank) | 891 |
| 25956 | Giant Skeech Totem | `Giant Skeech Totem - NWAdv` | 25-50 | Group Grunt | 20 (Tank) | 890 |
| 25957 | Coldburrow Queen | `Skeech Queen - NWAdv` | 25-50 | Group Challenger | 1 (Bruiser) | 219 |
| 25958 | Samu-Samu Chieftain | `Samu-Samu Chieftan - NWAdv` | 25-50 | Group Challenger | 1 (Bruiser) | 891 |
| 26314 | Xenobite Queen | `Xenobite Queen - Summoned - NWADV` | 25-50 | Group Minion | 20 (Tank) | 892 |
| 26316 | Crystal Guardian | `Crystal Guardian  - Summoned - NWADV` | 25 | Group Minion | 20 (Tank) | 892 |
| 26961 | Panzera | `Panzara - Tank Warrior (Intro Version) - NWADV` | 25-50 | Group Minion | 21 (Tank) | 219 |
| 27102 | Flint | `Flint - Tank-Warrior (Dominion Intro Version) - NWADV` | 25-50 | Group Minion | 19 (MeleeHeavy) | 219 |
| 52428 | Zappo | `Zappo - VETERAN - Healer Spellslinger - NWADV` | 50 | Group Minion | 13 (RangedDPS) | 170 |
| 52429 | Healos | `Healos - VETERAN - Healer Medic - NWADV` | 50 | Group Minion | 7 (DefensiveHealer) | 170 |
| 52431 | Sagittaurus | `Sagittaurus - VETERAN - DPS Spellslinger - NWADV` | 50 | Group Minion | 5 (OffensiveHealer) | 170 |
| 52432 | Empirius | `Empirius - VETERAN - CC Esper - NWADV` | 50 | Group Minion | 5 (OffensiveHealer) | 170 |
| 52433 | Lectro | `Lectro - VETERAN - Bot Engineer - NWADV` | 50 | Group Minion | 13 (RangedDPS) | 170 |
| 52434 | Sarabella | `Sarabella - VETERAN - DPS Esper - NWADV` | 50 | Group Minion | 5 (OffensiveHealer) | 170 |
| 52435 | Ignacio | `Ignacio - VETERAN - Pyromaniac - NWADV` | 50 | Group Minion | 21 (Tank) | 170 |
| 52436 | Panzera | `Panzera - VETERAN - Dominion Tank Warrior - NWADV` | 50 | Group Minion | 21 (Tank) | 170 |
| 52437 | Krule | `Krule - VETERAN - Berserker Stalker - NWADV` | 50 | Group Minion | 11 (MeleeDPS) | 170 |
| 52438 | Umbra | `Umbra - VETERAN - Ganker Stalker - NWADV` | 50 | Group Minion | 11 (MeleeDPS) | 170 |
| 52447 | Rhok | `Rhok - VETERAN - Mammodin - DPS Esper Pet - NWADV` | 50 | Group Minion | 20 (Tank) | 170 |
| 52448 | Rex | `Rex - VETERAN - Dagun - DPS Esper Pet - NWADV` | 50 | Group Minion | 10 (MeleeDPS) | 170 |
| 52451 | Maimbot R4 | `Dominion - Maim Bot R4 - VETERAN - NWADV` | 50 | Group Minion | 10 (MeleeDPS) | 170 |
| 52511 | Rootbrute Deathcap | `Rootbrute Deatcap - VETERAN - NWADV` | 50 | Group Fodder | 20 (Tank) | 892 |
| 52513 | Yeti Snowstalker | `Yeti Snowstalker - VETERAN - NWADV` | 50 | Group Minion | 20 (Tank) | 892 |
| 52600 | Empirius | `Empirius - VETERAN - INVIS UNIT - NWADV` | 50 | Group Minion | 5 (OffensiveHealer) | 170 |
| 52601 | Syke | `Syke - VETERAN - INVIS UNIT - NWADV` | 50 | Group Minion | 5 (OffensiveHealer) | 171 |
| 52607 | Umbra's Decoy | `Umbra - VETERAN - DECOY  - Ganker Stalker - NWADV` | 50 | Group Minion | 11 (MeleeDPS) | 170 |
| 52608 | Shadovin's Decoy | `Shadovin - VETERAN - DECOY  - Ganker Stalker - NWADV` | 50 | Group Minion | 11 (MeleeDPS) | 171 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 25428 |  | `Caster Control Point - NWADV - PROTOTYPE` | 1 | Minion | 29 (Townie) | 884 |
| 25429 | Energy Node | `Energy Node - NWADV - Neutral Control Point` | 1 |  | 29 (Townie) | 884 |
| 25430 |  | `Hunter Control Point - NWADV - PROTOTYPE` | 1 | Minion | 29 (Townie) | 884 |
| 25431 |  | `Population Control Point - NWADV - PROTOTYPE` | 1 | Minion | 29 (Townie) | 884 |
| 25437 |  | `Population Center - NWADV - PROTOTYPE` | 1 | Minion | 29 (Townie) | 219 |
| 25438 |  | `Moodie Minion - NWADV - PROTOTYPE` | 20 | Minion | 27 (Townie) | 891 |
| 25840 | Kah | `Kah - Dominion Bot - NWADV` | 25-50 | Minion | 1 (Bruiser) | 170 |
| 25841 | Boom | `Boom - Dominion Bot - NWADV` | 25-50 | Minion | 1 (Bruiser) | 170 |
| 25917 | Penalty Box | `Penalty Box - NWAdv` | 1 |  | 29 (Townie) | 219 |
| 25930 | Coldburrow Minion | `Skeech Minion - NWADV - Basic` | 25-50 | Fodder | 10 (MeleeDPS) | 890 |
| 25942 |  | `Minion Hut - NWADV - PROTOTYPE` | 1 | Minion | 29 (Townie) | 219 |
| 25960 | Yeti Snowstalker | `Yeti Snowstalker - NWADV` | 25-50 | Minion | 20 (Tank) | 892 |
| 25961 | Rootbrute Deathcap | `Rootbrute Deatcap - NWADV` | 25-50 | Fodder | 20 (Tank) | 892 |
| 25962 | Rootbrute Spore | `Rootbrute Spore - NWADV` | 15 | Minion | 20 (Tank) | 892 |
| 25963 | Rootbrute Sporeling | `Rootbrute Sporeling - NWADV` | 25-50 | Fodder | 27 (Townie) | 892 |
| 25974 | Coldburrow Howler | `Coldwind Howler - Minion Pet - NWADV` | 25-50 | Minion | 27 (Townie) | 164 |
| 25975 | Coldburrow Crawler | `Coldwind Crawler - Minion Pet - NWADV` | 25-50 | Minion | 27 (Townie) | 164 |
| 26046 | Samu-Samu Minion | `Moodie Minion - NWADV - Basic` | 25-50 | Fodder | 10 (MeleeDPS) | 891 |
| 26107 | Coldburrow Warrior | `Skeech Minion - NWADV - Melee LV2` | 25-50 | Minion | 27 (Townie) | 890 |
| 26108 | Coldburrow Shaman | `Skeech Minion - NWADV - Caster LV2` | 25-50 | Minion | 27 (Townie) | 890 |
| 26109 | Coldburrow Hunter | `Skeech Minion - NWADV - Hunter LV2` | 25-50 | Minion | 27 (Townie) | 890 |
| 26110 | Coldburrow Tribeguard | `Skeech Minion - NWADV - Tribeguard - Flavor (Upgrade Selector)` | 25-50 | Minion | 27 (Townie) | 219 |
| 26111 | Coldburrow Berserker | `Skeech Minion - NWADV - Berserker - Flavor (Upgrade Selector)` | 25-50 | Minion | 27 (Townie) | 219 |
| 26113 | Coldburrow Frost Shaman | `Skeech Minion - NWADV - Frost Shaman - Flavor (Upgrade Selector)` | 25-50 | Minion | 27 (Townie) | 219 |
| 26114 | Coldburrow Blood Shaman | `Skeech Minion - NWADV - Blood Shaman - Flavor (Upgrade Selector)` | 25-50 | Minion | 27 (Townie) | 219 |
| 26115 | Coldburrow Packmaster | `Skeech Minion - NWADV - Packmaster - Flavor (Upgrade Selector)` | 25-50 | Minion | 27 (Townie) | 219 |
| 26116 |  | `Moodie Minion - NWADV - Caster LV2` | 20 | Minion | 27 (Townie) | 891 |
| 26117 |  | `Moodie Minion - NWADV - Hunter LV2` | 20 | Minion | 27 (Townie) | 891 |
| 26118 |  | `Moodie Minion - NWADV - Frost Shaman` | 20 | Minion | 27 (Townie) | 891 |
| 26120 |  | `Moodie Minion - NWADV - Blood Shaman` | 20 | Minion | 27 (Townie) | 891 |
| 26121 |  | `Moodie Minion - NWADV -  Packmaster/Herder` | 20 | Minion | 27 (Townie) | 891 |
| 26157 |  | `Moodie Minion - NWADV - Melee LV2` | 20 | Minion | 27 (Townie) | 891 |
| 26291 | Skeech Totem | `Skeech Totem - NWAdv - Player Control Point` | 25-50 |  | 29 (Townie) | 219 |
| 26292 | Moodie Totem | `Moodie Totem - NWAdv - NPC Control Point` | 25-50 |  | 29 (Townie) | 219 |
| 26317 | Shrine of Battle | `Shrine of Battle - NWAdv` | 1 |  | 29 (Townie) | 219 |
| 26318 | Ancient Shrine | `Ancient Shrine - Boss Shrine - NWAdv` | 25-50 |  | 29 (Townie) | 219 |
| 26319 | Shrine of Magic | `Shrine of Magic - NWAdv` | 1 |  | 29 (Townie) | 219 |
| 26322 | Skeech Soul-Trap | `Xenobite Shrine - NWADV` | 1 |  | 29 (Townie) | 219 |
| 26323 | Skeech Soul-Trap | `Frost Giant Shrine - NWADV` | 1 |  | 29 (Townie) | 219 |
| 26324 | Skeech Soul-Trap | `Crystal Guardian Shrine - NWADV` | 1 |  | 29 (Townie) | 219 |
| 26353 | Crystal Guardian Soul | `Crystal Guardian Soul  - Flavor - NWADV` | 25 | Minion | 20 (Tank) | 219 |
| 26354 | Frost Giant Soul | `Frost Giant Soul - Flavor - NWADV` | 25 | Minion | 20 (Tank) | 219 |
| 26355 | Xenobite Queen Soul | `Xenobite Queen Soul - Flavor - NWADV` | 25 | Minion | 20 (Tank) | 219 |
| 26361 | Xenobite | `Xenobite - NWADV - Fury - Summoned` | 24-25 | Minion | 10 (MeleeDPS) | 892 |
| 26378 | Incendiary Fire | `Invisible Fire Unit - Northern Wilds Adventure` | 25 | Minion | 29 (Townie) | 219 |
| 26482 | Portable Teleporter Pad | `Portable Teleporter Pad - Player - NWADV` | 1 |  | 29 (Townie) | 0 |
| 26485 | Portable Teleporter Pad | `Portable Teleporter Pad - AI - NWADV` | 1 |  | 29 (Townie) | 0 |
| 26704 | Warrior Hut | `Warrior Hut - NWADV` | 1 |  | 29 (Townie) | 219 |
| 26705 | Hunter Hut | `Hunter Hut - NWADV` | 1 |  | 29 (Townie) | 219 |
| 26706 | Shaman Hut | `Shaman Hut - NWADV` | 1 |  | 29 (Townie) | 219 |
| 26719 | Rally Point | `Rally Point - Northern Wilds Adventure` | 25-50 |  | 29 (Townie) | 218 |
| 26739 | Coldburrow Herder | `Skeech Minion - NWADV - Herder - Flavor (Upgrade Selector)` | 25-50 | Minion | 27 (Townie) | 219 |
| 26804 | Probulator | `Probulator - Scientist Pet - Northern Wilds Adventure` | 1 | Minion | 1 (Bruiser) | 170 |
| 26850 | Stealth Proximity Mine | `Proximity Mine - Northern Wilds Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 26867 | Professor Darven | `Professor Darven - NWADV - Intro` | 25-50 | Challenger | 25 (Townie) | 219 |
| 26878 | Giant Rootbrute Soul | `Giant Rootbrute Soul - NWADV - Intro` | 25-50 | Minion | 20 (Tank) | 219 |
| 26885 | Control Point Energy Node | `Control Point Energy Node (Hole) - NWADV - Flavor` | 1 |  | 29 (Townie) | 219 |
| 26889 | Moodie Totem | `Captured Control Point - NWADV - Intro` | 1 |  | 29 (Townie) | 219 |
| 26916 | Energy Node | `Control Point - NWADV - Intro` | 1 |  | 29 (Townie) | 884 |
| 26987 | Skeech Minion | `Skeech Minion - NWADV - Flavor` | 1 | Fodder | 25 (Townie) | 890 |
| 26989 | Giant Rootbrute | `Giant Rootbrute- NWADV - Intro` | 25-50 | Minion | 20 (Tank) | 219 |
| 27035 | Defense Turret | `Defense Turret - NWADV` | 4-5 | Minion | 14 (RangedDPS) | 219 |
| 27042 | Jabbit | `Jabbit - NWADV - Flavor` | 1 | Minion | 29 (Townie) | 219 |
| 27050 | Coldburrow Howler | `Coldwind Howler - Minion Pet - NWADV - Flavor` | 50 | Minion | 27 (Townie) | 219 |
| 27051 | Coldburrow Crawler | `Coldwind Crawler - Minion Pet - NWADV - Flavor` | 50 | Minion | 27 (Townie) | 219 |
| 27056 | Director Gigasta | `Director Gigasta - NWADV - Intro` | 25-50 | Challenger | 25 (Townie) | 219 |
| 27077 | Skeech Sack | `Skeech Sack - NWADV - Flavor` | 1 |  | 29 (Townie) | 219 |
| 44036 | Incendiary Fire | `Invisible Fire Unit 2 - Northern Wilds Adventure` | 25 | Minion | 29 (Townie) | 1019 |
| 44245 | Figment | `Figment - DPEsper Pet - NWADV` | 1-60 | Minion | 10 (MeleeDPS) | 218 |
| 46480 | Samubot 3000 | `Samu-Bot 3000 - NWADV - Engineer Champion Passive` | 25-50 | Fodder | 13 (RangedDPS) | 891 |
| 46709 | Wilds Shadowling | `Wilds Shadowling - Summon - Normal - NWADV` | 25-50 | Minion | 27 (Townie) | 978 |
| 47300 | Skeech Minion | `Skeech Minion - Intro Flavor - Treadmill - NWADV` | 1 |  | 25 (Townie) | 890 |
| 47301 | Skeech Minion | `Skeech Minion - Intro Flavor - Zapped - NWADV` | 1 |  | 25 (Townie) | 890 |
| 47420 | NWADV Holoprojector Invisible Creature | `NWADV Holoprojector Invisible Creature - Simple - Whitevale - 3 - RR` | 1 | Fodder | 29 (Townie) | 219 |
| 52449 | Kah | `Kah - VETERAN - Dominion Bot - NWADV` | 50 | Minion | 1 (Bruiser) | 170 |
| 52450 | Boom | `Boom - VETERAN - Dominion Bot - NWADV` | 50 | Minion | 1 (Bruiser) | 170 |
| 52464 | Energy Node | `Energy Node - Veteran - NWADV - Neutral Control Point` | 1 |  | 29 (Townie) | 884 |
| 52468 | Coldburrow Minion | `Skeech Minion - VETERAN - NWADV - Basic` | 50 | Fodder | 10 (MeleeDPS) | 890 |
| 52470 | Samu-Samu Minion | `Moodie Minion - VETERAN - NWADV - Basic` | 50 | Fodder | 10 (MeleeDPS) | 891 |
| 52495 | Samu-Samubot 3000 | `Samu-Bot 3000 - VETERAN - NWADV - Engineer Champion Passive` | 50 | Fodder | 13 (RangedDPS) | 891 |
| 52622 | Smoke Screen | `Smoke Screen - NWAdv - Pyromaniac` | 50 | Fodder | 29 (Townie) | 218 |
| 52640 | Automated Healing Station | `Automated Healing Station - Medic - NWADV` | 50 | Fodder | 8 (DefensiveHealer) | 1019 |
| 52950 | Penalty Box | `Penalty Box (Wide) - NWAdv` | 1 |  | 29 (Townie) | 219 |
| 70189 | Director Gigasta | `Director Gigasta - Northern Wilds Adventure - Cinematic Spawn - WG` | 50 |  | 29 (Townie) | 219 |
| 70190 | Colonel Rakaar | `Colonel Rakaar - Northern Wilds Adventure - Cinematic Spawn - WG` | 50 |  | 29 (Townie) | 219 |
| 70191 | Professor Darven | `Professor Darven - Northern Wilds Adventure - Cinematic Spawns - WG` | 50 |  | 29 (Townie) | 219 |
| 70192 | Commander Breza | `Commander Breza - Northern Wilds Adventure - Cinematic Spawn - WG` | 50 |  | 29 (Townie) | 219 |
| 70220 | Holo-Skeech | `Holo-Skeech - Northern Wilds Adventure - Cinematic Spawn - WG` | 50 |  | 29 (Townie) | 219 |

## Rewards and medals

- Bronze: 5 more player kills than the enemy and more totems; silver adds 1
  optional, gold 2 ([AW]); veteran after a 2014 patch: (team deaths + 5) champion
  kills and 13/13 totems plus 1 or 2 optionals ([OC]).
- "+1 epic drop for Gold Rank" (reference, https://forum.lowyat.net/topic/3279102).
  Achievement category 88 (derived).
- On the server a veteran group gets two or three of the adventure's own items the first time it holds 3, 7 and 11 control
  points, as a recording shows (https://www.youtube.com/watch?v=EzGrs6XBaJQ), and one to three for the medal; bosses give no gear
  (`docs/design/designed-values.md`, "Loot").

## What the client's own HUD and spells add (derived, 2026-10-13)

- **The HUD** (`UI/AdventureNorthernWilds`, the addon extracted from the client; LuaEvent.tbl ids 64-72 and 87): `NWADV_ShowUI` / `HideUI`, `UpdateLevel` (an army
  level 0 to 9; the bar shows "Max Lvl" at 10) and `UpdateProgress` (0 to 100), `SkeechBases` and `MoodieBases` (the totem counts, "Totem" is the label),
  `MeleeShrine`, `MagicShrine`, `HunterShrine` (two ints each: the player side's upgrade 0 to 2, the enemy side's), `KillDeathRatio` (kills, deaths).
- **Dark Energy** (Spell4 31711, the Chieftain's, and 70999, the Queen's) has seven damage effects gated by prerequisites 29760-29766 whose coefficients are 1,
  0.95, 0.8, 0.65, 0.5, 0.35 for the army levels 0, 1-2, 3-4, 5-6, 7-8, 9-10 (the leaves are prerequisites 29728-29747, one pair per level) and a player-only
  multiplier (UnitPropertyModifier 163, 0.25): "each totem you get decreases the damage the Shaman does" ([AW]) is the level.
- **Control points are Energy Nodes** (Creature2 25429 / 52464, TargetGroup 2727) activated with Building Skeech Totem (31568: 3 s cast, 3 s channel; veteran 54657:
  9 s cast); a Moodie Totem (26292) is activated with the same spell; a Skeech Totem (26291) has none. Capture Control Point (43691) and the guards' check-in
  spells (43714, 43716) are server signals (RavelSignal, Spell4 effect 81, whose handlers the retail server held).
- **Promotions** cost points: Promote to a tier-2 unit (31725-31727) a RavelSignal of -5, to a tier-3 unit (31728-31733) -10; the shrine bars' buttons (31785-31790) send 1 or 2 and cost nothing. The huts
  (Creature2 26704-26706) and the shrine action bars (Spell4 31782-31784, ActionBarSet 246-248) are how a player chose.
- **Request Assistance** (player: Spell4 31967, 6 s cast, cooldown 45 s, sets a Portable Teleporter Pad, 26482, down; AI: 32069, 5 s) and Assist Ally (31962,
  1.5 s cast) are the "T" of [TTH]; "(Optional) Assist Your Ally!" (event 165) is its 25 s objective.
- **The champions** are ten classes in two skins (Creature2 25703-25714, Dominion-named; 25719-25735, Exile-named); faction 170 is hostile to Exile
  players and 171 to Dominion players (Faction2Relationship), Moodies (891) are friendly to both NPC factions and hostile to the Skeech (890).

## Implementation status (2026-10-13)

Built to **Level 2** (`docs/research/2026-10-13-war-of-the-wilds.md`; client test #319, leftovers #313-#318; data and generator: `war-of-the-wilds.json`,
`tools/research/wotw.py`; the choices: `docs/design/designed-values.md`, "War of the Wilds").

| Part | Level | What stops it there |
|---|---|---|
| Entry (`!instance enter 1393`, Sim Core 52541 in Whitevale), the way in at WorldLocation2 38048, no lockout, the exits | 1 | the start is the middle of a line of five places in the cavern (guess) |
| The intro "The Short Straw" (events 170 / 171): ten objectives in the order of their texts, the professor, the rootbrutes, the first totem, out of the cave, the retake, the warrior, the commander, the 41 s briefing | 2 | the places are the objectives' anchors (derived); the lines are ours, a second professor appears outside |
| The war: 13 control points with guards, capture, recapture, the Skeech and Moodie armies and their fight, the army level, the HUD (the client's own LuaEvents) | 2 | the order of the 13 control points, the army numbers and the level's rules are guesses (#313, #314) |
| Promotions at the three huts, the shrine lines (Battle, Magic, Hunt), their upgrades 1 and 2 | 2 | an upgrade is picked on the shrine's own bar; the huts' Promote spells are not on a bar, the hut promotes by itself (#314, #317) |
| The five champions (ten classes, two skins): kits, healing, roaming, Request Assistance, respawn | 2 | the heals and the roaming are scripted guesses; several class spells are not built (#315) |
| The three shrine bosses, the Chieftain (Dark Energy by level), the Giant Totems and the Queen | 2 | boss mechanics beyond the ability lists (#316) |
| The strategy objectives (events 175 / 176), Request Assistance (165), the medals (5228-5230) | 2 | the order and timing are a union of two sources; the carriers are a guess (#314) |
| Loot (group boss tier on the bosses; veteran gear for 3, 7 and 11 control points and the medal) | 1 | no adventure reward table exists in the client (#217, #317) |
| Veteran | 2 | health from the archived veteran pages; the Exile-named champions use the Dominion-named pages for what was not archived |

Not built (labelled in the data, filed): the rookie challenge (5185), achievements (category 88), the "+1 epic drop for Gold" reward, the hub, the ending
vignette, the soul-trap shrines (#317); the Grapple pull, Delusional, decoys and the champions' milestone auras (#315); the hexagon rocks, Devastation's snaring
telegraph and Strain Overgrowth's follow (#316).

## Open questions

1. Totem order and lane geometry: twelve of the 13 control points stand at the retail totems' places (archived Jabbithole pages), the first at the intro's retake point; which of them
   retail counted first, which started with the Moodies and the lanes between them are ours (#313).
2. Champion AI (ability rotations of class kits): the archived ability lists give the spells, the cadences and the roaming are ours (#315).
3. The Moodie Shaman's scaling per totem: settled by Spell4 31711's prerequisites (the army level, not the count of totems); what raises the level is ours (#314).
4. The two sources for the medals and the strategy objectives' timing disagree ([AW] against [OC]); both are written down in the data and the designed values.

## Appendix: other derived abilities


#### Totems and troop promotions

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Building Moodie Totem | 31432 |   | cast 1s | heal | `Building Moodie Totem - NWAdv (Control Points)` | derived |
| Building Skeech Totem | 31568 |   | cast 3s, chan 3s |  | `Building Skeech Totem - NWAdv (Control Points)` | derived |
| Throw Dart | 31609 |   |  | dmg phys 1 | `Throw Dart - NWADV - Skeech - Basic Ranged Attack [AA]` | derived |
| Skeech Spear Attack  - R2L | 31611 |   |  | dmg phys 1 | `Skeech Spear Attack  - R2L - NWADV - Skeech - Basic Magic Attack [AA]` | derived |
| Skeech Spear Attack  - U2D | 31612 |   |  | dmg phys 1 | `Skeech Spear Attack  - U2D - NWADV - Skeech - Basic Magic Attack [AA]` | derived |
| Poison Tipped Spear | 31613 | TD4250 (square 2w x 15l) | cast 1.5s, cd 6s | dmg magic DoT 0.4, dmg phys 0.3, npc delay 500ms | `Poison Tipped Spear Skeech - NWADV - Hunter Telegraph [O]` | derived |
| Summon Dagun Pet | 31614 |   |  |  | `Summon Dagun Pet - Skeech - NWADV` | derived |
| Summon Skug Pet | 31615 |   |  |  | `Summon Skug Pet - Skeech - NWADV` | derived |
| Blood Channel | 31624 |   | chan 4s | heal | `Blood Channel - Skeech - NWADV` | derived |
| Cone of Cold | 31636 | TD4261 (cone 15l 30deg) | cast 1.5s, cd 20s | dmg magic 3, npc delay 1500ms | `Cone of Cold - Skeech - NWADV [M]` | derived |
| Frenzy | 31637 | TD4280 (cone 6l 180deg) | chan 4s | dmg phys 1.5, prop138=1.04, npc delay 1000ms | `Frenzy  - Skeech - NWADV [M]` | derived |
| Strike Dumb | 31638 | TD9369 (cone 8l 60deg) | cast 1.5s | dmg phys 1.5, Stun 0.5s, Silence 3s, npc delay 1000ms | `Strike Dumb - Skeech - NWADV [M]` | derived |
| Skeech Warrior | 31670 |   | cast 1s | scale, heal, prop7=8140N, prop42=1340N, AssaultRating=-955N, SupportRating=-955N, prop7=17850V, prop42=2000V, AssaultRating=-670V, SupportRating=-670V | `Skeech Warrior - NWADV - Disguise 1` | derived |
| Skeech Shaman | 31672 |   | cast 1s | scale, heal, prop7=-2293N, prop42=-368N, AssaultRating=910N, SupportRating=910N, prop7=-5113V, prop42=-781V, AssaultRating=2330V, SupportRating=2330V | `Skeech Shaman - NWADV - Disguise 1` | derived |
| Skeech Hunter | 31673 |   | cast 1s | scale, heal, prop7=2430N, prop42=400N, AssaultRating=300N, SupportRating=300N, prop7=7600V, prop42=864V, AssaultRating=793V, SupportRating=793V | `Skeech Hunter - NWADV - Disguise 1` | derived |
| Skeech Tribeguard | 31674 |   | cast 1s | scale, prop7=1500, AssaultRating=50, heal | `Skeech Tribeguard - NWADV - Disguise 2` | derived |
| Skeech Berserker | 31675 |   | cast 1s | scale, prop7=1000, AssaultRating=50, heal | `Skeech Berserker- NWADV - Disguise 2` | derived |
| Skeech Frost Shaman | 31676 |   | cast 1s | scale, prop7=500, AssaultRating=100, heal | `Skeech Frost Shaman - NWADV - Disguise 2` | derived |
| Skeech Blood Shaman | 31677 |   | cast 1s | scale, prop7=500, SupportRating=100, AssaultRating=50, heal | `Skeech Blood Shaman - NWADV - Disguise 2` | derived |
| Skeech Packmaster | 31678 |   | cast 1s | scale, prop7=750, AssaultRating=75, heal | `Skeech Packmaster - NWADV - Disguise 2` | derived |
| Skeech Skug Herder | 31679 |   | cast 1s | scale, prop7=750, AssaultRating=75, heal | `Skeech Skug Herder - NWADV - Disguise 2` | derived |
| Battle Shout | 31703 |   | cast 1s, cd 30s | prop26=1.15, prop27=1.15, prop28=1.15, npc delay 1500ms | `Battle Shout - NWADV - Skeech Tribeguard` | derived |
| Promote to Warrior | 31725 |   | cast 1s |  | `Promote to Warrior - NWADV` | derived |
| Promote to Shaman | 31726 |   | cast 1s |  | `Promote to Shaman - NWADV` | derived |
| Promote to Hunter | 31727 |   | cast 1s |  | `Promote to Hunter - NWADV` | derived |
| Promote to Tribeguard | 31728 |   | cast 1s |  | `Promote to Tribeguard - NWADV` | derived |
| Promote to Berserker | 31729 |   | cast 1s |  | `Promote to Berserker - NWADV` | derived |
| Promote to Frost Shaman | 31730 |   | cast 1s |  | `Promote to Frost Shaman - NWADV` | derived |
| Promote to Blood Shaman | 31731 |   | cast 1s |  | `Promote to Blood Shaman - NWADV` | derived |
| Promote to Packmaster | 31732 |   | cast 1s |  | `Promote to Packmaster - NWADV` | derived |
| Promote to Skug Herder | 31733 |   | cast 1s |  | `Promote to Skug Herder - NWADV` | derived |
| Moodie Control Point Disguise | 31775 |   |  |  | `Moodie Control Point Disguise - NWAdv (Control Points)` | derived |
| Promote to Tribeguard | 31785 |   | cast 1s |  | `Promote to Tribeguard - NWADV` | derived |
| Promote to Berserker | 31786 |   | cast 1s |  | `Promote to Berserker - NWADV` | derived |
| Promote to Frost Shaman | 31787 |   | cast 1s |  | `Promote to Frost Shaman - NWADV` | derived |
| Promote to Blood Shaman | 31788 |   | cast 1s |  | `Promote to Blood Shaman - NWADV` | derived |
| Promote to Packmaster | 31789 |   | cast 1s |  | `Promote to Packmaster - NWADV` | derived |
| Promote to Skug Herder | 31790 |   | cast 1s |  | `Promote to Skug Herder - NWADV` | derived |
| Building Skeech Totem | 32230 |   | cast 3s, chan 3s |  | `Building Skeech Totem - NWAdv (Control Points) - Intro` | derived |
| Capture Control Point | 33822 |   | chan 3s | scale | `Capture Control Point - NWADV - Intro Cave` | derived |
| Capture Control Point | 43691 |   | cast 3s, chan 3s |  | `Capture Control Point - Northern Wilds Adventure` | derived |
| Moodie Guard Check-In | 43714 |   |  |  | `Moodie Guard Check-In - NWAdv (Control Points)` | derived |
| Skeech Guard Check-In | 43716 |   |  |  | `Skeech Guard Check-In - NWAdv (Control Points)` | derived |
| Frenzy | 43908 | TD1918 (cone 6.8l 60deg) | cast 3s | dmg phys 0.5/0.62/0.75/0.88/1/1.25/1.5 | `Skeech - Frenzy - Melee Progressive -  Berserker NWADV [S]` | derived |
| Coldburrow Guardian | 54646 |   |  | scale, heal, AssaultRating=1.3, SupportRating=1.3, prop42=2, prop7=2.25, proc, InterruptArmor=3V, prop45=5000V, prop46=3V | `Coldburrow Guardian - NWAdv (Control Point)` | derived |
| Samu-Samu Guardian | 54647 |   |  | scale, heal, AssaultRating=1.3, SupportRating=1.3, prop42=2, prop7=2.25, proc, InterruptArmor=3V, prop45=5000V, prop46=3V | `Moodie Guardian - NWAdv (Control Point)` | derived |
| Building Skeech Totem | 54657 |   | cast 9s, chan 3s |  | `Building Skeech Totem - NWAdv (Control Points) - Veteran` | derived |
| Skeech Control Point Disguise | 54820 |   |  |  | `Skeech Control Point Disguise - NWAdv (Control Points)` | derived |
| Building Skeech Totem | 55248 |   | cast 9s, chan 3s |  | `Building Skeech Totem - NWAdv (Control Points) - Intro - Veteran` | derived |
| Giant Moodie Totem Explosion | 62931 |   |  |  | `Giant Moodie Totem Explosion - NWADV` | derived |

#### Other adventure spells

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Northern Wilds Adventure Testing Buff | 31521 |   |  | prop7=6000, prop0=700, prop1=600, prop2=700, prop3=600, prop3=700 | `Northern Wilds Adventure Testing Buff` | derived |
| Melt Down | 31531 | TD8077 (circle r7) | cast 3s, cd 10s | dmg tech 4, InterruptArmor=-1 | `Melt Down - Maim Bot R4 - NWADV [S]` | derived |
| Bite | 31618 |   |  | dmg phys 0.5, Snare 3s | `Skug Unarmed - Auto-Attack #1 - NWADV [AA]` | derived |
| Bite | 31619 |   |  | dmg phys 0.5, Snare 3s | `Skug Unarmed - Auto-Attack #2 - NWADV [AA]` | derived |
| Cone of Cold | 31620 | TD3796 (cone 15l 30deg) | cast 1.5s, cd 20s | dmg magic 3, npc delay 1500ms | `Cone of Cold - Moodie - NWADV [M]` | derived |
| Scratch | 31621 |   | cd 0.5s | dmg phys 1 | `Scratch 1 - NWADV [AA]` | derived |
| Scratch | 31622 |   | cd 0.5s | dmg phys 1 | `Scratch 2 - NWADV [AA]` | derived |
| Frenzy | 31623 | TD3803 (cone 6l 180deg) | chan 4s | dmg phys 1.5, prop138=1.04, npc delay 1000ms | `Frenzy  - Moodie - NWADV [M]` | derived |
| Strike Dumb | 31625 | TD4281 (cone 8l 60deg) | cast 1.5s | dmg phys 1.5, Stun 0.5s, Silence 3s, npc delay 1000ms | `Strike Dumb - Moodie - NWADV [M]` | derived |
| Northern Wilds Adventure - Sky | 31629 |   |  |  | `Northern Wilds Adventure - Sky` | derived |
| Throw Dart | 31639 |   |  | dmg phys 1 | `Throw Dart - NWADV - Moodie - Basic Ranged Attack [AA]` | derived |
| Samu-Samu Spear | 31641 |   |  | dmg phys 1 | `Moodie Spear Attack  - R2L - NWADV - Moodie - Basic Magic Attack [AA]` | derived |
| Samu-Samu Spear | 31642 |   |  | dmg phys 1 | `Moodie Spear Attack  - U2D - NWADV - Moodie - Basic Magic Attack [AA]` | derived |
| Poison Tipped Spear | 31643 | TD4249 (square 2w x 15l) | cast 1.5s, cd 6s | dmg magic DoT 0.4, dmg phys 0.3, npc delay 500ms | `Poison Tipped Spear Moodie - NWADV - Hunter Telegraph [O]` | derived |
| Summon Dagun Pet | 31644 |   | cast 1s, cd 5s |  | `Summon Dagun Pet - Moodie - NWADV` | derived |
| Summon Skug Pet | 31645 |   |  |  | `Summon Skug Pet - Moodie - NWADV` | derived |
| Scratch | 31646 |   |  | dmg phys 1 | `Scratch 1 - Moodie - NWADV [AA]` | derived |
| Scratch | 31647 |   |  | dmg phys 1 | `Scratch 2 - Moodie -  NWADV [AA]` | derived |
| Blood Channel | 31648 |   | chan 4s | heal | `Blood Channel - Moodie -  NWADV` | derived |
| Moodie Shaman | 31683 |   | cast 1s | scale, prop7=-2293N, heal, prop42=-368N, AssaultRating=910N, SupportRating=910N, prop7=-5113V, prop42=-781V, AssaultRating=2330V, SupportRating=2330V | `Moodie Shaman - NWADV - Disguise 1` | derived |
| Moodie Hunter | 31684 |   | cast 1s | scale, prop7=2430N, heal, prop42=400N, AssaultRating=300N, SupportRating=300N, prop7=7600V, prop42=864V, AssaultRating=793V, SupportRating=793V | `Moodie Hunter - NWADV - Disguise 1` | derived |
| Moodie Tribeguard | 31685 |   | cast 1s | scale, prop7=1500, AssaultRating=50, heal | `Moodie Tribeguard - NWADV - Disguise 2` | derived |
| Moodie Berserker | 31686 |   | cast 1s | scale, prop7=1000, AssaultRating=50, heal | `Moodie Berserker - NWADV - Disguise 2` | derived |
| Moodie Frost Shaman | 31687 |   | cast 1s | scale, prop7=500, AssaultRating=100, heal | `Moodie Frost Shaman - NWADV - Disguise 2` | derived |
| Moodie Blood Shaman | 31688 |   | cast 1s | scale, prop7=500, SupportRating=100, AssaultRating=50, heal | `Moodie Blood Shaman - NWADV - Disguise 2` | derived |
| Moodie Packmaster | 31689 |   | cast 1s | scale, prop7=750, AssaultRating=75, heal | `Moodie Packmaster - NWADV - Disguise 2` | derived |
| Moodie Skug Herder | 31690 |   | cast 1s | scale, prop7=750, AssaultRating=75, heal | `Moodie Skug Herder - NWADV - Disguise 2` | derived |
| Battle Shout | 31704 |   | cast 1s, cd 30s | prop26=1.15, prop27=1.15, prop28=1.15, npc delay 1500ms | `Battle Shout - NWADV - Moodie Tribeguard` | derived |
| Ice Pound | 31734 |   | cast 3s, chan 3s | dmg magic 5, Knockdown 2s, npc delay 1000ms, ->s30792 | `Frost Giant - Special Telegraph Attack #2 - NWADV [S]` | derived |
| Snow Ball | 31735 |   | cast 2s | dmg magic 3.5, npc delay 1000ms | `Frost Giant - Basic Projectile - NWADV [S]` | derived |
| Ice Wave | 31736 |   | cast 2s | forced move | `Frost Giant - Special Telegraph Attack #1 - NWADV` | derived |
| NWADV - Magic Shrine Bar | 31782 |   |  |  | `NWADV - Magic Shrine Bar - Northern Wilds Adventure` | derived |
| NWADV - Battle Shrine Bar | 31783 |   |  |  | `NWADV - Battle Shrine Bar - Northern Wilds Adventure` | derived |
| NWADV - Hunt Shrine Bar | 31784 |   |  |  | `NWADV - Hunt Shrine Bar - Northern Wilds Adventure` | derived |
| Xenobreath | 31820 |   |  | dmg magic 1, npc delay 2500ms | `Xenobreath - NWADV - Xenobite Queen [W]` | derived |
| Xenophobia | 31822 |   | chan 9s | summon c26361 | `Xenophobia - Xenobite Queen - Summoned  NWADV` | derived |
| Summon Wilds Ally | 31870 |   | cast 3s, cd 30s |  | `Summon Wilds Ally - NWADV` | derived |
| Assist Ally | 31962 |   | cast 1.5s, cd 45s |  | `Assist Ally - Northern Wilds Adventure - Teamfight` | derived |
| Request Assistance | 31967 |   | cast 6s, cd 45s | summon c26482 | `Request Assistance - Player Version - NWADV` | derived |
| Initiate Teamfight | 32060 |   |  |  | `Initiate Teamfight - NWADV` | derived |
| Capture Hero Point | 32061 |   | cast 2s |  | `Capture Hero Point - NWADV` | derived |
| Request Assistance | 32069 |   | cast 5s, cd 45s | summon c26485, npc delay 1000ms | `Request Assistance - AI Version - NWADV - Teamfight` | derived |
| Scratch | 32208 |   | cd 0.5s | dmg phys 1 | `Scratch 1 - Charmed -  NWADV [AA]` | derived |
| Scratch | 32209 |   | cd 0.5s | dmg phys 1 | `Scratch 2 - Charmed - NWADV [AA]` | derived |
| Exile Disguise - Scanbot 1 | 32424 |   |  |  | `Exile Disguise - Scientist Bot 1 -  NWADV` | derived |
| Exile Disguise - Scanbot 2 | 32425 |   |  |  | `Exile Disguise - Scientist Bot 2 -  NWADV` | derived |
| Exile Disguise - Charmer Mammodin | 32426 |   |  |  | `Exile Disguise - Charmer Mammodin -  NWADV` | derived |
| Exile Disguise - Charmer Dagun | 32427 |   |  |  | `Exile Disguise - Charmer Dagun -  NWADV` | derived |
| Remove Battle Prowess | 43001 |   |  |  | `Remove Battle Prowess - NWADV` | derived |
| Battle Prowess | 43016 |   |  | ->s42984, ->s43007, ->s43008, ->s43009, ->s43010, ->s43013 | `PC - Battle Prowess - NWADV` | derived |
| Battle Prowess | 43558 |   |  | ->s43511, ->s43512, ->s43513, ->s43515, ->s43516, ->s43518, ->s43519, ->s43520, ->s43521, ->s43522 | `NPC - Battle Prowess - NWADV` | derived |
| Trail of Cinders | 43763 |   |  | ->s43764 | `Pyromaniac - Trail of Cinders - Sprint - NWAdv` | derived |
| Trail of Cinders | 43764 |   | chan 1s | dmg magic 0.08 | `Pyromaniac - Trail of Cinders (AOE) - Sprint - NWAdv [W]` | derived |
| Rally Point Boon | 45258 | TD11952 (circle r15) |  | prop178=1, prop41=1 | `Rally Point Boon - Base - Northern Wilds Adventure - Aura` | derived |
| Sprint | 45262 |   | cd 8s | MoveSpeed=1.5, ->s43763 | `Pyromaniac - Sprint - NWAdv` | derived |
| Teamfight Strategy Aura | 45271 | TD2406 (circle r35) |  |  | `Teamfight Strategy Aura - Base - NWADV - Team Fight Leader` | derived |
| Teamfight Strategy Aura | 45273 |   |  |  | `Teamfight Strategy Aura  - Effects - NWADV - Team Fight` | derived |
| NWADV - Penalty Box Debuff | 45279 |   |  | AbilityRestriction, teleport WL19288, prop8=4 | `NWADV - Penalty Box Debuff` | derived |
| Northern Wilds Adventure - Intro Sequence Music | 46221 |   |  |  | `Northern Wilds Adventure - Intro Sequence Music` | derived |
| Northern Wilds Adventure - Main Sequence Music | 46222 |   |  |  | `Northern Wilds Adventure - Main Sequence Music` | derived |
| Northern Wilds Adventure - End Sequence Music | 46223 |   |  |  | `Northern Wilds Adventure - End Sequence Music` | derived |
| Base Health Buff | 54661 |   |  | prop7=3.05, heal | `Base Health Buff - Northern Wilds Adventure` | derived |
| Frozen Rage | 54700 |   |  | AssaultRating=1.4, prop127=1.4 | `Frozen Rage - NWADV - Normal Mode` | derived |
| Crystalline Guile | 54701 |   |  | MoveSpeed=1.15, proc | `Crystalline Guile - NWADV - Normal Mode` | derived |
| Crystalline Grasp | 54702 |   |  | Snare 5s, prop42=0.93 | `Crystalline Grasp - NWADV - Normal Mode` | derived |
| Frost Lord's Stoicism | 54712 |   |  | heal, InterruptArmor=1 | `Frost Lord's Stoicism - NWADV - Normal Mode` | derived |
| Smite | 54726 |   |  | proc | `Extra Damage vs Bosses - Base - Northern Wilds Adventure` | derived |
| Smite | 54727 |   |  | dmg phys 4/9 | `Extra Damage vs Bosses - Proc - Northern Wilds Adventure [O]` | derived |
| Smoke Screen | 55055 | TD2458 (circle r8) |  | Blind | `Smoke Screen - NWAdv - Pyromaniac` | derived |
| Smoke Screen | 55056 |   |  | despawn | `Smoke Screen (Cleanup) - NWAdv - Pyromaniac` | derived |
| Wildlife Smite | 75780 |   |  | proc | `Wildelife Smite - Extra Damage vs Minions - Base - Northern Wilds Adventure` | derived |
| Wildlife Smite | 75783 |   |  | dmg phys 63/17/41 | `Wildlife Smite - Extra Damage vs Minions - Proc - Northern Wilds Adventure [O]` | derived |

## Appendix: anchors referenced by the client

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 19288 | (4838.4, -706.5, -5677.2) | 112 | 1 | 4360 | Spell45279.effTeleport.db0 |
| 19299 | (3928.7, -695.3, -5313.6) | -28 | 10 | 4355 | PublicEvent158: 'War of the Wilds'; objective 408: 'Lead your Skeech allies to victory against the Moodies'; objective 1659: 'Moodie Totem H |
| 20262 | (5071.5, -712.4, -5760.7) | 107 | 4 | 362 | QuestDirectionEntry1416: '' |
| 20275 | (5075.2, -712.8, -5702.7) | 0 | 7 | 597 | QuestDirectionEntry1417: '' |
| 20285 | (4781.5, -719.7, -5664.2) | 180 | 4 | 4354 | objective 511: 'Observe the Skeech outside the cave'; objective 512: 'Kill Moodies guarding the nearby control point'; objective 513: 'Follo |
| 20336 | (4689.7, -731.5, -5644.2) | 0 | 10 | 4354 | objective 514: 'Retake the captured Control Point'; objective 546: 'Kill Moodies guarding the nearby control point'; objective 549: 'Retake  |
| 20341 | (4692.1, -732.4, -5650.7) | -82 | 1 | 4354 | objective 515: 'Kill the Dominion Warrior'; objective 550: 'Kill the Exile Warrior' |
| 20344 | (4717.9, -735.9, -5668.4) | 131 | 1 | 4354 | objective 516: 'Meet with $(creature=26868) near the cave entrance'; objective 551: 'Meet with $(creature=27057) near the cave entrance'; ob |
| 37995 | (4349.4, -746.3, -5608.4) | 192 | 1 | 595 | objective 569: 'Capture one of the three Ancient Shrines'; objective 575: 'Capture one of the three Ancient Shrines' |
| 45903 | (4814.6, -710.3, -5669.0) | 0 | 1 | 4354 | WorldZone4359.worldLocation2IdExit'Coldburrow Cavern'; WorldZone4360.worldLocation2IdExit'Coldburrow Cavern' |
| 45904 | (4938.7, -709.1, -5675.8) | 0 | 1 | 4360 | WorldZone4361.worldLocation2IdExit'Coldburrow Cavern' |
| 45905 | (4955.9, -707.2, -5677.7) | 0 | 1 | 4361 | QuestDirectionEntry3363: '' |
| 45906 | (4841.3, -706.9, -5677.0) | 0 | 1 | 4360 | QuestDirectionEntry3364: '' |
| 48739 | (4814.6, -709.4, -5659.6) | 0 | 8 | 4354 | QuestDirectionEntry3692: '' |
| 48740 | (3941.9, -693.9, -5297.9) | 0 | 8 | 4355 | QuestDirectionEntry3693: '' |
| 48741 | (4994.0, -709.2, -5773.0) | 0 | 8 | 4361 | QuestDirectionEntry3694: '' |

