# Protogames Academy

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/protogames-academy.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [WF] | https://wildstar.fandom.com/wiki/Protogames_Academy | Zones and boss order |
| [JH] | https://web.archive.org/web/20150417173034/http://www.jabbithole.com/public-events/protogames-academy-667 | Objectives and zones per boss |
| [WG] | https://wsguides.wordpress.com/eine-seite/dungeon-guides/protogames-academy-level-10/ | Partial player guide, unfinished after boss 4 |
| [ACH] | https://wildstaronline-archive.fandom.com/wiki/Category:Protogames_achievements | Challenge achievements |
| [JHN] | https://web.archive.org/web/20150417id_/http://www.jabbithole.com/npcs/ (invulnotron-471, gromka-the-flamewitch-471, iruki-boldbeard-471, seek-n-slaughter-472, borerbot-472, super-invulnotron-472, wrathbone-473), snapshots 2015-04-17, Drop 4/5 | Level, rank and health of every boss, ability names, drop lists (shares of recorded drops, not rates) |
| [P0303] [P0929] [P0330] | https://wildstar.fandom.com/wiki/Patch_03/03/2015, Patch_09/29/2015, Patch_03/30/2016 (Wayback copies) | Gromka's totems stop rotating in the last phase and her waves come less often; Wrathbone jumps to the middle after each transition; Invulnotron needs 4 interrupts and gives more than one chance |

Videos: SywoGG https://www.youtube.com/watch?v=hhahp97rHvw; veteran
https://www.youtube.com/watch?v=cqLKfiXN2IM; casual guide
https://www.youtube.com/watch?v=GU19_yGmqSg.

## Overview

**Client identity (derived):**

- World.tbl row 3173: asset `Map\UltimateProtogamesJuniors`, name "Protogames Academy", type 11, flags 321, primeLevelMax 15, veteranTierScalingType 1, rewardRotationContentId 17.
- Chunk bounds [48, 48, 1103, 191] (32-unit cells, origin cell 1024), so the playable box is roughly x -31232..2528, z -31232..-26656 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 252 `.area` files under `Map/UltimateProtogamesJuniors/`; the ones with real geometry (>20 KB) are: 0404 (49 KB), 0405 (704 KB), 0406 (586 KB), 0407 (592 KB), 0408 (103 KB), 0417 (540 KB), 0418 (1037 KB), 0419 (783 KB), 041a (474 KB), 041b (248 KB), 041f (106 KB), 0420 (892 KB), 0421 (1056 KB), 0422 (1162 KB), 0423 (426 KB), 0428 (147 KB), 0429 (127 KB), 042a (143 KB), 0430 (164 KB), 0431 (200 KB), 0432 (160 KB), 0438 (184 KB), 0439 (154 KB), 043a (157 KB), 0440 (127 KB), 0441 (136 KB), 0442 (133 KB), 0504 (787 KB), 0505 (272 KB), 0506 (206 KB), 0507 (223 KB), 0508 (733 KB), 0509 (95 KB), 050e (380 KB), 050f (717 KB), 0510 (1587 KB), 0511 (1453 KB), 0512 (494 KB), 0517 (1092 KB), 0518 (3118 KB), 0519 (3978 KB), 051a (3977 KB), 051b (693 KB), 051f (708 KB), 0520 (3627 KB), 0521 (3955 KB), 0522 (4146 KB), 0523 (955 KB), 0527 (155 KB), 0528 (3134 KB), 0529 (3437 KB), 052a (4365 KB), 052b (422 KB), 052f (348 KB), 0530 (4218 KB), 0531 (4409 KB), 0532 (5110 KB), 0533 (299 KB), 0537 (164 KB), 0538 (3716 KB), 0539 (3416 KB), 053a (3245 KB), 053b (258 KB), 053f (140 KB), 0540 (2748 KB), 0541 (3161 KB), 0542 (3019 KB), 0543 (245 KB), 0604 (652 KB), 0605 (206 KB), 0606 (318 KB), 0607 (206 KB), 0608 (652 KB), 0609 (144 KB), 060e (745 KB), 060f (3865 KB), 0610 (4424 KB), 0611 (5787 KB), 0612 (701 KB), 0617 (1044 KB), 0618 (3018 KB), 0619 (4417 KB), 061a (3294 KB), 061b (775 KB), 061f (770 KB), 0620 (2299 KB), 0621 (3299 KB), 0622 (3816 KB), 0623 (1247 KB), 0627 (225 KB), 0628 (6159 KB), 0629 (4437 KB), 062a (4301 KB), 062b (429 KB), 062f (836 KB), 0630 (5880 KB), 0631 (6177 KB), 0632 (4832 KB), 0633 (355 KB), 0637 (152 KB), 0638 (3010 KB), 0639 (2658 KB), 063a (2552 KB), 063b (147 KB), 063f (143 KB), 0640 (2938 KB), 0641 (3113 KB), 0642 (3173 KB), 0643 (174 KB), 0704 (648 KB), 0705 (206 KB), 0706 (206 KB), 0707 (206 KB), 0708 (368 KB), 070d (140 KB), 070e (1206 KB), 070f (3671 KB), 0710 (4837 KB), 0711 (3823 KB), 0712 (810 KB), 0717 (899 KB), 0718 (3303 KB), 0719 (2611 KB), 071a (2838 KB), 071b (613 KB), 071f (662 KB), 0720 (2765 KB), 0721 (3159 KB), 0722 (3016 KB), 0723 (1069 KB), 0727 (154 KB), 0728 (4915 KB), 0729 (5556 KB), 072a (6084 KB), 072b (1020 KB), 072f (134 KB), 0730 (3829 KB), 0731 (4012 KB), 0732 (4803 KB), 0733 (390 KB), 0737 (156 KB), 0738 (3220 KB), 0739 (2815 KB), 073a (2737 KB), 073b (101 KB), 073f (148 KB), 0740 (2913 KB), 0741 (3058 KB), 0742 (3056 KB), 0743 (207 KB), 0804 (325 KB), 0805 (303 KB), 0806 (301 KB), 0807 (301 KB), 0808 (178 KB), 080c (259 KB), 080d (802 KB), 080e (543 KB), 080f (2893 KB), 0810 (3589 KB), 0811 (3578 KB), 0812 (1087 KB), 0817 (156 KB), 0818 (970 KB), 0819 (1067 KB), 081a (1226 KB), 081b (376 KB), 0820 (693 KB), 0821 (909 KB), 0822 (880 KB), 0823 (342 KB), 0828 (299 KB), 0829 (242 KB), 082a (184 KB), 082b (46 KB), 0830 (312 KB), 0831 (469 KB), 0832 (444 KB), 0833 (68 KB), 0838 (396 KB), 0839 (529 KB), 083a (411 KB), 083b (45 KB), 0840 (44 KB), 0841 (22 KB), 0842 (209 KB), 0843 (54 KB), 090c (673 KB), 090d (802 KB), 090e (220 KB), 090f (1030 KB), 0910 (1446 KB), 0911 (1464 KB), 0912 (1059 KB), 0a0c (71 KB), 0a0d (143 KB), 0000 (121 KB), 0001 (55 KB), 0002 (68 KB), 0003 (117 KB), 0004 (119 KB), 0005 (119 KB), 0006 (119 KB), 0007 (115 KB), 0008 (104 KB), 0100 (29 KB), 0101 (23 KB), 0102 (32 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 4505 ""; 4507 "Intermediate Survival Seminar" (parent 4505); 4508 "Mandatory Review Zone" (parent 4505); 4509 "Protogames Academy" (parent 4505); 4651 "Basic Confrontation Zone" (parent 4506); 4652 "Basic Confrontation Zone" (parent 4506).
- MatchingGameMap 70: "Protogames Academy", game type 57 "Dungeons - Level 10+" (team 5, level 10-50), recommended item level 10, achievement category 317.
- MatchingGameMap 95: "Prime: Protogames Academy", game type 87 "PRIME 0 Scaled Dungeons - Level 50+" (team 5, level 50-50), recommended item level 70, achievement category 317.
- MatchingGameMap 127: "Prime: Protogames Academy", game type 81 "PRIME Dungeons - Level 50+" (team 5, level 50-50), recommended item level 80, achievement category 317.
- InstancePortal 170: "Enter the Protogames Academy!", level 10-50, expected completion 30 min, portal type 1; portal creature(s) c67845.
- InstancePortal 188: "Exit Protogames Academy", level 0-0, expected completion 0 min, portal type 3; portal creature(s) c69790.

- Level 10 (derived, MatchingGameType 57; portal 10-50, InstancePortal 170).
  Released with Drop 4 (reference, [WF]). It is a separate map from Ultimate
  Protogames (derived: World 3173 vs 2980). Normal and veteran rows exist (derived,
  tier 1 and tier 5); Prime up to 15 from 2017-11-01 (reference,
  https://wildstar.fandom.com/wiki/Patch_11/01/2017).
- Open-world entrance portals: creature 67845 in Algoroc, Celestion (world 51),
  Ellevar and Deradune (world 22) (derived: NF world DB captures, e.g.
  `nf-worlddb/repo/Alizar/Algoroc.sql` line 29989 at (4171.6, -1051.8, -4066.2)).
- Start: objective 4341 "Click on the Start Button" then 4490 "Gather in the Basic
  Confrontation Zone" at WL48842 (derived); start placed there (guess).
- Timer bonus 23 minutes (derived, objective 4960; 2500 points).

## Layout and progression

Three zones (derived, WorldZone 4651/4652 "Basic Confrontation Zone", 4507
"Intermediate Survival Seminar", 4508 "Mandatory Review Zone"; reference [WF]).
Seven bosses in order (reference, [WF]; derived objective ids):

| # | Boss | Zone | Objective / anchor (derived) |
|---|---|---|---|
| 1 | Invulnotron 67475 / 71082 | Basic Confrontation | 4342, WL50173 (-24330.6, -974.1, -28917.8) |
| 2 | Gromka the Flamewitch 67594 / 71319 | Basic Confrontation (room 2) | 4496, WL48386 |
| 3 | Iruki Boldbeard 67663 / 71538 | Basic Confrontation | 4495, WL48346 |
| 4 | Seek-N-Slaughter 67668 / 71203 | Intermediate Survival Seminar | 4497, WL50174 r49 |
| 5 | Icebox Mk. 2 67757 / 71205 | Intermediate Survival Seminar | 4498, WL50174 |
| 6 | Super-Invulnotron 68096 / 71209 | Intermediate Survival Seminar | 4499, WL50174 |
| 7 | Wrathbone 67944 / 71226 | Mandatory Review Zone | 4346, WL50175 r37 |

Between assessments the group gathers at WL48842/48843/48846/48850 (objectives
4491-4494, 4343, 4345, ParticipantsInTriggerVolume r15) and takes teleporters
(4500/4501, derived). Inside the first room a Launcher (Creature2 67539; Spell4
76174, 76175, 77524, derived) throws players across: a 10 m telegraph, then a
ForcedMove to a unit over 3 s (40.0 in dataBits06), all within 200 m (derived).
It stands in the middle of the room from the boss's death and throws who steps
into its circle (a player's recollection; the positions are guesses). [JH] calls boss 5 "Borerbot"; the client name is Icebox Mk. 2
(derived).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 667 "Protogames Academy" (type 1, zone 4505):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 4341 | Script | 1 |  |  | 0 | main | Initiate Protogames Academy: Click on the Start Button to initiate Protogames Academy |
| 4342 | KillTargetGroup | 0 | TG12356: 67475, 71082 | WL50173 (-24330.6, -974.1, -28917.8) | 500 | main | Defeat $(creature=67475): Defeat $(creature=67475) by interrupting its abilities |
| 4343 | ParticipantsInTriggerVolume | 0 | TG7934: 52593 | WL48846 (-19804.3, -945.5, -29483.9) r15 | 0 | main | Gather to begin the next assessment |
| 4345 | ParticipantsInTriggerVolume | 0 | TG7940: 33847 | WL48850 (-15760.7, -904.8, -29638.5) r15 | 0 | main | Meet with $(creature=67504) |
| 4346 | Script | 1 |  | WL50175 (-15808.7, -900.0, -29596.8) r37 | 500 | main | Defeat $(creature=67944) |
| 4436 | Script | 0 |  |  | 3500 | challenge | Immortal: Complete the instance without any party members dying |
| 4437 | Script | 0 |  |  | 0 | challenge | Can't Hold Us Back: Defeat $(creature=67475) without anyone being incapacitated for longer than 5s |
| 4438 | Script | 0 |  |  | 0 | challenge | Dodge This: Defeat $(creature=67594) without anyone being hit by $(spell=76209) or $(spell=76221) |
| 4439 | Script | 0 |  |  | 0 | challenge | Stay Off Target: Defeat $(creature=67663) without anyone being hit by $(spell=76532) |
| 4487 | Script | 0 |  |  | 0 | challenge | Shard Shirker: Defeat $(creature=67944) without anyone being hit by $(spell=76999) or $(spell=77006) |
| 4490 | ParticipantsInTriggerVolume | 0 | TG7932: 26444 | WL48842 (-24400.1, -974.7, -28977.1) r15 | 0 | main | Gather at the first assessment!: Gather in the Basic Confrontation Zone to begin your first assessment! |
| 4491 | ParticipantsInTriggerVolume | 0 | TG7934: 52593 | WL48846 (-19804.3, -945.5, -29483.9) r15 | 0 | main | Gather to begin the next assessment |
| 4492 | ParticipantsInTriggerVolume | 0 | TG7932: 26444 | WL48842 (-24400.1, -974.7, -28977.1) r15 | 0 | main | Gather to begin the next assessment |
| 4493 | ParticipantsInTriggerVolume | 0 | TG7933: 52589 | WL48843 (-24504.9, -974.7, -28857.5) r15 | 0 | main | Gather to begin the next assessment |
| 4494 | ParticipantsInTriggerVolume | 0 | TG7934: 52593 | WL48846 (-19804.3, -945.5, -29483.9) r15 | 0 | main | Gather to begin the next assessment |
| 4495 | KillTargetGroup | 0 | TG12358: 67663, 71538 | WL48346 (-24361.0, -972.7, -28943.9) | 750 | main | Defeat $(creature=67663): Defeat $(creature=67663) by interrupting him and running to the safe zone |
| 4496 | KillTargetGroup | 0 | TG12357: 67594, 71319 | WL48386 (-24424.6, -974.1, -28788.1) | 500 | main | Defeat $(creature=67594): Defeat $(creature=67594) by avoiding telegraphs and interrupting her |
| 4497 | KillTargetGroup | 1 | TG12359: 67668, 71203 | WL50174 (-19777.1, -946.8, -29457.4) r49 | 500 | main | Defeat $(creature=67668): Defeat $(creature=67668) and destroy $m(creature=67724) |
| 4498 | KillTargetGroup | 0 | TG12360: 67757, 71205 | WL50174 (-19777.1, -946.8, -29457.4) r49 | 500 | main | Defeat the $(creature=67757) |
| 4499 | KillTargetGroup | 0 | TG12361: 68096, 71209 | WL50174 (-19777.1, -946.8, -29457.4) r49 | 750 | main | Defeat the $(creature=68096) |
| 4500 | Turnstile | 1 | TG7939 | WL48846 (-19804.3, -945.5, -29483.9) r15 | 0 | main | Go to the next event!: Make your way to the teleporter to go to the next event! |
| 4501 | Turnstile | 1 | TG7936 | WL48842 (-24400.1, -974.7, -28977.1) r15 | 0 | main | Go to the next event!: Make your way to the teleporter to go to the next event! |
| 4517 | Script | 0 |  |  | 0 | challenge | Defuse the Situation : Defeat each $(creature=67724) before it explodes |
| 4518 | Script | 0 |  |  | 0 | challenge | Just Right: Defeat $(creature=67757) without anyone being hit by the Frost Machine |
| 4519 | Script | 0 |  |  | 0 | challenge | Botherbot Bustle: Defeat $(creature=68096) without anyone being hit by Botherbots |
| 4694 | TalkTo | - | TG12590 |  | 0 | main | [DNT] |
| 4930 | Script | 0 |  |  | 500 | challenge | Synchronized Surge: Defeat $(creature=71082) after removing all stacks of $(spell=81672) within a 3 second period |
| 4931 | Script | 0 |  |  | 500 | challenge | Demon's Stepping Stones: Defeat $(creature=71319) while causing her to hit a $(creature=71320) with every $(spell=81984) |
| 4932 | Script | 30 |  |  | 500 | challenge | Anti-Matter Matters: Defeat $(creature=71538) after triggering 30 $m(creature=71923) with $(spell=82265) |
| 4933 | Script | 0 |  |  | 500 | challenge | Bomb-O-Tron Blitz: Defeat $(creature=71203) without allowing any $m(creature=71204) to survive for more than $(eff=216662.delayMs) seconds |
| 4934 | Script | 0 |  |  | 500 | challenge | Scrapyard Cleanup: Defeat $(creature=71205) without ever allowing more than 6 $m(creature=71208) to be present |
| 4935 | Script | 5 |  |  | 500 | challenge | Bother the Bots: Defeat $(creature=71209) after destroying at least 5 $m(creature=71213) |
| 4936 | Script | 15 |  |  | 500 | challenge, 10s limit | Flameling Finisher: Defeat $(creature=71226) after killing 15 $m(creature=71229) within 10 seconds |
| 4960 | ScriptWithoutMax | 0 |  |  | 2500 | challenge | Timer Bonus: Complete the Protogames Academy within 23 minutes to earn bonus points towards a medal. |
| 5156 | Script | 0 |  |  | 0 | challenge | Deathless in the Dungeon: Complete the instance without any party members dying |
| 5181 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the dungeon: Guide the rookie through the dungeon for extra rewards! |

## Encounters

Mechanics are reference ([WG], [WF] patch notes) unless noted. Each boss teaches a
group mechanic (the objective texts say so, derived).

### Invulnotron (objective 4342)

"Defeat Invulnotron by interrupting its abilities" (derived). 49.3k HP. **Shield
and Destroy**: a 30 s cast that wipes the group unless interrupted; 5 interrupts
([WG]), 4 after 2016-03-30 (reference,
https://wildstar.fandom.com/wiki/Patch_03/30/2016); a successful interrupt gives a
10 s Moment of Opportunity; the 2nd cast adds knockback and tethers, the 3rd
knockback and disarm. Veteran adds Unstable Energy (71101) and a Security Grid
wave (71102); challenge 4930 removes all stacks of Spell4 81672 within 3 s
(derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Shield and Destroy | 76101 |   | cast 30s | dmg tech 0.5, forced move, ->s76102, ->s76103, ->s76329, AbilityRestriction 2s | `e4342 - Invulnotron - IA Cycle - Knockdown (Cast)` | derived |
| Knockdown | 76102 |   |  | Knockdown | `e4342 - Invulnotron - IA Cycle - Knockdown (Effect)` | derived |
| Shielded | 76103 |   |  | InterruptArmor=3, DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0 | `e4342 - Invulnotron - IA Cycle - Interrupt Armor (Buff)` | derived |
| Dispel Interrupt Armor | 76104 |   |  |  | `e4342 - Invulnotron - Interrupt Armor (Dispel) [DNT]` | derived |
| Moment of Opportunity | 76107 |   |  | Vulnerability 10sN, Vulnerability 5sV, proc, ->s78066 | `e4342 - Invulnotron - IA Cycle - MOO` | derived |
| Shield and Destroy | 76109 |   | cast 30s | dmg tech 0.5, forced move, ->s76110, ->s76103, ->s76329, AbilityRestriction 1.5s | `e4342 - Invulnotron - IA Cycle - Tether (Cast)` | derived |
| Tether | 76110 |   |  | Tether | `e4342 - Invulnotron - IA Cycle - Tether (Effect)` | derived |
| Shield and Destroy | 76111 |   | cast 30s | dmg tech 0.5, forced move, ->s76112, ->s76103, ->s76329, AbilityRestriction 1.5s | `e4342 - Invulnotron - IA Cycle - Subdue (Cast)` | derived |
| Subdue | 76112 |   |  | Subdue | `e4342 - Invulnotron - IA Cycle - Subdue (Effect)` | derived |
| Shield and Destroy | 76164 |   | cast 30s | dmg tech 0.5, ->s76103, ->s76329, ->s78069, forced move | `e4342 - Invulnotron - IA Cycle - Basic (Cast)` | derived |
| Electro Pulse | 76981 |   |  | despawn | `e4499 - Super-Invulnotron - Pillar Explosion` | derived |
| Super ProtoShield | 77001 |   |  | DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0 | `e4499 - Super-Invulnotron - Shield (Buff)` | derived |
| Moment of Opportunity | 77002 |   |  | Vulnerability 10sN, proc, Vulnerability 5sV | `e4499 - Super-Invulnotron - MOO` | derived |
| Smash | 77033 | TD14233 (cone 15l 90deg) |  | dmg phys 0.55N/2V | `e4499 - Super-Invulnotron - Auto-Attack #1` | derived |
| Swipe | 77034 | TD14233 (cone 15l 90deg) |  | dmg phys 0.55N/2V | `e4499 - Super-Invulnotron - Auto-Attack #2` | derived |
| Blast | 77044 | TD14251 (rect 4w x 40l) |  | dmg phys 1 | `e4499 - Super-Invulnotron - Blast` | derived |
| Smash and Pound | 77057 |   | cast 3s | dmg tech 1.5, npc delay 1000ms | `e4499 - Super-Invulnotron - Smash and Pound` | derived |
| Smashy | 77081 | TD14243+1 (circle r6 x2) | cast 2s | dmg tech DoT 0.15, ->s81965 | `e4499 - Super-Invulnotron - Botherbot - Smashy` | derived |
| [DNT] Forced Move | 77084 |   |  | ->s77081 | `e4499 - Super-Invulnotron - Botherbot - Force Move` | derived |
| [DNT] Bots | 77136 |   |  |  | `e4499 - Super-Invulnotron - 3 Bots - 2nd` | derived |
| [DNT] Bots | 77137 |   |  |  | `e4499 - Super-Invulnotron - 3 Bots - 3rd` | derived |
| Explosion | 77139 |   |  | dmg tech 0.5, ->s77002 | `e4499 - Super-Invulnotron - Pillar - Damage` | derived |
| Shielded | 77178 |   |  | DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0 | `e4499 - Super-Invulnotron - Shield (Buff) - Final` | derived |
| Successful Interrupt | 78065 |   |  |  | `e4342 - Invulnotron - IA Cycle - Successful Interrupt` | derived |
| [UPJ] Room 1 - Boss 1 - IA Cycle - Dispel Buff [DNT] | 78066 |   |  |  | `e4342 - Invulnotron - IA Cycle - Dispel Buff [DNT]` | derived |
| [UPJ] Room 1 - Boss 1 - IA Cycle - Proc [DNT] | 78069 |   |  | proc | `e4342 - Invulnotron - IA Cycle - Proc [DNT]` | derived |
| Electrical Field | 78985 | TD14725 (circle r8) |  | ->s76981 | `e4499 - Super-Invulnotron - Tower - Signal` | derived |
| [DNT] Bots | 79077 |   |  |  | `e4499 - Super-Invulnotron - 3 Bots - 1st` | derived |
| Disintegrate | 80556 | TD15298 (square 80w x 4l) | cast 3s | ->s81694 | `e4342 - Invulnotron - Disintegrate - Base (V)` | derived |
| Smash | 80564 |   |  | dmg phys 1.7 | `e4342 - Invulnotron - Auto Attack #1 (V)` | derived |
| Bash | 80565 |   |  | dmg phys 1.7 | `e4342 - Invulnotron - Auto Attack #2 (V)` | derived |
| Unstable Energy | 81669 | TD15310 (circle r2) |  |  | `e4342 - Invulnotron - Unstable Energy (V)` | derived |
| Unstable Energy | 81670 | TD15310 (circle r2) |  |  | `e4342 - Invulnotron - Unstable Energy - Player (V)` | derived |
| Impenetrable Shield | 81672 |   |  | DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0 | `e4342 - Invulnotron - Impenetrable Field (V)` | derived |
| Shield and Destroy | 81673 |   | cast 25s | dmg tech 5, forced move, ->s81672 | `e4342 - Invulnotron - Shield and Destroy (V)` | derived |
| Interrupt Armor | 81676 |   |  | InterruptArmor=3 | `e4342 - Invulnotron - Interrupt Armor (V)` | derived |
| Disintegrate | 81694 | TD15298 (square 80w x 4l) |  | ->s81711, Snare | `e4342 - Invulnotron - Disintegrate - Aura Proxy (V)` | derived |
| Strip Shield | 81695 |   |  |  | `e4342 - Invulnotron - Strip Shield` | derived |
| Build Up | 81700 |   |  |  | `e4342 - Invulnotron - Build Up - Stacking Buff` | derived |
| Discharge | 81701 |   | cast 0.5s | dmg tech 2 | `e4342 - Invulnotron - Discharge` | derived |
| Disintegrate | 81711 |   |  | dmg tech 3 | `e4342 - Invulnotron - Disintegrate - Damage Proxy` | derived |
| Build Up | 81825 |   |  | ->s81700 | `e4342 - Invulnotron - Build Up - Base` | derived |
| Corroded Armor | 81835 |   |  | DmgTakenPhys=0.15, DmgTakenTech=0.15, DmgTakenMagic=0.15 | `e4342 - Invulnotron - Corroded Armor - Base` | derived |
| Kinetic Lance | 81943 | TD15348 (rect 6w x 80l) | cast 4.5s | ->s82212, MoveSpeed=0.5 | `e4499 - Super-Invulnotron - Kinetic Lance - Base` | derived |
| Bothersome Blade | 81965 |   |  | dmg phys 1.5 | `e4499 - Super-Invulnotron - Botherbot - Shrapnel Base` | derived |
| Kinetic Lance | 82212 | TD15402 (rect 6w x 80l) |  | dmg tech 3.5/2, forced move, npc delay 1500ms | `e4499 - Super-Invulnotron - Kinetic Lance - Dmg` | derived |
| Shield and Destroy | 87035 |   | cast 30s | dmg tech 0.5, ->s76103, ->s76329, ->s78069, forced move | `e4342 - Invulnotron - IA Cycle - Failed interrupt` | derived |

### Gromka the Flamewitch (objective 4496)

IA 3, 65.7k HP; Shield and Destroy (35 s); spinning Fire Totems (67609) with cones;
teleports to the far side with moving red telegraphs (Flame Wave spawner 67619);
Flamethrower, Flame Wave, Fire Bolt ([WG]). Totems stop rotating in the final
phase (reference, https://wildstar.fandom.com/wiki/Patch_03/03/2015). Veteran
Hellfire (71470), Inferno and Demon's Step units (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Firebolt | 76199 |   | cast 0.725s | dmg magic 1.5N/4V | `e4496 - Gromka - Auto-Attack #1` | derived |
| Firebolt | 76200 |   | cast 0.3s | dmg magic 1.5N/4V | `e4496 - Gromka - Auto-Attack #2` | derived |
| Shield and Destroy | 76201 |   | cast 35s | dmg tech 0.5, ->s76202, ->s76329 | `e4496 - Gromka - IA Cycle - Base (N)` | derived |
| Shielded | 76202 |   |  | InterruptArmor=3, DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0 | `e4496 - Gromka - IA Cycle - Interrupt Armor (Buff)` | derived |
| Dispel | 76203 |   |  |  | `e4496 - Gromka - IA Cycle - Interrupt Armor (Dispel) [DNT]` | derived |
| Moment of Opportunity | 76204 |   |  | Vulnerability 5s, proc | `e4496 - Gromka - IA Cycle - MOO` | derived |
| Teleport | 76206 |   |  | teleport WL48385 | `e4496 - Gromka - Teleport (Bottom) [DNT]` | derived |
| Teleport | 76207 |   |  | teleport WL48386 | `e4496 - Gromka - Teleport (Top) [DNT]` | derived |
| Flamethrower | 76209 | TD14062 (cone 22l 35deg) |  | dmg magic DoT 1.2N/1.5V, ->s76210 | `e4496 - Gromka - Fire Totem - Flamethrower` | derived |
| Random Spin | 76210 |   |  | ->s76212 | `e4496 - Gromka - Fire Totem - Random Spin [DNT]` | derived |
| Spin Left | 76211 |   |  | forced move | `e4496 - Gromka - Fire Totem - Spin Left [DNT]` | derived |
| Spin Right | 76212 |   |  | forced move | `e4496 - Gromka - Fire Totem - Spin Right [DNT]` | derived |
| Flame Wave | 76221 | TD14068 (square 10w x 2l) |  | dmg magic DoT 1.2N/1.5V | `e4496 - Gromka - Flame Wave (Aura)` | derived |
| Flame Wave | 76222 |   | chan 10s | forced move | `e4496 - Gromka - Flame Wave (Move) [DNT]` | derived |
| Shield and Destroy | 81963 |   | cast 10s | dmg tech 2, ->s76202 | `e4496 - Gromka - IA Cycle - Base (V)` | derived |
| Demon's Step | 81984 | TD15349 (circle r8) | cast 3s | dmg magic 2.5, ->s82187, forced move, ->s83224 | `e4496 - Gromka - Demon's Step - Base` | derived |
| Inferno | 81987 |   | cast 2s |  | `e4496 - Gromka - Inferno - Base` | derived |
| Inferno | 82054 |   | cast 17s | ->s82099 | `e4496 - Gromka - Inferno - Wave (Outgoing)` | derived |
| Inferno | 82099 | TD15350 (square 85w x 150l) | cast 2s | forced move | `e4496 - Gromka - Inferno - Aura Proxy (Outgoing)` | derived |
| Hellfire Rift | 82114 | TD15392 (circle r7) |  | dmg magic DoT 1.5 | `e4496 - Gromka - Hellfire - Base` | derived |
| Demon's Step | 82187 | TD15349 (circle r8) |  | ->s82189 | `e4496 - Gromka - Demon's Step - Torch Target Proxy` | derived |
| Demon's Step | 82188 |   |  |  | `e4496 - Gromka - Demon's Step - Challenge Fail Proxy` | derived |
| Eruption | 82189 | TD15481 (circle r45) | cast 0.5s | dmg magic 1.5/20, ->s82202 | `e4496 - Gromka - Eruption - Base` | derived |
| Concussion | 82202 |   |  |  | `e4496 - Gromka - Blunt Force Trauma` | derived |
| Inferno | 82849 |   | cast 25s | ->s82850 | `e4496 - Gromka - Inferno - Wave (Incoming)` | derived |
| Inferno | 82850 | TD15478 (square 85w x 150l) | cast 4s | forced move | `e4496 - Gromka - Inferno - Aura Proxy (Incoming)` | derived |
| Inferno | 82851 | TD15479 (square 85w x 150l) | cast 2s |  | `e4496 - Gromka - Inferno - Cast Tele (Out)` | derived |
| Inferno | 82853 | TD15480 (square 85w x 150l) | cast 4s |  | `e4496 - Gromka - Inferno - Cast Tele (In)` | derived |
| Concentrated Heat | 83224 |   |  | prop122=0.05 | `e4496 - Gromka - Concentrated Heat` | derived |

### Iruki Boldbeard (objective 4495)

IA 2, 65.7k HP; **Annihilate**: 10 s, he shields himself and the room turns red
except one safe bubble (Shield Generator 67690, "Donut Anchor"); **Meteor Fire**
follows each player then locks and fills ([WG]; "interrupting him and running to
the safe zone", derived objective). Veteran Anti-Matter Mines (71923) and a Force
Field (71565) (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Energy Bolt | 76263 |   |  | dmg magic 0.75 | `e4495 - Iruki - (N) Auto-Attack` | derived |
| Meteor Fire | 76268 |   | cast 0.7s | ->s76269 | `e4495 - Iruki - Tracking (Target Selection - 5 Target) [DNT]` | derived |
| Meteor Fire | 76269 | TD14078 (circle r6) | cast 5s | ->s76271 | `e4495 - Iruki - Tracking (Target Cast)` | derived |
| Meteor Fire | 76271 | TD14091 (circle r6) |  | ->s76278 | `e4495 - Iruki - Tracking (Field Cast)` | derived |
| Meteor Fire | 76278 | TD14084 (circle r6) |  | ->s76532 | `e4495 - Iruki - Tracking (Field)` | derived |
| Annihilate | 76290 |   |  |  | `e4495 - Iruki - Donut #1 (Target Selection) [DNT]` | derived |
| Annihilate | 76292 | TD14092+1 (ring 10-135; circle r9) | cast 19s | dmg magic 2, DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0, summon c68957 | `e4495 - Iruki - Donut #1 (Cast)` | derived |
| Shield and Destroy | 76300 |   | cast 15s | dmg tech 0.5, ->s76301, ->s76329 | `e4495 - Iruki - IA Cycle - Basic (Cast)` | derived |
| Shielded | 76301 |   |  | InterruptArmor=2, DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0 | `e4495 - Iruki - IA Cycle - Interrupt Armor (Buff)` | derived |
| Shield and Destroy | 76302 |   |  |  | `e4495 - Iruki - IA Cycle - Interrupt Armor (Dispel) [DNT]` | derived |
| Moment of Opportunity | 76303 |   |  | Vulnerability 5s, proc | `e4495 - Iruki - IA Cycle - MOO` | derived |
| Annihilate | 76323 |   |  |  | `e4495 - Iruki - Donut #2 (Target Selection) [DNT]` | derived |
| Annihilate | 76324 | TD14092+1 (ring 10-135; circle r9) | cast 16s | dmg magic 2, DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0, summon c68957 | `e4495 - Iruki - Donut #2 (Cast)` | derived |
| Annihilate | 76325 |   |  |  | `e4495 - Iruki - Donut #3 (Target Selection) [DNT]` | derived |
| Annihilate | 76326 | TD14092+1 (ring 10-135; circle r9) | cast 13s | dmg magic 2, DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0, summon c68957 | `e4495 - Iruki - Donut #3 (Cast)` | derived |
| Annihilate | 76327 |   |  |  | `e4495 - Iruki - Donut #4 (Target Selection) [DNT]` | derived |
| Annihilate | 76328 | TD14092+1 (ring 10-135; circle r9) | cast 10s | dmg magic 2, DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0, summon c68957 | `e4495 - Iruki - Donut #4 (Cast)` | derived |
| Meteor Fire | 76532 |   |  | dmg magic 1.3 | `e4495 - Iruki - Tracking (Damage)` | derived |
| Annihilate | 76639 | TD14174 (ring 10-135) |  |  | `e4495 - Iruki - Donut (Telegraph Flash) [DNT]` | derived |
| Annihilate | 82235 |   | cast 20s | ->s82237, ->s82247, ->s82265, ->s83392 | `e4495 - Iruki - (V) Annihilate - Base` | derived |
| Annihilate | 82237 |   |  |  | `e4495 - Iruki - (V) Annihilate - Visual Proxy` | derived |
| Impenetrable Shield | 82238 | TD15405 (circle r9.5) |  |  | `e4495 - Iruki - (V) Shield - Detect Player - Base` | derived |
| Annihilate | 82247 | TD15407+1 (circle r90 x2) | cast 2s |  | `e4495 - Iruki - (V) Annihilate - Damage Proxy` | derived |
| Impenetrable Shield | 82254 | TD15597 (circle r9.5) |  |  | `e4495 - Iruki - (V) Shield - Barrier Proxy` | derived |
| Anti-Matter Field | 82260 | TD15408 (square 14w x 14l) |  | dmg tech DoT 1.5, ->s82906 | `e4495 - Iruki - (V) Shield - Anti-Matter Field - Aura` | derived |
| Initializing | 82261 | TD15483 (circle r10) | cast 3s | ->s82238 | `e4495 - Iruki - (V) Shield - Initializing - Base` | derived |
| Static Instability | 82265 |   |  | ->s82266, ->s83386 | `e4495 - Iruki - (V) Static Instability - Bsse` | derived |
| Static Anomaly | 82266 | TD15411 (circle r1.8) | cast 2s | ->s82267 | `e4495 - Iruki - (V) Static Anomoly - Tracking Proxy` | derived |
| Static Anomaly | 82267 | TD15411 (circle r1.8) | cast 1s | ->s82268 | `e4495 - Iruki - (V) Static Anomoly - Tracking (Field Cast) [DNT]` | derived |
| Static Anomaly | 82268 | TD15411 (circle r1.8) |  | dmg magic DoT 0.65 | `e4495 - Iruki - (V) Static Anomoly - Field` | derived |
| Shield and Destroy | 82272 |   | cast 8s | dmg tech 2, ->s76301 | `e4495 - Iruki - (V) IA Cycle - Basic (Cast)` | derived |
| Energy Bolt | 82273 |   |  | dmg magic 3 | `e4495 - Iruki - (V) Auto-Attack` | derived |
| Meteor Fire | 82274 |   | cast 0.5s | ->s82275 | `e4495 - Iruki - (V) Meteor Fire - Base` | derived |
| Meteor Fire | 82275 | TD15412 (circle r7) | cast 2s | ->s82277 | `e4495 - Iruki - (V) Meteor Fire - Tracking Proxy` | derived |
| Meteor Fire | 82276 | TD15412 (circle r7) |  | ->s82277 | `e4495 - Iruki - (V) Meteor Fire - Field Cast` | derived |
| Meteor Fire | 82277 | TD15413 (circle r7) |  | dmg magic DoT 1.5, ->s82906 | `e4495 - Iruki - (V) Meteor Fire - (Field)` | derived |
| Matter Distortion | 82906 |   |  | DmgTakenPhys=0.02, DmgTakenTech=0.02, DmgTakenMagic=0.02 | `e4495 - Iruki - (V) Matter Distortion` | derived |
| Static Emission | 82911 | TD15485 (circle r4) |  | dmg magic DoT 1, ->s82912, forced move | `e4495 - Iruki - (V) Static Emission - Aura` | derived |
| Anti-Matter | 82912 | TD15408 (square 14w x 14l) | cast 0.25s | ->s82260 | `e4495 - Iruki - (V) Shield - Anti-Matter Field - Base` | derived |
| Static Emission | 83386 | TD15485 (circle r4) | cast 3s | ->s82911 | `e4495 - Iruki - (V) Static Emission - Base - DNT` | derived |
| Vortex | 83392 |   |  | forced move | `e4495 - Iruki - (V) Vortex` | derived |

### Seek-N-Slaughter, Icebox Mk. 2, Super-Invulnotron (objectives 4497-4499)

Seek-N-Slaughter: 105k HP; Barrage (8 s, interruptible); a filling circle on one
player; Bomb-O-Tron adds (67724) explode unless killed ([WG]). Icebox Mk. 2: Frost
Machine (67738) and Melee Mech probes (68242) (derived); challenge 4518 nobody hit
by the Frost Machine. Super-Invulnotron: Botherbots (68101), Energized Generator
(68062) (derived); challenge 4519 nobody hit by Botherbots.

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Punch | 76176 |   |  | dmg phys 0.25N/3V | `e4497 - Seek-N-Slaughter - Auto Attack #1` | derived |
| Bash | 76177 |   |  | dmg phys 0.25N/3V | `e4497 - Seek-N-Slaughter - Auto Attack #2` | derived |
| Barrage | 76262 |   | cast 8s | dmg phys 2.5 | `e4497 - Seek-N-Slaughter - Barrage` | derived |
| Homing Missile | 76282 | TD14093 (circle r5) | cast 6s | ->s76287 | `e4497 - Seek-N-Slaughter - Battlebot - Missile - Base` | derived |
| Homing Missile | 76287 | TD14094 (circle r5) |  | ->s76304 | `e4497 - Seek-N-Slaughter - Missile Proxy` | derived |
| Homing Missile | 76304 | TD14094 (circle r5) |  | dmg phys 0.5N/0.65V | `e4497 - Seek-N-Slaughter - Damage Proxy - Normal` | derived |
| Explosion | 76342 | TD14112 (circle r200) | cast 20s | dmg tech 0.75, despawn, Knockdown 2s | `e4497 - Seek-N-Slaughter - Bomb Explosion - Normal` | derived |
| Wallop | 76343 |   |  | dmg phys 0.15N/3V | `e4497 - Seek-N-Slaughter - Auto Attack #1` | derived |
| Bonk | 76344 |   |  | dmg phys 0.15N/3V | `e4497 - Seek-N-Slaughter - Auto Attack #2` | derived |
| Spawn Battlebot | 76345 |   |  | summon c67724 | `e4497 - Seek-N-Slaughter - Spawn Battlebot` | derived |
| Spawn Explosive | 76346 |   |  |  | `e4497 - Seek-N-Slaughter - Spawn Explosive` | derived |
| Shredding Barrage | 81647 | TD15305 (rect 4w x 30l) | chan 4.5s | dmg tech 2.2, ->s82333 | `e4497 - Seek-N-Slaughter - Barrage` | derived |
| Short Fuse | 81663 |   | chan 180s | dmg phys DoT 0.03, forced move, scale | `e4497 - Seek-N-Slaughter - Bomb Fuse` | derived |
| Explosion | 81665 | TD14112 (circle r200) |  | dmg tech 6, despawn | `e4497 - Seek-N-Slaughter - Bomb Explosion` | derived |
| Homing Missile | 81702 | TD15325 (circle r12) | cast 3.5s | ->s81703, npc delay 1000ms | `e4497 - Seek-N-Slaughter - Homing Missile Base - Veteran` | derived |
| Homing Missile | 81703 | TD15326 (circle r12) | cast 0.5s | ->s81704 | `e4497 - Seek-N-Slaughter - Missile Proxy - Veteran` | derived |
| Homing Missile | 81704 | TD15326 (circle r12) |  | dmg phys 3.75 | `e4497 - Seek-N-Slaughter - Damage Proxy - Veteran` | derived |
| Shredding Barrage | 82333 |   |  | DmgTakenPhys=0.25, DmgTakenTech=0.25, DmgTakenMagic=0.25 | `e4497 - Seek-N-Slaughter - Barrage` | derived |
| Invulnerability Shield | 83210 |   |  |  | `e4497 - Seek-N-Slaughter - Invulnerability` | derived |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Blast | 76460 | TD14147 (rect 3w x 25l) |  | dmg phys 0.75 | `e4498 - Icebox Mk. 2 - Blast - Normal` | derived |
| Mash | 76533 |   |  | dmg phys 0.55 | `e4498 - Icebox Mk. 2 - Auto-Attack #1` | derived |
| Punch | 76534 |   |  | dmg phys 0.55 | `e4498 - Icebox Mk. 2 - Auto-Attack #2` | derived |
| Ice Shards | 76563 |   | cast 3s | dmg tech 1 | `e4498 - Icebox Mk. 2 - Ice Shards` | derived |
| Frost Blast | 76576 | TD14164+1 (pie r90 90deg; circle r8) |  | dmg tech DoT 2 | `e4498 - Icebox Mk. 2 - Frost Machine - Frost Blast Aura` | derived |
| Frost Blast | 76587 | TD14207+2 (circle r8; pie r90 90deg; ring 65-90) |  | dmg tech DoT 1 | `e4498 - Icebox Mk. 2 - Frost Blast - Veteran` | derived |
| [DNT] Tower - 0 | 76807 |   |  |  | `e4498 - Borerbot - Tower 0` | derived |
| Zap | 77292 |   |  | dmg tech 0.2N/1V | `e4498 - Icebox Mk. 2 - Melee Mech - Auto-Attack` | derived |
| Frost Blast | 79253 | TD14208+1 (pie r90 90deg; circle r8) | cast 10s | ->s76576 | `e4498 - Icebox Mk. 2 - Frost Blast - Base - Normal` | derived |
| Frost Blast | 79254 | TD14854+2 (circle r8; pie r90 90deg; ring 65-90) | cast 5s | ->s76587, ->s81722, ->s81737 | `e4498 - Icebox Mk. 2 - Frost Machine - Frost Blast - Base - Veteran` | derived |
| Ice Spikes | 81722 | TD14167+3 (ring 9.5-20; ring 21.5-35; ring 36.5-50; ring 51.5-65) | cast 20s | dmg magic 2 | `e4498 - Icebox Mk. 2 - Frost Machine - Ice Spikes` | derived |
| Frost Blast | 81737 |   |  | forced move | `e4498 - Icebox Mk. 2 - Frost Machine - Spin Proxy CCW` | derived |
| Frost Blast | 81738 |   |  | forced move | `e4498 - Icebox Mk. 2 - Frost Machine - Spin Proxy CW` | derived |
| Hypercooled Plasma Blast | 81788 | TD15338 (cone 25l 35deg) |  | dmg phys 3.75, forced move | `e4498 - Icebox Mk. 2 - Blast - Veteran` | derived |
| Detonate | 81891 | TD15343 (circle r18) | cast 0.6s | dmg phys 3/2 | `e4498 - Icebox Mk. 2 - Melee Mech - Self Explosion` | derived |
| Detonate Probes | 81894 |   |  |  | `e4498 - Icebox Mk. 2 - Melee Mech - Self Explosion` | derived |

(no client spells matched `Super-Invulnotron (e4499)`)

### Wrathbone (objective 4346)

Gorganoth final boss; Flamelings (67977), leap target, meteor, rock and shrapnel
units (derived). Magma Rock and Magma Shard; jumps to the centre after each phase
transition (reference, https://wildstar.fandom.com/wiki/Patch_09/29/2015).
Challenge 4487 "Shard Shirker" and 4936 (15 Flamelings in 10 s) (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Smack | 76740 |   |  | dmg phys 0.75N/4V | `e4346 - Room 3 - Boss - Auto-Attack #1` | derived |
| Smack | 76741 |   |  | dmg phys 0.75 | `e4346 - Room 3 - Boss - Auto-Attack #2` | derived |
| Ground and Pound | 76742 |   | chan 30s | dmg phys 0.75, ->s77040, ->s77041 | `e4346 - Room 3 - Boss - Channel` | derived |
| Flame Breath | 76762 | TD14198+3 (cone 40l 35deg x2; circle r6 x2) | cast 3.366s | dmg phys 0.75N/1V | `e4346 - Room 3 - Boss - Breath` | derived |
| Burn | 76774 |   |  | dmg phys 0.25N/1.2V | `e4346 - Room 3 - Fire Add - Auto-Attack #1` | derived |
| Burn | 76776 |   |  | dmg phys 0.25N/1.2V | `e4346 - Room 3 - Fire Add - Auto-Attack #2` | derived |
| Instability | 76777 |   |  | scale | `e4346 - Room 3 - Boss - Adds (Buff)` | derived |
| Detonate | 76781 |   |  | dmg phys 2, dmg magic 0.25 | `e4346 - Room 3 - Boss - Adds (Detonate)` | derived |
| [UPJ] Room 3 - Boss - Leap [DNT] | 76806 |   | cast 1s | forced move | `e4346 - Room 3 - Boss - Leap [DNT]` | derived |
| Shielded | 76815 |   |  |  | `e4346 - Room 3 - Boss - Immune` | derived |
| Meteor Strike | 76820 | TD14213 (circle r5) | cast 1.5s | dmg phys 0.75 | `e4346 - Room 3 - Meteor Add - Meteor` | derived |
| [UPJ] Room 3 - Boss - Adds (Summon) [DNT] | 76848 |   |  | summon c67977 | `e4346 - Room 3 - Boss - Adds (Summon) [DNT] (N)` | derived |
| [UPJ] Room 3 - Boss - Transition Signal (Dance) [DNT] | 76919 |   |  |  | `e4346 - Room 3 - Boss - Transition Signal (Dance) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Transition Signal (Adds) [DNT] | 76974 |   |  |  | `e4346 - Room 3 - Boss - Transition Signal (Adds) [DNT]` | derived |
| Meteor Storm | 76975 |   | cast 30s | ->s76815, ->s76112 | `e4346 - Room 3 - Boss - Transition (Dance)` | derived |
| Elemental Swarm | 76982 |   | cast 33s | ->s76815, ->s76848, ->s82106, ->s76777 | `e4346 - Room 3 - Boss - Transition (Adds) (N)` | derived |
| [UPJ] Room 3 - Boss - Transition (Adds - Dispel) [DNT] | 76983 |   |  |  | `e4346 - Room 3 - Boss - Transition (Adds - Dispel) [DNT]` | derived |
| Inevitable Destruction | 76991 |   | cast 18s | ->s76992, ->s76995, npc delay 2000ms, ->s83872 | `e4346 - Room 3 - Boss - Burn Down (Cast)` | derived |
| [UPJ] Room 3 - Boss - Burn Down (Summon) [DNT] | 76992 |   |  | summon c68079 | `e4346 - Room 3 - Boss - Burn Down (Summon) [DNT]` | derived |
| Detonate | 76994 |   |  | dmg phys 2, dmg magic 0.01 | `e4346 - Room 3 - Boss - Burn Down (Detonate - AOE)` | derived |
| [UPJ] Room 3 - Boss - Burn Down (Detonate - Targets) [DNT] | 76995 |   |  | ->s76994 | `e4346 - Room 3 - Boss - Burn Down (Detonate - Targets) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Target Selection) [DNT] | 76998 |   |  |  | `e4346 - Room 3 - Boss - Rock (Target Selection) [DNT]` | derived |
| Magma Rock | 76999 | TD14202 (circle r5) | cast 5s | ->s77000 | `e4346 - Room 3 - Boss - Rock (Cast)` | derived |
| [UPJ] Room 3 - Boss - Rock (GTAE Cast) [DNT] | 77000 | TD14230 (circle r5) |  | ->s77003 | `e4346 - Room 3 - Boss - Rock (GTAE Cast) [DNT]` | derived |
| Magma Rock | 77003 | TD14231 (circle r5) |  | dmg phys 1N/2.5V, ->s77004, ->s77018, ->s77020, ->s77022, ->s77024, ->s77026, ->s77028, ->s77030 | `e4346 - Room 3 - Boss - Rock (GTAE Action)` | derived |
| [UPJ] Room 3 - Boss - Rock (Sharpnel 0) [DNT] | 77004 | TD14232 (circle r2) |  | ->s77006 | `e4346 - Room 3 - Boss - Rock (Sharpnel 0) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Shrapnel 0 - Move Angle 0) [DNT] | 77005 |   | chan 10s | forced move | `e4346 - Room 3 - Boss - Rock (Shrapnel 0 - Move Angle 0) [DNT]` | derived |
| Magma Shard | 77006 |   |  | dmg phys 3V, dmg tech 2N | `e4346 - Room 3 - Boss - Rock (Sharpnel - Damage)` | derived |
| [UPJ] Room 3 - Boss - Rock (Sharpnel 45) [DNT] | 77018 | TD14232 (circle r2) |  | ->s77006 | `e4346 - Room 3 - Boss - Rock (Sharpnel 45) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Shrapnel 45 - Move Angle 45) [DNT] | 77019 |   | chan 10s | forced move | `e4346 - Room 3 - Boss - Rock (Shrapnel 45 - Move Angle 45) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Sharpnel 90) [DNT] | 77020 | TD14232 (circle r2) |  | ->s77006 | `e4346 - Room 3 - Boss - Rock (Sharpnel 90) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Shrapnel 90 - Move Angle 90) [DNT] | 77021 |   | chan 10s | forced move | `e4346 - Room 3 - Boss - Rock (Shrapnel 90 - Move Angle 90) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Sharpnel 135) [DNT] | 77022 | TD14232 (circle r2) |  | ->s77006 | `e4346 - Room 3 - Boss - Rock (Sharpnel 135) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Shrapnel 135 - Move Angle 135) [DNT] | 77023 |   | chan 10s | forced move | `e4346 - Room 3 - Boss - Rock (Shrapnel 135 - Move Angle 135) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Sharpnel 180) [DNT] | 77024 | TD14232 (circle r2) |  | ->s77006 | `e4346 - Room 3 - Boss - Rock (Sharpnel 180) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Shrapnel 180 - Move Angle 180) [DNT] | 77025 |   | chan 10s | forced move | `e4346 - Room 3 - Boss - Rock (Shrapnel 180 - Move Angle 180) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Sharpnel 225) [DNT] | 77026 | TD14232 (circle r2) |  | ->s77006 | `e4346 - Room 3 - Boss - Rock (Sharpnel 225) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Shrapnel 225 - Move Angle 225) [DNT] | 77027 |   | chan 10s | forced move | `e4346 - Room 3 - Boss - Rock (Shrapnel 225 - Move Angle 225) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Sharpnel 270) [DNT] | 77028 | TD14232 (circle r2) |  | ->s77006 | `e4346 - Room 3 - Boss - Rock (Sharpnel 270) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Shrapnel 270 - Move Angle 270) [DNT] | 77029 |   | chan 10s | forced move | `e4346 - Room 3 - Boss - Rock (Shrapnel 270 - Move Angle 270) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Sharpnel 315) [DNT] | 77030 | TD14232 (circle r2) |  | ->s77006 | `e4346 - Room 3 - Boss - Rock (Sharpnel 315) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Rock (Shrapnel 315 - Move Angle 315) [DNT] | 77031 |   | chan 10s | forced move | `e4346 - Room 3 - Boss - Rock (Shrapnel 315 - Move Angle 315) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Channel (Right Hand FX) [DNT] | 77040 |   |  |  | `e4346 - Room 3 - Boss - Channel (Right Hand FX) [DNT]` | derived |
| [UPJ] Room 3 - Boss - Channel (Left Hand FX) [DNT] | 77041 |   |  |  | `e4346 - Room 3 - Boss - Channel (Left Hand FX) [DNT]` | derived |
| [DNT] Phineas Room 3 Intro | 78433 |   |  |  | `Phineas Room 3 Intro - HCon` | derived |
| [DNT] Leash  | 79016 |   |  |  | `Room 3 - Boss -  Energy Bolt ` | derived |
| Flare Pulse | 81716 |   |  | dmg magic 0.2, DmgDealtMagic=1 | `e4346 - Room 3 - Fire Elemental Stacking Damage - (V)` | derived |
| Flare Pulse | 81717 |   |  | ->s81716 | `e4346 - Room 3 - Fire Elemental Base Spell - (V)` | derived |
| Meteor Storm | 81723 |   | cast 30s | ->s76815, ->s81726 | `e4346 - Room 3 - Boss - Transition (Dance) (V)` | derived |
| Meteor Strike | 81726 | TD15332 (circle r5) | cast 1.5s | dmg phys 0.75 | `e4346 - Room 3 - Meteor Add - Meteor (V)` | derived |
| [UPJ] Room 3 - Boss - Adds (Summon) [DNT] | 81734 |   |  | summon c71229 | `e4346 - Room 3 - Boss - Adds (Summon) [DNT]` | derived |
| Ground and Pound IA [DNT] | 81837 |   |  | InterruptArmor=2N, InterruptArmor=5V | `e4346 - Room 3 - Ground and Pound IA [DNT]` | derived |
| Ground and Pound IA Remove [DNT] | 81838 |   |  |  | `e4346 - Room 3 - Ground and Pound IA Remove [DNT]` | derived |
| Flame Breath | 82106 |   | cast 1.5s | dmg phys 1 | `e4346 - Room 3 - Boss - Breath - Mid Phase 1` | derived |
| Elemental Swarm | 82201 |   | cast 33s | ->s76815, ->s82106, ->s82246 | `e4346 - Room 3 - Boss - Transition (66%) (V)` | derived |
| Elemental Storm | 82213 |   | cast 33s | ->s76815, ->s82106, ->s82246, ->s82227 | `e4346 - Room 3 - Boss - Transition (33%) (V)` | derived |
| Magma Rock | 82227 | TD15401 (circle r5) | cast 1.5s | ->s77000 | `e4346 - Room 3 (V)- Boss - Rock (Cast) Midphase` | derived |
| Ground and Pound | 82381 |   | chan 15s | dmg phys 1, ->s77040, ->s77041 | `e4346 - Room 3 - Boss - Channel (V)` | derived |
| Growing Weary | 83872 |   |  | DmgTakenPhys=1.05, DmgTakenTech=1.05, DmgTakenMagic=1.05 | `e4346 - Inevitable Destruction Damage Intake Increase - Room 3 - Wrathbone` | derived |

## Trash

None to speak of: the academy is a boss gauntlet (derived: no trash-tagged
`[UPJ]` creatures).

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 67475 | Invulnotron | `[UPJ] e4342 - Invulnotron - Boss - Normal` | 10 | Group Prime | 17 (Vehicle) | 1322 |
| 67504 | Phineas A. Rotostar | `[UPJ] Room 1 - Platform Mob` | 10 | Group Prime | 22 (Summoner) | 1322 |
| 67539 | [UPJ] Room 1 - Launcher [DNT] | `[UPJ] Room 1 - Launcher [DNT]` | 10 | Group Prime | 22 (Summoner) | 1322 |
| 67594 | Gromka the Flamewitch | `[UPJ] e4496 - Room 1 - Boss 2 - Osun Witch (N)` | 10 | Group Prime | 17 (Vehicle) | 1322 |
| 67609 | Fire Totem | `[UPJ] e4496 - Room 1 - Boss 2 - Fire Totem (N)` | 10 | Group Prime | 14 (RangedDPS) | 1322 |
| 67619 | Flame Wave | `[UPJ] e4496 - Room 1 - Boss 2 - Flame Wave - Spawner (N)` | 10 | Group Prime | 22 (Summoner) | 1322 |
| 67663 | Iruki Boldbeard | `[UPJ] e4495 - Iruki - Boss` | 10 | Group Prime | 17 (Vehicle) | 1322 |
| 67668 | Seek-N-Slaughter | `[UPJ] e4497 - Seek-N-Slaughter - Normal` | 10 | Group Prime | 17 (Vehicle) | 233 |
| 67757 | Icebox Mk. 2 | `[UPJ] e4498 - Icebox Mk. 2 - Boss - Normal` | 10 | Group Prime | 17 (Vehicle) | 233 |
| 67944 | Wrathbone | `[UPJ] e4346 - (N) Room 3 - Boss - Gorganoth` | 10 | Group Prime | 17 (Vehicle) | 1322 |
| 67977 | Flamelings | `[UPJ] e4346 - (N) Room 3 - Boss - Fire Add` | 10 | Group Prime | 17 (Vehicle) | 1322 |
| 68025 | $(creature=67944) | `[UPJ] e4346 - Room 3 - Boss - Meteor Unit` | 10 | Group Prime | 22 (Summoner) | 1322 |
| 68079 | [UPJ] Room 3 - Boss - Summoned Bomb [DNT] | `[UPJ] e4346 - Room 3 - Boss - Summoned Bomb [DNT]` | 10 | Group Prime | 17 (Vehicle) | 1322 |
| 68096 | Super-Invulnotron | `[UPJ] e4499 - Super-Invulnotron - Normal` | 10 | Group Prime | 17 (Vehicle) | 1322 |
| 71082 | Invulnotron | `[UPJ] e4342 - Invulnotron - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 71102 | Security Grid | `[UPJ] e4342 - Invulnotron - Wave - Veteran` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 71203 | Seek-N-Slaughter | `[UPJ] e4497 - Seek-N-Slaughter - Veteran` | 50 | Group Prime | 17 (Vehicle) | 233 |
| 71205 | Icebox Mk. 2 | `[UPJ] e4498 - Icebox Mk. 2 - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 233 |
| 71209 | Super-Invulnotron | `[UPJ] e4499 - Super-Invulnotron - Veteran` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 71226 | Wrathbone | `[UPJ] e4346 - Room 3 (V)- Boss - Gorganoth` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 71319 | Gromka the Flamewitch | `[UPJ] e4496 - Room 1 - Boss 2 - Osun Witch (V)` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 71320 | Fire Totem | `[UPJ] e4496 - Room 1 - Boss 2 - Fire Totem (V)` | 50 | Group Prime | 14 (RangedDPS) | 1322 |
| 71321 | Flame Wave | `[UPJ] e4496 - Room 1 - Boss 2 - Flame Wave - Spawner (N)` | 50 | Group Prime | 22 (Summoner) | 1322 |
| 71470 | Hellfire | `[UPJ] e4496 - Gromka - Hellfire Unit` | 50 | Group Prime | 17 (Vehicle) | 682 |
| 71538 | Iruki Boldbeard | `[UPJ] e4495 - Iruki - Boss (V)` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 71581 | Shield Generator | `[UPJ] e4495 - Iruki - Shield Generator (V)` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 71923 | Anti-Matter Mine | `[UPJ] e4495 - Iruki - Anti-Matter Mine (V)` | 50 | Group Prime | 17 (Vehicle) | 1322 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 67723 | Proto-Crusher | `[UNUSED][UPJ] e4497 - Seek-N-Slaughter - Crusher Normal` | 10 | Group Superior | 11 (MeleeDPS) | 233 |
| 67738 | Frost Machine | `[UPJ] e4498 - Icebox Mk. 2 - Frost Machine - Normal` | 10 | Group Superior | 10 (MeleeDPS) | 233 |
| 68062 | Energized Generator | `[UPJ] e4499 - Super-Invulnotron - Generator` | 10 | Group Superior | 13 (RangedDPS) | 1230 |
| 68101 | Botherbot | `[UPJ] e4499 - Super-Invulnotron - Botherbot - Normal` | 10 | Group Superior | 13 (RangedDPS) | 1322 |
| 71207 | Frost Machine | `[UPJ] e4498 - Icebox Mk. 2 - Frost Machine - Veteran` | 50 | Group Superior | 10 (MeleeDPS) | 233 |
| 71212 | Proto-Crusher | `[UPJ] e4497 - Seek-N-Slaughter - Veteran` | 50 | Group Superior | 11 (MeleeDPS) | 233 |
| 71213 | Botherbot | `[UPJ] e4499 - Super-Invulnotron - Botherbot - Veteran` | 50 | Group Superior | 13 (RangedDPS) | 1322 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 71100 | Anchor | `[UPJ] Room 1 - Boss 1 - Pull Unit - Veteran` | 50 | Group Fodder | 17 (Vehicle) | 1322 |
| 71101 | Unstable Energy | `[UPJ] e4342 - Invulnotron - Dispersed Energy - Veteran` | 50 | Group Fodder | 17 (Vehicle) | 219 |
| 71204 | Bomb-O-Tron | `[UPJ] e4497 - Seek-N-Slaughter - Bomb - Veteran` | 50 | Group Challenger | 10 (MeleeDPS) | 233 |
| 71208 | Melee Mech | `[UPJ] e4498 - Icebox Mk. 2 - Probe - Veteran` | 50 | Group Minion | 1 (Bruiser) | 233 |
| 71229 | Flameling | `[UPJ] e4346 - (V) Room 3 - Boss - Fire Add` | 50 | Group Fodder | 17 (Vehicle) | 1322 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 67330 | Exit Panel | `Exit Panel - UP and UPJ Exit Portal - Ultimate Protogames  / Protogames Academy` | 1 | Fodder | 29 (Townie) | 219 |
| 67620 | Flame Wave | `[UPJ] e4496 - Room 1 - Boss 2 - Flame Wave - Invis Unit [DNT]` | 10 |  | 29 (Townie) | 1322 |
| 67690 | Shield Generator | `[UPJ] e4495 - Iruki - Donut Anchor (N) [DNT]` | 10 |  | 22 (Summoner) | 1322 |
| 67724 | Bomb-O-Tron | `[UPJ] e4497 - Seek-N-Slaughter - Bomb - Normal` | 10 | Prime | 17 (Vehicle) | 233 |
| 67838 | Meteor Fire | `[UPJ] e4495 - Iruki - Field [DNT]` | 10 |  | 29 (Townie) | 682 |
| 67845 | Enter Protogames Academy | `Enter Protogames Academy - Dungeon Entrance Instance Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 68009 | [UPJ] Room 3 - Boss - Leap Target [DNT] | `[UPJ] e4346 - Room 3 - Boss - Leap Target [DNT]` | 10 |  | 22 (Summoner) | 1322 |
| 68086 | Rock | `[UPJ] e4346 - Room 3 - Boss - Rock Unit [DNT]` | 10 |  | 29 (Townie) | 682 |
| 68095 | Rock Shrapnel | `[UPJ] e4346 - Room 3 - Boss - Shrapnel Units [DNT]` | 10 |  | 29 (Townie) | 682 |
| 68242 | Melee Mech | `[UPJ] e4498 - Icebox Mk. 2 - Probe - Normal` | 10 | Prime | 14 (RangedDPS) | 233 |
| 68339 | Start Button | `[UPJ] w3173 - Protogames Academy Initiation Button - HCon` | 50 |  | 29 (Townie) | 219 |
| 68342 | Phineas A. Rotostar | `[UPJ] Phineas A. Rotostar - w3173 Announcer - HCon` | 50 | Group Challenger | 25 (Townie) | 219 |
| 68372 | Phineas Platform | `[UPJ] Phineas Platform - Floating Phineas - Protogames Academy` | 1 | Fodder | 29 (Townie) | 219 |
| 68396 | [UPJ] Room 3 - Gate [DNT] | `[UPJ] e4346 - Room 3 - Gate [DNT]` | 10 |  | 29 (Townie) | 219 |
| 68957 | [UPJ] Room 1 - Boss 3 - Shield Generator [DNT] | `[UPJ] e4495 - Iruki - Shield Generator [DNT]` | 10 |  | 22 (Summoner) | 1322 |
| 69790 | Exit Protogames Academy | `[UPJ] Exit Protogames Academy - Exit Instance Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 69838 | HEALER Specialist | `[UPJ] HEALER - Exile Role Holo NPC - HCon` | 10 | Fodder | 25 (Townie) | 219 |
| 69839 | HEALER Specialist | `[UPJ] HEALER - Dominion Role Holo NPC - HCon` | 10 | Challenger | 4 (OffensiveHealer) | 219 |
| 69840 | TANK Specialist | `[UPJ] TANK - Exile Role Holo NPC - HCon` | 10 | Fodder | 25 (Townie) | 219 |
| 69841 | TANK Specialist | `[UPJ] TANK - Dominion Role Holo NPC - HCon` | 10 | Fodder | 25 (Townie) | 219 |
| 69842 | DPS Specialist | `[UPJ] DPS - Exile Role Holo NPC - HCon` | 10 | Fodder | 25 (Townie) | 219 |
| 69844 | DPS Specialist | `[UPJ] DPS - Dominion Role Holo NPC - HCon` | 10 | Fodder | 25 (Townie) | 219 |
| 69845 | Holobase | `[UPJ] Holobase - Holo Role NPCs - HCon` | 1 |  | 29 (Townie) | 219 |
| 69884 | Protogames Cambot | `[UPJ] Protogames Cambot - Flavor NPC` | 1 | Fodder | 25 (Townie) | 219 |
| 70003 | [UPJ] Gather Objective Location [DNT] | `[UPJ] Gather Objective Location [DNT]` | 50 |  | 29 (Townie) | 219 |
| 71446 | Demon's Step | `[UPJ] e4496 - Room 1 - Boss 2 - Inferno - Invis Target` | 10 | Fodder | 29 (Townie) | 1322 |
| 71565 | Force Field | `[UPJ] e4495 - Iruki - Impenetrable Plasma Shield` | 1 |  | 1 (Bruiser) | 219 |
| 71906 | Inferno | `[UPJ] e4496 - Room 1 - Boss 2 - Inferno - Move Invis Target` | 10 | Fodder | 29 (Townie) | 1322 |

## Rewards and medals

Medal points: bosses 500 or 750, Immortal 3500, each veteran challenge 500, timer
bonus 2500 (23 minutes) (derived). Achievements: Can't Hold Us Back, Dodge This,
Stay Off Target, Defuse the Situation, Just Right, Fleet Footed, Shard Shirker,
Immortal (reference, [ACH]); category 317 (derived).

## Build status (2026-10-12): Level 2

Built from this doc (`docs/research/2026-10-12-protogames-academy.md`): `Scripts.ProtogamesAcademy` (map 3173) and the
encounter modules `ProtogamesAcademy.Invulnotron / Gromka / Iruki / SeekNSlaughter / SuperInvulnotron / Wrathbone` with the
`script` blocks in `protogames-academy.json` (written by `tools/research/protogames_academy.py`); public event 667
in `public_event_dungeons.json`; tests `script/protogames_academy_test.exs` (zone tests with the client oracle on every packet)
and `e2e/protogames_session_test.exs`.

| Encounter | Level | Built | Not built (issues) |
|---|---|---|---|
| Invulnotron | 2 | the Shield and Destroy cycle per quarter of health (4 interrupts, 3 points of armor), knockdown / tether / disarm / basic variants, Moment of Opportunity, failure hurts 60% then kills, veteran Disintegrate and Unstable Energy | the client's tether and weapon actions; veteran Security Grid, Build Up, Discharge, Corroded Armor (#224, #225) |
| Gromka | 2 | three stages (totems; waves from the other end; both), the dash between the Teleport anchors, Flame Waves, Shield and Destroy 35 s | rotating cones (aimed bursts instead); veteran Hellfire, Inferno (#224) |
| Iruki | 2 | Shield and Destroy 15 s (armor 2) per phase, Annihilate with the four donut casts and the safe bubble, Meteor Fire on every player | veteran Annihilate details, Anti-Matter Mines, Force Field (#224) |
| Seek-N-Slaughter | 2 | Barrage with its armor, the Homing Missile circle, Bomb-O-Tron (explodes in 20 s; veteran Short Fuse: it burns down in 31 s and explodes when destroyed) | the veteran bomb's movement (#224) |
| Icebox Mk. 2 | 2 (guess) | Frost Machine with Frost Blast, Melee Mech probes that detonate, Blast, veteran Ice Spikes | the machine's spin; the whole fight is guessed (#226) |
| Super-Invulnotron | 2 (guess) | Super ProtoShield, generator waves with three Botherbots, the shatter and the Moment of Opportunity, Smash and Pound, Blast, veteran Kinetic Lance | no source covers it (#226) |
| Wrathbone | 2 | Ground and Pound with its armor, Magma Rock and eight Magma Shards, Elemental Swarm and Meteor Storm transitions with the leap, Flamelings, Inevitable Destruction | veteran Elemental Storm's rocks (#224) |
| Trash | n/a | none: the Academy is a boss gauntlet | |
| Entry, exit, gauntlet | 2 | portal 67845 in, the Exit Panel (67330) in the saucer and an exit portal when Wrathbone falls (`/c leave` anywhere), one boss at a time, the Launcher (67539) in the middle of the room throws who steps into it to Gromka and back for Iruki (3 s, two turns), the group is carried to the Seminar and the Review Zone with the loading screen | the client's own Launch (the server flies the player along an arc instead), the teleporter of objectives 4500 / 4501 and the gather objectives (#225) |
| Medals, challenges | 2 | bronze / silver / gold by points, timer bonus (23 min), Immortal, nine challenges tracked, 4933-4936 on veteran | 4930-4932 (#224) |
| The tracker | 2 | objectives show as the group reaches them (`reveal`): on entry Initiate, Immortal, Deathless and the timer bonus; each boss's normal and veteran challenge with its boss's objective (pairs from the challenge texts and veteran Creature2 tags, derived); Flameling Finisher (4936, 10 s) when Wrathbone's Flamelings first appear, its window run once (guess: whether retail re-armed it per swarm is not recorded) (`docs/design/designed-values.md`, "Revealing per instance") | |

**Chosen values** (labels as in the rest of this doc; all in `docs/design/designed-values.md`):

| Value | Chosen | Label |
|---|---|---|
| Boss health (normal) | 49,350 / 65,690 / 65,690 / 105,000 / 105,000 / 110,000 / 130,690 | reference (archived Jabbithole creature pages, level 10) |
| Veteran health | 8 times normal | guess |
| Boss damage scale (normal) | 0.08 | designed (GitHub #169) |
| Interrupt armor of the cycles | 3 / 3 / 2 (Shielded 76103 / 76202 / 76301) | derived; 4 interrupts for Invulnotron: reference ([P0330]) |
| Failed cycle | 60% (Invulnotron) or 70% of health, then death | guess |
| Phase thresholds | Invulnotron 100/75/50/25, Gromka 100/66/33, Iruki 100/75/50/25, Wrathbone 66/33/12 | guess |
| Annihilate | anchor 38 m away, bubble 10 m, casts 19/16/13/10 s, everything outside dies | derived (spells) / reference ([WG]) / guess (distance) |
| Gauntlet timing | 20 s after a kill the group moves, the boss appears 6 s later | guess |
| Medal thresholds | bronze 4000, silver 6500, gold 10000 points | guess |

**Timings**: no guide gives ability cooldowns; the walkthrough's "minimum time 20 minutes" and the portal's expected
completion of 30 minutes (derived) are the only references. The timer bonus is 23 minutes (derived).

## Open questions

1. Boss positions inside the shared Seminar arena. Bosses 4-6 spawn one at a time at WL50174 (guessed, built).
2. Rotations for bosses 5-7 ([WG] is unfinished after boss 4; Jabbithole gives only ability names). The Icebox Mk. 2 and
   Super-Invulnotron fights are guesses built from spell names (#226).
3. How the groups moved to the Seminar and the Review Zone (the teleporter of objectives 4500 / 4501: their target groups name
   creatures of other zones), exactly where the first room's Launcher (67539) stood and where its throw landed, and the gather objectives (#225).
4. The veteran mechanics behind challenges 4930-4933 (#224).

## Appendix: other derived abilities


#### Other [UPJ]

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| [UPJ] Room 1 - Platform - Nuke Platform (Cast) [DNT] | 76160 | TD14038 (rect 162w x 75l) | cast 15s | ->s76161 | `Room 1 - Platform - Nuke Platform (Cast) [DNT]` | derived |
| Eradicate | 76161 | TD14040 (rect 162w x 75l) | cast 1s | dmg tech DoT 0.1 | `Room 1 - Platform - Nuke Platform (Field)` | derived |
| Eradicate | 76162 | TD14040 (rect 162w x 75l) |  | dmg tech 2, despawn | `Room 1 - Platform - Nuke Platform (Kill)` | derived |
| [UPJ] Room 1 - Platform - Launcher (Target Selection) [DNT] | 76174 |   |  | ->s76175 | `Room 1 - Platform - Launcher (Target Selection) [DNT]` | derived |
| [UPJ] Room 1 - Platform - Launcher (Telegraph) [DNT] | 76175 | TD14043 (circle r10) | cast 1s | ->s77524 | `Room 1 - Platform - Launcher (Telegraph) [DNT]` | derived |
| [UPJ] Room 1 - Bosses - IA Cycle - Reset Cooldowns [DNT] | 76329 |   |  |  | `Room 1 - Bosses - IA Cycle - Reset Cooldowns [DNT]` | derived |
| Frost Blast | 76593 | TD14168+1 (ring 21.5-35; circle r8) |  | ->s77408 | `Room 2 - Boss 2 - Bot - Frost Blast - 180` | derived |
| Frost Blast | 76594 | TD14169+1 (ring 36.5-50; circle r8) |  | ->s77408 | `Room 2 - Boss 2 - Bot - Frost Blast - 270` | derived |
| [DNT] Spawn Bots | 77308 |   |  |  | `Room 2 - Boss 2 - Spawn Bots` | derived |
| Frost Blast | 77408 |   |  | dmg phys 2 | `Room 2 - Boss 2 - Frost Machine - Damage` | derived |
| Initiate Protogames Academy | 77481 |   |  |  | `Initiate Protogames Academy - w3173 - HCon` | derived |
| [UPJ] Room 1 - Platform - Launcher (Launch) [DNT] | 77524 |   |  | forced move, AbilityRestriction 3s | `Room 1 - Platform - Launcher (Launch) [DNT]` | derived |
| [DNT] Phineas Signal | 78250 |   |  |  | `- Room 2 - Phineas Interrupt Signal` | derived |
| [DNT] Flavor Mind Over Body | 79044 | TD4779+1 (circle r35 x2) | cast 1.5s | heal, ->s32822 | `Holo NPC Vignette - Mind Over Body` | derived |
| [DNT] Flavor Gamma Rays | 79046 | TD310+2 (rect 0.9w x 19l x3) | cast 1.25s | dmg tech 12.99, ->s34775, ->s35886 | `Flavor Holo NPC - Medic - Gamma Rays - Base` | derived |
| Frost Blast | 79255 | TD14210+1 (ring 65-90; circle r8) | cast 10s | ->s76593 | `Room 2 - Boss 2 - Bot - Frost Blast - 180 - Cast` | derived |
| Frost Blast | 79256 | TD14854+1 (circle r8; ring 65-90) | cast 10s | ->s76594 | `Room 2 - Boss 2 - Bot - Frost Blast - 270 - Cast` | derived |
| [UPJ] Room 3 - Boss - Rock (Target Selection) [DNT] | 81696 |   |  | ->s76999 | `e4346 - Room 3 - Boss - Rock (Target Selection) [DNT]` | derived |
| Disintegrate | 81712 | TD15328 (square 160w x 4l) |  | ->s81711, Snare | `e4342 - Invulnotron - Disintegrate - Aura Proxy (V)` | derived |
| Disintegrate | 81839 | TD15328 (square 160w x 4l) | cast 3s | ->s81712 | `e4342 - Invulnotron - Disintegrate - Base (V)` | derived |
| Demon's Step | 82164 | TD15349+1 (circle r8; circle r7) | cast 3s | dmg magic 2.5, ->s82114, forced move, ->s82187, ->s83224 | `e4496 - Gromka - Demon's Step - Base` | derived |
| Instability | 82246 |   |  | scale | `e4346 - Room 3 - Boss - Adds (Buff)` | derived |

## Appendix: anchors

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 48284 | (-29439.2, -775.7, -29386.2) | 0 | 1 | 4509 |  |
| 48285 | (-24411.9, -974.1, -28988.4) | 223 | 1 | 4651 |  |
| 48292 | (-19820.1, -945.4, -29495.1) | 234 | 1 | 4507 |  |
| 48294 | (-15647.4, -885.2, -29715.4) | 135 | 1 | 4508 |  |
| 48346 | (-24361.0, -972.7, -28943.9) | 141 | 1 | 4651 | QuestDirectionEntry3797: ''; objective 4495: 'Defeat $(creature=67663) by interrupting him and running to ' |
| 48347 | (-24463.4, -973.5, -28822.2) | -45 | 1 | 4652 | QuestDirectionEntry3799: '' |
| 48385 | (-24510.5, -974.7, -28862.3) | 230 | 1 | 4652 | Spell76206.effTeleport.db0 |
| 48386 | (-24424.6, -974.1, -28788.1) | 48 | 1 | 4652 | objective 4496: 'Defeat $(creature=67594) by avoiding telegraphs and interrup'; Spell76207.effTeleport.db0 |
| 48842 | (-24400.1, -974.7, -28977.1) | 228 | 15 | 4651 | QuestDirectionEntry3798: ''; objective 4490: 'Gather in the Basic Confrontation Zone to begin your first a'; objective 4492: 'Gather to begi |
| 48843 | (-24504.9, -974.7, -28857.5) | 0 | 15 | 4652 | QuestDirectionEntry3796: ''; objective 4493: 'Gather to begin the next assessment' |
| 48846 | (-19804.3, -945.5, -29483.9) | 225 | 15 | 4507 | objective 4343: 'Gather to begin the next assessment'; objective 4491: 'Gather to begin the next assessment'; objective 4494: 'Gather to beg |
| 48850 | (-15760.7, -904.8, -29638.5) | 137 | 15 | 4508 | objective 4345: 'Meet with $(creature=67504)' |
| 49006 | (-24417.3, -974.3, -28994.2) | 224 | 1 | 4651 |  |
| 49007 | (-19820.3, -945.2, -29494.9) | 226 | 1 | 4507 |  |
| 49008 | (-15760.7, -905.0, -29638.5) | 138 | 1 | 4508 |  |
| 49038 | (-24397.5, -974.4, -29013.1) | 168 | 1 | 4651 |  |
| 49039 | (-24538.5, -974.5, -28852.1) | 229 | 1 | 4652 |  |
| 49040 | (-19832.0, -945.8, -29494.8) | 233 | 1 | 4507 |  |
| 49041 | (-15755.4, -905.1, -29626.2) | 87 | 1 | 4508 |  |
| 49626 | (-29439.3, -776.5, -29392.2) | 43 | 1 | 4509 |  |
| 50164 | (-24400.2, -971.7, -28977.1) | 232 | 1 | 4651 |  |
| 50165 | (-24504.9, -971.2, -28857.5) | 0 | 1 | 4652 |  |
| 50166 | (-19805.0, -944.0, -29484.4) | 220 | 1 | 4507 |  |
| 50167 | (-15760.7, -902.0, -29638.6) | 138 | 1 | 4508 |  |
| 50173 | (-24330.6, -974.1, -28917.8) | 50 | 1 | 4651 | objective 4342: 'Defeat $(creature=67475) by interrupting its abilities' |
| 50174 | (-19777.1, -946.8, -29457.4) | 0 | 49 | 4507 | objective 4497: 'Defeat $(creature=67668) and destroy $m(creature=67724)'; objective 4498: 'Defeat the $(creature=67757)'; objective 4499: ' |
| 50175 | (-15808.7, -900.0, -29596.8) | 32 | 37 | 4508 | objective 4346: 'Defeat $(creature=67944)' |
| 50305 | (-24306.0, -974.6, -28892.7) | 49 | 1 | 4651 |  |
| 50312 | (-24419.4, -974.2, -28994.0) | 46 | 1 | 4651 |  |
| 50541 | (-24381.8, -973.9, -28918.4) | -42 | 1 | 4651 |  |
| 50542 | (-24340.0, -974.8, -28965.0) | 138 | 1 | 4651 |  |
| 50581 | (-24468.7, -973.5, -28825.5) | 231 | 1 | 4652 |  |
| 51103 | (-15795.9, -904.1, -29615.2) | -84 | 1 | 4508 |  |

