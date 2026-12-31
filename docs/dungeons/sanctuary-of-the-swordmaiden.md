# Sanctuary of the Swordmaiden

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/sanctuary-of-the-swordmaiden.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [W] | https://wildstaronline-archive.fandom.com/wiki/Sanctuary_of_the_Swordmaiden | Detailed player walkthrough; some errors (Ondu's intro copied from Skash's, some ability names marked "?") |
| [RL] | https://wildstar.fandom.com/wiki/Patch_09/29/2015 | Reloaded restructure: only 2 of the 3 wing bosses per run |
| [JH] | archived Jabbithole NPC pages, e.g. https://web.archive.org/web/20140619170338/http://www.jabbithole.com:80/npcs/deadringer-shallaos-85-veteran, `.../rayna-darkspeaker-85-veteran`, `.../ondu-lifeweaver-85-veteran`, `.../spiritmother-selene-the-corrupted-85-veteran`, `.../elder-moldwood-ravager-85-veteran` | Ability names and HP |
| [ACH] | https://wildstar.fandom.com/wiki/List_of_Sanctuary_of_the_Swordmaiden_achievements | Challenge achievements |

No Dulfy guide was found. Videos: SywoGG guide https://www.youtube.com/watch?v=8lJX5YzUk8c;
veteran silver https://www.youtube.com/watch?v=T7acBMuJRSk; Pulse Guild normal
guides: Shallaos https://www.youtube.com/watch?v=ZGG6ycDG99w, Rayna
https://www.youtube.com/watch?v=97oGnFMe3j0, Ondu
https://www.youtube.com/watch?v=O3GPKTsnyVc, Selene
https://www.youtube.com/watch?v=OXIrPfQ5ntA, the event
https://www.youtube.com/watch?v=3BLdY7FuvxM, Khalee
https://www.youtube.com/watch?v=iergTFOeYFI, Dareia
https://www.youtube.com/watch?v=HdOTAcZ-CfY, Life-Weaver Guardian
https://www.youtube.com/watch?v=SF4oT_wzO_I.

## Overview

**Client identity (derived):**

- World.tbl row 1271: asset `Map\TorineDungeon`, name "Sanctuary of the Swordmaiden", type 11, flags 320, primeLevelMax 15, veteranTierScalingType 1, rewardRotationContentId 14.
- Chunk bounds [1100, 850, 1200, 950] (32-unit cells, origin cell 1024), so the playable box is roughly x 2432..5632, z -5568..-2368 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 94 `.area` files under `Map/TorineDungeon/`; the ones with real geometry (>20 KB) are: 3446 (41 KB), 3447 (20 KB), 3448 (19 KB), 3449 (30 KB), 3544 (32 KB), 3545 (152 KB), 3546 (351 KB), 3547 (275 KB), 3548 (501 KB), 3549 (274 KB), 354a (129 KB), 3644 (35 KB), 3645 (201 KB), 3646 (896 KB), 3647 (897 KB), 3648 (1521 KB), 3649 (965 KB), 364a (213 KB), 364b (275 KB), 3744 (91 KB), 3745 (280 KB), 3746 (1222 KB), 3747 (2029 KB), 3748 (2932 KB), 3749 (1284 KB), 374a (1034 KB), 374b (572 KB), 3844 (130 KB), 3845 (1014 KB), 3846 (1922 KB), 3847 (2820 KB), 3848 (4337 KB), 3849 (2526 KB), 384a (1360 KB), 384b (614 KB), 3944 (172 KB), 3945 (1813 KB), 3946 (3321 KB), 3947 (4191 KB), 3948 (4209 KB), 3949 (4255 KB), 394a (1753 KB), 394b (446 KB), 3a44 (190 KB), 3a45 (1121 KB), 3a46 (2215 KB), 3a47 (2990 KB), 3a48 (4046 KB), 3a49 (2274 KB), 3a4a (1401 KB), 3a4b (391 KB), 3b44 (188 KB), 3b45 (509 KB), 3b46 (916 KB), 3b47 (2008 KB), 3b48 (2179 KB), 3b49 (1130 KB), 3b4a (1024 KB), 3b4b (344 KB), 3c44 (184 KB), 3c45 (202 KB), 3c46 (202 KB), 3c47 (636 KB), 3c48 (671 KB), 3c49 (279 KB), 3c4a (1277 KB), 3c4b (114 KB), 3d44 (113 KB), 3d45 (405 KB), 3d46 (455 KB), 3d47 (785 KB), 3d48 (658 KB), 3d49 (1083 KB), 3d4a (889 KB), 3e44 (32 KB), 3e45 (476 KB), 3e46 (981 KB), 3e47 (879 KB), 3e48 (885 KB), 3e49 (694 KB), 3e4a (94 KB), 0608 (109 KB), 0609 (106 KB), 0708 (235 KB), 0709 (203 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 1348 "Sanctuary of the Swordmaiden"; 1553 "Sanctuary's Approach" (parent 1348); 1554 "Lifeweaver Terrace" (parent 1348); 1555 "Moldwood Corruption" (parent 1348); 1556 "Temple of the Life-Speaker" (parent 1348); 2180 "Moldwood Corruption" (parent 1555); 2260 "Inner Sanctum" (parent 1348); 2895 "Sanctuary of the Swordmaiden" (parent 1348); 2896 "Sanctuary of the Swordmaiden" (parent 1348); 4802 "Sanctuary's Approach" (parent 1553); 4804 "Temple of the Life-Speaker" (parent 1556); 4805 "Life-Weaver Terrace" (parent 1554).
- MatchingGameMap 12: "Sanctuary of the Swordmaiden", game type 69 "Dungeons - Level 40+" (team 5, level 40-50), recommended item level 40, achievement category 169.
- MatchingGameMap 17: "Prime: Sanctuary of the Swordmaiden", game type 87 "PRIME 0 Scaled Dungeons - Level 50+" (team 5, level 50-50), recommended item level 70, achievement category 169.
- MatchingGameMap 125: "Prime: Sanctuary of the Swordmaiden", game type 81 "PRIME Dungeons - Level 50+" (team 5, level 50-50), recommended item level 80, achievement category 169.
- InstancePortal 51: "Leave the Sanctuary of the Swordmaiden", level 0-0, expected completion 0 min, portal type 2; portal creature(s) c52412.
- InstancePortal 52: "Enter the Sanctuary of the Swordmaiden", level 37-40, expected completion 45 min, portal type 0; portal creature(s) c52411.
- InstancePortal 53: "Leave the Sanctuary of the Swordmaiden", level 0-0, expected completion 0 min, portal type 3; portal creature(s) c41148.

- Level: normal creatures 40, portal 37-40, queue 40 (derived, Creature2 28600,
  InstancePortal 52, MatchingGameType 69). Reloaded made normal level 40
  (reference, [RL]). Veteran rows level 50, tier 5; Prime reuses them (derived);
  Prime from 2017-09-06 (reference, https://wildstar.fandom.com/wiki/Patch_09/06/2017).
- Open-world entrance: creature 52411 at (549.6, -520.9, -3800.9) in Wilderrun
  (world 22, area 2818), rotation -1.74 rad (derived: NF world DB capture,
  `nf-worlddb/repo/Olyssia/Wilderrun.sql` line 30814). North-west Wilderrun
  (reference, [W]).
- Instance start: not identified; guessed 60 units south of the Approach
  objective area (WL22131).
- Expected time 45 minutes (derived, InstancePortal 52); timer bonus 60 minutes
  (derived, objective 3204); silver within 75 minutes at launch (reference, [W]).

## Layout and progression

Hub and wings, non-linear: 5 bosses, 5 minibosses and 1 event at launch; after
Reloaded a run meets 4 bosses and 3 minibosses, because only 2 of the 3 wing
bosses appear (Skash or Rayna is left out with their wing) (reference, [W], [RL]).

Zones and anchors (derived, WorldZone and WorldLocation2):

| Area | Zone | Boss / anchors |
|---|---|---|
| Sanctuary's Approach (south) | 1553 / 4802 | Shallaos WL22123 (4259.5, -799.5, -3886.2); zealots WL22131 r160; Torian WL22129; Moldjaw WL32024 |
| Inner Sanctum (centre) | 2260 | relic holder WL22066; Selene's Echo and the Spiritual Revival event WL22127; Selene WL22128 (4241.1, -793.9, -3316.6) |
| Lifeweaver Terrace (north) | 1554 / 4805 | entry WL22139; Ondu WL22124 (4033.0, -773.2, -2560.4); Khalee WL22130; Dareia WL22135; Guardian, Terrorantulas, tech clusters in WL22136 r160 |
| Moldwood Corruption (west) | 1555 / 2180 | entry WL22140; Skash WL22125 (3607.3, -728.6, -3484.0); Ravager WL23254; Gorgers WL22133; Skurge WL22137; Maulers WL23186 r240 |
| Temple of the Life-Speaker (east) | 1556 / 4804 | entry WL22141; Rayna WL22126 (5040.5, -758.1, -3319.2); Flame-Crazed Demon WL23256; totems and Deathstings WL22138 r160 |

Flow (reference, [W], [RL]; matching the objectives, derived):

1. Clear the Approach (objective 495), kill Shallaos (479).
2. Each wing holds a Torine Spirit-Relic (objective 481, 3 of 4 relics: Body,
   Spirit, Blood, Mind, derived) and its boss. Hidden teleport objectives 1468-1470
   ("Hidden Strain/Pell/Temple Teleport", derived) and Selene's Echo move the group
   between wings; after Reloaded a teleporter spawns next to the Echo after each wing
   boss (reference, [RL]). Air orbs bounce players between hub platforms
   (reference, [RL]).
3. Place the relics in the centre (482), then the **Spiritual Revival** event
   (PublicEvent 202, derived): talk to the Echo (678), defend her while she charges
   4 totems (677); 4 waves, each cleared wave gives a buff, and late waves stack
   when a totem finishes before its wave is dead (reference, [W]). Waves: (1) 2
   Corrupted Deathbringers + 1 Skurge Tactician; (2) 3 Blighted Moldwood Corruptors
   + 1 Corrupted Elder Priestess; (3) 2 Skurge Slashers + 1 Corrupted Veteran
   Swordmaiden; (4) Mauler + Corruptor + Deathsting Hive Defender (reference, [W]).
   The four buffs are Blademother's Prowess, Blademother's Luck, Vitara's
   Benevolence and Selene's Tenacity (derived, Spell4 54578-54583).
4. Escort Selene into the Sanctum (662) and kill Spiritmother Selene the Corrupted
   (492).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 166 "The Sanctuary Defiled" (type 1, zone 1348):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 479 | KillTargetGroup | 1 | TG3208: 28597, 28599, 28600 | WL22123 (4259.5, -799.5, -3886.2) | 400 | main | Defeat Deadringer Shallaos |
| 480 | KillTargetGroup | 1 | TG3207: 28719, 28720, 28721 | WL22124 (4033.0, -773.2, -2560.4) | 400 | main | Defeat Ondu Lifeweaver |
| 481 | ActivateTargetGroupChecklist | 3 | TG3193: 28638, 28643, 28652, 28644 |  | 0 | main | Collect Torine Spirit-Relics: Collect the Torine Spirit-Relic from each of the Sanctuary's wings |
| 482 | ActivateTargetGroupChecklist | 3 | TG3164: 28459 | WL22066 (4164.2, -786.9, -3433.3) | 0 | main | Place the Spirit-Relics: Place the Spirit-Relics near the center of the Sanctuary |
| 483 | KillTargetGroup | 1 | TG3209: 28728, 28727 | WL22125 (3607.3, -728.6, -3484.0) | 400 | main | Defeat Moldwood Overlord Skash |
| 486 | KillTargetGroup | 1 | TG3210: 28733, 28732 | WL22126 (5040.5, -758.1, -3319.2) | 400 | main | Defeat Rayna Darkspeaker |
| 492 | KillTargetGroup | 1 | TG3211: 28736, 28735 | WL22128 (4241.1, -793.9, -3316.6) | 400 | main | Defeat Spiritmother Selene the Corrupted |
| 493 | KillTargetGroup | 1 | TG3237: 28985, 28986 | WL22129 (3946.5, -776.3, -3602.4) | 300 | optional | Defeat Corrupted Edgesmith Torian |
| 494 | KillTargetGroup | 1 | TG3238: 28993, 28992 | WL22130 (3866.4, -793.3, -2944.8) | 300 | optional | Kill Corrupted Lifecaller Khalee |
| 495 | KillTargetGroup | 8 | TG3372: 28580, 28612, 28646, 28585, 28613, 28646, 28600, 28599 | WL22131 (4294.5, -794.3, -3940.1) r160 | 300 | optional | Eliminate Zealous Torine: Eliminate the Zealous Torine in Sanctuary's Approach |
| 496 | ActivateTargetGroupChecklist | 3 | TG5755: 43171 | WL22136 (4278.8, -794.3, -2668.5) r160 | 300 | optional | Sabotage Lifeweaver Tech Clusters |
| 497 | Script | 3 |  | WL22133 (3591.7, -806.2, -3248.0) r160 | 300 | optional | Use the $(creature= 70947) on Moldwood Gorgers: Use the $(creature= 70947) to destroy the Moldwood Gorgers before you are overrun! |
| 499 | ActivateTargetGroupChecklist | 8 | TG5756: 43173 | WL22138 (4863.7, -798.0, -3319.8) r160 | 300 | optional | Destroy Torine Totems of Flame |
| 500 | KillTargetGroup | 1 | TG3239: 28995, 28996 | WL22135 (4603.4, -807.4, -2955.4) | 300 | optional | Kill Corrupted Deathbringer Dareia |
| 501 | KillClusterTargetGroup | 5 | TG3375 | WL22136 (4278.8, -794.3, -2668.5) r160 | 300 | optional | Defeat corrupted Lifeweaver Pell |
| 502 | KillClusterTargetGroup | 6 | TG3380 | WL22137 (3578.0, -786.4, -3269.5) r160 | 300 | optional | Destroy Moldwood Skurge and Crawlers |
| 503 | KillClusterTargetGroup | 4 | TG5701 | WL22138 (4863.7, -798.0, -3319.8) r160 | 300 | optional | Destroy Deathsting swarms: Destroy the swarms of corrupted Deathstings |
| 504 | KillTargetGroup | 1 | TG3421 | WL23256 (4877.3, -797.7, -3318.4) | 300 | optional | Destroy the Flame-Crazed Demon |
| 505 | KillTargetGroup | 10 | TG3385: 29266, 29303, 29222, 72983, 72984, 72985, 29267, 29304 ... |  | 300 | optional | Free the Spirits: Free the spirits of the corrupted Torine sisters |
| 613 | Turnstile | 1 | TG3419 | WL22139 (4229.3, -810.6, -2882.8) | 0 | main | Enter Lifeweaver Terrace |
| 614 | Turnstile | 1 | TG3420 | WL22140 (3820.9, -808.6, -3322.5) | 0 | main | Reach the Moldwood Corruption |
| 615 | Turnstile | 1 | TG3421 | WL22141 (4666.1, -812.5, -3318.4) | 0 | main | Enter the Temple of the Life-Speaker |
| 627 | Script | 5 | TG3391: 29311, 29310, 72988, 72999 | WL23186 (4247.6, -772.8, -3302.3) r240 | 300 | optional | Kill distracted Moldwood Maulers: Kill Moldwood Maulers after distracting them with the decoy splorg |
| 628 | KillClusterTargetGroup | 12 | TG3392 | WL23186 (4247.6, -772.8, -3302.3) r240 | 0 | optional | Kill Corrupted Veteran Swordmaidens: Kill Corrupted Veteran Swordmaidens near the Inner Sanctum |
| 629 | KillTargetGroup | 1 | TG3420 | WL22136 (4278.8, -794.3, -2668.5) r160 | 300 | optional | Kill the Lifeweaver Guardian |
| 630 | KillClusterTargetGroup | 5 | TG5702 | WL22136 (4278.8, -794.3, -2668.5) r160 | 300 | optional | Kill the corrupted Terrorantulas |
| 639 | KillTargetGroup | 1 | TG3417 | WL23254 (3614.8, -807.5, -3067.8) | 300 | optional | Destroy the Elder Moldwood Ravager |
| 641 | KillClusterTargetGroup | 4 | TG5704 | WL22137 (3578.0, -786.4, -3269.5) r160 | 300 | optional | Destroy the Moldwood Corruptors |
| 655 | ScriptWithoutCount | 0 | TG3367 | WL22127 (4165.5, -786.6, -3427.7) | 0 | main | [HIDDEN] Complete Selene Ritual |
| 661 | Script | 1 | TG3211: 28736, 28735 |  | 0 | main | [HIDDEN] Sanctum Door Controller |
| 662 | Script | 1 | TG3211: 28736, 28735 |  | 0 | main | Escort Spiritmother Selene: Escort Spiritmother Selene into the Sanctum |
| 1366 | KillTargetGroup | 1 | TG5316: 41219, 41220 | WL32024 (4594.5, -809.5, -3686.6) | 300 | optional | Defeat Hammerfist Moldjaw |
| 1468 | ActivateTargetGroup | 100 | TG5634 |  | 0 | optional | Hidden Strain Teleport |
| 1469 | ActivateTargetGroup | 100 | TG5636 |  | 0 | optional | Hidden Pell Teleport |
| 1470 | ActivateTargetGroup | 100 | TG5635 |  | 0 | optional | Hidden Temple Teleport |
| 1503 | Script | 0 | TG6005 | WL22138 (4863.7, -798.0, -3319.8) r160 | 300 | challenge | Dodge $m(creature=43173): Defeat $(creature=28732) without being burned by the $m(creature=43173) |
| 1504 | KillTargetGroup | 1 | TG3209: 28728, 28727 | WL32477 (3584.0, -728.6, -3458.7) | 300 | challenge, 1200s limit | Defeat Skash or he'll corrupt the prisoner!: Defeat Moldwood Overlord Skash before he corrupts his prisoner! |
| 1506 | Script | 0 |  |  | 0 | challenge | Deathless in the Dungeon: Complete Sanctuary of the Swordmaiden without any party members dying |
| 1700 | TalkTo | - | TG6570 |  | 0 | main |  |
| 2211 | Script | 0 |  | WL22127 (4165.5, -786.6, -3427.7) | 300 | challenge | Place Spirit-Relics but don't fall: Place the Spirit-Relics at the inner sanctum without anyone falling to their death |
| 2212 | Script | 0 |  | WL22127 (4165.5, -786.6, -3427.7) | 300 | challenge | Spiritual Revival with Selene at full health: Complete the Spiritual Revival ritual with Selene at 100% health |
| 2383 | Script | 25 |  |  | 300 | challenge | The Sound and the Fury: The Sound and the Fury - Defeat Deadringer Shallaos without your party gaining a total of 25 or more stacks of Resonance |
| 2384 | Script | 0 |  |  | 300 | challenge | The Fire and the Dark: Defeat Rayna Darkspeaker without getting hit by any Molten Waves |
| 2385 | Script | 0 |  |  | 300 | challenge | Splatter Skipper: Splatter Skipper - Defeat Ondu Lifeweaver without anyone in your party taking damage from the first pulse of Plague Splatter |
| 2386 | Script | 0 |  |  | 300 | challenge | Vitara's Heart: Vitara's Heart - Defeat Moldwood Overlord Skash without anyone in your party being hit by Corruption Heartseeker |
| 2387 | Script | 0 |  |  | 300 | challenge | Don't Blink: Don't Blink - Interrupt or kill at least one Darkness Effigy during each "Lights Out!" |
| 3204 | ScriptWithoutMax | 0 |  |  | 2200 | main | Timer Bonus: Complete the Sanctuary of the Swordmaiden within 60 minutes for bonus points towards a medal. |
| 5180 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the dungeon: Guide the rookie through the dungeon for extra rewards! |
| 5346 | Script | 20 | TG14476: 75736 |  | 2000 | optional | Kill Enemies: Kill Enemies within the Sanctuary of the Swordmaiden |

Public event 202 "Spiritual Revival" (type 11, zone 1348, parent event 166):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 489 | ScriptWithoutCount | 0 |  | WL22127 (4165.5, -786.6, -3427.7) | 0 | main | Defend Spiritmother Selene as she attempts to re-manifest in the physical world |
| 677 | 16 | 4 |  |  | 0 | main | Defend the Torine Spirit-Guide as she attempts to re-manifest in the physical world |
| 678 | TalkTo | 1 | TG3367 | WL22127 (4165.5, -786.6, -3427.7) | 0 | main | Speak to Spiritmother Selene's Echo to reincarnate her: Speak to Spiritmother Selene's Echo to begin her reincarnation |

## Encounters

### Deadringer Shallaos (objective 479)

- 28600 / 28599 (derived). Interrupt armor 3 (reference, [W]).
- Roaming Torine Chimes (40382): hitting one gives +1 Resonance (+1% damage taken,
  whole fight) (reference, [W]; Resonance 42019, derived). At launch she targets the
  player with the most Resonance; Reloaded removed the Acoustic Beacon so she uses
  threat on normal (reference, [RL]).
- P1: frontal cleave (Impetuous Rend 42008: 160 degree, 8 m, derived); **Echo**
  (42027: three 20 m cones moving outward, derived), +Resonance, interrupt.
- P2 at 75%, 50% and 25%: retreats to the north shrine (Retreat 42116), immune
  (Sonic Barrier 42343, 18 m, derived); Echo waves from the shrines (Reverberation
  42042, derived); always ends with Echo, which if not interrupted stuns the group
  and detonates all chimes (Dissonant Chord 42095, 8 m, derived) (reference, [W]).
- Final phase after the 3rd chime phase: everything combined (reference, [W]).
- Challenge 2383 "The Sound and the Fury": fewer than 25 Resonance stacks in total
  (derived; the achievement page says nobody above 15, [ACH]).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Impetuous Rend | 42008 | TD3077 (cone 8l 160deg) |  | dmg phys 0.75N/1.25V | `Shallaos - Auto Attack #1` | derived |
| Phonic Concordance | 42011 |   |  | forced move, ->s42104, Knockdown 2s, Hold 0.4s | `Shallaos - Phonic Concordance - Base n` | derived |
| Resonance | 42019 |   |  | DmgTakenTech=0.02, DmgTakenPhys=0.02, DmgTakenMagic=0.02 | `Shallaos - Resonance - Base n` | derived |
| Acoustic Beacon | 42024 |   |  |  | `Shallaos - Acoustic Beacon - Base n` | derived |
| Echo | 42027 | TD3296+2 (cone 20l 55deg x3) | cast 2s | Disorient 6sV, forced move | `Shallaos - Echo - Base n` | derived |
| Percussion | 42039 |   |  | dmg magic 0.5N/0.75V | `Shallaos - Chimes - Percussion- Base n` | derived |
| Percussion Chime | 42041 |   |  | proc | `Shallaos - Chimes - Percussion Chime - Base n` | derived |
| Reverberation | 42042 | TD3084 (cone 28l 60deg) |  | ->s42043 | `Shallaos - Reverberation - Base n` | derived |
| Reverberation | 42043 | TD3085 (cone 28l 60deg) |  | dmg magic 0.5N/1V | `Shallaos - Reverberation - Proxy n` | derived |
| Dissonant Chord | 42095 | TD3154 (circle r8) | cast 2.5s | dmg magic 1.5N/3.75V | `Shallaos - Dissonant Chord - Proxy n` | derived |
| Dissonant Chord | 42099 |   |  | ->s42095 | `Shallaos - Dissonant Chord - Base n` | derived |
| Phonic Concordance | 42104 | TD3251 (cone 8l 160deg) |  | dmg phys 2N/2.8V, Knockdown 2s | `Shallaos - Phonic Concordance - Damage Proxy n` | derived |
| Retreat | 42116 |   | cast 1s | forced move | `Shallaos - Retreat - Base n` | derived |
| Chime Speed | 42169 |   |  | MoveSpeed=0.35 | `Shallaos - Chimes - Enhance Speed` | derived |
| Echo | 42262 | TD3274 (cone 20l 55deg) |  | ->s42263 | `Shallaos - Echo Wave Fluff Proxy - Base n` | derived |
| Echo | 42263 | TD3280 (cone 20l 55deg) |  | dmg magic 0.75N/1V | `Shallaos - Echo Wave Damage Proxy n` | derived |
| Sonic Barrier | 42343 | TD3348 (circle r18) | cast 3s | ->s42345 | `Shallaos - Sonic Barrier - Base n` | derived |
| Sonic Barrier | 42345 | TD3349 (circle r18) |  | dmg magic 1N/1.3V, Knockback | `Shallaos - Sonic Barrier - AE Proxy n` | derived |
| Resonance Buffer | 42462 |   |  |  | `Shallaos - Resonance Buffer - (CastStart event for Resonance)` | derived |
| Echo Target Selector | 54244 |   |  | ->s42027 | `Shallaos - Echo Target Selection Base` | derived |
| Strain Peep Leap | 54610 |   |  | dmg phys 10, forced move | `e479 - Shallaos Vignette Flavor - Jump to Chime` | derived |
| Resonance - Signal | 54615 |   | cd 10s |  | `Shallaos - Chimes - Resonance - Signal` | derived |
| Harmonic Call | 63439 |   | cast 1s | ->s63567 | `Shallaos - Set off Chimes - Veteran` | derived |
| Harmonic Call | 63567 |   |  | Stun 4.5s | `Shallaos - Set off Chimes - Stun Proxy - Veteran` | derived |
| Reverb Speed Adjustment | 72233 |   |  | MoveSpeed=1.75 | `Shallaos - Reverb Speed Adjustment` | derived |

### Ondu Lifeweaver (objective 480)

- 28721 / 28720 (derived). Interrupt armor 2 (reference, [W]).
- Plague Smash (42420: 6 m x 60 m, derived; "3 lines in front", [W]); Blighted
  Ground (clover telegraphs leaving blight; Plague Splatter 42424, five 5 m circles,
  derived, is the likely spell, guess).
- Blight Totem: he retreats and channels **Creeping Blight** (43371, 25 s cast,
  derived), pulling everyone in and trapping all but one; that player "Radiates
  with Power" (low HP, big absorb) and runs over the Blight Bombs (42442, 7 m)
  spawning at the entrance (reference, [W]).
- Veteran totems: heal (interrupt), enrage (tank kites), shield (Blighted Ground
  spam) (reference, [W]); client buffs Life Weave 42828, Blight Fury 42827,
  Vitara's Resilience 42829 (derived) match heal/enrage/shield (guess).
- Reloaded: normal needs no totem kills; the yellow buff makes him spam Plague
  Smash (reference, [RL]).
- Challenge 2385 "Splatter Skipper": nobody hit by the first pulse of Plague
  Splatter (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Swipe | 34235 |   |  | dmg phys 0.8N/1.75V | `e480 - Ondu Lifeweaver - Auto-Attack - L2R` | derived |
| Swipe | 34236 |   |  | dmg phys 0.8N/1.75V | `e480 - Ondu Lifeweaver - Auto-Attack - R2L` | derived |
| Plague Smash | 42420 | TD3393 (square 6w x 60l) | cast 1.5s | dmg phys 1.75N/2.5V, Knockdown 6s | `e480 - Ondu - Line Smash` | derived |
| Plague Splatter | 42424 | TD3449+4 (circle r5 x5) | cast 1.5s | dmg magic 2N/3V, ->s43316, ->s63321 | `e480 - Ondu - Clover AE - Proxy Circle` | derived |
| Blight Grasp | 42436 |   | chan 2.5s | Root 25s | `e480 - Ondu - PBAE Root 1 - Root Phase` | derived |
| Blight Bomb | 42442 | TD3467 (circle r7) | cast 0.25s, chan 2.5s | dmg magic 5N/2V/5V, despawn | `e480 - (N/V) Ondu - PBAE Explosion - Root Phase` | derived |
| Blight Bomb | 42652 | TD3548 (circle r5) | chan 2.5s | ->s42442 | `e480 - (N/V) Ondu - Unit Detection Aura - Root Phase` | derived |
| Blight Shield | 42656 |   |  | scale, MoveSpeed=1.5, absorb | `e480 - Ondu - Shield - Root Phase Proxy` | derived |
| IA Test (Infinite) | 42664 |   |  | InterruptArmor=-1 | `e480 - IA Test (Infinite) - Torine Sanctuary` | derived |
| IA Test (14) | 42679 |   |  | InterruptArmor=14 | `e480 - IA Test (14) - Torine Sanctuary` | derived |
| Blight Fury | 42827 |   | chan 10s | MoveSpeed=-0.3, ->s45690, DmgDealtPhys=2, scale | `e480 - Ondu - Blight Fury - Buff` | derived |
| Life Weave | 42828 |   | cast 5s, chan 2.5s | heal | `e480 - Ondu - Heal - Self Buff` | derived |
| Vitara's Resilience | 42829 |   | chan 10s | InterruptArmor=-1 | `e480 - Ondu - Vitara's Resilience- Self Buff` | derived |
| Life Weaver | 42914 |   | chan 2.5s |  | `e480 - (N/V) Ondu - Fluff - Life Weaver Phase` | derived |
| Furious | 42916 |   | chan 2.5s |  | `e480 - (N/V) Ondu - Fluff - Fury Phase` | derived |
| Resilient | 42917 |   | chan 2.5s |  | `e480 - (N/V) Ondu - Fluff - Resistance Phase` | derived |
| Plague Splatter | 43153 |   |  | summon c43233 | `e480 - Ondu - Clover - Base` | derived |
| Interrupt Armor | 43229 |   |  | InterruptArmor=-1 | `e480 - (N/V) Ondu - Interrupt Armor Proxy` | derived |
| Broadcast Signal | 43254 |   | chan 12s |  | `e480 - (N/V) Ondu - Holder Spell 1 Target - Root Phase Telegraphs` | derived |
| Plague Splatter | 43316 | TD3658+4 (circle r5 x5) | cast 1.5s, chan 10s | dmg phys 0.7V, dmg magic 0.3N | `e480 - (N/V) Ondu - Field Proxy - Plague Splatter` | derived |
| Corrupting Shout | 43368 |   | chan 2.5s | forced move, despawn | `e480 - (N/V) Ondu - Pull To Location - Ravel Cast` | derived |
| Creeping Blight | 43371 |   | cast 25s, chan 2.5s | ->s43372, ->s42436, ->s43229, ->s43254 | `e480 - (N/V) Ondu - Holder Spell 1 Target - Root Phase Telegraphs` | derived |
| Corrupting Shout | 43372 |   | chan 2.5s | dmg phys 0.75V, dmg magic 0.5N | `e480 - (N/V) Ondu - Pull To Location - Ravel Signal` | derived |
| Blight Fury | 45690 |   |  | MoveSpeed=0.05 | `e480 - (N/V) Ondu - Blight Fury - Movement Speed Proxy` | derived |
| Cultivate | 53808 |   | cast 5s, chan 12s | scale, ->s53983 | `e480 - Ondu Vignette - Flower Growth` | derived |
| Desiccate | 53983 |   | cast 7.5s, chan 12s |  | `e480 - Ondu Vignette - Flower Growth` | derived |
| Plague Splatter | 63324 | TD3449+4 (circle r5 x5) | cast 1.5s | dmg phys 3V, dmg magic 2N, ->s43316, ->s63321 | `e480 - (V) Ondu - Clover AE - Proxy Circle` | derived |
| Ensnaring Rile | 63329 |   | cast 1s, chan 2.5s | Snare 30s | `e480 - (V) Ondu -  Fury Debuff - Snare` | derived |
| Plague Splatter | 63360 |   |  | summon c56862 | `e480 - (V) Ondu - Shotgun Throw - Resilience Base` | derived |

### Moldwood Overlord Skash (objective 483)

- 28727 / 28728 (derived). Interrupt armor 2 (reference, [W]); Tentacle Wrath has
  infinite IA after Reloaded (reference, [RL]).
- Rotation Wrath -> Heartseeker -> Swarm -> Siphon (reference, [W]):
  **Tentacle Wrath** (42070: 33 squares of 15 m with gaps, derived); **Corruption
  Heartseeker** (42062): rings at every player plus circles travelling from him;
  **Summon the Swarm** (42060: 18 s channel, derived); **Corruption Siphon**
  (42068): eggs drain players, interrupt or they hatch eyeballs casting Death Gaze
  (42056: 20 m cone, derived). Veteran Corrupting Revolver (63469: two 150 m,
  180 degree cones on a 5 s channel, derived) is likely the inward spiral (guess).
- Challenge 1504: kill him within 1200 s, before he corrupts his prisoner; 2386
  "Vitara's Heart": nobody hit by Corruption Heartseeker (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Corrupting Bite | 42053 |   |  | dmg phys 0.5N/0.75V | `e483 - Skash - Swarmling - Auto-Attack #1 - Base` | derived |
| Corrupting Claws | 42054 |   |  | dmg phys 0.5N/0.75V | `e483 - Skash - Swarmling - Auto-Attack #2 - Base` | derived |
| Death Gaze | 42056 | TD3090 (cone 20l 40deg) | cast 2s | dmg magic 4N/6N | `e483 - Skash - Death Gaze - Gaze of the Moldwood - Base - Normal` | derived |
| Summon the Swarm | 42060 |   | cast 4.5s, chan 18s |  | `e483 - Skash - Summon the Swarm - Base` | derived |
| Corruption Heartseeker | 42062 |   |  | ->s42151, ->s63561 | `e483 - Skash  - Corruption Heartseeker - Tremor Aura Base` | derived |
| Smash | 42063 |   |  | dmg phys 0.72N/1.5V | `e483 - Skash - Smash - Auto-Attack #1 - Base` | derived |
| Crush | 42064 |   |  | dmg phys 0.72N/1.5V | `e483 - Skash - Crush - Auto-Attack #2 - Base` | derived |
| Corruption Siphon | 42068 |   | cast 3s |  | `e483 - Skash - Corruption Siphon - Base` | derived |
| Tentacle Wrath | 42070 | TD3122+32 (square 15w x 15l x33) | cast 2s | dmg phys 1.5N/2.25V, forced move, npc delay 2500ms | `e483 - Skash - Tentacle Wrath - Base` | derived |
| Moldwood Essence Siphon | 42080 |   | chan 10s |  | `e483 - Skash - Moldwood Essence Siphon - Base` | derived |
| Swarmling Bounce | 42093 |   |  | forced move | `e483 - Skash - Swarmling Bounce` | derived |
| Spawn Signal | 42108 |   |  |  | `e483 - Skash - Spawn Signal - Base` | derived |
| Corruption Heartseeker | 42149 | TD9545 (circle r5) | cast 1.5s | dmg phys 0.4N/0.6V, forced move | `e483 - Skash - Corruption Heartseeker - Player Aura` | derived |
| Corruption Heartseeker | 42151 | TD3218+1 (circle r4; circle r3.8) | cast 1.25s | dmg magic 3.25N/2.8V | `e483 - Skash - Corruption Heartseeker - Tremor Aura` | derived |
| Tremor Telegraph | 42152 | TD3218 (circle r4) | cast 8s |  | `e483 - Skash - Tremor Telegraph` | derived |
| Corrupting Spike Limiter | 42206 |   |  |  | `e483 - Skash - Corrupting Spike Limiter` | derived |
| Disgorge Swarmlings | 42973 |   | cast 2.4s |  | `e483 - Skash - Disgorge Swarmlings` | derived |
| Corruption Heartseeker | 43027 |   |  |  | `e483 - Skash - Corruption Heartseeker - VFX Only - Proxy` | derived |
| Corruption Heartseeker | 45010 |   | cast 16s | ->s42149 | `e483 - Skash - Corruption Heartseeker - Base` | derived |
| Corruption Pustule | 54224 | TD7625 (circle r2) | cast 0.5s | dmg magic 2.5N/3.5V | `e483 - Skash - Blighted Moldwood Peep -  Corruption Pustule - Base` | derived |
| Corruption Heartseeker | 63459 |   |  | summon c40396 | `e483 - Skash - Corruption Heartseeker - Summon Proxy` | derived |
| Death Gaze | 63466 | TD3090 (cone 20l 40deg) | cast 5s | dmg magic 2.5, ->s63467 | `e483 - Skash - Death Gaze - Gaze of the Moldwood - Base - Veteran` | derived |
| Death Gaze | 63467 |   |  | forced move | `e483 - Skash - Death Gaze - Gaze of the Moldwood - Rotation` | derived |
| Corrupting Revolver | 63469 | TD9581+1 (cone 150l 180deg x2) | chan 5s | dmg phys 0.25 | `e483 - Skash - Corrupting Revolver - Damage Aura` | derived |
| Corrupting Revolver | 63472 |   |  | forced move, ->s63469, ->s63474, ->s63475, ->s63476 | `e483 - Skash - Corrupting Revolver - Base` | derived |
| Corruption Heartseeker | 63494 |   |  |  | `e483 - Skash - Corruption Heartseeker - Peep Summon Controller` | derived |
| Corruption Heartseeker | 63561 |   | chan 12s |  | `e483 - Skash - Corruption Heartseeker - Tracker Signal` | derived |
| [HIDDEN] Boundary Controller | 70094 |   |  | forced move | `e483 - Skash - Boundary Controller - Base` | derived |
| [HIDDEN] Skips LoS Fluff Melee Auto-Attack | 74921 |   |  |  | `e483 - Skash - Tremors - Skips LoS Fluff Melee Auto-Attack - Base` | derived |
| Moldwood Essence Siphon | 80452 |   |  | ->s42080 | `e483 - Skash - Moldwood Essence Siphon - Target Selector` | derived |

### Rayna Darkspeaker (objective 486)

- 28733 / 28732 (derived). Interrupt armor 2, interrupts not needed (reference, [W]).
- P1: lava pools under 3 players (1 on normal); **Flame Leash** (42087) tether,
  breakable; **Raging Lava** (42059: 2.5 m x 30 m line plus a 35 m cone, derived) at
  the leashed player (reference, [W]).
- Transition, **Molten Wave** (42155): geysers (Flame Geyser 42125) knock everyone
  to about 10% HP; unavoidable; at about 900k and 520k HP (reference, [W]).
- P2 (immune): fire walls sweep from the back to the entrance, one safe gap each
  (reference, [W]; mover creature 40769, derived). Veteran final phase below 30%:
  walls from all 4 sides (reference, [W]).
- Challenge 2384 "The Fire and the Dark": nobody hit by Molten Waves; 1503: dodge
  the Torine Totems of Flame (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Fireball | 42051 |   |  | dmg magic 1N/1.75V | `e486 - Rayna - Auto-Attack` | derived |
| Raging Lava | 42059 | TD3092+1 (rect 2.5w x 30l; cone 35l 25deg) | cast 1.3s, chan 2.5s | dmg magic 0.5N/0.8V | `e486 - Rayna - Raging Lava - Base` | derived |
| Flame Leash | 42087 |   |  | Tether 10s | `e486 - Rayna - Flame Leash - Base` | derived |
| Flame Leash | 42091 | TD3120 (circle r5) | chan 10s | dmg magic 0.5N/0.75V | `e486 - Rayna - Flame Leash - Proxy` | derived |
| Flame Geyser | 42125 |   | chan 5s | dmg magic 0.12/0.05, forced move, Disable 5s | `e486 - Rayna - Flame Geyser - Single Target - Proxy` | derived |
| Molten Wave | 42155 |   |  |  | `e486 - Rayna - Molten Wave - Signal Spawner` | derived |
| Molten Wave | 42184 |   | cast 32s | ->s42155, ->s42257, ->s42349 | `e486 - Rayna - Molten Wave 1 - Base` | derived |
| Molten Wave | 42236 |   | cast 32s | ->s42155, ->s42257, ->s42349, ->s42350 | `e486 - Rayna - Molten Wave 2 - Base` | derived |
| Fire Shield | 42257 |   |  |  | `e486 - Rayna - Fire Shield - Molten Wave 1` | derived |
| Molten Wave | 42295 |   | cast 1.5s | ->s42155 | `e486 - Rayna - Molten Wave 3 - Burndown - Normal` | derived |
| Smoldering | 42322 | TD9464 (circle r5) |  | dmg magic DoT 0.5 | `e486 - Rayna - Smoldering - Base` | derived |
| Smoldering | 42323 | TD3313 (circle r5) |  | ->s75935 | `e486 - Rayna - Smoldering Pool - Base` | derived |
| [DEPRECATE] Smolder | 42326 | TD3314 (circle r5) |  | dmg magic 0.25 | `e486 - Rayna - Smolder - AE Damage - Proxy` | derived |
| Flame Geyser | 42349 |   |  | ->s42125 | `e486 - Rayna - Flame Geyser - Group Target -  Base` | derived |
| [DEPRECATE] Inferno | 42350 |   |  | dmg magic 4 | `e486 - Rayna - Inferno - Base` | derived |
| Scalding Signal | 54340 |   |  |  | `e486 - Rayna - Scalding Steam - Proxy Signal` | derived |
| Molten Wave | 54394 | TD7681+2 (square 31w x 6l x2; square 61w x 6l) | chan 20s | dmg magic 0.75N/2.8V, despawn, Knockdown 1.5s | `e486 - Rayna - Molten Wave - Channel - Var 1` | derived |
| Molten Wave - Proxy Wave | 54397 |   | chan 20s | ->s54401 | `e486 - Rayna - Molten Wave - Channel Base` | derived |
| Molten Wave | 54401 | TD7681+3 (square 31w x 6l x2; square 16w x 6l; square 46w x 6l) | chan 20s | dmg magic 0.75N/2.8V, despawn, Knockdown 1.5s | `e486 - Rayna - Molten Wave - Channel - Var 2` | derived |
| Molten Wave | 54402 | TD7681+3 (square 31w x 6l x4) | chan 20s | dmg magic 0.75N/2.8V, despawn, Knockdown 1.5s | `e486 - Rayna - Molten Wave - Channel - Var 3` | derived |
| Molten Wave | 54403 | TD7681+3 (square 31w x 6l x2; square 16w x 6l; square 46w x 6l) | chan 20s | dmg magic 0.75N/2.8V, despawn, Knockdown 1.5s | `e486 - Rayna - Molten Wave - Channel - Var 4` | derived |
| Molten Wave | 54404 | TD7681+2 (square 31w x 6l x2; square 61w x 6l) | chan 20s | dmg magic 0.75N/2.8V, despawn, Knockdown 1.5s | `e486 - Rayna - Molten Wave - Channel - Var 5` | derived |
| [DEPRECATE] Molten Wave | 54405 | TD7681+2 (square 31w x 6l x2; square 76w x 6l) | chan 20s | dmg magic 0.75N/3V, despawn, Knockdown 1.5s | `e486 - Rayna - Molten Wave - Channel - Var 6` | derived |
| Molten Wave - Proxy Random Var 1 or 6 | 54407 |   | chan 20s | ->s54394 | `e486 - Rayna - Molten Wave - Proxy Var 1 or 6` | derived |
| Flame Geyser - Intro - Flavor | 54632 |   | cast 2s | ->s54633 | `e486 - Rayna - Flame Geyser - Intro - Flavor` | derived |
| Flame Geyser - Proxy | 54633 |   | cast 30s, chan 5s |  | `e486 - Rayna - Flame Geyser - Proxy - Flavor` | derived |
| Raging Lava | 54634 |   | cast 2s, chan 2.5s |  | `e486 - Rayna - Raging Lava - Intro - Flavor` | derived |
| Smoldering | 63318 |   |  | ->s63319 | `e486 - Rayna - Smoldering - PBAE (V)` | derived |
| Molten Wave | 63350 |   | cast 1s | ->s42155 | `e486 - Rayna - Molten Wave - Burndown - Veteran` | derived |
| Smoldering | 75935 |   |  | dmg magic 0.5N/0.65V | `e486 - Rayna - Smoldering Pool - Damage` | derived |
| Molten Wave | 80442 | TD15264 (square 9.2w x 6l) | cast 20s, chan 20s |  | `e486 - Molten Wave Safe Spot - Channel - Var 1` | derived |
| Molten Wave | 80443 | TD15266 (square 9.2w x 6l) | cast 20s, chan 20s |  | `e486 - Molten Wave Safe Spot - Channel - Var 2` | derived |
| Molten Wave | 80444 | TD15267 (square 9.2w x 6l) | cast 20s, chan 20s |  | `e486 - Molten Wave Safe Spot - Channel - Var 3` | derived |
| Molten Wave | 80445 | TD15268 (square 9.2w x 6l) | cast 20s, chan 20s |  | `e486 - Molten Wave Safe Spot - Channel - Var 4` | derived |
| Molten Wave | 80446 | TD15269 (square 9.2w x 6l) | cast 20s, chan 20s |  | `e486 - Molten Wave Safe Spot - Channel - Var 5` | derived |

### Spiritmother Selene the Corrupted (objective 492)

- 28735 / 28736 (derived).
- P1: Nightmare Ripple (42534: a 22 m cone and a 45 m wide strip, 2 s cast,
  derived), interruptible.
- P2: Shadow Meld (42791), immune; darkness damages, light zones (Luminous
  Sanctuary 56010, 6 m) fade and move; Shadow Whip grip.
- P3: Darkness Effigies spawn, cast fast and teleport: interrupt and kill them; AoE
  blind; uninterruptible Ripple.
- P4: P1 plus Shade Prison (42290: tether and 5 sequential AoEs); then P2 -> P3.
- P5: **Blackout** (42540: ring 8-160 m, 9 s cast, derived): the whole room except
  one light zone; Ripple and Shade Prison.
- (All phases: reference, [W]; names confirmed by [JH].) Reloaded: final phase
  fully dark; normal Ripple 25% slower, one fewer Effigy (reference, [RL]).
- Challenge 2387 "Don't Blink": interrupt or kill one Darkness Effigy during each
  "Lights Out!" (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Revive | 33857 |   | chan 45s | heal | `e489 - Selene - Holdout Channel` | derived |
| Shade Prison | 42290 |   | cast 2s | dmg magic 2, Tether 8.5s | `e492 - Selene - Shade Prison - Base n` | derived |
| Malevolent Slash | 42378 |   |  | dmg phys 0.9N/1.75V | `e492 - Selene - Auto-Attack #1` | derived |
| Vicious Rend | 42379 |   |  | dmg phys 0.9N/1.75V | `e492 - Selene - Auto-Attack #2` | derived |
| Luminous Guardian | 42409 | TD3404 (circle r6) | chan 3.5s | ->s42432 | `e492 - Selene - Luminous Guardian - Base n` | derived |
| Luminous Guardian | 42432 |   | chan 3s |  | `e492 - Selene - Luminous Guardian - Buff Proxy n` | derived |
| Creeping Shadows | 42433 |   |  | ->s42434 | `e492 - Selene - Creeping Shadows - Base n` | derived |
| Creeping Shadows | 42434 |   |  | dmg magic 0.4N/0.65V | `e492 - Selene - Creeping Shadows - Damage Proxy n` | derived |
| Hack and Slash | 42472 | TD3407+1 (cone 8l 180deg; rect 6w x 17l) | cast 2.5s, chan 3.3s | dmg phys 2N/3V, forced move, Knockback | `e492 - Selene - Hack and Slash - Base n` | derived |
| Whirlwind | 42478 | TD3408+4 (rect 8w x 5l x4; rect 8w x 20l) | cast 5s | dmg phys 8N/9V, forced move, Knockback | `e492 - Selene - Whirlwind` | derived |
| Moment of Opportunity | 42494 |   | cd 5s | Vulnerability 10s | `e492 - Selene - MOO` | derived |
| Engulfing Shadows | 42530 | TD3444 (circle r7.5) | cast 2.7s | dmg magic 4.5N/8V, Knockdown 2.5s, despawn | `e492 - Selene - Engulfing Shadows - Base n` | derived |
| Nightmare Ripple | 42534 | TD4513+1 (cone 22l 45deg; rect 45w x 5l) | cast 2s |  | `e492 - Selene - Nightmare Ripple (Single) - Base n` | derived |
| Blackout | 42540 | TD3461 (ring 8-160) | cast 9s | dmg magic 6N/14V | `e492 - Selene - Blackout - Base n` | derived |
| Converging Shadows | 42564 |   |  |  | `e492 - Selene - Converging Shadows` | derived |
| Spotlight Speed | 42567 |   |  | MoveSpeed=0.5 | `e492 - Selene - Spotlight Speed` | derived |
| Lights Out! | 42675 |   |  | dmg magic 0.9N/1.7V, Blind 2.5s | `e492 - Selene - Lights Out! - Base n` | derived |
| e492 - Test Sky | 42685 |   |  |  | `e492 - Selene - Sky` | derived |
| Shadow Whip | 42770 |   |  | Pull | `e492 - Selene -  Shadow Whip - Single Target Proxy` | derived |
| Nightmare Ripple | 42786 |   | cast 3.5s |  | `e492 - Selene - Nightmare Ripple - Adds Phase - Base n` | derived |
| Shadow Meld | 42791 |   | cast 2s | teleport WL33454 | `e492 - Selene - Shadow Meld - Base n` | derived |
| Blademother's Prowess | 54578 | TD7734 (circle r150) |  | AssaultRating=0.5, ->s81632, SupportRating=0.5, scale | `e489 - Selene Holdout - AP/SP Buff` | derived |
| Blademother's Luck | 54579 | TD7734 (circle r150) |  | prop102=0.25, ->s81632, prop127=0.25, scale | `e489 - Selene Holdout - Crit Buff` | derived |
| Vitara's Benevolence | 54581 | TD7734 (circle r150) |  | heal, ->s81632, scale | `e489 - Selene Holdout - Heal over Time` | derived |
| Selene's Tenacity | 54583 | TD7734 (circle r150) |  | InterruptArmor=4, ->s81632, prop45=5000, prop46=4, scale | `e489 - Selene Holdout - Interrupt Armor` | derived |
| Luminous Sanctuary | 56010 | TD3384+1 (circle r6 x2) |  |  | `e492 - Selene - Luminous Sanctuary` | derived |
| Nightmare Ripple | 63437 | TD3447 (cone 22l 45deg) |  | ->s63526, ->s81585, Knockdown 2.5s | `e492 - Selene - Nightmare Ripple - Aura Proxy` | derived |
| Nightmare Ripple | 63526 |   |  |  | `e492 - Selene - Nightmare Ripple - Aura Visual` | derived |
| Shadow Whip | 63598 | TD9619 (rect 3w x 50l) |  | Pull | `Miniboss - e492 - Selene - Shadow Whip - AE Proxy` | derived |
| Shadow Whip | 63614 | TD9616 (rect 3w x 50l) | cast 2s | ->s63598 | `e492 - Selene - Shadow Whip - Base` | derived |
| Shadow Whip | 63651 |   |  | forced move | `e492 - Selene - Shadow Whip - Pull Proxy` | derived |
| Purify | 64816 |   | cast 25s |  | `e492 - Selene - Intro - Purify` | derived |
| Intro Knockdown | 64823 |   | cast 0.85s | Knockdown 2s | `e492 - Selene - Intro - Intro Knockdown` | derived |
| [HIDDEN] Defender's Protection | 75490 | TD13825 (circle r200) |  | ->s75491 | `e489 - Selene Holdout - Defender's Protection - Base` | derived |
| [HIDDEN[ Defender's Protection | 75491 |   |  |  | `e489 - Selene Holdout - Defender's Protection - Buff Proxy` | derived |
| [HIDDEN] Defender's Protection | 75492 |   |  | DmgTakenPhys=5, DmgTakenTech=5, DmgTakenMagic=5 | `e489 - Selene Holdout - Defender's Protection - Debuff Proxy` | derived |
| [HIDDEN] Defender's Protection | 75493 |   |  |  | `e489 - Selene Holdout - Defender's Protection - Caster Stacks` | derived |
| Nightmare Ripple | 81585 |   |  | dmg magic 3.5 | `e492 - Selene - Nightmare Ripple - Damage Proxy` | derived |
| Revitalize | 81632 | TD7734 (circle r150) |  | heal | `e489 - Selene Holdout - Wave Completed` | derived |

### Minibosses

All reference, [W], unless noted; ids derived:

- **Corrupted Edgesmith Torian** (28985 / 28986, objective 493; IA 4): Laceration
  (frontal bleed), Sundering Surge, Crippling Slash, Blade Dance (projectiles from
  the centre).
- **Corrupted Lifecaller Khalee** (28992 / 28993, objective 494; IA 2): asterisk
  blind; Well of Life; at 66% and 33% summons a Void Elemental (43372). Reloaded:
  Tainted Radiance uninterruptible on normal (reference, [RL]).
- **Corrupted Deathbringer Dareia** (28995 / 28996, objective 500; IA 2): Wicked
  Slash, Whirlwind, Warrior's Charge. Her client description says "Koroll"
  (derived): a renamed NPC.
- **Hammerfist Moldjaw** (41219 / 41220, objective 1366; IA 2): Mighty Leap x3,
  Mesmerize, Foul Scourge.
- **Lifeweaver Guardian** (28774, objective 629; IA 2): Taste of Death (drain circle
  every 15-20 s), Nature's Fury, Withering Shout.
- **Flame-Crazed Demon** (29254, objective 504; infinite IA): Conjure Flames,
  Burning Rage, rain of fire.
- **Elder Moldwood Ravager** (29198 / 29199, objective 639): Strain Overgrowth,
  Ravage; 916k HP veteran (reference, [JH]).

The derived tables for these are in the appendix ("Minibosses").

## Trash

Composition **derived**, abilities **reference** ([W], [RL]), placement **guess**.

| Mob | Notes |
|---|---|
| Zealous Clawsister 28612 / 28613 (IA 1-2) + 2 Silent Predators | Pounce; Sundering Surge (long frontal line) |
| Zealous Lifesinger 28646 (IA 2) + Battlemaiden 28580 / 28585 (IA 2) | Vitarra's Will (heal/drain circle, interrupt); Sonic Slash |
| Corrupted Veteran Swordmaiden (IA 2) | Wicked Slash; Whirlwind following the top-threat player |
| Moldwood Mauler 29310 / 29311 (IA 2) | Mighty Leap chain; Foul Scourge; objective 627 (distract with a decoy, kill 5) |
| Corrupted Deathsting Hive Defender (IA 2) + 3 Swarmers | Honey Snare |
| Elder Priestess (IA 2) | Well of Life; asterisk blind |
| Life-Weaver Soulbinder (IA 2) + 2 Initiates | Invocation buffs the Initiates; Titan's Fist |
| Corrupted Terrorantula (packs of 3, IA 2) | Toxic Web; Burst spawns 3 Spiderlings (objective 630) |
| Moldwood Corruptor 30208 / 30209 (IA 1) | Vile Spew (frontal disorient); Vile Tongue Lashing (interrupt) |
| Blighted Moldwood Asura (packs of 3) | Caustic Barrage; Deranged Paroxysm |
| Skurge Tactician 28878 / 28892 (IA 2) | Reinforce (shield + 1 IA on an ally) |
| Skurge Slasher 28929 / 28930 (IA 2) | Sundering Surge; Crippling Slash (5 jumps, disarm) |
| Moldwood Peep 29804 / 29805, Germination Pod 30206 | Derived only |

Reloaded on normal: Lifesingers, Tacticians, Soulbinders and Hive Defenders to 1
IA; spawns reduced (reference, [RL]).

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 28599 | Deadringer Shallaos | `[TS] e479 - Deadringer Shallaos - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 1306 |
| 28600 | Deadringer Shallaos | `[TS] e479 - Deadringer Shallaos - Boss - Normal` | 40 | Group Prime | 17 (Vehicle) | 1306 |
| 28720 | Ondu Lifeweaver | `[TS] e480 - Ondu Lifeweaver - Veteran` | 50 | Group Prime | 17 (Vehicle) | 978 |
| 28721 | Ondu Lifeweaver | `[TS] e480 - Ondu Lifeweaver - Normal` | 40 | Group Prime | 17 (Vehicle) | 978 |
| 28727 | Moldwood Overlord Skash | `[TS] e483 - Moldwood Overlord Skash - Boss - Normal` | 40 | Group Prime | 17 (Vehicle) | 978 |
| 28728 | Moldwood Overlord Skash | `[TS] e483 - Moldwood Overlord Skash - Veteran` | 50 | Group Prime | 17 (Vehicle) | 978 |
| 28732 | Rayna Darkspeaker | `[TS] e486 - Rayna Darkspeaker - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 1306 |
| 28733 | Rayna Darkspeaker | `[TS] e486 - Rayna Darkspeaker - Boss - Normal` | 40 | Group Prime | 17 (Vehicle) | 1306 |
| 28735 | Spiritmother Selene the Corrupted | `[TS] e492 - Spiritmother Selene the Corrupted - Boss - Normal` | 40 | Group Prime | 17 (Vehicle) | 1306 |
| 28736 | Spiritmother Selene the Corrupted | `[TS] e492 - Spiritmother Selene the Corrupted - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 961 |
| 29478 | Spiritmother Selene's Echo{p:Spiritmother Selene's Echoes} | `[TS] e166 - Spirit-Mother Selene's Echo - Wing 01` | 50 | Group Prime | 20 (Tank) | 219 |
| 29479 | Spiritmother Selene | `[TS] e492 - Spirit-Mother Selene` | 50 | Group Prime | 20 (Tank) | 219 |
| 29562 | Spiritmother Selene's Echo{p:Spiritmother Selene's Echoes} | `[TS] e489 - Spiritmother Selene's Echo - Holdout - Normal` | 40 | Group Prime | 20 (Tank) | 963 |
| 40458 | Flame Leash | `[TS] e486 - Flame Leash - Rayna - Tether Unit - Normal` | 40 | Group Prime | 17 (Vehicle) | 1306 |
| 40711 | Corruption Tremor | `[TS] e483 - Skash - Corruption Tremor` | 50 | Group Prime | 17 (Vehicle) | 978 |
| 40769 | Rayna Darkspeaker | `[TS] e486 - Rayna - Molten Wave - Mover` | 50 | Group Prime | 17 (Vehicle) | 1306 |
| 40825 | Echo | `[TS] e479 - Echo - Shallaos - Normal Boss` | 50 | Group Prime | 14 (RangedDPS) | 1187 |
| 41334 | Nightmare Ripple | `[TS] e492 - Selene - Invis RippleUnit - Normal` | 50 | Group Prime | 14 (RangedDPS) | 1132 |
| 41973 | Cleansing Waters | `[TS] e480 - Cleansing Waters - Ondu` | 50 | Group Prime | 20 (Tank) | 219 |
| 42766 | Spiritmother Selene's Echo{p:Spiritmother Selene's Echoes} | `[TS] e166 - Spirit-Mother Selene's Echo - Wing 02` | 50 | Group Prime | 20 (Tank) | 219 |
| 42767 | Spiritmother Selene's Echo{p:Spiritmother Selene's Echoes} | `[TS] e166 - Spirit-Mother Selene's Echo - Wing 03` | 50 | Group Prime | 20 (Tank) | 219 |
| 42768 | Spiritmother Selene's Echo{p:Spiritmother Selene's Echoes} | `[TS] e166 - Spirit-Mother Selene's Echo - Wing 04` | 50 | Group Prime | 20 (Tank) | 219 |
| 42770 | Spiritmother Selene's Echo | `[TS] e166 - Spirit-Mother Selene's Echo - Echo Crystals` | 50 | Group Prime | 20 (Tank) | 219 |
| 49505 | Spiritmother Selene's Echo | `[TS] e166 - Spirit-Mother Selene's Echo - Comm Calls` | 50 | Group Prime | 20 (Tank) | 219 |
| 56862 | Plague Splatter | `[TS] e480 - Ondu - Plague Splatter Invis Unit - Veteran` | 50 | Group Prime | 20 (Tank) | 682 |
| 57008 | Moldwood Overlord Skash | `[TS] e483 - Skash - Center Invisible Unit` | 50 | Group Prime | 17 (Vehicle) | 978 |
| 71130 | Nightmare Ripple | `[TS] e492 - Selene - Invis RippleUnit - Veteran` | 50 | Group Prime | 14 (RangedDPS) | 1132 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 28774 | Lifeweaver Guardian | `[TS] Miniboss - e629 - Life-Weaver Guardian -  Life Elemental - Normal` | 40 | Group Superior | 17 (Vehicle) | 978 |
| 28775 | Lifeweaver Guardian | `[TS] Miniboss - e629 - Life-Weaver Guardian -  Life Elemental - Veteran` | 50 | Group Superior | 17 (Vehicle) | 978 |
| 28985 | Corrupted Edgesmith Torian | `[TS] Miniboss - e493 - Corrupted Edgesmith Torian - Normal` | 40 | Group Superior | 17 (Vehicle) | 978 |
| 28986 | Corrupted Edgesmith Torian | `[TS] Miniboss - e493 - Corrupted Edgesmith Torian -  Veteran` | 50 | Group Superior | 17 (Vehicle) | 978 |
| 28992 | Corrupted Lifecaller Khalee | `[TS] Miniboss - e494 - Corrupted Lifecaller Khalee - Normal` | 40 | Group Superior | 17 (Vehicle) | 978 |
| 28993 | Corrupted Lifecaller Khalee | `[TS] Miniboss - e494 - Corrupted Lifecaller Khalee - Veteran` | 50 | Group Superior | 17 (Vehicle) | 978 |
| 28995 | Corrupted Deathbringer Dareia | `[TS] Miniboss - e500 - Corrupted Deathbringer Koroll - Normal` | 40 | Group Superior | 17 (Vehicle) | 978 |
| 28996 | Corrupted Deathbringer Dareia | `[TS] Miniboss - e500 - Corrupted Deathbringer Dareia - Veteran` | 50 | Group Superior | 17 (Vehicle) | 978 |
| 29198 | Elder Moldwood Ravager | `[TS] Miniboss - e639 - Elder Moldwood Ravager - Normal` | 40 | Group Superior | 17 (Vehicle) | 978 |
| 29199 | Elder Moldwood Ravager | `[TS] Miniboss - e639 - Elder Moldwood Ravager - Veteran` | 50 | Group Superior | 17 (Vehicle) | 978 |
| 29254 | Flame-Crazed Demon | `[TS] Miniboss - e504 - Flame Crazed Demon - Normal` | 40 | Group Superior | 17 (Vehicle) | 978 |
| 29255 | Flame-Crazed Demon | `[TS] Miniboss - e504 - Flame Crazed Demon - Veteran` | 50 | Group Superior | 17 (Vehicle) | 978 |
| 40382 | Chime | `[TS] e479 - Shallaos - Chime - Normal` | 40 | Group Superior | 17 (Vehicle) | 1306 |
| 40434 | Reverberation | `[TS] e479 - Reverberation - Shallaos - Normal Boss` | 50 | Group Superior | 14 (RangedDPS) | 1306 |
| 40515 | Jump Location | `[TS] e479 - Jump Location - Shallaos - Normal Boss` | 50 | Group Superior | 14 (RangedDPS) | 219 |
| 40615 | Geyser | `[TS] e486 - Rayna - Geyser - Invis Unit` | 50 | Group Superior | 1 (Bruiser) | 1306 |
| 40884 | Prison Chime | `[TS] e479 - Prison Chime - Shallaos - Normal Boss` | 50 | Group Superior | 14 (RangedDPS) | 1306 |
| 41157 | Luminous Sanctuary Target | `[TS] e492 - Spirit-Mother Selene - Sanctuary Target` | 50 | Group Superior | 14 (RangedDPS) | 1132 |
| 41219 | Hammerfist Moldjaw | `[TS] Miniboss - e1366 - Hammerfist Moldjaw - Normal` | 40 | Group Superior | 17 (Vehicle) | 978 |
| 41220 | Hammerfist Moldjaw | `[TS] Miniboss - e1366 - Hammerfist Moldjaw - Veteran` | 50 | Group Superior | 17 (Vehicle) | 978 |
| 41335 | Elder Visage | `[TS] e492 - Selene - Elder Visage` | 1 | Group Superior | 14 (RangedDPS) | 1132 |
| 43372 | Void Elemental | `[TS] Miniboss - Khalee - Void Elemental - Normal` | 40 | Group Superior | 14 (RangedDPS) | 978 |
| 52378 | Chime | `[TS] Basepop - Chime - Normal` | 40 | Group Superior | 14 (RangedDPS) | 1306 |
| 57067 | Void Elemental | `[TS] Miniboss - Khalee - Void Elemental - Veteran` | 50 | Group Superior | 14 (RangedDPS) | 978 |
| 71125 | Chime | `[TS] e479 - Shallaos - Chime - Veteran` | 50 | Group Superior | 17 (Vehicle) | 1306 |
| 71126 | Chime | `[TS] Basepop - Chime - Veteran` | 50 | Group Superior | 14 (RangedDPS) | 1306 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 28580 | Zealous Battlemaiden | `[TS] Trash - Zealous Battlemaiden - Normal` | 40 | Group Grunt | 20 (Tank) | 1306 |
| 28585 | Zealous Battlemaiden | `[TS] Trash - Zealous Battlemaiden - Veteran` | 50 | Group Grunt | 20 (Tank) | 1306 |
| 28612 | Zealous Clawsister | `[TS] Trash - Zealous Clawsister - Normal` | 40 | Group Grunt | 10 (MeleeDPS) | 1306 |
| 28613 | Zealous Clawsister | `[TS] Trash - Zealous Clawsister - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 1306 |
| 28646 | Zealous Lifesinger | `[TS] Trash - Zealous Lifesinger - Normal` | 40 | Group Grunt | 4 (OffensiveHealer) | 1306 |
| 28647 | Zealous Lifesinger | `[TS] Trash - Zealous Lifesinger -  Veteran` | 50 | Group Grunt | 4 (OffensiveHealer) | 1306 |
| 28660 | Silent Predator | `[TS] Trash - Silent Predator - Normal` | 40 | Group Minion | 1 (Bruiser) | 1306 |
| 28661 | Silent Predator | `[TS] Trash - Silent Predator - Veteran` | 50 | Group Minion | 1 (Bruiser) | 1306 |
| 28665 | Lifeweaver Initiate | `[TS] Trash - Life-Weaver Initiate - Normal` | 40 | Group Minion | 1 (Bruiser) | 978 |
| 28666 | Lifeweaver Initiate | `[TS] Trash - Life-Weaver Initiate - Veteran` | 50 | Group Minion | 1 (Bruiser) | 978 |
| 28780 | Lifeweaver Warcaller | `[TS] Trash - Life-Weaver Warcaller - Normal` | 40 | Group Challenger | 1 (Bruiser) | 978 |
| 28781 | Lifeweaver Warcaller | `[TS] Trash - Life-Weaver Warcaller -  Veteran` | 50 | Group Challenger | 1 (Bruiser) | 978 |
| 28795 | Lifeweaver Soulbinder | `[TS] Trash - Life-Weaver Soulbinder - Normal` | 40 | Group Grunt | 8 (DefensiveHealer) | 978 |
| 28796 | Lifeweaver Soulbinder | `[TS] Trash - Life-Weaver Soulbinder - Veteran` | 50 | Group Grunt | 8 (DefensiveHealer) | 978 |
| 28800 | Slavering Terrorantula | `[D5] Group Minion - Spider - SotSM` | 50 | Group Minion | 19 (MeleeHeavy) | 537 |
| 28801 | Corrupted Terrorantula | `[TS] Trash - Corrupted Terrorantula - Normal` | 40 | Group Minion | 10 (MeleeDPS) | 978 |
| 28829 | Corrupted Terrorantula | `[TS] Trash - Corrupted Terrorantula - Veteran` | 50 | Group Minion | 10 (MeleeDPS) | 978 |
| 28844 | Stalking Terrorantula | `[D6] Group Standard - Spider - SotSM` | 50 | Group Grunt | 19 (MeleeHeavy) | 537 |
| 28848 | Rabid Terrorantula | `[D7] Group Champion - Spider - SotSM` | 50 | Group Challenger | 19 (MeleeHeavy) | 537 |
| 28878 | Moldwood Skurge Tactician | `[TS] Trash - Moldwood Skurge Tactician - Normal` | 40 | Group Grunt | 20 (Tank) | 978 |
| 28892 | Moldwood Skurge Tactician | `[TS] Trash - Moldwood Skurge Tactician - Veteran` | 50 | Group Grunt | 20 (Tank) | 978 |
| 28929 | Moldwood Skurge Slasher | `[TS] Trash - Moldwood Skurge Slasher - Normal` | 40 | Group Grunt | 10 (MeleeDPS) | 978 |
| 28930 | Moldwood Skurge Slasher | `[TS] Trash - Moldwood Skurge Slasher - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 978 |
| 29222 | Corrupted Elder Priestess{p:Corrupted Elder Priestesses} | `[TS] Trash - Corrupted Elder Priestess - Normal` | 40 | Group Challenger | 4 (OffensiveHealer) | 978 |
| 29223 | Corrupted Elder Priestess{p:Corrupted Elder Priestesses} | `[TS] Trash - Corrupted Elder Priestess - Veteran` | 50 | Group Challenger | 4 (OffensiveHealer) | 978 |
| 29248 | Corrupted Deathsting Swarmer | `[TS] Trash - Corrupted Deathsting Swarmer - Normal` | 40 | Group Minion | 10 (MeleeDPS) | 978 |
| 29249 | Corrupted Deathsting Swarmer | `[TS] Trash - Corrupted Deathsting Swarmer - Veteran` | 50 | Group Minion | 10 (MeleeDPS) | 978 |
| 29251 | Corrupted Deathsting Hive Defender | `[TS] Trash - Corrupted Deathsting Hive Defender - Normal` | 40 | Group Grunt | 1 (Bruiser) | 978 |
| 29252 | Corrupted Deathsting Hive Defender | `[TS] Trash - Corrupted Deathsting Hive Defender - Veteran` | 50 | Group Grunt | 1 (Bruiser) | 978 |
| 29266 | Corrupted Veteran Swordmaiden | `[TS] Trash - Corrupted Veteran Swordmaiden - Normal` | 40 | Group Challenger | 20 (Tank) | 978 |
| 29267 | Corrupted Veteran Swordmaiden | `[TS] Trash - Corrupted Veteran Swordmaiden - Veteran` | 50 | Group Challenger | 20 (Tank) | 978 |
| 29303 | Corrupted Deathbringer | `[TS] Trash - Corrupted Deathbringer - Normal` | 40 | Group Grunt | 10 (MeleeDPS) | 978 |
| 29304 | Corrupted Deathbringer | `[TS] Trash - Corrupted Deathbringer - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 978 |
| 29310 | Moldwood Mauler | `[TS] Trash - e627 - Moldwood Mauler - Normal` | 40 | Group Challenger | 1 (Bruiser) | 978 |
| 29311 | Moldwood Mauler | `[TS] Trash - e627 - Moldwood Mauler - Veteran` | 50 | Group Challenger | 1 (Bruiser) | 978 |
| 29804 | Moldwood Peep | `[TS] Normal - e497 - Moldwood Peep - D7 Shadow Peep` | 40 | Group Fodder | 10 (MeleeDPS) | 978 |
| 29805 | Moldwood Peep | `[TS] Trash - e497 - Moldwood Peep - Veteran` | 50 | Group Fodder | 10 (MeleeDPS) | 978 |
| 30208 | Moldwood Corruptor | `[TS] Normal - Moldwood Corruptor - D9 Corruptor` | 40 | Group Grunt | 1 (Bruiser) | 978 |
| 30209 | Moldwood Corruptor | `[TS] Trash - Moldwood Corruptor - Veteran` | 50 | Group Grunt | 1 (Bruiser) | 978 |
| 40393 | Moldwood Swarmling | `[TS] e483 - Skash - Moldwood Swarmling - Normal` | 40 | Group Fodder | 20 (Tank) | 978 |
| 40396 | Moldwood Swarmling | `[TS] e483 - Skash - Moldwood Swarmling - Veteran` | 50 | Group Fodder | 10 (MeleeDPS) | 978 |
| 40402 | Gaze of the Moldwood | `[TS] e483 - Skash - Gaze of the Moldwood - Normal` | 40 | Group Minion | 20 (Tank) | 978 |
| 40404 | Gaze of the Moldwood | `[TS] e483 - Skash - Gaze of the Moldwood - Veteran` | 50 | Group Minion | 20 (Tank) | 978 |
| 40436 | Moldwood Growth | `[TS] e483 - Moldwood Growth - Skash - Normal` | 40 | Group Minion | 20 (Tank) | 978 |
| 40943 | Lava Pool | `[TS] e486 - Rayna - Lava Pool Invis Unit` | 50 | Group Grunt | 10 (MeleeDPS) | 1306 |
| 41203 | Blighted Moldwood Crawler | `[TS] Trash - Blighted Moldwood Asura - Normal` | 40 | Group Minion | 1 (Bruiser) | 978 |
| 41204 | Blighted Moldwood Crawler | `[TS] Trash - Blighted Moldwood Asura - Veteran` | 50 | Group Minion | 1 (Bruiser) | 978 |
| 41214 | Corrupted Predator | `[TS] Trash - Corrupted Predator - Normal` | 40 | Group Minion | 1 (Bruiser) | 978 |
| 41215 | Corrupted Predator | `[TS] Trash - Corrupted Predator - Veteran` | 50 | Group Minion | 1 (Bruiser) | 978 |
| 41238 | Darkness Effigy | `[TS] e492 - Selene - Lightswitch Effigy - Normal` | 40 | Group Fodder | 10 (MeleeDPS) | 1306 |
| 41331 | Prison Shade | `[TS] e492 - Spiritmother Selene - Prison Shade - Normal` | 40 | Group Fodder | 10 (MeleeDPS) | 1306 |
| 41369 | Blight Bomb | `[TS] e480 - Ondu - Root Phase - Blight Bomb Unit` | 40 | Group Grunt | 10 (MeleeDPS) | 978 |
| 43138 | Moldwood Gorger | `[TS] Trash - e497 - Moldwood Gorger - Normal` | 40 | Group Challenger | 20 (Tank) | 978 |
| 43139 | Moldwood Gorger | `[TS] Trash - e497 - Moldwood Gorger - Veteran` | 50 | Group Challenger | 20 (Tank) | 978 |
| 52372 | Spirit of a Torine Sister{p:Spirits of Torine Sisters} | `[TS] e505 - Torine Spirit ` | 50 | Group Grunt | 20 (Tank) | 219 |
| 52539 | Torine Prisoner | `[TS] e1504 - Torine Prisoner` | 50 | Group Grunt | 20 (Tank) | 219 |
| 56936 | Darkness Effigy | `[TS] e492 - Selene - Lightswitch Effigy - Veteran` | 50 | Group Minion | 10 (MeleeDPS) | 1306 |
| 57007 | Blighted Moldwood Peep | `[TS] Trash - Blighted Moldwood Peep - Veteran` | 50 | Group Fodder | 10 (MeleeDPS) | 978 |
| 70950 | Moldwood Growth | `[TS] e483 - Moldwood Growth - Skash - Veteran` | 50 | Group Minion | 20 (Tank) | 978 |
| 70969 | Blight Bomb | `[TS] e480 - Ondu - Root Phase - Blight Bomb Unit - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 978 |
| 72187 | Darkness Effigy | `[TS] e492 - Selene - Blackout Effigy - Veteran` | 50 | Group Minion | 10 (MeleeDPS) | 1306 |
| 72983 | Corrupted Deathbringer | `[TS] Holdout - Corrupted Deathbringer - Normal - No XP` | 40 | Group Grunt | 10 (MeleeDPS) | 978 |
| 72984 | Corrupted Elder Priestess{p:Corrupted Elder Priestesses} | `[TS] Holdout - Corrupted Elder Priestess - Normal - No XP` | 40 | Group Challenger | 4 (OffensiveHealer) | 978 |
| 72985 | Corrupted Veteran Swordmaiden | `[TS] Holdout - Corrupted Veteran Swordmaiden - Normal - No XP` | 40 | Group Challenger | 20 (Tank) | 978 |
| 72986 | Blighted Moldwood Crawler | `[TS] Holdout - Blighted Moldwood Asura - Normal - No XP` | 40 | Group Minion | 1 (Bruiser) | 978 |
| 72987 | Moldwood Skurge Tactician | `[TS] Holdout - Moldwood Skurge Tactician - Normal - No XP` | 40 | Group Grunt | 20 (Tank) | 978 |
| 72988 | Moldwood Mauler | `[TS] Holdout - e627 - Moldwood Mauler - Normal - No XP` | 40 | Group Challenger | 1 (Bruiser) | 978 |
| 72989 | Corrupted Deathsting Hive Defender | `[TS] Holdout - Corrupted Deathsting Hive Defender - Normal - No XP` | 40 | Group Grunt | 1 (Bruiser) | 978 |
| 72990 | Moldwood Skurge Slasher | `[TS] Holdout - Moldwood Skurge Slasher - Normal - No XP` | 40 | Group Grunt | 10 (MeleeDPS) | 978 |
| 72992 | Moldwood Corruptor | `[TS] Holdout - Normal - Moldwood Corruptor - D9 Corruptor - No XP` | 40 | Group Grunt | 1 (Bruiser) | 978 |
| 72993 | Moldwood Skurge Tactician | `[TS] Holdout - Moldwood Skurge Tactician - Veteran - No XP` | 50 | Group Grunt | 20 (Tank) | 978 |
| 72994 | Moldwood Skurge Slasher | `[TS] Holdout - Moldwood Skurge Slasher - Veteran - No XP` | 50 | Group Grunt | 10 (MeleeDPS) | 978 |
| 72995 | Corrupted Deathbringer | `[TS] Holdout - Corrupted Deathbringer - Veteran - No XP` | 50 | Group Grunt | 10 (MeleeDPS) | 978 |
| 72996 | Blighted Moldwood Crawler | `[TS] Holdout - Blighted Moldwood Asura - Veteran - No XP` | 50 | Group Minion | 1 (Bruiser) | 978 |
| 72997 | Corrupted Elder Priestess{p:Corrupted Elder Priestesses} | `[TS] Holdout - Corrupted Elder Priestess - Veteran - No XP` | 50 | Group Challenger | 4 (OffensiveHealer) | 978 |
| 72998 | Corrupted Veteran Swordmaiden | `[TS] Holdout - Corrupted Veteran Swordmaiden - Veteran - No XP` | 50 | Group Challenger | 20 (Tank) | 978 |
| 72999 | Moldwood Mauler | `[TS] Holdout - e627 - Moldwood Mauler - Veteran - No XP` | 50 | Group Challenger | 1 (Bruiser) | 978 |
| 73000 | Corrupted Deathsting Hive Defender | `[TS] Holdout - Corrupted Deathsting Hive Defender - Veteran - No XP` | 50 | Group Grunt | 1 (Bruiser) | 978 |
| 73001 | Moldwood Corruptor | `[TS] Holdout - Moldwood Corruptor - Veteran - No XP` | 50 | Group Grunt | 1 (Bruiser) | 978 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 28378 | Devana the Swordmaiden | `Devana the Swordmaiden - D3 - Unarmed - Placeholder Quest NPC Spawn` | 35-37 | Challenger | 21 (Tank) | 963 |
| 28459 | Torine Spirit-Relic Holder | `[TS] e482 - Torine Spirit-Relic Holder` | 1 |  | 29 (Townie) | 219 |
| 28630 | Torine Spirit-Relic | `[TS] e166 - Torine Spirit-Relic - Phase Transition` | 1 |  | 29 (Townie) | 219 |
| 28638 | Spirit-Relic of Body | `[TS] e481 - Spirit-Relic of Body - Pell` | 1 |  | 29 (Townie) | 219 |
| 28643 | Spirit-Relic of Spirit | `[TS] e481 - Spirit-Relic of Spirit - Strain` | 1 |  | 29 (Townie) | 219 |
| 28644 | Spirit-Relic of Mind | `[TS] e481 - Spirit-Relic of Mind - Temple` | 1 |  | 29 (Townie) | 219 |
| 28652 | Spirit-Relic of Blood | `[TS] e481 - Spirit-Relic of Blood - Zealot` | 1 |  | 29 (Townie) | 219 |
| 29894 | Vine-Covered Door | `[TS] Trash - e661 - Vine-Covered Door - Sanctum Door` | 1 |  | 29 (Townie) | 219 |
| 30206 | Moldwood Germination Pod | `[TS] Trash - e497 - Moldwood Germination Pod` | 50 |  | 29 (Townie) | 219 |
| 39856 | Torine Route Door | `[TS] e166 - Torine Route Door` | 1 |  | 29 (Townie) | 219 |
| 40399 | Moldwood Strain Spawner | `[TS] e483 - Skash - Moldwood Strain Spawner - Boss` | 50 |  | 29 (Townie) | 219 |
| 40702 | Back Wall Spawner | `[TS] e486 - Rayna - Molten Wave - Spawner Unit` | 50 |  | 29 (Townie) | 1306 |
| 40955 | Rayna Darkspeaker | `[TS] e486 - Rayna - Tidal Wave - Invis Unit - Spawner Inner` | 50 |  | 29 (Townie) | 682 |
| 40957 | Rayna Darkspeaker | `[TS] e486 - Rayna - Tidal Wave - Inner Invis Unit - Mover` | 50 | Group Grunt | 29 (Townie) | 682 |
| 41148 | Leave the Sanctuary of the Swordmaiden | `[TS] e166 - Leave the Sanctuary of the Swordmaiden - Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 41754 | Corruption Pool | `[TS] e480 - Ondu - Corruption Pool Invis Unit` | 50 | Fodder | 29 (Townie) | 682 |
| 42030 | Primal Pool | `[TS] e480 - Primal Pool - Ondu` | 1 |  | 29 (Townie) | 219 |
| 42404 | Sanctum Bridge | `[TS] e482 - Sanctum Bridge` | 1 |  | 29 (Townie) | 219 |
| 42486 | Totem of Life{p:Totems of Life} | `[TS] e480 - Ondu - Heal Totem` | 40 |  | 29 (Townie) | 978 |
| 42495 | Totem of Resilience{p:Totems of Resilience} | `[TS] e480 - Ondu - Resistance Totem` | 40 |  | 29 (Townie) | 978 |
| 42497 | Totem of Fury{p:Totems of Fury} | `[TS] e480 - Ondu - Fury Totem` | 40 |  | 29 (Townie) | 978 |
| 42635 | Totem Pedestal | `[TS] e480 - Ondu - Back Left Totem Pedestal` | 50 | Group Grunt | 29 (Townie) | 682 |
| 42636 | Totem Pedestal | `[TS] e480 - Ondu - Back Right Totem Pedestal` | 50 | Group Grunt | 29 (Townie) | 682 |
| 42637 | Totem Pedestal | `[TS] e480 - Ondu - Front Left Totem Pedestal` | 50 | Group Grunt | 29 (Townie) | 682 |
| 42638 | Totem Pedestal | `[TS] e480 - Ondu - Front Right Totem Pedestal` | 50 | Group Grunt | 29 (Townie) | 682 |
| 42801 | Teleportation Pad | `[TS] e166 - Teleportation Pad - Strain Wing` | 1 |  | 29 (Townie) | 219 |
| 42803 | Teleportation Pad | `[TS] e166 - Teleportation Pad - Pell Wing` | 1 |  | 29 (Townie) | 219 |
| 42804 | Teleportation Pad | `[TS] e166 - Teleportation Pad - Temple Wing` | 1 |  | 29 (Townie) | 219 |
| 43171 | Lifeweaver Tech Cluster | `[TS] e496 - Life-Weaver Tech Cluster` | 1 |  | 29 (Townie) | 219 |
| 43173 | Torine Totem of Flame{p:Torine Totems of Flame} | `[TS] e499 - Torine Totem of Flame` | 50 | Group Superior | 29 (Townie) | 219 |
| 43233 | Plague Splatter | `[TS] e480 - Ondu - Plague Splatter Invis Unit` | 50 |  | 29 (Townie) | 682 |
| 43311 | Blight Bomb Spawner | `[TS] Ondu - Blight Bomb Spawner - Invis Unit` | 50 | Group Grunt | 29 (Townie) | 978 |
| 43445 | Blight Bomb Tether | `[TS] Ondu - Blight Bomb Tether - Invis Unit` | 50 | Group Grunt | 29 (Townie) | 978 |
| 43493 | Blighted Moldwood Peep | `[TS] Trash - Blighted Moldwood Peep - Summon - Normal` | 40 | Minion | 10 (MeleeDPS) | 978 |
| 43822 | Bramble Trap | `[TS] Miniboss - Life Elemental - Bramble Trap` | 1-99 | Fodder | 1 (Bruiser) | 978 |
| 43944 | Inner Sanctum Lights | `[TS] e492 - Inner Sanctum Lights` | 1 |  | 29 (Townie) | 219 |
| 43946 | Corrupted Spiderling | `[TS] Normal - Corrupted Spiderling - D4 Spider - Summoned` | 40 | Challenger | 10 (MeleeDPS) | 978 |
| 44332 | Generic Boss Door - Dungeons/Raids | `[TS] e8675309 - Generic Boss Door - Dungeons/Raids - Attach Script to Demographic not Crea` | 1 |  | 29 (Townie) | 219 |
| 44785 | Invisible Proxy Unit | `[TS] e497 - Invisible Proxy Unit` | 1 |  | 29 (Townie) | 219 |
| 47283 | Spiritmother Selene's Echo | `[TS] Dominion Spiritmother Selene Hologram  - Flavor` | 50 | Group Prime | 25 (Townie) | 219 |
| 47284 | Spiritmother Selene's Echo | `[TS] Exile Spiritmother Selene Hologram - Flavor` | 50 | Group Prime | 25 (Townie) | 219 |
| 47699 | Corrupted Swordmaiden | `Corrupted Swordmaiden - Cinematic - MB` | 38-42 | Challenger | 21 (Tank) | 978 |
| 48009 | Invisible Cube | `e494 - Datascape - WDB - Invisible Cube` | 1 |  | 1 (Bruiser) | 1132 |
| 48490 | Power Up Station Block | `e494 - Datascape - WDB - Power Up Station Block` | 50 |  | 1 (Bruiser) | 1132 |
| 48494 | Enhancement Port | `e494 - Datascape - WDB - Power Up Station` | 50 |  | 1 (Bruiser) | 1132 |
| 48819 | Barrage Invisible Unit | `e494 - Datascape - WDB - Barrage Invisible Unit` | 50 | Raid Prime (20 Man) | 1 (Bruiser) | 219 |
| 48864 | Caretaker | `e494 - Datascape - WDB - Caretaker` | 50 | Raid Prime (20 Man) | 1 (Bruiser) | 1132 |
| 48868 | Big Red Button | `e494 - Datascape - WDB - Big Red Button` | 1 |  | 29 (Townie) | 219 |
| 48985 | Laser Mover | `e494 - Datascape - WDB - Laser Mover` | 1 |  | 29 (Townie) | 682 |
| 49128 | Invisible Spotlight Unit | `e494 - Datascape - WDB - Invisible Spotlight Unit` | 50 | Raid Fodder (20 Man) | 1 (Bruiser) | 219 |
| 50351 | Exit Cube | `e494 - Datascape - WDB - Bridge Cube` | 1 |  | 1 (Bruiser) | 0 |
| 52039 | Unspoiled Flower | `[TS] e480 - Ondu - Vignette - Flower` | 50 | Fodder | 29 (Townie) | 219 |
| 52341 | Decoy Splorg | `[TS] e627 - Decoy Splorg` | 1 | Fodder | 29 (Townie) | 1166 |
| 52406 | Strain Peep | `[TS] e479 - Shallaos Intro - Flavor Strain Peep` | 1 | Fodder | 29 (Townie) | 978 |
| 52411 | Enter the Sanctuary of the Swordmaiden | `[TS] e166 - Enter the Sanctuary of the Swordmaiden - Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 52412 | Exit the Sanctuary of the Swordmaiden | `[TS] e166 - Exit the Sanctuary of the Swordmaiden - Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 56813 | Totem of Life | `[TS] e480 - Ondu - Totem of Life - Veteran` | 50 | Superior | 29 (Townie) | 978 |
| 56814 | Totem of Resilience | `[TS] e480 - Ondu - Totem of Resilence - Veteran` | 50 | Superior | 29 (Townie) | 978 |
| 56815 | Totem of Fury | `[TS] e480 - Ondu - Totem of Fury - Veteran` | 50 | Superior | 29 (Townie) | 978 |
| 58544 | Datastream | `[DS] e494 - Jump Pad for Room` | 1 |  | 29 (Townie) | 219 |
| 60333 | MY LEGS! | `JRNL - SotSM- 1 - MY LEGS!` | 1 |  | 29 (Townie) | 219 |
| 60362 | Corruption in Hive-Mind Insects: A Hypothesis | `JRNL - SotSM- 1 - Corruption in Hive-Mind Insects` | 1 |  | 29 (Townie) | 219 |
| 60363 | Darkspeaker Diary | `JRNL - SotSM- 1 - Darkspear Diary` | 1 |  | 29 (Townie) | 219 |
| 60364 | I'm Being Watched | `JRNL - SotSM- 1 - I'm Being Watched` | 1 |  | 29 (Townie) | 219 |
| 60365 | Hunting the Ravager | `JRNL - SotSM- 1 - Hunting the Ravager` | 1 |  | 29 (Townie) | 219 |
| 60366 | Song of the Lifeweavers | `JRNL - SotSM- 1 - Song of the Life-Weavers` | 1 |  | 29 (Townie) | 219 |
| 68324 | Subverted Swordmaiden | `WS0 - Corrupted Swordmaiden - D4 - PWM` | 50 | Challenger | 21 (Tank) | 978 |
| 70947 | Soul Spore | `[TS] e497 - Spirit Bomb 1 - Activatable Unit` | 1 |  | 29 (Townie) | 219 |
| 70958 | Soul Spore | `[TS] e497 - Spirit Bomb 1 - Passing Unit` | 50 | Fodder | 29 (Townie) | 219 |
| 71112 | Teleporter | `[TS] e166 - Wing 02 - Spirit-Mother Selene's Echo Teleporter - ` | 50 |  | 29 (Townie) | 219 |
| 71113 | Teleporter | `[TS] e166 - Wing 03 - Spirit-Mother Selene's Echo Teleporter - ` | 50 |  | 29 (Townie) | 219 |
| 71114 | Teleporter | `[TS] e166 - Wing 04 - Spirit-Mother Selene's Echo Teleporter - ` | 50 |  | 20 (Tank) | 219 |
| 75388 | Invisible Spotlight Unit | `e494 - Datascape - WDB - Invisible Spotlight Unit` | 50 |  | 1 (Bruiser) | 219 |
| 75736 | Soulfrost Canister | `[CBC] e5319 - Soulfrost Canister` | 50 |  | 29 (Townie) | 219 |

## Rewards and medals

- Launch: bronze = all optionals; silver = within 75 minutes; gold = plus all
  challenges and no deaths (reference, [W]). Points era: bosses 400, optionals
  300, challenges 300, timer bonus 2200 (60 minutes), Kill Enemies 2000 (derived).
  Drop 4 (Feb 2015) introduced medal points (reference,
  https://web.archive.org/web/20150316193131/https://forums.wildstar-online.com/forums/index.php?/topic/121661-game-update-03-feb-2015-the-protogames-initiative/).
- Achievements: the five challenges above, Completionist title "Of the Sisterhood"
  (reference, [ACH]); Catcher in the Blight, Scatter the Swarm, Silence is Golden
  (reference, https://wildstaronline-archive.fandom.com/wiki/Catcher_in_the_Blight).
  Achievement category 169 (derived).
- Loot named: Moonblade of the Spirit Mother, Spiritmother Selene's Heart
  (reference, https://wildstar.fandom.com/wiki/Patch_03/03/2015,
  https://wildstar.fandom.com/wiki/Patch_11/04/2015).

## Implementation status (2026-10-12)

Built to **Level 2** (`docs/research/2026-10-12-sanctuary.md`; data and
generator: `sanctuary-of-the-swordmaiden.json`, `tools/research/sanctuary.py`; the
choices: `docs/design/designed-values.md`, "Sanctuary of the Swordmaiden").

| Part | Built as |
|---|---|
| Entry and exit | portal 52411 (Wilderrun) and `!instance enter 1271 [veteran]`; exit portal 41148 beside Selene's spot; no lockout (reference) |
| Event 166 | `public_event_dungeons.json`: sequence 479 -> the wings (480, 483, 486, relics 481) -> 482 -> 655 (the ritual) -> 492; optionals credited by kills and activations; medals by points (thresholds 9400 / 11600 / 14300, guess: bronze bosses + optionals + Kill Enemies, silver + the 60-minute timer bonus, gold + the nine challenges with points) |
| The tracker | objectives show as the group reaches them (`reveal`): on entry Shallaos, the timer bonus, Deathless and Free the Spirits (505); the wing optionals by zone, two by distance; the wing prompts (613-615) with the relic objective; each boss's challenge with its boss, 2211 with placing the relics, 2212 with the ritual (guess, `docs/design/designed-values.md`, "Revealing per instance") |
| Shallaos | 75/50/25% shrine phases (immune, Sonic Barrier, Reverberation cones, an Echo that detonates the chimes unless interrupted), roaming chimes with Resonance (challenge 2383), cleave; interrupt armor 3 |
| Ondu | Plague Smash, Plague Splatter clover (challenge 2385), root phases at 66% / 33% with one Radiating player and walking Blight Bombs; veteran totems of Life, Fury and Resilience |
| Skash | Tentacle Wrath, 16 s Heartseeker (challenge 2386), Swarm, Siphon eggs that hatch Gazes with Death Gaze; veteran Revolver below 30%; the prisoner and challenge 1504 |
| Rayna | Flame Leash, Raging Lava, lava pools (1 / 3 on veteran), Molten Waves at 64% / 37% (30% veteran) with the geysers and the wall phases (challenge 2384) |
| Selene | Ripple, Hack and Slash, Whirlwind, Shadow Meld with the dark and the light zones, Effigies and "Lights Out!" (challenge 2387), Shade Prison, Blackout; Moment of Opportunity 42494 |
| Minibosses | 7 kits with their objectives (493, 494, 500, 504, 629, 639, 1366) |
| Trash | 28 kits plus 9 Spiritual Revival copies, interrupt armor from the guides, optional-objective creatures added to reach the counts |
| Spiritual Revival | event 202: the Echo, four waves, the buffs, the totems; challenge 2212; Selene arrives when it ends |
| Challenges | 1504 Skash's prisoner, 1506 deaths, 2211 a fall, 2212 the Echo, 2383 Resonance, 2384 Molten Wave, 2385 Splatter, 2386 Heartseeker, 2387 Lights Out!; timer bonus 3204 |

Not built (labelled in the data, filed as enhancement issues): the Reloaded
"one wing less" run, the decoy splorg of objective 627, the Phonic Concordance pull and Shallaos' targeting by
Resonance, per-spell interrupt armor (Tentacle Wrath), the Torine Route Door, the
hub's air orbs, and any position that is not an anchor of the tables (rings and
lines in the areas are guesses).

## Open questions

1. The instance start anchor and the hub geometry (air orbs, platforms).
2. How the excluded wing is chosen (random per run after Reloaded?).
3. Which relic goes with which wing (objective 481 lists four relic creatures:
   28638 Body, 28643 Spirit, 28652 Blood, 28644 Mind).
4. Trash placement in every wing; Spiritual Revival wave spawn points.
5. Veteran HP and timings for all bosses.

## Appendix: other derived abilities


#### Minibosses

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Explosion | 35788 | TD792 (circle r5) | cast 1.5s | dmg magic 0.3N/2/1.2V, Knockdown 1s, ->s63483 | `Miniboss - Fire Elemental - Flamespawn - Explosion` | derived |
| Ravage | 43087 | TD3617+5 (circle r5 x6) | cast 0.6s, chan 3s | dmg phys 1.5/2/4, Knockdown 3s, npc delay 1500ms | `Miniboss - e639 - (N) Strain Ravager - Ravage` | derived |
| Strain Overgrowth | 43088 |   | cast 2s | ->s43089, npc delay 2500ms | `Miniboss - e639 - (N/V) Strain Ravager - Strain Overgrowth` | derived |
| Strain Overgrowth | 43089 | TD2519 (circle r2) | cast 2s | ->s43090 | `Miniboss - e639 - (N/V) Strain Ravager - Strain Overgrowth - Single Target` | derived |
| Strain Overgrowth | 43090 | TD2518 (circle r2) |  | dmg tech 2, ->s43862 | `Miniboss - e639 - (N/V) Strain Ravager - Strain Overgrowth - Proxy` | derived |
| Encore | 43226 | TD3639+1 (cone 8l 120deg; cone 8l 45deg) | cast 0.8s | dmg phys 1.75N/3N/2V/3V, ->s42987, npc delay 1500ms, ->s63795, ->s63793, ->s63792 | `Miniboss - Dareia - Wicked Slash - Encore` | derived |
| Immoral Collusion | 43251 |   | cast 2.5s | summon c43372, absorb, summon c57067, InterruptArmor=-1 | `Miniboss - Khalee - Immoral Collusion - Summon Elemental - Base` | derived |
| Desecrating Eruptions | 43255 |   | cast 5s | ->s43700 | `Miniboss - Khalee - Void Elemental - Desecrating Eruptions - Base` | derived |
| Call of Darkness | 43310 |   | cast 7s, chan 7s | summon c43493, summon c57007 | `Miniboss - e639 - (N/V) Strain Ravager -  Call of Darkness` | derived |
| Swipe | 43327 | TD3664 (cone 17.5l 120deg) |  | dmg phys 1N/1.75V | `Miniboss - e639 - (N/V) Strain Ravager - Auto-Attack #1` | derived |
| Swipe | 43328 | TD3664 (cone 17.5l 120deg) |  | dmg phys 1N/1.75V | `Miniboss - e639 - (N/V) Strain Ravager - Auto-Attack #2` | derived |
| Mesmerize | 43430 | TD3682 (circle r30) | cast 3s | dmg magic 1, npc delay 500ms, ->s43432 | `Miniboss - Strain Mauler - Mesmerize - Base n` | derived |
| Mesmerize | 43432 |   |  | Stun 5s | `Miniboss- Strain Mauler - Mesmerize - Proxy CC` | derived |
| Foul Scourge | 43440 |   | cast 3.5s | ->s43444 | `Miniboss - Strain Mauler - Foul Scourge - Base n` | derived |
| Foul Scourge | 43444 | TD3684 (circle r3) | cast 1s | dmg magic 1.5 | `Miniboss - Strain Mauler - Foul Scourge - Proxy 1` | derived |
| Foul Scourge | 43445 | TD3684 (circle r3) | cast 1s | dmg magic 1.2 | `Miniboss - Strain Mauler - Foul Scourge - Proxy 2` | derived |
| Foul Scourge | 43446 | TD3684 (circle r3) | cast 1s | dmg magic 1.2 | `Miniboss - Strain Mauler - Foul Scourge - Proxy 3` | derived |
| Foul Scourge | 43447 | TD3684 (circle r3) | cast 1s | dmg magic 1.2 | `Miniboss - Strain Mauler - Foul Scourge - Proxy 4` | derived |
| Foul Scourge | 43448 | TD3684 (circle r3) | cast 1s | dmg magic 1.2 | `Miniboss - Strain Mauler - Foul Scourge - Proxy 5` | derived |
| Restoration | 43483 |   |  | ->s43567 | `Miniboss - Life Elemental - Restoration - Base n` | derived |
| Withering Shout | 43484 | TD3720 (circle r35) | cast 1s | ->s43485, npc delay 1000ms, ->s63457 | `Miniboss - Life Elemental - Withering Shout - Base n` | derived |
| Withered | 43485 |   |  | Snare 20s, prop163=0.5 | `Miniboss - Life Elemental - Withering Shout - Withered - Proxy` | derived |
| Life Tap | 43486 |   |  |  | `Miniboss - Life Elemental - Life Tap - Auto-Attack #1` | derived |
| Life Tap | 43487 |   |  |  | `Miniboss - Life Elemental - Life Tap - Auto-Attack #2` | derived |
| Taste of Death | 43488 | TD3709+1 (circle r35 x2) | chan 8s | ->s43541 | `Miniboss - Life Elemental - Taste of Death - Base n` | derived |
| Nature's Fury | 43489 | TD3719 (circle r10) | cast 2s | ->s53953, ->s43549, npc delay 2000ms | `Miniboss - Life Elemental - Nature's Fury - Base n` | derived |
| Burning Rage | 43490 |   | chan 5.5s | ->s43491, npc delay 1000ms | `Miniboss - Fire Elemental - Burning Rage - Base n` | derived |
| Burning Rage | 43491 | TD3711 (circle r3) | cast 0.5s | ->s43492 | `Miniboss - Fire Elemental - Burning Rage - Proxy` | derived |
| Burning Rage | 43492 | TD3712 (circle r3) |  | dmg magic 2N/2.8V, ->s63483 | `Miniboss - Fire Elemental - Burning Rage -  AE Proxy` | derived |
| Eruption | 43493 | TD3715 (circle r25) |  | dmg magic 0.9N/1.75V, npc delay 1000ms, ->s63483, ->s63492 | `Miniboss - Fire Elemental - Eruption - Base n` | derived |
| Conjure Flames | 43494 |   | cast 2s, chan 10s | summon c32199 | `Miniboss - Fire Elemental - Conjure Flames - Base n` | derived |
| Encage | 43539 |   |  | Stun 7s, Root 7s, forced move | `Miniboss - Life Elemental - Bramble Trap - Encage - Base n` | derived |
| Taste of Death | 43541 |   | chan 0.501s |  | `Miniboss - Life Elemental - Taste of Death - Proxy` | derived |
| Nature's Fury | 43549 |   |  | summon c43822 | `Miniboss - Life Elemental - Nature's Fury - Proxy` | derived |
| Restoration | 43567 |   | chan 1s | heal | `Miniboss - Life Elemental - Loot Spell - Restoration - Base n` | derived |
| Desecrating Eruption | 43700 | TD3645 (circle r3) | cast 0.8s | dmg magic 1N/1.5V | `Miniboss - Khalee - Void Elemental - Desecrating Eruption - Proxy 1` | derived |
| Desecrating Eruption | 43701 | TD3645 (circle r3) | cast 0.8s | dmg magic 1N/1.5V | `Miniboss - Khalee - Void Elemental - Desecrating Eruption - Proxy 2` | derived |
| Desecrating Eruption | 43702 | TD3645 (circle r3) | cast 0.8s | dmg magic 1N/1.5V | `Miniboss - Khalee - Void Elemental - Desecrating Eruption - Proxy 3` | derived |
| Desecrating Eruption | 43703 | TD3645 (circle r3) | cast 0.8s | dmg magic 1N/1.5V | `Miniboss - Khalee - Void Elemental - Desecrating Eruption - Proxy 4` | derived |
| Desecrating Eruption | 43704 | TD3645 (circle r3) | cast 0.8s | dmg magic 1N/1.5V | `Miniboss - Khalee - Void Elemental - Desecrating Eruption - Proxy 5` | derived |
| Strain Overgrowth | 43862 |   |  | Stun 4s | `Miniboss - e639 - (N/V) Strain Ravager - Strain Overgrowth - Stun Proxy` | derived |
| Deathbinding Bolt | 53527 |   | cast 0.566s | dmg magic 1N/1.75V | `Miniboss - Khalee - Deathbinding Bolt - Base` | derived |
| Nature's Fury | 53953 |   |  | Knockback 0.8s, Knockdown 1.5s | `Miniboss - Life Elemental - Nature's Fury - CC Proxy` | derived |
| Splorged! | 54408 |   |  | Vulnerability 10s, proc | `Miniboss - e627 - Strain Mauler MoO - 8s` | derived |
| Ravage | 63421 | TD3617+5 (circle r5 x6) | cast 3.6s, chan 3s | npc delay 2000ms | `Miniboss - e639 - (V) Strain Ravager - Ravage` | derived |
| Immobilizing Corruption | 63422 |   |  | Hold 5s, Knockback | `Miniboss - e639 - (V) Strain Ravager - Ravage - Immobilize` | derived |
| Strain Overgrowth | 63429 | TD9540 (circle r4) | cast 1.5s, chan 30s | dmg magic 0.3N/0.5V | `Miniboss - e639 - (V) Ravager - Strain Overgrowth Field` | derived |
| Exposed Flesh | 63483 |   | chan 10s | DmgTakenPhys=1.03, DmgTakenTech=1.03, DmgTakenMagic=1.03 | `Miniboss - Fire Elemental - Debuff` | derived |
| Consuming Flames | 63486 |   | cast 1s, chan 5.5s | dmg magic DoT 1N/1.25V | `Miniboss - Fire Elemental - Tank DOT` | derived |
| Exposed Flesh | 63490 |   | chan 10s |  | `Miniboss - Fire Elemental - Tank DOT (Target Select)` | derived |
| Eruption | 63492 | TD9593 (ring 25-60) | chan 10s | summon c32199 | `Miniboss - Fire Elemental - Eruption (Donut)` | derived |
| Void Blast | 63569 |   | cast 0.16s | dmg phys 1N/1.25V | `Miniboss - Khalee - Void Elemental - Void Blast - Base` | derived |
| Well of Life | 63585 | TD3644 (circle r10) | cast 2.5s | ->s63747, npc delay 1000ms, forced move, ->s63588 | `Miniboss - Khalee - Well of Life - Base` | derived |
| Tainted Radiance | 63588 | TD15300 (circle r30) | cast 0.25s | dmg magic 1.5N/2V, Blind 5s | `Miniboss - Khalee - Tainted Radiance - Base` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 0 | 63599 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 0` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 0 | 63600 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 0` | derived |
| Blades | 63602 |   |  | ->s63600, ->s63618, ->s63620, ->s63624 | `Miniboss - e493 - Edgesmith - Blades - Proxy Variant 1` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 45 | 63607 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 45` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 90 | 63608 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 90` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 135 | 63609 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 135` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 180 | 63610 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 180` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 225 | 63611 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 225` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 270 | 63612 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 270` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 315 | 63613 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 315` | derived |
| Blade Dance | 63616 |   | chan 10s | dmg phys 1N/1.5V | `Miniboss - e493 - Edgesmith - Blades - Target Effects` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 45 | 63617 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 45` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 90 | 63618 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 90` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 135 | 63619 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 135` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 180 | 63620 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 180` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 225 | 63621 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 225` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 270 | 63624 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 270` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 315 | 63625 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 315` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 22 | 63629 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 22` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 67 | 63630 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 67` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 112 | 63631 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 112` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 157 | 63634 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 157` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 202 | 63635 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 202` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 247 | 63636 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 247` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 292 | 63637 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 292` | derived |
| [TS] e493 - Edgesmith - Blades - Move Angle 337 | 63638 |   | chan 10s | forced move | `Miniboss - e493 - Edgesmith - Blades - Move Angle 337` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 22 | 63639 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 22` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 67 | 63640 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 67` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 112 | 63641 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 112` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 157 | 63642 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 157` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 202 | 63644 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 202` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 247 | 63645 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 247` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 292 | 63646 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 292` | derived |
| [TS] e493 - Edgesmith - Blades - Aura 337 | 63647 | TD9617 (circle r2) | chan 2s | ->s63616 | `Miniboss - e493 - Edgesmith - Blades - Aura 337` | derived |
| [TS] e493 - Edgesmith - Blades - Proxy Variant 2 | 63648 |   |  | ->s63617, ->s63619, ->s63621, ->s63625 | `Miniboss - e493 - Edgesmith - Blades - Proxy Variant 2` | derived |
| Blade Dance | 63649 |   | chan 25s | ->s63602 | `Miniboss - e493 - Edgesmith - Blades - Base` | derived |
| [TS] e493 - Edgesmith - Blades - Proxy Variant 3 | 63656 |   |  | ->s63639, ->s63641, ->s63644, ->s63646 | `Miniboss - e493 - Edgesmith - Blades - Proxy Variant 3` | derived |
| [TS] e493 - Edgesmith - Blades - Proxy Variant 4 | 63657 |   |  | ->s63640, ->s63642, ->s63645, ->s63647 | `Miniboss - e493 - Edgesmith - Blades - Proxy Variant 4` | derived |
| [TS] e493 - Edgesmith - Blades - IA | 63665 |   |  | InterruptArmor=4, prop46=0 | `Miniboss - e493 - Edgesmith - Blades - IA` | derived |
| [TS] e493 - Edgesmith - Blades - IA | 63666 |   |  |  | `Miniboss - e493 - Edgesmith - Blades - Remove IA` | derived |
| Well of Life | 63747 | TD7680 (circle r10) | cast 2.5s, chan 9s | ->s63748 | `Miniboss - Khalee - Well of Life - Channel Proxy` | derived |
| Well of Life | 63748 |   |  |  | `Miniboss - Khalee - Well of Life - Transference Proxy` | derived |
| Datastream | 66601 |   |  | forced move | `e494 - [DS] Scaretaker - Jump Pad` | derived |
| Elemental Bolt | 70251 |   |  | dmg magic 1N/1.6V | `Miniboss - Fire Elemental - Ranged Auto-Attack #1` | derived |
| Elemental Missile | 70252 |   |  | dmg magic 1N/1.6V | `Miniboss - Fire Elemental - Ranged Auto-Attack #2` | derived |
| Swing | 70253 |   |  | dmg phys 1N/1.6V | `Miniboss - Fire Elemental - Melee Auto-Attack #1` | derived |
| Swipe | 70254 |   |  | dmg phys 1N/1.6V | `Miniboss - Fire Elemental - Melee Auto-Attack #1` | derived |
| Well of Life | 74963 |   |  | ->s43244 | `Miniboss - Khalee - Well of Life - Find Random Target - Normal` | derived |
| Slice | 80195 |   |  | dmg phys 2V/0.96N | `Miniboss - Dareia - Auto-Attack #1` | derived |
| Slash | 80196 |   |  | dmg phys 2V/0.96N | `Miniboss - Dareia - Auto-Attack #2` | derived |
| Desecrating Eruptions | 81652 |   | cast 5s | ->s43700 | `Miniboss - Khalee - Void Elemental Normal - Desecrating Eruptions - Base` | derived |
| Void Destruction | 81653 |   |  | dmg phys 2 | `Miniboss - Khalee - Void Elemental Normal - Despawn Self` | derived |

#### Trash

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Swipe | 1657 |   |  | dmg phys 1N/1.75V | `Trash - Pell - 1H Sword - Auto-Attack #1` | derived |
| Swipe | 1658 |   |  | dmg phys 1N/1.75V | `Trash - Pell - 1H Sword - Auto-Attack #2` | derived |
| Swipe | 31974 |   |  | dmg phys 1N/1.75V | `Trash - Pell - Unarmed - Auto-Attack #1` | derived |
| Swipe | 31975 |   |  | dmg phys 1N/1.75V | `Trash - Pell - Unarmed - Auto-Attack #2` | derived |
| Sonic Slash | 42929 | TD3580 (cone 17l 25deg) | cast 1.8s | dmg phys 5N/7.5V | `Trash - Torine Sister - 2H Sword - Sonic Wave - Base n` | derived |
| Supersonic Slash | 42944 | TD3581 (cone 35l 35deg) | cast 1.8s | dmg phys 5N/7.5V | `Trash - Torine Sister - 2H Sword - Sonic Wave - Tier 2` | derived |
| Vitara's Will | 42950 | TD3584 (circle r12) | cast 2.5s | ->s42951 | `Trash - Torine Sister - 2H Staff - Vitara's Will - Base n` | derived |
| Vitara's Will | 42951 | TD3582 (circle r12) | chan 10s | heal | `Trash - Torine Sister - 2H Staff - Vitara's Will - Heal Ally Proxy` | derived |
| Vitara's Will | 42953 | TD3583 (circle r10) |  | dmg magic 2N/3V | `Trash - Torine Sister - 2H Staff - Vitara's Will - Damage Enemy Proxy` | derived |
| Sundering Surge | 42986 | TD3591 (rect 3w x 15l) | cast 1.5s | dmg phys 3N/4.5V, npc delay 1000ms, ->s42987, forced move, Knockdown 3s | `Trash - Torine Sister - Claws - Sundering Surge - Base n` | derived |
| Sundered Armor | 42987 |   |  | prop42=0.8 | `Trash - Torine Sister - Claws - Sundering Surge - Sundered Armor - Debuff` | derived |
| Command: Attack | 42989 |   |  | ->s43034, npc delay 250ms | `Trash - Torine Sister - Claws - Command: Attack - Base n` | derived |
| Command: Kill | 42990 |   |  | ->s42996, ->s43034 | `Trash - Torine Sister - Claws - Command: Kill - Base n` | derived |
| Obey Command | 42991 |   |  | npc delay 600ms | `Trash - Pumera - Obey Command - Base n` | derived |
| Remove Mark | 42996 |   |  |  | `Trash - Torine Sister - Claws - Remove Mark - Base n` | derived |
| Signal Pumera | 42997 |   |  |  | `Trash - Torine Sister - Claws - Signal Pumera - Base n` | derived |
| Pounce | 42999 | TD3592 (circle r2) | cast 1.533s | ->s43026, npc delay 3000ms | `Trash - Pumera - Pounce - Base n` | derived |
| Pounce | 43026 | TD3596 (circle r2) |  | dmg phys 6N/9V, forced move, Knockdown 2s | `Trash - Pumera - Pounce - Proxy` | derived |
| Predator's Quarry | 43034 |   |  |  | `Trash - Torine Sister - Claws - Predator's Quarry - Base n` | derived |
| Vile Spew | 43040 | TD3600+1 (cone 20l 90deg x2) | cast 2s | dmg magic 2N/3V, ->s43131, npc delay 1000ms | `Trash - Strain Corruptor - Vile Spew - Base n` | derived |
| Vile Tongue Lashing | 43042 |   | chan 2.2s | ->s43043 | `Trash - Strain Corruptor - Corruption - Base n` | derived |
| Vile Tongue Lashing | 43043 | TD3605 (circle r3) | cast 2.2s, chan 175s | dmg magic 2N/3V, ->s43045 | `Trash - Strain Corruptor - Corruption - Proxy` | derived |
| Corrupted | 43045 |   | chan 3s | Knockback 0.5s, Knockdown 2s | `Trash - Strain Corruptor - Corruption - Corrupted Debuff` | derived |
| Emanating Darkness | 43047 | TD3605 (circle r3) | cast 1.5s, chan 3s | dmg magic 1.5N/2.25V | `Trash - Strain Corruptor - Corrupted - Emanating Darkness` | derived |
| Blink | 43065 |   | cast 0.3s | forced move, ->s43066 | `Trash - Asura - Blink - Base n` | derived |
| Deranged Paroxysm | 43066 | TD7665+1 (circle r6; cone 7.5l 45deg) | cast 1.6s, chan 4s | dmg phys 0.5N/0.75N/1N/1.25N/2N/0.75V/1V/1.5V/2V/3V, npc delay 1500ms, Knockdown 3s | `Trash - Asura - Deranged Paroxysm - Progressive - Base n` | derived |
| Caustic Barrage | 43067 |   | chan 9.999s | ->s43068 | `Trash - Asura - Caustic Barrage - Base n` | derived |
| Caustic Barrage | 43068 | TD3606 (circle r2) | chan 10s | ->s43071 | `Trash - Asura - Caustic Barrage - Missile Proxy` | derived |
| Caustic Barrage | 43071 | TD3607 (circle r2) | chan 10s | dmg magic 2.5N/3.8V, despawn, Snare 2s | `Trash - Asura - Caustic Barrage - AE Proxy` | derived |
| Reinforce | 43078 |   | chan 4s | ->s43079 | `Trash - Strain Skurge - 2H Sword - Reinforce - Base n` | derived |
| Reinforced | 43079 |   | chan 6s | absorb | `Trash - Strain Skurge - 2H Sword - Reinforced - Proxy` | derived |
| [DNU] Banish | 43081 |   | chan 6s | ->s43082, npc delay 3000ms | `Trash - Strain Skurge - 2H Sword - Banish - Base n` | derived |
| Rupture | 43082 | TD3765 (circle r8) | cast 1.866s, chan 6s | dmg magic 4N/6V, Knockdown 2s, npc delay 1000ms, ->s43833 | `Trash - Strain Skurge - 2H Sword - Rupture - Base n` | derived |
| Crippling Slash | 43085 |   | cast 3s, chan 9.5s | ->s63672 | `Trash - Strain Skurge - Claws - Crippling Slash - Base n` | derived |
| Crippling Slash | 43086 | TD11220 (circle r2) | cast 0.6s | dmg phys 3N/4.5V, forced move, ->s43110 | `Trash - Strain Skurge - Claws - Crippling Slash - Dash Proxy` | derived |
| Crippling Slash | 43110 |   | chan 6s | Subdue 5s, Snare 5s | `Trash - Strain Skurge - Claws - Crippling Slash - CC Proxy` | derived |
| Defiled | 43131 |   |  | Disorient 5s, Snare 0.5s, Blind 5s | `Trash - Strain Corruptor - Vile Spew - Defiled - Proxy` | derived |
| Vitara's Will | 43146 | TD3582 (circle r12) |  | heal | `Trash - Torine Sister - 2H Staff - Vitara's Will - Heal Self Proxy` | derived |
| Expulsion | 43191 | TD3637 (circle r2) | cast 2.5s | ->s43198, npc delay 3000ms | `Trash - Torine Sister - Echo - Expulsion - Base n` | derived |
| Vitara's Will | 43195 | TD3583 (circle r10) |  | dmg magic 2N/3V | `Trash - Torine Sister - 2H Staff - Vitara's Will - Damage Enemy Proxy` | derived |
| Expulsion | 43198 | TD3638 (circle r2) |  |  | `Trash - Torine Sister - Echo - Expulsion - Proxy` | derived |
| Wicked Slash | 43200 | TD3639+1 (cone 8l 120deg; cone 8l 45deg) | cast 0.8s | dmg phys 1.75N/3N/2V/3V, ->s42987, ->s43226, npc delay 800ms, ->s63795, ->s63793, ->s63792 | `Trash - Torine Sister - 2H Sword - Wicked Slash - Base n` | derived |
| Whirlwind | 43213 | TD3641+1 (circle r7 x2) | cast 5.9s, chan 5.9s | dmg phys 1N/1.75V | `Trash - Torine Sister - Whirlwind - Proxy` | derived |
| Tainted Radiance | 43236 | TD7816+6 (circle r5.5; cone 30l 36deg x6) | cast 1.5s, cd 8s | dmg magic 1.75, Blind 5s | `Trash - Torine Sister - Tainted Radiance - Base` | derived |
| Well of Life | 43244 | TD3644 (circle r10) | cast 2.5s | ->s54393, npc delay 1000ms | `Trash - Torine Sister - Well of Life - Base` | derived |
| Well of Life | 43245 |   |  |  | `Trash - Torine Sister - Well of Life - Proxy` | derived |
| Blink | 43337 |   | cast 0.3s | forced move | `Trash - Asura - Blink Backwards - Caustic Barrage` | derived |
| Whirlwind | 43340 |   |  |  | `Trash - Torine Sister - Whirlwind - Melee Chaser` | derived |
| Whirlwind | 43341 |   | cast 1s | ->s43213, npc delay 1000ms, ->s54210 | `Trash - Torine Sister - Whirlwind - Base n` | derived |
| Warrior's Charge | 43365 | TD3666 (circle r3) | cast 2.5s | dmg phys 1.5N/2.25V, Knockback 0.7s, Knockdown 0.5s, forced move, ->s43367 | `Trash - Torine Sister - 2H Sword - Warrior's Charge - Base n` | derived |
| Warrior's Charge | 43367 | TD3668 (circle r7) |  | dmg phys 2.5N/3.8V, forced move, ->s63702, npc delay 1450ms | `Trash - Torine Sister - 2H Sword - Warrior's Charge - Proxy Leap` | derived |
| Mighty Leap | 43423 |   | cast 4.5s | ->s43428 | `Trash - Strain Mauler - Mighty Leap - Leap Channel` | derived |
| Mighty Leap | 43428 | TD3681 (circle r8) | cast 1.134s | dmg phys 2.25N/3.5V, forced move, Knockdown 0.5s | `Trash - Strain Mauler - Mighty Leap - Proxy` | derived |
| Invocation | 43456 | TD7810 (circle r30) | cast 6s | heal, ->s43457 | `Trash - Pell - 2H Staff - Invocation - Base n` | derived |
| Titan's Strength | 43457 |   |  | scale, prop138=1.5, interrupt armor, prop139=1.5, prop140=1.5 | `Trash - Pell - 2H Staff - Invocation - Titan's Strength - Proxy` | derived |
| Titan's Fist | 43467 | TD3702 (circle r8) | cast 2s | dmg phys 4N/6V, Knockdown 2s, Knockback 0.8s | `Trash - Pell - Unarmed - Titan's Fist - Base n` | derived |
| Debilitating Blast | 43480 | TD7597 (circle r5) | cast 2s | dmg magic 2N/3V, ->s43481 | `Trash - Pell - 1H Sword - Debilitating Blast - Base n` | derived |
| Debilitated | 43481 |   |  | DmgDealtPhys=0.5, DmgDealtTech=0.5, DmgDealtMagic=0.5, ->s54037 | `Trash - Pell - 1H Sword - Debilitating Blast - Debuff Proxy` | derived |
| Hack and Slash | 43482 | TD3707+1 (cone 9l 135deg; rect 3w x 30l) | cast 2.267s, chan 3.3s | dmg phys 1N/2N/3N/4N/1.5V/3V/4.5V/6V, forced move, npc delay 1000ms | `Trash - Pell - 1H Sword - Hack and Slash - Base n` | derived |
| Burst | 43618 | TD3734 (circle r5) | cast 1s | dmg phys 3N/4.5V, summon c43946 | `Trash - Spider - Burst - Summon - Base n` | derived |
| Honey Snare | 43672 | TD7777 (ring 10-30) | cast 2s | dmg phys 2N/3V, forced move, ->s43674 | `Trash - Buzzbing - Honey Snare - Base n` | derived |
| Honey Snare | 43674 | TD3748 (circle r10) | chan 8s | Snare | `Trash - Buzzbing - Honey Snare - AE Proxy` | derived |
| Death Sting | 43675 | TD3749 (circle r5) | cast 8s, chan 8s | dmg phys 0.5N/0.75V, ->s43789 | `Trash - Buzzbing - Death Sting - Base n` | derived |
| Poison of the Corrupted Buzzbing | 43789 |   |  | dmg magic DoT 1N/1.5V | `Trash - Buzzbing - DoT Proxy` | derived |
| Rupture | 43794 | TD3764 (circle r3) |  | ->s43799 | `Trash - Strain Skurge - Rupture - Projectile 1` | derived |
| Rupture | 43795 | TD3764 (circle r3) |  | ->s43799 | `Trash - Strain Skurge - Rupture - Projectile 2` | derived |
| Rupture | 43796 | TD3764 (circle r3) |  | ->s43799 | `Trash - Strain Skurge - Rupture - Projectile 3` | derived |
| Rupture | 43797 | TD3764 (circle r3) |  | ->s43799 | `Trash - Strain Skurge - Rupture - Projectile 4` | derived |
| Rupture | 43798 | TD3764 (circle r3) |  | ->s43799 | `Trash - Strain Skurge - Rupture - Projectile 5` | derived |
| Rupture | 43799 | TD3763 (circle r3) |  | dmg phys 4N/6V, Knockdown 2s | `Trash - Strain Skurge - Rupture -  AE Proxy` | derived |
| Rupture | 43833 |   | chan 6s | ->s43794, ->s43795, ->s43796, ->s43797, ->s43798 | `Trash - Strain Skurge - 2H Sword - Rupture - Targetting Proxy` | derived |
| Toxic Web | 43845 | TD374 (circle r3) | cast 1s | ->s43846, npc delay 1000ms | `Trash - Spider - Toxic Web - Base n` | derived |
| Toxic Web | 43846 | TD3807 (circle r3) | chan 5s | dmg phys DoT 2N/3V, Snare | `Trash - Spider - Toxic Web - Proxy` | derived |
| Stealth | 43897 |   |  |  | `Trash - Pumera - Stealth` | derived |
| Lifebinding Bolt | 53450 |   | cast 0.633s | dmg magic 1.2N/2.25V | `Trash - 2HL - Lifebinding Bolt Nature Bolt` | derived |
| Siphoned Strength | 54037 |   |  | DmgDealtPhys=0.5, DmgDealtTech=0.5, DmgDealtMagic=0.5 | `Trash - Pell - 1H Sword - Debilitating Blast - Buff Proxy` | derived |
| Whirlwind - Proc:MoO | 54210 |   |  | proc | `Trash - Torine Sister - Whirlwind - MoO` | derived |
| Well of Life | 54393 | TD7680 (circle r10) | cast 2.5s, chan 9s | ->s43245 | `Trash - Torine Sister - Well of Life - Channel Proxy` | derived |
| Resonance | 54609 |   |  | DmgTakenPhys=1.05, DmgTakenTech=1.05, DmgTakenMagic=1.05, ->s54615 | `Trash - Chimes - Resonance - Base n` | derived |
| Percussion Chime | 54612 |   |  | proc | `Trash - Chimes - Percussion Chime - Base n` | derived |
| Percussion | 54613 |   |  | dmg magic 0.3N/0.5V | `Trash - Chimes - Percussion` | derived |
| Stinger Charge | 54655 | TD11737+3 (rect 3w x 25l; rect 3w x 8l x2; rect 3w x 9l) | cast 1s | dmg phys 2N/3V, forced move, Knockback | `Trash - Buzzbing - Stinger Charge - Base n` | derived |
| Empowerment | 54743 |   | cast 0.5s | AssaultRating=1.5 | `Trash - Strain Skurge - Empowerment - Base n` | derived |
| Laceration | 55054 | TD7842 (cone 10l 225deg) | cast 0.2s | dmg phys 2.5N/3.8V, ->s63761 | `Trash - Torine Sister - Claws - Laceration - Base n` | derived |
| Reinforced | 55775 |   | chan 6s | interrupt armor | `Trash - Strain Skurge - 2H Sword - Reinforced - IA Proxy` | derived |
| Mighty Leap | 63432 |   |  |  | `Trash - Strain Mauler - Mighty Leap - Interrupt` | derived |
| Mighty Leap | 63434 |   | cast 1.5s | npc delay 4500ms | `Trash - Strain Mauler - Mighty Leap - Base` | derived |
| [TS] Strain Skurge - Claws - Crippling Slash - Interrupt | 63660 |   | chan 6s |  | `Trash - Strain Skurge - Claws - Crippling Slash - Interrupt` | derived |
| Crippling Slash | 63672 |   | chan 9.5s | ->s43086 | `Trash - Strain Skurge - Claws - Crippling Slash - PBAE` | derived |
| Crippling Slash | 63679 |   | cast 1s, chan 9.5s | ->s63672 | `Trash - Strain Skurge - Claws - Crippling Slash - Base Veteran` | derived |
| Sundering Surge | 63680 | TD9626 (rect 3w x 15l) | cast 0.566s | dmg phys 3.5N/5.3V, npc delay 1000ms, ->s42987, forced move, Knockdown 3s | `Trash - Torine Sister - Claws - Sundering Surge - Base Veteran` | derived |
| Corruption Pool | 63702 | TD9646 (circle r7) | chan 30s | dmg magic DoT 1.5N/2.25V, MoveSpeed=0.75 | `Trash - Torine Sister - 2H Sword - Warrior's Charge - Proxy Puddle` | derived |
| Bleeding | 63761 |   |  | dmg phys DoT 1.5V/1N | `Trash - Torine Sister - Claws - Laceration - DOT` | derived |
| Wicked Slash | 63792 | TD9617 (circle r2) | chan 2s | dmg phys 1N/1.5V | `Trash - Torine Sister - 2H Sword - Wicked Slash - Aura 0` | derived |
| Wicked Slash | 63793 | TD9617 (circle r2) | chan 2s | dmg phys 1N/1.5V | `Trash - Torine Sister - 2H Sword - Wicked Slash - Aura 45` | derived |
| Wicked Slash | 63795 | TD9617 (circle r2) | chan 2s | dmg phys 1N/1.5V | `Trash - Torine Sister - 2H Sword - Wicked Slash - Aura 315` | derived |
| Slice | 70219 |   |  | dmg phys 1N/1.75V | `Trash - Claws Auto-Attack #1` | derived |
| Dice | 70220 |   |  | dmg phys 1N/1.75V | `Trash - Claws Auto-Attack #2` | derived |
| Bite | 70221 |   |  | dmg phys 1N/1.75V | `Trash - Pumera Auto-Attack #1` | derived |
| Rip | 70222 |   |  | dmg phys 1N/1.75V | `Trash - Pumera Auto-Attack #2` | derived |
| Slice | 70223 |   |  | dmg phys 1.68N/2V | `Trash - Swordsister - Auto-Attack #1` | derived |
| Slash | 70224 |   |  | dmg phys 1.68N/2V | `Trash - Swordsister - Auto-Attack #2` | derived |
| Chomp | 70227 |   |  | dmg phys 1N/1.75V | `Trash - Asura - Claws Auto-Attack #1` | derived |
| Bite | 70228 |   |  | dmg phys 1N/1.75V | `Trash - Asura - Claws Auto-Attack #2` | derived |
| Corrupted Slash | 70229 |   |  | dmg phys 1N/1.75V | `Trash - Strain Corruptor Auto-Attack #1` | derived |
| Claw Swipe | 70230 |   |  | dmg phys 1N/1.75V | `Trash - Strain Corruptor Auto-Attack #2` | derived |
| Bite | 70232 |   |  | dmg phys 1.75V, dmg magic 1N | `Trash - Shadow Peep Auto-Attack #1` | derived |
| Chomp | 70233 |   |  | dmg phys 1.75V, dmg magic 1N | `Trash - Shadow Peep Auto-Attack #2` | derived |
| Pinch | 70234 |   |  | dmg phys 1N/1.75V | `Trash - Spider Auto-Attack #1` | derived |
| Slice | 70235 |   |  | dmg phys 1N/1.75V | `Trash - Spider Auto-Attack #2` | derived |
| Punch | 70236 |   |  | dmg phys 1N/1.75V | `Trash - Unarmed Auto-Attack #1` | derived |
| Jab | 70237 |   |  | dmg phys 1N/1.75V | `Trash - Unarmed Auto-Attack #2` | derived |
| Slice | 70238 |   |  | dmg phys 1N/1.75V | `Trash - Pell 1H Sword Auto-Attack #1` | derived |
| Slash | 70239 |   |  | dmg phys 1N/1.75V | `Trash - Pell 1H Sword Auto-Attack #1` | derived |
| Sting | 70242 |   |  | dmg phys 1N/1.75V | `Trash - Buzzbing Auto-Attack #1` | derived |
| Needle | 70243 |   |  | dmg phys 1N/1.75V | `Trash - Buzzbing Auto-Attack #2` | derived |
| Swipe | 70245 |   |  | dmg phys 1N/1.75V | `Trash - Strain Mauler Auto-Attack #1` | derived |
| Chomp | 70246 |   |  | dmg phys 1N/1.75V | `Trash - Strain Mauler Auto-Attack #2` | derived |
| Pinch | 70260 |   |  | dmg phys 1.33N/2V | `Trash - Corrupted Spiderling - Auto-Attack #1` | derived |
| Pinch | 70261 |   |  | dmg phys 1.33N/2V | `Trash - Corrupted Spiderling - Auto-Attack #2` | derived |
| Stinger Charge | 70281 |   |  |  | `Trash - Buzzbing - Stinger Charge - Target Selection` | derived |
| Lifebinding Bolt | 80197 |   | cast 0.633s | dmg magic 1.92N/2.25V | `Trash - 2HL - Lifebinding Bolt Nature Bolt - Pell` | derived |
| Slice | 80198 |   |  | dmg phys 2V/0.96N | `Trash - Corrupted Swordsister - Auto-Attack #1` | derived |
| Slash | 80199 |   |  | dmg phys 2V/0.96N | `Trash - Corrupted Swordsister - Auto-Attack #2` | derived |

#### Environment and events

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Pell-Toxic Cannister | 34198 |   | cd 10s |  | `e496 - Pell-Toxic Cannister - Torine Sanctuary` | derived |
| Lifeweaver Toxic Cloud | 34224 |   |  | dmg magic DoT 0 | `e496 - Life-Weaver Toxic Cloud - Torine Sanctuary` | derived |
| Anti-Pod Grenade | 34232 |   | cd 10s |  | `e497 - Anti-Pod Grenade - Torine Sanctuary` | derived |
| DEPRECATE Aura of Corruption | 34233 |   |  | dmg magic DoT 0 | `DEPRECATE e499 - Aura of Corruption - Torine Sanctuary` | derived |
| Engulfing Shadows | 42670 | TD3550 (circle r10) | cast 4.7s | dmg magic 8N/8V, Knockdown 2.5s | `e492 - Selene - Engulfing Shadows - Base n` | derived |
| Totem Incineration | 43140 |   | cast 4s | despawn, Disable 5s | `e499 - Totem Incineration - Torine Sanctuary` | derived |
| Lifeweaver Sabotage | 43165 |   |  |  | `e496 - Life-Weaver Sabotage - Torine Sanctuary` | derived |
| Bring Forth the Flames | 43608 |   |  | forced move | `e499 - Totem of Flame - Flamethrower - Base` | derived |
| Righteous Fire | 43610 | TD7778 (cone 15l 35deg) | chan 10s | dmg magic DoT 1, ->s43608 | `e499 - Totem of Flame - Flamethrower - Proxy - AE` | derived |
| Spirit-Relic of Body | 54235 |   |  |  | `Torine Spirit-Relic of Body - Name Change` | derived |
| Spirit-Relic of Spirit | 54236 |   |  |  | `Torine Spirit-Relic of Spirit - Name Change` | derived |
| Spirit-Relic of Mind | 54237 |   |  |  | `Torine Spirit-Relic of Mind - Name Change` | derived |
| Spirit-Relic of Blood | 54238 |   |  |  | `Torine Spirit-Relic of Blood - Name Change` | derived |
| Splorg Toss | 54398 | TD7683 (circle r1) | cd 10s | summon c52341 | `e627 - Decoy Splorg - Strain Mauler - Toy` | derived |
| Corrupting Spike | 54749 | TD7794 (circle r5) | cast 2.5s | dmg magic 0.4 | `e1504 - Torine Prisoner - Murder that Lady` | derived |
| Elemental Charge | 55104 |   | chan 15s | ->s35387 | `e496 - Elemental Charge` | derived |
| Smoldering | 63319 | TD9464 (circle r5) |  | dmg magic DoT 0.35 | `e486 - Rayna - Smoldering - Base` | derived |
| Plague Splatter | 63321 | TD3658+4 (circle r5 x5) | cast 1.5s, chan 60s | dmg phys 0.7V, dmg magic 0.3N | `e480 - (N/V) Ondu - Field Proxy - Plague Splatter` | derived |
| Molten Wave | 63347 |   |  |  | `e486 - Rayna - Molten Wave - Signal Spawner` | derived |
| Plague Splatter | 63362 | TD3449+4 (circle r5 x5) | cast 1.5s | dmg phys 3V, dmg magic 2N, ->s63321 | `e480 - Ondu - Clover AE - Proxy Circle` | derived |
| Molten Wave - Proxy Wave | 63378 |   | chan 20s | ->s54394 | `e486 - Rayna - Molten Wave - Channel Base` | derived |
| Plague Smash | 63384 | TD9514+2 (rect 6w x 60l x3) | cast 1.5s | dmg phys 2.75N/3.8V, Knockdown 4s | `e480 - Ondu - Line Smash` | derived |
| Strain Overgrowth | 63426 |   | cast 2s | ->s63427, npc delay 2500ms | `Miniboss - e639 - (N/V) Strain Ravager - Strain Overgrowth` | derived |
| Strain Overgrowth | 63427 | TD9539 (circle r4) | cast 2s | ->s63428 | `Miniboss - e639 - (N/V) Strain Ravager - Strain Overgrowth - Single Target` | derived |
| Strain Overgrowth | 63428 | TD9538 (circle r4) |  | dmg tech 2.5, ->s43862, ->s63429 | `Miniboss - e639 - (N/V) Strain Ravager - Strain Overgrowth - Proxy` | derived |
| Nightmare Ripple | 63463 | TD9569 (rect 45w x 5l) |  | ->s81586, Knockdown 2.5s, ->s63528 | `e492 - Selene - Nightmare Ripple - Aura Proxy` | derived |
| Death Gaze | 63468 |   |  | forced move | `e483 - Skash - Death Gaze - Gaze of the Moldwood - Rotation` | derived |
| Corrupting Revolver | 63474 | TD9585+1 (cone 150l 180deg x2) | chan 5s | dmg phys 0.25 | `e483 - Skash - Corrupting Revolver - Damage Aura` | derived |
| Corruption Heartseeker | 63479 |   |  | dmg phys DoT 0.5N/0.75V | `e483 - Skash - Corruption Heartseeker - Summon Proxy` | derived |
| Moldwood Essence Siphon | 63491 |   | chan 10s |  | `e483 - Skash - Moldwood Essence Siphon - Base` | derived |
| Moment of Opportunity | 63499 |   | cd 5s | Vulnerability 10s | `e492 - Selene - MOO` | derived |
| Nightmare Ripple | 63528 |   |  |  | `e492 - Selene - Nightmare Ripple - Aura Visual` | derived |
| Spawn Signal | 63562 |   |  |  | `e483 - Skash - Spawn Signal - Base` | derived |
| Activation | 70863 |   |  | ->s54235, ->s54236, ->s54237, ->s54238 | `Torine Spirit-Relic - Activation` | derived |
| Holding a Soul Spore | 80449 |   |  | Snare 30s | `e497 - Holding a Spirit Bomb - Actionbar Spell` | derived |
| Throw Soul Spore | 80450 | TD15271 (rect 0.2w x 30l) | cast 1s | ->s80476, ->s80467, ->s80472 | `e497 - Spirit Bomb - Moldwood Gorgers Kill Spell` | derived |
| Picking Up | 80451 |   | cast 2s |  | `e497 - Picking up Spirit Bomb 1` | derived |
| Remove Actionbar | 80467 |   |  |  | `e497 - Remove Spirit Bomb Actionbar` | derived |
| Residual Spirit Essence | 80472 |   |  |  | `e497 - Residual Spirit Essence` | derived |
| Soul Spore | 80473 | TD5793 (circle r5) |  |  | `e497 - Spirit Bomb - Pickup Aura` | derived |
| Soul Spore | 80475 | TD2392 (circle r20) | cast 0.75s | dmg phys 3/1.5, scale, despawn | `e497 - Spirit Bomb Explosion` | derived |
| Spirit Bomb Throw | 80476 |   |  | forced move | `e497 - Spirit Bomb Throw Forced Move` | derived |
| [DNT] Spirit Bomb Scale | 80508 |   |  | scale | `e497 - [DNT] Spirit Bomb Scale` | derived |
| Nightmare Ripple | 81586 |   |  | dmg magic 7 | `e492 - Selene - Nightmare Ripple - Damage Proxy` | derived |
| Hack and Slash | 81588 | TD3407+1 (cone 8l 180deg; rect 6w x 17l) | cast 2.5s, chan 3.3s | dmg phys 2N/3V, Knockback, forced move | `e492 - Selene - Hack and Slash - Base n` | derived |
| Whirlwind | 81589 | TD3408+4 (rect 8w x 5l x4; rect 8w x 20l) | cast 3s | dmg phys 9V/8N, Knockback, forced move | `e492 - Selene - Whirlwind` | derived |
| Tainted Radiance | 81603 | TD15300 (circle r30) | cast 0.5s, cd 8s | dmg magic 2.25, Blind 5s | `Trash - Torine Sister - Tainted Radiance - Base` | derived |
| Blademother's Prowess | 81636 | TD7734 (circle r150) |  | AssaultRating=0.3, ->s81632, SupportRating=0.3, scale | `e489 - Selene Holdout - AP/SP Buff` | derived |
| Blademother's Luck | 81637 | TD7734 (circle r150) |  | ->s81632, prop102=0.1, prop127=0.1, scale | `e489 - Selene Holdout - Crit Buff` | derived |
| Vitara's Benevolence | 81638 | TD7734 (circle r150) |  | ->s81632, heal, scale | `e489 - Selene Holdout - Heal over Time` | derived |
| Selene's Tenacity | 81639 | TD7734 (circle r150) |  | ->s81632, InterruptArmor=4, prop45=10000, prop46=4, scale | `e489 - Selene Holdout - Interrupt Armor` | derived |

## Appendix: anchors

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 16348 | (4259.7, -840.5, -4245.1) | 177 | 1 | 1553 |  |
| 22066 | (4164.2, -786.9, -3433.3) | 121 | 1 | 2260 | objective 482: 'Place the Spirit-Relics near the center of the Sanctuary' |
| 22069 | (4163.9, -787.1, -3437.9) | 88 | 1 | 2260 |  |
| 22070 | (4163.9, -787.2, -3444.9) | 87 | 1 | 2260 |  |
| 22071 | (4164.2, -787.2, -3451.4) | 73 | 1 | 2260 |  |
| 22113 | (4022.1, -773.0, -2523.4) | -54 | 1 | 4805 |  |
| 22114 | (3581.8, -727.2, -3552.2) | 162 | 1 | 2180 |  |
| 22115 | (5042.5, -758.1, -3286.4) | 47 | 1 | 4804 |  |
| 22116 | (4250.2, -800.8, -3903.1) | 198 | 1 | 4802 |  |
| 22123 | (4259.5, -799.5, -3886.2) | 179 | 1 | 4802 | objective 479: 'Defeat Deadringer Shallaos' |
| 22124 | (4033.0, -773.2, -2560.4) | -78 | 1 | 4805 | objective 480: 'Defeat Ondu Lifeweaver' |
| 22125 | (3607.3, -728.6, -3484.0) | 75 | 1 | 2180 | objective 483: 'Defeat Moldwood Overlord Skash' |
| 22126 | (5040.5, -758.1, -3319.2) | 92 | 1 | 4804 | objective 486: 'Defeat Rayna Darkspeaker' |
| 22127 | (4165.5, -786.6, -3427.7) | 0 | 1 | 2260 | PublicEvent202: 'Spiritual Revival'; objective 489: 'Defend Spiritmother Selene as she attempts to re-manifest in'; objective 655: '[HIDDEN] |
| 22128 | (4241.1, -793.9, -3316.6) | 0 | 1 | 2260 | objective 492: 'Defeat Spiritmother Selene the Corrupted' |
| 22129 | (3946.5, -776.3, -3602.4) | 45 | 1 | 1348 | objective 493: 'Defeat Corrupted Edgesmith Torian' |
| 22130 | (3866.4, -793.3, -2944.8) | 132 | 1 | 2895 | objective 494: 'Kill Corrupted Lifecaller Khalee' |
| 22131 | (4294.5, -794.3, -3940.1) | 0 | 160 | 1553 | objective 495: 'Eliminate the Zealous Torine in Sanctuary's Approach' |
| 22133 | (3591.7, -806.2, -3248.0) | 0 | 160 | 1555 | objective 497: 'Use the $(creature= 70947) to destroy the Moldwood Gorgers b' |
| 22135 | (4603.4, -807.4, -2955.4) | 112 | 1 | 2896 | objective 500: 'Kill Corrupted Deathbringer Dareia' |
| 22136 | (4278.8, -794.3, -2668.5) | 0 | 160 | 1554 | objective 496: 'Sabotage Lifeweaver Tech Clusters'; objective 501: 'Defeat corrupted Lifeweaver Pell'; objective 629: 'Kill the Lifeweaver G |
| 22137 | (3578.0, -786.4, -3269.5) | 0 | 160 | 1555 | objective 502: 'Destroy Moldwood Skurge and Crawlers'; objective 641: 'Destroy the Moldwood Corruptors'; objective 1505: 'Kill as many Bligh |
| 22138 | (4863.7, -798.0, -3319.8) | 0 | 160 | 1556 | objective 499: 'Destroy Torine Totems of Flame'; objective 503: 'Destroy the swarms of corrupted Deathstings'; objective 1503: 'Defeat $(cre |
| 22139 | (4229.3, -810.6, -2882.8) | 175 | 1 | 1554 | objective 613: 'Enter Lifeweaver Terrace' |
| 22140 | (3820.9, -808.6, -3322.5) | 94 | 1 | 1555 | objective 614: 'Reach the Moldwood Corruption' |
| 22141 | (4666.1, -812.5, -3318.4) | -87 | 1 | 1556 | objective 615: 'Enter the Temple of the Life-Speaker' |
| 22786 | (4252.5, -784.5, -3453.0) | 96 | 1 | 2260 |  |
| 22787 | (4253.4, -784.8, -3461.7) | 91 | 1 | 2260 |  |
| 22788 | (4252.8, -786.0, -3470.0) | 112 | 1 | 2260 |  |
| 22789 | (4250.9, -789.0, -3479.5) | 116 | 1 | 2260 |  |
| 23186 | (4247.6, -772.8, -3302.3) | 71 | 240 | 2260 | objective 627: 'Kill Moldwood Maulers after distracting them with the decoy '; objective 628: 'Kill Corrupted Veteran Swordmaidens near the  |
| 23251 | (4206.7, -795.8, -2809.8) | 180 | 1 | 1554 |  |
| 23254 | (3614.8, -807.5, -3067.8) | 180 | 1 | 1555 | objective 639: 'Destroy the Elder Moldwood Ravager' |
| 23256 | (4877.3, -797.7, -3318.4) | 92 | 1 | 1556 | objective 504: 'Destroy the Flame-Crazed Demon' |
| 23358 | (4259.2, -800.8, -3899.6) | 166 | 1 | 4802 |  |
| 23360 | (4033.4, -772.9, -2521.2) | -22 | 1 | 4805 |  |
| 23361 | (3590.6, -727.4, -3545.5) | 134 | 1 | 2180 |  |
| 23362 | (5037.5, -758.0, -3282.4) | 21 | 1 | 4804 |  |
| 32019 | (4165.2, -787.3, -3441.2) | -96 | 16 | 2260 |  |
| 32024 | (4594.5, -809.5, -3686.6) | 116 | 1 | 1348 | objective 1366: 'Defeat Hammerfist Moldjaw' |
| 32342 | (4261.3, -799.7, -3904.5) | 180 | 1 | 4802 |  |
| 32398 | (4276.6, -800.0, -3820.2) | 90 | 1 | 4802 |  |
| 32399 | (4280.3, -799.8, -3827.4) | 71 | 1 | 4802 |  |
| 32400 | (4285.6, -800.0, -3833.3) | 58 | 1 | 4802 |  |
| 32401 | (4291.6, -800.1, -3837.6) | 42 | 1 | 4802 |  |
| 32402 | (4299.3, -800.1, -3844.3) | 22 | 1 | 4802 |  |
| 32403 | (4309.3, -799.0, -3840.2) | 7 | 1 | 4802 |  |
| 32405 | (4235.3, -800.6, -3825.8) | -87 | 1 | 4802 |  |
| 32406 | (4231.2, -800.8, -3830.9) | -74 | 1 | 4802 |  |
| 32407 | (4229.5, -800.8, -3836.2) | -65 | 1 | 4802 |  |
| 32408 | (4223.0, -800.7, -3840.1) | -44 | 1 | 4802 |  |
| 32409 | (4215.7, -800.4, -3843.0) | -22 | 1 | 4802 |  |
| 32410 | (4206.5, -800.2, -3844.6) | -8 | 1 | 4802 |  |
| 32413 | (4258.1, -800.8, -3859.7) | 186 | 1 | 4802 |  |
| 32477 | (3584.0, -728.6, -3458.7) | 5 | 1 | 2180 | objective 1504: 'Defeat Moldwood Overlord Skash before he corrupts his prison' |
| 32478 | (3607.3, -728.6, -3517.3) | 116 | 1 | 2180 |  |
| 32549 | (4298.3, -796.2, -3823.1) | 0 | 1 | 4802 |  |
| 32550 | (4210.8, -794.4, -3821.6) | 0 | 1 | 4802 |  |
| 32940 | (4240.8, -782.2, -3379.8) | -15 | 1 | 2260 |  |
| 32941 | (4262.2, -782.3, -3359.7) | 168 | 1 | 2260 |  |
| 32942 | (4253.6, -782.4, -3325.6) | 218 | 2 | 2260 |  |
| 32943 | (4222.4, -782.2, -3324.8) | 13 | 1 | 2260 |  |
| 32956 | (4234.0, -784.2, -3394.9) | -15 | 1 | 2260 |  |
| 32957 | (4248.2, -784.2, -3392.4) | -15 | 1 | 2260 |  |
| 32958 | (4254.1, -784.2, -3380.2) | -15 | 1 | 2260 |  |
| 32959 | (4237.9, -784.2, -3367.1) | -15 | 1 | 2260 |  |
| 32960 | (4227.8, -784.1, -3378.8) | -15 | 1 | 2260 |  |
| 32961 | (4252.8, -784.2, -3367.6) | 168 | 1 | 2260 |  |
| 32962 | (4267.3, -784.2, -3370.5) | 168 | 1 | 2260 |  |
| 32963 | (4273.6, -784.1, -3359.2) | 168 | 1 | 2260 |  |
| 32964 | (4266.7, -784.1, -3348.8) | 168 | 1 | 2260 |  |
| 32965 | (4255.4, -784.2, -3351.6) | 168 | 1 | 2260 |  |
| 32967 | (4243.9, -784.2, -3336.8) | 218 | 1 | 2260 |  |
| 32968 | (4258.0, -784.2, -3337.0) | 218 | 1 | 2260 |  |
| 32969 | (4259.8, -784.1, -3313.4) | 218 | 1 | 2260 |  |
| 32970 | (4245.5, -784.2, -3311.1) | 218 | 1 | 2260 |  |
| 32971 | (4243.6, -784.2, -3322.5) | 218 | 1 | 2260 |  |
| 32982 | (4231.2, -784.2, -3343.6) | 13 | 1 | 2260 |  |
| 32983 | (4234.6, -783.7, -3326.7) | 13 | 1 | 2260 |  |
| 32984 | (4230.9, -783.5, -3308.7) | 13 | 1 | 2260 |  |
| 32985 | (4218.5, -783.9, -3312.1) | 13 | 1 | 2260 |  |
| 32986 | (4217.7, -784.2, -3337.8) | 13 | 1 | 2260 |  |
| 33020 | (4007.9, -773.2, -2563.1) | -89 | 1 | 4805 |  |
| 33148 | (4250.1, -839.5, -3328.9) | 0 | 1 | 2260 |  |
| 33192 | (4237.4, -782.8, -3384.0) | 0 | 1 | 2260 |  |
| 33193 | (4256.8, -782.8, -3367.6) | 0 | 1 | 2260 |  |
| 33194 | (4253.4, -782.8, -3320.3) | 0 | 1 | 2260 |  |
| 33195 | (4228.0, -783.1, -3326.0) | 0 | 1 | 2260 |  |
| 33284 | (4245.5, -781.5, -3269.0) | 0 | 1 | 2260 |  |
| 33285 | (4240.6, -782.8, -3411.9) | 180 | 1 | 2260 |  |
| 33454 | (4242.9, -783.8, -3351.2) | 0 | 1 | 2260 | Spell42791.effTeleport.db0 |
| 33719 | (3983.0, -772.6, -2585.0) | 223 | 1 | 4805 |  |
| 33721 | (4021.1, -771.5, -2496.4) | -22 | 1 | 4805 |  |
| 34247 | (4070.7, -772.5, -2608.8) | 144 | 1 | 4805 |  |
| 34428 | (4273.8, -840.3, -4230.7) | 213 | 1 | 1553 |  |
| 34429 | (3884.6, -810.8, -3307.8) | 113 | 1 | 1555 |  |
| 34430 | (4229.2, -813.9, -2950.5) | 170 | 1 | 1554 |  |
| 34431 | (4642.8, -810.7, -3298.5) | 239 | 1 | 1556 |  |
| 35397 | (4016.8, -773.2, -2557.3) | -112 | 1 | 4805 |  |
| 35398 | (4013.3, -773.2, -2552.1) | 231 | 1 | 4805 |  |
| 35399 | (4017.9, -773.2, -2564.6) | -80 | 1 | 4805 |  |
| 35400 | (4015.2, -773.3, -2569.8) | -65 | 1 | 4805 |  |
| 35401 | (4011.9, -773.2, -2575.1) | -45 | 1 | 4805 |  |
| 35467 | (4241.6, -786.0, -3344.2) | 0 | 1 | 2260 |  |
| 38134 | (4187.5, -785.4, -3428.8) | 0 | 1 | 2260 |  |
| 41202 | (4046.3, -773.2, -2561.0) | -73 | 1 | 4805 |  |
| 43969 | (4256.8, -772.2, -3248.4) | 0 | 50 | 2260 | QuestObjective17768.worldLocationsIdIndicator00''; QuestObjective18654.worldLocationsIdIndicator00''; QuestObjective18656.worldLocationsIdIn |
| 44018 | (3580.9, -728.6, -3493.8) | 0 | 1 | 2180 |  |
| 44246 | (4245.5, -778.8, -3262.1) | -85 | 1 | 2260 |  |
| 44247 | (4251.6, -784.9, -3305.3) | 181 | 1 | 2260 |  |
| 44250 | (4238.9, -774.1, -3252.3) | 0 | 1 | 2260 |  |
| 44251 | (4233.2, -775.6, -3255.7) | 0 | 1 | 2260 |  |
| 44252 | (4227.6, -777.0, -3262.0) | 0 | 1 | 2260 |  |
| 44253 | (4222.6, -779.7, -3268.3) | 0 | 1 | 2260 |  |
| 44254 | (4218.9, -781.6, -3274.3) | 0 | 1 | 2260 |  |
| 44255 | (4219.3, -782.5, -3281.3) | 0 | 1 | 2260 |  |
| 44256 | (4220.5, -783.4, -3289.1) | 0 | 1 | 2260 |  |
| 44257 | (4226.2, -784.0, -3296.6) | 0 | 1 | 2260 |  |
| 44258 | (4233.0, -784.7, -3301.0) | 0 | 1 | 2260 |  |
| 44259 | (4241.8, -785.0, -3304.0) | 0 | 1 | 2260 |  |
| 44304 | (4253.7, -774.6, -3249.3) | 0 | 1 | 2260 |  |
| 44305 | (4261.0, -774.8, -3250.1) | 0 | 1 | 2260 |  |
| 44306 | (4268.9, -778.7, -3253.4) | 0 | 1 | 2260 |  |
| 44307 | (4275.7, -782.0, -3258.1) | 0 | 1 | 2260 |  |
| 44308 | (4278.3, -783.0, -3266.6) | 0 | 1 | 2260 |  |
| 44309 | (4278.7, -784.4, -3274.6) | 0 | 1 | 2260 |  |
| 44310 | (4276.6, -784.7, -3283.2) | 0 | 1 | 2260 |  |
| 44311 | (4273.4, -784.6, -3291.2) | 0 | 1 | 2260 |  |
| 44312 | (4269.4, -784.7, -3299.6) | 0 | 1 | 2260 |  |
| 44313 | (4261.4, -785.0, -3304.3) | 0 | 1 | 2260 |  |
| 44362 | (3941.8, -776.3, -3606.0) | 0 | 1 | 1348 |  |
| 44407 | (4246.2, -774.6, -3250.5) | -10 | 1 | 2260 |  |
| 44408 | (4242.0, -755.6, -3237.7) | 0 | 1 | 2260 |  |
| 44541 | (4248.6, -785.2, -3301.1) | 0 | 1 | 2260 |  |
| 45190 | (4239.8, -800.8, -3792.1) | 0 | 1 | 1553 |  |
| 45191 | (4270.4, -800.8, -3792.1) | 0 | 1 | 1553 |  |
| 45417 | (4275.8, -800.8, -3901.4) | 180 | 1 | 4802 |  |
| 46298 | (4253.2, -799.6, -3904.4) | 90 | 1 | 4802 |  |
| 46299 | (4269.5, -799.6, -3904.4) | -90 | 1 | 4802 |  |
| 48157 | (4234.6, -837.0, -4183.8) | 0 | 1 | 1553 |  |
| 48158 | (4892.1, -790.3, -3319.5) | 0 | 1 | 1556 |  |
| 48159 | (3649.5, -726.9, -3470.5) | 0 | 1 | 2180 |  |
| 48160 | (4077.4, -788.2, -2753.0) | 0 | 1 | 1554 |  |
| 48161 | (4226.5, -782.8, -3363.6) | 0 | 1 | 2260 |  |
| 49809 | (4190.3, -794.6, -3834.6) | 0 | 1 | 4802 |  |
| 50200 | (4271.8, -799.9, -3805.5) | 43 | 1 | 4802 |  |
| 50201 | (5010.5, -757.3, -3359.3) | 224 | 1 | 4804 |  |
| 50206 | (4095.8, -772.8, -2542.4) | 85 | 1 | 4805 |  |
| 50207 | (3514.4, -728.6, -3492.3) | -75 | 1 | 2180 |  |
| 50284 | (3473.8, -771.2, -3350.1) | 0 | 5 | 1555 |  |
| 50285 | (3354.0, -741.6, -3485.8) | 0 | 5 | 1555 |  |
| 50286 | (3490.0, -733.8, -3561.0) | 0 | 5 | 1555 |  |
| 51100 | (4240.7, -784.7, -3299.7) | -12 | 1 | 2260 |  |

