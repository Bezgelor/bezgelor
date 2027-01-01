# The Malgrave Trail

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/malgrave-trail.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [WOA] | https://wildstaronline-archive.fandom.com/wiki/Malgrave_Trail | Resources, path buffs, roles, easy route, bosses |
| [JH] | http://web.archive.org/web/20140803155904/http://www.jabbithole.com/public-events/the-malgrave-trail-53 and destination pages (`greenleaf-ridge-102`, `winged-fury-crest-36`, `blisterbone-staging-grounds-82`, `seaview-plateau-77`, `uboshwa-54`, `ambushed-513`) | Objectives, NPCs |
| [WF] | https://wildstar.fandom.com/wiki/The_Malgrave_Trail | Medals |
| [RL] | https://wildstar.fandom.com/wiki/Patch_09/29/2015 | Reloaded tuning |

Videos: veteran gold guide with route timestamps https://www.youtube.com/watch?v=kONxhfIUtRk;
speed run https://www.youtube.com/watch?v=NKlvVBJVHd0; veteran silver
https://www.youtube.com/watch?v=QwN2aKrzYOs.

## Overview

**Client identity (derived):**

- World.tbl row 1181: asset `Map\AdventureMalgrave`, name "", type 6, flags 20, primeLevelMax 0, veteranTierScalingType 0, rewardRotationContentId 0.
- Chunk bounds [1008, 1072, 1136, 1199] (32-unit cells, origin cell 1024), so the playable box is roughly x -512..3584, z 1536..5600 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 277 `.area` files under `Map/AdventureMalgrave/`; the ones with real geometry (>20 KB) are: 0000 (209 KB), 0001 (705 KB), 0100 (705 KB), 0101 (1160 KB), 0102 (429 KB), 0201 (429 KB), 3255 (45 KB), 3256 (70 KB), 3951 (45 KB), 3952 (70 KB), 3e4a (52 KB), 3e4b (152 KB), 3f4a (94 KB), 4047 (70 KB), 413d (1217 KB), 413e (1518 KB), 413f (1507 KB), 4140 (1617 KB), 4141 (1639 KB), 4142 (1558 KB), 4143 (1250 KB), 4144 (711 KB), 4145 (179 KB), 4147 (334 KB), 414e (20 KB), 4239 (26 KB), 423d (1604 KB), 423e (1755 KB), 423f (2749 KB), 4240 (3242 KB), 4241 (3178 KB), 4242 (3254 KB), 4243 (3083 KB), 4244 (2714 KB), 4245 (2487 KB), 4246 (2087 KB), 4247 (1075 KB), 4249 (39 KB), 424a (90 KB), 424e (130 KB), 4339 (717 KB), 433d (1595 KB), 433e (1973 KB), 433f (2165 KB), 4340 (3223 KB), 4341 (3750 KB), 4342 (3366 KB), 4343 (3311 KB), 4344 (3283 KB), 4345 (3094 KB), 4346 (3059 KB), 4347 (2336 KB), 4348 (333 KB), 4349 (97 KB), 434a (20 KB), 434b (146 KB), 434c (265 KB), 434d (119 KB), 434e (66 KB), 434f (61 KB), 4439 (631 KB), 443d (1504 KB), 443e (2060 KB), 443f (2309 KB), 4440 (3846 KB), 4441 (3599 KB), 4442 (3009 KB), 4443 (2978 KB), 4444 (3200 KB), 4445 (3157 KB), 4446 (3253 KB), 4447 (2682 KB), 4448 (845 KB), 4449 (310 KB), 444a (227 KB), 444b (58 KB), 444c (194 KB), 444d (95 KB), 4539 (631 KB), 453d (1581 KB), 453e (1895 KB), 453f (2788 KB), 4540 (3931 KB), 4541 (3624 KB), 4542 (2869 KB), 4543 (3730 KB), 4544 (2973 KB), 4545 (3255 KB), 4546 (3362 KB), 4547 (2649 KB), 4548 (1035 KB), 4549 (212 KB), 454a (92 KB), 454b (104 KB), 454c (147 KB), 454d (167 KB), 454e (20 KB), 454f (198 KB), 4639 (631 KB), 463d (1631 KB), 463e (1853 KB), 463f (2883 KB), 4640 (4063 KB), 4641 (3539 KB), 4642 (3120 KB), 4643 (3050 KB), 4644 (3337 KB), 4645 (3240 KB), 4646 (3372 KB), 4647 (2723 KB), 4648 (987 KB), 4649 (80 KB), 464a (71 KB), 464b (151 KB), 464c (223 KB), 464d (110 KB), 464f (98 KB), 4650 (226 KB), 4739 (569 KB), 473d (1545 KB), 473e (1864 KB), 473f (2707 KB), 4740 (3864 KB), 4741 (3519 KB), 4742 (3412 KB), 4743 (3144 KB), 4744 (3100 KB), 4745 (3153 KB), 4746 (3441 KB), 4747 (2706 KB), 4748 (658 KB), 4749 (92 KB), 474a (163 KB), 474b (43 KB), 474c (152 KB), 474d (147 KB), 474e (24 KB), 474f (410 KB), 4750 (544 KB), 4839 (276 KB), 483d (1631 KB), 483e (1911 KB), 483f (2496 KB), 4840 (3628 KB), 4841 (3597 KB), 4842 (3659 KB), 4843 (3454 KB), 4844 (3614 KB), 4845 (3100 KB), 4846 (3226 KB), 4847 (2629 KB), 4848 (305 KB), 4849 (196 KB), 484a (111 KB), 484b (171 KB), 484c (103 KB), 484d (71 KB), 484e (383 KB), 484f (269 KB), 4850 (153 KB), 4939 (80 KB), 493d (1631 KB), 493e (1907 KB), 493f (2068 KB), 4940 (2238 KB), 4941 (2589 KB), 4942 (3502 KB), 4943 (3632 KB), 4944 (2896 KB), 4945 (3526 KB), 4946 (3427 KB), 4947 (2652 KB), 4948 (291 KB), 4949 (103 KB), 494b (49 KB), 494c (91 KB), 494d (445 KB), 494e (106 KB), 494f (202 KB), 4950 (102 KB), 4a3d (1565 KB), 4a3e (1791 KB), 4a3f (1894 KB), 4a40 (1912 KB), 4a41 (2321 KB), 4a42 (2672 KB), 4a43 (2563 KB), 4a44 (2697 KB), 4a45 (2909 KB), 4a46 (2814 KB), 4a47 (2615 KB), 4a48 (567 KB), 4a4a (199 KB), 4a4b (196 KB), 4a4c (366 KB), 4a4d (112 KB), 4a4e (1170 KB), 4a4f (189 KB), 4a50 (182 KB), 4b3d (790 KB), 4b3e (1157 KB), 4b3f (1152 KB), 4b40 (1150 KB), 4b41 (1169 KB), 4b42 (1242 KB), 4b43 (1355 KB), 4b44 (1556 KB), 4b45 (1562 KB), 4b46 (1617 KB), 4b47 (1283 KB), 4b48 (83 KB), 0807 (136 KB), 0808 (361 KB), 0907 (55 KB), 0908 (205 KB), 0909 (89 KB), 090a (23 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 377 "Malgrave"; 1711 "The Malgrave Trail" (parent 377); 1712 "Brokenhorn Valley" (parent 1711); 1713 "Rusty's Scrapyard" (parent 1711); 1714 "Sunfeather Nesting Grounds" (parent 1711); 1715 "Area 77" (parent 1711); 1716 "Braithwait Ranch" (parent 1711); 1717 "Abandoned Mine" (parent 1711); 1718 "Granite Lake" (parent 1711); 1719 "Thirsty Creek" (parent 1711); 1720 "Greenleaf Ridge" (parent 1711); 1721 "Nelly's Fill'em Up" (parent 1711); 1722 "Dusthaven" (parent 1711); 1723 "Winged Fury Crest" (parent 1711); 1724 "Blisterbone Staging Grounds" (parent 1711); 1725 "Sandyhive" (parent 1711); 1726 "Uboshwa" (parent 1711); 1727 "Seaview Plateau" (parent 1711); 1728 "Clunk's Scrap-O-Teria" (parent 1711); 1729 "Rumbling Fields" (parent 1711); 1730 "Skywing Village" (parent 1711); 1731 "Fort Westwatch" (parent 1711); 1732 "Skywing Outpost" (parent 1711); 1733 "Sunstorm Village" (parent 1711); 1734 "Bonebreaker Village" (parent 1711).
- MatchingGameMap 9: "The Malgrave Trail", game type 8 "Adventures - 45+" (team 5, level 45-50), recommended item level 45, achievement category 79.
- MatchingGameMap 50: "Veteran: The Malgrave Trail", game type 44 "Veteran Adventures - 50+" (team 5, level 50-50), recommended item level 60, achievement category 79.

- Lead a caravan of 30 citizens and 3 Kurg across the desert to Fort Westwatch,
  led by Caravan Master Braithwait (33173), facing sandstorms, swarms, disease and
  Dreg (reference, [WOA], [JH],
  https://wildstaronline-archive.fandom.com/wiki/Adventure). Both factions.
- Entrance: Sim Core 53083 (InstancePortal 95) at (1885.2, -988.7, 1258.9) in
  Southern Grimvault, world 1061 (derived: NF world DB capture,
  `nf-worlddb/repo/Isigrol/SouthernGrimvault.sql` line 31981).
- Level 45 normal, 50 veteran (derived, MatchingGameMap 9/50).

## Layout and progression

- **Resources**: food, water and Kurg feed; when they run out fatigue rises and
  members die; do not pick up chicken or meat from the ground (reference, [WOA]).
  Path buffs: Soldier (members get rifles), Scientist (more caravan health), Settler
  (higher caps), Explorer (less fatigue but a faster caravan) (reference, [WOA]).
- **Votes** (derived, PublicEventVote 2-23 and 55; destinations with descriptions):
  each "Choose Your Path" vote offers 2-4 destinations; 20 "Camp Here?" and 21
  "Break Camp?" control camping; 23 "Which Faction Will You Aid?" (Clan Sunstorm /
  Clan Bonebreaker).

| Vote | Destinations |
|---|---|
| 2 | Granite Lake / Braithwait Ranch / Greenleaf Ridge / Nelly's Fill'em Up |
| 3, 7 | Rusty's Scrapyard / Sunfeather Nesting Grounds |
| 4, 8 | Brokenhorn Valley / Area 77 |
| 5, 9, 22, 55 | Bonebreaker Village / Skywing Outpost (9 and 22 add Seaview Plateau, Protostar transport for 10 or 25 of each resource) |
| 6, 10 | Sunstorm Village / Skywing Village (10 adds Clunk's Scrap-O-Teria) |
| 11, 16 | Winged Fury Crest / Sunfeather Nesting Grounds / Dusthaven |
| 12, 13, 17 | Rumbling Fields / Sandyhive / Seaview Plateau (the teleporter caps the caravan at 20, 25 or 15 members) |
| 14, 18 | Seaview Plateau / Skywing Outpost / Blisterbone Staging Grounds |
| 15, 19 | Clunk's Scrap-O-Teria / Skywing Village / Uboshwa |

- **Random sub-events**: Ambushed!, Supply Thief!, Lost Caravan Member, Flux
  Outbreak, Hunting, Extinguish Fire in Your Camp, Dropped Supplies (reference,
  [JH]).
- **Easy route** (reference, [WOA]): intro (round up townspeople, kill pirates, load
  the Kurg) -> Greenleaf Ridge (thumpers refill water but attract stemdragons) ->
  camp once -> Winged Fury Crest (repair the teleporter from scrap piles) ->
  Sandyhive (shut off hellfire flowers, kill 6 Dreg Torchbearers) -> Seaview Plateau
  (boss) -> Uboshwa (waves, then the Bash Brothers; their ship to Fort Westwatch).
- The main event (53) and the destination sub-events are in the table below
  (derived).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 28 "Gorgefly Swarm" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 35 | Script | 1 | TG2417: 21651, 17891, 17896, 22270, 22269, 22272, 48359 |  | 0 | main | Exterminate the bugs swarming the kurg: Throw Bug Bombs at the gorgeflies swarming the kurg |

Public event 29 "Flux Outbreak" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 36 | Script | 1 | TG2417: 21651, 17891, 17896, 22270, 22269, 22272, 48359 |  | 0 | main | Cure the infected Caravan Members: Throw Medical Grenades at infected Caravan Members |

Public event 33 "Rusty's Scrapyard" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 16 | TalkTo | 1 | TG3881 | WL14231 (2351.6, -756.7, 2221.9) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Rusty's Scrapyard |
| 40 | TimedWin | 1 | TG2417 |  | 0 | main, 240s limit | Repair Moisture Collectors: Scavenge scrap to repair as many Moisture Collectors as you can |
| 3262 | TimedWin | 1 | TG2417 |  | 0 | main, 240s limit | Wait for the Moisture Collectors: Let the Moisture Collectors finish gathering water |

Public event 34 "Brokenhorn Valley" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 17 | TalkTo | 0 | TG3881 | WL14232 (1932.4, -787.3, 1928.9) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Brokenhorn Valley |
| 41 | Script | 1 | TG2417: 21651, 17891, 17896, 22270, 22269, 22272, 48359 |  | 0 | main | Find Clanlord Vezrek: Search the Bodies for Clanlord Vezrek to obtain the transmitter |
| 46 | TalkTo | 1 | TG3894 | WL14232 (1932.4, -787.3, 1928.9) r32 | 0 | main | Return to $(creature=20700): Give the controller to $(creature=20700) |
| 2252 | Script | 4 | TG2417: 21651, 17891, 17896, 22270, 22269, 22272, 48359 |  | 0 | main | Defeat the spirits of the Dreg: Protect the $(creature=32687) against the spirits of the Dreg |
| 2253 | TalkTo | 1 | TG8061 |  | 0 | main | Talk to the $(creature=32687): Talk to the $(creature=32687) on the battlefield |
| 2265 | TalkTo | 1 | TG8061 |  | 0 | main | Talk to the $(creature=32687): Talk to the $(creature=32687) on the battlefield |
| 2285 | Script | 1 |  |  | 0 | main | Find Clanlord Vezrek: Find Clanlord Vezrek on the battlefield |

Public event 35 "Area 77" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 22 | TalkTo | 1 | TG3881 | WL14237 (1644.3, -819.8, 2808.4) r8 | 0 | main | Speak to Caravan Master Braithwait: Gather at Area 77 |
| 42 | Script | 1 | TG2417: 21651, 17891, 17896, 22270, 22269, 22272, 48359 |  | 0 | main, 240s limit | Find the Thief: Talk to Protostar Employees and discover which stole the widget |
| 213 | TalkTo | 1 | TG3923 | WL14237 (1644.3, -819.8, 2808.4) r8 | 0 | main | Report to the Site Manager: Return to the Site Manager and report your findings |
| 4383 | TalkToChecklist | 5 | TG12226 |  | 0 | main | Talk to Protostar Employees: Talk to Protostar Employees to learn about the thief |

Public event 36 "Winged Fury Crest" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 26 | TalkTo | 1 | TG3881 | WL14244 (2266.8, -866.8, 3734.6) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Winged Fury Crest |
| 43 | Script | 1 | TG2417: 21651, 17891, 17896, 22270, 22269, 22272, 48359 |  | 0 | main, 240s limit | Search Scrap Piles for parts to fix the Teleporter Controls: Scavenge parts from Scrap Piles to repair the Teleporter Controls |

Public event 37 "Rumbling Fields" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 27 | TalkTo | 1 | TG3881 | WL14245 (1509.7, -924.6, 3357.8) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Rumbling Fields |
| 44 | Script | 1 | TG2417: 21651, 17891, 17896, 22270, 22269, 22272, 48359 |  | 0 | main | Protect the Caravan and Supplies: Protect the Kurg and Caravan from the chompacabras |

Public event 38 "Sunfeather Nesting Grounds" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 21 | TalkTo | 1 | TG3881 | WL14236 (2242.3, -798.7, 2578.5) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at the Sunfeather Nesting Grounds |
| 45 | TimedWin | 0 | TG2417 |  | 0 | main, 280s limit | Collect Food and Water: Collect as much Food and Water from $m(creature=20566) and $(creature=20570) as you can |

Public event 40 "Clunk's Scrap-O-Teria" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 29 | TalkTo | 1 | TG3881 | WL14247 (1161.8, -971.7, 4122.8) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Clunk's Scrap-O-Teria |
| 47 | TimedWin | 1 | TG2417 |  | 0 | main, 120s limit | Place Defenses: Station Freebots and place Mines to defeat the Dreg attackers |
| 858 | Script | 4 | TG9093: 19665 |  | 0 | main | Defeat all waves of attacking Dreg: Defend Clunk and the Freebots from waves of attacking Dreg |

Public event 41 "Sunstorm Village" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 19 | TalkTo | 1 | TG3881 | WL14234 (302.5, -953.6, 3106.9) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Sunstorm Village |
| 50 | Exterminate | 0 |  |  | 0 | main | Kill the Sunstorm Warmongers: Aid the Bonebreaker Draken by killing Sunstorm Warmongers |
| 51 | TalkTo | 1 | TG3881 | WL14234 (302.5, -953.6, 3106.9) r32 | 0 | main | Return to the Caravan |
| 65 | Exterminate | 0 |  |  | 0 | main | Kill the Bonebreaker Warmongers: Aid the Sunstorm Draken by killing Bonebreaker Warmongers |

Public event 45 "The Flight to Seaview Plateau" (type 11, zone 377, parent event 53, fails after 30s):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 57 | ParticipantsInTriggerVolume | 0 | TG2478: 22681, 22591, 22583, 22680, 61841, 61842 | WL15595 (1731.5, -789.0, 2520.4) | 0 | main | Board the Protostar Ship: Gather at the Protostar Ship |

Public event 46 "The Flight to Safety" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 56 | ParticipantsInTriggerVolume | 0 | TG2479: 9636, 9637, 9773 | WL15596 (3064.9, -866.6, 4017.1) | 0 | main | Board the Abandoned Ship: Gather at the Abandoned Ship |

Public event 47 "The Flight to Safety" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 55 | ParticipantsInTriggerVolume | 0 | TG2476: 23450, 23456, 61496, 61528 | WL15597 (1553.7, -971.2, 4266.2) | 0 | main | Board the Marauder Ship: Gather at the Marauder Ship in Uboshwa |

Public event 48 "Nelly's Fill-'Em-Up" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 30 | TalkTo | 1 | TG3881 | WL14248 (2709.2, -846.3, 3318.2) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Nelly's Fill-Em-Up |
| 58 | ActivateTargetGroup | 10 | TG2174 | WL24985 (2686.7, -850.6, 3416.1) r69 | 0 | main | Rescue Hostages: Rescue Hostages from Blisterbone Dreg |
| 982 | TimedWin | 1 | TG2174 | WL24985 (2686.7, -850.6, 3416.1) r69 | 0 | main, 240s limit | Time till Execution: Time until the Dreg execute the hostages |

Public event 50 "Bonebreaker Village" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 18 | TalkTo | 1 | TG3881 | WL14233 (915.3, -852.1, 2346.3) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Bonebreaker Village |
| 38 | TalkTo | 1 | TG4320 | WL15341 (999.3, -826.3, 2036.6) | 0 | main | Talk to Ikmeer: Talk to Ikmeer, the Bonebreaker Clanlord |
| 39 | TalkTo | 1 | TG3881 | WL14233 (915.3, -852.1, 2346.3) r32 | 0 | main | Talk to Caravan Master Braithwait |
| 63 | Exterminate | 0 |  | WL15319 (922.0, -843.7, 2180.6) | 0 | main | Kill the Dreg: Defend Bonebreaker Village |
| 824 | Script | 1 |  | WL15319 (922.0, -843.7, 2180.6) | 0 | main | Defeat Ob'mar |

Public event 51 "Dusthaven" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 31 | TalkTo | 1 | TG3881 | WL14250 (2689.1, -870.0, 3797.4) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Dusthaven |
| 64 | Exterminate | 0 | TG2174 |  | 0 | main | Kill the Blacksun Marauders: Eliminate groups of Blacksun Marauders |
| 861 | DefendObjectiveUnit | 0 | TG2174 |  | 0 | optional | Save the Stills: Save the Stills from the Blacksun Marauders |

Public event 53 "The Malgrave Trail" (type 7, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 66 | Script | 1 |  |  | 0 | main | Lead the caravan to Fort Westwatch safely |
| 680 | Script | 0 |  |  | 0 | main | Hidden objective to hold script: Hidden, you will never see this |
| 947 | Exterminate | 0 | TG4038 |  | 0 | main | Clear out all the Spiders in the Abandoned Mine |
| 948 | Turnstile | 0 | TG4062 |  | 0 | main | Exit the Abandoned Mine |
| 952 | VirtualCollect | 999 | TG273 |  | 0 | main | Get $m(vitem=273) |
| 953 | VirtualCollect | 999 | TG274 |  | 0 | main | Get $m(vitem=274) |
| 959 | Turnstile | 0 | TG4089 | WL15594 (2198.6, -867.8, 3747.5) | 0 | main | Go through the Teleporter: Go through the Teleporter to reach your next destination |
| 2865 | Script | 1 |  |  | 0 | main |  |
| 5187 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the adventure: Guide the rookie through the adventure for extra rewards! |
| 5222 | Script | 1 |  |  | 0 | main |  |
| 5223 | Script | 1 |  |  | 0 | main |  |
| 5224 | Script | 1 |  |  | 0 | main |  |

Public event 54 "Uboshwa" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 34 | TalkTo | 1 | TG3881 | WL13667 (1619.2, -970.3, 4151.0) | 0 | main | Speak to Caravan Master Braithwait: Gather at Uboshwa |
| 67 | Exterminate | 0 | TG2174 | WL14253 (1606.2, -976.9, 4197.7) r19 | 0 | main | Kill the Blacksun Marauders: Save the Lopp village from Blacksun Marauders |

Public event 55 "Sandyhive" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 32 | TalkTo | 1 | TG3881 | WL14251 (2336.5, -901.7, 4052.5) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Sandyhive |
| 68 | Exterminate | 0 | TG2174 |  | 0 | main | Kill Blisterbone Torchers |
| 4530 | Exterminate | 0 | TG2174 |  | 0 | main | Exterminate the $m(creature=68168): Exterminate the $m(creature=68168) swarming the caravan |

Public event 56 "Exodus" (type 11, zone 377):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 69 | TalkTo | 8 | TG1951 |  | 0 | main | Rally the Survivors at the Town Center |
| 70 | TalkTo | 1 | TG3881 | WL15846 (3075.9, -778.0, 2929.9) | 0 | main | Talk to $(creature=33173): Talk to $(creature=33173) in Thirsty Creek |
| 71 | TalkTo | 1 | TG3881 | WL15733 (3101.0, -777.9, 2896.3) | 0 | main | Talk to $(creature=33173) : Talk to $(creature=33173) near the kurg |
| 72 | TimedWin | 1 | TG2496 | WL15846 (3075.9, -778.0, 2929.9) | 0 | main, 19s limit | Listen to $(creature=33173): Listen to $p(creature=33173) story |
| 73 | Script | 1 | TG2497: 23634 | WL15735 (3096.3, -772.0, 2725.3) | 0 | main | Rally the Survivors around the Inn |
| 74 | Script | 1 | TG2498 |  | 0 | main | Rally the Survivors near the Wrecked Ship |
| 175 | TalkTo | 1 | TG3881 | WL15759 (3045.9, -772.2, 2740.3) | 0 | main | Talk to Caravan Master Braithwait: Talk to Caravan Master Braithwait in the Town Center |
| 186 | ActivateTargetGroup | 15 | TG2199 |  | 0 | main | Help load Supplies onto the Kurg: Collect Kurg Feed Sacks, Water Barrels, and Food Crates |

Public event 77 "Seaview Plateau" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 28 | TalkTo | 1 | TG3881 | WL46418 (1381.2, -908.9, 3979.4) | 0 | main | Speak to Caravan Master Braithwait: Gather atop Seaview Plateau |
| 172 | Exterminate | 0 | TG3768 | WL14246 (1446.3, -909.5, 3967.6) r32 | 0 | main | Defeat the Elemental Horror |

Public event 79 "Skywing Village" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 24 | TalkTo | 1 | TG3881 |  | 0 | main | Speak to Caravan Master Braithwait: Gather at Skywing Village |
| 174 | Exterminate | 0 | TG2174 | WL14242 (815.3, -947.0, 3732.4) r32 | 0 | main | Survive the Skywing Murgh onslaught: Survive the attacking waves of Skywing Murgh |
| 954 | TalkTo | 1 | TG4107 |  | 0 | main | Speak to the Falkrin Leader: Open a line of dialog with the Falkrin |

Public event 82 "Blisterbone Staging Grounds" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 33 | TalkTo | 1 | TG3881 | WL14252 (1932.0, -942.7, 3768.9) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at the Blisterbone Staging Grounds |
| 180 | ActivateTargetGroupChecklist | 6 | TG2189: 21398 |  | 0 | main | Destroy Weapons Caches: Destroy Blisterbone Weapons Caches |
| 181 | KillTargetGroup | 1 | TG2195: 19818 | WL26230 (1814.9, -955.1, 3821.1) | 0 | main | Kill the Blisterbone Dreglord |
| 880 | ActivateTargetGroup | 1 | TG4038 | WL27359 (1826.1, -954.0, 3843.0) | 0 | main | Call out the Blisterbone Dreglord |
| 997 | TalkTo | 1 | TG3881 | WL28481 (2049.6, -925.9, 3646.9) | 0 | main | Speak to Caravan Master Braithwait |

Public event 101 "Braithwait Ranch" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 20 | TalkTo | 0 | TG3881 | WL14235 (2795.8, -758.5, 2516.2) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Braithwait Ranch |
| 243 | DefendObjectiveUnit | 0 | TG2433 | WL49628 (2725.6, -759.1, 2409.0) r75 | 0 | main | Defend Braithwait's roan |
| 247 | Script | 7 | TG2433: 20387 | WL49628 (2725.6, -759.1, 2409.0) r75 | 0 | main | Douse Burning Hay Bales: Use a Fire Extinguisher to douse Burning Hay Bales |
| 2262 | ActivateTargetGroup | 1 | TG8103 | WL42092 (2827.1, -757.5, 2541.1) | 0 | main | Gather Salvaged Hay: Gather up the Hay that Braithwait salvaged from his ranch |
| 2263 | ActivateTargetGroup | 1 | TG8102 | WL42092 (2827.1, -757.5, 2541.1) | 0 | main | Gather Leftover Water: Gather up the Leftover Water not used to fight the fires |
| 2264 | ActivateTargetGroup | 1 | TG8104 | WL42092 (2827.1, -757.5, 2541.1) | 0 | main | Gather Butchered Roan Meat: Gather up the Butchered Roan Meat that Braithwait prepared |

Public event 102 "Greenleaf Ridge" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 25 | TalkTo | 1 | TG3881 | WL14243 (2468.3, -821.0, 3119.4) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Greenleaf Ridge |
| 246 | TimedWin | 0 |  | WL14243 (2468.3, -821.0, 3119.4) r32 | 0 | main, 180s limit | Defend the Well: Defend the Well until all the water is pumped |
| 1528 | Script | 25 |  | WL14243 (2468.3, -821.0, 3119.4) r32 | 0 | main | Well Water remaining: Water remaining in the Well |
| 2279 | Exterminate | 0 |  | WL14243 (2468.3, -821.0, 3119.4) r32 | 0 | main | Kill the remaining Stemdragons: Kill the remaining Stemdragons in Greenleaf Ridge |

Public event 103 "Granite Lake" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 15 | TalkTo | 1 | TG3881 | WL14230 (3075.7, -786.4, 2283.9) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Granite Lake |
| 244 | Exterminate | 0 | TG2396 | WL14230 (3075.7, -786.4, 2283.9) r32 | 0 | main | Survive the Blisterbone ambush: Defeat all waves of attacking Blisterbone Dreg |

Public event 104 "Skywing Outpost" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 23 | TalkTo | 1 | TG3881 | WL14238 (1464.3, -896.5, 3077.4) r32 | 0 | main | Speak to Caravan Master Braithwait: Gather at Skywing Outpost |
| 245 | Script | 1 |  |  | 0 | main | Find and defeat Ob'mar |
| 800 | KillTargetGroup | 1 | TG4131: 34427 | WL25125 (1363.5, -881.3, 3138.3) | 0 | main | Defeat the Skywing Stormmother |
| 4472 | TimedWin | 0 | TG3881 | WL14238 (1464.3, -896.5, 3077.4) r32 | 0 | main, 346s limit | Race the brewing lightning storm |

Public event 219 "Lost Caravan Member" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 795 | Script | 1 |  |  | 0 | main, 60s limit | Find the lost Caravan Member |

Public event 220 "Hunting" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 796 | TimedWin | 1 |  |  | 0 | main, 150s limit | Hunt for Food: Hunt the Local Fauna for Food |

Public event 234 "Dropped Supplies" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 849 | Exterminate | 0 |  |  | 0 | main, 60s limit | Recover the dropped Supplies |

Public event 239 "Extinguish Fire in Your Camp" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 950 | Exterminate | 0 |  |  | 0 | main | Put out fires and burning Caravan Members: Use Fire Extinguishers to douse fires and burning Caravan Members |

Public event 513 "Ambushed!" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 2248 | Exterminate | 0 |  |  | 0 | main | Kill Dreg Ambushers: Kill Dreg Ambushers attacking Caravan Members |

Public event 514 "Chompacabra Attack!" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 2249 | Script | 3 | TG2174: 19735, 19736 |  | 0 | main | Chompacabra waves thwarted: Defend the Caravan's Supplies from attacking chompacabras |

Public event 515 "Supply Thief!" (type 11, zone 377, parent event 53):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 2250 | KillEventObjectiveUnit | 0 |  |  | 0 | main, 45s limit | Catch the $(creature=53153): Catch the $(creature=53153) making off with the caravan supplies |

## Encounters

| Boss | Creature2 (derived) | Notes |
|---|---|---|
| Gurk and Murk, the Blacksun Bash Brothers (Uboshwa) | 20828, 20814 | Veteran 1,663,332 HP each; Smash, Clobber, Sweeping Strike, Directed Rage (reference http://web.archive.org/web/20150416120319/http://www.jabbithole.com/npcs/gurk-24-veteran); waves of Blacksun Evoker, Equalizer, Wrecker, Pounder; "no special skills other than telegraphs" ([WOA]) |
| Elemental Horror (Seaview Plateau) | 20584 | Summoned by a Pell; veteran 616,528 HP; Elemental Strike, Splattering Slime, Muck Rake (reference, Jabbithole); Crazy Spinning Attack chases a player (interrupt); Split into four taunt-immune copies whose damage carries over (reference, [WOA]) |
| Blisterbone Dreglord (Blisterbone Staging Grounds) | 19818 | Veteran 764,752 HP; Mortar, Longshot, Shell Storm, Plasma Shot, Burning Flames, Bleed (reference http://web.archive.org/web/20150416184441/http://www.jabbithole.com/npcs/blisterbone-dreglord-24-veteran) |
| Ob'mar (Dregg boss) | 19665 | Derived only |
| Skywing Stormmother | 34427 | Derived only (group champion) |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Reckless Charge | 39352 | TD2170 (circle r3) | cast 3s | ->s39420 | `Murk & Gurk - Malgrave Adventures - Base n` | derived |
| Confused Rage | 39382 |   |  | VulnerabilityWithAct 10s, proc | `Murk & Gurk - Malgrave Adventures - Confused Rage n` | derived |
| Reckless Charge Proxy - Charge | 39420 | TD2236 (circle r3) |  | dmg phys 2, forced move, Knockdown 2s | `Murk & Gurk - Malgrave Adventures - Proxy n` | derived |
| Mourning | 39529 |   | chan 1.1s | VulnerabilityWithAct, proc | `Murk & Gurk - Malgrave Adventures - Mourning` | derived |
| Grund Smash | 39558 | TD2234 (rect 3w x 25l) | cast 3s | ->s39559 | `Murk & Gurk - Malgrave Adventures - Base n` | derived |
| Grund Smash Proxy - Shockwave | 39559 | TD2231+3 (rect 3w x 8l x3; rect 3w x 25l) |  | dmg phys 2/2/2, ->s39549, forced move, Knockdown 2s | `Murk & Gurk - Malgrave Adventures - Proxy n` | derived |
| Reckless Charge | 66147 | TD2170 (circle r3) | cast 3s | ->s69234 | `(at) Murk & Gurk - Malgrave Adventures - Base n` | derived |
| Mourning | 66149 |   | chan 1.1s | VulnerabilityWithAct, proc | `Murk & Gurk - Malgrave Adventures - Mourning` | derived |
| Grund Smash | 66150 | TD2234 (rect 3w x 25l) | cast 3s | ->s69237 | `(at) Murk & Gurk - Malgrave Adventures - Base n` | derived |
| Confused Rage | 69233 |   |  | VulnerabilityWithAct 10s, proc | `Murk & Gurk - Malgrave Adventures - Confused Rage n` | derived |
| Reckless Charge Proxy - Charge | 69234 | TD2236 (circle r3) |  | forced move, ->s39549, Knockdown 2s | `Murk & Gurk - Malgrave Adventures - Proxy n` | derived |
| Grund Smash Proxy - Shockwave | 69237 | TD2231+3 (rect 3w x 8l x3; rect 3w x 25l) |  | ->s39549, forced move, Knockdown 2s | `Murk & Gurk - Malgrave Adventures - Proxy n` | derived |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Elemental Leech - Var 1 | 28545 |   |  | dmg magic 0, MoveSpeed=0.5 | `Elemental Leech - Little Tar Monster - Malgrave Adventure [O]` | derived |
| Elemental Leech - Var 2 | 28548 |   |  | dmg magic 0, MoveSpeed=0.5 | `Elemental Leech - Little Tar Monster - Malgrave Adventure [W]` | derived |
| Elemental Split | 28558 |   | cast 1.5s | scale | `Elemental Split - Scientist 4 - Malgrave Adventure` | derived |
| Elemental Strike | 65802 |   |  | dmg magic 0.5, dmg phys 0.5 | `Elemental Strike - Var 1 (at) Big Tar Monster - Malgrave Adventure [AA]` | derived |
| Elemental Leech | 65803 |   |  | dmg magic 0.5, MoveSpeed=0.5 | `Elemental Leech - Var 1 (at) Little Tar Monster - Malgrave Adventure [AA]` | derived |
| Elemental Strike | 65804 |   |  | dmg magic 0.5, dmg phys 0.5 | `Elemental Strike - Var 2 (at) Big Tar Monster - Malgrave Adventure [AA]` | derived |
| Elemental Leech | 65805 |   |  | dmg magic 0.5, MoveSpeed=0.5 | `Elemental Leech - Var 2 (at) Little Tar Monster - Malgrave Adventure [AA]` | derived |

See "Implementation status" below.

## Trash

Ambush packs: Blisterbone Pariah, Meatfiend, Junker, Runt, Raider, Skinner, Freak
(reference, [JH] `ambushed-513`); chompacabras raid the caravan (reference,
[WOA]).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Wilderness Scout Training | 27660 |   |  | MoveSpeed=1.1 | `Malgrave Adventure - Fake NPC Explorer Path` | derived |
| Out of Kurg Feed | 27679 |   |  | MoveSpeed=0.75 | `Malgrave Adventure - Out of Kurg Feed Move Speed Decrease` | derived |
| Break Camp Name Change | 27906 |   |  |  | `Malgrave Adventure - Break Camp - Name Change` | derived |
| Able to Break Camp | 27934 |   |  |  | `Malgrave Adventure - Able to Break Camp` | derived |
| Caravan Defense Shot | 27938 |   |  | dmg phys 1.15, prop8=0 | `Caravan Defense Shot - Malgrave Adventure [AA]` | derived |
| Accuse | 28041 |   | cast 1s, cd 3s |  | `Accuse - Malgrave Adventure - Settler 3` | derived |
| Carrying Field Focuser | 28048 |   |  |  | `Carrying Field Focuser - Malgrave Adventure - Scientist 2` | derived |
| Carrying Fuel Cell | 28049 |   |  |  | `Carrying  Fuel Source - Malgrave Adventure - Scientist 2` | derived |
| Carrying Matter Converger | 28050 |   |  |  | `Carrying Matter Converger - Malgrave Adventure - Scientist 2` | derived |
| Carrying Pipe | 28101 |   |  |  | `Explorer 2 - Malgrave Adventure - Carrying Pipe` | derived |
| Carrying Bucket | 28102 |   |  |  | `Explorer 2 - Malgrave Adventure - Carrying Bucket` | derived |
| Carrying Wheel | 28103 |   |  |  | `Explorer 2 - Malgrave Adventure - Carrying Wheel` | derived |
| Free Hostage | 28135 |   | cast 1s |  | `Free Hostage - Soldier 1 - Malgrave Adventure` | derived |
| Carrying Turret | 28167 |   |  | despawn | `Carrying Turret - Malgrave Adventure - [Scientist 5]` | derived |
| Carrying Mine | 28168 |   |  | despawn | `Carrying Mine - Malgrave Adventure - [Scientist 5]` | derived |
| Leading Freebot | 28180 |   |  |  | `Leading Freebot - Malgrave Adventure - [Scientist 5]` | derived |
| Armed to the Teeth | 28236 |   |  |  | `Malgrave Adventure - Fake NPC Soldier Path - Path Buff - Soldier` | derived |
| Fake NPC Settler Path | 28237 |   |  |  | `Malgrave Adventure - Fake NPC Settler Path` | derived |
| Fake NPC Scientist Path | 28238 |   |  |  | `Malgrave Adventure - Fake NPC Scientist Path` | derived |
| Fake NPC Explorer Path | 28239 |   |  |  | `Malgrave Adventure - Fake NPC Explorer Path` | derived |
| Turret Blast | 28340 | TD9162 (cone 20l 30deg) | chan 3s | dmg phys 0 | `Turret Blast - Malgrave Adventure - [Scientist 5] [O]` | derived |
| Fire | 28382 | TD7372 (circle r1) |  | dmg magic DoT 0, ->s28384 | `Fire - Malgrave Adventure - Camp Fire` | derived |
| On Fire | 28384 | TD7372 (circle r1) |  | dmg magic DoT 0 | `On Fire - Malgrave Adventure - Camp Fire [O]` | derived |
| On Fire | 28385 | TD10815 (circle r0.5) |  | dmg magic 1 | `On Fire - Malgrave Adventure - Camp Fire - Players [W]` | derived |
| Caravan Event Action Bar | 28449 |   |  |  | `Caravan Event Action Bar - Malgrave Adventure` | derived |
| Lost Caravan Member Name Change | 28497 |   |  |  | `Malgrave Adventure - Lost Caravan Member - Name Change` | derived |
| On Fire | 28498 |   |  | dmg magic DoT 0 | `On Fire - Malgrave Adventure - Settler 1` | derived |
| Honey Sucker | 28520 |   | chan 13s |  | `Honey Sucker - Malgrave Adventure - Scientist 3` | derived |
| Honey Sucker End Proxy | 28533 |   |  |  | `Honey Sucker End Proxy - Malgrave Adventure - Scientist 3` | derived |
| Dreg Rename | 28538 |   |  | prop102=1.1, AssaultRating=1.85 | `Dregg Rename - Soldier SetPiece 3 - Malgrave Adventure` | derived |
| Flaming Tar | 28544 |   |  | dmg magic DoT 0.01 | `Flaming Tar - Scientist 4 - Malgrave Adventure [O]` | derived |
| Resource Collection Message Lock | 28589 |   |  |  | `Resource Collection Message Lock - Malgrave Adventure` | derived |
| Still Flame Thrower | 28697 | TD1371 (circle r10) | chan 16s | dmg phys 0.05, dmg magic 0 | `Alcohol Fire - Soldier 2 - Malgrave Adventure` | derived |
| Draken Strike | 28698 |   |  | dmg phys 5 | `Draken Strike - Flavor - Malgrave Adventure - Explorer 5` | derived |
| Draken War Cry | 28709 |   |  | prop138=2 | `Draken War Cry - Malgrave Adventure - Explorer 5` | derived |
| Security Zapper | 28782 | TD1172 (circle r3) | cast 3s, cd 8s | dmg tech 0, Knockdown 1s | `Security Zapper - Malgrave Adventure - Explorer 2` | derived |
| Kurg Feed Collected | 35803 |   |  |  | `Kurg Feed Collected - Malgrave Adventure Loot Spell` | derived |
| Add Food | 35830 |   |  |  | `Add Food - Malgrave Adventure - Resource Remote [Used by Actionbar 310, indirect reference]` | derived |
| Add Water | 35831 |   |  |  | `Add Water - Malgrave Adventure - Resource Remote [Used by Actionbar 310, indirect reference]` | derived |
| Add Kurg Feed | 35833 |   |  |  | `Add Kurg Feed - Malgrave Adventure -Resource Remote [Used by Actionbar 310, indirect reference]` | derived |
| Medical Grenade | 35834 |   | cd 2s |  | `Medical Grenade - Malgrave Adventure - NO REAGENTS Resource Remote [Used by Actionbar 310, indirect reference]` | derived |
| Bug Bomb | 35835 |   |  | ->s28295 | `Malgrave Adventure - Bug Bomb - NO REAGENTS Resource Remote [Used by Actionbar 310, indirect reference]` | derived |
| Malgrave Resource Testing Bar | 35837 |   |  |  | `Malgrave Resource Remote - Malgrave Adventure` | derived |
| Remove Malgrave Resource Testing Bar | 35840 |   |  |  | `Remove Malgrave Resource Remote - Malgrave Adventure [Used by Actionbar 310, indirect reference]` | derived |
| Lost Caravan Member Signal Ping | 35904 |   |  |  | `Lost Caravan Member Signal Ping - Malgrave Adventure` | derived |
| Old Land Mine Explosion | 35979 | TD2511 (circle r10) | cast 1.5s | dmg tech 2/2, forced move | `Old Landmine Explosion - Malgrave Adventure - Scientist Setpiece 3 [M]` | derived |
| Chief Vezrek Appearance | 36015 |   |  |  | `Chief Vezrek Appearance - Malgrave Adventure - Explorer 3` | derived |
| Questioning Draken | 36029 |   | cast 2s |  | `Questioning Draken - Malgrave Adventure - Explorer 3` | derived |
| Storm Shield | 36043 |   |  | ->s36046 | `Storm Shield - Settler 4 - Malgrave Adventure` | derived |
| Storm Shield | 36046 |   |  | dmg phys 0.05, forced move | `Storm Shield Proxy - Settler 4 - Malgrave Adventure [O]` | derived |
| Dust Devil | 36115 | TD1149 (circle r12) |  | MoveSpeed=0.7, ->s36116 | `Small Dust Devil - Settler 4 - Malgrave Adventure` | derived |
| Dust Devil | 36116 | TD1150 (circle r3.5) |  | dmg magic 0.25, forced move, prop134=0 | `Small Dust Devil - Settler 4 - Malgrave Adventure` | derived |
| Dust Devil | 36117 |   |  | MoveSpeed=0.5 | `Small Dust Devil - Settler 4 - Malgrave Adventure` | derived |
| Malgrave Adventure - Explorer Route Music | 36201 |   |  |  | `Malgrave Adventure - Explorer Route Music` | derived |
| Malgrave Adventure - Settler Route Music | 36202 |   |  |  | `Malgrave Adventure - Settler Route Music` | derived |
| Malgrave Adventure - Scientist Route Music | 36203 |   |  |  | `Malgrave Adventure - Scientist Route Music` | derived |
| Malgrave Adventure - Soldier Route Music | 36204 |   |  |  | `Malgrave Adventure - Soldier Route Music` | derived |
| Channeling Storm | 36210 |   |  |  | `Storm Beam Proxy - Settler 4 - Malgrave Adventure` | derived |
| Sunstorm Warmonger | 36460 |   |  | scale, AssaultRating=4N, prop7=2.5N, prop42=1.2, InterruptArmor=2, AssaultRating=5V, prop7=3.5V | `Sunstorm Warmonger Disguise - Explorer 5 - Malgrave Adventure` | derived |
| Malgrave Adventure - Camping Music | 36515 |   |  |  | `Malgrave Adventure - Camping Music` | derived |
| Malgrave Adventure - Resource Rush Music - Normal | 36516 |   |  |  | `Malgrave Adventure - Resource Rush Music - Normal` | derived |
| Malgrave Adventure - Resource Rush Music - Fast | 36517 |   |  |  | `Malgrave Adventure - Resource Rush Music - Fast` | derived |
| Malgrave Adventure - Resource Rush Music - Faster | 36518 |   |  |  | `Malgrave Adventure - Resource Rush Music - Faster` | derived |
| Activating Thumper | 36596 |   | cast 2s |  | `Activating Thumper - Malgrave Adventure - Scientist 1` | derived |
| Protection of the Stormcaller | 36642 |   |  |  | `Immune to Damage - Malgrave Adventure - Explorer 4` | derived |
| Treading Lightly | 36830 |   |  | MoveSpeed=0.55 | `Treading Lightly - Scientist 3 - Malgrave Adventure` | derived |
| Proximity Mine Explosion | 36903 | TD1371 (circle r10) | cast 1.5s | dmg tech 0, despawn, Knockdown 2s | `Proximity Mine Explosion - Malgrave Adventure - [Scientist 5] [O]` | derived |
| Munitions Cache Explosion | 37305 | TD1485 (circle r20) | cast 3s | dmg tech 0, Knockdown 2s, summon c55039, despawn | `Munitions Cache Explosion - Malgrave Adventure - Soldier 4 [O]` | derived |
| Officer's Shields | 38070 |   |  | prop41=2150, prop41=2000 | `Malgrave Adventure - Officer Shields Buff - Path Buff - Soldier` | derived |
| Tactical Leadership | 38075 |   |  |  | `Malgrave Adventure - Fake NPC Soldier Path - Officer - Path Buff - Soldier` | derived |
| Flashlight | 38089 |   |  |  | `Malgrave Adventure - Fake NPC Settler Path - Flashlight` | derived |
| Land Mine Camouflage | 38151 |   |  |  | `Landmine Camouflage - Scientist 3 - Malgrave Adventure` | derived |
| Land Mine - Enemy Detected | 38152 |   |  | ->s35979 | `Landmine - Enemy Detected - Scientist 3 - Malgrave Adventure` | derived |
| Placing Pipe | 38171 |   | cast 2s |  | `Placing Pipe - Malgrave Adventure - Explorer Setpiece 2` | derived |
| Placing Bucket | 38172 |   | cast 2s |  | `Placing Bucket - Malgrave Adventure - Explorer Setpiece 2` | derived |
| Placing Wheel | 38173 |   | cast 2s |  | `Placing Wheel - Malgrave Adventure - Explorer Setpiece 2` | derived |
| Medical Care | 38174 |   |  | prop7=1.2, prop40=1.2 | `Malgrave Adventure - Fake NPC Scientist Path - Fluff Buff` | derived |
| Cry Pose - Caravan In Danger - Malgrave Adventure | 38181 |   |  |  | `Cry Pose - Caravan In Danger - Malgrave Adventure` | derived |
| Cry Kneeling Pose - Caravan In Danger - Malgrave Adventure | 38182 |   |  |  | `Cry Kneeling Pose - Caravan In Danger - Malgrave Adventure` | derived |
| Cower Pose - Caravan In Danger - Malgrave Adventure | 38184 |   |  |  | `Cower Pose - Caravan In Danger - Malgrave Adventure` | derived |
| Kneel Pose - Caravan In Danger - Malgrave Adventure | 38185 |   |  |  | `Kneel Pose - Caravan In Danger - Malgrave Adventure` | derived |
| Default Ready Pose - Caravan In Danger - Malgrave Adventure | 38186 |   |  |  | `Default Ready Pose - Caravan In Danger - Malgrave Adventure` | derived |
| Sleep Pose - Caravan NO Danger - Malgrave Adventure | 38187 |   |  |  | `Sleep Pose - Caravan NO Danger - Malgrave Adventure` | derived |
| Cheer Pose - Caravan NO Danger - Malgrave Adventure | 38194 |   |  |  | `Cheer Pose - Caravan NO Danger - Malgrave Adventure` | derived |
| Drink Pose - Caravan NO Danger - Malgrave Adventure | 38196 |   |  |  | `Drink Pose - Caravan NO Danger - Malgrave Adventure` | derived |
| Use Kneeling - Caravan NO Danger - Malgrave Adventure | 38197 |   |  |  | `Use Kneeling - Caravan NO Danger - Malgrave Adventure` | derived |
| Eat - Caravan NO Danger - Malgrave Adventure | 38204 |   |  |  | `Eat - Caravan NO Danger - Malgrave Adventure` | derived |
| Caravan Formation Poses- Malgrave Adventure | 38217 |   |  | ->s38181, ->s38187 | `Caravan Formation Poses - Malgrave Adventure` | derived |
| Soldier Ready - Caravan In Danger - Malgrave Adventure | 38218 |   |  |  | `Soldier Ready - Caravan In Danger - Malgrave Adventure` | derived |
| Remove Caravan Poses - Malgrave Adventure | 38219 |   |  |  | `Remove Caravan Poses - Malgrave Adventure` | derived |
| Storage Space | 38232 |   |  |  | `Malgrave Adventure - Fake NPC Settler Path - Fluff Buff` | derived |
| Placing Matter Converger | 38270 |   | cast 2s |  | `Placing Matter Converger - Malgrave Adventure - Scientist Setpiece 2` | derived |
| Placing Field Focuser | 38271 |   | cast 2s |  | `Placing Field Focuser - Malgrave Adventure - Scientist Setpiece 2` | derived |
| Placing Fuel Cell | 38272 |   | cast 2s |  | `Placing Fuel Source - Malgrave Adventure - Scientist Setpiece 2` | derived |
| Malgrave Adventure - Invisible Convo Unit - Campfire Display | 38409 |   |  |  | `Malgrave Adventure - Invisible Convo Unit - Campfire Display` | derived |
| Turret Range Indicator | 38429 | TD1441 (cone 20l 30deg) | chan 3s |  | `Turret Range Indicator - Malgrave Adventure - [Scientist 5]` | derived |
| Burning Fuel | 38971 |   | chan 2s | dmg magic 0.1 | `Oil Slick - Malgrave Adventure - Soldier 1 [O]` | derived |
| Fire | 38977 |   |  | ->s28385 | `Fire - Malgrave Adventure - Settler 1 Fire` | derived |
| Scrap Armor | 39000 |   |  | DmgTakenPhys=0.99, DmgTakenTech=0.99, DmgTakenMagic=0.99 | `Scrap Armor - Malgrave Adventure - Soldier 1` | derived |
| Fire Extinguisher | 39073 | TD2482 (cone 15l 45deg) | chan 8s, cd 1s |  | `Fire Extinguisher - Camp Fire - Malgrave Adventure` | derived |
| Fuel Explosion | 39266 | TD2017 (circle r5) | cd 10s | dmg magic 0.2/0.2, ->s38971, despawn | `Oil Slick - Malgrave Adventure - Soldier 1 [O]` | derived |
| Rigged to Blow | 39280 |   |  |  | `Rigged to Blow - Soldier 1 - Malgrave Adventure` | derived |
| Detonate Hostage | 39300 | TD2151 (circle r3) | cast 5s | dmg magic 0.3 | `Detonate Hostage - Soldier 1 - Malgrave Adventure` | derived |
| Caravan Member - Name Change - Malgrave Adventure | 39306 |   |  |  | `Caravan Member - Name Change - Malgrave Adventure` | derived |
| Explosive Knockback | 39452 | TD2203 (circle r30) |  | forced move, ->s28351, MoveSpeed=0.5, despawn | `Explosive Knockback - Explorer 1 - Malgrave Adventure` | derived |
| Aflame | 39563 |   |  | dmg magic DoT 0 | `Aflame (proxy) - Scientist 4 - Malgrave Adventure` | derived |
| Sit Pose - Caravan Camping - Malgrave Adventure | 39961 |   |  |  | `Sit Pose - Caravan Camping - Malgrave Adventure` | derived |
| Talk Pose - Caravan Camping - Malgrave Adventure | 39962 |   |  |  | `Talk Pose - Caravan Camping - Malgrave Adventure` | derived |
| Wound Pose - Caravan Camping - Malgrave Adventure | 39963 |   |  |  | `Wound Pose - Caravan Camping - Malgrave Adventure` | derived |
| Use Pose - Caravan Camping - Malgrave Adventure | 39964 |   |  |  | `Use Pose - Caravan Camping - Malgrave Adventure` | derived |
| Repaired Well | 40110 |   |  |  | `Repaired Well - Explorer 2 - Malgrave Adventure` | derived |
| Remove Path Intro Visuals | 40168 |   |  |  | `Remove Path Intro Visuals - Malgrave Adventure` | derived |
| Carrying Resources | 44115 |   |  | ->s44133, ->s44132, ->s44134, ->s44135 | `Carrying Resources - Malgrave Adventure` | derived |
| Drop Resources | 44117 |   |  | summon c20119, summon c20097, summon c20084 | `Drop Resources - Malgrave Adventure` | derived |
| Remove Carried Resources | 44120 |   |  |  | `Remove Carrying Resources - Malgrave Adventure` | derived |
| Carrying Water Barrel | 44132 |   |  | despawn | `Carrying Resources - Water - Malgrave Adventure` | derived |
| Carrying Food Crate | 44133 |   |  | despawn | `Carrying Resources - Food - Malgrave Adventure` | derived |
| Carrying Hay Bale | 44134 |   |  | despawn | `Carrying Resources - Fodder - Malgrave Adventure` | derived |
| Carrying Feed Sack | 44135 |   |  | despawn | `Carrying Resources - Fodder - Malgrave Adventure` | derived |
| Carrying Rotten Food Crate | 56551 |   |  | despawn | `Carrying Rotten Resources - Food - Malgrave Adventure` | derived |
| Gathering | 56564 |   | cast 1s | despawn | `Resource Gather (Shared) - Malgrave Adventure` | derived |
| Scrap Armor | 56615 |   |  | DmgTakenPhys=0.98, DmgTakenTech=0.98, DmgTakenMagic=0.98 | `Scrap Armor - Veteran - Malgrave Adventure - Soldier 1` | derived |
| Awakening Spirits | 56761 |   | cast 3s | summon c53141 | `Awakening Spirits 1 - Explorer 3 - Malgrave Adventure` | derived |
| Awakening Spirits | 56762 |   | cast 3s | summon c53141 | `Awakening Spirits 2 - Explorer 3 - Malgrave Adventure` | derived |
| Awakening Spirits | 56763 |   | cd 60s | ->s56761, ->s56762 | `Awakening Spirits Base - Explorer 3 - Malgrave Adventure` | derived |
| Mimic - Distraught Spirit | 56941 |   |  |  | `Mimic - Explorer 3 - Malgrave Adventure - CLD` | derived |
| Spirit World | 57058 |   | cast 2s | DisableCinematic 3.5s | `Spirit Sky - Explorer 3 - Malgrave Adventure` | derived |
| Spirit World | 57257 |   | cast 2s |  | `Spirit Sky - Quick - Explorer 3 - Malgrave Adventure` | derived |
| Mimic - Benign Spirit | 57847 |   |  |  | `Mimic - Explorer 3 - Malgrave Adventure - CLD` | derived |
| Soldier 2 Setup | 58700 |   |  | prop8=0 | `Soldier 2 Setup - Malgrave Adventure` | derived |
| Firestorm | 59465 | TD14255+5 (circle r6; circle r3 x4; ring 12-15) | cast 3s | dmg magic 1/1.3, npc delay 500ms | `(at) Firestorm - Scientist 4 - Malgrave Adventure` | derived |
| Place Defenses | 70579 |   |  | summon c19780, summon c19864 | `Place Defenses - Malgrave Adventure - [Scientist 5]` | derived |
| Doused | 76822 |   |  |  | `Doused - Malgrave Adventure - Camp Fire` | derived |
| Burning | 76824 |   |  | dmg magic DoT 0 | `On Fire (proxy) - Malgrave Adventure - Camp Fire [O]` | derived |
| Obstacle Creator Buff | 77010 |   |  | ->s77012 | `Obstacle Creator Buff - Kurg - Malgrave Adventure` | derived |
| Obstacle Creator Buff | 77012 |   |  |  | `Obstacle Creator Buff - Proxy -  Kurg - Malgrave Adventure` | derived |
| Aflame | 77146 |   |  | ->s39563 | `Aflame (base) - Scientist 4 - Malgrave Adventure` | derived |
| Buzzbing Swarm | 77235 | TD2298 (circle r6) |  | dmg phys DoT 0.04 | `Buzzbing Swarm (base) - Soldier 3 - Malgrave Adventure` | derived |
| Stealing Eggs | 77243 |   |  |  | `Stealing Eggs - Activate - Settler 2 - Malgrave Adventure` | derived |
| Summon Buzzbing | 77244 |   |  | summon c19472 | `Summon Buzzbing - Soldier 3 - Malgrave Adventure` | derived |
| Thorny Defense | 77248 |   |  |  | `Thorny Defense  - Base - Settler 2 - Malgrave Adventure` | derived |
| Thorny Defense | 77249 | TD14290 (circle r5) | cast 2s | dmg phys 0.15 | `Thorny Defense  - Proxy - Settler 2 - Malgrave Adventure` | derived |

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 19665 | Ob'mar | `Ob'mar - Malgrave Adventure - Dregg Boss` | 45-50 | Group Prime | 20 (Tank) | 853 |
| 20584 | Elemental Horror | `Elemental Horror - Scientist Setpiece 4 - Malgrave Adventure` | 45-50 | Group Prime | 20 (Tank) | 586 |
| 20814 | Murk | `Murk - Malgrave Adventure - Soldier SP4 Boss` | 45-50 | Group Prime | 20 (Tank) | 552 |
| 20828 | Gurk | `Gurk - Malgrave Adventure - Soldier SP4 Boss` | 45-50 | Group Prime | 20 (Tank) | 552 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 19818 | Blisterbone Dreglord | `Blisterbone Dreglord - Malgrave Adventure - Group Solo` | 45-50 | Group Superior | 14 (RangedDPS) | 219 |
| 34285 | Sparrek Cloudborn | `Sparrek Cloudborn - Malgrave Adventure - Settler 5` | 45-50 | Group Superior | 20 (Tank) | 219 |
| 35468 | Sunfeather Eviscerator | `Sunfeather Eviscerator - Malgrave Adventure - Group Solo` | 45-50 | Group Superior | 10 (MeleeDPS) | 783 |
| 53213 | Blisterbone Meatfiend Ghost | `Blisterbone Meatfiend Ghost - Explorer 3 - Malgrave Adventure` | 45-50 | Group Superior | 20 (Tank) | 562 |
| 53370 | Pricklevine Firebloomer | `Pricklevine Firebloomer - Malgrave Adventure - Group Solo` | 50 | Group Superior | 6 (Controller) | 781 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 19298 | Sand Runner | `Sand Runner - Malgrave Adventure - Hunting - Normal` | 45 | Group Fodder | 10 (MeleeDPS) | 286 |
| 19470 | Sandyhive Bladewing | `Sandyhive Bladewing - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 10 (MeleeDPS) | 852 |
| 19471 | Sandyhive Combguard | `Sandyhive Hivestriker - Malgrave Adventure - Group Cluster` | 45-50 | Group Minion | 10 (MeleeDPS) | 852 |
| 19472 | Sandyhive Swarmer | `Sandyhive Swarmer - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 10 (MeleeDPS) | 852 |
| 19473 | Sunfeather Deathstrike | `Sunfeather Deathstrike - Malgrave Adventure - Solo Solo` | 45-50 | Group Fodder | 10 (MeleeDPS) | 783 |
| 19476 | Sunfeather Shredder | `Sunfeather Shredder - Malgrave Adventure - Solo Cluster` | 45-50 | Group Fodder | 10 (MeleeDPS) | 783 |
| 19477 | Sunfeather Screecher | `Sunfeather Screecher - Malgrave Adventure - Solo Cluster` | 45-50 | Group Fodder | 10 (MeleeDPS) | 783 |
| 19478 | Sunfeather Bloodbeak | `Sunfeather Bloodbeak - Malgrave Adventure - Group Solo` | 45-50 | Group Grunt | 10 (MeleeDPS) | 783 |
| 19479 | Sunfeather Razortalon | `Sunfeather Razortalon - Malgrave Adventure - Group Cluster` | 45-50 | Group Minion | 10 (MeleeDPS) | 783 |
| 19480 | Sunfeather Bladeclaw | `Sunfeather Bladeclaw - Malgrave Adventure - Group Cluster` | 45-50 | Group Minion | 10 (MeleeDPS) | 783 |
| 19494 | Pricklevine Bloodroot | `Pricklevine Bloodroot - Malgrave Adventure - Group Solo` | 45-50 | Group Challenger | 6 (Controller) | 781 |
| 19495 | Pricklevine Fangstem | `Pricklevine Fangstem - Malgrave Adventure - Group Cluster` | 45-50 | Group Grunt | 6 (Controller) | 781 |
| 19498 | Duneweb Skitterer | `Duneweb Skitterer - Malgrave Adventure - Solo Cluster` | 45-50 | Group Fodder | 1 (Bruiser) | 782 |
| 19499 | Duneweb Broodmother | `Duneweb Broodmother - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 10 (MeleeDPS) | 782 |
| 19500 | Blacksun Destructor | `Blacksun Destructor - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 14 (RangedDPS) | 552 |
| 19501 | Blacksun Destroyer | `Blacksun Destroyer - Malgrave Adventure - Group Solo` | 45-50 | Group Grunt | 20 (Tank) | 552 |
| 19502 | Blacksun Specialist | `Blacksun Specialist - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 14 (RangedDPS) | 552 |
| 19507 | Blacksun Sorcerer | `Blacksun Sorcerer - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 7 (DefensiveHealer) | 552 |
| 19508 | Blacksun Wrecker | `Blacksun Wrecker - Malgrave Adventure - Group Cluster` | 45-50 | Group Grunt | 20 (Tank) | 552 |
| 19509 | Blacksun Evoker | `Blacksun Evoker - Malgrave Adventure - Group Cluster` | 45-50 | Group Minion | 14 (RangedDPS) | 552 |
| 19510 | Blacksun Equalizer | `Blacksun Equalizer - Malgrave Adventure - Group Cluster` | 45-50 | Group Minion | 14 (RangedDPS) | 552 |
| 19511 | Blacksun Pounder | `Blacksun Pounder - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 20 (Tank) | 552 |
| 19513 | Blisterbone Raider | `Blisterbone Raider - Malgrave Adventure - Group Solo` | 45-50 | Group Fodder | 10 (MeleeDPS) | 853 |
| 19515 | Blisterbone Skinner | `Blisterbone Skinner - Malgrave Adventure - Group Solo` | 45-50 | Group Fodder | 10 (MeleeDPS) | 853 |
| 19516 | Blisterbone Freak | `Blisterbone Desecrator - Malgrave Adventure - Group Solo` | 45-50 | Group Fodder | 8 (DefensiveHealer) | 853 |
| 19517 | Blisterbone Pariah | `Blisterbone Pariah - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 8 (DefensiveHealer) | 853 |
| 19518 | Blisterbone Meatfiend | `Blisterbone Meatfiend - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 21 (Tank) | 853 |
| 19519 | Blisterbone Junker | `Blisterbone Junker - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 14 (RangedDPS) | 853 |
| 19520 | Blisterbone Runt | `Blisterbone Runt - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 10 (MeleeDPS) | 853 |
| 19522 | Skywing Conqueror | `Skywing Conqueror - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 20 (Tank) | 854 |
| 19523 | Skywing Juggernaut | `Skywing Juggernaut - Malgrave Adventure - Group Solo` | 45-50 | Group Challenger | 1 (Bruiser) | 854 |
| 19524 | Skywing Stormcaller | `Skywing Stormcaller - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 14 (RangedDPS) | 854 |
| 19525 | Skywing Cloudsinger | `Skywing Cloudsinger - Malgrave Adventure - Group Cluster` | 45-50 | Group Minion | 14 (RangedDPS) | 854 |
| 19526 | Skywing Mauler | `Skywing Mauler - Malgrave Adventure - Group Cluster` | 45-50 | Group Grunt | 1 (Bruiser) | 854 |
| 19527 | Skywing Vanquisher | `Skywing Vanquisher - Malgrave Adventure - Group Cluster` | 45-50 | Group Minion | 20 (Tank) | 854 |
| 19528 | Skywing Butcher | `Skywing Butcher - Malgrave Adventure - Group Cluster` | 45-50 | Group Grunt | 1 (Bruiser) | 854 |
| 19655 | Blacksun Turret | `Blacksun Turret - Malgrave Adventure` | 45 | Group Minion | 14 (RangedDPS) | 552 |
| 19662 | Securitybot | `Security Bot - Malgrave Adventure - Settler 3` | 45-50 | Group Minion | 14 (RangedDPS) | 1257 |
| 19774 | Blisterbone Meatfiend | `Blisterbone Meatfiend - Malgrave Adventure - [Scientist 5]` | 45-50 | Group Fodder | 21 (Tank) | 562 |
| 19775 | Blisterbone Runt | `Blisterbone Runt - Malgrave Adventure - [Scientist 5]` | 45-50 | Group Fodder | 10 (MeleeDPS) | 562 |
| 19776 | Blisterbone Junker | `Blisterbone Junker - Malgrave Adventure - [Scientist 5]` | 45-50 | Group Fodder | 14 (RangedDPS) | 784 |
| 19777 | Blisterbone Freak | `Blisterbone Freak - Malgrave Adventure - [Scientist 5]` | 45-50 | Group Fodder | 8 (DefensiveHealer) | 562 |
| 19778 | Freebot Basher | `Freebot Basher - Malgrave Adventure - [Scientist 5]` | 45-50 | Group Grunt | 20 (Tank) | 1060 |
| 19780 | Blaster Turret | `Blaster Turret - Malgrave Adventure - [Scientist 5]` | 45 | Group Minion | 14 (RangedDPS) | 1060 |
| 20387 | Sunfeather Bloodbeak | `Sunfeather Bloodbeak - Malgrave Adventure - Settler 1` | 45-50 | Group Grunt | 10 (MeleeDPS) | 783 |
| 20413 | Thirsty Pricklevine | `Thirsty Pricklevine - Malgrave Adventure - Scientist 1` | 45-50 | Group Challenger | 6 (Controller) | 219 |
| 20470 | Sandyhive Combguard | `Sandyhive Hivestriker - Malgrave Adventure - Scientist 3` | 45-50 | Group Minion | 10 (MeleeDPS) | 259 |
| 20471 | Sandyhive Swarmer | `Sandyhive Swarmer - Malgrave Adventure - Scientist 3` | 45-50 | Group Minion | 10 (MeleeDPS) | 259 |
| 20585 | Minor Horror | `Minor Horror - Scientist SetPiece 3 - Malgrave Adventure` | 45-50 | Group Challenger | 20 (Tank) | 586 |
| 20588 | Bonebreaker Destroyer | `Bonebreaker Destroyer - Malgrave Adventure - Explorer 4` | 45-50 | Group Minion | 20 (Tank) | 805 |
| 20590 | Bonebreaker Fury | `Bonebreaker Fury - Malgrave Adventure - Explorer 4` | 45-50 | Group Minion | 10 (MeleeDPS) | 805 |
| 20591 | Bonebreaker Gunner | `Bonebreaker Gunner - Malgrave Adventure - Explorer 4` | 45-50 | Group Minion | 13 (RangedDPS) | 805 |
| 20597 | Blisterbone Raider | `Blisterbone Raider - Malgrave Adventure - Explorer 4` | 45-50 | Group Fodder | 10 (MeleeDPS) | 219 |
| 20598 | Blisterbone Pariah | `Blisterbone Defiler - Malgrave Adventure - Explorer 4` | 45-50 | Group Fodder | 8 (DefensiveHealer) | 219 |
| 20599 | Blisterbone Meatfiend | `Blisterbone Meatfiend - Malgrave Adventure - Explorer 4` | 45-50 | Group Fodder | 21 (Tank) | 219 |
| 20600 | Blisterbone Junker | `Blisterbone Junker - Malgrave Adventure - Explorer 4` | 45-50 | Group Fodder | 14 (RangedDPS) | 219 |
| 20620 | Blisterbone Raider - AI Test | `Blisterbone Raider - Malgrave Adventure - Group Solo` | 45 | Group Grunt | 19 (MeleeHeavy) | 562 |
| 20706 | Pell Ritualist | `Pell Ritualist - Scientist SetPiece 4 - Malgrave Adventure` | 45 | Group Minion | 5 (OffensiveHealer) | 218 |
| 20708 | Pell Summoner | `Pell Summoner - Scientist SetPiece 4 - Malgrave Adventure` | 45 | Group Minion | 5 (OffensiveHealer) | 218 |
| 20714 | Blisterbone Sapper | `Blisterbone Sapper - Malgrave Adventure - Explorer 4` | 45-50 | Group Minion | 14 (RangedDPS) | 219 |
| 20799 | Blacksun Destructor | `Blacksun Destructor - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 14 (RangedDPS) | 552 |
| 20800 | Blacksun Destroyer | `Blacksun Destroyer - Malgrave Adventure - Group Solo` | 45-50 | Group Grunt | 20 (Tank) | 552 |
| 20801 | Blacksun Specialist | `Blacksun Specialist - Malgrave Adventure - Group Solo` | 45 | Group Minion | 13 (RangedDPS) | 552 |
| 20807 | Blacksun Sorcerer | `Blacksun Sorcerer - Malgrave Adventure - Group Solo` | 45 | Group Minion | 5 (OffensiveHealer) | 552 |
| 20918 | Sunstorm Blademaster | `Sunstorm Blademaster - Malgrave Adventure - Explorer 5` | 45-50 | Group Minion | 20 (Tank) | 806 |
| 20919 | Sunstorm Savager | `Sunstorm Savager - Malgrave Adventure - Explorer 5` | 45-50 | Group Minion | 10 (MeleeDPS) | 806 |
| 20940 | Sunstorm Emissary | `Sunstorm Emissary- Malgrave Adventure - Explorer 5` | 45 | Group Grunt | 10 (MeleeDPS) | 219 |
| 20941 | Bonebreaker Emissary | `Bonebreaker Emissary- Malgrave Adventure - Explorer 5` | 45 | Group Grunt | 10 (MeleeDPS) | 219 |
| 21396 | DEP Sunstorm Blademaster (Same as 20918) | `Sunstorm Blademaster Flavor - Malgrave Adventure - Explorer 5` | 45 | Group Minion | 10 (MeleeDPS) | 170 |
| 21435 | Pell Summoner | `Pell Summoner Flavor - Scientist Setpiece 4 - Malgrave Adventure` | 45-50 | Group Grunt | 5 (OffensiveHealer) | 0 |
| 21469 | Fort Westwatch Soldier | `Fort Westwatch Soldier - GF - Malgrave Adventure` | 45-50 | Group Minion | 13 (RangedDPS) | 171 |
| 21474 | Fort Westwatch Soldier | `Fort Westwatch Soldier GM - Malgrave Adventure` | 45-50 | Group Minion | 13 (RangedDPS) | 171 |
| 21479 | Fort Westwatch Soldier | `Fort Westwatch Soldier HM1 Dom - Malgrave Adventure` | 45-50 | Group Minion | 13 (RangedDPS) | 170 |
| 21481 | Fort Westwatch Soldier | `Fort Westwatch Soldier Mech - Malgrave Adventure` | 45-50 | Group Minion | 13 (RangedDPS) | 170 |
| 21482 | Fort Westwatch Soldier | `Fort Westwatch Soldier DM - Malgrave Adventure` | 45-50 | Group Minion | 13 (RangedDPS) | 170 |
| 21585 | Fort Westwatch Turret | `Fort Westwatch Turret - Malgrave Adventure` | 45 | Group Minion | 14 (RangedDPS) | 170 |
| 32337 | Blisterbone Sandclaw | `Blisterbone Sandclaw (Scrab) - Malgrave Adventure` | 45-50 | Group Minion | 27 (Townie) | 853 |
| 32687 | Spirit of Clanlord Vezrek | `Clanlord Vezrek - Explorer 3 - Malgrave Adventure` | 45 | Group Challenger | 10 (MeleeDPS) | 805 |
| 33073 | Warthide | `Blisterbone - Malgrave Adventure - Group Solo` | 45-50 | Group Challenger | 1 (Bruiser) | 853 |
| 33116 | Duneweb Hatchling | `Duneweb Hatchling - Malgrave Adventure - Solo Cluster` | 45-50 | Group Minion | 27 (Townie) | 782 |
| 33399 | Dustback Varmint | `Dustback Varmint - Malgrave Adventure - Route Combat` | 45-50 | Group Grunt | 10 (MeleeDPS) | 1040 |
| 33400 | Dustback Tunneler | `Dustback Tunneler - Malgrave Adventure - Route Combat` | 45-50 | Group Minion | 10 (MeleeDPS) | 1040 |
| 34427 | Skywing Stormmother | `Skywing Stormmother - Malgrave Adventure - Group Champion` | 45-50 | Group Challenger | 14 (RangedDPS) | 854 |
| 34583 | Blisterbone Runt | `Blisterbone Runt - Intro Sequence - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 10 (MeleeDPS) | 853 |
| 35471 | Duneweb Lurker | `Duneweb Lurker - Malgrave Adventure - Cache Guardian` | 45-50 | Group Minion | 10 (MeleeDPS) | 782 |
| 35869 | Sand Runner | `Sand Runner - Malgrave Adventure - Hunting - Veteran` | 50 | Group Fodder | 10 (MeleeDPS) | 286 |
| 44800 | Blisterbone Freak | `Blisterbone Freak - NINJA CIRCLE - Malgrave Adventure - Group Solo` | 45-50 | Group Fodder | 8 (DefensiveHealer) | 853 |
| 44801 | Blisterbone Runt | `Blisterbone Runt - NINJA CIRCLE - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 10 (MeleeDPS) | 853 |
| 44802 | Blisterbone Meatfiend | `Blisterbone Meatfiend - NINJA CIRCLE - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 21 (Tank) | 853 |
| 44803 | Blisterbone Pariah | `Blisterbone Pariah - NINJA CIRCLE - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 8 (DefensiveHealer) | 853 |
| 44804 | Blisterbone Junker | `Blisterbone Junker - NINJA CIRCLE - Malgrave Adventure - Group Cluster` | 45-50 | Group Fodder | 14 (RangedDPS) | 853 |
| 44805 | Blacksun Wrecker | `Blacksun Wrecker - NINJA CIRCLE - Malgrave Adventure - Group Cluster` | 45-50 | Group Grunt | 20 (Tank) | 552 |
| 44806 | Blacksun Evoker | `Blacksun Evoker - NINJA CIRCLE - Malgrave Adventure - Group Cluster` | 45-50 | Group Minion | 14 (RangedDPS) | 552 |
| 44807 | Blacksun Equalizer | `Blacksun Equalizer - NINJA CIRCLE - Malgrave Adventure - Group Cluster` | 45-50 | Group Minion | 14 (RangedDPS) | 552 |
| 44808 | Blacksun Pounder | `Blacksun Pounder - NINJA CIRCLE - Malgrave Adventure - Group Solo` | 45-50 | Group Minion | 20 (Tank) | 552 |
| 53153 | Supply Thief | `Supply Thief - Malgrave Adventure` | 50 | Group Fodder | 20 (Tank) | 218 |
| 53212 | Blisterbone Raider Ghost | `Blisterbone Raider Ghost - Explorer 3 - Malgrave Adventure` | 45-50 | Group Challenger | 10 (MeleeDPS) | 562 |
| 53214 | Blisterbone Runt Ghost | `Blisterbone Runt Ghost - Explorer 3 - Malgrave Adventure` | 45-50 | Group Challenger | 10 (MeleeDPS) | 562 |
| 53250 | Spirit of Clanlord Vezrek | `Clanlord Vezrek Veteran - Explorer 3 - Malgrave Adventure` | 50 | Group Challenger | 10 (MeleeDPS) | 805 |
| 53414 | Awakened Warrior | `Awakened Warrior - Draken Burial Hazard - Malgrave Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 218 |
| 53415 | Awakened Warrior | `Awakened Warrior - Draken Burial Hazard - Malgrave Adventure` | 50 | Group Minion | 20 (Tank) | 218 |
| 53421 | Warrior Grave | `Warrior Grave - Draken Burial Hazard - Malgrave Adventure` | 50 | Group Minion | 20 (Tank) | 219 |
| 53934 | Clanlord Vezrek | `Clanlord Vezrek - Explorer 3 - Malgrave Adventure` | 45 | Group Challenger | 10 (MeleeDPS) | 805 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 17891 | Crimson Drudger | `Dominion Buckler - Galeras Tract 2 [GA2-CBC]` | 15-18 | Grunt | 11 (MeleeDPS) | 170 |
| 17896 | Crimson Gunmancer | `Dominion Destructor - Galeras [GA2-CBC]` | 15-18 | Challenger | 13 (RangedDPS) | 170 |
| 19195 | Pack Kurg | `Beast of Burden - Malgrave Adventure Caravan` | 45-50 | Minion | 29 (Townie) | 219 |
| 19248 | Hunting Spear | `Hunting Spear - Malgrave Adventure - Activate - DY` | 45 |  | 29 (Townie) | 219 |
| 19250 | Meat Pile | `Meat Pile - Malgrave Adventure - activatable flavor - DY` | 45-55 |  | 29 (Townie) | 219 |
| 19295 | Fat Jabbit | `Fat Jabbit - Malgrave Adventure - Hunting Food` | 1 | Fodder | 3 (Commander) | 174 |
| 19296 | Desert Drone | `Desert Drone - Malgrave Adventure - Hunting - Normal` | 45 | Minion | 10 (MeleeDPS) | 258 |
| 19383 | Caravan Route Tracker | `Caravan Route Tracker - Malgrave Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 19388 | Caravan Member | `Caravan Member - Human M1 - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19389 | Caravan Member | `Caravan Member - Human F1 - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19390 | Caravan Member | `Caravan Member - Human M2 - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19391 | Caravan Member | `Caravan Member - Human F2 - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19392 | Caravan Member | `Caravan Member - Aurin M - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19393 | Caravan Member | `Caravan Member - Aurin F - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19394 | Caravan Member | `Caravan Member - Granok M - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19395 | Caravan Member | `Caravan Member - Granok F - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19396 | Caravan Member | `Caravan Member - Mordesh M - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19397 | Caravan Member | `Caravan Member - Mordesh F - Malgrave Adventure - Exile Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 19398 | Caravan Member | `Caravan Member - Human M1 - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19399 | Caravan Member | `Caravan Member - Human F1 - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19400 | Caravan Member | `Caravan Member - Human M2 - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19401 | Caravan Member | `Caravan Member - Human F2 - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19402 | Caravan Member | `Caravan Member - Chua M - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19403 | Caravan Member | `Caravan Member - Chua F - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19404 | Caravan Member | `Caravan Member - Draken M - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19405 | Caravan Member | `Caravan Member - Draken F - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19406 | Caravan Member | `Caravan Member - Mechari M - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19407 | Caravan Member | `Caravan Member - Mechari F - Malgrave Adventure - Dominion Caravan` | 45-50 | Grunt | 14 (RangedDPS) | 170 |
| 19424 | Loot Pinata Resource (Water) | `Loot Pinata Resource (Water) - Malgrave Adventure - Resource - DY` | 1 |  | 29 (Townie) | 219 |
| 19426 | Invisible Water Visual Unit | `Invisible Water Visual Unit - Malgrave Adventure - Flavor - DY` | 1 | Minion | 29 (Townie) | 219 |
| 19440 | Invisible Hazard Unit | `Invisible Hazard Unit - Malgrave Adventure - Hot n' Cold - DY` | 1 | Minion | 29 (Townie) | 219 |
| 19454 | Sandyhive Doomsting | `Sandyhive Doomsting - Malgrave Adventure - Solo Solo` | 45-50 | Grunt | 10 (MeleeDPS) | 852 |
| 19456 | Sandyhive Buzzer | `Sandyhive Buzzer - Malgrave Adventure - Solo Cluster` | 45-50 | Grunt | 10 (MeleeDPS) | 852 |
| 19457 | Sandyhive Drone | `Sandyhive Drone - Malgrave Adventure - Solo Cluster` | 45-50 | Minion | 10 (MeleeDPS) | 852 |
| 19481 | Pricklevine Leafspike | `Pricklevine Leafspike - Malgrave Adventure - Solo Solo` | 45-50 | Grunt | 6 (Controller) | 781 |
| 19493 | Pricklevine Rootbinder | `Pricklevine Rootbinder - Malgrave Adventure - Solo Cluster` | 45-50 | Grunt | 6 (Controller) | 781 |
| 19496 | Duneweb Stalker | `Duneweb Stalker - Malgrave Adventure - Solo Solo` | 45-50 | Grunt | 10 (MeleeDPS) | 782 |
| 19497 | Duneweb Spinner | `Duneweb Spinner - Malgrave Adventure - Solo Cluster` | 45-50 | Minion | 10 (MeleeDPS) | 782 |
| 19503 | Toxic Container | `Toxic Container 1 - Malgrave Adventure - Hazard Prop - DY` | 12 | Minion | 29 (Townie) | 219 |
| 19504 | Toxic Container | `Toxic Container 2 - Malgrave Adventure - Hazard Prop - DY` | 12 | Minion | 29 (Townie) | 219 |
| 19505 | Toxic Goo | `Toxic Goo 1 - Malgrave Adventure - Hazard Prop - DY` | 12 | Minion | 29 (Townie) | 219 |
| 19506 | Toxic Goo | `Toxic Goo 2 - Malgrave Adventure - Hazard Prop - DY` | 12 | Minion | 29 (Townie) | 219 |
| 19533 | Invisible Posion Cloud Unit | `Invisible Posion Cloud Unit - Malgrave Adventure - Hot n' Cold - DY` | 1 | Challenger | 29 (Townie) | 219 |
| 19561 | Caravan Member - Test Dummy | `Caravan Member - Human M1 - Malgrave Adventure - Exile Caravan` | 55 | Group Minion | 25 (Townie) | 171 |
| 19563 | Caravan Member - Test Dummy 2 | `Caravan Member - Human M1 - Malgrave Adventure - Exile Caravan` | 55 | Group Minion | 25 (Townie) | 171 |
| 19571 | Water Hole | `Water Hole Mirage - Malgrave Adventure - w/water effect - DY` | 1 | Minion | 29 (Townie) | 219 |
| 19572 | Water Hole | `Water Hole Test - Malgrave Adventure - w/water effect - DY` | 1 | Minion | 29 (Townie) | 219 |
| 19597 | Dust Devil | `Dust Devil - Malgrave Adventure  - Moving Dust Storm` | 45-50 | Challenger | 29 (Townie) | 219 |
| 19608 | Invisible Heat Hazard | `Invisible Heat Hazard  - Malgrave Adventure  - DY` | 1 |  | 29 (Townie) | 219 |
| 19616 | Stray Oxian{p:Stray Oxian} | `Stray Oxian - Malgrave Adventure - Hunting - Normal` | 45 | Minion | 20 (Tank) | 413 |
| 19643 | Junior Water Technician | `Junior Water Technician - Malgrave Adventure` | 45-50 | Challenger | 25 (Townie) | 255 |
| 19644 | Junior Security Supervisor | `Junior Security Supervisor - Malgrave Adventure` | 45-50 | Challenger | 25 (Townie) | 255 |
| 19645 | Junior Transport Processor | `Junior  Transport Processor - Malgrave Adventure` | 45-50 | Challenger | 25 (Townie) | 255 |
| 19646 | Senior Water Processor | `Senior Water Processor - Malgrave Adventure` | 45-50 | Challenger | 25 (Townie) | 255 |
| 19647 | Senior Security Technician | `Senior Technician - Malgrave Adventure` | 45-50 | Challenger | 25 (Townie) | 255 |
| 19648 | Senior Transport Supervisor | `Senior Transport Supervisor - Malgrave Adventure` | 45-50 | Challenger | 25 (Townie) | 255 |
| 19649 | Lead Water Supervisor | `Lead Water Supervisor - Malgrave Adventure` | 45-50 | Challenger | 25 (Townie) | 255 |
| 19650 | Lead Security Processor | `Lead Security Processor - Malgrave Adventure` | 45-50 | Challenger | 25 (Townie) | 255 |
| 19651 | Lead Transport Technician | `Lead Transport Technician - Malgrave Adventure` | 45-50 | Challenger | 25 (Townie) | 255 |
| 19652 | Site Manager | `Site Manager - Malgrave Adventure` | 45 | Challenger | 25 (Townie) | 255 |
| 19653 | Protostar Transport | `Malgrave Adventure - Taxi - Settler 3 to Scientist 4` | 17 |  | 28 (Townie) | 219 |
| 19656 | Abandoned Transport | `Malgrave Adventure - Taxi - Soldier 2 to Scientist 3` | 1 |  | 28 (Townie) | 219 |
| 19657 | Blacksun Transport | `Malgrave Adventure - Taxi - Soldier 5 to End` | 17 |  | 28 (Townie) | 219 |
| 19666 | Field Focuser | `Field Focuser - Malgrave Adventure - Scientist 2` | 45 | Minion | 29 (Townie) | 219 |
| 19667 | Matter Converger | `Matter Converger - Malgrave Adventure - Scientist 2` | 45 | Minion | 29 (Townie) | 219 |
| 19668 | Fuel Cell | `Fuel Source - Malgrave Adventure - Scientist 2` | 45 | Minion | 29 (Townie) | 219 |
| 19669 | Teleporter Controls | `Teleporter Controls - Malgrave Adventure - Scientist 2` | 45 |  | 29 (Townie) | 219 |
| 19687 | Malgrave Sand Pincher | `Malgrave Sand Pincher - Malgrave Adventure - Hunting Creature - Normal` | 45 | Minion | 20 (Tank) | 549 |
| 19692 | Mine | `Mine - Malgrave Adventure - Dreg Boss` | 45-50 | Minion | 25 (Townie) | 219 |
| 19702 | Scrap Pile | `Scrap Pile - Malgrave Adventure - Explorer Setpiece 2` | 45-50 |  | 29 (Townie) | 219 |
| 19717 | Broken Well | `Broken Well - Malgrave Adventure - Explorer Setpiece 2` | 45-50 |  | 29 (Townie) | 219 |
| 19719 | Broken Barrel | `Broken Barrel - Malgrave Adventure - Explorer Setpiece 2` | 45 |  | 29 (Townie) | 219 |
| 19735 | Hostage | `Hostage - Malgrave Adventure - Soldier Setpiece 1` | 45-50 | Minion | 25 (Townie) | 219 |
| 19736 | Hostage | `Hostage Female - Malgrave Adventure - Soldier Setpiece 1` | 45-50 | Minion | 25 (Townie) | 219 |
| 19763 | Scrapsting Pincher | `Scrapsting Pincher - Malgrave Adventure - Explorer 2` | 45 | Grunt | 10 (MeleeDPS) | 549 |
| 19773 | Blisterbone Skimmer | `Blisterbone Skimmer - Malgrave Adventure - [Scientist 5]` | 45 |  | 29 (Townie) | 219 |
| 19827 | Pile of Sand | `Pile of Sand - Malgrave Adventure` | 1 |  | 29 (Townie) | 0 |
| 19854 | Boulder | `Boulder 1 - Malgrave Adventure ` | 1 |  | 29 (Townie) | 219 |
| 19855 | Boulder | `Boulder 2 - Malgrave Adventure ` | 1 |  | 29 (Townie) | 219 |
| 19863 | Blaster Turret Crate | `Blaster Turret Crate - Malgrave Adventure - [Scientist 5]` | 45-50 |  | 29 (Townie) | 219 |
| 19864 | Proximity Mine | `Proximity Mine - Malgrave Adventure - [Scientist 5]` | 45-50 | Group Fodder | 29 (Townie) | 219 |
| 19918 | Food Crate | `Food Crate - Malgrave Adventure - Dropped Supplies` | 1 |  | 29 (Townie) | 219 |
| 19919 | Water Barrel | `Water Barrel - Malgrave Adventure - Dropped Supplies` | 1 |  | 29 (Townie) | 219 |
| 19920 | Feed Sack | `Feed Sack - Malgrave Adventure - Dropped Supplies` | 45-50 |  | 29 (Townie) | 219 |
| 19933 | Water Hole | `Water Hole Camp 001- Malgrave Adventure - DY` | 1 | Minion | 29 (Townie) | 219 |
| 19934 | Invisible Water Dowsing Unit | `Invisible Water Dowsing Unit - Malgrave Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 19945 | Water Resource | `Water Resource - Malgrave Adventure - Acivate- DY` | 1 | Minion | 29 (Townie) | 219 |
| 19946 | Freebot Clunk | `Freebot Clunk - Malgrave Adventure - [Scientist 5]` | 45-50 | Challenger | 25 (Townie) | 219 |
| 20009 | Path Indicator | `Path Indicator - Malgrave Adventure - [Scientist 5]` | 1 |  | 29 (Townie) | 219 |
| 20020 | Water Hole | `Water Hole Camp 008/013- Malgrave Adventure - DY` | 1 | Minion | 29 (Townie) | 219 |
| 20021 | Water Hole | `Water Hole Camp 019- Malgrave Adventure - DY` | 1 | Minion | 29 (Townie) | 219 |
| 20022 | Water Hole | `Water Hole Camp 020/021/023/028- Malgrave Adventure - DY` | 1 | Minion | 29 (Townie) | 219 |
| 20067 | Mineshaft Elevator Controls | `Mineshaft Elevator Controls - Malgrave Adventure (Entrance/Exit)` | 40-50 |  | 29 (Townie) | 219 |
| 20079 | Banana | `Banana- Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20080 | Roan Steak | `Roan Steak - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20081 | Roasted Cuboar | `Roasted Cuboar - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 20082 | Chicken | `Chicken - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20083 | Cheese | `Cheese - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20084 | Large Feed Sack | `Large Feed Sack - Malgrave Adventure - Kurg Feed Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20085 | Feed Sack | `Feed Sack (Standing up) - Malgrave Adventure - Kurg Feed Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20087 | Hay Bale | `Hay Bale - Malgrave Adventure - Kurg Feed Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20088 | Cactus Fruit | `Cactus Fruit - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20095 | Water Hole | `Water Hole Trail Start to Explorer 1- Malgrave Adventure - DY` | 1 | Minion | 29 (Townie) | 219 |
| 20097 | Food Crate | `Food Crate Trail Find - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20119 | Water Barrel | `Water Barrel Trail Found - Malgrave Adventure - Water Resource` | 45-50 |  | 29 (Townie) | 219 |
| 20124 | Water Hole | `Water Hole Trail Explorer 1 to Explorer 2- Malgrave Adventure - DY` | 1 | Minion | 29 (Townie) | 219 |
| 20125 | Water Hole | `Water Hole Trail Explorer 2 to Settler 3- Malgrave Adventure - DY` | 1 | Minion | 29 (Townie) | 219 |
| 20126 | Water Hole | `Water Hole Trail Settler 3 to Settler 4 - Malgrave Adventure - DY` | 1 | Minion | 29 (Townie) | 219 |
| 20127 | Water Hole | `Water Hole Trail Settler 4 to Scientist 5 - Malgrave Adventure - DY` | 1 | Minion | 29 (Townie) | 219 |
| 20137 | Water Hole | `Water Hole Mirage - Malgrave Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 20138 | Water Hole | `Water Hole Mirage - Malgrave Adventure - Exp 1 to Exp 2 ` | 1 | Minion | 29 (Townie) | 219 |
| 20139 | Water Hole | `Water Hole Mirage - Malgrave Adventure - Exp 2 to Settler 3` | 1 | Minion | 29 (Townie) | 219 |
| 20140 | Water Hole | `Water Hole Mirage - Malgrave Adventure - Settler 4 to Sci 5` | 1 | Minion | 29 (Townie) | 219 |
| 20142 | Small Fire | `Small Fire - Malgrave Adventure` | 45-50 | Challenger | 29 (Townie) | 219 |
| 20149 | Big Fire | `Big Fire - Malgrave Adventure` | 45-50 | Challenger | 29 (Townie) | 219 |
| 20154 | Medical Grenade | `Medical Grenade - Malgrave Adventure - DY` | 45-50 |  | 29 (Townie) | 219 |
| 20155 | Bug Bomb | `Bug Bomb - Malgrave Adventure - DY` | 45-50 |  | 29 (Townie) | 219 |
| 20157 | Malgrave Hellrose | `Malgrave Hellrose - Malgrave Adventure` | 45-50 | Group Grunt | 29 (Townie) | 219 |
| 20170 | Malgrave Hellrose | `Malgrave Hellrose - Variant 2 - Malgrave Adventure` | 45-50 | Group Grunt | 29 (Townie) | 219 |
| 20189 | Invisible Radiation Unit | `Invisible Radiation Unit - Malgrave Adventure - Down Ship -  DY` | 1 |  | 29 (Townie) | 219 |
| 20190 | Random Spawn Generator | `Random Spawn Generator - Malgrave Adventure` | 45 | Minion | 29 (Townie) | 219 |
| 20211 | Fire Extinguisher | `Fire Extinguisher - Malgrave Adventure` | 45-50 |  | 29 (Townie) | 219 |
| 20224 | Invisible Radiation Gound Unit | `Invisible Radiation Gound Unit - Malgrave Adventure - FX -  DY` | 1 |  | 29 (Townie) | 219 |
| 20225 | Ship Core Exposed | `Ship Core Exposed - Malgrave Adventure - FX -  DY` | 1 |  | 29 (Townie) | 219 |
| 20226 | Invisible Radiation Fire | `Invisible Radiation Fire - Malgrave Adventure - FX -  DY` | 1 |  | 29 (Townie) | 219 |
| 20274 | Malgrave Hellrose Barometer | `Malgrave Hellrose Barometer - Malgrave Adventure` | 45 | Group Grunt | 29 (Townie) | 219 |
| 20307 | Stemdragon Root | `Stemdragon Root - Kurg Feed Resource - creature drop - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 20308 | Buzzbing Honey | `Buzzbing Honey - Food Resource - creature drop - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 20309 | Small Spider Egg | `Small Spider Egg - Food Resource - creature drop - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 20310 | Bottle of Water | `Bottle of Water  - Water Resource - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 20311 | Ravenok Rib | `Ravenok Rib - Food Resource - creature drop - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 20312 | Cactus Fruit | `Cactus Fruit - Food Resource - Creature Drop - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 20382 | Water Barrel | `Water Barrel - Malgrave Adventure - Settler 1` | 45-50 |  | 29 (Townie) | 219 |
| 20388 | Roan{p:Roan} | `Roan - Malgrave Adventure - Settler 1` | 45-50 | Superior | 20 (Tank) | 219 |
| 20389 | Hay Bale | `Hay Bale - Malgrave Adventure - Settler 1` | 45 | Grunt | 29 (Townie) | 219 |
| 20406 | Wheat | `Wheat - Kurg Feed Resource - resource collectable - Malgrave Adventure` | 45-50 |  | 29 (Townie) | 219 |
| 20407 | Radish | `Radish  - Food Resource - resource collectable - Malgrave Adventure` | 45-50 |  | 29 (Townie) | 219 |
| 20411 | Thumper | `Thumper - Malgrave Adventure - Scientist 1` | 45-50 | Superior | 29 (Townie) | 219 |
| 20412 | Abandoned Well | `Abandoned Well - Malgrave Adventure - Scientist 1` | 45 |  | 29 (Townie) | 219 |
| 20446 | Water Hole | `Water Hole Trail - Malgrave Adventure - Exp 2 to Exp 3` | 1 | Minion | 29 (Townie) | 219 |
| 20447 | Water Hole | `Water Hole Trail - Malgrave Adventure - Exp 3 to Exp 4` | 1 | Minion | 29 (Townie) | 219 |
| 20465 | Water Hole | `Water Hole Mirage - Malgrave Adventure - Exp 3 to Exp 4` | 1 | Minion | 29 (Townie) | 219 |
| 20469 | Sandyhive Doomsting | `Sandyhive Doomsting - Malgrave Adventure - Scientist 3` | 45-50 | Grunt | 10 (MeleeDPS) | 259 |
| 20487 | Water Hole | `Water Hole Trail - Malgrave Adventure - Exp 1 to Sett 2` | 1 | Minion | 29 (Townie) | 219 |
| 20488 | Small Honey Deposit | `Small Honey Deposit - Malgrave Adventure - Scientist 3` | 45 |  | 29 (Townie) | 219 |
| 20492 | Large Honey Deposit | `Large Honey Deposit - Malgrave Adventure - Scientist 3` | 45 |  | 29 (Townie) | 219 |
| 20508 | Water Hole | `Water Hole Trail - Malgrave Adventure - Exp 3 to Sett 4` | 1 | Minion | 29 (Townie) | 219 |
| 20524 | Water Hole | `Water Hole Trail - Malgrave Adventure - Set 1 to Set 2` | 1 | Minion | 29 (Townie) | 219 |
| 20542 | Water Hole | `Water Hole Trail - Malgrave Adventure - Set 3 to Exp 4` | 1 | Minion | 29 (Townie) | 219 |
| 20544 | Invisible Smoke Unit | `Invisible Smoke Unit - Malgrave Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 20558 | Water Hole | `Water Hole Mirage - Malgrave Adventure - Settler 4 to Explorer 5` | 1 | Minion | 29 (Townie) | 219 |
| 20564 | Ravenok Nest | `Ravenok Nest - Malgrave Adventure - Settler 2` | 1 |  | 29 (Townie) | 219 |
| 20566 | Ravenok Egg | `Ravenok Egg - Single - Malgrave Adventure - Settler 2` | 1 |  | 29 (Townie) | 219 |
| 20570 | Cactosponge | `Cactosponge - Malgrave Adventure - Settler 2` | 1 |  | 29 (Townie) | 219 |
| 20571 | Ravenok Eggs | `Ravenok Egg - Double - Malgrave Adventure - Settler 2` | 1 |  | 29 (Townie) | 219 |
| 20572 | Ravenok Eggs | `Ravenok Egg - Triple - Malgrave Adventure - Settler 2` | 1 |  | 29 (Townie) | 219 |
| 20573 | Water Hole | `Water Hole Trail - Malgrave Adventure - Start to Sci 1` | 1 | Minion | 29 (Townie) | 219 |
| 20601 | Water Hole | `Water Hole Trail - Malgrave Adventure - Sci 4 to Sci 5` | 1 | Minion | 29 (Townie) | 219 |
| 20611 | Water Hole | `Water Hole Trail - Malgrave Adventure - Sci 1 to Sol 2` | 1 | Minion | 29 (Townie) | 219 |
| 20614 | Water Hole | `Water Hole Trail - Malgrave Adventure - Sci 2 to Sol 3` | 1 | Minion | 29 (Townie) | 219 |
| 20630 | Water Hole | `Water Hole Mirage A - Malgrave Adventure - Scientist 3 to Settler 4` | 1 | Minion | 29 (Townie) | 219 |
| 20631 | Water Hole | `Water Hole Mirage B - Malgrave Adventure - Scientist 3 to Settler 4` | 1 | Minion | 29 (Townie) | 219 |
| 20632 | Water Hole | `Water Hole Trail - Malgrave Adventure - Sci 4 to Set 5` | 1 | Minion | 29 (Townie) | 219 |
| 20633 | Junk Pile | `Junk Pile 1 - Malgrave Adventure - Explorer 4` | 1 |  | 29 (Townie) | 219 |
| 20634 | Junk Pile | `Junk Pile 2 - Malgrave Adventure - Explorer 4` | 1 |  | 29 (Townie) | 219 |
| 20635 | Water Hole | `Water Hole Trail - Malgrave Adventure - Sci 4 to Sol 5` | 1 | Minion | 29 (Townie) | 219 |
| 20681 | Water Hole | `Water Hole Trail - Malgrave Adventure - Sol 3 to Sol 4` | 1 | Minion | 29 (Townie) | 219 |
| 20691 | Water Hole | `Water Hole Mirage -  Malgrave Adventure - Soldier 4 to Soldier 5` | 1 | Minion | 29 (Townie) | 219 |
| 20700 | Leraak | `Leraak - Malgrave Adventure` | 45 | Group Grunt | 25 (Townie) | 219 |
| 20701 | Ikmeer | `Ikmeer - Malgrave Adventure` | 45 | Group Grunt | 25 (Townie) | 219 |
| 20731 | Eldan Relic | `Eldan Relic - Malgrave Adventure - Explorer 3` | 45 |  | 29 (Townie) | 219 |
| 20735 | Falkrin Bomb 1 | `Falkrin Bomb 1 - Scientist 4 - Malgrave Adventure` | 45 | Challenger | 29 (Townie) | 682 |
| 20736 | Invisible Pull Creature | `Invisible Pull Creature - Malgrave Adventure - Explorer 3` | 45 | Group Grunt | 29 (Townie) | 219 |
| 20750 | Falkrin Bomb 2 | `Falkrin Bomb 2 - Scientist 4 - Malgrave Adventure` | 45 | Challenger | 29 (Townie) | 682 |
| 20751 | Falkrin Bomb 3 | `Falkrin Bomb 3 - Scientist 4 - Malgrave Adventure` | 45 | Challenger | 29 (Townie) | 682 |
| 20752 | Falkrin Bomb 4 | `Falkrin Bomb 4 - Scientist 4 - Malgrave Adventure` | 45 | Challenger | 29 (Townie) | 682 |
| 20762 | Falkrin Bomblet 1 | `Falkrin Bomblet 1 - Scientist 4 - Malgrave Adventure` | 45 | Challenger | 29 (Townie) | 229 |
| 20763 | Falkrin Bomblet 2 | `Falkrin Bomblet 2 - Scientist 4 - Malgrave Adventure` | 45 | Challenger | 29 (Townie) | 229 |
| 20764 | Falkrin Bomblet 3 | `Falkrin Bomblet 3 - Scientist 4 - Malgrave Adventure` | 45 | Challenger | 29 (Townie) | 229 |
| 20765 | Falkrin Bomblet 4 | `Falkrin Bomblet 4 - Scientist 4 - Malgrave Adventure` | 45 | Challenger | 29 (Townie) | 229 |
| 20766 | Skywing Supply Cache | `Skywing Supply Cache - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 20809 | Lopp Villager | `Lopp Villager - Male - Malgrave Adventure` | 45-50 | Challenger | 29 (Townie) | 219 |
| 20810 | Lopp Villager | `Lopp Villager - Female - Malgrave Adventure` | 45-50 | Challenger | 29 (Townie) | 219 |
| 20817 | Weather Beam | `Weather Beam - Malgrave Adventure - Explorer 3` | 1 |  | 29 (Townie) | 219 |
| 20890 | Energy Ball | `Energy Ball - Malgrave Adventure - Explorer 3` | 1 |  | 29 (Townie) | 219 |
| 20945 | Damaged Still | `Damaged Still - Soldier 2 -  Malgrave Adventure` | 45-50 | Group Prime | 29 (Townie) | 1062 |
| 21018 | Gather Point | `Gather Point - Malgrave Adventure - Soldier 5` | 45 |  | 29 (Townie) | 219 |
| 21058 | Portal | `Portal - Malgrave Adventure - Scientist 2` | 1 |  | 29 (Townie) | 219 |
| 21161 | Scrap Pile | `Scrap Pile - Malgrave Adventure - Scientist Setpiece 2` | 1 |  | 29 (Townie) | 219 |
| 21184 | Security Zapper | `Security Zapper - Malgrave Adventure - Explorer 2` | 45-50 | Group Grunt | 29 (Townie) | 219 |
| 21273 | Dead Dusthaven Settler | `Dead Dusthaven Settler- Male - Malgrave Adventure - Soldier Setpiece 1` | 45 | Minion | 25 (Townie) | 219 |
| 21274 | Dead Dusthaven Settler | `Dead Dusthaven Settler- Female - Malgrave Adventure - Soldier Setpiece 1` | 45 | Minion | 25 (Townie) | 219 |
| 21275 | Dead Dusthaven Settler | `Dead Dusthaven Settler- Male2 - Malgrave Adventure - Soldier Setpiece 1` | 45 | Minion | 25 (Townie) | 219 |
| 21276 | Dead Dusthaven Settler | `Dead Dusthaven Settler- Female2 - Malgrave Adventure - Soldier Setpiece 1` | 45 | Minion | 25 (Townie) | 219 |
| 21294 | Rifle Crate | `Malgrave Adventure - Opening Sequence - Soldier Rifle Crate` | 1 |  | 29 (Townie) | 219 |
| 21295 | Rifle | `Malgrave Adventure - Opening Sequence - Soldier Rifle` | 1 |  | 29 (Townie) | 219 |
| 21297 | Toolbox | `Malgrave Adventure - Opening Sequence - Scientist Toolbox` | 1 |  | 29 (Townie) | 219 |
| 21299 | Resource Bags | `Malgrave Adventure - Opening Sequence - Settler Resource Bags` | 1 |  | 29 (Townie) | 219 |
| 21300 | Supply Box | `Malgrave Adventure - Opening Sequence - Explorer Supply Box` | 1 |  | 29 (Townie) | 219 |
| 21398 | Blisterbone Munitions Cache | `Blisterbone Munitions Cache - Soldier 4 - Malgrave Adventure` | 45-50 |  | 29 (Townie) | 219 |
| 21437 | Pell Ritualist | `Pell Ritualist Flavor - Corpse - Scientist Set-piece 2 - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 21468 | Fort Westwatch Soldier | `Fort Westwatch Soldier HM1 - Malgrave Adventure` | 45-50 | Group Minion | 25 (Townie) | 171 |
| 21470 | Fort Westwatch Soldier | `Fort Westwatch Soldier - HF - Malgrave Adventure` | 45-50 | Group Minion | 25 (Townie) | 171 |
| 21471 | Fort Westwatch Soldier | `Fort Westwatch Soldier - AF - Malgrave Adventure` | 45-50 | Group Minion | 25 (Townie) | 171 |
| 21472 | Fort Westwatch Soldier | `Fort Westwatch Soldier AM - Malgrave Adventure` | 45-50 | Group Minion | 25 (Townie) | 171 |
| 21483 | Fort Westwatch Soldier | `Fort Westwatch Soldier HF1 - Malgrave Adventure` | 45-50 | Group Minion | 25 (Townie) | 170 |
| 21485 | Fort Westwatch Soldier | `Fort Westwatch Soldier Chua - Malgrave Adventure` | 45-50 | Group Minion | 25 (Townie) | 170 |
| 21500 | Dune Cannon | `Dune Cannon - Dominion Cannon - Malgrave Adventure - DY` | 45 | Group Grunt | 29 (Townie) | 170 |
| 21519 | Desert Pounder | `Desert Pounder - Exile Cannon - Malgrave Adventure - DY` | 45 | Group Grunt | 29 (Townie) | 170 |
| 21520 | Invisible Firework Attach Unit | `Invisible Firework Attach Unit - Malgrave Adventure - Flavor - DY` | 1 |  | 29 (Townie) | 219 |
| 21521 | Fort Westwatch Flare | `Fort Westwatch Flare - Malgrave Adventure - DY` | 1 |  | 29 (Townie) | 219 |
| 32338 | Water Hole | `Water Hole (Camps) - Malgrave Adventure - Dowsing` | 1 | Minion | 29 (Townie) | 219 |
| 32346 | Water Hole | `Water Hole (Trails) - Malgrave Adventure - Dowsing` | 1 | Minion | 29 (Townie) | 219 |
| 32430 |  | `Corpse Test Roan - Malgrave Adventure` | 6-7 | Minion | 10 (MeleeDPS) | 202 |
| 32445 | Roving Chompacabra | `Roving Chompacabra x5 - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 32486 | Roving Chompacabra | `Roving Chompacabra - Follower -  Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 32495 | Dustback Gnawer | `Dustback Gnawer - Malgrave Adventure` | 45-50 | Minion | 10 (MeleeDPS) | 1040 |
| 32496 | Holo-Crypt | `Holo-Crypt - Malgrave Adventure` | 1 |  | 29 (Townie) | 219 |
| 32507 | Old Land Mine | `Old Landmine - Scientist 3 - Malgrave Adventure` | 45-50 | Group Minion | 29 (Townie) | 1057 |
| 32750 | Falkrin Horn | `Falkrin Horn - Settler 4 - Malgrave Adventure` | 1 |  | 29 (Townie) | 219 |
| 32766 | Storm Shield | `Storm Shield - Malgrave Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 32859 | Dust Devil | `Smaller Dust Devil - Malgrave Adventure - Settler 4` | 45-50 | Challenger | 29 (Townie) | 219 |
| 32893 | Dustwing Scavenger | `Dustwing Scavenger - Malgrave Adventure` | 45-50 | Grunt | 10 (MeleeDPS) | 198 |
| 33095 | Sandmaw Alpha | `Sandmaw Alpha - Malgrave Adventure - Dagun Pack` | 45-50 | Minion | 8 (DefensiveHealer) | 1054 |
| 33096 | Sandmaw Padfoot | `Sandmaw Padfoot - Malgrave Adventure - Dagun Pack` | 45-50 | Minion | 8 (DefensiveHealer) | 1054 |
| 33173 | Caravan Master Braithwait | `Caravan Master Braithwait - Malgrave Adventure - Caravan Leader` | 45-50 | Grunt | 14 (RangedDPS) | 219 |
| 33194 | Wildskitter Sandclaw | `Wildskitter Sandclaw (Scrab) - Malgrave Adventure` | 45-50 | Grunt | 10 (MeleeDPS) | 853 |
| 33293 | Bonebreaker Warmonger (Disguise) | `Bonebreaker Warmonger - Malgrave Adventure - Explorer 5` | 45 |  | 20 (Tank) | 805 |
| 33294 | Sunstorm Warmonger (Disguise) | `Sunstorm Warmonger - Malgrave Adventure - Explorer 5` | 55 |  | 10 (MeleeDPS) | 806 |
| 33332 | Fire Extinguisher | `Fire Extinguisher - Malgrave Adventure - Settler 1` | 45 |  | 29 (Townie) | 219 |
| 33402 | Roving Chompacabra - Routes x 1 | `Roving Chompacabra - Routes x 1 - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 33403 | Roving Chompacabra - Routes x 2 | `Roving Chompacabra - Routes x 2 - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 33492 | Securitybot | `Security Bot - Malgrave Adventure - Settler 3 - Flavor` | 45 | Group Minion | 29 (Townie) | 219 |
| 33675 | Roving Chompacabra | `Roving Chompacabra x3 - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 33676 | Roving Chompacabra | `Roving Chompacabra x2 - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 33677 | Roving Chompacabra | `Roving Chompacabra x1 - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 33709 | Bot Dispenser | `Bot Dispenser - Malgrave Adventure - [Scientist 5]` | 1 |  | 29 (Townie) | 219 |
| 33725 | Dreg Path Indicator | `Dreg Path Indicator - Malgrave Adventure - [Scientist 5]` | 1 | Minion | 29 (Townie) | 219 |
| 33798 | Scrap-O-Teria Freebot | `Scrap-O-Teria Freebot - Malgrave Adventure - [Scientist 5]` | 45-50 | Challenger | 25 (Townie) | 219 |
| 33931 | Dead Dusthaven Settler | `Activatable Dusthaven Settler- Male - Malgrave Adventure - Soldier Setpiece 2` | 45-50 | Fodder | 25 (Townie) | 219 |
| 34317 | Bottle of Hellrose Nectar | `Bottle of  Hellrose Nectar - Fatigugue Resource - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 34346 | Oxian Corpse | `Oxian Corpse - Malgrave Adventure - Flavor` | 1 |  | 29 (Townie) | 219 |
| 34347 | Roan Corpse | `Roan Corpse - Malgrave Adventure - Flavor` | 1 |  | 29 (Townie) | 219 |
| 34381 | Spider Cocoon | `Spider Cocoon - Malgrave Adventure - Flavor` | 1 |  | 29 (Townie) | 219 |
| 34434 | Invisible Buzzbing Attractor | `Invisible Buzzbing Attractor - Malgrave Adventure - Flavor` | 1 |  | 29 (Townie) | 219 |
| 34456 | Gather Point | `Gather Point - Malgrave Adventure Taxi Gathers` | 1 |  | 29 (Townie) | 219 |
| 34659 | Invisible Unit | `Invisible Unit - Malgrave Adventure Soldier 4` | 25 |  | 29 (Townie) | 219 |
| 34715 | Target Practice - Beercan | `Target Practice - Beercan - Malgrave Adventure` | 1 | Fodder | 29 (Townie) | 219 |
| 34716 | Target Practice - Bottle | `Target Practice - Bottle - Malgrave Adventure` | 1 | Fodder | 29 (Townie) | 219 |
| 34717 | Target Practice - Cup | `Target Practice - Cup - Malgrave Adventure` | 1 | Fodder | 29 (Townie) | 219 |
| 34718 | Target Practice - Skull | `Target Practice - Skull - Malgrave Adventure` | 1 | Fodder | 29 (Townie) | 219 |
| 34731 | Darkspur Hitman | `Darkspur Hitman - D2  Human Male - Malgrave Adventure [MA1-CBC]` | 42-43 | Grunt | 13 (RangedDPS) | 709 |
| 34849 | Darkspur Mechanic | `Darkspur Mechanic - D2  Human Male Cluster - Malgrave Adventure Tract 1 - DY [MA1-CBC]` | 42-43 | Challenger | 20 (Tank) | 709 |
| 34971 | Invisible Unit | `Invisible Unit - Malgrave Adventure Intro Lockout` | 45-50 | Fodder | 29 (Townie) | 219 |
| 35130 | Oil Slick | `Oil Slick - Malgrave Adventure` | 40 | Minion | 29 (Townie) | 988 |
| 35146 | Small Fire | `Small Fire - Malgrave Adventure - Settler 1` | 45-50 | Challenger | 29 (Townie) | 219 |
| 35206 | Blistering Heat Visual Unit | `Blistering Heat Visual Unit - Malgrave Adventure ` | 1 |  | 29 (Townie) | 219 |
| 35266 | Invisible Obstacle Creature | `Invisible Obstacle Creature - Malgrave Adventure` | 1 |  | 29 (Townie) | 219 |
| 35301 | Generic Invisible Unit - Malgrave Adventure | `Generic Invisible Unit - Malgrave Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 35372 | Oil Slick Test | `Oil Slick Test - Malgrave Adventure - CLD` | 40 | Minion | 29 (Townie) | 988 |
| 35381 | Feed Sack | `Feed Sack (Laying Down) - Malgrave Adventure - Kurg Feed Resource` | 45-50 |  | 29 (Townie) | 219 |
| 35420 | Malgrave Adventure Tether Unit | `Malgrave Adventure Tether Unit - Malgrave Adventure` | 1-99 | Minion | 29 (Townie) | 1187 |
| 35447 | Sand Analyst | `Sand Anaylst - Malgrave Adventure - Flavor` | 45-50 | Grunt | 25 (Townie) | 219 |
| 35448 | Water Reclamation Technician | `Water Reclamation Technician - Malgrave Adventure - Flavor` | 45-50 | Grunt | 25 (Townie) | 219 |
| 35449 | Junior Manager | `Junior Manager - Malgrave Adventure - Flavor` | 45-50 | Grunt | 25 (Townie) | 219 |
| 35450 | Workbot | `Workerbot - Malgrave Adventure - Flavor` | 45-50 | Grunt | 25 (Townie) | 219 |
| 35464 | Cache 7 Bones - Crunching Bone 1 | `Cache 7 Bones - Crunching Bone 1 - Malgrave Adventure` | 1 |  | 29 (Townie) | 0 |
| 35465 | Cache 7 Bones - Crunching Bone 2 | `Cache 7 Bones - Crunching Bone 2 - Malgrave Adventure` | 1 |  | 29 (Townie) | 0 |
| 35466 | Cache 7 Bones - Crunching Bone 3 | `Cache 7 Bones - Crunching Bone 3 - Malgrave Adventure` | 1 |  | 29 (Townie) | 0 |
| 35467 | Cache 7 Bones - Crunching Bone 4 | `Cache 7 Bones - Crunching Bone 4 - Malgrave Adventure` | 1 |  | 29 (Townie) | 0 |
| 35517 | Dead Caravan Member | `Dead Caravan Member - Male - Malgrave Adventure` | 45 |  | 25 (Townie) | 219 |
| 35518 | Dead Caravan Member | `Dead Caravan Member - Female - Malgrave Adventure` | 45 |  | 25 (Townie) | 219 |
| 35519 | Dead Lopp Villager | `Dead Lopp Villager - Male - Malgrave Adventure` | 45-50 |  | 29 (Townie) | 219 |
| 35520 | Dead Lopp Villager | `Dead Lopp Villager - Female - Malgrave Adventure` | 45-50 |  | 29 (Townie) | 219 |
| 35643 | Roving Chompacabra | `Roving Chompacabra x5 - VETERAN - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 35644 | Roving Chompacabra | `Roving Chompacabra - VETERAN -  Routes x 1 - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 35645 | Roving Chompacabra | `Roving Chompacabra - VETERAN - Routes x 2 - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 35646 | Roving Chompacabra | `Roving Chompacabra x3 - VETERAN - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 35647 | Roving Chompacabra | `Roving Chompacabra x2 - VETERAN - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 35648 | Roving Chompacabra | `Roving Chompacabra x1 - VETERAN - Malgrave Adventure` | 45-50 | Minion | 29 (Townie) | 0 |
| 35659 | Sunstorm Captive | `Sunstorm Captive- F - Malgrave Adventure - Settler 4` | 45-50 | Group Minion | 25 (Townie) | 219 |
| 35660 | Sunstorm Captive | `Sunstorm Captive - M - Malgrave Adventure - Settler 4` | 45 | Group Fodder | 25 (Townie) | 219 |
| 35679 | Transport Pilot | `Transport Pilot - Malgrave Adventure - Flavor` | 45-50 | Fodder | 25 (Townie) | 219 |
| 35685 | Abandoned Transport | `Malgrave Adventure - Crashed Ship - Scientist 3` | 1 |  | 29 (Townie) | 219 |
| 35718 | Repairs Vendor | `Repairs Vendor - Malgrave Adventure` | 1 | Fodder | 25 (Townie) | 219 |
| 35762 | Fire | `Fire - Malgrave Adventure` | 15 |  | 29 (Townie) | 219 |
| 35786 | Small Fire | `Small Fire - Malgrave Adventure` | 45-50 | Challenger | 29 (Townie) | 219 |
| 35787 | Blacksun Transport | `Malgrave Adventure - Flavor` | 45 |  | 28 (Townie) | 219 |
| 35822 | Protostar Ship | `Protostar Ship - DUMMY TAXI - Malgrave Adventure` | 1 |  | 29 (Townie) | 219 |
| 35823 | Protostar Ship Gangplank | `Protostar Ship Gangplank - DUMMY TAXI - Malgrave Adventure` | 1 |  | 29 (Townie) | 219 |
| 35868 | Desert Drone | `Desert Drone - Malgrave Adventure - Hunting - Veteran` | 50 | Minion | 10 (MeleeDPS) | 258 |
| 35870 | Stray Oxian{p:Stray Oxian} | `Stray Oxian - Malgrave Adventure - Hunting - Veteran` | 50 | Minion | 20 (Tank) | 413 |
| 35871 | Malgrave Sand Pincher | `Malgrave Sand Pincher - Malgrave Adventure - Hunting Creature - Veteran` | 50 | Minion | 20 (Tank) | 549 |
| 36435 | 1m Cylinder Obstacle | `1m Cylinder Obstacle - Malgrave Adventure` | 1-99 |  | 29 (Townie) | 219 |
| 36436 | 2m Cylinder Obstacle | `2m Cylinder Obstacle - Malgrave Adventure` | 1-99 |  | 29 (Townie) | 219 |
| 36437 | 3m Cylinder Obstacle | `3m Cylinder Obstacle - Malgrave Adventure` | 1-99 |  | 29 (Townie) | 219 |
| 36438 | 4m Cylinder Obstacle | `4m Cylinder Obstacle - Malgrave Adventure` | 1-99 |  | 29 (Townie) | 219 |
| 36439 | 5m Cylinder Obstacle | `5m Cylinder Obstacle - Malgrave Adventure` | 1-99 |  | 29 (Townie) | 219 |
| 36440 | 6m Cylinder Obstacle | `6m Cylinder Obstacle - Malgrave Adventure` | 1-99 |  | 29 (Townie) | 219 |
| 36511 | Mine Door | `Mine Door - Malgrave Adventure - Mine Door` | 1 |  | 29 (Townie) | 219 |
| 37191 | Force Field Door | `Forcefield Door - Fort Westwatch - Malgrave Adventure` | 16 |  | 29 (Townie) | 219 |
| 37208 | The Caretaker | `The Caretaker - Malgrave Adventure Quest Giver` | 45 | Raid Prime (40 Man) | 29 (Townie) | 219 |
| 37209 | Eldan Nano-Fabricator | `Eldan Nano-Fabricator - Malgrave Adventure Reputation Vendor` | 50 | Fodder | 29 (Townie) | 219 |
| 37311 | Signal Flare | `Signal Flare - Malgrave Adventure` | 45 |  | 29 (Townie) | 219 |
| 48359 | Crimson Regimental Recruit | `Dominion Slayer - Galeras Tract 2 [GA2-CBC]` | 15-18 | Minion | 11 (MeleeDPS) | 170 |
| 53006 | Cactus Fruit | `Cactus Fruit - Rotten - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 53007 | Chicken | `Chicken - Rotten - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 53008 | Food Crate | `Food Crate Trail Find - Rotten - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 53009 | Banana | `Banana - Rotten - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 53022 | Cheese | `Cheese - ROTTEN - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 53023 | Roan Steak | `Roan Steak - ROTTEN - Malgrave Adventure - Food Resource` | 45-50 |  | 29 (Townie) | 219 |
| 53032 | Caravan Member | `Caravan Member - Veteran - Human M1 - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53033 | Caravan Member | `Caravan Member - Veteran - Human F1 - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53034 | Caravan Member | `Caravan Member - Veteran - Human M2 - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53035 | Caravan Member | `Caravan Member - Veteran - Human F2 - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53036 | Caravan Member | `Caravan Member - Veteran - Aurin M - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53037 | Caravan Member | `Caravan Member - Veteran - Aurin F - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53038 | Caravan Member | `Caravan Member - Veteran - Granok M - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53039 | Caravan Member | `Caravan Member - Veteran - Granok F - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53040 | Caravan Member | `Caravan Member - Veteran - Mordesh M - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53041 | Caravan Member | `Caravan Member - Veteran - Mordesh F - Malgrave Adventure - Exile Caravan` | 50 | Grunt | 14 (RangedDPS) | 171 |
| 53042 | Caravan Member | `Caravan Member - Veteran - Human M1 - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53043 | Caravan Member | `Caravan Member - Veteran - Human F1 - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53044 | Caravan Member | `Caravan Member - Veteran - Human M2 - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53045 | Caravan Member | `Caravan Member - Veteran - Human F2 - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53046 | Caravan Member | `Caravan Member - Veteran - Chua M - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53047 | Caravan Member | `Caravan Member - Veteran - Chua F - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53048 | Caravan Member | `Caravan Member - Veteran - Draken M - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53049 | Caravan Member | `Caravan Member - Veteran - Draken F - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53050 | Caravan Member | `Caravan Member - Veteran - Mechari M - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53051 | Caravan Member | `Caravan Member - Veteran - Mechari F - Malgrave Adventure - Dominion Caravan` | 50 | Grunt | 14 (RangedDPS) | 170 |
| 53251 | Leraak | `Leraak - Malgrave Adventure` | 50 | Group Grunt | 25 (Townie) | 219 |
| 53425 | Leftover Water | `Leftover Water - Settler 1 - Malgrave Adventure` | 45-50 |  | 29 (Townie) | 219 |
| 53427 | Salvaged Hay | `Salvaged Hay - Settler 1 - Malgrave Adventure` | 45-50 |  | 29 (Townie) | 219 |
| 53430 | Butchered Roan Meat | `Butchered Roan Meat - Settler 1 - Malgrave Adventure` | 45-50 |  | 29 (Townie) | 219 |
| 53494 | 8m Cylinder Obstacle | `8m Cylinder Obstacle - Malgrave Adventure` | 1-99 |  | 29 (Townie) | 219 |
| 53805 | Dustwing Scavenger | `[Fly In] Dustwing Scavenger - Malgrave Adventure` | 45-50 | Grunt | 10 (MeleeDPS) | 198 |
| 54554 | Malgrave Boss Loot Creature | `Malgrave Boss Loot Creature - Malgrave Adventure` | 40-50 | Group Prime | 29 (Townie) | 218 |
| 55039 | Smoldering Ground | `Smoldering Ground - Soldier 4 - Malgrave Adventure` | 1 |  | 29 (Townie) | 219 |
| 56128 | Protostar Transport | `Malgrave Adventure - Taxi - Settler 3 to Scientist 4` | 45-50 |  | 29 (Townie) | 219 |
| 58367 | Caravan Member | `Caravan Member - Human M1 - Malgrave Adventure - Exile Caravan -  T_ATTACH_VISUAL_GROUP ra` | 45-50 | Grunt | 14 (RangedDPS) | 171 |
| 67393 | Scrapsting Pincher | `Scrapsting Pincher - Malgrave Adventure - Explorer 2 - VETERAN` | 50 | Grunt | 10 (MeleeDPS) | 549 |
| 68168 | Angry Swarm | `Angry Swarm - Soldier 3 - Malgrave Adventure` | 45 | Challenger | 29 (Townie) | 218 |
| 68169 | Angry Swarm | `Angry Swarm VETERAN - Soldier 3 - Malgrave Adventure` | 50 | Challenger | 29 (Townie) | 218 |
| 68189 | Cactosponge | `Cactosponge - Invisible Unit - Malgrave Adventure - Settler 2` | 45 | Fodder | 29 (Townie) | 219 |

## Rewards and medals

- Bronze: at least 1 settler survives; silver: at least 20; gold: all 30 (reference,
  [WF]). Achievements: under 80 minutes (later 55), no team deaths, Pathfinder
  (every destination), "Caravan Master" title (veteran gold) (reference,
  https://wildstar.fandom.com/wiki/Category:The_Malgrave_Trail_achievements).
  Reloaded: caravan 10% faster, armed members stronger, Settler bonus doubled
  (reference, [RL]). Achievement category 79 (derived).

## Implementation status (2026-10-13)

Built to **Level 2** (`docs/research/2026-10-13-malgrave-trail.md`; client test #281, leftovers #282-#285; data and generator: `malgrave-trail.json`,
`tools/research/malgrave.py`; the choices: `docs/design/designed-values.md`, "The Malgrave Trail").

**What the tables settled that this document had as open questions (derived).** The creature rows' descriptions name the setpiece of each creature
("... - Malgrave Adventure - Settler 1", "Water Hole Trail - ... Explorer 1 to Explorer 2", the taxis "Settler 3 to Scientist 4", "Soldier 2 to
Scientist 3", "Soldier 5 to End"): every Path has a **trail of five stages** and the votes join them.

| Stage | Explorer | Settler | Scientist | Soldier |
|---|---|---|---|---|
| 1 | Granite Lake (103) | Braithwait Ranch (101) | Greenleaf Ridge (102) | Nelly's Fill'em Up (48) |
| 2 | Rusty's Scrapyard (33) | Sunfeather Nesting Grounds (38) | Winged Fury Crest (36) | Dusthaven (51) |
| 3 | Brokenhorn Valley (34) | Area 77 (35) | Sandyhive (55) | Rumbling Fields (37) |
| 4 | Bonebreaker Village (50) | Skywing Outpost (104) | Seaview Plateau (77) | Blisterbone Staging Grounds (82) |
| 5 | Sunstorm Village (41) | Skywing Village (79) | Clunk's Scrap-O-Teria (40) | Uboshwa (54) |

The vote after each destination (guess, built so that its options are the destination's successors): Granite Lake 3, Braithwait Ranch 7,
Greenleaf Ridge 11, Nelly's 16; Rusty's 4, Sunfeather 8, Winged Fury Crest 12 or 13 (the teleporter), Dusthaven 17; Brokenhorn 5, Area 77 9 / 22 / 55
(the Protostar price), Sandyhive 18, Rumbling Fields 14; Bonebreaker 6, Skywing Outpost 10, Seaview 15, Blisterbone 19; stage 5 goes on to Fort Westwatch.
The easy route of the guide is a path of this graph.

Hellrose Nectar lowers the caravan's fatigue: Sunstorm Village shares its own when its event is won, and at Dusthaven every Damaged Still that is
whole when the marauders are dead gives some (texts 178650, 178653, 182220 and 178762, derived; the amounts are guesses). Burning the stills and the
goal to save them (objective 861) are not built (#284).

| Part | Level | What stops it there |
|---|---|---|
| Entry (`!instance enter 1181`, Sim Core 53083 in Southern Grimvault), start at Thirsty Creek, no lockout | 1 | the start is the anchor of Braithwait's story (derived anchor, guess) |
| The adventure (Exodus, 19 votes, 20 destinations with their events, the road, the camp, the ships and the teleporter, Fort Westwatch, medals) | 2 | the graph between destinations and every rate are ours (guess) |
| The caravan (members, food, water, kurg feed, fatigue, the Paths' buffs, the Reloaded tuning) | 2 | the numbers are guesses; no resource bar (#284) |
| The 33 events (chains, creatures, credit, deadlines, gains and costs; road events at the place where the caravan stops) | 2 | places are anchors or rings (guess); Path-gated actions and carrying stand in (#282) |
| Gurk and Murk, Elemental Horror, Blisterbone Dreglord, Ob'mar, Skywing Stormmother, Sunfeather Eviscerator | 2 | cadences and thresholds are guesses; the Horror's shared health and spin attack are not built (#283) |
| Trash (62 kits from the archived ability lists; 20 packs of ambient fauna) | 2 | cadences are guesses |
| Medals | 2 | bronze 1 member, silver 20, gold all 30 as three held objectives (guess that 5222-5224 are the medals) |
| Loot (group boss tier) | 1 | no dungeon tables exist in the client; Catalog data is #217 |
| Veteran | 2 | health from the archived veteran pages; one Creature2 row serves both difficulties (#283) |

Not built (labelled in the data, filed): the Abandoned Mine, the Dusthaven stills, the Sandyhive hellfire flowers, veteran food poisoning, the
Caravan Event Action Bar, the rookie challenge (5187), achievements, the caravan walking with the group (#284); Path actions, carried items, the
virtual items Bug Bomb and Medical Grenade, the hub vendors (#282).

## Open questions

1. The destination graph (which vote follows which destination): the vote texts and the trails fit the one built; retail may differ (#285).
2. Resource consumption rates and the fatigue formula: designed (see designed values), not published.
3. Whether the completes-the-event flag on Bonebreaker's 39 and Exodus's 175 ended those events in retail (built as: no, the chain does).
4. Ob'mar is on two events (Bonebreaker Village 824, Skywing Outpost 245); built at Bonebreaker Village.

## Appendix: other derived abilities


#### Blisterbone Dreglord

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Activating | 70332 |   |  |  | `Malgrave Adventure - Blisterbone Drumb - Generic Quest Spell (1817) - Instant Activate + Busy` | derived |

#### Other adventure spells

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Malgrave Adventure Testing Buff | 27671 |   |  | prop7=10000, prop0=2000, prop1=1400, prop2=2000, prop3=1000, prop3=2000 | `Malgrave Adventure Testing Buff` | derived |
| Poison Damage | 27861 |   |  | dmg magic DoT 0 | `Poison Damage - Malgrave Adventure - Hazard Spell [O]` | derived |
| Pay the Toll! | 27886 |   |  |  | `Pay the toll! - Malgrave Adventure` | derived |
| Fire Bomb | 27926 |   | cast 2s | dmg magic 0.35, ->s27927, npc delay 1000ms | `Fire Bomb - Malgrave Adventure - Marauder - Eeklu - No Combat [O]` | derived |
| Fire Bomb - Proxy | 27927 |   |  | dmg magic 0.18 | `Fire Bomb - Proxy - Malgrave Adventure - Marauder - Eeklu - No Combat [O]` | derived |
| Dust Devil | 27929 | TD13474 (circle r15) |  | ->s27930, MoveSpeed=0.7 | `Dust Devil - Malgrave Adventure - Main` | derived |
| Dust Devil | 27930 |   |  | dmg tech 0.25, forced move, prop134=0 | `Dust Devil - Malgrave Adventure - Knockback & Damage [O]` | derived |
| Dust Devil | 27931 |   |  | MoveSpeed=0.5 | `Dust Devil - Malgrave Adventure - Sandstorm Proxy` | derived |
| Dust Devil | 27932 |   |  | MoveSpeed=0.7 | `Dust Devil - Malgrave Adventure - Warning -l Proxy` | derived |
| Blistering Heat | 27935 |   |  | dmg magic DoT 0.08 | `Blistering Heat 1 - Malgrave Adventure - Hazard Low Threshold DoT - DY` | derived |
| Blistering Heat | 27936 |   |  | dmg magic DoT 0.16, MoveSpeed=0.7 | `Blistering Heat 2 - Malgrave Adventure - Hazard DoT + Slow - DY` | derived |
| Blistering Heat | 27946 |   |  | dmg magic DoT 0.24, MoveSpeed=0.7, ->s27947 | `Blistering Heat 3 - Malgrave Adventure - Hazard DoT + Slow [O]` | derived |
| Heat Exhaustion | 27947 |   |  | Stun 4s | `Heat Exhaustion - Malgrave Adventure - Hazard - Extream Heat - Stun` | derived |
| Lightning Storm | 27948 |   | chan 3s | dmg magic 0.35, npc delay 3000ms | `Lightning Storm - Malgrave Adventure - Falkrin - No combat [W]` | derived |
| RPG Attack | 27950 |   | cast 1.5s | dmg phys 0.35, npc delay 1000ms | `RPG Attack - Malgrave Adventure - Blacksun Destructor - No Combat [O]` | derived |
| Electric Grenade | 27952 | TD1886+1 (circle r5 x2) | chan 3s | dmg tech 0.35 | `Electric Grenade - Malgrave Adventure - Dregg [O]` | derived |
| Electric Grenade | 27953 |   | chan 3s | dmg tech 0.35 | `Electric Grenade Proxy Field - Malgrave Adventure - No Combat [O]` | derived |
| Sweeping Swing | 27956 | TD1651 (cone 5l 45deg) | cast 3s | dmg phys 0.7 | `Sweeping Swing - Malgrave Adventure - Grund Juggernaut - No Combat` | derived |
| Frenzy of Stings | 27966 |   | chan 4.5s | dmg magic 0.08/0.08/0.08/0.08/0.08/0.08 | `Buzzbing - Malgrave Adventure - No Combat [O]` | derived |
| Ravenok Rush | 27969 |   | cast 2s | dmg phys 0.35, forced move | `Ravenok Rush - Malgrave Adventure - No Combat [O]` | derived |
| Broodmother's Call | 27998 |   | cast 1s, cd 3s |  | `Broodmother's Call - Malgrave Adventure` | derived |
| Peck | 28016 |   |  | dmg phys 0.5 | `Peck - Malgrave Adventure Ravenok 2 - No Combat [O]` | derived |
| Peck | 28017 |   |  | dmg phys 0.5 | `Peck - Malgrave Adventure Ravenok 2 - No Combat [O]` | derived |
| Summon Scrab | 28018 |   |  | summon c32337 | `Summon Scrab - Malgrave Adventure` | derived |
| Turret Blast | 28029 |   | chan 3s | dmg phys 0 | `Turret Blast - Malgrave Adventure [O]` | derived |
| Deadly Aim | 28039 |   | cast 2.25s, cd 4s |  | `Deadly Aim - Dregg Boss -  Malgrave Adventure` | derived |
| [DEPRECATE] Cloaked in Shadow | 28040 |   |  | MoveSpeed=5, Stun 3s | `Cloaked in Shadow - Dregg Boss - Malgrave Adventure` | derived |
| Malgrave Adventure - Daytime Sky | 28085 |   |  |  | `Malgrave Adventure - Daytime Sky` | derived |
| Malgrave Adventure - Nighttime Sky | 28086 |   |  |  | `Malgrave Adventure - Nighttime Sky` | derived |
| Malgrave Adventure - Dawn/Dusk Sky | 28087 |   |  |  | `Malgrave Adventure - Dawn/Dusk Sky` | derived |
| Mine - Cloak | 28088 |   |  |  | `Mine - Cloak - Dregg Mine - Malgrave Adventure` | derived |
| Revealed | 28089 |   |  |  | `Revealed - Cloak - Dregg Mine - Malgrave Adventure` | derived |
| Malgrave Adventure - Rain Storm | 28098 |   |  |  | `Malgrave Adventure - Rain Storm` | derived |
| Malgrave Adventure - Sandstorm Sky | 28116 |   |  |  | `Malgrave Adventure - Sandstorm Sky` | derived |
| Malgrave Adventure - Brutal Heat Sky | 28125 |   |  |  | `Malgrave Adventure - Brutal Heat Sky` | derived |
| Bullet Sprinkler | 28153 |   |  | ->s27766, ->s27789, MoveSpeed=0, npc delay 6100ms, ->s28057 | `Bullet Sprinkler - Malgrave Adventure` | derived |
| Insect Swarm | 28294 |   |  |  | `Malgrave Adventure - Insect Swarm` | derived |
| Bug Bomb | 28296 | TD2335+1 (circle r5 x2) |  | ->s28295 | `Bug Bomb - Malgrave Adventure` | derived |
| Ambush-PrepSpell | 28303 |   |  | scale | `Random Ambush - PrepSpell  Malgrave Adventure` | derived |
| Dust Devil | 28351 |   |  | prop134=0 | `Knockback- Dust Devil - Proxy Fluff (prevent reapplication) - Malgrave Adventure` | derived |
| Firebloom | 28365 |   |  | summon c20160, summon c20161, summon c20162, ->s28366, ->s28367, ->s28368, ->s28369, ->s28370, summon c20163, summon c20164, summon c20165, ->s28371, npc delay 2000ms | `Firebloom - Base - Hellrose - Malgrave Adventure` | derived |
| Carrying Fire Extinguisher | 28390 |   | cast 2s |  | `Carrying Fire Extinguisher - Malgrave Adventure - Action Bar` | derived |
| Radiation Exposure | 28402 |   |  | dmg magic DoT 0.05, ->s56475 | `Radiation Exposure 1 - Malgrave Adventure - Hazard Low Threshold DoT - DY` | derived |
| Radiation Exposure | 28403 |   |  | dmg magic DoT 0.1, ->s56475 | `Radiation Exposure 2 - Malgrave Adventure - Hazard Med Threshold DoT - DY` | derived |
| Radiation Exposure | 28406 |   |  | dmg magic DoT 0.15, ->s56475 | `Radiation Exposure 3 - Malgrave Adventure - Hazard High Threshold DoT - DY` | derived |
| Random Spawn Signal | 28419 |   |  |  | `Random Spawn Signal - Malgrave Adventure` | derived |
| Grismaran Flux | 28432 |   |  | dmg magic DoT 0, ->s28433 | `Space Dysentery - Malgrave Adventure - Base` | derived |
| Spread Space Dysentery | 28433 |   | chan 0.15s | ->s28432 | `Spread Space Dysentery - Malgrave Adventure` | derived |
| Grismaran Flux | 28445 |   |  | dmg magic DoT 0N/0V | `Grismaran Flux - Malgrave Adventure` | derived |
| Medical Grenade | 28450 | TD8855+1 (circle r10 x2) | cd 2s |  | `Medical Grenade - Malgrave Adventure` | derived |
| Harvest Water Sac | 28459 |   | cast 3s |  | `Harvest Water Sac - Malgrave Adventure` | derived |
| Little Tar Grow | 28569 |   |  | scale | `Little Tar Grow - Malgrave Adventure` | derived |
| Throw Bomb - 1st Bomb | 28600 |   | chan 5s | dmg phys 0 | `Throw Bomb - 1st Bomb - Malgrave Adventure` | derived |
| Throw Bomb - 2nd Bomb | 28601 |   | chan 5s | dmg phys 0 | `Throw Bomb - 2nd Bomb - Malgrave Adventure` | derived |
| Throw Bomb - 3rd Bomb | 28602 |   | chan 5s | dmg phys 0 | `Throw Bomb - 3rd Bomb - Malgrave Adventure` | derived |
| Throw Bomb - 4th Bomb | 28603 |   | chan 5s | dmg phys 0 | `Throw Bomb - 4th Bomb - Malgrave Adventure` | derived |
| Alcohol Fire | 28676 |   |  |  | `Alcohol Fire - Malgrave Adventure` | derived |
| Demoralized | 28833 |   |  | DmgTakenPhys=5, DmgTakenTech=5, DmgTakenMagic=5 | `Demoralized - Malgrave Adventure` | derived |
| Plant Explosive Charge | 28885 |   | cast 3s |  | `Plant Explosive Charge - Solider 4 - Malgrave Adventure` | derived |
| Food Collected | 35801 |   |  |  | `Food Collected - Malgrave Adventure Loot Spell` | derived |
| Water Collected | 35802 |   |  |  | `Water Collected - Malgrave Adventure Loot Spell` | derived |
| Kill Water Hole | 35875 |   |  |  | `Kill Water Hole - Malgrave Adventure` | derived |
| Rad Blaster | 35923 | TD860 (square 3w x 22l) | chan 10.5s | dmg tech DoT 0.3, dmg tech 0.7 | `Rad Blaster - Dreg - Malgrave Adventure - NO COMBAT` | derived |
| Rad Blaster | 35937 |   | chan 10.5s | dmg tech DoT 0, dmg tech 0 | `Rad Blaster - Dreg - Malgrave Adventure` | derived |
| Debug - Ludicrous Speed - Test Buff - Malgrave Adventure | 35961 |   |  | MoveSpeed=50 | `Debug - Ludicrous Speed - Malgrave Adventure` | derived |
| Malgrave Adventure - Daytime Sky w/ Fire | 36099 |   |  |  | `Malgrave Adventure - Daytime Sky w/ Fire` | derived |
| Eating Your Supplies | 36106 |   | chan 3.6s |  | `Eating Your Supplies - Malgrave Adventure - Sci 3` | derived |
| Malgrave Adventure - Storm Sky | 36109 |   |  |  | `Malgrave Adventure - Storm Sky` | derived |
| Rad Blaster | 36125 | TD1008 (rect 3w x 15l) | chan 10.5s | dmg tech DoT 0.13, dmg tech 0.75 | `Rad Blaster - Dreg Junker - Malgrave Adventure [O]` | derived |
| Malgrave Adventure - Dreg Combat Music | 36205 |   |  |  | `Malgrave Adventure - Dreg Combat Music` | derived |
| Malgrave Adventure - Misc Combat Music | 36206 |   |  |  | `Malgrave Adventure - Misc Combat Music` | derived |
| Gnashing Teeth | 36716 | TD244 (cone 5l 30deg) | chan 3.6s | dmg phys 0.75/0.75/1.25, Knockdown 2.5s, forced move | `Gnashing Teeth - Dagun - Malgrave Adventure NonCombat [O]` | derived |
| Rifle through Pockets | 38017 |   |  |  | `Rifle through Pockets - Malgrave Adventure` | derived |
| Flurry of Claws | 38138 |   | cast 4.1s, chan 4s, cd 10s |  | `Malgrave Adventure - FLUFF SPELL - No Damage` | derived |
| Hellrose Nectar Collected | 38262 |   |  |  | `Hellrose Nectar Collected - Malgrave Adventure Loot Spell` | derived |
| Malgrave Adventure - Invisible Convo Unit - Junk Display | 38410 |   |  |  | `Malgrave Adventure - Invisible Convo Unit - Junk Display` | derived |
| Malgrave Adventure - Invisible Convo Unit - Corpse Display | 38411 |   |  |  | `Malgrave Adventure - Invisible Convo Unit - Corpse Display` | derived |
| Malgrave Adventure - Invisible Convo Unit - Fight Facility | 38412 |   |  |  | `Malgrave Adventure - Invisible Convo Unit - Fight Facility` | derived |
| Malgrave Adventure - Invisible Convo Unit - Target Practice Facility | 38413 |   |  |  | `Malgrave Adventure - Invisible Convo Unit - Target Practice Facility` | derived |
| Ram | 38643 |   |  | dmg phys 0.8 | `Roan - Auto-Attack #1 - Malgrave Adventure [AA]` | derived |
| Ram | 38644 |   |  | dmg phys 0.8 | `Roan - Auto-Attack #2 - Malgrave Adventure [AA]` | derived |
| Target Practice | 38733 |   | cast 2s | forced move, npc delay 2000ms | `Target Practice - Oghra - Malgrave Adventure` | derived |
| Target Practice | 38739 |   | cast 2s | forced move, npc delay 2000ms | `Target Practice - Grund - Malgrave Adventure` | derived |
| Target Practice | 38742 |   | cast 2s | forced move, npc delay 2000ms | `Target Practice - Eeklu - Malgrave Adventure` | derived |
| Target Practice | 38746 |   | cast 2s | forced move, npc delay 2000ms | `Target Practice - Human Staff - Malgrave Adventure` | derived |
| Target Practice | 38747 |   | cast 2s | forced move, npc delay 2000ms | `Target Practice - Dreg Arm Cannon - Malgrave Adventure` | derived |
| Bolstered | 39213 |   |  | prop138=3, MoveSpeed=1.5, scale | `Bolstered - Buff - Malgrave Adventure` | derived |
| Frightened | 39214 |   |  | prop138=0.5, MoveSpeed=0.5, scale | `Frightened - DeBuff - Malgrave Adventure` | derived |
| Short Leash | 39217 | TD14997 (circle r3) |  | Tether | `Short Leash - Malgrave Adventure` | derived |
| Summon Stormcaller | 39256 |   | cast 1.5s | ->s39259 | `Summon Stormcaller - Malgrave Adventures - Sparrek Cloudborn - Base n` | derived |
| Summon Stormcaller - Proxy | 39259 | TD2109 (circle r7) |  | dmg magic 1, summon c19524, Knockdown 1.5s, forced move | `Proxy Summon Stormcaller - Malgrave Adventures - Sparrek Cloudborn - Proxy n [W]` | derived |
| Dreg Infiltrator - Name Change - Malgrave Adventure | 39277 |   |  | AssaultRating=2.5, prop102=1.5 | `Dreg Infiltrator - Name Change - Malgrave Adventure` | derived |
| The Claws | 39304 | TD124 (cone 7l 90deg) | cast 3s, chan 3.3s | dmg phys 0.15/0.15/0.15 | `The Claws - Malgrave Adventure - Scrab - CLD [W]` | derived |
| Precision Combat | 39363 |   |  | proc | `Precision Combat - Malgrave Adventure` | derived |
| Crippling Blow | 39364 |   |  | MoveSpeed=0.4 | `Crippling Blow- Malgrave Adventure` | derived |
| Wild Barrage | 39406 | TD243 (circle r3) | cast 0.5s | dmg phys 0.1/0.1/0.1/0.1/0.1/0.1/0.1/0.1/0.1/0.15, Knockdown 2s, npc delay 5900ms | `Wild Barrage - NO COMBAT -  Humanoid Pistols - Progressive - Base n - Malgrave Adventure [W]` | derived |
| Rend | 39895 | TD585+20 (cone 7l 20deg x9; circle r2.2 x3; cone 7l 5deg x9) | cast 1s | dmg phys 2/2/2, npc delay 5900ms | `Rending Wave - NO COMBAT - Malgrave Adventure - Humanoid Claws - Base n [O]` | derived |
| Blade Vortex | 39898 | TD1629 (circle r6) | cast 1s | dmg phys 0.75/0.75/0.75/0.75/0.75/0.75/0.75/0.75/0.75/0.75, npc delay 2000ms | `Bladespin - NO COMBAT - Malgrave Adventure - Humanoid 1H Sword - Base [O]` | derived |
| Freebot Taunt | 39927 |   |  | Taunt 14s | `Freebot Taunt - Malgrave Adventure` | derived |
| Caretaker Disguise | 40017 |   |  |  | `Caretaker Disguise - Malgrave Adventure` | derived |
| Malgrave Adventure - Daytime Sky - Quick Transition | 40087 |   |  |  | `Malgrave Adventure - Daytime Sky - Quick Transition` | derived |
| Malgrave Adventure - Nighttime Sky - Quick Transition | 40088 |   |  |  | `Malgrave Adventure - Nighttime Sky - Quick Transition` | derived |
| Malgrave Adventure - Dawn/Dusk Sky - Quick Transition | 40089 |   |  |  | `Malgrave Adventure - Dawn/Dusk Sky - Quick Transition` | derived |
| Malgrave Adventure - Sandstorm Sky - Quick Transition | 40090 |   |  |  | `Malgrave Adventure - Sandstorm Sky - Quick Transition` | derived |
| Malgrave Adventure - Brutal Heat Sky - Quick Transition | 40091 |   |  |  | `Malgrave Adventure - Brutal Heat Sky - Quick Transition` | derived |
| Malgrave Adventure - Daytime Sky w/ Fire - Quick Transition | 40092 |   |  |  | `Malgrave Adventure - Daytime Sky w/ Fire - Quick Transition` | derived |
| Malgrave Adventure - Storm Sky - Quick Transition | 40093 |   |  |  | `Malgrave Adventure - Storm Sky - Quick Transition` | derived |
| Hellrose Effects | 40412 |   |  | ->s40413, ->s40452 | `Hellrose Effects Base - Malgrave Adventure` | derived |
| Hellrose Doused | 40413 |   |  |  | `Hellrose Effects Proxy - Malgrave Adventure` | derived |
| Severing Vital Roots | 40450 |   |  |  | `Severing Vital Roots (CSI) - Hellrose - Malgrave Adventure` | derived |
| Hellrose Burn | 40452 |   |  |  | `Hellrose Effects Proxy - Malgrave Adventure` | derived |
| Radiation Exposure | 56475 |   |  | prop7=-50, AssaultRating=-2, SupportRating=-2 | `Radiation Exposure - Stacking Debuff - Malgrave Adventure` | derived |
| Food Poisoning | 56507 |   |  | dmg phys 0.03, prop7=0.97 | `Food Poisoning - Malgrave Adventure - Veteran` | derived |
| Rotten Food Detection | 56516 | TD2415 (circle r5) |  |  | `Rotten Food Detection - Malgrave Adventure - Veteran` | derived |
| Food Collected | 56547 |   |  |  | `Food Collected - Rotten - Malgrave Adventure Loot Spell` | derived |
| Slow and Steady | 56631 |   |  | MoveSpeed=0.75 | `Standstorm Speed Debuff - Veteran - Malgrave Adventure` | derived |
| Speed Burst | 56858 |   |  | MoveSpeed=0.5 | `Speed Burst - Supply Thief - Malgrave Adventure` | derived |
| Vanish | 56892 |   |  | despawn, Blind 1.2s, Hold | `Vanish - Supply Thief - Malgrave Adventure` | derived |
| Drop Supplies | 57176 |   |  | proc | `Drop Supplies (Proc Base) - Supply Thief - Malgrave Adventure` | derived |
| Drop Supplies | 57177 |   |  |  | `Drop Supplies (Proc) - Supply Thief - Malgrave Adventure` | derived |
| Drop Supplies | 57200 |   |  |  | `Drop Supplies (Proc) - Supply Thief - Malgrave Adventure` | derived |
| Severing Vital Roots | 57221 |   |  | ->s40450 | `Severing Vital Roots (Base) - Hellrose - Malgrave Adventure` | derived |
| Severing Vital Roots | 57222 |   |  |  | `Severing Vital Roots (Lockout) - Hellrose - Malgrave Adventure` | derived |
| Hellfire Spores | 57282 | TD8343 (circle r10) | cast 1.5s | summon c53317 | `Hellfire Spores - Malgrave Adventure` | derived |
| Hellfire Spores | 57298 | TD2435 (circle r10) |  | dmg phys 2, despawn | `Hellfire Spores - Malgrave Adventure` | derived |
| Warrior Grave | 57639 | TD2409 (circle r3) | cast 4s |  | `Warrior Grave - Draken Burial Hazard - Malgrave Adventure` | derived |
| Ghostly Vanish | 57640 |   |  | despawn | `Ghostly Vanish - Draken Burial Hazard - Malgrave Adventure` | derived |
| Flourishing Combo | 57664 | TD7168+5 (circle r2; cone 5l 60deg; cone 5l 80deg; cone 5l 100deg; cone 5l 120deg; rect 1w x 6l) | cast 3.6s | dmg phys 1/1, ->s30334, npc delay 1500ms | `Flourishing Combo (NCB) - Awakened Warrior - Draken Burial Hazard - Malgrave Adventure [S]` | derived |
| Whitevale Adventure Tuning Buff - Trash | 63261 |   |  | AssaultRating=1.12, SupportRating=1.12, prop0=1.12, prop1=1.12, prop2=1.12, prop3=1.12, prop42=1.3, AssaultRating=1.15, SupportRating=1.15, prop0=1.15, prop1=1.15, prop2=1.15, prop3=1.15, prop42=0.85, prop7=1.15, prop40=1.15, prop41=1.15, heal, InterruptArmor=3, prop46=3 | `Malgrave Adventure Tuning Buff - Veteran Trash` | derived |
| Summon Scrab | 65801 |   |  | summon c32337 | `Summon Scrab (at) - Malgrave Adventure` | derived |
| Ram | 66140 |   |  | dmg phys 0.8 | `(at) Roan - Auto-Attack #1 - Malgrave Adventure [AA]` | derived |
| Ram | 66141 |   |  | dmg phys 0.8 | `(at) Roan - Auto-Attack #2 - Malgrave Adventure [AA]` | derived |
| Summon Stormcaller | 66146 |   | cast 1.5s | ->s69214 | `Summon Stormcaller - Malgrave Adventures - Sparrek Cloudborn - Base n` | derived |
| Freebot Taunt | 66165 |   |  | Taunt 14s | `Freebot Taunt - Malgrave Adventure` | derived |
| Hellfire Spores | 66386 | TD8343 (circle r10) | cast 1.5s | summon c53317 | `Hellfire Spores - Malgrave Adventure` | derived |
| Summon Stormcaller | 69214 | TD2109 (circle r7) |  | dmg magic 1, summon c19524, Knockdown 1.5s, forced move | `Proxy Summon Stormcaller - Malgrave Adventures - Sparrek Cloudborn - Proxy n` | derived |
| Activating | 71044 |   | cast 1s | teleport WL14840, teleport WL25404 | `Activating - Mineshaft Elevator Controls - Malgrave Adventure (Entrance/Exit)` | derived |

## Appendix: anchors referenced by the client

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 13667 | (1619.2, -970.3, 4151.0) | 0 | 1 | 1726 | objective 34: 'Gather at Uboshwa' |
| 14230 | (3075.7, -786.4, 2283.9) | 0 | 32 | 1718 | PublicEvent103: 'Granite Lake'; objective 15: 'Gather at Granite Lake'; objective 244: 'Defeat all waves of attacking Blisterbone Dreg' |
| 14231 | (2351.6, -756.7, 2221.9) | 0 | 32 | 1713 | objective 16: 'Gather at Rusty's Scrapyard' |
| 14232 | (1932.4, -787.3, 1928.9) | 0 | 32 | 1712 | objective 17: 'Gather at Brokenhorn Valley'; objective 46: 'Give the controller to $(creature=20700)' |
| 14233 | (915.3, -852.1, 2346.3) | 0 | 32 | 1734 | objective 18: 'Gather at Bonebreaker Village'; objective 39: 'Talk to Caravan Master Braithwait' |
| 14234 | (302.5, -953.6, 3106.9) | 0 | 32 | 1733 | objective 19: 'Gather at Sunstorm Village'; objective 51: 'Return to the Caravan' |
| 14235 | (2795.8, -758.5, 2516.2) | 18 | 32 | 1716 | PublicEvent101: 'Braithwait Ranch'; objective 20: 'Gather at Braithwait Ranch' |
| 14236 | (2242.3, -798.7, 2578.5) | 146 | 32 | 1714 | objective 21: 'Gather at the Sunfeather Nesting Grounds' |
| 14237 | (1644.3, -819.8, 2808.4) | 0 | 8 | 1715 | objective 22: 'Gather at Area 77'; objective 213: 'Return to the Site Manager and report your findings' |
| 14238 | (1464.3, -896.5, 3077.4) | 0 | 32 | 1732 | objective 23: 'Gather at Skywing Outpost'; objective 4472: 'Race the brewing lightning storm' |
| 14242 | (815.3, -947.0, 3732.4) | 0 | 32 | 1730 | PublicEvent79: 'Skywing Village'; objective 174: 'Survive the attacking waves of Skywing Murgh' |
| 14243 | (2468.3, -821.0, 3119.4) | 0 | 32 | 1720 | PublicEvent102: 'Greenleaf Ridge'; objective 25: 'Gather at Greenleaf Ridge'; objective 246: 'Defend the Well until all the water is pumped' |
| 14244 | (2266.8, -866.8, 3734.6) | 0 | 32 | 1723 | objective 26: 'Gather at Winged Fury Crest' |
| 14245 | (1509.7, -924.6, 3357.8) | 179 | 32 | 1729 | objective 27: 'Gather at Rumbling Fields' |
| 14246 | (1446.3, -909.5, 3967.6) | 0 | 32 | 1727 | PublicEvent77: 'Seaview Plateau'; objective 172: 'Defeat the Elemental Horror' |
| 14247 | (1161.8, -971.7, 4122.8) | 0 | 32 | 1728 | PublicEvent40: 'Clunk's Scrap-O-Teria'; objective 29: 'Gather at Clunk's Scrap-O-Teria' |
| 14248 | (2709.2, -846.3, 3318.2) | 0 | 32 | 1721 | objective 30: 'Gather at Nelly's Fill-Em-Up' |
| 14250 | (2689.1, -870.0, 3797.4) | 0 | 32 | 1722 | objective 31: 'Gather at Dusthaven' |
| 14251 | (2336.5, -901.7, 4052.5) | 0 | 32 | 1725 | objective 32: 'Gather at Sandyhive' |
| 14252 | (1932.0, -942.7, 3768.9) | 0 | 32 | 1724 | objective 33: 'Gather at the Blisterbone Staging Grounds' |
| 14253 | (1606.2, -976.9, 4197.7) | 0 | 19 | 1726 | objective 67: 'Save the Lopp village from Blacksun Marauders' |
| 14840 | (2541.1, -741.2, 2157.7) | 159 | 1 | 1713 | Spell71044.effTeleport.db0 |
| 15319 | (922.0, -843.7, 2180.6) | 0 | 1 | 1734 | objective 63: 'Defend Bonebreaker Village'; objective 824: 'Defeat Ob'mar' |
| 15341 | (999.3, -826.3, 2036.6) | -45 | 1 | 1734 | objective 38: 'Talk to Ikmeer, the Bonebreaker Clanlord' |
| 15594 | (2198.6, -867.8, 3747.5) | -84 | 1 | 1723 | objective 959: 'Go through the Teleporter to reach your next destination' |
| 15595 | (1731.5, -789.0, 2520.4) | 0 | 1 | 1711 | PublicEvent45: 'The Flight to Seaview Plateau'; objective 57: 'Gather at the Protostar Ship' |
| 15596 | (3064.9, -866.6, 4017.1) | 0 | 1 | 1711 | PublicEvent46: 'The Flight to Safety'; objective 56: 'Gather at the Abandoned Ship' |
| 15597 | (1553.7, -971.2, 4266.2) | 197 | 1 | 1726 | PublicEvent47: 'The Flight to Safety'; objective 55: 'Gather at the Marauder Ship in Uboshwa' |
| 15733 | (3101.0, -777.9, 2896.3) | 0 | 1 | 1719 | objective 71: 'Talk to $(creature=33173) near the kurg' |
| 15735 | (3096.3, -772.0, 2725.3) | 0 | 1 | 1719 | objective 73: 'Rally the Survivors around the Inn' |
| 15759 | (3045.9, -772.2, 2740.3) | -71 | 1 | 1719 | objective 175: 'Talk to Caravan Master Braithwait in the Town Center' |
| 15846 | (3075.9, -778.0, 2929.9) | 0 | 1 | 1719 | objective 70: 'Talk to $(creature=33173) in Thirsty Creek'; objective 72: 'Listen to $p(creature=33173) story' |
| 24985 | (2686.7, -850.6, 3416.1) | 0 | 69 | 1721 | objective 58: 'Rescue Hostages from Blisterbone Dreg'; objective 982: 'Time until the Dreg execute the hostages' |
| 25125 | (1363.5, -881.3, 3138.3) | 0 | 1 | 1732 | objective 800: 'Defeat the Skywing Stormmother' |
| 25404 | (2773.8, -788.3, 1830.0) | 228 | 1 | 1717 | Spell71044.effTeleport.db0 |
| 26230 | (1814.9, -955.1, 3821.1) | -30 | 1 | 1724 | objective 181: 'Kill the Blisterbone Dreglord' |
| 27359 | (1826.1, -954.0, 3843.0) | 0 | 1 | 1724 | objective 880: 'Call out the Blisterbone Dreglord' |
| 27927 | (1968.9, -799.0, 2322.1) | 0 | 1 | 1711 | Spell27926.effProxy.db0 |
| 27930 | (774.9, -900.3, 2909.3) | 0 | 1 | 1711 | Spell27929.effProxy.db1 |
| 28481 | (2049.6, -925.9, 3646.9) | 0 | 1 | 1724 | objective 997: 'Speak to Caravan Master Braithwait' |
| 42092 | (2827.1, -757.5, 2541.1) | 0 | 1 | 1716 | objective 2262: 'Gather up the Hay that Braithwait salvaged from his ranch'; objective 2263: 'Gather up the Leftover Water not used to fight |
| 46418 | (1381.2, -908.9, 3979.4) | 0 | 1 | 1727 | objective 28: 'Gather atop Seaview Plateau' |
| 48185 | (3016.6, -775.6, 2945.4) | 0 | 8 | 1719 | QuestDirectionEntry3644: '' |
| 49628 | (2725.6, -759.1, 2409.0) | 0 | 75 | 1716 | objective 243: 'Defend Braithwait's roan'; objective 247: 'Use a Fire Extinguisher to douse Burning Hay Bales' |

