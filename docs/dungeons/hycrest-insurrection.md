# The Hycrest Insurrection

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/hycrest-insurrection.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [JH] | https://web.archive.org/web/20251011222445/http://www.jabbithole.com/public-events/the-hycrest-insurrection-419 and the sub-event pages (`intro-418` ... `coup-de-grace-434`) | Objective strings, NPC ranks; matches the client event ids |
| [EL] | https://www.elijaa.org/gaming_subdomain/2014/05/wildstar-hycrect-insurrection-adventure-guide.html | Structure, votes, medals, achievements |
| [GS] | https://web.archive.org/web/20260308110901/https://www.gameskinny.com/tips/wildstar-adventure-guide-hycrest-insurrection-exiles/ | Branch mapping (the author says it may be incomplete) |
| [ML] | https://web.archive.org/web/20260411085314/http://wildstar.mmorpg-life.com/guides/wildstar-hycrest-insurrection-adventure-guide/ | Boss HP and behaviour |

Videos: https://www.youtube.com/watch?v=yzNJAjNUurc,
https://www.youtube.com/watch?v=q_YyyaxJ-Mg, https://www.youtube.com/watch?v=nC3r2kSA67E.

## Overview

**Client identity (derived):**

- World.tbl row 1149: asset `Map\AdventureHycrest`, name "", type 6, flags 20, primeLevelMax 0, veteranTierScalingType 0, rewardRotationContentId 0.
- Chunk bounds [933, 950, 972, 991] (32-unit cells, origin cell 1024), so the playable box is roughly x -2912..-1664, z -2368..-1056 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 166 `.area` files under `Map/AdventureHycrest/`; the ones with real geometry (>20 KB) are: 3837 (101 KB), 3838 (144 KB), 3839 (140 KB), 383a (3530 KB), 383b (2088 KB), 383c (158 KB), 383d (155 KB), 383e (140 KB), 383f (156 KB), 3840 (145 KB), 3841 (146 KB), 3937 (2134 KB), 3938 (3896 KB), 3939 (5726 KB), 393a (13879 KB), 393b (10012 KB), 393c (4784 KB), 393d (3601 KB), 393e (3333 KB), 393f (3101 KB), 3940 (2804 KB), 3941 (3059 KB), 3942 (561 KB), 3a37 (2248 KB), 3a38 (3509 KB), 3a39 (4383 KB), 3a3a (5913 KB), 3a3b (5257 KB), 3a3c (3695 KB), 3a3d (3388 KB), 3a3e (3250 KB), 3a3f (3163 KB), 3a40 (3071 KB), 3a41 (2483 KB), 3a42 (920 KB), 3b37 (3541 KB), 3b38 (3461 KB), 3b39 (3400 KB), 3b3a (3588 KB), 3b3b (4129 KB), 3b3c (4534 KB), 3b3d (3943 KB), 3b3e (3537 KB), 3b3f (3469 KB), 3b40 (3242 KB), 3b41 (2535 KB), 3b42 (943 KB), 3b43 (36 KB), 3c37 (3223 KB), 3c38 (3447 KB), 3c39 (3396 KB), 3c3a (3890 KB), 3c3b (4953 KB), 3c3c (3599 KB), 3c3d (4876 KB), 3c3e (3512 KB), 3c3f (3601 KB), 3c40 (3419 KB), 3c41 (2438 KB), 3c42 (547 KB), 3d37 (2943 KB), 3d38 (3362 KB), 3d39 (4643 KB), 3d3a (3807 KB), 3d3b (4058 KB), 3d3c (4058 KB), 3d3d (4063 KB), 3d3e (4549 KB), 3d3f (3803 KB), 3d40 (3160 KB), 3d41 (2785 KB), 3d42 (388 KB), 3e37 (2917 KB), 3e38 (3917 KB), 3e39 (5885 KB), 3e3a (4529 KB), 3e3b (3716 KB), 3e3c (4173 KB), 3e3d (3466 KB), 3e3e (3966 KB), 3e3f (3604 KB), 3e40 (2987 KB), 3e41 (3032 KB), 3e42 (38 KB), 3f37 (2414 KB), 3f38 (3434 KB), 3f39 (4981 KB), 3f3a (4174 KB), 3f3b (5260 KB), 3f3c (5058 KB), 3f3d (3723 KB), 3f3e (3532 KB), 3f3f (3213 KB), 3f40 (2972 KB), 3f41 (3106 KB), 4037 (2547 KB), 4038 (3474 KB), 4039 (4316 KB), 403a (5668 KB), 403b (5268 KB), 403c (5389 KB), 403d (9405 KB), 403e (10665 KB), 403f (7187 KB), 4040 (2297 KB), 4041 (2322 KB), 4042 (33 KB), 4137 (2638 KB), 4138 (3563 KB), 4139 (3969 KB), 413a (3544 KB), 413b (3443 KB), 413c (6943 KB), 413d (5594 KB), 413e (8457 KB), 413f (6195 KB), 4140 (1998 KB), 4141 (1998 KB), 4237 (2042 KB), 4238 (3293 KB), 4239 (3517 KB), 423a (4386 KB), 423b (7040 KB), 423c (6319 KB), 423d (7259 KB), 423e (3351 KB), 423f (3239 KB), 4240 (2184 KB), 4241 (1881 KB), 4337 (2682 KB), 4338 (3650 KB), 4339 (5502 KB), 433a (10479 KB), 433b (3828 KB), 433c (3177 KB), 433d (3334 KB), 433e (2641 KB), 433f (2342 KB), 4340 (2049 KB), 4341 (1670 KB), 4437 (183 KB), 4438 (343 KB), 4439 (6342 KB), 443a (6566 KB), 443b (563 KB), 443c (678 KB), 443d (521 KB), 443e (477 KB), 443f (353 KB), 4440 (232 KB), 4441 (43 KB), 4539 (595 KB), 453a (1107 KB), 0706 (64 KB), 0707 (513 KB), 0708 (153 KB), 0806 (38 KB), 0807 (307 KB), 0808 (70 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 36 "Auroria"; 38 "Hycrest" (parent 1228); 72 "Cubig Farms" (parent 732); 384 "Greenfield" (parent 1260); 855 "Grimsworth Downs" (parent 1260); 1233 "Bingberry Orchard" (parent 1260); 1277 "Greenfield Estate" (parent 1260); 1278 "Highfeather Ranch" (parent 1260); 1281 "Grovewood Infirmary" (parent 1260); 1289 "Hycrest City Hall" (parent 38); 1291 "Hycrest Barracks" (parent 38); 1292 "Hycrest Church" (parent 38); 1326 "Cubig Pens" (parent 72); 1374 "Protostar Deep Storage" (parent 72); 1796 "Hycrest City Hall Basement" (parent 1533); 3000 "Ayita's Tavern" (parent 2592); 4140 "Hycrest City" (parent 2592); 4141 "Detention Center" (parent 2592); 4142 "Miller's Hill" (parent 2592); 4143 "Northern Orchards" (parent 2592); 4144 "Spinner's Grotto" (parent 2592); 4145 "Sinnatus Farmstead" (parent 2592); 4146 "Southern Orchards" (parent 2592); 4148 "Sunripe Fields" (parent 2592); 4149 "Abandoned Orchards" (parent 2592); 4150 "Checkpoint Gamma" (parent 2592); 4151 "Aurorian Fields" (parent 2592); 4153 "Arcwulff Farmhouse" (parent 2592).
- MatchingGameMap 57: "The Hycrest Insurrection", game type 48 "Adventures - 15+" (team 5, level 15-50), recommended item level 15, achievement category 94, prerequisite 19.

- **Exile only**; Dominion players get Riot in the Void at the same level (reference,
  [EL]; MatchingGameMap 57 description "Exile Only", derived). No veteran mode
  (reference, Reddit r/WildStar FAQ via search snippet,
  https://axebps-redlib.hf.space/r/WildStar/wiki/faq; derived: no Veteran queue).
  MatchingGameMap 57 needs prerequisite 19 (derived), the level-15 Sim Core quest
  (reference, [EL]).
- Entrance: Sim Core creature 53117 "Simulation Entrance" (InstancePortal 96) at
  (4397.6, -952.1, -2127.2) in world 51 (derived: NF world DB capture,
  `nf-worlddb/repo/Alizar/Galeras.sql` line 33290).
- The adventure map reuses Auroria's Hycrest area (derived: zones 36 Auroria, 38
  Hycrest and the farm subzones; world 1149 "AdventureHycrest").
- Start: the abandoned barn, the Exile safehouse, WL13091 (-2526.8, -925.8,
  -1190.9) (derived: objectives 189, 2171, 1956). PublicEventVote 54 "Bypass
  Intro" (derived) is not tied to an event in the tables; that it belongs to
  Hycrest (the next id after the Hycrest votes) is a guess.
- Creatures are level 15; veteran tier 3 does not exist here (derived).

## Layout and progression

Main event 419 "The Hycrest Insurrection" (type 8 AdventureHycrest), objective
1708 "Lead the Hycrest Rebels to victory"; the stages are sub-events of type 11
with parent 419 (derived). Five stages; the group votes on stages 1, 2 and 4,
and stages 3 and 5 follow automatically (reference, [EL]).

**Votes (derived, PublicEventVote; 45 s each):**

| Vote | Options |
|---|---|
| 45 | The Farmer's Daughter (E420) / The Science of Revenge (E421) / Leveling the Field (E422) |
| 46 | The Great Escape (E423) / The Keymaster (E424) / Jailbreak (E425) |
| 47 | Clearance (E429) / Raid Warning (E430) / The Underground (E431) |
| 48 | Clearance / Raid Warning |
| 49 | The Underground / Raid Warning |
| 54 | Bypass Intro: Skip Ahead / Stay Put |

**Branches (reference, [GS]; the event ids are derived):**

- Stage 3 is decided by votes 1 and 2: **The Thresher Initiative** (E427) after
  Science of Revenge -> Keymaster or Farmer's Daughter -> Jailbreak, which offers
  all three stage-4 options (vote 47); **Breach of Protocol** (E426) after
  Farmer's Daughter -> Keymaster, offering Clearance or Raid Warning (vote 48);
  **Midnight Counterstrike** (E428) after Science of Revenge -> Jailbreak, offering
  The Underground or Raid Warning (vote 49). Other combinations are not documented
  (open question).
- Stage 4 decides the finale: Raid Warning -> **Priority Target** (E433, final boss
  Arsenax Severus, easiest); The Underground -> **Coup de Grace** (E434, Major
  Rhadman then Lieutenant Feraakh); Clearance -> **All Aboard** (E432,
  Suppressionbot Mk. II, hardest).
- **Regroup** (E445) moves the group to the next stage's rally point: the
  abandoned barn (WL24803), Bell Farmhouse (WL24806), Sinnatus's Barn (WL24808),
  Arcwulff Farm (WL24811) (derived).

Stage details (objectives derived; behaviour reference [JH], [ML]):

- **Jailbreak**: free farmers from the Detention Center (WL13108), get them past
  the guards (3 Detention Center Control Panels 48141), destroy the Chua War Blimp by
  rocketing up to it (17991/18214) and overload its 4 stabilizers within 11 s
  (objective 1758, failMs 11000, derived; "rapid key-tapping", [ML]).
- **Priority Target**: disable 3 security systems, gather outside the church
  (WL45894), confront and assassinate Arsenax Severus (WL45046).
- **Coup de Grace**: escort Lysion to the Warblimp controls (WL38945), protect him
  while 3 control panels (48597) are used, incite the citizens, kill Major
  Rhadman in the town square (WL38946), find and kill Lieutenant Feraakh (WL39437).
- **All Aboard**: as soon as Ayita has spoken the train drives down the road to the
  checkpoint (WL13143) and arrives after 180 s. On its lead car (17741) kill the six
  guards (four Suppression Specialists on the rear deck, two Snipers on the roof), take
  the shields of the cabin down with the Force Field Lever (50775) and plant the
  explosives in the PEC Drive System (17939) before it arrives (objective 190). It blows
  up, a dome closes, and three waves follow; the third is Suppressionbot Mk. II, under
  the Battlecruiser's orbital strikes
  ([video](https://www.youtube.com/watch?v=B48tvnxukb0&t=535s), reference).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 117 "Evade Pursuit" (type 0, zone 36):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 267 | ParticipantsInTriggerVolume | 0 | TG2728: 25075, 33083, 33082, 35626, 61557, 61558, 61510 |  | 0 | main | (Optional) Hide from the Dominion: (Optional) Hide in barns, grain silos, and farmhouses to evade the Dominion |

Public event 418 "Intro" (type 11, zone 36):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 189 | ParticipantsInTriggerVolume | 0 | TG1994 | WL13091 (-2526.8, -925.8, -1190.9) | 0 | main | Meet with $(creature=17778): Meet with $(creature=17778), the Exiles' agent in Auroria |
| 2113 | TalkTo | 1 | TG7183 |  | 0 | main | Report to $(creature=18365): Report to $(creature=18365) aboard the drop ship |
| 2155 | TimedWin | 1 | TG7183 |  | 0 | main, 20s limit | Listen to $p(creature=18365) briefing: Listen to $p(creature=18365) briefing aboard the drop ship |

Public event 419 "The Hycrest Insurrection" (type 8, zone 36):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1708 | Script | 1 | TG1994 |  | 0 | main | Lead the Hycrest Rebels to victory |
| 5183 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the adventure: Guide the rookie through the adventure for extra rewards! |
| 5237 | Script | 1 |  |  | 0 | main |  |
| 5238 | Script | 1 |  |  | 0 | main |  |
| 5239 | Script | 1 |  |  | 0 | main |  |

Public event 420 "The Farmer's Daughter" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 201 | TalkTo | 2 | TG6973 |  | 0 | main | Rescue $(creature=17772) and $(creature=49490): Rescue Farmer $p(creature=17773) daughter $(creature=17772) and his milk maid $(creature=49490) from the Dominion |
| 1731 | TalkTo | 1 | TG6711 |  | 0 | main | Talk to $(creature=17773): Speak with Farmer $(creature=17773) near the fields |

Public event 421 "The Science of Revenge" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 202 | KillEventObjectiveUnit | 3 | TG6715 |  | 0 | main | Kill Dominion Scientists: Kill $p(creature=23503) assistants until one of them gives him up |
| 1947 | Exterminate | 0 | TG6715 | WL40368 (-2380.9, -923.8, -1465.5) r12 | 0 | main | Kill $(creature=23503): Kill $(creature=23503) near Sinnatus's Barn |

Public event 422 "Leveling the Field" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 191 | Script | 1 | TG1994 |  | 0 | main | Steal Shield Parts: Relieve the Dominion of their shield components throughout the fields |
| 1732 | Script | 10 | TG1994 |  | 0 | main | Return Shield Pieces to Lysion's men: Return Shield Pieces to Lysion's men in the nearby granaries |

Public event 423 "The Great Escape" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 203 | Script | 3 | TG1994 |  | 0 | main | Help Families escape: Help Farmers and their Families escape |
| 2171 | ParticipantsInTriggerVolume | 0 | TG1994 | WL13091 (-2526.8, -925.8, -1190.9) | 0 | main | Return to the Barn |

Public event 424 "The Keymaster" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 209 | ActivateTargetGroup | 1 | TG6731 | WL13106 (-2400.7, -868.0, -1991.0) r12 | 0 | main | Steal Dominion encryption codes: Steal Dominion encryption codes from Hycrest City |
| 1971 | ParticipantsInTriggerVolume | 0 | TG5725: 41703, 41705, 41708, 41709, 41735, 41736, 41717, 41720 ... | WL24804 (-2478.9, -877.8, -1976.3) | 0 | main | Hide out in Ayita's Tavern: Hide out in Ayita's Tavern in Hycrest |

Public event 425 "Jailbreak" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 208 | ActivateTargetGroup | 1 | TG6733 | WL13108 (-2671.0, -880.8, -1769.2) | 0 | main | Free imprisoned farmers: Free imprisoned farmers from the Detention Center |
| 1736 | Script | 3 | TG6733: 48141 | WL49629 (-2645.8, -881.0, -1766.2) r50 | 0 | main | Get the Farmers past the guards |
| 1737 | KillTargetGroup | 1 | TG6753: 18214, 17991 | WL49634 (-2639.1, -852.3, -1744.3) r20 | 0 | main | Destroy the Chua War Blimp: Destroy the Chua War Blimp by rocketing up to it |
| 1758 | ActivateTargetGroup | 4 | TG6752 | WL49634 (-2639.1, -852.3, -1744.3) r20 | 0 | main, 11s limit | Overload the blimp's $m(creature=18235): Overload the Chua Warblimp's $m(creature=18235) |
| 2170 | ParticipantsInTriggerVolume | 0 | TG5724: 41717, 41720, 41721 | WL40632 (-2506.7, -918.3, -1683.5) | 0 | main | Hide in the nearby Farmhouse: Hide in the nearby Farmhouse outside the city |

Public event 426 "Breach of Protocol" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 207 | TalkTo | 1 | TG8522 | WL13109 (-2399.3, -904.3, -1779.6) | 0 | main | Meet with $(creature=48032): Meet with $(creature=48032) outside the city |
| 1767 | Exterminate | 0 | TG2002 | WL13109 (-2399.3, -904.3, -1779.6) | 0 | main | Survive the Ambush |

Public event 427 "The Thresher Initiative" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 563 | Exterminate | 0 | TG3020 |  | 0 | main | Kill the Perpetrators: Kill the Perpetrators responsible for the slaughter in the basement |
| 1771 | ActivateTargetGroup | 2 | TG6953 |  | 0 | main | Investigate Disappearances: Investigate the farmers' disappearances near Hycrest City |
| 1962 | ParticipantsInTriggerVolume | 0 | TG6484: 38204, 38206, 38210, 38374, 38375, 47141, 47143, 47144 ... |  | 0 | main | Go into the Basement: Go into the Basement using the $(creature=48383) |
| 2173 | ActivateTargetGroup | 1 | TG6781 | WL38797 (-2482.4, -927.1, -1800.0) r4 | 0 | main | Investigate the $(creature=48399): Investigate the $(creature=48399) in the basement |

Public event 428 "Midnight Counterstrike" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 192 | ParticipantsInTriggerVolume | 0 | TG2035: 20047 | WL13186 (-2388.9, -926.3, -1517.5) | 0 | main | Get to Sinnatus's barn: Get to Sinnatus's barn in the fields |
| 193 | Script | 1 | TG1994 |  | 0 | main | Take out the Warblimps: Take out the $m(creature=17991) flying overhead |
| 1946 | ActivateTargetGroup | 5 | TG6921 |  | 0 | main | Gather scattered Weapon Parts: Gather scattered Weapon Parts in the fields near the barn |
| 1950 | ActivateTargetGroup | 1 | TG7290 | WL40202 (-2495.8, -929.1, -1258.4) | 0 | main | Give $(creature=21647) the ammo: Give $(creature=21647) the ammo you've collected |
| 1956 | ParticipantsInTriggerVolume | 0 | TG1994 | WL13091 (-2526.8, -925.8, -1190.9) | 0 | main | Return to the Exile safehouse: Return to the Exile safehouse as fast as you can. And don't look back! |

Public event 429 "Clearance" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 541 | Script | 1 | TG1994 | WL24880 (-2368.0, -923.7, -1292.3) r31 | 0 | main | Hack the $m(creature=48438): Hack the $m(creature=48438) near the checkpoint |
| 1923 | Exterminate | 0 | TG1994 | WL39184 (-2333.4, -923.8, -1222.3) r18 | 0 | main | Scan $m(creature=48434): Scan $m(creature=48434) to approve them for travel beyond Hycrest's walls |
| 2167 | ParticipantsInTriggerVolume | 0 | TG5722: 41594, 41588, 41593 | WL39450 (-2261.7, -924.8, -1330.2) | 0 | main | Meet with $(creature=48032): Meet with $(creature=48032) in the nearby farmhouse |

Public event 430 "Raid Warning" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 205 | TimedWin | 0 | TG6814 | WL38898 (-2526.4, -925.8, -1194.5) r4 | 0 | main, 18s limit | Wait for $(creature=17778) to inspect the $(creature=48534): Wait for $(creature=17778) to inspect the $(creature=48534) acquired by Thrumfort's team |
| 1814 | ActivateTargetGroup | 0 | TG7312 | WL13130 (-2268.9, -925.7, -1379.0) r4 | 0 | main | Disarm the $(creature=50448) at the Sunripe Fields Farmhouse: Disarm the tracking device embedded in the $(creature=50448) at the Sunripe Fields Farmhouse |
| 1815 | ActivateTargetGroup | 0 | TG7313 | WL13111 (-2479.3, -925.3, -1437.9) r4 | 0 | main | Disarm the $(creature=50449) at the Sunripe Fields Silo: Disarm the tracking device embedded in the $(creature=50449) at the Sunripe Fields Silo |
| 1816 | ActivateTargetGroup | 0 | TG7314 | WL38895 (-2289.9, -922.2, -1266.4) r4 | 0 | main | Disarm the $(creature=50450) at the Silo near Checkpoint Gamma: Disarm the tracking device embedded in the $(creature=50450) at the Silo near Checkpoint Gamma |
| 2148 | TimedWin | 0 | TG6814 | WL38898 (-2526.4, -925.8, -1194.5) r4 | 0 | main, 18s limit | Wait for $(creature=17778) to inspect the $(creature=48534): Wait for $(creature=17778) to inspect the $(creature=48534) acquired by Thrumfort's team |
| 2149 | TimedWin | 0 | TG6814 | WL38898 (-2526.4, -925.8, -1194.5) r4 | 0 | main, 18s limit | Wait for $(creature=17778) to inspect the $(creature=48534): Wait for $(creature=17778) to inspect the $(creature=48534) acquired by Thrumfort's team |
| 2150 | TimedWin | 0 | TG6814 | WL38898 (-2526.4, -925.8, -1194.5) r4 | 0 | main, 18s limit | Wait for $(creature=17778) to inspect the $(creature=48534): Wait for $(creature=17778) to inspect the $(creature=48534) acquired by Thrumfort's team |
| 2161 | Exterminate | 0 | TG1994 | WL40215 (-2279.2, -926.0, -1360.2) r8 | 0 | main | Eliminate Dominion attackers: Eliminate Dominion attackers at the Sunripe Fields Farmhouse |
| 2162 | Exterminate | 0 | TG1994 | WL40216 (-2503.2, -929.0, -1427.4) r8 | 0 | main | Eliminate Dominion attackers: Eliminate Dominion attackers at the Sunripe Fields Silo |
| 2163 | Exterminate | 0 | TG1994 | WL40217 (-2298.3, -926.1, -1284.8) r8 | 0 | main | Eliminate Dominion attackers: Eliminate Dominion attackers at the silo near Checkpoint Gamma |
| 2169 | ParticipantsInTriggerVolume | 0 | TG5724: 41717, 41720, 41721 | WL39000 (-2504.5, -918.5, -1682.1) | 0 | main | Report to $(creature=17778): Report to $(creature=17778) at the Arcwulff Farmhouse |

Public event 431 "The Underground" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 204 | ActivateTargetGroup | 1 | TG6799 | WL38816 (-2374.0, -930.1, -1543.0) | 0 | main | Recover the $(creature=48457): Recover the $(creature=48457) from the tunnels beneath the rubble of Sinnatus's Barn |
| 1960 | Exterminate | 0 | TG6799 |  | 0 | main | Protect the Datadisk: Protect the Datadisk from ICI Agents |
| 2168 | ParticipantsInTriggerVolume | 0 | TG5724: 41717, 41720, 41721 | WL39000 (-2504.5, -918.5, -1682.1) | 0 | main | Meet with $(creature=17777): Meet with $(creature=17777) at the farmhouse near Hycrest |

Public event 432 "All Aboard" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 190 | ActivateTargetGroup | 1 | TG6862 |  | 0 | main, 180s limit | Plant Explosives inside the Transport: Plant Explosives inside the lead Transport Car |
| 1868 | Script | 3 | TG6862: 17939 |  | 0 | main | Defeat waves of Dominion troops |
| 1887 | TimedWin | 1 | TG6862 | WL13143 (-2315.4, -926.0, -1452.9) | 0 | main, 180s limit | Wait for $(creature=48032) to spring the trap: Wait for $(creature=48032) to spring the trap at the checkpoint |
| 1975 | TalkTo | 0 | TG6996 | WL39450 (-2261.7, -924.8, -1330.2) | 0 | main | Meet $(creature=48032): Meet $(creature=48032) in the safe house |
| 1976 | ParticipantsInTriggerVolume | 0 | TG6510: 25992 | WL13142 (-2320.2, -924.0, -1436.0) | 0 | main | Get to the Farmers |
| 2165 | Script | 1 | TG6862: 17939 |  | 0 | main |  |
| 2301 | Exterminate | 0 | TG6862 |  | 0 | main | Kill the guards: Kill the guards protecting the transport |

Public event 433 "Priority Target" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 195 | TalkTo | 1 | TG7505 | WL45046 (-2273.3, -868.4, -1867.4) | 0 | main | Confront Arsenax Severus: Confront Arsenax Severus inside the Hycrest Church |
| 196 | Exterminate | 0 | TG2524 | WL45046 (-2273.3, -868.4, -1867.4) | 0 | main | Assassinate $(creature=17928) in the church: Assassinate $(creature=17928) in the Church |
| 780 | ParticipantsInTriggerVolume | 0 | TG2524 | WL45894 (-2270.6, -870.8, -1936.2) r10 | 0 | main | Get to the Rally Point: Gather outside the church in Hycrest |
| 1969 | ActivateTargetGroup | 3 | TG6968 |  | 0 | main | Disable Security Systems: Disable Security Systems around Hycrest |
| 2177 | TimedWin | 1 | TG7505 | WL45046 (-2273.3, -868.4, -1867.4) | 0 | main, 21s limit | Listen to Arsenax Severus |

Public event 434 "Coup de Grace" (type 11, zone 36, parent event 419):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1823 | ActivateTargetGroup | 1 | TG6821 | WL38945 (-2599.9, -879.6, -1783.6) | 0 | main | Help $(creature=21647) hack the Warblimp controls: Help $(creature=21647) hack the Warblimp controls near the Detention Center |
| 1824 | Script | 3 | TG6821: 48597 | WL38945 (-2599.9, -879.6, -1783.6) | 0 | main | Protect $(creature=21647): Protect $(creature=21647) while he disables the Chua Warblimps |
| 1826 | KillTargetGroup | 1 | TG6824: 48613 | WL38946 (-2483.6, -879.0, -1838.1) | 0 | main | Incite the Citizens to rebel: Incite the Farmers and other Citizens to rebel against their oppressors |
| 1827 | Exterminate | 0 | TG6824 | WL38946 (-2483.6, -879.0, -1838.1) | 0 | main | Kill $(creature=48613): Kill $(creature=48613) in the Town Square |
| 1828 | ParticipantsInTriggerVolume | 1 | TG5743 | WL38947 (-2383.4, -874.5, -1921.7) | 0 | main | Find $(creature=17928): Find $(creature=17928) in Hycrest |
| 1829 | KillTargetGroup | 1 | TG6825: 48617 | WL39437 (-2320.1, -869.8, -1950.5) | 0 | main | Kill $(creature=48617) |
| 1841 | TalkTo | 1 | TG6836 | WL39000 (-2504.5, -918.5, -1682.1) | 0 | main | Escort $(creature=17777) to the Warblimp controls: Escort $(creature=17777) to the Warblimp controls in Hycrest |

Public event 445 "Regroup" (type 11, zone 36):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1772 | ParticipantsInTriggerVolume | 0 | TG2138: 17429, 17427, 17432 | WL24803 (-2526.8, -925.5, -1193.9) | 0 | main | Regroup at the Abandoned Barn |
| 1773 | ParticipantsInTriggerVolume | 0 | TG5725: 41703, 41705, 41708, 41709, 41735, 41736, 41717, 41720 ... | WL24804 (-2478.9, -877.8, -1976.3) | 0 | main | Regroup at Ayita's Tavern |
| 1774 | ParticipantsInTriggerVolume | 0 | TG5722: 41594, 41588, 41593 | WL24806 (-2263.5, -924.8, -1332.5) | 0 | main | Regroup at the Bell Farmhouse |
| 1775 | ParticipantsInTriggerVolume | 0 | TG2035: 20047 | WL24808 (-2384.5, -926.2, -1526.1) | 0 | main | Regroup at Sinnatus's Barn |
| 1776 | ParticipantsInTriggerVolume | 0 | TG5724: 41717, 41720, 41721 | WL24811 (-2506.8, -918.5, -1683.2) | 0 | main | Regroup at Arcwulff Farm |

## Encounters

| Boss | Creature2 (derived) | Notes |
|---|---|---|
| Arsenax Severus | 17928 (end boss), 48373 (Breach of Protocol ambush) | Prime, 58,900 HP; Slash, Onslaught, Slice (reference https://web.archive.org/web/20170902050855/https://www.jabbithole.com/npcs/arsenax-severus-33); ambusher adds, dispel his buffs (reference, [ML]); client spells "The Severus Special" and "Severus Mine Explosion" (derived) |
| Major Rhadman | 48613 | Prime, 108,900 HP; Shot, Precision Blast, Wild Barrage, Blast (reference https://web.archive.org/web/20170901225941/https://www.jabbithole.com/npcs/major-rhadman-33); fast, moves among players; incited citizens fight him (reference, [ML]) |
| Lieutenant Feraakh | 48617 | Superior, 61,020 HP; Dice, Slicing Arcs, Wallop, Slice, Feet of Fury, Slashing Strikes (reference https://web.archive.org/web/20160709073449/http://www.jabbithole.com/npcs/lieutenant-feraakh-33); a blinding AoE (reference, [ML]) |
| Suppressionbot Mk. II | 50758 | 64k HP after 3 waves of 7k Guardbots; telegraphs all over (reference, [ML], [GS]) |
| "Twitchy" Groo | 23503 | Superior, 60,383 HP; Mortar Barrage, Plasma Shot, Shell Storm, Electric Flechettes, Longshot (reference https://web.archive.org/web/20170901194626/http://www.jabbithole.com/npcs/twitchy-groo-33) |
| Field Intelligence Agent | (Keymaster wave leader) | Superior, 28,076 HP (reference https://web.archive.org/web/20170902052430/https://jabbithole.com/npcs/field-intelligence-agent-33) |

No interrupt-armor values were found. Most of these bosses have no tagged spells
in the client (their kits are generic NPC spells), so the derived table is short.

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| The Severus Special | 26839 |   | cast 1.5s | summon c17964 | `The Severus Special - Arsenax - Hycrest Adventure` | derived |
| Severus Mine Explosion | 26842 | TD1713 (circle r4) | cast 2.5s, chan 5s | dmg phys 0.34, Knockdown 2.5s, despawn | `Severus Mine Explosion - Arsenax - Hycrest Adventure [O]` | derived |
| Severus Special | 65789 |   | cast 1.5s | summon c17964 | `The Severus Special (at) - Arsenax - Hycrest Adventure` | derived |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Anti-Personnel Blast | 27539 | TD5887+2 (circle r3 x2; circle r4) | cast 0.75s, chan 3s, cd 4s | dmg phys 0.75, npc delay 3000ms | `Anti-Personnel Blast - T5 Mercy - Hycrest Adventure [M]` | derived |
| Suppressing Flames | 32258 | TD2454 (cone 10l 45deg) | chan 3s | dmg magic 1, npc delay 750ms, MoveSpeed=0.5, prop130=2 | `Suppressing Flames - T5 Mercy - Hycrest Adventure - PE432 Merciful 5 [W]` | derived |
| Interrupt Suppression Flames | 50112 |   |  |  | `Interrupt Suppression Flames - T5 Mercy - Hycrest Adventure` | derived |
| Punch | 50115 | TD2310 (cone 6l 45deg) |  | dmg phys 0.75 | `Punch - T5 Mercy - Hycrest Adventure [AA]` | derived |
| Punch | 50116 | TD2310 (cone 6l 45deg) |  | dmg phys 0.75 | `Punch - T5 Mercy - Hycrest Adventure [AA]` | derived |
| Drop-Off | 50198 | TD5901 (circle r15) | cast 2.3s | dmg phys 2, forced move | `Drop-Off - T5 Mercy - Hycrest Adventure [O]` | derived |
| Pulling Lever | 58497 |   |  | ->s58498 | `Pulling Lever (Base) - T5 Mercy - Hycrest Adventure - PE432 Merciful 5` | derived |
| Pulling Lever | 58498 |   |  |  | `Pulling Lever (CSI) - T5 Mercy - Hycrest Adventure - PE432 Merciful 5` | derived |
| Pulling Lever | 58499 |   |  |  | `Pulling Lever (Lockout) - T5 Mercy - Hycrest Adventure - PE432 Merciful 5` | derived |
| Drop-Off | 58826 | TD8818 (circle r15) | cast 1.15s | dmg phys 0, forced move, despawn | `Drop-Off - T5 Mercy - Hycrest Adventure - PE432 [O]` | derived |

**Implementation (F3, guess).** A map script for world 1149 starts PublicEvent
418 (intro) then 419; a vote handler (NF has `OnVoteFinished(voteId, winner)`)
starts the chosen sub-event; a branch table maps (vote 45, vote 46) to the stage-3
event and stage-4 event to the finale.

## Trash

The adventure reuses open-world creature families (derived: the target groups
point at Mudwalker Pell, Veritas, Augmented and Hillscourge creatures from other
zones, and Dominion troops tagged "Hycrest Adventure"). Placement follows the
sub-event anchors (JSON spawns are only the objective targets).

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 17928 | Arsenax Severus | `Arsenax Severus - Hycrest Adventure - End Boss` | 15 | Group Prime | 21 (Tank) | 219 |
| 48373 | Arsenax Severus | `Arsenax Severus - T3 Ambush - Hycrest Adventure` | 15 | Group Prime | 21 (Tank) | 1452 |
| 48613 | Major Rhadman | `Major Rhadman - T5 Riot - Hycrest Adventure` | 15 | Group Prime | 13 (RangedDPS) | 1452 |
| 49285 | Anti-Air Turret | `Anti-Air Turret - T3 Escape - Hycrest Adventure` | 15 | Group Prime | 30 (Guard) | 219 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 18445 | Field Intelligence Agent | `Field Intelligence Agent - PE424 Tactical 2 - HycrestAdv` | 15 | Group Superior | 21 (Tank) | 1452 |
| 23503 | "Twitchy" Groo | `"Twitchy" Groo - PE421 Tactical 1 - HycrestAdv` | 15 | Group Superior | 13 (RangedDPS) | 1452 |
| 48617 | Lieutenant Feraakh | `Lieutenant Feraakh - T5 Riot - Hycrest Adventure` | 15 | Group Superior | 11 (MeleeDPS) | 1452 |
| 48778 | Twilo Pim | `Twilo Pim - Hycrest Adventure` | 15 | Group Superior | 13 (RangedDPS) | 1452 |
| 50758 | Suppressionbot Mk. II | `Suppression Bot Mk.II - T5 Mercy - Hycrest Adventure - PE432 Merciful 5` | 15 | Group Superior | 21 (Tank) | 1452 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 17742 | Suppression Specialist | `Suppression Specialist - Hycrest Adventure` | 15 | Group Minion | 14 (RangedDPS) | 1452 |
| 17745 | Shatterforce Trooper | `Shatterforce Trooper - Hycrest Adventure - Hide in Crowds` | 15 | Group Challenger | 21 (Tank) | 759 |
| 17763 | Automated Machine Gun | `Hycrest Adventure - Spotlight Target - Automated Machine Gun` | 15 | Group Grunt | 20 (Tank) | 219 |
| 17804 | Dominion Commando | `Dominion Commando - Hycrest Adventure - Hide in Crowds` | 15 | Group Grunt | 14 (RangedDPS) | 759 |
| 17822 | Dominion Officer | `Dominion Officer - Hycrest Adventure - Cluster Creature` | 15 | Group Challenger | 13 (RangedDPS) | 1452 |
| 17823 | Dominion Recon Specialist | `Dominion Recon Specialist - HycrestAdv - Solo Ranged Engineer` | 15 | Group Challenger | 13 (RangedDPS) | 1452 |
| 17824 | Dominion Scientist | `Dominion Scientist - Hycrest Adventure - Solo` | 15 | Group Challenger | 13 (RangedDPS) | 1452 |
| 17856 | Dominion Scout | `Dominion Scout - Hycrest Adventure- Solo` | 15 | Group Challenger | 13 (RangedDPS) | 1452 |
| 17857 | Dominion Soldier | `Dominion Soldier - Hycrest Adventure - Grouped` | 15 | Group Minion | 13 (RangedDPS) | 1452 |
| 17858 | Dominion Shocktrooper | `Dominion Shocktroop - Hycrest Adventure - Grouped` | 15 | Group Minion | 11 (MeleeDPS) | 1452 |
| 17859 | Dominion Techsmith | `Dominion Techsmith - Hycrest Adventure - Grouped` | 15 | Group Grunt | 21 (Tank) | 1452 |
| 17929 | Hycrest Watchman | `Hycrest Elite Guard - Hycrest Adventure - Hide in Crowds` | 15 | Group Grunt | 13 (RangedDPS) | 759 |
| 17932 | Shatterforce Vanguard | `Shatterforce Vanguard - Hycrest Adventure - Hide in Crowds - T5 Tactical - PE433 Tactical ` | 15 | Group Grunt | 13 (RangedDPS) | 1452 |
| 17949 | Dominion Engineering Officer | `Dominion Engineering Officer - Hycrest Adventure - T5 Militant` | 15 | Group Grunt | 14 (RangedDPS) | 1452 |
| 17954 | Dominion Ambusher | `Dominion Ambusher - T3 Ambush - Hycrest Adventure` | 15 | Group Minion | 14 (RangedDPS) | 1452 |
| 17960 | [DELETE] Dominion Engineering Officer | `Dominion Engineering Officer 01 - Hycrest Adventure - Grouped` | 10-15 | Group Minion | 14 (RangedDPS) | 170 |
| 17961 | [DELETE] Dominion Engineering Officer | `Dominion Engineering Officer 02 - Hycrest Adventure - Grouped` | 10-15 | Group Minion | 14 (RangedDPS) | 170 |
| 18211 | Shatterforce Suppressionbot | `Shatterforce Supression Bot - Hycrest Adventure` | 15 | Group Challenger | 21 (Tank) | 1452 |
| 18355 | Dominion Pursuit Drone | `Dominion Drone - Hycrest Adventure` | 15 | Group Minion | 13 (RangedDPS) | 1452 |
| 18465 | Shatterforce Enforcer | `Hycrest Elite Guard - Hycrest Adventure - Hide in Crowds` | 15 | Group Minion | 21 (Tank) | 767 |
| 18509 | Shatterforce Responsebot | `Shatterforce Response Bot - Hycrest Adventure - PE420` | 15 | Group Challenger | 21 (Tank) | 1452 |
| 18516 | Dominion Tracker | `Dominion Soldier - Hycrest Adventure - Grouped` | 15 | Group Grunt | 13 (RangedDPS) | 1452 |
| 18517 | Dominion Tracking Lizard | `Dominion Tracking Lizard - HycrestAdventure` | 15 | Group Minion | 10 (MeleeDPS) | 1452 |
| 18526 | Dominion Pursuit Drone | `Dominion Pursuit Drone - Hycrest Adventure` | 15 | Group Minion | 1 (Bruiser) | 1452 |
| 19110 | Dominion Tank Gun | `Dominion Tank Gun - T5 Mercy - Hycrest Adventure` | 15 | Group Grunt | 14 (RangedDPS) | 1452 |
| 19115 | Intelligence Recovery Agent | `Intelligence Recovery Agent (Wave 1) - PE424 Tactical 2 - HycrestAdv` | 15 | Group Grunt | 13 (RangedDPS) | 1452 |
| 19130 | Intelligence Recovery Agent | `Intelligence Recovery Agent (Wave 1 Leader) - PE424 Tactical 2 - HycrestAdv` | 15 | Group Grunt | 21 (Tank) | 1452 |
| 26360 | Suppression Sniper | `Suppression Sniper - Hycrest Adventure - On Tank` | 15 | Group Grunt | 14 (RangedDPS) | 1452 |
| 26425 | Undergrove Spider Queen | `Undergrove Spider Queen - Hycrest Adventure -Spider Boss` | 15 | Group Grunt | 20 (Tank) | 537 |
| 26440 | Undergrove Egg Tender | `Undergrove Egg Tender - Hycrest Adventure - Spider Patrols` | 15 | Group Minion | 10 (MeleeDPS) | 537 |
| 26853 | Dominion Gatekeeper | `Dominion Gatekeeper - Hycrest Adventure - Sid Mission 1` | 15 | Group Grunt | 21 (Tank) | 1236 |
| 27148 | ICI Assassin | `ICI Assassin - T3 Investigation - Hycrest Adventure - PE427 Tactical 3` | 15 | Group Minion | 13 (RangedDPS) | 1452 |
| 27150 | ICI Agent Corkus | `ICI Agent Corkus - T3 Investigation - Hycrest Adventure - PE427 Tactical 3` | 15 | Group Grunt | 21 (Tank) | 1452 |
| 32047 | Hycrest Rebel | `Hycrest Rebel - Hycrest Adventure` | 15 | Group Challenger | 2 (Bruiser) | 219 |
| 48255 | Dominion Rocketeer | `Dominion Rocketeer - T2 Detention Center - Hycrest Adventure` | 15 | Group Grunt | 13 (RangedDPS) | 1452 |
| 48880 | Hycrest Freedom Fighter | `Hycrest Freedom Fighter - Hycrest Adventure - Human M` | 15 | Group Minion | 14 (RangedDPS) | 1451 |
| 48882 | Hycrest Freedom Fighter | `Hycrest Freedom Fighter - Hycrest Adventure - Human F` | 15 | Group Minion | 14 (RangedDPS) | 1451 |
| 49118 | Dominion Guardbot | `Dominion Guardbot - HycrestAdv` | 15 | Group Grunt | 13 (RangedDPS) | 233 |
| 49122 | Predator Drone | `Hycrest Adventure - Predator Drone` | 15 | Group Minion | 11 (MeleeDPS) | 1452 |
| 50378 | Rapid Response Commando | `Rapid Response Commando - HycrestAdv` | 15 | Group Grunt | 13 (RangedDPS) | 1452 |
| 50465 | Dominion Scientist | `Dominion Scientist - PE421 Tactical 1 - HycrestAdv` | 15 | Group Grunt | 13 (RangedDPS) | 1452 |
| 50466 | Dominion Scientist | `Dominion Scientist - PE421 Tactical 1 - HycrestAdv` | 15 | Group Grunt | 13 (RangedDPS) | 1452 |
| 50676 | Intelligence Recovery Agent | `Intelligence Recovery Agent (Wave 2) - PE424 Tactical 2 - HycrestAdv` | 15 | Group Grunt | 13 (RangedDPS) | 1452 |
| 50677 | Intelligence Recovery Agent | `Intelligence Recovery Agent (Wave 2 Leader) - PE424 Tactical 2 - HycrestAdv` | 15 | Group Grunt | 21 (Tank) | 1452 |
| 50834 | Rapid Response Drone | `Rapid Response Drone - HycrestAdv` | 15 | Group Minion | 11 (MeleeDPS) | 1452 |
| 51026 | Predator Drone | `Hycrest Adventure - T1 Mercy - Predator Drone - PE420` | 15 | Group Minion | 11 (MeleeDPS) | 1452 |
| 51097 | Imprisoned Officer | `Imprisoned Officer - Militant End - Hycrest Adventure` | 15 | Group Challenger | 13 (RangedDPS) | 219 |
| 52719 | Shatterforce Vanguard | `Shatterforce Vanguard - Hycrest Adventure - Hide in Crowds` | 15 | Group Grunt | 13 (RangedDPS) | 219 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 17722 | Dominion Dropship | `Dominion Drop Ship - Hycrest Adventure - bls` | 1 |  | 29 (Townie) | 219 |
| 17733 | Hycrest Citizen | `Hycrest Female 1 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 17734 | Hycrest Citizen | `Hycrest Female 2 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 17735 | Hycrest Citizen | `Hycrest Female 3 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 17736 | Hycrest Citizen | `Hycrest Male 1 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 17737 | Hycrest Citizen | `Hycrest Male 2 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 17738 | Hycrest Citizen | `Hycrest Male 3 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 17741 | Population Enforcement Carrier | `Dominion Suppression Platform - T5 Mercy - Hycrest Adventure` | 1 |  | 29 (Townie) | 1452 |
| 17762 | Hycrest Adventure - Dropship Grapple Target | `Hycrest Adventure - Dropship Grapple Target` | 15 |  | 29 (Townie) | 219 |
| 17765 | Spotlight Turret | `Spotlight Turret - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 17772 | Prema Arcwulff | `Prema Arcwulff - T1 Farmer Daughter - Hycrest Adventure - PE420` | 15 | Minion | 25 (Townie) | 219 |
| 17773 | Tarquim Arcwulff | `Tarquim Arcwulff - Worried Father - Hycrest Adventure - Main Mission #01 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17777 | Lysion Sinnatus | `Lysion Sinnatus - Cassian Rebel Leader - Hycrest Adventure - Main Mission #01 - KLW` | 15 | Minion | 10 (MeleeDPS) | 219 |
| 17778 | Vesna Taranoft | `Vesna Taranoft - Exile Spy - Hycrest Adventure - Main Mission #01 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17790 | Inconspicuous Haybale | `Inconspicuous Haybale - HycrestAdventure - StealthMission` | 1 | Minion | 28 (Townie) | 219 |
| 17808 | Abused Farmer | `Abused Farmer Male 1 - Hycrest Adventure - Side Mission #03 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17809 | Abused Farmer | `Abused Farmer Male 2 - Hycrest Adventure - Side Mission #03 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17810 | Abused Farmer | `Abused Farmer Male 3 - Hycrest Adventure - Side Mission #03 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17811 | Abused Farmer | `Abused Farmer Female 1 - Hycrest Adventure - Side Mission #03 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17812 | Abused Farmer | `Abused Farmer Female 2 - Hycrest Adventure - Side Mission #03 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17813 | Abused Farmer | `Abused Farmer Female 3 - Hycrest Adventure - Side Mission #03 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17884 | Edwerd Thatcher | `Edwerd Thatcher -  Family Father Male 1 - Hycrest Adventure - Side Mission #04 - KLW` | 15 | Minion | 25 (Townie) | 762 |
| 17885 | Tomus Thatcher | `Tomus Thatcher -  Family Son Male 1 - Hycrest Adventure - Side Mission #04 - KLW` | 15 | Minion | 25 (Townie) | 762 |
| 17886 | Claudia Thatcher | `Claudia Thatcher -  Family Mother Female 1 - Hycrest Adventure - Side Mission #04 - KLW` | 15 | Minion | 25 (Townie) | 762 |
| 17887 | Aria Thatcher | `Aria Thatcher -  Family Daughter Female 1 - Hycrest Adventure - Side Mission #04 - KLW` | 15 | Minion | 25 (Townie) | 762 |
| 17935 | Rebel Messenger | `Rebel Messenger - Hycrest Adventure - Side Mission #06 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17939 | PEC Drive System | `PEC Drive System - T5 Mercy - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 17940 | Dominion Missile Launcher Turret | `Dominion Missile Launcher Turret - Hycrest Adventure - bls` | 15 | Minion | 14 (RangedDPS) | 1452 |
| 17941 | Exhausted Worker | `Exhausted Worker Male 1 - Hycrest Adventure - Side Mission #07 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17942 | Exhausted Worker | `Exhausted Worker Male 2 - Hycrest Adventure - Side Mission #07 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17943 | Exhausted Worker | `Exhausted Worker Female 1 - Hycrest Adventure - Side Mission #07 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17944 | Exhausted Worker | `Exhausted Worker Female 2 - Hycrest Adventure - Side Mission #07 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17955 | Pile of Parts | `Pile of Parts - T3 Escape - Hycrest Adventure` | 15 |  | 29 (Townie) | 219 |
| 17963 | Watchtower Hanging Light | `Watchtower Hanging Light - Grapple Target - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 17988 | Chua Warblimp | `Chua Blimp Damage Unit - HycrestAdventure` | 15 | Group Grunt | 29 (Townie) | 1452 |
| 17991 | Chua Warblimp | `Chua Warblimp - Hycrest Adventure` | 15 | Minion | 14 (RangedDPS) | 219 |
| 17992 | Detained Farmer | `Detained Farmer Male 1 - Hycrest Adventure - Side Mission #09 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17993 | Detained Farmer | `Detained Farmer Male 2 - Hycrest Adventure - Side Mission #09 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17994 | Detained Farmer | `Detained Farmer Female 1 - Hycrest Adventure - Side Mission #09 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 17995 | Detained Farmer | `Detained Farmer Female 2 - Hycrest Adventure - Side Mission #09 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 18032 | Distressed Voice | `Fake Help Cries - Hycrest Adventure - Side Mission #08 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 18131 | Hycrest Citizen | `Hycrest Female 1 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 18132 | Hycrest Citizen | `Hycrest Female 2 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 18133 | Hycrest Citizen | `Hycrest Female 3 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 18134 | Hycrest Citizen | `Hycrest Male 1 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 18135 | Hycrest Citizen | `Hycrest Male 2 - Hycrest Adventure - Hide in Crowds` | 15 | Challenger | 25 (Townie) | 219 |
| 18214 | Chua Warblimp | `Chua Warblimp Platform - Hycrest Adventure` | 15 |  | 14 (RangedDPS) | 219 |
| 18215 | Comm Array | `Chua Blimp - Grapple Point - Hycrest Adventure` | 15 | Minion | 29 (Townie) | 219 |
| 18218 | Dominion Laser Terminal A | `Dominion Laser Terminal A - Hycrest Adventure - Side Mission #12 - KLW` | 15 |  | 29 (Townie) | 219 |
| 18222 | Dominion Laser Terminal B | `Dominion Laser Terminal B - Hycrest Adventure - Side Mission #12 - KLW` | 15 |  | 29 (Townie) | 219 |
| 18223 | Dominion Laser Beam A | `Dominion Laser Beam A - Hycrest Adventure - Side Mission #12 - KLW` | 15 |  | 29 (Townie) | 219 |
| 18224 | Dominion Laser Beam B | `Dominion Laser Beam B - Hycrest Adventure - Side Mission #12 - KLW` | 15 |  | 29 (Townie) | 219 |
| 18226 | Chua Warblimp | `Gatling Gun Muzzle  - Chua Warblimp - Hycrest Adventure` | 15 | Minion | 29 (Townie) | 219 |
| 18234 | Laser Invis Unit | `Laser Invis Unit - Hycrest Adventure - Side Mission #12 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 18235 | Balance Stabilizer | `Balance Stabilizer - Chua Blimp - T2 Detention Center - Hycrest Adventure - PE425 Militant` | 1 |  | 29 (Townie) | 219 |
| 18236 | Hycrest Farmer | `Hycrest Farmer Male 1 - Hycrest Adventure - PE425 Militant 2` | 15 | Minion | 14 (RangedDPS) | 219 |
| 18237 | Hycrest Farmer | `Hycrest Farmer Male 2 - Hycrest Adventure - PE425 Militant 2` | 15 | Minion | 14 (RangedDPS) | 219 |
| 18238 | Hycrest Farmer | `Hycrest Farmer Male 3 - Hycrest Adventure - PE425 Militant 2` | 15 | Minion | 14 (RangedDPS) | 219 |
| 18239 | Hycrest Farmer | `Hycrest Farmer Female 1 - Hycrest Adventure - PE425 Militant 2` | 15 | Minion | 14 (RangedDPS) | 219 |
| 18240 | Hycrest Farmer | `Hycrest Farmer Female 2 - Hycrest Adventure - PE425 Militant 2` | 15 | Minion | 14 (RangedDPS) | 219 |
| 18338 | Dominion Transport Door - Right - Platform | `Dominion Transport Door - Right - Platform - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 18345 | Hycrest Farmer | `Hycrest Farmer Female 1 - Hycrest Adventure - Flavor - DY` | 15 | Minion | 14 (RangedDPS) | 219 |
| 18365 | Vice-Marshal Dawson | `Vice-Marshal Dawson - Mission Briefer - Hycrest Adventure` | 15 | Minion | 25 (Townie) | 219 |
| 18404 | Navigation Array | `Navigations Array - Chua Blimp - T2 Detention Center - Hycrest Adventure - PE425 Militant ` | 15 | Fodder | 29 (Townie) | 219 |
| 18405 | Dominion Cinematic Cruiser | `Dominion Cinematic Cruiser - Hycrest Adventure - bls` | 1 |  | 29 (Townie) | 1452 |
| 18407 | Invisible Cinematic Target | `Invisible Cinematic Target - Hycrest Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 18426 | Lysion Sinnatus | `Lysion Sinnatus - Cinematic Farmer - Hycrest Adventure` | 15 | Minion | 29 (Townie) | 219 |
| 18452 | cinematic trigger | `cinematic trigger - Hycrest Adventure - testing only` | 8 | Minion | 29 (Townie) | 219 |
| 18496 | Dominion Military Fence | `Imperium Military Fence - Hycrest Adventure - DY` | 15 |  | 29 (Townie) | 219 |
| 18500 | Automated Watchtower Controls | `Automated Watchtower Controls - Hycrest Adventure - Watchtower - Control Panel` | 1 |  | 29 (Townie) | 219 |
| 18502 | Invisbile Creature for Explosion Visuals | `Invisbile Creature for Explosion Visuals - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 18503 | Jumbo Invisbile Creature for Explosion Visuals | `Jumbo Invisbile Creature for Explosion Visuals - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 18523 | Suppressionbot Deployment Ship | `Suppression Bot Deployment Ship - Hycrest Adventure ` | 1 | Minion | 29 (Townie) | 1452 |
| 18531 | Mobile Lightning Rod | `Mobile Lightning Rod - Hycrest Adventure` | 15 | Group Minion | 29 (Townie) | 1452 |
| 18533 | Communications Jammer | `Communications Jammer - Hycrest Adventure - Explorer` | 1 | Challenger | 29 (Townie) | 219 |
| 18543 | Leg Stimulants | `Leg Stimulants - Hycrest Adventure - Spawner - DY` | 1 | Minion | 29 (Townie) | 219 |
| 18550 | Arm Stimulants | `Arm Stimulants - Hycrest Adventure - Spawner - DY` | 1 | Minion | 29 (Townie) | 219 |
| 18552 | Mental Stimulants | `Mental Stimulants - Hycrest Adventure - Spawner - DY` | 1 | Minion | 29 (Townie) | 219 |
| 18555 | Manipulator Arm | `Manipulator Arm - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 18571 | Arm Stimulants | `Arm Stimulants - Hycrest Adventure - Buffer - DY` | 1 | Minion | 29 (Townie) | 219 |
| 18572 | Leg Stimulants | `Leg Stimulants - Hycrest Adventure - Buffer - DY` | 1 | Minion | 29 (Townie) | 219 |
| 18575 | Scientist Debuff Field | `Scientist Debuff Field - Hycrest Adventure` | 1 | Challenger | 29 (Townie) | 171 |
| 18700 | Thermal Camouflage | `Thermal Camouflage - Hycrest Adventure - mtt` | 1 |  | 29 (Townie) | 219 |
| 18777 | Soldier Instruction Terminal | `Soldier Instruction Terminal - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 18778 | Settler Instruction Terminal | `Settler Instruction Terminal - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 18779 | Explorer Instruction Terminal | `Explorer Instruction Terminal - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 18780 | Scientist Instruction Terminal | `Scientist Instruction Terminal - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 19093 | Chua Warblimp | `Chua Warblimp - Hycrest Adventure - Side Objective` | 1 | Minion | 29 (Townie) | 219 |
| 19095 | Dominion Herald | `Dominion Herald - Hycrest Adventure - Hide in Crowds Flavor` | 15 | Challenger | 25 (Townie) | 759 |
| 21647 | Lysion Sinnatus | `Lysion Sinnatus - T3 Escape - Hycrest Adventure` | 15 | Minion | 25 (Townie) | 219 |
| 21913 | Land Mine | `Landmine - Hycrest Adventure` | 15 | Minion | 29 (Townie) | 218 |
| 21914 | Mine Bomb | `Mine Bomb - Hycrest Adventure - DY` | 15 | Minion | 29 (Townie) | 219 |
| 21915 | Dominion Attack Ship | `Dominion Attack Ship - Hycrest  Adventure - DY` | 15 | Group Grunt | 29 (Townie) | 1452 |
| 23905 | Signal Jammer | `Hycrest Adventure - Pursuit - Signal Jammer` | 1 |  | 29 (Townie) | 219 |
| 25075 | Hillscourge Hatchling | `M1184 - Terminite - D1 - Horde` | 8 | Fodder | 10 (MeleeDPS) | 887 |
| 25992 | Exile Warbot | `Levian Bay - Exile Warbot - Boss [LB1-CBC]` | 6 | Superior | 21 (Tank) | 171 |
| 26415 | Undergrove Spider Egg | `Undergrove Spider Egg - Hycrest Adventure - volume destroy` | 15 |  | 29 (Townie) | 537 |
| 26992 | Direction Arrow | `Invisible Guy -  Hycrest Adventure` | 1 |  | 29 (Townie) | 0 |
| 27036 | Proximity Scanner | `Proximity Scanner Scanbot - Dominion Bot - Hycrest Adventure` | 12 | Minion | 29 (Townie) | 170 |
| 27068 | Master Keypad | `Master Keypad - Hycrest Adventure- Activate CSI Keypad` | 1 |  | 29 (Townie) | 219 |
| 27130 | Dead Farmer | `Dead Farmer - Hycrest Adventure` | 19 |  | 25 (Townie) | 219 |
| 27144 | Master Keypad | `Master Keypad 2 array 2 - Hycrest Adventure- Activate CSI Keypad` | 1 |  | 29 (Townie) | 219 |
| 27145 | Master Keypad | `Master Keypad 3 array 3 - Hycrest Adventure- Activate CSI Keypad` | 1 |  | 29 (Townie) | 219 |
| 27163 | Detained Farmer | `Detained Farmer Male 1 - Hycrest Adventure - Flavor - DY` | 15 | Minion | 25 (Townie) | 219 |
| 27164 | Detained Farmer | `Detained Farmer Male 2 - Hycrest Adventure - Flavor - DY` | 15 | Minion | 13 (RangedDPS) | 219 |
| 27165 | Detained Farmer | `Detained Farmer Male 3 - Hycrest Adventure - Flavor - DY` | 15 | Minion | 25 (Townie) | 219 |
| 27166 | Detained Farmer | `Detained Farmer Female 2 - Hycrest Adventure - Flavor- DY` | 15 | Minion | 25 (Townie) | 219 |
| 27167 | Detained Farmer | `Detained Farmer Female 1 - Hycrest Adventure - Flavor - DY` | 15 | Minion | 25 (Townie) | 219 |
| 27204 | Dominion Munitions Crate | `Dominion Munitions Crate - Hycrest Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 27205 | Hycrest Church Door | `Hycrest Church Door - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 28509 | Dominion Transport Door - Left - Platform | `Dominion Transport Door - Left - Platform - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 28723 | Visual Fluff Spotlight | `Visual Fluff Spotlight - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 28871 | Visual Fluff Tower Fire | `Visual Fluff Tower Fire - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 28872 | Visual Fluff Tower Firelight | `Visual Fluff Tower Firelight - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 29740 | Hycrest Shed | `Hycrest Shed - Hycrest Adventure - Active Prop` | 1 |  | 29 (Townie) | 219 |
| 41736 | Mudwalker Stone-Render | `Mudwalker Earth-Render -  Pell Graall - d2 cluster - 2H Staff` | 21-22 | Minion | 10 (MeleeDPS) | 221 |
| 48032 | Ayita Sinnatus | `Ayita Sinnatus - Hycrest Adventure` | 15 | Challenger | 25 (Townie) | 219 |
| 48056 | Shield Parts | `Shield Parts - T1 Theft - Hycrest Adventure - PE422 Militant 1` | 15 |  | 29 (Townie) | 219 |
| 48129 | Encryption Codes | `Encryption Codes - T2 - Steal Codes - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 48140 | Detention Center Barricade | `Dominion Laser Barricade - Hycrest Adventure` | 15 |  | 29 (Townie) | 219 |
| 48141 | Detention Center Control Panel | `Control Panel - T2 Detention Center - Hycrest Adventure - PE425 Militant 2` | 1 |  | 29 (Townie) | 219 |
| 48254 | Jetpack | `Jetpack - T2 Detention Center - Hycrest Adventure - PE425 Militant 2` | 1 |  | 29 (Townie) | 219 |
| 48383 | Basement Entrance | `Basement Entrance - T3 Investigation - Hycrest Adventure - PE427 Tactical 3` | 1 |  | 29 (Townie) | 219 |
| 48397 | Bloodstained Dagger | `Bloodstained Dagger - T3 Investigation - Hycrest Adventure - PE427 Tactical 3` | 1 |  | 29 (Townie) | 219 |
| 48399 | Dead Farmer | `Dead Farmer - T3 Investigation - Hycrest Adventure - PE427 Tactical 3` | 15 |  | 25 (Townie) | 219 |
| 48434 | Fleeing Farmer | `Fleeing Farmer - PE429 Merciful 4 - HycrestAdv` | 15 | Fodder | 25 (Townie) | 762 |
| 48438 | Securitybot | `Security Bot (Vehicle) - PE429 Merciful 4 - HycrestAdv` | 15 | Minion | 28 (Townie) | 219 |
| 48457 | Datadisk | `Datadisk - T4 Retrieve Data Disc - Hycrest Adventure - PE431 Militant 4` | 1 |  | 29 (Townie) | 219 |
| 48462 | Cellar Door | `Cellar Door - T4 Cave - Hycrest Adventure - PE431 Militant 4` | 1 |  | 29 (Townie) | 219 |
| 48495 | Dominion Artillery Strike | `Dominion Artillery Strike - Hycrest Adventure` | 15 | Minion | 29 (Townie) | 219 |
| 48534 | Weapons Skiff | `Weapons Skiff 0 - PE430 Tactical 4 - HycrestAdv` | 1 |  | 29 (Townie) | 219 |
| 48597 | Control Panel | `Control Panel - T5 Take the City - Hycrest Adventure` | 15 |  | 29 (Townie) | 219 |
| 48622 | Dominion Transport | `Dominion Transport - T5 Riot - Hycrest Adventure` | 1 | Fodder | 29 (Townie) | 219 |
| 48890 | Force Field | `Forcefield - T5 Mercy - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 48971 | Population Relocation Carrier | `Population Relocation Carrier - T5 Mercy - Hycrest Adventure` | 1 |  | 29 (Townie) | 1452 |
| 48972 | Population Carrier | `Population Carrier - T5 Mercy - Hycrest Adventure` | 1 |  | 29 (Townie) | 1452 |
| 49464 | Collapsing Mine | `Collapsing Mine - T3 Cave - Hycrest Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 49485 | Security Controls | `Security Controls - T5 Assassinate - Hycrest Adventure` | 15 |  | 29 (Townie) | 219 |
| 49490 | Millithea | `Milk Maid - T1 Mercy - Farmer Daughter - Hycrest Adventure - PE420` | 15 | Minion | 25 (Townie) | 219 |
| 50310 | Assistance Flare | `Assistance Flare - HycrestAdv` | 1 | Fodder | 29 (Townie) | 1451 |
| 50361 | Chua Ground Drill | `Chua Ground Drill (Invisible Caster) - HycrestAdv` | 1 | Fodder | 29 (Townie) | 1451 |
| 50363 | Chua Ground Drill | `Chua Ground Drill (Visible Unit) - HycrestAdv` | 1 |  | 29 (Townie) | 1451 |
| 50448 | Weapons Skiff | `Weapons Skiff 1 - PE430 Tactical 4 - HycrestAdv` | 1 |  | 29 (Townie) | 219 |
| 50449 | Weapons Skiff | `Weapons Skiff 2 - PE430 Tactical 4 - HycrestAdv` | 1 |  | 29 (Townie) | 219 |
| 50450 | Weapons Skiff | `Weapons Skiff 3 - PE430 Tactical 4 - HycrestAdv` | 1 |  | 29 (Townie) | 219 |
| 50473 | Cornered Farmer | `Cornered Farmer - PE421 Tactical 1 - HycrestAdv` | 15 | Fodder | 25 (Townie) | 219 |
| 50476 | Cornered Farmer | `Cornered Farmer - PE421 Tactical 1 - HycrestAdv` | 15 | Fodder | 25 (Townie) | 219 |
| 50571 | Seal of Blindness | `Hycrest Adventure - Blindness Sigil - T5 - Take The City` | 15 | Fodder | 29 (Townie) | 1452 |
| 50574 | Seal of Disorientation | `Hycrest Adventure - Disorient Sigil - T5 - Take The City` | 15 | Fodder | 29 (Townie) | 1452 |
| 50575 | Seal of Knockdown | `Hycrest Adventure - Knockdown Sigil - T5 - Take The City` | 15 | Fodder | 29 (Townie) | 1452 |
| 50577 | Bunker Door | `Bunker Door - T4 Underground - Hycrest Adventure - PE431 Militant 4` | 1 |  | 29 (Townie) | 219 |
| 50596 | Mine Bomb | `Mine Bomb - T3 Escape - Hycrest Adventure` | 15 | Minion | 29 (Townie) | 218 |
| 50713 | Rebel Farmer | `Rebel Farmer - T1 Theft - Hycrest Adventure` | 15 | Minion | 25 (Townie) | 219 |
| 50772 | Securitybot | `Securitybot (Activate) - PE429 Merciful 4 - HycrestAdv` | 15 |  | 29 (Townie) | 219 |
| 50775 | Force Field Lever | `Forcefield Lever - T5 Mercy - Hycrest Adventure` | 1 | Fodder | 29 (Townie) | 219 |
| 50805 | Fleeing Farmer | `Fleeing Farmer - PE429 Merciful 4 - HycrestAdv` | 15 | Minion | 25 (Townie) | 762 |
| 50870 | Dominion Transport Door - Right - Fluff | `Dominion Transport Door - Right - Fluff - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 50871 | Dominion Transport Door - Left - Fluff | `Dominion Transport Door - Left - Fluff - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 50884 | Cornered Farmer | `Cornered Farmer (Dead) - PE421 Tactical 1 - HycrestAdv` | 15 |  | 25 (Townie) | 219 |
| 50885 | Cornered Farmer | `Cornered Farmer (Dead) - PE421 Tactical 1 - HycrestAdv` | 15 |  | 25 (Townie) | 219 |
| 50900 | Dome Force Field | `Dome Forcefield - T5 Mercy - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 50931 | Arvid Bell | `Arvid Bell - Family Father Male 2 - Hycrest Adventure - PE423 Merciful 2` | 15 | Minion | 25 (Townie) | 762 |
| 50932 | Flyer Bell | `Flyer Bell - Family Son Male 2 - Hycrest Adventure - PE423 Merciful 2` | 15 | Minion | 25 (Townie) | 762 |
| 50933 | Lydia Bell | `Lydia Bell - Family Mother Female 2 - Hycrest Adventure - PE423 Merciful 2` | 15 | Minion | 25 (Townie) | 762 |
| 50934 | Juliette Bell | `Juliette Bell - Family Daughter Female 2 - Hycrest Adventure - PE423 Merciful 2` | 15 | Minion | 25 (Townie) | 762 |
| 50935 | Rickard Miller | `Rickard Miller - Family Father Male 3 - Hycrest Adventure - PE423 Merciful 2` | 15 | Minion | 25 (Townie) | 762 |
| 50936 | Janus Miller | `Janus Miller - Family Daughter Female 3 - Hycrest Adventure - PE423 Merciful 2` | 15 | Minion | 25 (Townie) | 762 |
| 50937 | Beth Miller | `Beth Miller - Family Mother Female 3 - Hycrest Adventure - PE423 Merciful 2` | 15 | Minion | 25 (Townie) | 762 |
| 50938 | Risa Miller | `Risa Miller - Family Daughter Female 3 - Hycrest Adventure - PE423 Merciful 2` | 15 | Minion | 25 (Townie) | 762 |
| 51047 | Prema Arcwulff | `Prema Arcwulff - Flavor - Hycrest Adventure - Side Mission #02 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 51048 | Tarquim Arcwulff | `Tarquim Arcwulff - Flavor - Hycrest Adventure - Main Mission #01 - KLW` | 15 | Minion | 25 (Townie) | 219 |
| 51062 | Dominion Tavern Door - Platform | `Dominion Tavern Door - Platform - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 51064 | Barn Door - Platform | `Barn Door - Platform - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 51065 | Farmhouse Door - Platform | `Farmhouse Door - Platform - Hycrest Adventure` | 1 |  | 29 (Townie) | 219 |
| 51080 | Basement Exit | `Basement Exit - T3 Investigation - Hycrest Adventure - PE427 Tactical 3` | 1 |  | 29 (Townie) | 219 |
| 51093 | Rebel Warblimp | `Rebel Warblimp - End Militant - Hycrest Adventure` | 15 | Fodder | 14 (RangedDPS) | 219 |
| 51094 | Mayor Lysion Sinnatus | `Mayor Lysion Sinnatus - End Militant - Hycrest Adventure` | 15 | Minion | 1 (Bruiser) | 219 |
| 51095 | Rebel Farmer | `Rebel Farmer - Militant End - Hycrest Adventure - Human M` | 15 | Minion | 25 (Townie) | 219 |
| 51119 | Major Rhadman | `Major Rhadman - Tactical End - Hycrest Adventure` | 15 |  | 13 (RangedDPS) | 219 |
| 51120 | Lieutenant Feraakh | `Lieutenant Feraakh - Tactical End - Hycrest Adventure` | 15 |  | 11 (MeleeDPS) | 219 |
| 51121 | Twilo Pim | `Twilo Pim - Tactical End - Hycrest Adventure` | 15 |  | 13 (RangedDPS) | 219 |
| 51122 | Captured Guard | `Captured Guard - Tactical End - Hycrest Adventure` | 15 |  | 21 (Tank) | 219 |
| 51281 | Rebel Farmer | `Rebel Farmer - Militant End - Hycrest Adventure - Human F` | 15 | Minion | 25 (Townie) | 219 |
| 53908 | Suppressionbot | `Suppression Bot (Explosion) - T5 Mercy - Merciful 5 - Hycrest Adventure` | 15 | Group Grunt | 29 (Townie) | 218 |
| 54592 | Hycrest Boss Loot Creature | `Hycrest Boss Loot Creature - Hycrest Adventure` | 40-50 | Group Prime | 29 (Townie) | 218 |
| 56411 | Ayita Sinnatus | `Ayita Sinnatus - T3 Merciful - Hycrest Adventure` | 15 | Challenger | 25 (Townie) | 219 |
| 61510 | Hillscourge Glutton | `[BAM] Hillscourge Glutton - Terminite - D6 - Bruiser - [DR2-CBC]` | 8-10 | Superior | 20 (Tank) | 1409 |
| 61557 | Hillscourge Demolisher | `Hillscourge Demolisher - Terminite - D5 - Bruiser - [DR2-CBC]` | 8-10 | Superior | 10 (MeleeDPS) | 1409 |

## Rewards and medals

- Medals by time and wipes: gold under 25 minutes with no wipe, silver under 30
  ([EL]); gold under 30, silver under 35 ([ML]): the sources disagree.
- Achievements: Rebel / Guerilla / Freedom Fighter (bronze/silver/gold, title "The
  Freedom Fighter"), Humanitarian Effort / Cunning Stroke / Martial Glory (each
  finale), Revolutionary (every ending), Hycrest Speedster (under 25 minutes),
  Hycrest Survivalist, Insurrection Master (reference, [EL]). Achievement category
  94 (derived).
- Blue gear at each regroup (reference, [ML]).

## Open questions

1. The stage-3 mapping: seven of nine pairs are reported (GameSkinny, retail videos); The Science of Revenge -> The Great Escape and Leveling the Field -> Jailbreak follow the missions' Merciful/Tactical/Militant tags (guess).
2. Medal thresholds (sources disagree; client objectives carry no medal points).
3. Positions of most sub-event NPCs and waves.

## Appendix: other derived abilities


#### Other adventure spells

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Fire Grappling Hook | 26793 |   | cast 2s, cd 6s | forced move | `Hycrest Adventure - Fire Grappling Hook` | derived |
| Turret Missile - Instant | 26828 |   |  | dmg magic 0, forced move | `Missile - Instant (Hycrest Adventure)` | derived |
| Vanguard Dash | 26835 | TD13663 (rect 4w x 16l) | cd 6s | forced move, prop134=0, Stun 4s, ->s26837, ->s26836 | `Vanguard Dash - Progressive -  Hycrest Adventure` | derived |
| Facility-Faking Spell | 26854 |   |  |  | `Hycrest Adventure - Facility-faking Spell` | derived |
| Fire Grappling Hook | 26860 |   |  | prop134=0, prop130=0 | `Hycrest Adventure - Falling Grappling Hook` | derived |
| Spotlight Snare | 26924 |   |  | MoveSpeed=0.25 | `Hycrest Adventure - Spotlight Self Snare` | derived |
| Daytime | 27013 |   |  |  | `Hycrest Adventure - Daytime Skybox` | derived |
| Demoralized - Soldier Path - Hycrest Adventure | 27158 |   |  | DmgTakenPhys=1.1, DmgTakenMagic=1.1 | `Demoralized - Solider Path - Hycrest Adventure` | derived |
| Prime Target - Soldier Path - Hycrest Adventure | 27160 |   |  |  | `Prime Target - Soldier Path - Hycrest Adventure` | derived |
| Fire Grappling Hook | 27180 |   |  | forced move | `Hycrest Adventure - Fire Grappling Hook - Tank Arms` | derived |
| Tower Explosion Knockback | 27193 |   |  | dmg magic 0, forced move | `Tower Explosion Knockback - Hycrest Adventure` | derived |
| Quick Shot - Hycrest Adventure | 27211 |   |  | dmg phys 0 | `Human - Basic Projectile [1] - Hycrest Adventure` | derived |
| Quick Shot - Hycrest Adventure | 27212 |   |  | dmg phys 0 | `Human - Basic Projectile [1] - Hycrest Adventure` | derived |
| Nighttime | 27236 |   |  |  | `Hycrest Adventure - Nighttime Skybox` | derived |
| [DEPRECATE] Cooldown Mode | 27244 |   |  |  | `Cooldown Mode - Hycrest Adventure - Shatterforce Response Bot` | derived |
| Detonate | 29061 | TD11201 (circle r10) | cast 1.2s, cd 8s | dmg phys 0.3, despawn, Knockdown 1.5s | `Landmine Proximity (at) - Galeras/Hycrest Adventure [O]` | derived |
| Hycrest Adventure Testing Buff | 30194 |   |  | prop7=10000, prop3=60, prop0=200, prop2=100, prop1=120, prop4=200 | `Hycrest Adventure Testing Buff` | derived |
| Electric Flechettes | 30216 | TD5625 (cone 20l 60deg) | cast 1.5s | dmg tech 2, npc delay 300ms | `Electric Flechettes - Hycrest Adventure - Chua Side Mission Boss [M]` | derived |
| Electric Flechettes | 30219 |   |  | dmg tech DoT 0, MoveSpeed=0.5 | `Electric Flechettes - Shocking DoT - Hycrest Adventure - Chua Side Mission Boss [O]` | derived |
| Master Keypad | 32330 |   | cd 1s |  | `Master Keypad - Hycrest Adventure - Activate CSI Keypad` | derived |
| Elite Shatterforce Trooper | 35667 |   |  | DmgDealtPhys=10, DmgDealtTech=10, DmgDealtMagic=10, scale | `Elite Shatterforce Trooper - Hycrest Adventure` | derived |
| Kill Shot | 35676 |   |  |  | `Kill Shot - Hycrest Adventure` | derived |
| Rocketeering | 46658 |   | cd 3s | forced move | `Rocketeering - Jetpack / Rocketpack - Hycrest Adventure` | derived |
| Fail-Safe | 46662 | TD1371 (circle r10) | cast 5s, cd 3s | forced move | `Fail Safe - T2 Detention Center - Hycrest Adventure - PE425 Militant 2` | derived |
| Security Clearance | 46792 | TD5823 (cone 10l 45deg) | cast 2s, cd 4s | dmg tech 5, Root 3s | `Security Clearance - PE429 Merciful 4 - HycrestAdv` | derived |
| Falling Rocks | 46833 | TD2440 (circle r7) | cast 2s, cd 5s | dmg phys 0.35, Stun 2.5s | `Falling Rocks - T4 Datadisk - Hycrest Adventure [O]` | derived |
| Automated Machine Gun Fire | 46970 |   | chan 8s, cd 5.5s | ->s46971, MoveSpeed=1.15, prop8=0, prop176=0 | `Automated Machine Gun Fire - Hycrest Adventure - Spotlights` | derived |
| Automated Machine Gun Fire | 46971 | TD1371 (circle r10) | cast 0.45s, chan 8s | dmg phys 0.03 | `Automated Machine Gun Fire - Damage Proxy - Hycrest Adventure - Spotlights [O]` | derived |
| Incite Riots | 47001 |   | cd 3s |  | `Incite Riots - T5 Riot - Hycrest Adventure` | derived |
| Deactivate Barrier | 47368 |   |  |  | `Deactivate Barrier - T3 Militant - Hycrest Adventure` | derived |
| Fire Sky | 47426 |   |  |  | `Fire Sky - T4 Cave - Hycrest Adventure` | derived |
| Falling Rock | 47436 | TD2460 (circle r6) | chan 3.2s | dmg phys 0.15, Knockdown 1.5s | `Falling Rock - T4 Cave - Hycrest Adventure` | derived |
| Rocket Fall | 47734 |   |  | prop134=0, prop130=0.1 | `Hycrest Adventure - Fire Jetpack / Rocketpack` | derived |
| Call Reinforcements | 48499 |   | cast 5s | summon c50310 | `Call Reinforcements (Base-Combat) - HycrestAdv` | derived |
| Call Reinforcements | 48521 |   | cd 8s |  | `Call Reinforcements (Flare) - HycrestAdv` | derived |
| Surface | 48560 |   |  | forced move, despawn | `Surface (Knockback) - HycrestAdv` | derived |
| Surface | 48564 | TD5645+1 (circle r10; circle r25) | cast 10s |  | `Surface (Channel) - HycrestAdv` | derived |
| Call Reinforcements | 48581 |   | cast 10s | summon c50310 | `Call Reinforcements (Base-NCB) - HycrestAdv` | derived |
| Gatling Blast | 48587 | TD14214+1 (square 8w x 8l x2) | cast 4s, chan 4s, cd 8s | dmg phys 0.05 | `Chua Blimp Gatling Blast - Hycrest Adventure [O]` | derived |
| Disarming | 48636 |   |  | ->s48637 | `Disarming (Base) - HycrestAdv - PE430 Tactical 4` | derived |
| Disarming | 48637 |   |  |  | `Disarming (CSI) - HycrestAdv - PE430 Tactical 4` | derived |
| Disarming | 48638 |   |  |  | `Disarming (Lockout) - HycrestAdv - PE430 Tactical 4` | derived |
| Shield Malfunction | 48664 |   |  | prop41=0, Vulnerability 7.5s, ->s48686 | `Hycrest Adventure - Militant T1 Payoff - Shield Malfunction` | derived |
| Shield Malfunction Lockout | 48686 |   |  |  | `Hycrest Adventure - Militant 1 Payoff - Shield Malfunction Lockout` | derived |
| Malfunctioning Shields | 48687 |   |  | proc | `Hycrest Adventure - Militant T1 Payoff - Malfunctioning Shields` | derived |
| Daytime | 48796 |   |  |  | `Hycrest Adventure - Daytime Skybox - Quick` | derived |
| Nighttime | 48797 |   |  |  | `Hycrest Adventure - Nighttime Skybox - Quick` | derived |
| Signal Repeater | 48901 |   |  |  | `Signal Repeater - Hycrest Adventure` | derived |
| Unconscious | 49135 |   |  | Disable 10s | `Unconscious - T3 Escape - Hycrest Adventure` | derived |
| Unstable Razordisk Volley | 49245 | TD7012 (circle r2) | cast 0.5s | summon c51200 | `Shadow Dart Volley - Hycrest Adventure - T5` | derived |
| Unstable Razordisk Explosion | 49293 | TD7014 (circle r2) | cast 1s | dmg phys 2, Blind 3s | `Shadow Dart Volley Proxied PPAE - Hycrest Adventure - T5 [M]` | derived |
| Rocket Missile | 49306 |   | cast 1.5s, chan 5s | dmg phys 100, despawn | `Rocket Missile - T3 Escape - Hycrest Adventure` | derived |
| Overloading | 49352 |   |  | ->s49353 | `Overloading (Base) - HycrestAdv - PE425 Militant 2` | derived |
| Overloading | 49353 |   |  |  | `Overloading (CSI) - HycrestAdv - PE425 Militant 2` | derived |
| Overloading | 49354 |   |  |  | `Overloading (Lockout) - HycrestAdv - PE425 Militant 2` | derived |
| Stealing | 49499 |   | cast 3s | despawn | `Stealing - T1 Theft - Hycrest Adventure - PE422 Militant 1` | derived |
| Piloting Securitybot | 49814 |   |  |  | `Piloting Security Bot - PE429 Merciful 4 - HycrestAdv` | derived |
| Orbital Strike Cannon | 49944 | TD2437 (circle r6) | cast 2s | dmg tech 0.5, Knockdown 1.5s, despawn | `Orbital Strike Cannon - T5 - Hycrest Adventure - PE432 [O]` | derived |
| Orbital Strike Pulse | 49969 | TD5844+3 (square 8w x 64l; square 6w x 16l x3) | chan 1.5s | dmg tech 0.3, Knockdown 1.5s, forced move, despawn | `Orbital Strike Pulse - T5 - Hycrest Adventure - PE432 [O]` | derived |
| Repairing | 49970 |   |  | despawn | `Repairing - PE429 Merciful 4 - HycrestAdv` | derived |
| Daytime | 50044 |   |  |  | `Hycrest Adventure - Daytime Skybox - Long` | derived |
| Nighttime | 50045 |   |  |  | `Hycrest Adventure - Nighttime Skybox - Long` | derived |
| Snipe Target | 50183 |   |  |  | `Snipe Target (Facility Suspend) - HycrestAdv` | derived |
| Fading Disguise | 52983 |   |  |  | `Fading Disguse - Fluff - Hycrest Adventure` | derived |
| Hycrest Adventure - Mil & Mer Final Music | 56690 |   |  |  | `Hycrest Adventure - Mil & Mer Final Music` | derived |
| Hycrest Adventure - Tactical Final Music | 56691 |   |  |  | `Hycrest Adventure - Tactical Final Music` | derived |
| Hycrest Adventure - Exile Victory Music | 56693 |   |  |  | `Hycrest Adventure - Exile Victory Music` | derived |
| Carrying Shield Parts | 57748 |   |  |  | `Carrying Shield Parts - T1 Theft - Hycrest Adventure - PE422 Militant 1` | derived |
| Gatling Blast | 58478 | TD8588+1 (cone 40l 35deg; circle r0.5) |  | dmg tech 0.5/3, npc delay 1000ms | `Gattling Blast - Hycrest Adventure [S]` | derived |
| Hycrest Adventure Trash Debuff | 59781 |   |  | prop7=0.5, prop42=0.6, prop41=0.6 | `Hycrest Adventure Trash Debuff - Hycrest Adventure` | derived |
| Vanguard Dash | 65787 |   | cd 6s | forced move, prop134=0, Stun 2.5s, ->s69092, ->s69091 | `Vanguard Dash (at) - Progressive -  Hycrest Adventure` | derived |
| Electric Flechettes | 65846 | TD5625 (cone 20l 60deg) | cast 1.5s | dmg tech 2, npc delay 300ms | `Electric Flechettes (at) - Hycrest Adventure - Chua Side Mission Boss [M]` | derived |
| Locked In | 69545 |   |  |  | `Locked In - Merciful 5 - Hycrest Adventure` | derived |

## Appendix: anchors referenced by the client

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 13091 | (-2526.8, -925.8, -1190.9) | 0 | 1 | 855 | objective 189: 'Meet with $(creature=17778), the Exiles' agent in Auroria'; objective 1956: 'Return to the Exile safehouse as fast as you ca |
| 13106 | (-2400.7, -868.0, -1991.0) | 0 | 12 | 38 | objective 209: 'Steal Dominion encryption codes from Hycrest City' |
| 13108 | (-2671.0, -880.8, -1769.2) | 0 | 1 | 4141 | objective 208: 'Free imprisoned farmers from the Detention Center' |
| 13109 | (-2399.3, -904.3, -1779.6) | 227 | 1 | 4142 | objective 207: 'Meet with $(creature=48032) outside the city'; objective 1767: 'Survive the Ambush' |
| 13111 | (-2479.3, -925.3, -1437.9) | 151 | 4 | 384 | objective 1815: 'Disarm the tracking device embedded in the $(creature=50449)' |
| 13112 | (-1862.8, -1049.6, -1969.9) | 0 | 2 | 1374 | QuestDirectionEntry1228: '' |
| 13115 | (-2317.8, -923.6, -1329.7) | 0 | 40 | 4148 | PublicEvent422: 'Leveling the Field' |
| 13130 | (-2268.9, -925.7, -1379.0) | 180 | 4 | 4148 | objective 1814: 'Disarm the tracking device embedded in the $(creature=50448)' |
| 13142 | (-2320.2, -924.0, -1436.0) | 0 | 1 | 4148 | objective 1976: 'Get to the Farmers' |
| 13143 | (-2315.4, -926.0, -1452.9) | 50 | 1 | 4145 | objective 1887: 'Wait for $(creature=48032) to spring the trap at the checkpo' |
| 13186 | (-2388.9, -926.3, -1517.5) | 0 | 1 | 1277 | objective 192: 'Get to Sinnatus's barn in the fields' |
| 24803 | (-2526.8, -925.5, -1193.9) | 0 | 1 | 4149 | objective 1772: 'Regroup at the Abandoned Barn' |
| 24804 | (-2478.9, -877.8, -1976.3) | 209 | 1 | 4140 | objective 1773: 'Regroup at Ayita's Tavern'; objective 1971: 'Hide out in Ayita's Tavern in Hycrest' |
| 24806 | (-2263.5, -924.8, -1332.5) | 0 | 1 | 4148 | objective 1774: 'Regroup at the Bell Farmhouse' |
| 24808 | (-2384.5, -926.2, -1526.1) | 180 | 1 | 4145 | objective 1775: 'Regroup at Sinnatus's Barn' |
| 24811 | (-2506.8, -918.5, -1683.2) | 217 | 1 | 4153 | objective 1776: 'Regroup at Arcwulff Farm' |
| 24880 | (-2368.0, -923.7, -1292.3) | 0 | 31 | 4148 | objective 541: 'Hack the $m(creature=48438) near the checkpoint' |
| 38797 | (-2482.4, -927.1, -1800.0) | 0 | 4 | 1796 | objective 2173: 'Investigate the $(creature=48399) in the basement' |
| 38816 | (-2374.0, -930.1, -1543.0) | -37 | 1 | 4145 | objective 204: 'Recover the $(creature=48457) from the tunnels beneath the r' |
| 38835 | (-1749.3, -1058.7, -2105.4) | 0 | 12 | 1374 | QuestDirectionEntry1226: ''; WorldZone2607.worldLocation2IdExit'Sinnatus's Armory' |
| 38836 | (-1868.7, -1052.7, -2095.1) | 0 | 18 | 1326 | QuestDirectionEntry1227: ''; WorldZone2824.worldLocation2IdExit'Sinnatus' Armory' |
| 38895 | (-2289.9, -922.2, -1266.4) | -23 | 4 | 4150 | objective 1816: 'Disarm the tracking device embedded in the $(creature=50450)' |
| 38898 | (-2526.4, -925.8, -1194.5) | 238 | 4 | 4149 | objective 205: 'Wait for $(creature=17778) to inspect the $(creature=48534) '; objective 2148: 'Wait for $(creature=17778) to inspect the $( |
| 38945 | (-2599.9, -879.6, -1783.6) | 0 | 1 | 4141 | objective 1823: 'Help $(creature=21647) hack the Warblimp controls near the D'; objective 1824: 'Protect $(creature=21647) while he disables |
| 38946 | (-2483.6, -879.0, -1838.1) | 0 | 1 | 4140 | objective 1826: 'Incite the Farmers and other Citizens to rebel against their'; objective 1827: 'Kill $(creature=48613) in the Town Square' |
| 38947 | (-2383.4, -874.5, -1921.7) | 0 | 1 | 4140 | objective 1828: 'Find $(creature=17928) in Hycrest' |
| 39000 | (-2504.5, -918.5, -1682.1) | 0 | 1 | 1233 | objective 1841: 'Escort $(creature=17777) to the Warblimp controls in Hycrest'; objective 2168: 'Meet with $(creature=17777) at the farmhous |
| 39184 | (-2333.4, -923.8, -1222.3) | 0 | 18 | 4150 | objective 1923: 'Scan $m(creature=48434) to approve them for travel beyond Hy' |
| 39437 | (-2320.1, -869.8, -1950.5) | 0 | 1 | 4140 | objective 1829: 'Kill $(creature=48617)' |
| 39450 | (-2261.7, -924.8, -1330.2) | 0 | 1 | 1281 | objective 1975: 'Meet $(creature=48032) in the safe house'; objective 2167: 'Meet with $(creature=48032) in the nearby farmhouse' |
| 40202 | (-2495.8, -929.1, -1258.4) | -26 | 1 | 4146 | objective 1950: 'Give $(creature=21647) the ammo you've collected' |
| 40215 | (-2279.2, -926.0, -1360.2) | -26 | 8 | 4148 | objective 2161: 'Eliminate Dominion attackers at the Sunripe Fields Farmhouse' |
| 40216 | (-2503.2, -929.0, -1427.4) | -47 | 8 | 4148 | objective 2162: 'Eliminate Dominion attackers at the Sunripe Fields Silo' |
| 40217 | (-2298.3, -926.1, -1284.8) | 225 | 8 | 4150 | objective 2163: 'Eliminate Dominion attackers at the silo near Checkpoint Gam' |
| 40368 | (-2380.9, -923.8, -1465.5) | 181 | 12 | 4145 | objective 1947: 'Kill $(creature=23503) near Sinnatus's Barn' |
| 40543 | (-1875.8, -1050.4, -2024.8) | 0 | 28 | 1374 | QuestDirectionEntry1520: '' |
| 40632 | (-2506.7, -918.3, -1683.5) | 0 | 1 | 4153 | objective 2170: 'Hide in the nearby Farmhouse outside the city' |
| 40634 | (-2377.2, -926.7, -1539.9) | 0 | 5 | 4145 | QuestDirectionEntry1225: '' |
| 40635 | (-1741.2, -1057.1, -2112.1) | 0 | 5 | 1374 | WorldZone2605.worldLocation2IdExit'Sinnatus's Armory'; WorldZone2606.worldLocation2IdExit'Sinnatus's Armory' |
| 45046 | (-2273.3, -868.4, -1867.4) | 0 | 1 | 1292 | objective 195: 'Confront Arsenax Severus inside the Hycrest Church'; objective 196: 'Assassinate $(creature=17928) in the Church'; objective |
| 45894 | (-2270.6, -870.8, -1936.2) | 0 | 10 | 4140 | objective 780: 'Gather outside the church in Hycrest' |
| 49629 | (-2645.8, -881.0, -1766.2) | 0 | 50 | 4141 | objective 1736: 'Get the Farmers past the guards' |
| 49634 | (-2639.1, -852.3, -1744.3) | 0 | 20 | 4141 | objective 1737: 'Destroy the Chua War Blimp by rocketing up to it'; objective 1758: 'Overload the Chua Warblimp's $m(creature=18235)' |

## Build status (2026-10-13): Level 2

Built from this research by `tools/research/hycrest_insurrection.py`; the note with the basis of every choice, the tests and the client checklist is
`docs/research/2026-10-13-hycrest-insurrection.md`; the designed values are in `docs/design/designed-values.md` ("The Hycrest Insurrection").

* **Level 1**: entry (`!instance enter 1149`, the Simulation Entrance, InstancePortal 96), the start at the abandoned barn, an exit portal (Creature2 36869)
  beside it and after the finale, eight bosses with real abilities, phases and a soft enrage, group-boss loot, no lockout.
* **Level 2**: the intro and its bypass vote, the five stages with all fifteen missions, the five votes, the branch table, the regroups, the medal, the
  failure and restart of a stage, every documented mechanic (escorts, families, the carried shield parts, the stabilizer window, the jetpacks, the land
  mines, the falling rocks of the tunnel, the seals, the Razordisks, the Hide in Crowds stand-in).
* Not built or stand-ins: #269 (Level 3), #270 (the rookie challenge), #271 (mechanics that need the client), #272 (open questions).

