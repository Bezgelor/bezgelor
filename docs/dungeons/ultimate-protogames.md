# Ultimate Protogames

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/ultimate-protogames.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [W] | https://wildstaronline-archive.fandom.com/wiki/Ultimate_Protogames | Overview: 6 rooms, rooms 1/3/5 random |
| [JHE] | https://web.archive.org/web/20150317171612/http://www.jabbithole.com/public-events/ultimate-protogames-594 | Objective list (matches the client) |
| [JHA] | https://web.archive.org/web/20150416193618/http://www.jabbithole.com/achievements/protogames-expert-5978 | The 11 rooms |
| [D4] | https://web.archive.org/web/20150316193131/https://forums.wildstar-online.com/forums/index.php?/topic/121661-game-update-03-feb-2015-the-protogames-initiative/ | Drop 4 patch notes (2015-02-03) |
| [NEWS] | https://web.archive.org/web/20150207074138/http://www.wildstar-online.com:80/en/news/2015-02-03-initiate-fun-with-the-protogames-initiative | Official launch post |

Videos: SywoGG live guide https://www.youtube.com/watch?v=fVvx7Uo-8IA; gold medal
run https://www.youtube.com/watch?v=bi1o8FO5EnI; Hut-Hut https://www.youtube.com/watch?v=wYFwmTgbCR4;
veteran runs https://www.youtube.com/watch?v=m3XQDby9xzA,
https://www.youtube.com/watch?v=FUULyKgMVF4.

Gromka the Flamewitch and Iruki Boldbeard are **Protogames Academy** bosses, not
Ultimate Protogames (derived: their Creature2 rows are tagged `[UPJ]`).

## Overview

**Client identity (derived):**

- World.tbl row 2980: asset `Map\InfiniteLabs`, name "Ultimate Protogames", type 11, flags 65, primeLevelMax 0, veteranTierScalingType 1, rewardRotationContentId 16.
- Chunk bounds [85, 641, 678, 1232] (32-unit cells, origin cell 1024), so the playable box is roughly x -30048..-11072, z -12256..6656 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 797 `.area` files under `Map/InfiniteLabs/`; the ones with real geometry (>20 KB) are: 1600 (41 KB), 1700 (167 KB), 2816 (37 KB), 2817 (60 KB), 2818 (108 KB), 281e (165 KB), 281f (143 KB), 2820 (145 KB), 290e (1084 KB), 290f (2014 KB), 2910 (1862 KB), 2911 (307 KB), 2915 (50 KB), 2916 (1114 KB), 2917 (2143 KB), 2918 (3274 KB), 2919 (387 KB), 291d (163 KB), 291e (3787 KB), 291f (2905 KB), 2920 (3512 KB), 2921 (130 KB), 2a0d (132 KB), 2a0e (3346 KB), 2a0f (4363 KB), 2a10 (3748 KB), 2a11 (730 KB), 2a15 (535 KB), 2a16 (2513 KB), 2a17 (3137 KB), 2a18 (3590 KB), 2a19 (359 KB), 2a1d (170 KB), 2a1e (4143 KB), 2a1f (3356 KB), 2a20 (2733 KB), 2a21 (66 KB), 2b0d (145 KB), 2b0e (3745 KB), 2b0f (3827 KB), 2b10 (438 KB), 2b11 (114 KB), 2b15 (564 KB), 2b16 (2544 KB), 2b17 (3652 KB), 2b18 (3405 KB), 2b19 (313 KB), 2b1d (165 KB), 2b1e (3814 KB), 2b1f (3883 KB), 2b20 (3565 KB), 2b21 (418 KB), 2c0f (40 KB), 2c16 (125 KB), 2c17 (228 KB), 2c18 (233 KB), 2c19 (56 KB), 2c1d (27 KB), 2c1e (249 KB), 2c1f (446 KB), 2c20 (529 KB), 2c21 (122 KB), 2f04 (461 KB), 2f05 (331 KB), 2f06 (330 KB), 2f07 (328 KB), 2f08 (328 KB), 2f09 (327 KB), 2f0a (367 KB), 3004 (330 KB), 3005 (186 KB), 3006 (186 KB), 3007 (186 KB), 3008 (186 KB), 3009 (186 KB), 300a (183 KB), 3104 (330 KB), 3105 (186 KB), 3106 (206 KB), 3107 (206 KB), 3108 (205 KB), 3109 (186 KB), 310a (183 KB), 3125 (59 KB), 3126 (1289 KB), 3127 (1731 KB), 3128 (1072 KB), 3129 (45 KB), 3204 (329 KB), 3205 (186 KB), 3206 (206 KB), 3207 (293 KB), 3208 (205 KB), 3209 (186 KB), 320a (182 KB), 3216 (136 KB), 3217 (3211 KB), 3225 (150 KB), 3226 (2794 KB), 3227 (3853 KB), 3228 (3756 KB), 3229 (275 KB), 3304 (329 KB), 3305 (186 KB), 3306 (205 KB), 3307 (205 KB), 3308 (204 KB), 3309 (186 KB), 330a (182 KB), 3325 (152 KB), 3326 (3226 KB), 3327 (3722 KB), 3328 (2875 KB), 3329 (244 KB), 3404 (378 KB), 3405 (186 KB), 3406 (186 KB), 3407 (186 KB), 3408 (186 KB), 3409 (186 KB), 340a (182 KB), 3426 (422 KB), 3427 (463 KB), 3428 (307 KB), 3429 (140 KB), 3504 (368 KB), 3505 (184 KB), 3506 (184 KB), 3507 (188 KB), 3508 (184 KB), 3509 (184 KB), 350a (200 KB), 360a (27 KB), 370d (25 KB), 370e (68 KB), 370f (52 KB), 3724 (466 KB), 3725 (347 KB), 3726 (347 KB), 3727 (346 KB), 3728 (347 KB), 3729 (347 KB), 372a (408 KB), 372b (104 KB), 380d (52 KB), 380e (134 KB), 380f (333 KB), 3810 (305 KB), 3811 (248 KB), 3824 (350 KB), 3825 (202 KB), 3826 (202 KB), 3827 (203 KB), 3828 (203 KB), 3829 (202 KB), 382a (201 KB), 3907 (1484 KB), 3908 (1123 KB), 3909 (21 KB), 3911 (278 KB), 3924 (336 KB), 3925 (202 KB), 3926 (206 KB), 3927 (206 KB), 3928 (206 KB), 3929 (202 KB), 392a (201 KB), 3a07 (3646 KB), 3a08 (2705 KB), 3a09 (753 KB), 3a11 (438 KB), 3a12 (81 KB), 3a24 (353 KB), 3a25 (202 KB), 3a26 (206 KB), 3a27 (314 KB), 3a28 (206 KB), 3a29 (202 KB), 3a2a (201 KB), 3b06 (62 KB), 3b07 (3150 KB), 3b08 (1529 KB), 3b09 (793 KB), 3b0d (49 KB), 3b11 (590 KB), 3b12 (193 KB), 3b24 (343 KB), 3b25 (202 KB), 3b26 (206 KB), 3b27 (206 KB), 3b28 (206 KB), 3b29 (202 KB), 3b2a (201 KB), 3c07 (61 KB), 3c08 (747 KB), 3c09 (487 KB), 3c0d (228 KB), 3c0f (22 KB), 3c10 (166 KB), 3c11 (386 KB), 3c12 (121 KB), 3c24 (341 KB), 3c25 (202 KB), 3c26 (204 KB), 3c27 (204 KB), 3c28 (203 KB), 3c29 (202 KB), 3c2a (197 KB), 3d0e (24 KB), 3d0f (129 KB), 3d10 (125 KB), 3d24 (412 KB), 3d25 (199 KB), 3d26 (199 KB), 3d27 (198 KB), 3d28 (196 KB), 3d29 (193 KB), 3d2a (185 KB), 3e24 (90 KB), 4027 (21 KB), 4106 (35 KB), 4108 (27 KB), 4205 (31 KB), 4206 (1133 KB), 4207 (2365 KB), 4208 (1471 KB), 4225 (153 KB), 4226 (4022 KB), 4227 (3846 KB), 4228 (2678 KB), 4229 (397 KB), 4306 (1154 KB), 4307 (2129 KB), 4308 (1310 KB), 4325 (153 KB), 4326 (3261 KB), 4327 (3496 KB), 4328 (1242 KB), 4329 (184 KB), 4407 (55 KB), 4426 (357 KB), 4427 (421 KB), 4428 (31 KB), 481e (151 KB), 481f (118 KB), 4820 (29 KB), 4826 (81 KB), 4827 (103 KB), 4828 (127 KB), 491d (158 KB), 491e (3218 KB), 491f (3498 KB), 4920 (939 KB), 4925 (63 KB), 4926 (1178 KB), 4927 (2514 KB), 4928 (3081 KB), 4929 (580 KB), 4a1d (168 KB), 4a1e (4498 KB), 4a1f (3978 KB), 4a20 (857 KB), 4a25 (37 KB), 4a26 (1362 KB), 4a27 (2807 KB), 4a28 (3609 KB), 4a29 (1144 KB), 4a2a (538 KB), 4b1d (164 KB), 4b1e (3257 KB), 4b1f (3051 KB), 4b20 (924 KB), 4b25 (58 KB), 4b26 (1423 KB), 4b27 (1824 KB), 4b28 (2335 KB), 4b29 (1129 KB), 4b2a (194 KB), 4c1e (675 KB), 4c1f (956 KB), 4c20 (550 KB), 4c28 (103 KB), 4c29 (245 KB), 4c2a (63 KB), 0500 (34 KB), 0501 (83 KB), 0502 (94 KB), 0503 (136 KB), 0504 (53 KB), 0600 (205 KB), 0601 (154 KB), 0602 (21 KB), 0604 (98 KB), 0605 (47 KB), 0700 (25 KB), 0701 (21 KB), 0704 (205 KB), 0705 (154 KB), 0800 (38 KB), 0801 (21 KB), 0804 (53 KB), 0805 (23 KB), 0903 (85 KB), 0904 (53 KB), 0905 (47 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 4330 "Ultimate Protogames"; 4331 "The Break Room" (parent 4330); 4333 "The Prototentiary" (parent 4330); 4334 "H.M.S. Phineas" (parent 4330); 4335 "001 - Farside - Generator Room - Ultimate Protogames" (parent 4330); 4336 "Waste Management Facility" (parent 4330); 4337 "The Squirgnasium" (parent 4330); 4343 "Elemental Hospital" (parent 4330); 4347 "Cuboar Coterie" (parent 4330); 4348 "Protostar Petting Zoo" (parent 4330); 4349 "017 - Wilderun Canyon - Ultimate Protogames" (parent 4330); 4351 "Lost and Found Department" (parent 4330); 4352 "Employee Cafeteria" (parent 4330); 4376 "Intern Disposal Facility 74" (parent 4330); 4502 "Intern Disposal Facility 74" (parent 4376); 4503 "Intern Disposal Facility 74" (parent 4376).
- MatchingGameMap 71: "Prime: Ultimate Protogames", game type 87 "PRIME 0 Scaled Dungeons - Level 50+" (team 5, level 50-50), recommended item level 70, achievement category 316.
- MatchingGameMap 126: "Prime: Ultimate Protogames", game type 81 "PRIME Dungeons - Level 50+" (team 5, level 50-50), recommended item level 80, achievement category 316.
- InstancePortal 150: "Enter the Ultimate Protogames", level 50-50, expected completion 60 min, portal type 1; portal creature(s) c67329.
- InstancePortal 180: "Enter the Ultimate Protogames", level 50-50, expected completion 45 min, portal type 1; portal creature(s) c68506.

- Level 50 only; released with Drop 4 on 2015-02-03 as a "level 50 veteran only
  dungeon" (reference, [D4]); [NEWS] says "(with veteran mode)" (conflict). The
  client only queues it as Prime (derived, MatchingGameMap 71/126; no normal
  queue), and its creatures exist once, at level 50 (derived).
- Open-world entrance: creature 68506 at (1468.4, -834.6, 2533.6) in Malgrave
  (world 1061, area 1933), rotation 0.19 rad (derived: NF world DB capture,
  `nf-worlddb/repo/Isigrol/Malgrave.sql` line 57517). Near the Hellrose Bowl
  (reference, [W]).
- Start: the lobby with a Start Button (reference,
  https://web.archive.org/web/20170705195317/http://www.jabbithole.com/zones/ultimate-protogames-start-160;
  objective 3250 "Click on the Start Button", derived); anchor WL42236 (guess).
- The map is unusual: the World chunk bounds span about 19,000 units and the
  listing has 797 `.area` files, because each room is a separate island (derived,
  World 2980 and the archive listing).

## Layout and progression

A game show: 6 rooms joined by teleporters, rooms 1, 3 and 5 randomized (reference,
[W]); points per room, optionals add points and challenges multiply them
(reference, [D4]). The client has a "[DNT] Holder for the room number" objective
counting 10 and three "Boss N Medal Holder" objectives (4659-4662, derived), and
eleven "Go to the Next Event!" Turnstile objectives (3271-3281, derived), which
suggests a room counter and three boss slots (guess).

| Room (WorldZone) | Event | Objective and anchor (derived) | Boss |
|---|---|---|---|
| Intern Disposal Facility 74 (4376) | Hut-Hut-Hike! (football) | 2675; challenges at WL46229 (-12430.7, -788.2, -6863.2) | Hut-Hut 61417 (final boss, reference https://www.youtube.com/watch?v=wYFwmTgbCR4) |
| The Break Room (4331) | Refreshment's Last Stand | 2680, WL45901 (-12737.1, -797.1, 1326.3) r10 | Bev-O-Rage 61463 |
| Employee Cafeteria (4352) | Slimy Feast | 2671, WL45907 (-12211.2, -198.4, 5345.8) r60 | Slimy Feast 61468 |
| Elemental Hospital (4343) | Master the Elements (6 waves) | 2674, WL41714 (-24991.9, -957.2, -11038.6) | Elemental Master 63319 |
| The Prototentiary (4333) | stealth jailbreak | 2847/2864/4648, WL41759, WL49824 | Gatekeeper 62428, Warden 62324 |
| The Squirgnasium (4337) | Survive the Blitzsquirg (6) | 2670, WL41755 | Bubbles 62010 |
| H.M.S. Phineas (4334) | Cosmic Kick marauders (300 s) | 2677, WL41756 | - |
| Waste Management Facility (4336) | Destruct-O-Derby (3 tanks, 180 s) | 2676, WL41754 | Incinerator 62902 |
| Cuboar Coterie (4347) | Proto-Plunge (180 s) | 2669, WL46473 r180 | Gilded Fowl (challenge) |
| Protostar Petting Zoo (4348) | Pest Control (180 s) | 2672, WL41741 | Ruffles 65794 (challenge) |
| Lost and Found Department (4351) | Clear the Lost and Found (80 crates) | 2673, WL41745 | Mondo's Monstrosity 62575 |

Room names and the matching achievements are reference ([JHA]); the event-room
pairing is derived from the objective anchors and creature tags. Which rooms fill
the fixed slots 2 and 4 is not documented (open question).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 594 "Ultimate Protogames" (type 1, zone 4330):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 2669 | TimedWin | 0 |  | WL46473 (-21245.0, -886.1, -10797.0) r180 | 0 | main, 180s limit | Complete the Proto-Plunge: Use the Power Plunge to bounce on cubigs and cuboars |
| 2670 | ResourcePool | 6 |  | WL41755 (-28750.0, -22.3, -2925.2) | 0 | main | Survive the Blitzsquirg! |
| 2671 | Script | 0 |  | WL45907 (-12211.2, -198.4, 5345.8) r60 | 0 | main | Slimy Feast!: Survive the Slimy Feast |
| 2672 | TimedWin | 0 |  | WL41741 (-16896.0, -799.2, 5588.4) | 0 | main, 180s limit | Pest Control: Kill as many jabbits as you can! |
| 2673 | ResourcePool | 80 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | main | Clear the Lost and Found: Destroy the Crates in the Lost and Found Department |
| 2674 | ResourcePool | 6 |  | WL41714 (-24991.9, -957.2, -11038.6) r12 | 0 | main | Master the Elements: Defeat the $(creature=63319) |
| 2675 | Script | 0 |  | WL42036 (-28987.2, -895.8, -6882.5) | 0 | main | Hut-Hut-Hike!: Defeat Hut-Hut |
| 2676 | TimedWin | 0 |  |  | 0 | main, 180s limit | Destruct-O-Derby: Destroy all three of the tanks |
| 2677 | TimedWin | 0 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | main, 300s limit | $(spell=71680) Marauders: Kick Marauders into Deep-Space before the time runs out! |
| 2678 | ActivateTargetGroup | 0 | TG10583 |  | 0 | main | Sneak through the Prototentiary: Make your way through the Prototentiary without being detected, Kill the $(creature=62324) and free the $m(creature=67772) |
| 2679 | Script | 0 |  | WL41743 (-16785.2, -980.6, -2807.5) | 0 | main | w4330 - 018 - Terraformer Jump - Protogames |
| 2680 | KillTargetGroup | 0 | TG12179: 61463 | WL45901 (-12737.1, -797.1, 1326.3) r10 | 0 | main | Refreshment's Last Stand: Defeat Bev-O-Rage |
| 2700 | ResourcePool | 100 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | main | C-C-C-Combo Meter!: This meter increases every time you kick a Marauder or destroy an asteroid |
| 2847 | ActivateTargetGroup | 0 | TG10569 | WL49824 (-20819.1, -940.9, -7005.4) r5 | 0 | main | Hack the $(creature=62987): Hack the $(creature=62987) to enter the Prototentiary |
| 2852 | 16 | 0 | TG10569 |  | 0 | challenge | Shadowstepping: Shadowstepping - Complete the next section without being detected by any drones |
| 2853 | 16 | 0 |  |  | 0 | challenge, 120s limit | Drive-by: Drive-by - Defeat the next section's gate guardian within the time limit |
| 2855 | KillEventObjectiveUnit | 0 | TG10569 | WL49683 (-20711.7, -945.7, -6945.5) | 0 | optional, 90s limit | Undetectable: Undetectable - Defeat the $(creature=62324) within the time limit |
| 2856 | 16 | 0 | TG10569 |  | 0 | challenge | Keen Senses: Keen Senses - Complete the next section while avoiding all the traps |
| 2857 | Script | 0 | TG10569: 62987 |  | 0 | optional | No Deaths: Complete the current event without anyone in your group dying |
| 2858 | ActivateTargetGroup | 0 | TG10583 |  | 0 | optional | Ghosts: Ghosts - Complete the event without triggering any alarms |
| 2859 | 16 | 0 | TG10569 |  | 0 | challenge | Low Profile: Low Profile - Complete the next section without attracting the attention of the $(creature=62320) |
| 2860 | ResourcePool | 30 |  | WL46473 (-21245.0, -886.1, -10797.0) r180 | 0 | challenge | 30 Proto-Plunges: As a team, make 30 consecutive plunges without falling on ground or in water |
| 2861 | ResourcePool | 60 |  | WL46473 (-21245.0, -886.1, -10797.0) r180 | 0 | challenge | Cubig Carnage: Destroy as many creatures as you can with Power Plunge! |
| 2862 | ResourcePool | 1 | TG12263 | WL46473 (-21245.0, -886.1, -10797.0) r180 | 0 | challenge | Gilded Fowl: Power Plunge the Gilded Fowl to destroy it |
| 2863 | ActivateTargetGroup | 0 | TG10583 |  | 0 | optional, 210s limit | Fast Hands: Fast Hands - Sneak through the Prototentiary within the time limit |
| 2864 | ActivateTargetGroup | 1 | TG10583 | WL41759 (-20767.1, -945.5, -7028.1) | 0 | main, 300s limit | Hack the $(creature=63037): Hack the $(creature=63037) to release the $m(creature=67772) from the Prototentiary |
| 2867 | Script | 0 |  | WL41754 (-29034.0, -940.8, 1574.8) | 0 | challenge | Incinerate: Hit all 3 tanks with Incinerate without letting Incinerate hit more than one player |
| 2868 | Exterminate | 1 | TG12671 |  | 0 | challenge, 60s limit | Tank Trample: Destroy a tank within the time limit |
| 2869 | Exterminate | 1 | TG12671 |  | 0 | challenge | Can Crusher: Completely destroy one tank |
| 2870 | Script | 1 |  |  | 0 | challenge | Redemption Value: Get all of the tanks to 50% health without destroying any of them |
| 2871 | Script | 0 | TG10569: 62987 | WL41754 (-29034.0, -940.8, 1574.8) | 0 | optional | No Deaths - Complete the event without anyone in your group dying |
| 2872 | Exterminate | 0 | TG12671 |  | 0 | optional, 150s limit | Going Green: Completely destroy all three pieces of junk within the time limit |
| 2873 | Script | 0 |  | WL46323 (-29046.7, -940.8, 1532.8) | 0 | optional | Environmentalist: Allow the Incinerator's On Fire debuff to hit only one party member for the entire event |
| 2878 | TimedWin | 0 |  | WL46229 (-12430.7, -788.2, -6863.2) | 0 | challenge, 30s limit | Butterfingers: Force a Fumble on Hut-Hut within the next 30 seconds |
| 2879 | Script | 0 |  | WL46229 (-12430.7, -788.2, -6863.2) | 0 | challenge | Teamwork: Score without fumbling the Protostar Intern |
| 2880 | Script | 0 |  | WL46229 (-12430.7, -788.2, -6863.2) | 0 | challenge | Slick Moves: Score an extra point without fumbling once! |
| 2882 | Script | 0 |  | WL46229 (-12430.7, -788.2, -6863.2) | 0 | optional | Shut Out: Defeat Hut-Hut without letting him score any points |
| 2883 | ResourcePool | 5 |  | WL46473 (-21245.0, -886.1, -10797.0) r180 | 0 | challenge | Crystal Catcher: Collect 5 Power Crystals |
| 2884 | TimedWin | 0 |  | WL46229 (-12430.7, -788.2, -6863.2) | 0 | optional, 300s limit | Total Domination: Defeat Hut-Hut in under 5 minutes! |
| 2885 | Script | 0 |  | WL41714 (-24991.9, -957.2, -11038.6) r12 | 0 | challenge, 30s limit | Panic Pronto: Complete the next wave in under 30s |
| 2886 | Script | 0 |  | WL41714 (-24991.9, -957.2, -11038.6) r12 | 0 | challenge | Claustrophobic Skip: Complete the next wave without taking any telegraph damage |
| 2887 | TimedWin | 0 |  | WL41714 (-24991.9, -957.2, -11038.6) r12 | 0 | challenge, 60s limit | Escaped Patient: Stop the Protostar Intern from escaping and deliver a punishment! |
| 2888 | Script | 0 |  | WL41714 (-24991.9, -957.2, -11038.6) r12 | 0 | challenge, 180s limit | Quick Visit: Defeat the Elemental Master in under 3 minutes |
| 2889 | Script | 0 |  | WL41714 (-24991.9, -957.2, -11038.6) r12 | 0 | challenge | [DELETE]  |
| 2890 | TimedWin | 0 |  | WL41714 (-24991.9, -957.2, -11038.6) r12 | 0 | optional, 600s limit | Chronophobia: Complete the event in under 10 minutes |
| 2891 | Script | 0 |  | WL41714 (-24991.9, -957.2, -11038.6) r12 | 0 | optional | Atychiphobia: Complete the event without buffing a creature with Elemental Overload |
| 2892 | Script | 0 |  | WL41714 (-24991.9, -957.2, -11038.6) r12 | 0 | optional | Toxophobia: Complete the event without breathing in any toxic air |
| 2897 | Script | 0 |  | WL46473 (-21245.0, -886.1, -10797.0) r180 | 0 | optional | Water Hazard: Don't fall into the water! |
| 2898 | ResourcePool | 40 |  |  | 0 | challenge | Slaughterhouse: Kill as many critters as you can! |
| 2899 | ResourcePool | 1 |  |  | 0 | challenge, 45s limit | Runaway Veggie: Kill the Runaway Veggie before it escapes! |
| 2901 | ScriptWithoutMax | 1 |  |  | 0 | optional | Another Jabbit: Kill one more jabbit |
| 2920 | Script | 0 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | challenge, 60s limit | Mondo's Crate: Break Mondo's Crate within the time limit |
| 2921 | Script | 0 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | optional, 360s limit | Spring Cleaning: Clear the Lost and Found Department of crates and enemies within the time limit |
| 2922 | Script | 3 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | challenge, 10s limit | Rapid Fire: Kick 3 marauders within 10s of each other |
| 2923 | Script | 10 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | challenge | Kick 10 Marauders: Use Cosmic Kick on 10 marauders to knock them off the ship |
| 2924 | Script | 20 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | challenge, 20s limit | Dust Storm: Destroy 20 crates within the time limit |
| 2925 | ResourcePool | 7 |  |  | 0 | challenge, 20s limit | Splorg Spree: Kill Splorg |
| 2926 | KillTargetGroup | 1 | TG10657: 62575 | WL41745 (-16538.1, -907.6, -10971.8) | 0 | challenge, 60s limit | Monstrosity Massacre: Defeat $(creature=62575) within the time limit |
| 2927 | ResourcePool | 6 |  |  | 0 | challenge | Rowsdower Round-Up: Kill Rowsdowers |
| 2928 | Script | 0 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | optional | Kings and Queens of the Hill: Complete the event without anyone in the group getting knocked off the edge |
| 2929 | TimedWin | 0 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | challenge, 30s limit | Friend of Crate: Don't allow any enemy creatures to destroy crates during the time limit |
| 2930 | ResourcePool | 10 |  |  | 0 | challenge | Damage Control: Prevent the Splorg from killing any other critter! |
| 2941 | KillEventObjectiveUnit | 1 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | challenge, 60s limit | Quick Reflexes: Defeat $(creature=62575) within the time limit |
| 2947 | Script | 0 |  |  | 0 | optional, 270s limit | Speedy Slaughterfest: Eliminate the Squirg within the time limit |
| 2951 | ResourcePool | 5 |  |  | 0 | challenge | Clean Sweep: Defeat each Squirg wave before the next wave arrives |
| 2952 | Script | 0 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | optional | Accelerated Eradication: Don't allow any Marauder to live longer than 25s |
| 2953 | Script | 5 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | challenge, 25s limit | Sixth Sense: As a group, don't get hit by more than 5 telegraphs during the time limit |
| 2954 | Script | 20 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | challenge | Kick 20 Marauders: Use $(spell=71680) to knock off 20 marauders |
| 2955 | Script | 40 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | challenge | Kick 40 Marauders: Use $(spell=71680) to knock off 40 marauders |
| 2956 | Script | 80 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | challenge | Kick 80 Marauders: Use $(spell=71680) to knock off 80 marauders |
| 2957 | Script | 0 |  | WL41756 (-28987.2, -895.8, -6882.5) | 0 | optional | Perfect Precision: Never miss with a $(spell=71680) |
| 3148 | TimedWin | 0 |  | WL45907 (-12211.2, -198.4, 5345.8) r60 | 0 | challenge, 30s limit | No Soup for Y'all: Deprive Slimy Feast of any food for 30s |
| 3149 | ResourcePool | 10 |  | WL45907 (-12211.2, -198.4, 5345.8) r60 | 0 | challenge | Binge Eating: Feed Slimy Feast 10 pieces of food without purging (no bomb) |
| 3150 | Script | 0 |  | WL45907 (-12211.2, -198.4, 5345.8) r60 | 0 | challenge, 15s limit | Purge: Make Slimy Feast purge by feeding him a Bomb in the next 15s |
| 3151 | Script | 0 |  | WL45907 (-12211.2, -198.4, 5345.8) r60 | 0 | optional, 180s limit | Fast Feast: Defeat Slimy Feast within 3 minutes |
| 3152 | Script | 0 |  | WL45907 (-12211.2, -198.4, 5345.8) r60 | 0 | optional | One of Each: Force Slimy Feast to have all 3 food buffs at once |
| 3198 | ResourcePool | 3 |  |  | 0 | challenge | Squirg Defuser: Interrupt Squirg Belchers before they can finish casting Squirg Onslaught |
| 3199 | Script | 0 |  |  | 0 | optional | Twinkle Toes: Avoid getting hit by Squirg Bombers' Squirg Burst! |
| 3200 | ResourcePool | 15 |  |  | 0 | challenge | Jump Jump: Jump to avoid each ground pound from Bubbles's Pulverize ability |
| 3205 | Script | 5 |  | WL45901 (-12737.1, -797.1, 1326.3) r10 | 0 | challenge | Coordination: As a group, get hit by less than five $m(creature=61469)! |
| 3206 | Script | 0 |  | WL45901 (-12737.1, -797.1, 1326.3) r10 | 0 | optional, 420s limit | Caffeinated: Defeat $(creature=61463) within the time limit |
| 3207 | Script | 75 |  | WL45901 (-12737.1, -797.1, 1326.3) r10 | 0 | optional | Make It Rain: Collect $m(creature=61637) from $(creature=61463) by stopping his anti-theft attempts |
| 3208 | Script | 5 |  | WL45901 (-12737.1, -797.1, 1326.3) r10 | 0 | challenge, 30s limit | Happy Feet: As a group, get hit by $(spell=71182) less than five times within the time limit |
| 3209 | Script | 0 |  | WL45901 (-12737.1, -797.1, 1326.3) r10 | 0 | challenge, 70s limit | Lightning Round!: Complete the obstacle course within the time limit! |
| 3210 | Script | 0 |  | WL45901 (-12737.1, -797.1, 1326.3) r10 | 0 | challenge, 15s limit | Out of Order: Defeat or deal 20% of $p(creature=61463) total health within the time limit |
| 3250 | Script | 1 |  |  | 0 | main | Initiate the Ultimate Protogames: Click on the Start Button to initiate the Ultimate Protogames |
| 3271 | Turnstile | 1 | TG7773 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3272 | Turnstile | 1 | TG7774 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3273 | Turnstile | 1 | TG7775 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3274 | Turnstile | 1 | TG7779 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3275 | Turnstile | 1 | TG7780 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3276 | Turnstile | 1 | TG7542 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3277 | Turnstile | 1 | TG7540 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3278 | Turnstile | 1 | TG7781 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3279 | Turnstile | 1 | TG7782 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3280 | Turnstile | 1 | TG7783 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 3281 | Turnstile | 1 | TG7784 |  | 0 | main | Go to the Next Event!: Teleport to the next event room |
| 4351 | ScriptWithoutMax | 0 |  |  | 0 | main |  |
| 4352 | ScriptWithoutMax | 0 |  |  | 0 | main |  |
| 4353 | ScriptWithoutMax | 0 |  |  | 0 | main |  |
| 4442 | KillClusterTargetGroup | 100 | TG12263 |  | 0 | challenge | Gilded Fowl: Power Plunge the Gilded Fowl to destroy it |
| 4524 | Script | 0 |  |  | 0 | optional | Splorg Stepper: Avoid getting hit by $(creature=62597)'s explosion! |
| 4535 | TalkTo | - | TG12376 | WL42236 (-12543.2, -775.7, -2762.1) | 0 | main |  |
| 4541 | TimedWin | 0 |  | WL46229 (-12430.7, -788.2, -6863.2) | 0 | optional, 45s limit | Extra Point: Score an extra point within the time limit! |
| 4561 | KillClusterTargetGroup | 1 | TG12390 |  | 0 | challenge | Hunt Ruffles |
| 4648 | ActivateTargetGroup | 0 | TG12478 | WL41759 (-20767.1, -945.5, -7028.1) | 0 | optional | [UP] w2980 - 014 - Disable the Alarm - Protogames |
| 4649 | ScriptWithoutCount | 0 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | optional, 5s limit | Welcome to the Thunderdome: Destroy a crate every 5 seconds during the storm |
| 4657 | KillTargetGroup | 1 | TG12528: 68949 | WL41759 (-20767.1, -945.5, -7028.1) | 0 | optional | Deputy |
| 4659 | Script | 10 |  |  | 0 | main | [DNT] Holder for the room number |
| 4660 | Script | 4 |  |  | 0 | main | [DNT] Boss 1 Medal Holder |
| 4661 | Script | 4 |  |  | 0 | main | [DNT] Boss 2 Medal Holder |
| 4662 | Script | 4 |  |  | 0 | main | [DNT] Boss 3 Medal Holder |
| 4669 | ActivateTargetGroup | 0 | TG12549 | WL41747 (-12737.4, -808.9, 1512.8) r7 | 0 | main | [UP] e2680 - 022 - Use Bev-O-Rage - Protogames |
| 4692 | KillTargetGroup | 1 | TG12577: 63312 | WL41745 (-16538.1, -907.6, -10971.8) | 0 | challenge, 30s limit | Quick Reflexes: Defeat the $(creature=63312) within the time limit |
| 4737 | Exterminate | 0 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | optional |  |
| 4738 | Exterminate | 0 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | optional |  |
| 4739 | Exterminate | 0 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | optional |  |
| 4740 | Exterminate | 0 |  | WL41745 (-16538.1, -907.6, -10971.8) | 0 | optional |  |
| 4741 | ParticipantsInTriggerVolume | 0 | TG8105: 53414, 53415 |  | 0 | main |  |
| 4742 | KillEventObjectiveUnit | 0 | TG10569 | WL49683 (-20711.7, -945.7, -6945.5) | 0 | optional |  |
| 4771 | KillTargetGroup | - | TG12871: 61775, 62218, 62242 |  | 0 | main |  |
| 4777 | KillTargetGroup | - | TG12876: 62451, 62452, 62468, 62469, 62470, 62471, 62472, 62473 ... |  | 0 | main |  |
| 5182 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the dungeon: Guide the rookie through the dungeon for extra rewards! |

## Encounters

The client has 600+ tagged spells here; the three bosses that end rooms are
tabulated below, the rest are in the appendix and the JSON.

### Hut-Hut (objective 2675)

- 61417, Group Prime, 2.4M HP (reference,
  https://web.archive.org/web/20150418094908/http://www.jabbithole.com/npcs/hut-hut-204-veteran).
- Football: players carry the Protostar Intern (61714/61715/61716) to an endzone
  (Player Endzone 61608, Boss Endzone 61935) while Team Evil linemen (61691) and
  special teams (63032/65694) interfere (derived creature names). Abilities Going
  All The Way, Swipe, Tackle, Celebration Dance (reference, [JH] page above).
- Objectives (derived): force a fumble within 30 s (2878), score without fumbling
  (2879), extra point (4541, 2880), shut out (2882), under 5 minutes (2884).
- Players respawn in the starter ring after a wipe (reference,
  https://wildstar.fandom.com/wiki/Patch_03/03/2015).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Swipe | 71107 | TD1081 (cone 20l 95deg) | cast 1.4s | dmg phys 2.5 | `e2675 - Hut-Hut - Auto-Attack #1 L2R` | derived |
| Swipe | 71108 | TD1081 (cone 20l 95deg) | cast 1.5s | dmg phys 2.5 | `e2675 - Hut-Hut - Auto-Attack #2 R2L` | derived |
| Tackle | 71240 | TD11641 (circle r20) | cast 1.5s | dmg phys 4, forced move, npc delay 2800ms | `e2675 - Hut-Hut - Tackle` | derived |
| Going All The Way | 71261 | TD11810 (cone 25l 125deg) |  | dmg phys DoT 2, Knockdown, MoveSpeed=0.5, ->s72695, ->s78035, ->s78036, ->s78037, ->s78038 | `e2675 - Hut-Hut - Line Charge Proxy` | derived |
| The Forward Pass | 71353 | TD11710 (circle r3.5) | chan 5s | forced move, ->s75811 | `e2675 - Hut-Hut - Football - Throw Ball` | derived |
| The Forward Pass | 71354 |   |  | forced move | `e2675 - Hut-Hut - Football - Move Ball` | derived |
| Remove Football | 71372 |   |  |  | `e2675 - Hut-Hut - Football -  Remove Action Bar` | derived |
| Protostar Intern | 71373 |   |  | Root, despawn | `e2675 - Hut-Hut - Football - Give Action Set` | derived |
| Protostar Intern | 71424 | TD11711 (circle r3.5) | cast 1.5s, chan 5s |  | `e2675 - Hut-Hut - Football - Aura` | derived |
| Moment of Opportunity | 71612 |   |  | Vulnerability 15s, proc | `e2675 - Hut-Hut - Touchdown Vulnerability` | derived |
| Celebration Dance | 71709 |   | cast 5s | dmg phys 0/0/0/0/0, ->s71710, npc delay 3000ms | `e2675 - Hut-Hut - Celebration Dance` | derived |
| Lowered Morale | 71710 |   |  |  | `e2675 - Hut-Hut - Debuff - Celebration Dance` | derived |
| Drop Intern | 71891 |   |  |  | `e2675 - Hut-Hut - Football -  Drop Football` | derived |
| Boss Touchdown Aura | 71929 | TD11824 (square 100w x 35l) |  | ->s72061 | `e2675 - Hut-Hut - Invis Unit Aura` | derived |
| Player Touchdown | 71962 | TD11837 (square 100w x 35l) | chan 180s |  | `e2675 - Hut-Hut - Invis Unit Aura` | derived |
| Boss Touchdown Score | 72061 |   |  |  | `e2675 - Hut-Hut - Invis Unit Aura` | derived |
| Self-Destruct | 72072 | TD11904+1 (square 10w x 60l x2) | cast 5s | dmg tech 2.5, despawn, scale | `e2675 - Hut-Hut - Self Destruct - Slow` | derived |
| Going All The Way | 72695 |   | chan 35s | absorb, proc | `e2675 - Hut-Hut - Absorb Shield ` | derived |
| Butterfingers | 72698 |   |  |  | `e2675 - Hut-Hut - Going All The Way - Absorb Shield - Stun` | derived |
| Fumble | 72699 |   | chan 60s |  | `e2675 - Hut-Hut - Hut Hut Drop Ball Signal` | derived |
| Moment of Opportunity | 72704 |   |  | Vulnerability 10s, proc | `e2675 - Hut-Hut - Team Member - Vulnerability` | derived |
| Fumble | 72705 |   | chan 60s |  | `e2675 - Hut-Hut - Team Member Drop Ball Signal` | derived |
| Fumble | 72746 |   | chan 180s | forced move | `e2675 - Hut-Hut - Fumble Random` | derived |
| Force Fumble | 72772 | TD12134+1 (circle r8 x2) | cast 2.5s | dmg phys DoT 0.75, proc | `e2675 - Hut-Hut - Special Teams - Force Fumble Aura` | derived |
| Self-Destruct | 72781 | TD12141+1 (square 10w x 30l x2) | cast 1.5s | dmg tech 2, despawn, scale, InterruptArmor=-1 | `e2675 - Hut-Hut - Self Destruct - Fast` | derived |
| Moment of Opportunity | 75107 |   |  | Vulnerability 3s, proc, ->s72781 | `e2675 - Hut-Hut - Special Teams Member - Vulnerability` | derived |
| Swipe | 75662 | TD13885 (cone 12l 85deg) | cast 1.4s | dmg phys 1.5 | `e2675 - Lineman - Auto-Attack #1 L2R` | derived |
| Swipe | 75663 | TD13885 (cone 12l 85deg) | cast 1.5s | dmg phys 1.5 | `e2675 - Lineman - Auto-Attack #2 R2L` | derived |
| Fatigue | 75664 |   |  | proc | `e2675 - Lineman - Health Threshold Debuff` | derived |
| Fatigue | 75667 |   |  | Snare 30s | `e2675 - Lineman - Health Threshold Debuff - Snare Root Heal` | derived |
| Pull to Location | 75724 |   | chan 2.5s | forced move, AbilityRestriction 1s | `e2675 - Hut-Hut - Extra Point Pull To Location Spell` | derived |
| Shock Wave | 75745 | TD13912+5 (circle r2 x2; ring 5-6 x2; ring 8-9 x2) |  | dmg phys 2.17/4.33, npc delay 1000ms | `e2675 - Lineman - Telegraph #1` | derived |
| Bionic Bash | 75746 | TD13908+3 (circle r3; cone 15l 23.5deg; cone 15l 22deg x2) | cast 5.5s | dmg phys 1.18/2, npc delay 1000ms, Knockback | `e2675 - Lineman - Telegraph #2` | derived |
| Teleport Players | 75807 |   | cast 1.5s |  | `e2675 - Hut-Hut - Teleport Players - Fluff` | derived |
| Carried the Intern | 75811 |   |  |  | `e2675 - Hut-Hut - Football - Carried Fluff` | derived |
| Strength In Numbers | 77618 | TD14441 (circle r25) |  | DmgDealtPhys=1.25, DmgDealtTech=1.25, DmgDealtMagic=1.25, DmgTakenPhys=0.25, DmgTakenTech=0.25, DmgTakenMagic=0.25 | `e2675 - Hut-Hut - Buff Aura` | derived |
| Absorb Fluff | 78039 |   |  |  | `e2675 - Hut-Hut - Absorb Fluff` | derived |
| Invulnerability | 78647 |   |  |  | `e2675 - Hut-Hut - Generic Infinite Invulnerability` | derived |
| Visiting Team | 79294 |   |  | Disable 3s | `Visiting Team - e2657 - Hut-Hut - Ultimate Protogames` | derived |
| [DNT] Hut-Hut Sleeping | 79631 |   |  |  | `Hut-Hut Sleeping - Not In Combat` | derived |

### Bev-O-Rage (objective 2680)

- 61463, Group Prime, about 2.5M HP; Carbonated Destruction, Stir, Shake (reference,
  https://web.archive.org/web/20150320062547/http://www.jabbithole.com:80/npcs/bev-o-rage-177-veteran).
- Helpers (derived): Spark 61469, Coin 61637, Barrel 61567, Drink 62719, Pool
  61764 (hazard jump squares), Carbonated unit 68061; the Vend-a-tron is activated
  first (objective 4669).
- Reboot kicks players into a "Gauntlet" of sparks (reference,
  https://wildstar.fandom.com/wiki/Patch_03/17/2015); objectives: collect 75 coins by
  stopping his anti-theft attempts (3207), fewer than 5 Spark hits (3205),
  obstacle course within 70 s (3209), 20% of his health within 15 s (3210), kill
  within 420 s (3206) (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Straight Spark | 71109 | TD11560 (square 2w x 7.5l) | cast 1s | dmg tech 1.7, forced move, despawn, ->s71291, ->s76223 | `e2680 - Vending Machine - Straight Spark - Base` | derived |
| Spark | 71110 | TD11560 (square 2w x 7.5l) | cast 2s | dmg tech 1.7, ->s71291, ->s76223 | `e2680 - Vending Machine - Spark - Base` | derived |
| Lazer Spark | 71111 | TD11562 (shape6 [20.0, 0.3, 1.2, 0.0]) | cast 1s | dmg tech 1.7, ->s71291 | `e2680 - Vending Machine - Lazer Spark - Base` | derived |
| Tri Burst | 71182 | TD11579+2 (cone 7.5l 60deg x3) | cast 1.5s | dmg tech 2.25, ->s71291, ->s76833 | `e2680 - Vending Machine - Tri Burst - Base` | derived |
| Stir | 71196 |   | cast 0.866s | dmg phys 3.5, ->s71291 | `e2680 - Vending Machine - Auto-Attack - Stir - Base` | derived |
| Shake | 71197 |   | cast 0.833s | dmg phys 3.5, ->s71291 | `e2680 - Vending Machine - Auto-Attack - Shake - Base` | derived |
| Barrel Roll | 71221 |   | cast 1.75s | ->s71224 | `e2680 - Vending Machine - Barrel Roll - Base` | derived |
| Pull | 71224 |   |  | forced move | `e2680 - Vending Machine - Pull - Base` | derived |
| Barrel Roll | 71227 | TD11632 (shape6 [10.0, 10.0, 5.0, 0.0]) |  | dmg phys 1, Knockback | `e2680 - Vending Machine - Barrel Roll - Barrel` | derived |
| Pull | 71232 |   |  | forced move, ->s77469, AbilityRestriction 6s | `e2680 - Vending Machine - Pull - Pull to Barrel Start` | derived |
| Activate | 71233 |   |  | ->s40530, ->s76964, npc delay 3500ms | `e2680 - Activate Vending Machine - Base` | derived |
| Pull | 71234 |   |  | forced move, MoveSpeed=0, scale | `e2680 - Vending Machine - Pull - Pull to Giant Start` | derived |
| Dance Floor | 71235 |   |  |  | `e2680 - Vending Machine - Dance Floor - Signal` | derived |
| Moment of Opportunity | 71285 |   | cd 3s | Vulnerability 4s, proc, ->s71286 | `e2680 - Vending Machine - MoO - Base` | derived |
| Loose Change | 71286 |   | chan 4.001s |  | `e2680 - Vending Machine - Loose Change - Base` | derived |
| Knock Random | 71287 |   |  | forced move, despawn | `e2680 - Vending Machine - Knock Random - Coins - Base` | derived |
| Coin Pickup Aura | 71288 | TD11645 (circle r2.5) | cast 1s | ->s71290 | `e2680 - Vending Machine - Coin Pickup Aura - Base` | derived |
| Pocketful of Quarters | 71289 |   |  | DmgDealtPhys=0.03, DmgDealtTech=0.03, DmgDealtMagic=0.03, prop162=0.03 | `e2680 - Vending Machine - Pocketful of Quarters` | derived |
| Coin Pickup Aura | 71290 |   |  | despawn | `e2680 - Vending Machine - Coin Pickup Aura - Signal and Despawn` | derived |
| Pocketful of Quarters | 71291 |   |  |  | `e2680 - Vending Machine - Pocketful of Quarters - Buff Removal` | derived |
| Drink | 71294 |   | cast 4s |  | `e2680 - Vending Machine - Drink - Base` | derived |
| Protostar Pop | 71300 |   |  | ->s79325 | `e2680 - Vending Machine - Protostar Pop - Base` | derived |
| Draken Drink | 71301 |   |  | DmgDealtPhys=4, DmgDealtTech=4, DmgDealtMagic=4 | `e2680 - Vending Machine - Draken Drink - Base` | derived |
| Granok  Gutcrusher | 71302 |   |  | DmgTakenPhys=0.8, DmgTakenTech=0.8, DmgTakenMagic=0.8 | `e2680 - Vending Machine - Granok Gutcrusher - Base` | derived |
| Aurin Amber | 71307 |   |  | prop7=225000, prop163=6 | `e2680 - Vending Machine - Aurin Amber - Base` | derived |
| Chua Celerity | 71317 |   |  | ->s79324 | `e2680 - Vending Machine - Chua Celerity - Base` | derived |
| Moment of Opportunity | 71319 |   |  | Vulnerability 4s, proc | `e2680 - Vending Machine - Drink - MoO - Throw Drink` | derived |
| Drink | 71320 | TD14885 (circle r2.5) | cast 1s | ->s71334 | `e2680 - Vending Machine - Drink - Drink Pickup Aura - Protostar Pop` | derived |
| Drink | 71321 | TD14885 (circle r2.5) | cast 1s | ->s71334 | `e2680 - Vending Machine - Drink - Drink Pickup Aura - Draken Drink` | derived |
| Drink | 71322 | TD14885 (circle r2.5) | cast 1s | ->s71334 | `e2680 - Vending Machine - Drink - Drink Pickup Aura - Granok Gutcrusher` | derived |
| Drink | 71323 | TD14885 (circle r2.5) | cast 1s | ->s71334 | `e2680 - Vending Machine - Drink - Drink Pickup Aura - Aurin Amber` | derived |
| Drink | 71324 | TD14885 (circle r2.5) | cast 1s | ->s71334 | `e2680 - Vending Machine - Drink - Drink Pickup Aura - Chua Celerity` | derived |
| Drink | 71334 |   |  | despawn | `e2680 - Vending Machine - Drink - Despawn Caster` | derived |
| Beverage Barrage | 71512 |   | chan 180s | ->s71615 | `e2680 - Vending Machine - Beverage Barrage - Base` | derived |
| Beverage Barrage | 71515 | TD11725 (square 5w x 9l) | cast 0.25s | dmg phys 1 | `e2680 - Vending Machine - Beverage Barrage - Damage TAE` | derived |
| Acidic Residue | 71527 | TD11731 (square 5w x 9l) | chan 6.5s | dmg tech 1.5 | `e2680 - Vending Machine - Acidic Residue - Base` | derived |
| Beverage Barrage | 71615 |   |  | ->s71515, ->s71527 | `e2680 - Vending Machine - Beverage Barrage - Random Target Selection` | derived |
| Cheater Cheater | 72389 |   |  | forced move, teleport WL41747 | `e2680 - Vending Machine - Cheater Cheater - Base` | derived |
| Steam Blast | 72390 | TD11993 (square 2w x 15l) |  | forced move, MoveSpeed=1.75, ->s77469 | `e2680 - Vending Machine - Steam Blast - Base` | derived |
| Boost | 75018 | TD13669 (square 3.5w x 3.5l) |  | ->s76965 | `e2680 - Vending Machine - Boost - Base` | derived |
| Anti-Theft Protection Shield | 75064 |   | cast 75s | DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0, prop46=0, ->s39284 | `e2680 - Vending Machine - Anti-Theft Protection Shield - Defense Buff` | derived |
| [HIDDEN] Remove Defense Buff | 75065 |   |  |  | `e2680 - Vending Machine - Remove Defense Buff - BEAX` | derived |
| Carbonated | 75110 |   |  | proc | `e2680 - Vending Machine - Carbonated - Base` | derived |
| Carbonated | 75114 | TD13694 (circle r1) | cast 1s | dmg tech 2 | `e2680 - Vending Machine - Carbonated - PBAE` | derived |
| Carbonated | 75135 |   |  | Stun 10s | `e2680 - Vending Machine - Carbonated - Stun` | derived |
| [HIDDEN] Carbonated | 75136 |   |  | ->s75110 | `e2680 - Vending Machine - Carbonated - Find Random Target` | derived |
| [HIDDEN] Carbonated | 75137 |   |  |  | `e2680 - Vending Machine - Carbonated - Force Remove` | derived |
| Barrel Roll | 75172 | TD13696 (rect 40w x 60l) |  | dmg phys DoT 5 | `e2680 - Vending Machine - Barrel Roll - Death Aura` | derived |
| [HIDDEN] Despawn Spark | 76223 |   |  | despawn | `e2680 - Vending Machine - Despawn Spark - Base` | derived |
| Tri Burst | 76833 |   |  |  | `e2680 - Vending Machine - Tri Burst - Miss Check Proxy` | derived |
| Carbonated | 76844 |   |  |  | `e2680 - Vending Machine - Carbonated - Points Signal Proxy` | derived |
| Spark | 76847 |   |  |  | `e2680 - Vending Machine - Spark - Target Hit Fluff` | derived |
| Boost | 76924 |   |  | forced move | `e2680 - Vending Machine - Boost - Shove Player` | derived |
| [HIDDEN] Interrupt Armor | 76948 |   |  |  | `e2680 - Vending Machine - Interrupt Armor - Base` | derived |
| Activate | 76964 |   |  |  | `e2680 - Vending Machine - Activate - PBAE Points Proxy` | derived |
| [HIDDEN] Boost | 76965 |   |  |  | `e2680 - Vending Machine - Boost - Boosted` | derived |
| Carbonated | 76971 |   |  |  | `e2680 - Vending Machine - Carbonated - GTAE Setup Proxy` | derived |
| Spark Immunity | 77403 |   |  |  | `e2680 - Vending Machine - Spark Immunity - Base` | derived |
| Spark Immunity | 77469 |   |  |  | `e2680 - Vending Machine - Spark Immunity - Base` | derived |
| Reboot | 79319 |   |  | ->s71221, npc delay 1500ms | `e2680 - Vending Machine - Reboot - Base - BEAX` | derived |
| Carbonated Destruction | 79320 | TD14884 (circle r50) | cast 10s | dmg tech 0, InterruptArmor=0, interrupt armor, absorb, proc, prop46=0 | `e2680 - Vending Machine - Carbonated Destruction - BEAX` | derived |
| Carbonated Destruction | 79322 |   |  | dmg tech DoT 0 | `e2680 - Vending Machine - Carbonated Destruction - DoT - BEAX` | derived |
| DNT - Fluff Drink Lockout | 79327 |   |  |  | `DNT - [UP] e2680 - Vending Machine - Fluff Drink Lockout - BEAX` | derived |
| Moment of Opportunity | 79329 |   | cd 5s | Vulnerability 2s, proc | `e2680 - Vending Machine - Carbonated Destruction - MoO - BEAX` | derived |

### Slimy Feast (objective 2671)

- 61468, Group Prime, 2.5M HP; Acid Reflux, Heat Wave, Radioactive Waste, Devour,
  Loftite Lift, Sputter, Splattered Parts, Gastric Rupture (reference,
  https://web.archive.org/web/20150417024727/http://www.jabbithole.com/npcs/slimy-feast-182-veteran).
- Feed or deny him food; a bomb makes him purge; three food buffs (derived
  objectives 3148-3152).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Swing | 71105 |   |  | dmg phys 2 | `Slimy Feast - Auto-Attack #1` | derived |
| Swipe | 71106 |   |  | dmg phys 2 | `Slimy Feast - Auto-Attack #2` | derived |
| Food Aura | 71122 | TD11563 (circle r2) | cast 5s | ->s71124 | `Slimy Feast - Food Aura` | derived |
| Food Pickup | 71124 |   |  | forced move, teleport WL45907, despawn, scale | `Slimy Feast - Food Pickup` | derived |
| Slimy Feast Growth | 71130 |   |  | scale | `Slimy Feast - Slimy Feast Growth` | derived |
| Loftite Buff | 71189 |   |  | ->s72468 | `Slimy Feast - Loftite Buff` | derived |
| Accelerite Buff | 71190 |   |  |  | `Slimy Feast - Accelerite Buff` | derived |
| Radioactive Buff | 71191 |   |  | ->s71228, ->s72523 | `Slimy Feast - Radioactive Buff` | derived |
| Explosive Buff | 71192 |   |  | ->s79343 | `Slimy Feast - Explosive Buff` | derived |
| Bomb | 71193 |   |  |  | `Slimy Feast - Bomb` | derived |
| Hangry | 71194 |   |  | DmgDealtPhys=0.25, DmgDealtTech=0.25, DmgDealtMagic=0.25 | `Slimy Feast - Hangry Buff` | derived |
| Hungry | 71195 |   |  |  | `Slimy Feast - Hungry` | derived |
| Satiated | 71206 |   |  |  | `Slimy Feast - Satiated` | derived |
| Knock Random | 71209 |   |  | ->s72726 | `Slimy Feast - Knock Random - Selection` | derived |
| Loftite Lift | 71222 |   |  | dmg magic DoT 0.6, ->s79400, Disable 15s | `Slimy Feast - Loftite Lift - Primary` | derived |
| Loftite Lift | 71223 |   |  | prop134=-1, prop130=8 | `Slimy Feast - Loftite Lift - Proxy` | derived |
| Accelerite Dash | 71226 | TD11628+3 (rect 3w x 21l; rect 3w x 7l x3) | cast 0.3s | dmg phys 2, forced move | `Slimy Feast - Accelerite Dash` | derived |
| Radioactive Waste | 71228 | TD11633 (circle r5) |  | dmg magic DoT 1.5 | `Slimy Feast - Radioactive Waste` | derived |
| Fiery Waves | 71318 | TD11655+6 (circle r10; ring 10-15; ring 15-20; ring 20-25; ring 25-30; ring 30-35; ring 35-40) |  | dmg magic 2 | `Slimy Feast - Fiery Waves` | derived |
| Buff Detected | 71347 |   | cast 1s | MoveSpeed=1.5 | `Slimy Feast - Buff Detected` | derived |
| Run To Buff | 71348 |   |  |  | `Slimy Feast - Run To Buff` | derived |
| Devour | 71350 |   | cast 7s | dmg phys 0.85/2, forced move, ->s72501, Knockdown 3s, ->s79467 | `Slimy Feast - Devour Player` | derived |
| Heat Wave | 72318 | TD11976 (cone 8l 90deg) |  | dmg magic DoT 2 | `Slimy Feast - Heat Wave - Damage Aura - BEAX` | derived |
| Heat Wave - Force Move | 72319 |   |  | forced move | `Slimy Feast - Heat Wave - Force Move` | derived |
| Heat Wave | 72332 | TD11976 (cone 8l 90deg) | chan 10s | dmg magic DoT 2 | `Slimy Feast - Heat Wave - 2` | derived |
| Heat Wave | 72333 | TD11976 (cone 8l 90deg) | chan 10s | dmg magic DoT 2 | `Slimy Feast - Heat Wave - 3` | derived |
| Heat Wave | 72334 | TD11976 (cone 8l 90deg) | chan 10s | dmg magic DoT 2 | `Slimy Feast - Heat Wave - 4` | derived |
| Moment of Opportunity | 72392 |   |  | Vulnerability 10s, proc, ->s71193 | `Slimy Feast -  MoO - 10s` | derived |
| Splattered Parts | 72396 | TD11994 (circle r2.5) | cast 0.75s | ->s72397, despawn | `Slimy Feast - Splattered Parts` | derived |
| Splattered Parts | 72397 | TD11995 (circle r2.5) |  | dmg phys 3 | `Slimy Feast - Splattered Parts - Damage Proxy` | derived |
| Splattered Parts | 72414 |   |  | ->s72415 | `Slimy Feast - Splattered Parts - Target Selection` | derived |
| Splattered Parts | 72415 | TD11994 (circle r2.5) | cast 0.75s | ->s72397 | `Slimy Feast - Splattered Parts - PPAE for Player` | derived |
| Loftite Lift | 72450 | TD11627+4 (square 1.5w x 1.5l x4; circle r200) |  | ->s71222 | `Slimy Feast - Loftite Lift - Base - Target Multiple - BEAX` | derived |
| Loftite Lift | 72451 | TD14903 (circle r2) |  | forced move | `Slimy Feast - Loftite Lift - Knock Clear` | derived |
| Loftite Lift | 72468 | TD11627+4 (square 1.5w x 1.5l x4; circle r200) |  | ->s71222 | `Slimy Feast - Loftite Lift - Single Proxy` | derived |
| Stomach Spew | 72469 |   |  | ->s79343 | `Slimy Feast - Explosion - Stomach Spew` | derived |
| Heat Wave | 72475 |   | chan 10s | ->s72496, ->s72498 | `Slimy Feast - Heat Wave` | derived |
| Heat Wave | 72492 | TD11976 (cone 8l 90deg) |  | dmg magic DoT 2 | `DEP - [UP] Slimy Feast - Heat Wave - Damage Aura - BEAX` | derived |
| Heat Wave | 72493 | TD11976 (cone 8l 90deg) | chan 10s | dmg magic DoT 2 | `Slimy Feast - Heat Wave - 2a` | derived |
| Heat Wave | 72494 | TD11976 (cone 8l 90deg) | chan 10s | dmg magic DoT 2 | `Slimy Feast - Heat Wave - 3a` | derived |
| Heat Wave | 72495 | TD11976 (cone 8l 90deg) | chan 10s | dmg magic DoT 2 | `Slimy Feast - Heat Wave - 4a` | derived |
| Heat Wave | 72496 |   | chan 10s | ->s72492, ->s72493, ->s72494, ->s72495 | `Slimy Feast - Heat Wave - Proxy Sets` | derived |
| Devour | 72501 |   |  | Disable | `Slimy Feast - Devour Player - Disable` | derived |
| Devour - Remove Disable | 72502 |   |  |  | `Slimy Feast - Devour Player - Remove Disable` | derived |
| Acid Reflux | 72522 |   |  | ->s72523 | `Slimy Feast - Acid Reflux` | derived |
| Acid Reflux | 72523 | TD12037 (circle r3) | cast 0.3s | ->s72524, forced move | `Slimy Feast - Acid Reflux - Proxy - Random Position - BEAX` | derived |
| Acid Reflux | 72524 | TD12038 (circle r3) |  | dmg phys 2, summon c62802 | `Slimy Feast - Acid Reflux - AE Proxy` | derived |
| Acid Reflux | 72525 | TD12037 (circle r3) | cast 0.3s | ->s72524 | `Slimy Feast - Acid Reflux - Proxy 2` | derived |
| Acid Reflux | 72526 | TD12037 (circle r3) | cast 0.3s | ->s72524 | `Slimy Feast - Acid Reflux - Proxy 3` | derived |
| Burrow | 72531 |   |  |  | `Slimy Feast - Burrow` | derived |
| Acidic Trail | 72532 | TD12040 (circle r2) |  | dmg magic DoT 1.5, despawn | `Slimy Feast - Acidic Trail - Proxy` | derived |
| Acidic Trail | 72533 |   |  | ->s75787, despawn | `Slimy Feast - Acidic Trail - Buff` | derived |
| Knock To | 72726 |   |  | forced move | `Slimy Feast - Knock To` | derived |
| PBAE: Add Food Fac | 72727 |   |  |  | `Slimy Feast - Add Food Fac` | derived |
| Swing | 72952 |   |  | dmg phys 2 | `e2674 - Fire Wave - Dracus - Auto-Attack #1` | derived |
| Swipe | 72953 |   |  | dmg phys 2 | `e2674 - Fire Wave - Dracus - Auto-Attack #2` | derived |
| Ichor Nipped | 72954 | TD8524+1 (cone 9l 150deg; rect 5w x 10l) | cast 5s | dmg phys 1.22/1.35/1.48/2.19, npc delay 1500ms | `e2674 - Fire Wave - Dracus - Telegraph #1` | derived |
| Whirling Sludge | 72955 | TD8232+1 (circle r13 x2) | cast 5s | dmg phys 0.59, forced move, npc delay 1200ms | `e2674 - Fire Wave - Dracus - Telegraph #2` | derived |
| Gastric Rupture | 74681 | TD13506 (circle r100) | cast 7s | dmg phys 8, ->s74694, ->s71130, ->s72392 | `Slimy Feast - Gastric Rupture` | derived |
| Gastric Rupture - Fluff | 74694 |   |  |  | `Slimy Feast - Gastric Rupture - Fluff` | derived |
| Acidic Trail - Signal | 75787 |   |  |  | `Slimy Feast - Acidic Trail - Proxy - Signal` | derived |
| Sputter | 77465 | TD14382 (circle r60) |  | ->s77466 | `Slimy Feast - Sputter - Target - X3 - BEAX` | derived |
| Sputter | 77466 | TD14383+4 (circle r3; cone 8l 90deg x4) | cast 1.5s | ->s77467 | `Slimy Feast - Sputter - Missile - BEAX` | derived |
| Sputter | 77467 | TD14383+4 (circle r3; cone 8l 90deg x4) |  | dmg magic 3 | `Slimy Feast - Sputter - Damage - BEAX` | derived |
| Sputter | 77471 |   |  | ->s79343 | `Slimy Feast - Sputter - Base - BEAX` | derived |
| Sputter | 79343 | TD14382 (circle r60) |  | ->s77466 | `DNT - [UP] Slimy Feast - Sputter - Target - Single - BEAX` | derived |
| Loftite Lift | 79400 | TD14903 (circle r2) |  | ->s72451 | `DNT - [UP] Slimy Feast - Loftite Lift - Knock Clear Aura - BEAX` | derived |
| Really Hangry | 79467 |   |  | DmgDealtPhys=0.2, DmgDealtTech=0.2, DmgDealtMagic=0.2 | `Slimy Feast - Really Hangry Buff - Permanent - BEAX` | derived |
| Loftite Lift | 79479 |   |  | forced move, prop130=0.01 | `DNT - [UP] Slimy Feast - Loftite Lift - Gravity - BEAX` | derived |

### Other rooms

- **Elemental Master** (63319 and four disguises 67340-67343): six waves of fire,
  water, earth and air creatures (62451-62473) from four beacons (62308-62311,
  carried as Porta-Beacons 62274/62453/62560/62561), then the master (derived);
  1.3M HP and 15 abilities (reference,
  https://web.archive.org/web/20150418095237/http://www.jabbithole.com/npcs/elemental-master-162-veteran).
- **The Prototentiary**: hack the gate console, avoid Detector Drones (68273),
  Spotlights (62329), Girrok traps (62325), Laser Doors (62328), a Sniper (62320);
  kill the Gatekeeper and the Warden; free interns at the cage console (derived).
- **Lost and Found**: 80 crates (62548), Mondo's Crate (62549), Lightning Rods and
  Volatile Gas (70030/70031), Mondo's Monstrosity 1.37M HP (reference,
  https://web.archive.org/web/20150417032313/http://www.jabbithole.com/npcs/mondos-monstrosity-164-veteran).
- **Squirgnasium**: Squirg Belchers (interrupt Squirg Onslaught), Squirg Bombers,
  Bubbles 1.43M HP with Pulverize (jump each ground pound) (reference,
  https://web.archive.org/web/20150416193105/http://www.jabbithole.com/npcs/bubbles-169-veteran).
- **H.M.S. Phineas**: Cosmic Kick Grimvoid marauders (61822, 62266, 62267, 62270)
  and asteroids (62081) off the ship (derived).
- **Destruct-O-Derby**: three tanks (62542, 62543, 62546) and the Incinerator
  (derived); "Going Green" timer extended by 30 s (reference,
  https://wildstar.fandom.com/wiki/Patch_02/10/2015).
- **Proto-Plunge / Pest Control**: Power Plunge on Cubigs (61775), Cuboars (62218),
  Flying Cubigs (62242); jabbits; Ruffles 3.42M HP (reference,
  https://web.archive.org/web/20150417025510/http://www.jabbithole.com/npcs/ruffles-181-veteran).

**Implementation (F3, guess).** A map script for world 2980 that picks the random
rooms at instance creation, teleports the group between room islands
(Turnstile objectives), and runs one room script at a time; scoring adds each
room's points (shown for 5 s, reference
https://wildstar.fandom.com/wiki/Patch_02/10/2015).

## Trash

Each room has its own wave creatures (listed above and in the creature table);
there is no conventional trash path.

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 61417 | Hut-Hut | `[UP] e2675 - Hut-Hut - Gorganoth Boss` | 50 | Group Prime | 20 (Tank) | 1322 |
| 61463 | Bev-O-Rage | `[UP] e2680 - Bev-O-Rage - Boss` | 50 | Group Prime | 17 (Vehicle) | 219 |
| 61468 | Slimy Feast | `[UP] Slimy Feast - Hangry Hangry Dracus` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 61469 | Spark | `[UP] e2680 - Vending Machine - Spark Invis Unit` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 61553 | Bev-O-Rage | `[UP] e2680 - Vending Machine - Center Invis Unit` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 61567 | Barrel | `[UP] e2680 - Vending Machine - Barrel Invis Unit` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 61637 | Coin | `[UP] e2680 - Vending Machine - Coin Invis Unit` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 61764 | Pool | `[UP] e2680 - Vending Machine - Hazard Jump Square Invis Unit` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 62324 | Warden | `[UP] e2678 - Sneaky Prison - Warden` | 50 | Group Prime | 2 (Bruiser) | 1322 |
| 62428 | Gatekeeper | `[UP] e2678 - Sneaky Prison - Gatekeeper` | 50 | Group Prime | 2 (Bruiser) | 1322 |
| 62575 | Mondo's Monstrosity | `[UP] e2673 - Crate Destruction - Miniboss` | 50 | Group Prime | 1 (Bruiser) | 1322 |
| 62719 | Drink | `[UP] e2680 - Vending Machine - Drink Invis Unit` | 50 | Group Prime | 17 (Vehicle) | 1322 |
| 68061 | Bev-O-Rage | `[UP] e2680 - Vending Machine - Bev-O-Rage - Carbonated Invis Unit` | 50 | Group Prime | 17 (Vehicle) | 1322 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 62010 | Bubbles | `[UP] Squirg Holdout - Bubbles - Squirg Gorganoth` | 50 | Group Superior | 1 (Bruiser) | 1322 |
| 62674 | Runaway Veggie | `[UP] Critter - Runaway Carrot -  Runaway Veggie` | 50 | Group Superior | 20 (Tank) | 988 |
| 62902 | Incinerator | `[UP] e2676 - Tank Destruction Room - Turret` | 50 | Group Superior | 17 (Vehicle) | 219 |
| 63032 | Team Evil Special Teams | `[UP] e2675 - Hut-Hut - NPC Player - Team Evil Special Teams` | 50 | Group Superior | 20 (Tank) | 1322 |
| 63319 | Elemental Master | `[UP] e2674 - Mixed Wave - Miniboss` | 50 | Group Superior | 17 (Vehicle) | 1322 |
| 65694 | Team Evil Special Teams | `[UP] e2675 - Hut-Hut - NPC Player - Team Evil Special Teams - Interrupt Unit` | 50 | Group Superior | 20 (Tank) | 1322 |
| 65794 | Ruffles | `[UP] Critter - Rampant Ravenok - Ruffles` | 50 | Group Superior | 1 (Bruiser) | 1322 |
| 67340 | Elemental Master | `[UP] e2674 - Mixed Wave - Miniboss - Fire Disguise` | 50 | Group Superior | 17 (Vehicle) | 1322 |
| 67341 | Elemental Master | `[UP] e2674 - Mixed Wave - Miniboss - Water Disguise` | 50 | Group Superior | 17 (Vehicle) | 1322 |
| 67342 | Elemental Master | `[UP] e2674 - Mixed Wave - Miniboss - Air Disguise` | 50 | Group Superior | 17 (Vehicle) | 1322 |
| 67343 | Elemental Master | `[UP] e2674 - Mixed Wave - Miniboss - Earth Disguise` | 50 | Group Superior | 17 (Vehicle) | 1322 |
| 68213 | Fluffy | `[UP] Critter - Ravenok Mount - Fluffy - BEAX` | 50 | Group Superior | 1 (Bruiser) | 219 |
| 68240 | Fuzzball | `[UP] Critter - Ravenok Mount - Fuzzball - BEAX` | 50 | Group Superior | 1 (Bruiser) | 219 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 53414 | Awakened Warrior | `Awakened Warrior - Draken Burial Hazard - Malgrave Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 218 |
| 53415 | Awakened Warrior | `Awakened Warrior - Draken Burial Hazard - Malgrave Adventure` | 50 | Group Minion | 20 (Tank) | 218 |
| 61691 | Team Evil Lineman{p:Team Evil Linemen} | `[UP] e2675 - Hut-Hut - NPC Player - Lineman` | 50 | Group Grunt | 20 (Tank) | 1322 |
| 61775 | Cubig | `[UP] Divekick - Cubig` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 61992 | Squirg Zombie | `[UP] Squirg Holdout - Squirg Zombie - Human Male` | 50 | Group Fodder | 10 (MeleeDPS) | 1322 |
| 61993 | Squirg Zombie | `[UP] Squirg Holdout - Squirg Zombie - Human Female` | 50 | Group Fodder | 10 (MeleeDPS) | 1322 |
| 62011 | Squirg Belcher | `[UP] Squirg Holdout - Squirg Belcher - Skug Queen` | 50 | Group Grunt | 1 (Bruiser) | 1322 |
| 62038 | Squirg Herder | `[UP] Squirg Holdout - Squirg Herder` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 62081 | Asteroid | `[UP] e2677 - Super Smash - Asteroid` | 1 | Group Challenger | 2 (Bruiser) | 1322 |
| 62082 | Space Debris | `[UP] e2677 - Super Smash - Asteroid - Invis Center Unit` | 50 | Group Challenger | 2 (Bruiser) | 1322 |
| 62218 | Cuboar | `[UP] Divekick - Cuboar` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 62219 | Blue Spikehorde | `[UP] Divekick - Blue Spikehorde` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 62220 | Green Spikehorde | `[UP] Divekick - Green Spikehorde` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 62242 | Flying Cubig | `[UP] Divekick - Flying Cubig` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 62266 | Grimvoid Sharpshooter | `[UP] e2677 - Marauder - Medium` | 50 | Group Fodder | 1 (Bruiser) | 1322 |
| 62267 | Grimvoid Heavy | `[UP] e2677 - Marauder - Heavy` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 62270 | Grimvoid Subjugator | `[UP] e2677 - Marauder - CC` | 50 | Group Fodder | 1 (Bruiser) | 1322 |
| 62320 | Sniper | `[UP] e2678 - Sneaky Prison - Sniper` | 50 | Group Challenger | 14 (RangedDPS) | 219 |
| 62321 | Heavy Guard | `[UP] e2678 - Sneaky Prison - Heavy Guard` | 50 | Group Challenger | 2 (Bruiser) | 1322 |
| 62322 | Overwatch Guard | `[UP] e2678 - Sneaky Prison - Overwatch Guard` | 50 | Group Challenger | 2 (Bruiser) | 1322 |
| 62323 | Chomper | `[UP] e2678 - Sneaky Prison - Guard Dog` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 62333 | Water Cyclone | `[UP] Divekick - Water Cyclone` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 62371 | Squirg Bomber | `[UP] Squirg Holdout - Squirg Bomber - Squirg` | 50 | Group Fodder | 1 (Bruiser) | 1322 |
| 62451 | Smoldering Stumpkin | `[UP] e2674 - Fire Wave - Stumpkin` | 50 | Group Minion | 1 (Bruiser) | 1322 |
| 62452 | Flammable Dracus | `[UP] e2674 - Fire Wave - Dracus` | 50 | Group Grunt | 1 (Bruiser) | 1322 |
| 62466 | Host Unit | `[UP] e2674 - Terminite Holdout - Invis Center Unit` | 50 | Group Challenger | 2 (Bruiser) | 1322 |
| 62468 | Icey Hordling | `[UP] e2674 - Water Wave - Spikehorde` | 50 | Group Minion | 20 (Tank) | 1322 |
| 62469 | Tundra Packmember | `[UP] e2674 - Water Wave - Dagun` | 50 | Group Grunt | 10 (MeleeDPS) | 1322 |
| 62470 | Muddy Rockhorde | `[UP] e2674 - Earth Wave - Rockhorde` | 50 | Group Minion | 10 (MeleeDPS) | 1322 |
| 62471 | Earthen Arachnid | `[UP] e2674 - Earth Wave - Spider` | 50 | Group Grunt | 11 (MeleeDPS) | 1322 |
| 62472 | Frenzied Gale | `[UP] e2674 - Air Wave - Elemental` | 50 | Group Grunt | 14 (RangedDPS) | 1322 |
| 62473 | Storm Raptor | `[UP] e2674 - Air Wave - Vulcarrion` | 50 | Group Minion | 1 (Bruiser) | 1322 |
| 62541 | Host Unit | `[UP] e2676 - Tank Destruction - Invis Center Unit` | 50 | Group Challenger | 2 (Bruiser) | 1322 |
| 62542 | Busted Red Tank | `[UP] e2676 - Tank Destruction - Busted Red Tank` | 50 | Group Grunt | 1 (Bruiser) | 219 |
| 62543 | Wrecked Blue Tank | `[UP] e2676 - Tank Destruction - Wrecked Blue Tank` | 50 | Group Grunt | 1 (Bruiser) | 219 |
| 62546 | Malfunctioning Yellow Tank | `[UP] e2676 - Tank Destruction - Malfunctioning Yellow Tank` | 50 | Group Grunt | 1 (Bruiser) | 219 |
| 62576 | Stray Swarmling | `[UP] e2673 - Crate Destruction - Stray Swarmling` | 50 | Group Fodder | 1 (Bruiser) | 1322 |
| 62581 | Lost Intern | `[UP] e2673 - Crate Destruction - Lost Intern` | 50 | Group Fodder | 10 (MeleeDPS) | 1329 |
| 62595 | Jabbit | `[UP] Critter - Jabbit` | 50 | Group Fodder | 3 (Commander) | 988 |
| 62597 | Explosive Splorg{p:Explosive Splorg} | `[UP] Critter - Splorg` | 50 | Group Fodder | 10 (MeleeDPS) | 988 |
| 62598 | Rowsdower | `[UP] Critter - Rowsdower` | 50 | Group Challenger | 3 (Commander) | 988 |
| 62676 | Anomaly | `[UP] e2673 - Crate Destruction - Anomaly` | 50 | Group Challenger | 1 (Bruiser) | 1330 |
| 62802 | Acid Reflux | `[UP] Slimy Feast - Acid Reflux` | 50 | Group Fodder | 1 (Bruiser) | 1322 |
| 62854 | Barricade | `[UP] e2678 - Sneaky Prison - Barricade` | 50 | Group Fodder | 1 (Bruiser) | 1322 |
| 62957 | Holo Prison | `[UP] e2678 - Sneaky Prison - Holo Prison` | 50 | Group Fodder | 1 (Bruiser) | 1322 |
| 63055 | Gilded Fowl{p:Gilded Fowl} | `[UP] Divekick - Gilded Fowl` | 50 | Group Challenger | 1 (Bruiser) | 1322 |
| 63312 | Misplaced Mammoth | `[UP] e2673 - Crate Destruction - Misplaced Mammoth` | 50 | Group Minion | 1 (Bruiser) | 1322 |
| 63467 | Damaged Power Cell | `[UP] Critter - Damaged Power Cell` | 50 | Group Fodder | 3 (Commander) | 219 |
| 66249 | Acid Reflux | `[UP] Slimy Feast - Acid Reflux - PPAE Unit` | 50 | Group Fodder | 1 (Bruiser) | 1322 |
| 67844 | Host Unit | `[UP] e2675 - Hut-Hut - Invis Center Unit` | 50 | Group Challenger | 2 (Bruiser) | 1322 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 61525 | Sludgey Food | `[UP] Slimy Feast - Sludgey Food` | 50 | Group Fodder | 29 (Townie) | 219 |
| 61537 | Loftite Crystal | `[UP] Slimy Feast - Dracus Buff 1 - Loftite` | 50 | Group Fodder | 29 (Townie) | 219 |
| 61538 | Accelerite Crystal | `[UP] Slimy Feast - Dracus Buff 2 - Accelerite` | 50 | Group Fodder | 29 (Townie) | 219 |
| 61539 | Power Cell | `[UP] Slimy Feast - Dracus Buff 3 - Radioactive` | 50 | Group Fodder | 29 (Townie) | 219 |
| 61540 | Explosive Barrel | `[UP] Slimy Feast - Dracus Buff 4 - Explosive` | 50 | Group Fodder | 29 (Townie) | 219 |
| 61541 | Sludgeon Bomb | `[UP] Slimy Feast - Sludgeon Bomb` | 50 | Group Fodder | 29 (Townie) | 219 |
| 61552 | Food Spawner | `[UP] Slimy Feast - Food Spawner` | 50 | Group Fodder | 29 (Townie) | 219 |
| 61608 | Player Endzone Invis Unit | `[UP] e2675 - Hut-Hut - Player Endzone Invis Unit` | 1 | Fodder | 29 (Townie) | 682 |
| 61714 | Protostar Intern | `[UP] e2675 - Hut-Hut - Football` | 50 | Fodder | 29 (Townie) | 682 |
| 61715 | Protostar Intern | `[UP] e2675 - Hut-Hut - Football - Spell Script` | 50 |  | 29 (Townie) | 219 |
| 61716 | Protostar Intern | `[UP] e2675 - Hut-Hut - Football - Trigger Volume` | 50 |  | 29 (Townie) | 219 |
| 61822 | Grimvoid Brawler | `[UP] e2677 - Marauder - Light` | 50 | Superior | 1 (Bruiser) | 1322 |
| 61935 | Boss Endzone Invis Unit | `[UP] e2675 - Hut Hut - Boss Endzone Invis Unit` | 1 | Fodder | 29 (Townie) | 682 |
| 62274 | Porta-Beacon | `[UP] e2674 - Beacon - Carry Unit Default` | 50 | Fodder | 29 (Townie) | 219 |
| 62305 | Beacon | `[UP] e2674 - Beacon ` | 50 | Raid Prime (40 Man) | 29 (Townie) | 1187 |
| 62308 | Fire Beacon | `[UP] e2674 - Beacon - Fire Station` | 50 | Fodder | 29 (Townie) | 219 |
| 62309 | Water Beacon | `[UP] e2674 - Beacon - Water Station` | 50 | Fodder | 29 (Townie) | 219 |
| 62310 | Air Beacon | `[UP] e2674 - Beacon - Air Station` | 50 | Fodder | 29 (Townie) | 219 |
| 62311 | Earth Beacon | `[UP] e2674 - Beacon - Earth Station` | 50 | Fodder | 29 (Townie) | 219 |
| 62325 | Girrok Trap | `[UP] e2678 - Sneaky Prison - Girrok Trap` | 50 |  | 29 (Townie) | 1322 |
| 62328 | Laser Door | `[UP] e2678 - Sneaky Prison - Laser Door` | 50 |  | 29 (Townie) | 219 |
| 62329 | Spotlight | `[UP] e2678 - Sneaky Prison - Spotlight` | 50 | Fodder | 29 (Townie) | 1322 |
| 62424 | Alarm | `[UP] e2678 - Sneaky Prison - Alarm` | 50 |  | 29 (Townie) | 1322 |
| 62427 | Gate Console | `[UP] e2678 - Sneaky Prison - Gate Console` | 50 |  | 29 (Townie) | 1322 |
| 62450 | Spotlight Target | `[UP] e2678 - Sneaky Prison - Spotlight Target` | 50 |  | 29 (Townie) | 1322 |
| 62453 | Porta-Beacon | `[UP] e2674 - Beacon - Initial Unit` | 50 | Fodder | 29 (Townie) | 219 |
| 62475 | Protogames Teleporter | `[UP] Protogames Teleporter` | 1 |  | 29 (Townie) | 219 |
| 62548 | Crate | `[UP] e2673 - Crate Destruction - Crate` | 50 | Group Minion | 29 (Townie) | 1330 |
| 62549 | Mondo's Crate | `[UP] e2673 - Crate Destruction - Big Crate` | 50 | Group Prime | 29 (Townie) | 1330 |
| 62560 | Porta-Beacon | `[UP] e2674 - Beacon - Carry Unit - Fire` | 50 | Fodder | 29 (Townie) | 219 |
| 62561 | Porta-Beacon | `[UP] e2674 - Beacon - Carry Unit - Water` | 50 | Fodder | 29 (Townie) | 219 |
| 62562 | Porta-Beacon | `[UP] e2674 - Beacon - Carry Unit - Earth` | 50 | Fodder | 29 (Townie) | 219 |
| 62563 | Porta-Beacon | `[UP] e2674 - Beacon - Carry Unit - Air` | 50 | Fodder | 29 (Townie) | 219 |
| 62673 | Bomb | `[UP] e2673 - Crate Destruction - Bomb` | 50 | Raid Prime (20 Man) | 17 (Vehicle) | 219 |
| 62693 | Steam Vent | `[UP] e2680 - Vending Machine - Steam Vent` | 1 |  | 29 (Townie) | 1322 |
| 62987 | Gate Console | `[UP] e2678 - Sneaky Prison - Gate Console` | 1 |  | 29 (Townie) | 219 |
| 63037 | Cage Console | `[UP] e2678 - Sneaky Prison - Cage Console` | 1 |  | 29 (Townie) | 219 |
| 63038 | Prisoner Cage | `[UP] e2678 - Sneaky Prison - Prisoner Cage` | 1 |  | 29 (Townie) | 219 |
| 63088 | Cocoon | `[UP] e2673 - Crate Destruction - Cocoon` | 50 | Grunt | 1 (Bruiser) | 1322 |
| 63091 | Power Crystal | `[UP] Divekick - Power Crystal` | 50 | Group Challenger | 29 (Townie) | 219 |
| 63092 | Mondo's Monstrosity | `[UP] e2673 - Crate Destruction - Burrowed Pursuit Invis Unit - Crate Monster` | 50 | Fodder | 1 (Bruiser) | 219 |
| 63184 | Temporal Distortion | `[UP] e2673 - Crate Destruction - Temporal Distortion` | 50 |  | 1 (Bruiser) | 1322 |
| 63381 | [HIDDEN] Crate God | `[UP] e2673 - Crate Destruction - Invisible Crate God Unit` | 50 | Group Minion | 29 (Townie) | 988 |
| 63435 | Shield Visual | `[UP] Shield Visual` | 50 |  | 29 (Townie) | 219 |
| 63438 | Grimvoid Sharpshooter | `[UP] e2677 - Medium Marauder - Explosive Shot Invis Unit` | 1 |  | 29 (Townie) | 682 |
| 63452 | Speed Buff | `[UP] Critter - Speed Buff` | 1 | Fodder | 29 (Townie) | 219 |
| 63453 | Attack Buff | `[UP] Critter - Attack Buff` | 1 | Fodder | 29 (Townie) | 219 |
| 63523 | Proto-Coin - White{p:Proto-Coins - White} | `[UP] Proto-Coin - White` | 50 |  | 29 (Townie) | 988 |
| 63579 | Proto-Coin - Green{p:Proto-Coins - Green} | `[UP] Proto-Coin - Green` | 50 |  | 29 (Townie) | 988 |
| 63580 | Proto-Coin - Blue{p:Proto-Coins - Blue} | `[UP] Proto-Coin - Blue` | 50 |  | 29 (Townie) | 988 |
| 63581 | Proto-Coin - Purple{p:Proto-Coins - Purple} | `[UP] Proto-Coin - Purple` | 50 |  | 29 (Townie) | 988 |
| 65619 | Jump Pad | `[UP] e2680 - Vending Machine - Jump Pad Invis Unit` | 50 |  | 17 (Vehicle) | 219 |
| 65737 | Jump Pad | `[UP] Divekick - Jump Pad` | 50 |  | 29 (Townie) | 219 |
| 65751 | Wall | `[UP] e2680 - Vending Machine - Wall` | 1 |  | 29 (Townie) | 219 |
| 65788 | Phineas A. Rotostar | `[UP] Phineas A. Rotostar - w2980 Announcer - HCon` | 50 | Group Challenger | 25 (Townie) | 219 |
| 65900 | Start Button | `[UP] w2980 - Ultimate Protogames Initiation Button - HCon` | 50 |  | 29 (Townie) | 219 |
| 66051 | Bev-O-Rage | `[UP] e2680 - Bev-O-Rage - Vendor - Vend-A-Tron` | 50 | Fodder | 25 (Townie) | 219 |
| 66198 | Hut-Hut Invisible Pull Unit | `[UP] e2675 - Hut-Hut - Invisible Pull Unit For Extra Point` | 1-50 | Group Grunt | 29 (Townie) | 1322 |
| 66207 | Spectator | `[UP] e2675 - Hut-Hut - Arena Spectator - Human Female` | 50 |  | 29 (Townie) | 219 |
| 66208 | Spectator | `[UP] e2675 - Hut-Hut - Arena Spectator - Human Male` | 50 |  | 29 (Townie) | 219 |
| 66209 | Spectator | `[UP] e2675 - Hut-Hut - Arena Spectator - Granok Male` | 50 |  | 29 (Townie) | 219 |
| 66210 | Spectator | `[UP] e2675 - Hut-Hut - Arena Spectator - Granok Female` | 50 |  | 29 (Townie) | 219 |
| 66211 | Spectator | `[UP] e2675 - Hut-Hut - Arena Spectator - Draken Male` | 50 |  | 29 (Townie) | 219 |
| 66212 | Spectator | `[UP] e2675 - Hut-Hut - Arena Spectator - Draken Female` | 50 |  | 29 (Townie) | 219 |
| 66213 | Spectator | `[UP] e2675 - Hut-Hut - Arena Spectator - Chua` | 50 |  | 29 (Townie) | 219 |
| 66250 | Radioactive Waste | `[UP] Slimy Feast - Radioactive Waste - PPAE Unit` | 50 |  | 17 (Vehicle) | 1322 |
| 67329 | Ultimate Protogames Recruiter | `Ultimate Protogames Recruiter - PTR/CBT ONLY - Protogames Instance Teleporter` | 50 | Fodder | 25 (Townie) | 219 |
| 67330 | Exit Panel | `Exit Panel - UP and UPJ Exit Portal - Ultimate Protogames  / Protogames Academy` | 1 | Fodder | 29 (Townie) | 219 |
| 67375 | Cage | `[UP] e2678 - Sneaky Prison - Cage` | 1 | Fodder | 29 (Townie) | 1322 |
| 67387 | Barricade | `[UP] e2678 - Sneaky Prison - Barricade - Collision` | 50 |  | 29 (Townie) | 1322 |
| 67452 | Protostar Intern | `[UP] e2674 - Creature - Protostar Intern` | 50 | Fodder | 29 (Townie) | 1322 |
| 67513 | Exit the Ultimate Protogames | `[UP] Exit the Ultimate Protogames - Dungeon Exit Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 67629 | Start Bounds | `[UP] Start Bounds - Collision for Transitional Objective` | 1 |  | 29 (Townie) | 219 |
| 67673 | Grimvoid Heavy | `[UP] e2677 - Super Smash - Heavy Marauder - Power Rush Invis Unit` | 1 |  | 29 (Townie) | 1322 |
| 67715 | Laser Door | `[UP] e2678 - Sneaky Prison - Laser Door - Collision` | 1 |  | 29 (Townie) | 219 |
| 67740 | Protostar Intern | `[UP] e2678 - Sneaky Prison - Protostar Intern` | 1 | Fodder | 1 (Bruiser) | 219 |
| 67766 | High Security Keypad | `[UP] e2678 - Sneaky Prison - High Security Keypad` | 1 |  | 29 (Townie) | 219 |
| 67772 | Protostar Intern | `[UP] e2678 - Sneaky Prison - Protostar Intern` | 1 | Fodder | 1 (Bruiser) | 219 |
| 67773 | Protostar Intern | `[UP] e2678 - Sneaky Prison - Protostar Intern` | 1 | Fodder | 1 (Bruiser) | 219 |
| 67774 | Protostar Intern | `[UP] e2678 - Sneaky Prison - Protostar Intern` | 1 | Fodder | 1 (Bruiser) | 219 |
| 67775 | Protostar Intern | `[UP] e2678 - Sneaky Prison - Protostar Intern` | 1 | Fodder | 1 (Bruiser) | 219 |
| 67821 | Alarm Light | `[UP] e2678 - Sneaky Prison - Alarm Light` | 1 |  | 29 (Townie) | 219 |
| 67859 | Ultimate Protogames Recruiter | `Ultimate Protogames Recruiter - Dungeon Quest Giver/ Receiver` | 50 | Fodder | 25 (Townie) | 219 |
| 67860 | Proto-Coin - Orange{p:Proto-Coins - Orange} | `[UP] Proto-Coin - Orange` | 50 |  | 29 (Townie) | 988 |
| 67861 | Proto-Coin - Red{p:Proto-Coins - Red} | `[UP] Proto-Coin - Red` | 50 |  | 29 (Townie) | 988 |
| 67928 | Teleporter Pad | `[UP] Teleporter Pad - Floating Phineas - Ultimate Protogames` | 1 |  | 29 (Townie) | 219 |
| 67994 | Spectator | `[UP] e2675 - Hut-Hut - Arena Spectator - Bot` | 50 |  | 29 (Townie) | 219 |
| 67995 | Spectator | `[UP] e2675 - Hut-Hut - Arena Spectator - Protostar` | 50 |  | 29 (Townie) | 219 |
| 68272 | Protostar Event Specialist | `[UP] w2980 Protostar Event Specialist - Ultimate Protogames - Holo Explanatory NPC` | 50 | Challenger | 25 (Townie) | 219 |
| 68273 | Detector Drone | `[UP] e2678 - Sneaky Prison - Detector Drone` | 50 | Raid Prime (40 Man) | 1 (Bruiser) | 1322 |
| 68276 | Event Specialist Holo-Base | `[UP] Event Specialist Holo-Base - Ultimate Protogames` | 50 |  | 29 (Townie) | 219 |
| 68394 | Medicine | `[UP] e2673 - Crate Destruction - Medicine` | 1 | Fodder | 29 (Townie) | 219 |
| 68506 | Enter Ultimate Protogames | `Enter Ultimate Protogames - Dungeon Entrance Instance Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 68916 | Alarm Panel | `[UP] e2678 - Sneaky Prison - Alarm Panel` | 1 |  | 29 (Townie) | 219 |
| 68949 | Deputy | `[UP] e2678 - Sneaky Prison - Deputy` | 50 | Raid Prime (40 Man) | 2 (Bruiser) | 1322 |
| 69876 | Wiggle Wellingsworth | `[UP] Wiggle Wellingsworth - Achievement NPC` | 1 | Fodder | 25 (Townie) | 219 |
| 69883 | Tea Cup | `[UP] Tea Cup - Achievement NPC` | 1 |  | 25 (Townie) | 219 |
| 69885 | Overworked Intern | `[UP] Overworked Intern - Achievement NPC` | 1 | Fodder | 25 (Townie) | 219 |
| 69988 | Protogames Cambot | `[UP] Protogames Cambot - Achievement NPC` | 1 | Fodder | 25 (Townie) | 219 |
| 70029 | Shield Visual | `[UP] e2673 - Crate Destruction - 020 - Shield Visual` | 50 |  | 29 (Townie) | 219 |
| 70030 | Lightning Rod | `[UP] e2673 - Crate Destruction - Lightning Rod` | 50 | Raid Prime (20 Man) | 17 (Vehicle) | 1330 |
| 70031 | Volatile Gas | `[UP] e2673 - Crate Destruction - Volatile Gas` | 50 | Raid Prime (20 Man) | 17 (Vehicle) | 1330 |
| 70050 | Heat Wave | `DNT - [UP] Slimy Feast - Heat Wave Unit - BEAX` | 50 | Superior | 29 (Townie) | 682 |
| 70285 | [DNT] Force Field | `[UP] e2670 - 003 - Cave Blocker` | 1 |  | 29 (Townie) | 1322 |
| 70407 | Protostar Forever Fan | `[UP] Protostar Forever Fan 1 - HutHut Stadium Flavor` | 1 |  | 29 (Townie) | 219 |
| 70408 | Protostar Forever Fan | `[UP] Protostar Forever Fan 2 - HutHut Stadium Flavor` | 1 |  | 29 (Townie) | 219 |
| 70916 | Loot Unit - DNT | `[UP] DNT - Invisible Loot Unit - HCon` | 1 |  | 29 (Townie) | 219 |

## Rewards and medals

- Score-based medals; from 2015-09-29 an end-of-run comm call reports the medal
  (reference, https://wildstar.fandom.com/wiki/Patch_09/29/2015). No medal points
  are set on the client objectives (derived: all 0), so the score comes from
  script objectives (guess).
- Room completion gives rare or epic loot (reference,
  https://wildstar.fandom.com/wiki/Patch_05/05/2015); Hut-Hut can drop Eldan
  Gauntlets (reference, https://wildstar.fandom.com/wiki/Patch_03/08/2017).
  Achievement category 316 (derived).

## Build status (2026-10-12): Level 2

Built from this doc (`docs/research/2026-10-12-ultimate-protogames.md`): `Scripts.UltimateProtogames` (map 2980: the
lobby and Start Button, the six-room run, waves, the rules of the optional and challenge objectives, the score, the end),
the boss modules `UltimateProtogames.Boss` (casts with interrupt armor, the damage burst), `SlimyFeast`, `HutHut`, `Bubbles`
and `Fuse`, the `script` blocks and `trash` kits of `ultimate-protogames.json` and `routes.rooms` (written by
`tools/research/ultimate_protogames.py`); public event 594 in `public_event_dungeons.json` (with the new `points` field of a
definition); tests `script/ultimate_protogames_test.exs` (49, zone tests with the client oracle on every packet) and
`e2e/ultimate_protogames_session_test.exs`.

**Evidence used and its era.** Jabbithole creature pages (Drop 4 and Drop 5 snapshots of 2015-2022, level 50) for the
health and ability names of Hut-Hut, Bev-O-Rage, Slimy Feast, the Elemental Master, the Warden, Mondo's Monstrosity, Bubbles,
the Incinerator and Ruffles (and the red tank, the light marauder); the Drop 4 patch notes (2015-02-03: dungeons use a point
system for medals; "randomly selected event rooms"; optionals earn bonus points and challenges point multipliers); the
patch notes of 2015-03-03 and 2015-09-29 (Bev-O-Rage's Reboot, the Squirg ink shield, "Players now respawn inside of the
starter ring upon a wipe"). The target is the final game: where a boss has a later ("BEAX") spell row than the Drop 4 ability
list (Ruffles: Pounce, Chomp, Rush, Lay Eggs, not Tear, Swipe, Crush), the later row is used. No Dulfy guide exists for this
dungeon (Dulfy's WildStar coverage stops in August 2014) and no archived walkthrough was found; every cadence, threshold and
fight order is therefore a guess, said so in each record.

| Part | Level | Built | Not built (issues) |
|---|---|---|---|
| Lobby, entry, exit | 1 | `!instance enter 2980`, portal 68506 in, Start Button 65900 (activate or signal `start`), exit portal 67513 in the lobby and by the last room, no lockout | the teleporter creatures (#247) |
| The run | 2 | six rooms: boss rooms 2, 4, 6 (Slimy Feast, Bev-O-Rage, Hut-Hut: a retail player), one event room from each of three groups, transfers after the loot time, a room begins when a player leaves the starter ring, turnstile objectives counted, wipe regroup | which rooms fill the slots is a guess (#250) |
| Bev-O-Rage | 2 | Sparks and Beverage Barrage from hazard units, Tri Burst, Lazer Spark, Steam Blast, Carbonated Destruction (armor 0, MoO 79329, completes: half health), Reboot, burst of 20% | Anti-Theft shield (75 s cast), the gauntlet's obstacle course, coins (#249) |
| Slimy Feast | 2 | food and bombs (eat or destroy), four buffs, Gastric Rupture (armor 0, MoO 72392), Acid Reflux, Heat Wave, Sputter, Splattered Parts, Devour; no soup, binge, purge, one of each | Hangry buffs (#249) |
| Hut-Hut | 2 | Swipe, Tackle, linemen and special teams (fuse), Going All The Way as a shield to break (Fumble, Touchdown Vulnerability) or a score (Celebration Dance) | the football, Teamwork, Slick Moves, Extra Point (#247) |
| Elemental Master | 2 | five waves of the four elements, then eight forms of 22 s (two rounds), every form below 20% | beacons, the escaping intern, toxic air (#249) |
| Gatekeeper, Warden | 2 (kits guessed) | two bosses in sequence, Divide and Conquer, Lockdown, Smoke 'em Out, Shield Matrix, Control the Battlefield, Detain; Guillotine, Lunge, Radio Reinforcements, Tear; the Gate Console, Detector Drones, the alarm with its guards and its panel, Girrok Traps | Spotlights, the Sniper's sight, the keypad, the Cage Console, the Deputy, guards at the later gates (#248) |
| Mondo's Monstrosity | 2 | 80 crates in four waves, the big crate, Earthquake, Pounce, Burrowed Pursuit (armor 1, MoO 72820), Entomb, Shield, Crush | crate contents, the edge, Thunderstorm (#249) |
| Bubbles | 2 | six timed waves (zombies, bombers, belchers with interruptible Squirg Onslaught), Pulverize (15 s, armor 1, MoO 76675, 15 pounds), Squirg Toss, the Ink Shield at 66% and 33% | Call of the Squirg's channel, Jump Jump (#249) |
| Incinerator, tanks | 2 | three tanks in 180 s, Incinerate, Heal, tank kits (Discharge, Missile Swarm, mines) | the line hurting the tanks (#249) |
| Ruffles, Pest Control | 2 | 180 s of waves, Ruffles on the seventh (final-game kit), kill-count challenges | Another Jabbit, Damage Control (#249) |
| H.M.S. Phineas | 1-2 | marauder waves, 100 kills in 300 s, kick-count challenges, Accelerated Eradication (no marauder alive 25 s after its wave arrived) | the Cosmic Kick (#247) |
| Proto-Plunge | 0 | not drawn | the whole room (#247) |
| Medals | 2 | event 594 scored by points (the client's are all 0), 6500 / 10000 / 14000 | the numbers are ours (#250) |
| Loot | 1 | group boss tier from the creature rank | pools (#250) |

### The rooms on the client's floors

Measured on the client's own geometry (build 16042) with `tools/placement_check/room_walk.py ultimate-protogames`: the start's
height over the floor under it, and whether a walking body gets from the start to each boss with every door shut that no unit of
ours opens. Not yet seen in the client.

| Room | Start (x, y, z) | Over the floor | Way to the boss |
|---|---|---|---|
| Bev-O-Rage | was (-12737.2, -799.5, 1363.6), now WL41747 (-12737.4, -808.9, 1512.8) | was 38.6 m, now 0.5 m | was none; now open, 186 m down the lane, through the wall (prop 6134539) that Creature2 65751 opens |
| Slimy Feast | (-12176.2, -198.4, 5345.8) | -0.3 m | open (he stands in his pot) |
| Hut-Hut | was (-12400.7, -788.2, -6863.2), now WL46229 (-12430.7, -788.2, -6863.2) | was -0.4 m, now 0.0 m | was none (the start was behind the stands); now open, 74 m to the middle of the field |
| Elemental Hospital | (-24985.9, -957.2, -11038.6) | -0.1 m | open |
| Prototentiary | was (-20841.1, -940.9, -7005.4), now WL48490 (-20812.4, -946.0, -7027.1) | was 5.4 m, now -0.2 m | was none; now open to the Gatekeeper, and through eight gates (Creature2 62328) to the Warden, about 420 m |
| Lost and Found | (-16533.1, -907.6, -10966.8) | 0.0 m | open |
| Squirgnasium | (-28745.0, -22.3, -2920.2) | -0.1 m | open |
| Destruct-O-Derby | (-29034.0, -940.8, 1552.8) | 0.0 m | open |
| Petting Zoo | (-16891.0, -799.2, 5593.4) | -0.2 m | open |
| H.M.S. Phineas | (-28982.2, -895.8, -6877.5) | -0.5 m | open |

There were two separate causes. **Starts in the wrong place:** three of them were offsets from a boss's anchor. The client has
its own points, and the film of a retail run (https://www.youtube.com/watch?v=eZsj02Rm_NA) shows the group arrive there: at the
far end of Bev-O-Rage's lane (22:45) and in Hut-Hut's end zone (35:38). **Doors without a unit:** the client keeps a door of
its map shut until a unit bound to it (`active_prop_id`) says that it is open. In the film the Prototentiary's first gate opens
at the Gate Console (11:48) and a later one when its guards are down (13:50); ours opens the first at the console, and the other
seven stand open from the start (#248). Its seventeen magenta force fields are the sides of the way and stay shut in the film too.

A player who enters once the run has begun is put at the start of the room under way if they are far from it (300 m): neither the
lobby, where the portal leads, nor an earlier room, where a login can put them, leads anywhere then. After the end it is the last
room, with its drops and the exit portal. The Warden's challenge starts with the fight.

A tester reaches any room by its name, whatever the draw was: `/c script signal room hms_phineas`.

## Open questions

1. The room order rules: the bosses are 2, 4, 6 (Slimy Feast, Bev-O-Rage, Hut-Hut, a retail player); slot 1 draws from H.M.S. Phineas, Squirgnasium, Elemental Hospital, slot 3 from Lost and Found, Prototentiary, Destruct-O-Derby, slot 5 from Petting Zoo and Proto-Plunge (the player and two runs; the player may have forgotten a group-1 room).
2. Score values per objective and medal thresholds: designed (`docs/design/designed-values.md`, "Ultimate Protogames").
3. Teleporter positions between room islands (the transfer is automatic).
4. Most boss rotations: only ability names are documented; every order and cadence is a guess.

## Appendix: other derived abilities


#### Prototentiary: Warden and Gatekeeper (e2678)

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Detector | 72074 | TD11906+1 (cone 10.5l 73.5deg; circle r3.5) |  | ->s79043, ->s77011 | `e2678 - Sneaky Prison - Detector - Base` | derived |
| Snipe | 72075 | TD11965 (rect 3.5w x 200l) |  | dmg phys 2.5 | `e2678 - Sneaky Prison - Snipe - Damage Proxy` | derived |
| Spotlight | 72076 | TD11907 (circle r3.8) |  | ->s77011 | `e2678 - Sneaky Prison - Spotlight - Base` | derived |
| Girrok Trap | 72091 | TD11916 (shape6 [2.5, 1.0, 2.5, 0.0]) | cast 2s | ->s72126 | `e2678 - Sneaky Prison - Girrok Trap - Base` | derived |
| Trigger Alarm | 72111 |   | cast 5s |  | `e2678 - Sneaky Prison - Trigger Alarm - Base` | derived |
| Spotlight | 72115 |   |  |  | `e2678 - Sneaky Prison - Spotlight - Tracker` | derived |
| Girrok Trap | 72126 |   |  | dmg phys 6, Stun 5s, summon c62450, ->s77011 | `e2678 - Sneaky Prison - Girrok Trap - Despawn Caster Proxy` | derived |
| Gather Scent | 72143 | TD11944+5 (circle r5 x2; circle r1; circle r2; circle r3; circle r4) | cast 5s | ->s77011 | `e2678 - Sneaky Prison - Gather Scent - Base` | derived |
| Bash | 72145 |   |  | dmg phys 1 | `e2678 - Sneaky Prison - Bash - Auto-Attack - Base` | derived |
| Gather Clues | 72146 |   | cast 45s | despawn | `e2678 - Sneaky Prison - Gather Clues - Base` | derived |
| Snipe | 72152 | TD11950 (rect 2.5w x 200l) | cast 3s | proc, ->s72075, ->s76383 | `e2678 - Sneaky Prison - Snipe - Base` | derived |
| Find Corpses | 72154 |   |  |  | `e2678 - Sneaky Prison - Find Corpses - Base` | derived |
| Radio Reinforcements | 72179 | TD11953 (circle r15) | cast 5s | dmg phys 2, summon c62321, summon c62322, summon c62323 | `e2678 - Sneaky Prison - Radio Reinforcements - Base` | derived |
| Disable Alarm | 72192 |   | cast 3s |  | `e2678 - Sneaky Prison - Disable Alarm - Base` | derived |
| Snipe | 72235 |   |  | Hold 3s | `e2678 - Sneaky Prison - Snipe - OnDash Proc` | derived |
| [HIDDEN] Despawn Target | 72244 |   |  | despawn | `e2678 - Sneaky Prison - Despawn Target` | derived |
| Check Surroundings | 72246 |   | cast 3.5s | ->s72247 | `e2678 - Sneaky Prison - Check Surroundings - Base` | derived |
| Check Surroundings | 72247 | TD14265 (cone 13.5l 58.5deg) |  | forced move, ->s77011 | `e2678 - Sneaky Prison - Check Surroundings - Random Rotation Proxy - Left` | derived |
| Check Surroundings | 72248 | TD14265 (cone 13.5l 58.5deg) |  | forced move, ->s77011 | `e2678 - Sneaky Prison - Check Surroundings - Random Rotation Proxy - Right` | derived |
| Divide and Conquer | 72538 |   | cast 4s | ->s72539, ->s72540, ->s72541, npc delay 1000ms, ->s77177 | `e2678 - Sneaky Prison - Divide and Conquer - Base` | derived |
| Divide and Conquer | 72539 | TD12043 (cone 12l 45deg) |  | dmg phys 3 | `e2678 - Sneaky Prison - Divide and Conquer - Center Damage Proxy` | derived |
| Divide and Conquer | 72540 | TD12044 (cone 12l 45deg) |  | dmg phys 3 | `e2678 - Sneaky Prison - Divide and Conquer - Left Proxy` | derived |
| Divide and Conquer | 72541 | TD12045 (cone 12l 45deg) |  | dmg phys 3 | `e2678 - Sneaky Prison - Divide and Conquer - Right Proxy` | derived |
| Lockdown | 72543 |   |  | dmg tech 1.75, Pull | `e2678 - Sneaky Prison - Lockdown - Base` | derived |
| Smoke 'em Out | 72544 |   | cast 5s | ->s72545, npc delay 1000ms | `e2678 - Sneaky Prison - Smoke 'em Out - Base` | derived |
| Smoke 'Em Out | 72545 | TD12047 (circle r5) | cast 1s | ->s77477, Blind 3s | `e2678 - Sneaky Prison - Smoke 'em Out - GTAE Proxy` | derived |
| Spear Shot | 72548 | TD12048+1 (square 1w x 5l; cone 5l 45deg) | cast 1s | ->s72549, forced move | `e2678 - Sneaky Prison - Spear Shot - Base` | derived |
| Spear Shot | 72549 | TD12048+1 (square 1w x 5l; cone 5l 45deg) |  | dmg tech 2, Snare 3s | `e2678 - Sneaky Prison - Spear Shot - Aura Proxy` | derived |
| Electric Shot | 72550 |   |  | dmg tech 2.5 | `e2678 - Sneaky Prison - Ranged - Auto-Attack - Electric Shot - Base` | derived |
| Eradication Protocol | 72551 | TD12050 (cone 40l 10deg) | chan 10s | dmg tech 1/1.5/2, DmgTakenPhys=0.05 | `e2678 - Sneaky Prison - Eradication Protocol - Base` | derived |
| Terror Capacitor | 72558 |   | cast 2s | ->s72561 | `e2678 - Sneaky Prison - Terror Capacitor - Base` | derived |
| Terror Capacitor | 72561 |   |  | Disorient 7.5s, ->s72563 | `e2678 - Sneaky Prison - Terror Capacitor - DoT and Disorient` | derived |
| Terror Capacitor | 72563 |   |  | dmg tech 1 | `e2678 - Sneaky Prison - Terror Capacitor - Damage Proxy` | derived |
| Supercharged Shot | 72565 |   |  | ->s72566 | `e2678 - Sneaky Prison - Supercharged Shot - Auto-Attack - Base` | derived |
| Supercharged Shot | 72566 | TD12055+2 (cone 8l 90deg; cone 30l 10deg; cone 30l 60deg) | cast 0.45s | dmg phys 3.5 | `e2678 - Sneaky Prison - Supercharged Shot - Right Damage Proxy` | derived |
| Supercharged Shot | 72567 | TD12056+2 (cone 8l 90deg; cone 30l 10deg; cone 30l 60deg) | cast 0.45s | dmg phys 3.5 | `e2678 - Sneaky Prison - Supercharged Shot - Rear Damage Proxy` | derived |
| Supercharged Shot | 72568 | TD12057+2 (cone 8l 90deg; cone 30l 10deg; cone 30l 60deg) | cast 0.45s | dmg phys 3.5 | `e2678 - Sneaky Prison - Supercharged Shot - Left Damage Proxy` | derived |
| Guillotine | 72579 | TD12060 (cone 12l 60deg) | cast 2s | dmg phys 4, npc delay 500ms | `e2678 - Sneaky Prison - Guillotine - Base` | derived |
| Control the Battlefield | 72586 |   | cast 2s | Subdue 7s, forced move, Stun 3.5s | `e2678 - Sneaky Prison - Control the Battlefield - Base` | derived |
| Detain | 72587 |   | cast 4s | Root 1s | `e2678 - Sneaky Prison - Detain - Base` | derived |
| Detain | 72588 |   |  | ->s72708 | `e2678 - Sneaky Prison - Detain - CSI` | derived |
| Detain | 72589 |   |  |  | `e2678 - Sneaky Prison - Detain - CSI Fail - Detain Player` | derived |
| Shield Matrix | 72590 |   | chan 180s | ->s72608 | `e2678 - Sneaky Prison - Shield Matrix - Channel Base` | derived |
| Control the Battlefield | 72593 |   |  |  | `e2678 - Sneaky Prison - Control the Battlefield - Target Alive Tracker` | derived |
| Control the Battlefield | 72594 |   |  |  | `e2678 - Sneaky Prison - Control the Battlefield - Despawn Walls Signal` | derived |
| Lunge | 72599 | TD12071+1 (circle r3; cone 7l 45deg) | cast 2.3s | dmg phys 1.25/1.75, forced move, Knockdown 1.5s | `e2678 - Sneaky Prison - Lunge - Base` | derived |
| Tear | 72602 | TD12072 (cone 7l 45deg) |  | dmg phys DoT 0.4, dmg phys 2 | `e2678 - Sneaky Prison - Tear - Base` | derived |
| Shield Matrix | 72608 | TD12078 (cone 50l 90deg) | cast 0.5s | DeTaunt | `e2678 - Sneaky Prison - Shield Matrix - Quadrant Protection Aura` | derived |
| Shield Matrix | 72632 |   |  | ->s72590 | `e2678 - Sneaky Prison - Shield Matrix - Base` | derived |
| Ripper | 72633 | TD12088 (cone 8l 45deg) |  | dmg phys 1 | `e2678 - Sneaky Prison - Detective - Ripper - Auto-Attack - Base` | derived |
| Shredder Slice | 72634 | TD12088 (cone 8l 45deg) |  | dmg phys 1 | `e2678 - Sneaky Prison - Detective - Shredder Slice - Auto-Attack - Base` | derived |
| Detain | 72708 |   |  |  | `e2678 - Sneaky Prison - Detain - CSI Success` | derived |
| Savage Slash | 72717 |   |  | dmg phys 2 | `e2678 - Sneaky Prison - Savage Slash - Auto-Attack - Base` | derived |
| Culling Cut | 72718 |   |  | dmg phys 2 | `e2678 - Sneaky Prison - Culling Cut - Auto-Attack - Base` | derived |
| Hack the Gate | 72723 |   | cast 3s |  | `e2678 - Sneaky Prison - Hack the Gate - Activate - Start Event` | derived |
| Hack the Gate | 72724 |   |  |  | `e2678 - Sneaky Prison - Hack the Gate - Activate - Start Event` | derived |
| Hack the Gate | 72725 |   |  |  | `e2678 - Sneaky Prison - Hack the Gate - Activate - Start Event` | derived |
| Detector | 72771 |   |  |  | `e2678 - Sneaky Prison - Detector -  Sigw (Challenge Fail)` | derived |
| Gnash | 73148 |   |  | dmg phys 1.75 | `e2678 - Sneaky Prison - Gnash - Auto-Attack - Base` | derived |
| Girrok Trap | 75203 |   |  | despawn | `e2678 - Sneaky Prison - Girrok Trap - Despawn` | derived |
| Shock Pulse | 75328 |   |  | dmg phys 1 | `e2678 - Sneaky Prison - Overwatch Guard - Shock Pulse - Auto-Attack - Base` | derived |
| Blast Canister | 75329 |   |  | dmg phys 1 | `e2678 - Sneaky Prison - Overwatch Guard - Blast Canister - Auto-Attack - Base` | derived |
| Snipe | 75905 |   |  |  | `e2678 - Sneaky Prison - Snipe - Find Random Target` | derived |
| Detain | 75932 |   |  | forced move, prop130=0, AbilityRestriction 10s, MoveSpeed=0, ->s76677 | `e2678 - Sneaky Prison - Detain - CC` | derived |
| [HIDDEN] Despawn Target | 75934 |   |  | despawn | `e2678 - Sneaky Prison - Detain - Despawn Target` | derived |
| [HIDDEN] Lifetime Limiter | 75939 |   |  |  | `e2678 - Sneaky Prison - Control the Battlefield - Lifetime Limiter - Despawn on End - Base` | derived |
| Detain | 75966 |   |  | ->s72587 | `e2678 - Sneaky Prison - Detain - Find Random Target - Standard` | derived |
| [HIDDEN] Despawn Target | 76170 |   |  | despawn | `e2678 - Sneaky Prison - Control the Battlefield - Despawn Walls - Base` | derived |
| Snipe | 76383 |   |  |  | `e2678 - Sneaky Prison - Snipe - Laser Missile VFX Proxy` | derived |
| Talk | 76404 |   |  |  | `e2678 - Sneaky Prison - Talk - Base` | derived |
| High Security Keypad | 76406 |   |  | ->s76409, ->s76418, ->s76419, ->s76420, ->s76421 | `e2678 - Sneaky Prison - High Security Keypad - Base` | derived |
| Hack the Keypad | 76409 |   |  |  | `e2678 - Sneaky Prison - Hack the Keypad - Base` | derived |
| Hack the Keypad | 76418 |   |  |  | `e2678 - Sneaky Prison - Hack the Keypad - Base` | derived |
| Hack the Keypad | 76419 |   |  |  | `e2678 - Sneaky Prison - Hack the Keypad - Base` | derived |
| Hack the Keypad | 76420 |   |  |  | `e2678 - Sneaky Prison - Hack the Keypad - Base` | derived |
| Hack the Keypad | 76421 |   |  |  | `e2678 - Sneaky Prison - Hack the Keypad - Base` | derived |
| Feedback | 76423 |   |  | Stun 5s | `e2678 - Sneaky Prison - Feedback - Base` | derived |
| Detain | 76677 |   |  |  | `e2678 - Sneaky Prison - Detain - Persist Check` | derived |
| Trigger Alarm | 77007 |   |  |  | `e2678 - Sneaky Prison - Trigger Alarm - Interrupted Grant Points` | derived |
| Hack the Cage | 77008 |   | cast 3s |  | `e2678 - Sneaky Prison - Hack the Cage - Activate - Complete Event` | derived |
| Snipe | 77009 |   |  |  | `e2678 - Sneaky Prison - Snipe - Miss All Points` | derived |
| [HIDDEN] Combat Fail | 77011 |   |  |  | `e2678 - Sneaky Prison - Combat Fail - Base` | derived |
| Detector | 77013 |   |  |  | `e2678 - Sneaky Prison - Detector - Remove Detector` | derived |
| Divide and Conquer | 77176 |   |  | ->s72538 | `e2678 - Sneaky Prison - Divide and Conquer - Get Target` | derived |
| Divide and Conquer | 77177 |   |  |  | `e2678 - Sneaky Prison - Divide and Conquer - Rotate Caster` | derived |
| Drone Defenses | 77338 |   |  |  | `e2678 - Sneaky Prison - Drone Defenses - VFX Targeting` | derived |
| Moment of Opportunity | 77349 |   | cd 3s | Vulnerability 4s, proc | `e2678 - Sneaky Prison - MoO` | derived |
| Smoke 'em Out | 77477 |   |  | dmg tech 2, Blind 3s | `e2678 - Sneaky Prison - Smoke 'em Out - Damage Proxy` | derived |
| Disable Alarm | 78045 |   | cast 5s |  | `e2678 - Sneaky Prison - Disable Alarm - Base` | derived |
| Drone Defenses | 78167 |   |  | proc | `e2678 - Sneaky Prison - Drone Defense - Base` | derived |
| Drone Defenses | 78168 |   |  |  | `e2678 - Sneaky Prison - Drone Defenses - Signal Proxy` | derived |
| Detector | 79043 |   |  |  | `e2678 - Sneaky Prison - Detector - Sig` | derived |
| Radio Reinforcements | 79047 |   |  | ->s72179 | `e2678 - Sneaky Prison - Radio Reinforcements - Random Target Selection` | derived |
| Control the Battlefield | 79083 |   |  | ->s72586 | `e2678 - Sneaky Prison - Control the Battlefield - Find Random Target` | derived |
| Snipe | 79314 | TD5900 (circle r1) | cast 2.25s, cd 4s | dmg phys 0.35, Knockdown 2s, npc delay 1000ms | `e2678 - Sneaky Prison - Snipe` | derived |
| Gatling Blast | 79317 | TD14881 (circle r5) | chan 4s, cd 4s | ->s79321 | `e2678 - Sneaky Prison - Spotlight - Gatling Blast (Base)` | derived |
| Gatling Blast | 79321 |   |  | dmg phys 0.15 | `e2678 - Sneaky Prison - Spotlight - Gatling Blast (Damage)` | derived |

#### Elemental Hospital: Elemental Master (e2674)

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Protective Shield | 72003 | TD11896 (circle r15) |  |  | `e2674 - Beacon Aura - Dropped - Default` | derived |
| Protective Shield | 72005 | TD11963 (circle r15) |  | AbilityRestriction, MoveSpeed=2 | `e2674 - Player Aura - Carried` | derived |
| Fire Attuned | 72013 |   |  | ->s75882, ->s75913, ->s76819, ->s77988, ->s77989 | `e2674 - Creature Buff - Fire Buff` | derived |
| Water Attuned | 72014 |   |  | ->s75882, ->s75914, ->s76819, ->s77988, ->s77989 | `e2674 - Creature Buff - Water Buff` | derived |
| Air Attuned | 72015 |   |  | ->s75882, ->s75915, ->s76819, ->s77988, ->s77989 | `e2674 - Creature Buff - Air Buff` | derived |
| Earth Attuned | 72016 |   |  | ->s75882, ->s75916, ->s76819, ->s77988, ->s77989 | `e2674 - Creature Buff - Earth Buff` | derived |
| Fire Booster | 72019 | TD11928 (circle r15) |  | AbilityRestriction, MoveSpeed=2, ->s75843, ->s75868 | `e2674 - Player Aura - Fire Aura Debuff` | derived |
| Water Booster | 72105 | TD11928 (circle r15) |  | AbilityRestriction, MoveSpeed=2, ->s75843, ->s75868 | `e2674 - Player Aura - Water Aura Debuff` | derived |
| Air Booster | 72106 | TD11928 (circle r15) |  | AbilityRestriction, MoveSpeed=2, ->s75843, ->s75868 | `e2674 - Player Aura - Air Aura Debuff` | derived |
| Earth Booster | 72108 | TD11928 (circle r15) |  | AbilityRestriction, MoveSpeed=2, ->s75843, ->s75868 | `e2674 - Player Aura - Earth Aura Debuff` | derived |
| Fire Beacon | 72153 | TD11951 (circle r15) |  |  | `e2674 - Stationary Beacon Aura - Fire Beacon Aura` | derived |
| Water Beacon | 72155 | TD11951 (circle r15) |  |  | `e2674 - Stationary Beacon Aura - Water Beacon Aura` | derived |
| Air Beacon | 72156 | TD11951 (circle r15) |  |  | `e2674 - Stationary Beacon Aura - Air Beacon Aura` | derived |
| Earth Beacon | 72157 | TD11951 (circle r15) |  |  | `e2674 - Stationary Beacon Aura - Earth Beacon Aura` | derived |
| Toxic Air | 72234 |   |  | dmg magic 0 | `e2674 - Room Hazard - Damage` | derived |
| Protective Shield | 72243 | TD11896 (circle r15) | cast 2s | ->s72005, despawn | `e2674 - Beacon Aura - Activate Spell - Default` | derived |
| Protective Shield | 72310 | TD11896 (circle r15) |  | ->s75843, ->s75868 | `e2674 - Beacon Aura - Dropped - Fire` | derived |
| Protective Shield | 72311 | TD11896 (circle r15) |  | ->s75843, ->s75868 | `e2674 - Beacon Aura - Dropped - Water` | derived |
| Protective Shield | 72312 | TD11896 (circle r15) |  | ->s75843, ->s75868 | `e2674 - Beacon Aura - Dropped - Earth` | derived |
| Protective Shield | 72313 | TD11896 (circle r15) |  | ->s75843, ->s75868 | `e2674 - Beacon Aura - Dropped - Air` | derived |
| Protective Shield | 72314 | TD11896 (circle r15) | cast 2s | ->s72019, despawn | `e2674 - Beacon Aura - Activate Spell - Fire` | derived |
| Protective Shield | 72315 | TD11896 (circle r15) | cast 2s | ->s72105, despawn | `e2674 - Beacon Aura - Activate Spell - Water` | derived |
| Protective Shield | 72316 | TD11896 (circle r15) | cast 2s | ->s72108, despawn | `e2674 - Beacon Aura - Activate Spell - Earth` | derived |
| Protective Shield | 72317 | TD11896 (circle r15) | cast 2s | ->s72106, despawn | `e2674 - Beacon Aura - Activate Spell - Air` | derived |
| Blast Wave | 72340 |   | cast 0.7s | dmg phys 2, forced move | `e2673 - Crate Destruction - Blast Wave - Base` | derived |
| Heat Wave | 72498 |   | chan 10s | ->s72318, ->s72332, ->s72333, ->s72334 | `Slimy Feast - Heat Wave - Proxy Sets` | derived |
| Splinter | 72945 |   |  | dmg phys 2 | `e2674 - Fire Wave - Stumpkin - Auto-Attack #1` | derived |
| Tree Drop | 72946 |   |  | dmg phys 2 | `e2674 - Fire Wave - Stumpkin - Auto-Attack #2` | derived |
| Growing Purge | 72947 | TD493+3 (cone 8l 30deg x2; cone 8l 60deg x2) | cast 5.5s | dmg phys 2.17, ->s53868, npc delay 1000ms | `e2674 - Fire Wave - Stumpkin - Telegraph #1` | derived |
| Root Eruption | 72948 | TD14289 (circle r9) | cast 2.2s | dmg phys 4.33, Knockback, forced move, npc delay 1000ms, ->s76061 | `e2674 - Fire Wave - Stumpkin - Telegraph #2` | derived |
| Impale | 72956 |   |  | dmg phys 2 | `e2674 - Water Wave - Spikehorde - Auto-Attack #1` | derived |
| Bite | 72957 |   |  | dmg phys 2 | `e2674 - Water Wave - Spikehorde - Auto-Attack #1` | derived |
| Careful Coating | 72958 | TD8344 (cone 7l 200deg) |  | dmg phys 0.42/0.76, npc delay 700ms | `e2674 - Water Wave - Spikehorde - Telegraph #1` | derived |
| Repugnant Flow | 72959 |   | cd 5s | ->s70357 | `e2674 - Water Wave - Spikehorde - Telegraph #2` | derived |
| Tear | 72960 |   |  | dmg phys 2 | `e2674 - Water Wave - Dagun - Auto-Attack #1` | derived |
| Gnash | 72961 |   |  | dmg phys 2 | `e2674 - Water Wave - Dagun - Auto-Attack #2` | derived |
| Howling Shards | 72962 |   | cast 7.666s, chan 10s | Snare 1s, ->s44290, screen fx, npc delay 1000ms | `e2674 - Water Wave - Dagun - Telegraph #1` | derived |
| Ice Shield | 72963 | TD5071 (circle r10) | cast 2s, chan 10s | ->s72182, npc delay 1000ms | `e2674 - Water Wave - Dagun - Telegraph #2` | derived |
| Leaping Slam | 72964 |   |  | dmg phys 1.97, forced move, Knockdown 3s | `e2674 - Water Wave - Dagun - Telegraph #3` | derived |
| Icy Cascade | 72965 |   | cast 1.8s | forced move, ->s44311 | `e2674 - Water Wave - Dagun - Telegraph #4` | derived |
| Impale | 72969 |   |  | dmg phys 2 | `e2674 - Earth Wave - Rockhorde - Auto-Attack #1` | derived |
| Bite | 72970 |   |  | dmg phys 2 | `e2674 - Earth Wave - Rockhorde - Auto-Attack #2` | derived |
| Careful Coating | 72971 | TD8344 (cone 7l 200deg) |  | dmg phys 0.42/0.76, npc delay 700ms | `e2674 - Earth Wave - Rockhorde - Telegraph #1` | derived |
| Repugnant Flow | 72972 |   | cd 5s | ->s70357 | `e2674 - Earth Wave - Rockhorde - Telegraph #2` | derived |
| Pinch | 72973 |   |  | dmg phys 2 | `e2674 - Earth Wave - Spider - Auto-Attack #1` | derived |
| Slice | 72974 |   |  | dmg phys 2 | `e2674 - Earth Wave - Spider - Auto-Attack #2` | derived |
| Burrowed Ambush | 72975 | TD2250+1 (circle r4 x2) | cast 1.8s | dmg phys 4.33, forced move, npc delay 2000ms, InterruptArmor=-1 | `e2674 - Earth Wave - Spider - Telegraph #1` | derived |
| Pincer Flurry | 72976 | TD2705 (cone 10l 40deg) | cast 3s, cd 5s | dmg phys 0.61/0.66/1.41, npc delay 1250ms | `e2674 - Earth Wave - Spider - Telegraph #2` | derived |
| Sharpened Fangs | 72977 | TD7268 (circle r12.5) | cast 2.5s | ->s54580, npc delay 1000ms | `e2674 - Earth Wave - Spider - Telegraph #3` | derived |
| Elemental Bolt | 72978 |   |  | dmg magic 3 | `e2674 - Air Wave - Air Elemental - Auto-Attack #1` | derived |
| Elemental Missile | 72982 |   |  | dmg magic 3 | `e2674 - Air Wave - Air Elemental - Auto-Attack #2` | derived |
| Thunder Bolts | 72983 |   | cast 4s | ->s72984, npc delay 1000ms | `e2674 - Air Wave - Air Elemental - Telegraph #1` | derived |
| Thunder Bolts | 72984 | TD10856+1 (rect 5w x 30l; circle r2) |  | dmg magic 3.25 | `e2674 - Air Wave - Air Elemental - Telegraph #1 (proxy)` | derived |
| Storm Tether | 72985 |   | cast 1s | Tether 6s | `e2674 - Air Wave - Air Elemental - Telegraph #2` | derived |
| Thunder Storm | 72986 | TD10711+1 (circle r8 x2) | cast 5.3s, cd 8s | dmg magic 0.69/0.89/0.98/0.79/0.98, npc delay 1000ms | `e2674 - Air Wave - Air Elemental - Telegraph #3` | derived |
| Wind Bombs | 72987 | TD11039 (circle r3.5) | cast 3s, cd 5s | ->s72988, npc delay 1000ms | `e2674 - Air Wave - Air Elemental - Telegraph #4` | derived |
| Wind Bombs | 72988 | TD11067 (circle r3.5) | cast 0.85s | summon c59444 | `e2674 - Air Wave - Air Elemental - Telegraph #4 (proxy)` | derived |
| Peck | 72990 |   |  | dmg phys 2 | `e2674 - Air Wave - Vulcarrion - Auto-Attack #1` | derived |
| Tear | 72991 |   |  | dmg phys 2 | `e2674 - Air Wave - Vulcarrion - Auto-Attack #2` | derived |
| Keen Talons | 72992 | TD8465+2 (cone 6l 110deg; rect 2.5w x 3.5l; rect 2.5w x 4.5l) |  | dmg phys 0.75/1.45, ->s43759, forced move, npc delay 700ms | `e2674 - Air Wave - Vulcarrion - Telegraph #1` | derived |
| Razor Wind | 72993 | TD8471+3 (circle r2.2; circle r3; circle r2.5; ring 4-6.5) |  | dmg phys 2.17/2.17, dmg magic 1.08, forced move, npc delay 1000ms, ->s76064 | `e2674 - Air Wave - Vulcarrion - Telegraph #2` | derived |
| Repugnant Flow | 72994 | TD8365 (circle r3) | cast 4.334s | forced move, ->s57311, npc delay 1000ms | `e2674 - Water Wave - Spikehorde - Telegraph #2 (proxy)` | derived |
| Repugnant Flow | 72995 | TD8361 (circle r3) |  | dmg phys 2.17 | `e2674 - Water Wave - Spikehorde - Telegraph #2 (proxy)` | derived |
| Moment of Opportunity | 75843 |   |  | Vulnerability 10s, proc, ->s75883, Vulnerability 5s | `e2674 - Creature - Wave Vulnerability` | derived |
| Elemental Overload | 75868 |   |  | prop138=0.5, prop139=0.5, prop140=0.5, scale | `e2674 - Creature - Super Buff` | derived |
| Absorb Shield | 75882 |   |  | absorb | `e2674 - Creature Buff - Absorb Proxy` | derived |
| Moment of Opportunity | 75883 |   |  |  | `e2674 - Creature Buff - Prereq Fluff` | derived |
| Elemental Roulette | 75893 |   | cast 1.5s | ->s72013, npc delay 2000ms, ->s76751 | `e2674 - Mini Boss - All Forms - Telegraph #1` | derived |
| Fire Elemental | 75913 |   |  |  | `e2674 - Mini Boss - Disguise Fire Elemental` | derived |
| Water Elemental | 75914 |   |  |  | `e2674 - Mini Boss - Disguise Water Elemental` | derived |
| Air Elemental | 75915 |   |  |  | `e2674 - Mini Boss - Disguise Air Elemental` | derived |
| Earth Elemental | 75916 |   |  |  | `e2674 - Mini Boss - Disguise Earth Elemental` | derived |
| Blast Back | 75920 | TD14000 (circle r15) | chan 2.5s | dmg magic 1.5, Knockdown 2s, forced move, ->s32475 | `e2674 - Mini Boss - Fire - Telegraph #1` | derived |
| Fire Storm | 75921 | TD14263+1 (circle r10 x2) | cast 2.5s, chan 2.5s | dmg magic 1, ->s32475, npc delay 1500ms | `e2674 - Mini Boss - Fire - Telegraph #2` | derived |
| Lightning Field | 75922 | TD43+4 (square 3w x 3.5l x4; square 3w x 14l) | cast 2s | dmg magic 1.5, npc delay 2000ms, Knockdown 2s, forced move | `e2674 - Mini Boss - Air - Telegraph #1` | derived |
| Conjure Twister | 75924 | TD14065 (circle r9) | cast 3s, chan 2.5s | dmg magic 2, Knockback 3s, ->s38399 | `e2674 - Mini Boss - Air - Telegraph #2` | derived |
| Ice Field | 75925 | TD5817+5 (cone 25l 5deg x4; circle r5 x2) | cd 6s | dmg magic 4.33, npc delay 1500ms, ->s46674 | `e2674 - Mini Boss - Water - Telegraph #1` | derived |
| Cold Snap | 75926 | TD6986+8 (cone 25l 5deg x8; circle r6.5) | chan 2.5s | dmg magic 4.33, npc delay 2000ms | `e2674 - Mini Boss - Water - Telegraph #2` | derived |
| Restless Roots | 75928 | TD5892+2 (cone 16l 75deg; circle r7; cone 27l 5deg) | chan 2.5s | dmg magic 1.08/1.08/1.08/1.08/1.08/1.08, ->s32493, npc delay 1200ms | `e2674 - Mini Boss - Earth - Telegraph #1` | derived |
| Rapid Overgrowth | 75929 | TD5902 (circle r5.5) |  | npc delay 1100ms, ->s50201, ->s51334 | `e2674 - Mini Boss - Earth- Telegraph #2` | derived |
| Root Eruption | 76061 | TD14012 (circle r9) |  | dmg phys DoT 0.75 | `e2674 - Fire Wave - Stumpkin - Telegraph #2 (Field)` | derived |
| Razor Wind | 76064 | TD14024 (circle r6.5) |  | dmg phys DoT 0.75 | `e2674 - Air Wave - Vulcarrion - Telegraph #2 (Field)` | derived |
| Pound | 76215 |   |  | dmg phys 3 | `e2674 - Mini Boss - Melee - Auto-Attack #1` | derived |
| Swat | 76216 |   |  | dmg phys 3 | `e2674 - Mini Boss - Melee - Auto-Attack #1` | derived |
| Pound | 77354 |   |  | dmg phys 3 | `e2674 - Earth Wave - Elemental Biped - Unarmed - Auto-Attack #2` | derived |
| Swat | 77355 |   |  | dmg phys 3 | `e2674 - Earth Wave - Elemental Biped - Unarmed - Auto-Attack #1` | derived |
| Moment of Opportunity | 77988 |   |  | Vulnerability 10s, proc, ->s77991, Vulnerability 5s | `e2674 - Creature - Vulnerability - Self Buff` | derived |
| Elemental Overload | 77989 |   |  | prop138=0.5, prop139=0.5, prop140=0.5, scale | `e2674 - Creature - Super Buff - Self Buff` | derived |
| Moment of Opportunity | 77991 |   |  |  | `e2674 - Creature Buff - Prereq Fluff 2` | derived |

#### Lost and Found: crates (e2673)

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Volatile Goodies | 72299 |   |  | proc | `e2673 - Crate Destruction - Volatile Goodies - Big Crate - Base` | derived |
| Volatile Goodies | 72302 |   |  | dmg phys 3, forced move | `e2673 - Crate Destruction - Volatile Goodies - Crate Opened - Normal` | derived |
| Poison Cloud | 72309 | TD11975 (circle r5) | chan 30s | dmg phys 2 | `e2673 - Crate Destruction - Poison Cloud - Base` | derived |
| Super Buff | 72322 |   |  |  | `e2673 - Crate Destruction - Super Buff - Base` | derived |
| Damage Buff | 72323 |   |  | DmgDealtPhys=0.5, DmgDealtTech=0.5, DmgDealtMagic=0.5 | `e2673 - Crate Destruction - Damage Buff - Base` | derived |
| Healing Buff | 72324 |   |  | prop162=0.5, prop163=0.5 | `e2673 - Crate Destruction - Healing Buff - Base` | derived |
| Speed Buff | 72325 |   |  | MoveSpeed=2, prop129=2 | `e2673 - Crate Destruction - Speed Buff - Base` | derived |
| Defense Buff | 72326 |   |  | DmgTakenPhys=0.5, DmgTakenTech=0.5, DmgTakenMagic=0.5 | `e2673 - Crate Destruction - Defense Buff - Base` | derived |
| Thunderstorm | 72328 |   |  | ->s72329, screen fx, despawn | `e2673 - Crate Destruction - Thunderstorm - Base` | derived |
| Thunderstorm | 72329 | TD11977 (shape6 [3.0, 20.0, 3.0, 0.0]) | cast 1s | dmg phys 3 | `e2673 - Crate Destruction - Thunderstorm - Lightning Strike Proxy` | derived |
| Good Luck | 72330 |   |  |  | `e2673 - Crate Destruction - Good Luck - Base` | derived |
| Bad Luck | 72331 |   |  |  | `e2673 - Crate Destruction - Bad Luck - Base` | derived |
| Volatile Goodies | 72337 | TD12180 (circle r10) | cast 1.75s | forced move | `e2673 - Crate Destruction - Volatile Goodies - Hit Proxy - Explosive` | derived |
| Volatile Goodies | 72338 |   |  | dmg phys 0.45/2 | `e2673 - Crate Destruction - Volatile Goodies - Big Crate - Damage Self` | derived |
| Volatile Goodies | 72339 |   |  |  | `e2673 - Crate Destruction - Volatile Goodies - Timed Explosive - Base` | derived |
| Sickness | 72341 |   |  | ->s72342, summon c68394 | `e2673 - Crate Destruction - Sickness - Base` | derived |
| Sickness | 72342 |   |  | Disorient 5s | `e2673 - Crate Destruction - Sickness - Disorient Proxy` | derived |
| Sickness | 72343 |   |  | Blind 5s | `e2673 - Crate Destruction - Sickness - Blind Proxy` | derived |
| Sickness | 72344 |   |  | Subdue 5s | `e2673 - Crate Destruction - Sickness - Subdue Proxy` | derived |
| Sickness | 72345 |   |  | Knockdown 5s | `e2673 - Crate Destruction - Sickness - Knockdown Proxy` | derived |
| Sickness | 72346 |   |  | Stun 5s | `e2673 - Crate Destruction - Sickness - Stun Proxy` | derived |
| Polymorph | 72361 |   |  | AbilityRestriction, DmgDealtPhys=0.25, DmgDealtTech=0.25, DmgDealtMagic=0.25, DmgTakenPhys=0.5, DmgTakenTech=0.5, DmgTakenMagic=0.5, Tether 15s | `e2673 - Crate Destruction - Polymorph - Base` | derived |
| Ram | 72364 | TD11983 (rect 2.5w x 7.5l) | cast 0.25s, cd 1s | dmg phys 1, forced move | `e2673 - Crate Destruction - Ram - Polymorph - Base` | derived |
| Energy Storm | 72372 | TD11985 (circle r7.5) | cast 1.5s | despawn, ->s77478 | `e2673 - Crate Destruction - Energy Storm - Base` | derived |
| Explosion | 72373 | TD12181 (circle r20) | cast 1.5s | dmg phys 4, forced move | `e2673 - Crate Destruction - Explosion - Base` | derived |
| Time Warp | 72375 | TD11985 (circle r7.5) | cast 0.75s | despawn, MoveSpeed=0.1, screen fx, Grounded | `e2673 - Crate Destruction - Time Warp - Base` | derived |
| Suit Up | 72376 |   | cast 0.5s | DmgDealtPhys=0.5, DmgDealtTech=0.5, DmgDealtMagic=0.5, DmgTakenPhys=0.5, DmgTakenTech=0.5, DmgTakenMagic=0.5, AbilityRestriction 15s | `e2673 - Crate Destruction - Suit Up - Base` | derived |
| Blast | 72377 | TD12148 (circle r10) | cast 0.45s, cd 2s | dmg phys 1, Stun 2s | `e2673 - Crate Destruction - Blast - Base` | derived |
| Bouncing Bomb | 72380 |   |  | proc, ->s72382 | `e2673 - Crate Destruction - Bouncing Bomb - Base` | derived |
| Bouncing Bomb | 72381 |   |  | forced move | `e2673 - Crate Destruction - Bouncing Bomb - Knockback Proxy` | derived |
| Detonate | 72382 | TD11987 (circle r15) | cast 10s | dmg phys 3/2 | `e2673 - Crate Destruction - Detonate - Base` | derived |
| Swipe | 72795 |   | cast 1.4s | dmg phys 1 | `e2673 - Crate Destruction - Swipe - Auto-Attack - Base` | derived |
| Swing | 72796 |   | cast 1.5s | dmg phys 1 | `e2673 - Crate Destruction - Swing - Auto-Attack - Base` | derived |
| Pounce | 72797 | TD12145 (circle r5) | cast 1s | dmg phys 5, forced move, InterruptArmor=1 | `e2673 - Crate Destruction - Pounce - Base` | derived |
| Pinch | 72814 |   | cast 0.533s | dmg phys 3, ->s75312 | `e2673 - Crate Destruction - Pinch - Auto-Attack #1 - Base` | derived |
| Snap | 72815 |   | cast 0.533s | dmg phys 3, ->s75312 | `e2673 - Crate Destruction - Snap - Auto-Attack #2 - Base` | derived |
| Earthquake | 72816 |   | chan 8.25s | ->s77247, npc delay 1000ms | `e2673 - Crate Destruction - Earthquake - Base` | derived |
| Toxic Lance | 72817 | TD12156 (rect 5w x 30l) | chan 5s | dmg phys 1, ->s75312 | `e2673 - Crate Destruction - Toxic Lance - Base` | derived |
| Burrowed Pursuit | 72818 |   | cast 1.5s | ->s72819, summon c63092 | `e2673 - Crate Destruction - Burrowed Pursuit - Base` | derived |
| Burrowed Pursuit | 72819 | TD12157 (shape6 [5.0, 5.0, 10.0, 0.0]) | chan 180s | dmg phys 0.75 | `e2673 - Crate Destruction - Burrowed Pursuit - Channel` | derived |
| Moment of Opportunity | 72820 |   | cast 4.5s | DmgTakenPhys=1.5, proc, DmgTakenTech=1.5, DmgTakenMagic=1.5 | `e2673 - Crate Destruction - Burrowed Pursuit - MoO` | derived |
| Entomb | 72821 |   | cast 1.5s | dmg phys 1, forced move | `e2673 - Crate Destruction - Entomb - Base` | derived |
| Piercing Poison | 72822 |   |  | ->s74702, ->s74703, ->s74704, ->s74705, ->s74706 | `e2673 - Crate Destruction - Piercing Posion - Base` | derived |
| Burrowed Pursuit | 72826 |   |  | ->s72827 | `e2673 - Crate Destruction - Burrowed Pursuit - Activate (Pull)` | derived |
| Burrowed Pursuit | 72827 |   |  | despawn | `e2673 - Crate Destruction - Burrowed Pursuit - CSI` | derived |
| Burrowed Pursuit | 72828 |   |  |  | `e2673 - Crate Destruction - Burrowed Pursuit - CSI Failure` | derived |
| Earthquake | 72829 |   |  |  | `e2673 - Crate Destruction - Earthquake - Fluff Counter` | derived |
| Earthquake | 72831 |   |  |  | `e2673 - Crate Destruction - Earthquake - Remove Fluff Counter` | derived |
| Burrowed Pursuit | 72837 |   |  | despawn | `e2673 - Crate Destruction - Burrowed Pursuit - Remove Base` | derived |
| Entomb | 72844 |   |  | Disable 20s, Knockdown 20s | `e2673 - Crate Destruction - Entomb - CC Proxy` | derived |
| Entomb | 72848 |   |  | despawn | `e2673 - Crate Destruction - Entomb - Despawn Proxy` | derived |
| Beam | 73016 | TD12235 (rect 10w x 15l) | cast 0.3s, chan 0.9s, cd 6s | dmg phys 1.5 | `e2673 - Crate Destruction - Beam - Base` | derived |
| Wrath of the Crate God | 74697 |   |  | DmgDealtPhys=0.2, DmgDealtTech=0.2, DmgDealtMagic=0.2 | `e2673 - Crate Destruction - Wrath of the Crate God - Base` | derived |
| Splinters | 74698 |   | cast 0.35s | dmg phys 4 | `e2673 - Crate Destruction - Splinters - Base` | derived |
| Ring Out | 75292 |   |  | forced move, AbilityRestriction 5s, prop134=0.1, proc, teleport WL47544 | `e2673 - Crate Destruction - Ring Out - Base` | derived |
| Ring Out | 75293 |   |  | dmg phys 0.35 | `e2673 - Crate Destruction - Ring Out - PBAE` | derived |
| [HIDDEN] Earthquake | 75297 |   |  |  | `e2673 - Crate Destruction - Earthquake - Sigw Proxy` | derived |
| Piercing Poison | 75308 |   |  |  | `e2673 - Crate Destruction - Piercing Poison - Buff Stacks` | derived |
| Shield | 75310 | TD13755 (circle r10) | chan 5s, cd 10s | DmgTakenPhys=0.99, DmgTakenTech=0.99, DmgTakenMagic=0.99 | `e2673 - Crate Destruction - Shield - Base` | derived |
| Piercing Poison | 75312 |   |  | ->s72822, ->s75308 | `e2673 - Crate Destruction - Piercing Poison - Buff Stacks` | derived |
| Crush | 75322 |   |  | dmg phys 4, DmgTakenPhys=0.3, DmgTakenTech=0.3, DmgTakenMagic=0.3 | `e2673 - Crate Destruction - Crush - Base` | derived |
| Burrowed Pursuit | 76752 |   |  |  | `e2673 - Crate Destruction - Burrowed Pursuit - Base` | derived |
| Burrowed Pursuit | 76755 |   |  |  | `e2673 - Crate Destruction - Burrowed Pursuit - Remove Marks` | derived |
| Burrowed Pursuit | 76756 |   | cast 0.5s | forced move, ->s76757, npc delay 1500ms | `e2673 - Crate Destruction - Burrowed Pursuit - Move Towards Target` | derived |
| Burrowed Pursuit | 76757 | TD12157 (shape6 [5.0, 5.0, 10.0, 0.0]) | cast 1s | dmg phys 4 | `e2673 - Crate Destruction - Burrowed Pursuit - Damage` | derived |
| Bash | 76784 |   |  | dmg phys 1 | `e2673 - Crate Destruction - Bash - Base` | derived |
| Report in Triplicate! | 76785 | TD14206 (square 7.5w x 7.5l) | cast 1s | dmg phys 4, Stun 2s, npc delay 1000ms | `e2673 - Crate Destruction - Report in Triplicate! - Base` | derived |
| Moment of Opportunity | 77015 |   | cd 3s | Vulnerability 4s, proc | `e2673 - Crate Destruction - MoO - With Points` | derived |
| Earthquake | 77247 |   | cast 0.4s | dmg phys 2.5, forced move, AbilityRestriction 0.8s | `e2673 - Crate Destruction - Earthquake - Damage and CC Proxy` | derived |
| Shield | 77286 |   |  | Hold 5s | `e2673 - Crate Destruction - Shield - Hold Proxy` | derived |
| Shield | 77287 |   |  |  | `e2673 - Crate Destruction - Shield - Remove Hold Proxy` | derived |
| Shield | 77288 |   |  |  | `e2673 - Crate Destruction - Shield - Remove Channel` | derived |
| Energy Storm | 77478 |   |  | dmg tech 1 | `e2673 - Crate Destruction - Energy Storm - Damage Proxy` | derived |
| Medicine | 77509 | TD14403 (cross 10w x 4l) | cast 2s | ->s77510 | `e2673 - Crate Destruction - Medicine - Base` | derived |
| Medicine | 77510 |   |  | despawn | `e2673 - Crate Destruction - Medicine - Debuff Removal and Despawn` | derived |
| Medicine | 77512 |   |  | forced move | `e2673 - Crate Destruction - Medicine - Knock Random` | derived |

#### Destruct-O-Derby: tanks (e2676)

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Damaged Goods | 72266 |   | chan 180s |  | `e2676 - Tank Destruction - Visual Fluff (Proxy)` | derived |
| Explosion | 72267 |   | cast 0.5s | dmg phys 1.25 | `e2676 - Tank Destruction - Explosion` | derived |
| Blast | 72615 |   |  | dmg tech 2.5 | `e2676 - Turret - Auto-Attack #1` | derived |
| Incinerate | 72616 | TD12076 (cone 100l 30deg) | cast 2s | dmg tech 0.75/2.5/1, ->s72628, npc delay 1000ms, ->s77314 | `e2676 - Turret - Line Attack (Proxy)` | derived |
| Incinerate | 72618 | TD12077 (cone 100l 30deg) | cast 3s |  | `e2676 - Turret - Line Attack (Base)` | derived |
| On Fire | 72628 |   |  | dmg magic DoT 0/0 | `e2676 - Incinerate - Debuff` | derived |
| Incinerate | 73086 | TD12258 (cone 100l 30deg) |  | dmg tech DoT 0.39 | `e2676 - Turret - Line Attack (Field)` | derived |
| Damaged Goods | 73156 | TD9537 (circle r200) |  | ->s72267 | `e2676 - Tank Destruction - Visual Fluff (Base)` | derived |
| Explicit Menace Paralysis | 76249 |   |  | dmg tech 2, Stun 5s | `e2676 - Tank - Mine Explosion (Proxy)` | derived |
| Explicit Menace Paralysis | 76250 | TD14070 (circle r25) | cast 2.5s | ->s76249, npc delay 1000ms | `e2676 - Tank - Mine Explosion (Base)` | derived |
| Pulse Burst | 76251 | TD14079+4 (circle r4; cone 25l 65deg x4) | cast 2.7s | dmg tech 2.5, forced move, Knockdown 2s | `e2676 - Tank - PBAE Explosion (proxy 1)` | derived |
| Missile Swarm | 76252 |   | cast 2.733s | ->s76348, ->s76349, ->s76350, ->s76351, ->s76352, ->s76353 | `e2676 - Tank - Tracking Missiles (Base)` | derived |
| Pulse Burst | 76276 |   |  | ->s76251 | `e2676 - Tank - PBAE Explosion (Base)` | derived |
| No Damage | 76316 |   |  |  | `e2676 - Tank - Fluff Attack` | derived |
| Missile Swarm | 76348 | TD2259 (circle r2) | chan 5s | ->s76354 | `e2676 - Tank - Tracking Missiles (P1)` | derived |
| Missile Swarm | 76349 | TD2259 (circle r2) | chan 5s | ->s76354 | `e2676 - Tank - Tracking Missiles (P2)` | derived |
| Missile Swarm | 76350 | TD2259 (circle r2) | chan 5s | ->s76354 | `e2676 - Tank - Tracking Missiles (P3)` | derived |
| Missile Swarm | 76351 | TD2259 (circle r2) | chan 5s | ->s76354 | `e2676 - Tank - Tracking Missiles (P4)` | derived |
| Missile Swarm | 76352 | TD2259 (circle r2) | chan 5s | ->s76354 | `e2676 - Tank - Tracking Missiles (P5)` | derived |
| Missile Swarm | 76353 | TD2259 (circle r2) | chan 5s | ->s76354 | `e2676 - Tank - Tracking Missiles (P6)` | derived |
| Missile Swarm | 76354 | TD3440 (circle r2) |  | dmg tech 1.5 | `e2676 - Tank - Tracking Missiles (Damage)` | derived |
| Moment of Opportunity | 77314 |   |  | Vulnerability 15s, proc | `e2676 - Tank - Turret Vulnerability` | derived |
| Overheated | 77315 |   |  |  | `e2676 - Tank - MOO Prereq Fluff` | derived |
| Heal | 77333 |   |  | heal | `e2676 - Turret - Combat Heal` | derived |
| Discharge | 79309 | TD14874+4 (ring 7-11; ring 11-15; ring 15-20; ring 20-25; circle r25) | cast 2.5s, cd 10s | dmg tech DoT 5, forced move | `e2676 - Tank - Discharge (base)` | derived |

#### H.M.S. Phineas: marauders (e2677)

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Cosmic Kick | 71680 |   |  | ->s71682, ->s71910, ->s71934, ->s71935 | `e2677 - Super Smash - Smash - Base` | derived |
| Cosmic Kick | 71682 | TD11846 (cone 5l 135deg) | cast 0.5s, cd 3s | ->s71984 | `e2677 - Super Smash - Smash - Smash - Combo Step 1` | derived |
| Smash Action Bar | 71690 |   |  |  | `e2677 - Super Smash - Smash Action Bar - Base` | derived |
| Combo | 71783 |   |  | DmgDealtPhys=0.03, DmgDealtTech=0.03, DmgDealtMagic=0.03, MoveSpeed=0.01, ->s71802, DmgTakenPhys=-0, DmgTakenTech=-0, DmgTakenMagic=-0 | `e2677 - Super Smash - Combo - Base` | derived |
| Combo | 71785 |   |  | proc | `e2677 - Super Smash - Combo - Combo Tracker` | derived |
| Combo | 71787 |   |  |  | `e2677 - Super Smash - Combo - Remove Combo` | derived |
| Combo | 71802 |   |  | ->s71823 | `e2677 - Super Smash - Combo - Combo Timer` | derived |
| Smash | 71852 |   |  | MoveSpeed=5, MoveSpeed=4 | `e2677 - Super Smash - Smash - Knockout Speed Boost` | derived |
| Smash | 71854 | TD11781 (circle r2.5) |  |  | `e2677 - Super Smash - Smash - Knockout Aura` | derived |
| Bombardment | 71885 |   |  |  | `e2677 - Super Smash - Bombardment - Base` | derived |
| Bombardment | 71886 | TD11794 (circle r1) | cast 2s | dmg phys 1.5 | `e2677 - Super Smash - Bombardment - Damage Proxy` | derived |
| Bombardment | 71892 | TD11794 (circle r1) | cast 2s | dmg phys 1.5 | `e2677 - Super Smash - Bombardment - Damage Proxy` | derived |
| Bombardment | 71893 | TD11794 (circle r1) | cast 2s | dmg phys 1.5 | `e2677 - Super Smash - Bombardment - Damage Proxy` | derived |
| Bombardment | 71894 | TD11794 (circle r1) | cast 2s | dmg phys 1.5 | `e2677 - Super Smash - Bombardment - Damage Proxy` | derived |
| Bombardment | 71895 | TD11794 (circle r1) | cast 2s | dmg phys 1.5 | `e2677 - Super Smash - Bombardment - Damage Proxy` | derived |
| Drop Pod | 71896 | TD11795 (circle r20) | cast 5s | dmg phys 6 | `e2677 - Super Smash - Drop Pod - Base` | derived |
| Bombardment | 71897 |   |  | ->s71886 | `e2677 - Super Smash - Bombardment - Proxy Random TPAE` | derived |
| Smash | 71910 |   |  | forced move, ->s71934, ->s71935 | `e2677 - Super Smash - Smash - Combo Teleport` | derived |
| Smash | 71912 | TD11814 (cone 200l 22.5deg) |  | ->s71913, Knockdown | `e2677 - Super Smash - Smash - Distance Cone to Ships` | derived |
| Smash | 71913 |   |  | forced move | `e2677 - Super Smash - Smash - Ship Damage and Forced Move` | derived |
| Smash | 71931 |   |  | ->s71913 | `e2677 - Super Smash - PBAE Ship Combo Bounce` | derived |
| Smash | 71932 |   |  |  | `e2677 - Super Smash - Miss All Decrease Combo` | derived |
| Smash | 71934 | TD11848 (cone 5l 135deg) | cast 2s | ->s71984 | `e2677 - Super Smash - Smash - Smash - Combo Step 2` | derived |
| Smash | 71935 | TD11849 (cone 5l 135deg) | cast 1.5s | ->s71984 | `e2677 - Super Smash - Smash - Smash - Combo Step Max` | derived |
| Smash | 71984 | TD11847 (cone 5l 135deg) |  |  | `e2677 - Super Smash - Smash - Miss All Check` | derived |
| Smash | 71992 |   |  | dmg phys 2, scale | `e2677 - Super Smash - Smash - Miss All Kill Smashed Unit` | derived |
| Right Hook | 72026 |   |  | dmg phys 1.5 | `e2677 - Super Smash - Light Marauder - Right Hook - Auto-Attack - Base` | derived |
| Left Jab | 72470 |   |  | dmg phys 1.5 | `e2677 - Super Smash - Light Marauder - Left Jab - Auto-Attack - Base` | derived |
| Shock Pulse | 72471 |   |  | dmg phys 2.25 | `e2677 - Super Smash - Medium Marauder - Shock Pulse - Auto-Attack - Base` | derived |
| Blast Canister | 72472 |   |  | dmg phys 2.25 | `e2677 - Super Smash - Medium Marauder - Blast Canister - Auto-Attack - Base` | derived |
| Ripper | 72473 | TD12020 (cone 12l 60deg) |  | dmg phys 1.5 | `e2677 - Super Smash - Heavy Marauder - Ripper - Auto-Attack - Base` | derived |
| Shredder Slice | 72474 | TD12020 (cone 12l 60deg) |  | dmg phys 1.5 | `e2677 - Super Smash - Heavy Marauder - Shredder Slice - Auto-Attack - Base` | derived |
| Blaster Shot | 72476 |   | cast 0.25s | dmg phys 2.5 | `e2677 - Super Smash - CC Marauder - Blaster Shot - Auto-Attack - Base` | derived |
| Zap Charge | 72477 |   | cast 0.25s | dmg phys 2.5 | `e2677 - Super Smash - CC Marauder - Zap Charge - Auto-Attack - Base` | derived |
| Uppercut | 72478 | TD12016 (cone 8l 60deg) | cast 1s | dmg phys 2.5, forced move | `e2677 - Super Smash - Uppercut - Base` | derived |
| Blast Back | 72479 | TD12024+3 (square 15w x 2.5l x2; square 2.5w x 15l x2) | cast 1.5s | dmg tech 6, forced move | `e2677 - Super Smash - Blast Back - Base` | derived |
| Explosive Shot | 72480 | TD12017 (circle r7.5) | cast 1.5s | ->s72481, forced move | `e2677 - Super Smash - Explosive Shot - Base` | derived |
| Explosive Shot | 72481 | TD12017 (circle r7.5) |  | ->s72482 | `e2677 - Super Smash - Explosive Shot - Channel Proxy` | derived |
| Explosive Shot | 72482 |   |  | dmg tech 6 | `e2677 - Super Smash - Explosive Shot - Explosion Proxy` | derived |
| Ravager | 72483 | TD12018 (circle r10) | cast 1.5s | dmg phys 3, forced move, Snare 5s, screen fx, npc delay 1000ms | `e2677 - Super Smash - Ravager - Base` | derived |
| Power Rush | 72485 |   | cast 11.5s | ->s72486, proc, MoveSpeed=2 | `e2677 - Super Smash - Power Rush - Base` | derived |
| Power Rush | 72486 | TD12019 (shape6 [5.0, 20.0, 10.0, 0.0]) |  | dmg phys DoT 3, ->s76293 | `e2677 - Super Smash - Power Rush - Aura Proxy` | derived |
| Field Capacitor | 72487 |   |  | prop41=7500 | `e2677 - Suepr Smash - Field Capacitor - Base` | derived |
| Insanity Grenade | 72489 | TD12021 (circle r5) | cast 1s | ->s72490 | `e2677 - Super Smash - Insanity Grenade - Base` | derived |
| Insanity Grenade | 72490 | TD12022 (circle r5) |  | dmg tech 5.5, Disorient 7.5s | `e2677 - Super Smash - Insanity Grenade - Damage Proxy` | derived |
| Undercut | 72491 | TD12023 (circle r5) | cast 1s | dmg tech 7, forced move, Subdue 5s, npc delay 1000ms | `e2677 - Super Smash - Undercut - Base` | derived |
| Low Gravity | 73048 |   |  | prop130=0.25 | `e2677 - Super Smash - Low Gravity - Base` | derived |
| Power Rush | 73071 |   | cd 3s | ->s75800 | `e2677 - Super Smash - Power Rush - OnInterrupt Proc` | derived |
| Accelerated Eradication | 73083 |   |  |  | `e2677 - Super Smash - Accelerated Eradication - Base - PO 2952` | derived |
| Wobbly | 73121 |   |  |  | `e2677 - Super Smash - Wobbly (Exposed) - Base` | derived |
| Moment of Opportunity | 75800 |   | cd 5s | Vulnerability 4s, proc | `e2677 - Super Smash - MoO - Base` | derived |
| Second Wind | 75801 |   |  | heal, forced move | `e2677 - Super Smash - Second Wind - HoT` | derived |
| Power Rush | 76270 |   |  |  | `e2677 - Super Smash - Power Rush - Remove Aura` | derived |
| Power Rush | 76293 |   |  | Knockdown 2.5s | `e2677 - Super Smash - Power Rush - Knockdown Proxy` | derived |
| Smash | 76309 |   |  | dmg phys 2, forced move, scale | `e2677 - Super Smash - Smash - No Target Knockout Target` | derived |
| [HIDDEN] Check Shield Threshold | 76313 |   |  | proc | `e2677 - Super Smash - Check Shield Threshold - Base` | derived |
| [HIDDEN] Check CC Proc | 76314 |   |  | proc | `e2677 - Super Smash - Check CC Proc - Base` | derived |
| [HIDDEN] Check Thresholds | 76315 |   |  |  | `e2677 - Super Smash - Check Thresholds - Base` | derived |
| Second Wind | 76701 |   |  | ->s75801 | `e2677 - Super Smash - Second Wind - Base` | derived |
| Giant Orange Weakspot | 77037 |   |  |  | `e2677 - Super Smash - Giant Orange Weakspot - Base` | derived |
| Explosive Shot | 77059 |   |  | ->s72480 | `e2677 - Super Smash - Explosive Shot - Target Select` | derived |
| Smash Scale | 78384 |   |  | scale | `e2677 - Super Smash - Smash Scale - Base` | derived |
| [DNT] Signal World for Super Smash | 83283 |   |  |  | `e2677 - Signal World for Super Smash Vulnerability Check` | derived |

#### Squirg holdout and Bubbles

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Combustion | 72102 | TD11931 (circle r10) | cast 1.5s | dmg phys 8 | `Squirg - Skug Queen - Combustion` | derived |
| Squirg Onslaught | 72112 |   | cast 3.5s | summon c62371, npc delay 1000ms | `Squirg - Skug Queen - Squirg Onslaught - Summon` | derived |
| Squirg Burst | 72114 | TD13692 (circle r5) | cast 0.8s | dmg phys 15/2 | `Squirg - Squirg Bomber - Squirg Burst` | derived |
| Maw Bite | 72116 |   |  | dmg phys 1 | `Squirg - Skug Queen - Auto-Attack #1` | derived |
| Maw Chomp | 72117 |   |  | dmg phys 1 | `Squirg - Skug Queen - Auto-Attack #2` | derived |
| Knock Random | 72118 |   |  | forced move, npc delay 2000ms | `Squirg - Knock Random` | derived |
| Punch | 72135 |   |  | dmg phys 1 | `Squirg Zombie - Auto Attack #1` | derived |
| Jab | 72136 |   |  | dmg phys 1 | `Squirg Zombie - Auto Attack #2` | derived |
| Swipe | 72137 | TD11932 (cone 20l 95deg) | cast 0.7s | dmg phys 1.75 | `Squirg - Gorganoth - Auto-Attack #1 L2R` | derived |
| Swipe | 72138 | TD11932 (cone 20l 95deg) | cast 0.7s | dmg phys 1.75 | `Squirg - Gorganoth - Auto-Attack #2 R2L` | derived |
| Pulverize | 72140 |   | cast 15s | dmg phys 2, ->s75104, npc delay 2000ms | `Squirg - Gorganoth - Pulverize` | derived |
| Pulverize | 72142 |   | cast 0.6s | dmg phys 5, ->s75104 | `Squirg - Gorganoth - Pulverize - Part 2` | derived |
| Baneful Jab | 72166 | TD4433+1 (cone 2.7l 55deg; rect 2w x 3l) |  | dmg phys 1/2, npc delay 1000ms | `Squirg - Zombie - Baneful Jab` | derived |
| Toxic Fling | 72167 | TD4435+2 (rect 1w x 16l x2; rect 1w x 19l) | cast 2.4s | dmg phys 3.5, npc delay 500ms | `Squirg - Zombie - Toxic Fling` | derived |
| Ink Burst | 72168 | TD4438+7 (cone 6l 25deg x8) | cast 3.9s | dmg phys 4, npc delay 1000ms | `Squirg - Zombie - Ink Burst` | derived |
| Force Ink | 72169 | TD4474+1 (rect 2w x 15l; circle r2) |  | dmg phys 1/2, npc delay 1000ms | `Squirg - Zombie - Force Ink` | derived |
| Belch | 72181 | TD11954 (circle r3) | cast 0.5s | ->s72185, npc delay 1000ms | `Squirg - Skug Queen - Belch` | derived |
| Belch | 72185 | TD11955 (circle r3) |  | dmg phys 2 | `Squirg - Skug Queen - Belch - Proxy` | derived |
| Squirg Toss | 72191 | TD11956 (circle r3) | cast 0.5s | ->s72194 | `Squirg - Gorganoth - Squirg Toss` | derived |
| Knock Up | 72193 |   |  | forced move | `Squirg - Knock Up` | derived |
| Leeching Squirg | 72194 |   |  | dmg phys DoT 0.1/0.2/0.4/0.6/0.8/1/1.2/1.4/1.6/1.8/2, Disorient 10s | `Squirg - Squirg Toss - Leeching Squirg` | derived |
| Call of the Squirg | 72196 |   | cast 3s, chan 55s | npc delay 2000ms | `Squirg - Gorganoth - Call of the Squirg` | derived |
| Pulverize - Challenge Signal | 75104 |   |  |  | `Squirg - Gorganoth - Pulverize - Challenge Signal` | derived |
| Pulverize - Challenge Signal | 75106 |   |  |  | `Squirg - Gorganoth - Pulverize - Challenge Signal - Success` | derived |
| One-Ton Bounce | 75117 |   | cast 2s | dmg phys 2, Stun 2.5s, forced move | `Squirg - Skug Queen - One-Ton Bouce` | derived |
| Sticky Spit | 75118 | TD7535 (rect 5w x 18.5l) | cast 2.7s | dmg phys 3.5, ->s75119, npc delay 1000ms | `Squirg - Skug Queen - Sticky Spit - LAE` | derived |
| Sticky Spit | 75119 |   |  | Snare 15s, screen fx | `Squirg - Skug Queen - Sticky Spit` | derived |
| Squirg Onslaught - Challenge | 75127 |   |  |  | `Squirg - Skug Queen - Squirg Onslaught - Challenge Signal` | derived |
| Gorganoth - Init | 75288 |   |  | npc delay 5000ms, MoveSpeed=0 | `Squirg - Gorganoth - Init` | derived |
| Moment of Opportunity | 76675 |   | cd 3s | Vulnerability 4s, proc | `Squirg - Gorganoth - Pulverize - MoO - BEAX` | derived |
| Drink | 79328 |   |  |  | `Activate - Achievement 5881 - Squirg Tea Party` | derived |

#### Proto-Plunge and critters

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Jump Buff | 71495 |   |  | prop129=5, prop134=0 | `Divekick - Jump Buff` | derived |
| Power Plunge | 71497 | TD11724+2 (circle r2; shape6 [4.0, 200.0, 4.0, 0.0]; shape6 [2.0, 4.0, 2.0, 0.0]) | cd 1s | MoveSpeed=8, prop130=30, proc | `Divekick - Power Plunge - Dive` | derived |
| Divekick Removal | 71499 |   | cd 1s |  | `Divekick - Divekick Removal` | derived |
| Kick | 71505 |   | cd 1s | ->s71532 | `Divekick - Kick` | derived |
| Kick | 71532 |   | cd 1s | dmg phys 2/2, ->s72009, ->s71603, Interrupt, ->s72770 | `Divekick - Bounce - Signal` | derived |
| Aura Duration Fluff | 71560 |   | chan 180s |  | `Divekick - Aura Duration Fluff` | derived |
| Dive Power | 71603 |   |  |  | `Divekick - Dive Power` | derived |
| Divekick Telegraph | 71711 | TD11753 (shape6 [4.0, 200.0, 4.0, 0.0]) |  |  | `Divekick - Divekick Telegraph` | derived |
| Bounce | 71951 |   |  | forced move | `Divekick - Bounce` | derived |
| Hardened Shell | 71955 |   |  |  | `Divekick - Thick Skinned - Cuboar` | derived |
| Remove Hardened Shell | 71961 |   |  | ->s72042 | `Divekick - Remove Hardened Shell` | derived |
| Impale | 71967 |   |  | dmg phys 1 | `Divekick - Spikehorde - Auto-Attack #1` | derived |
| Bite | 71968 |   |  | dmg phys 1 | `Divekick - Spikehorde - Auto-Attack #2` | derived |
| Incapacitated | 71976 |   |  |  | `Divekick - Incapacitated` | derived |
| Bounce | 72009 | TD11753 (shape6 [4.0, 200.0, 4.0, 0.0]) |  |  | `Divekick - Bounce - Fluff` | derived |
| Hardened Shell | 72028 |   |  |  | `Divekick - Thick Skinned - Cubig` | derived |
| Remove Everything | 72029 |   |  | ->s72034 | `Divekick - Remove Everything` | derived |
| Remove Dive Power | 72034 |   |  | ->s72764 | `Divekick - Remove Dive Power` | derived |
| Moment of Opportunity | 72042 |   | cd 3s | Vulnerability 4s, proc | `Divekick - MoO - 4s` | derived |
| Hardened Shell Proc | 72055 |   |  | proc | `Divekick - Green Spikehorde - Proc` | derived |
| Tormenting Twister | 72073 | TD11905 (shape6 [6.0, 60.0, 6.0, 0.0]) | chan 8s | dmg magic 2, forced move | `Divekick - Tormenting Twister` | derived |
| Hardened Shell | 72077 |   |  |  | `Divekick - Hardened Shell - Green Spikehorde` | derived |
| Healing Touch | 72078 |   |  | heal | `Divekick - Healing Touch - Green Spikehorde` | derived |
| Surge | 72088 |   |  | Disable 1.999s, ->s72089, forced move | `Divekick - Surge` | derived |
| Surge | 72089 |   |  | forced move | `Divekick - Surge - Shove` | derived |
| Explode | 72357 | TD12261 (circle r10) | cast 1.5s, cd 3s | dmg phys 14.5/1.1/0.4/1.5, Knockdown 2s | `Critter - Splorg - Explode` | derived |
| Force Gib Small | 72369 |   |  |  | `Critter - Force Gib Small` | derived |
| Force Gib Medium | 72370 |   |  |  | `Critter - Force Gib Medium` | derived |
| Cooldown Reset | 72378 |   |  |  | `Critter - Cooldown Reset` | derived |
| Combo Counter | 72379 |   |  |  | `Critter - Combo Counter` | derived |
| Knock To | 72658 |   |  | forced move, ->s72009, ->s72770 | `Divekick - Knock To - Drop Off Loc` | derived |
| Failsafe - Fluff | 72763 |   |  |  | `Divekick - Failsafe - Fluff` | derived |
| Kick - Miss Signal | 72764 |   | cd 1s |  | `Divekick - Kick - Miss Signal` | derived |
| Move Speed Buff | 72770 |   |  | MoveSpeed=3.5 | `Divekick - Move Speed Buff` | derived |
| Shriek | 72800 |   |  | forced move | `Divekick - Vulcarrion - Shriek` | derived |
| Speed Boost | 72805 |   |  | MoveSpeed=1.1 | `Divekick - Vulcarrion - Speed Boost` | derived |
| Enhanced Dive Power | 72825 |   |  |  | `Divekick - Enhanced Dive Power` | derived |
| Initial Proc | 72914 |   |  | proc | `Critter - Initial Proc` | derived |
| Signal World: Initialize | 72915 |   |  |  | `Critter - Signal World - Initialize` | derived |
| Taunt Proc | 73084 |   |  | proc | `Critter - Taunt Proc` | derived |
| Taunted | 73085 |   |  |  | `Critter - Taunted Proxy` | derived |
| Proto-Stim | 73087 |   |  | proc | `Critter - Proto-Stim Proc` | derived |
| Proto-Stim | 73088 |   |  | MoveSpeed=0.5, DmgDealtPhys=0.2, DmgDealtTech=0.2, DmgDealtMagic=0.2, ->s73114 | `Critter - Proto-Stim` | derived |
| Explode | 73096 | TD11982 (circle r10) | cast 20s | ->s72357 | `Critter - Splorg - Explode - Base` | derived |
| OnHeal Proc | 73106 |   |  | proc | `Critter - OnHeal Proc` | derived |
| Grant Buff | 73107 |   |  | ->s73087 | `Critter - OnHeal Proc - Grant Buff` | derived |
| Proto-Stim | 73114 |   |  |  | `Critter - Proto-Stim - VFX Fluff` | derived |
| Carrot: OnHit Proc | 73145 |   |  | proc | `Critter - OnHit Proc - Give Money` | derived |
| Give Money | 73146 |   |  |  | `Critter - Give Money` | derived |
| Tear | 75270 |   |  | dmg phys 1.5 | `Critter - Ravenok - Auto-Attack #1` | derived |
| Swipe | 75271 |   |  | dmg phys 1.5 | `Critter - Ravenok - Auto-Attack #2` | derived |
| Crush | 75273 | TD14871 (circle r4.5) |  | proc | `Critter - Ravenok - Crush - Base` | derived |
| Crush | 75278 | TD13742 (circle r4.5) | cast 0.25s | dmg phys 1.5/3 | `Critter - Ravenok - Crush - Proxy` | derived |
| Spikehorde Retaliation | 76747 |   |  | Disorient 8s | `Divekick - Spikehorde Retaliation - BEAX` | derived |
| Lay Eggs | 77267 |   | cast 7.3s | ->s77274, ->s77276 | `Critter - Ravenok - Lay Eggs - Base - BEAX` | derived |
| Grow | 77272 |   |  | scale | `Critter - Ravenok - Grow - Base - BEAX` | derived |
| Lay Eggs | 77274 |   |  |  | `Critter - Ravenok - Lay Eggs - Egg 1 - BEAX` | derived |
| Lay Eggs | 77276 |   |  |  | `Critter - Ravenok - Lay Eggs - Egg 2 - BEAX` | derived |
| Tasty Jabbits | 77290 |   |  |  | `Critter - Ravenok - Tasty Jabbits - BEAX` | derived |
| Pounce | 77293 | TD14303+1 (circle r8 x2) | cast 0.5s, cd 1s | dmg phys 2.5, forced move, MoveSpeed=0 | `Critter - Ravenok - Pounce - Base - BEAX` | derived |
| Chomp | 77309 | TD14304 (cone 8l 75deg) | cast 0.35s | dmg phys 2.5 | `Critter - Ravenok - Chomp - Base - BEAX` | derived |
| Rush | 77312 | TD14307+5 (rect 4w x 25l; rect 4w x 5l x5) | cd 1s | dmg phys 2.5, forced move | `Critter - Ravenok - Rush - Base - BEAX` | derived |

#### Other [UP]

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Food Pickup | 71171 |   |  | forced move, teleport WL45907, despawn, scale | `Slimy Feast - Food Pickup` | derived |
| Food Aura | 71173 | TD11563 (circle r2) | cast 5s | ->s71171 | `Slimy Feast - Food Aura` | derived |
| Tri Burst | 71198 | TD11605+2 (cone 7.5l 60deg x3) | cast 1.5s | dmg tech 2.25, ->s71291, ->s76833 | `e2680 - Vending Machine - Tri Burst - Base` | derived |
| Protostar Intern | 71425 |   |  | Snare, forced move, AbilityRestriction | `e2675 - Hut-Hut - Football - Give Action Set` | derived |
| Moment of Opportunity | 71490 |   | cd 3s | Vulnerability 4s, proc, ->s75065, ->s71286, ->s79327, ->s79325 | `e2680 - Vending Machine - MoO - Base` | derived |
| Cosmic Kick | 71683 | TD11795 (circle r20) | cast 1s, cd 3s |  | `e2677 - Super Smash - Smash - Smash - Combo Step 1` | derived |
| Combo | 71823 |   |  | ->s71802 | `e2677 - Super Smash - Combo - Combo Timer` | derived |
| Shield Matrix | 72619 | TD12079 (cone 50l 90deg) | cast 0.5s | DeTaunt | `e2678 - Sneaky Prison - Shield Matrix - Quadrant Protection Aura` | derived |
| Bounce | 72785 |   |  | forced move | `Divekick - Bounce` | derived |
| Volatile Goodies | 72968 |   |  |  | `e2673 - Crate Destruction - Volatile Goodies - Timed Explosive - Base` | derived |
| Pounce | 72999 | TD12223 (circle r10) | cast 3s | dmg phys 7.5, forced move, InterruptArmor=3 | `e2673 - Crate Destruction - Pounce - Base` | derived |
| Proto-Coin - Collect - White | 73131 |   |  |  | `Proto-Coin - Collect - White - Base` | derived |
| Piercing Poison | 74702 |   |  | dmg phys 0.15 | `e2673 - Crate Destruction - Piercing Posion - Base` | derived |
| Proto-Coin - Vacuum Loot | 75177 |   |  |  | `Proto-Coin - Vacuum Loot - Base` | derived |
| Initiate the Protogames | 75609 |   |  |  | `Initiate the Protogames - w2980 - HCon` | derived |
| Fatigue | 75668 |   |  | Snare 30s | `e2675 - Lineman - Health Threshold Debuff - Snare Root Heal` | derived |
| Elemental Roulette | 75949 |   | cast 1.5s | ->s72014, npc delay 0ms, ->s76751 | `e2674 - Mini Boss - All Forms - Telegraph #1` | derived |
| Proto-Coin - Collect - Green | 76180 |   |  |  | `Proto-Coin - Collect - Green - Base` | derived |
| Proto-Coin - Collect - Blue | 76181 |   |  |  | `Proto-Coin - Collect - Blue - Base` | derived |
| Proto-Coin - Collect - Purple | 76182 |   |  |  | `Proto-Coin - Collect - Purple - Base` | derived |
| Low Gravity | 76214 |   |  |  | `003 and 021 - Low Gravity Space Helmet - HCon` | derived |
| Proto-Coin - Collect - Orange | 76574 |   |  |  | `Proto-Coin - Collect - Orange - Base` | derived |
| Proto-Coin - Collect - Red | 76575 |   |  |  | `Proto-Coin - Collect - Red - Base` | derived |
| Absorb Shield | 76819 |   |  | absorb | `e2674 - Creature Buff - Absorb Proxy` | derived |
| Moment of Opportunity | 77016 |   | cd 3s | Vulnerability 4s, proc | `e2673 - Crate Destruction - MoO - With Points` | derived |
| Giant Orange Weakspot | 77046 |   |  | proc | `e2677 - Super Smash - Giant Orange Weakspot - Base` | derived |
| Swipe | 77231 |   | cast 1.4s | dmg phys 1 | `e2673 - Crate Destruction - Swipe - Auto-Attack - Base` | derived |
| Swing | 77232 |   | cast 1.5s | dmg phys 1 | `e2673 - Crate Destruction - Swing - Auto-Attack - Base` | derived |
| Detain | 77346 |   |  | forced move, prop130=0, AbilityRestriction 10s, MoveSpeed=0, ->s76677 | `e2678 - Sneaky Prison - Detain - CC` | derived |
| Detain | 77347 |   | cast 4s | Root 1s | `e2678 - Sneaky Prison - Detain - Base` | derived |
| Event Information | 77351 |   |  |  | `w2980 - Holo Event Specialist - Event Information` | derived |
| Challenge Information | 77352 |   |  |  | `w2980 - Holo Event Specialist - Challenge Information` | derived |
| Optional Information | 77353 |   |  |  | `w2980 - Holo Event Specialist - Optional Information` | derived |
| Event Specialist Selection Bar | 77356 |   |  |  | `w2980 - Holo Event Specialist Selection Bar - Ultimate Protogames` | derived |
| Moment of Opportunity | 77402 |   | cd 3s | Vulnerability 8s, proc | `Squirg - Gorganoth - Pulverize - MoO - BEAX` | derived |
| Going All The Way | 78035 |   | chan 35s | absorb, proc | `e2675 - Hut-Hut - Absorb Shield ` | derived |
| Close Menu | 78207 |   |  |  | `w2980 - Holo Event Specialist - Close Menu` | derived |
| Chua Celerity | 79324 |   |  |  | `e2680 - Vending Machine - Chua Celerity - Base` | derived |
| Protostar Pop | 79325 |   |  |  | `e2680 - Vending Machine - Protostar Pop - Base` | derived |
| Aurin Amber | 79562 |   |  | heal | `e2680 - Vending Machine - Aurin Amber - Base` | derived |

## Appendix: anchors

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 41714 | (-24991.9, -957.2, -11038.6) | 0 | 12 | 4343 | objective 2674: 'Defeat the $(creature=63319)'; objective 2885: 'Complete the next wave in under 30s'; objective 2886: 'Complete the next wa |
| 41741 | (-16896.0, -799.2, 5588.4) | 0 | 1 | 4348 | objective 2672: 'Kill as many jabbits as you can!' |
| 41742 | (-16696.3, -719.8, 1690.0) | 0 | 1 | 4349 |  |
| 41743 | (-16785.2, -980.6, -2807.5) | 0 | 1 | 0 | objective 2679: 'w4330 - 018 - Terraformer Jump - Protogames' |
| 41744 | (-16751.2, -1024.1, -6930.3) | 0 | 1 | 0 |  |
| 41745 | (-16538.1, -907.6, -10971.8) | -51 | 1 | 4351 | objective 2673: 'Destroy the Crates in the Lost and Found Department'; objective 2920: 'Break Mondo's Crate within the time limit'; objectiv |
| 41746 | (-12235.7, -197.8, 5290.7) | 213 | 1 | 4352 |  |
| 41747 | (-12737.4, -808.9, 1512.8) | 0 | 7 | 4331 | objective 4669: '[UP] e2680 - 022 - Use Bev-O-Rage - Protogames'; Spell72389.effTeleport.db0 |
| 41748 | (-24952.9, -1017.2, -6851.5) | 0 | 1 | 0 |  |
| 41749 | (-25017.9, -1012.5, -2977.5) | 124 | 1 | 0 |  |
| 41750 | (-24551.3, -976.2, 971.4) | 0 | 1 | 0 |  |
| 41751 | (-24909.3, -974.0, 5230.8) | 0 | 1 | 0 |  |
| 41753 | (-29016.9, -1000.2, 5449.2) | 0 | 1 | 4335 |  |
| 41754 | (-29034.0, -940.8, 1574.8) | 17 | 1 | 4336 | objective 2867: 'Hit all 3 tanks with Incinerate without letting Incinerate h'; objective 2871: 'No Deaths - Complete the event without anyo |
| 41755 | (-28750.0, -22.3, -2925.2) | 175 | 1 | 4337 | objective 2670: 'Survive the Blitzsquirg!' |
| 41756 | (-28987.2, -895.8, -6882.5) | 92 | 1 | 4334 | objective 2677: 'Kick Marauders into Deep-Space before the time runs out!'; objective 2700: 'This meter increases every time you kick a Mara |
| 41757 | (-29002.0, -984.0, -10965.8) | 0 | 1 | 0 |  |
| 41758 | (-21417.7, -951.5, -10820.2) | -90 | 1 | 4347 |  |
| 41759 | (-20767.1, -945.5, -7028.1) | 112 | 1 | 4333 | objective 2864: 'Hack the $(creature=63037) to release the $m(creature=67772)'; objective 4648: '[UP] w2980 - 014 - Disable the Alarm - Prot |
| 41760 | (-20927.3, -971.9, -2738.2) | 0 | 1 | 0 |  |
| 41761 | (-20539.4, -981.0, 1525.4) | 0 | 1 | 0 |  |
| 41762 | (-20902.3, -1014.6, 5534.5) | 0 | 1 | 0 |  |
| 42036 | (-28987.2, -895.8, -6882.5) | 92 | 1 | 4334 | objective 2675: 'Defeat Hut-Hut' |
| 42236 | (-12543.2, -775.7, -2762.1) | 0 | 1 | 4330 | PublicEvent594: 'Ultimate Protogames'; objective 4535: '' |
| 45853 | (-12430.5, -788.0, -6863.0) | 83 | 1 | 4502 |  |
| 45854 | (-12420.4, -788.2, -6865.5) | -99 | 1 | 4502 |  |
| 45855 | (-12503.8, -788.2, -6876.0) | -98 | 1 | 4376 |  |
| 45856 | (-12585.1, -788.2, -6887.2) | 80 | 1 | 4503 |  |
| 45858 | (-12719.1, -809.4, 1489.8) | 90 | 1 | 4331 |  |
| 45859 | (-12719.1, -809.4, 1479.8) | 90 | 1 | 4331 |  |
| 45860 | (-12719.1, -809.4, 1469.8) | 90 | 1 | 4331 |  |
| 45861 | (-12719.1, -809.4, 1459.8) | 90 | 1 | 4331 |  |
| 45862 | (-12719.1, -809.4, 1449.8) | 90 | 1 | 4331 |  |
| 45863 | (-12719.1, -809.4, 1439.8) | 90 | 1 | 4331 |  |
| 45864 | (-12719.1, -809.4, 1429.8) | 90 | 1 | 4331 |  |
| 45865 | (-12719.1, -809.4, 1419.8) | 90 | 1 | 4331 |  |
| 45866 | (-12719.1, -809.4, 1409.8) | 90 | 1 | 4331 |  |
| 45867 | (-12719.1, -809.4, 1399.8) | 90 | 1 | 4331 |  |
| 45868 | (-12719.1, -804.4, 1389.8) | 90 | 1 | 4331 |  |
| 45869 | (-12719.1, -799.4, 1379.8) | 90 | 1 | 4331 |  |
| 45870 | (-12719.1, -794.4, 1369.8) | 90 | 1 | 4331 |  |
| 45871 | (-12719.1, -794.4, 1359.8) | 90 | 1 | 4331 |  |
| 45872 | (-12757.1, -809.4, 1489.8) | -90 | 1 | 4331 |  |
| 45873 | (-12757.1, -809.4, 1479.8) | -90 | 1 | 4331 |  |
| 45874 | (-12757.1, -809.4, 1469.8) | -90 | 1 | 4331 |  |
| 45875 | (-12757.1, -809.4, 1459.8) | -90 | 1 | 4331 |  |
| 45876 | (-12757.1, -809.4, 1449.8) | -90 | 1 | 4331 |  |
| 45877 | (-12757.1, -809.4, 1439.8) | -90 | 1 | 4331 |  |
| 45878 | (-12757.1, -809.4, 1429.8) | -90 | 1 | 4331 |  |
| 45879 | (-12757.1, -809.4, 1419.8) | -90 | 1 | 4331 |  |
| 45880 | (-12757.1, -809.4, 1409.8) | -90 | 1 | 4331 |  |
| 45881 | (-12757.1, -809.4, 1399.8) | -90 | 1 | 4331 |  |
| 45882 | (-12757.1, -804.4, 1389.8) | -90 | 1 | 4331 |  |
| 45883 | (-12757.1, -799.4, 1379.8) | -90 | 1 | 4331 |  |
| 45884 | (-12757.1, -794.4, 1369.8) | -90 | 1 | 4331 |  |
| 45887 | (-12757.1, -794.4, 1359.8) | -90 | 1 | 4331 |  |
| 45888 | (-12733.1, -809.4, 1501.8) | 0 | 1 | 4331 |  |
| 45889 | (-12737.3, -809.4, 1501.8) | 0 | 1 | 4331 |  |
| 45890 | (-12741.5, -809.4, 1501.8) | 0 | 1 | 4331 |  |
| 45891 | (-12741.6, -796.4, 1356.0) | 180 | 1 | 4331 |  |
| 45892 | (-12737.4, -796.4, 1356.0) | 180 | 1 | 4331 |  |
| 45893 | (-12733.2, -796.4, 1356.0) | 180 | 1 | 4331 |  |
| 45897 | (-12737.4, -798.9, 1502.0) | 0 | 1 | 4331 |  |
| 45898 | (-12737.4, -784.9, 1356.6) | 180 | 1 | 4331 |  |
| 45901 | (-12737.1, -797.1, 1326.3) | 180 | 10 | 4331 | objective 2680: 'Defeat Bev-O-Rage'; objective 3205: 'As a group, get hit by less than five $m(creature=61469)!'; objective 3206: 'Defeat $( |
| 45907 | (-12211.2, -198.4, 5345.8) | 0 | 60 | 4352 | objective 2671: 'Survive the Slimy Feast'; objective 3148: 'Deprive Slimy Feast of any food for 30s'; objective 3149: 'Feed Slimy Feast 10 p |
| 45912 | (-12737.4, -796.3, 1351.5) | 180 | 1 | 4331 |  |
| 45915 | (-12736.9, -921.0, 1207.0) | 180 | 1 | 4331 |  |
| 45916 | (-12736.8, -842.9, 1285.7) | 180 | 1 | 4331 |  |
| 45955 | (-12734.1, -809.4, 1484.8) | 0 | 1 | 4331 |  |
| 45957 | (-12740.6, -809.4, 1484.8) | 0 | 1 | 4331 |  |
| 45958 | (-12734.1, -809.4, 1474.8) | 0 | 1 | 4331 |  |
| 45959 | (-12740.6, -809.4, 1474.8) | 0 | 1 | 4331 |  |
| 45960 | (-12734.1, -809.4, 1464.8) | 0 | 1 | 4331 |  |
| 45961 | (-12740.6, -809.4, 1464.8) | 0 | 1 | 4331 |  |
| 45962 | (-12734.1, -809.4, 1454.8) | 0 | 1 | 4331 |  |
| 45963 | (-12740.6, -809.4, 1454.8) | 0 | 1 | 4331 |  |
| 45964 | (-12734.1, -809.4, 1444.8) | 0 | 1 | 4331 |  |
| 45965 | (-12740.6, -809.4, 1444.8) | 0 | 1 | 4331 |  |
| 45966 | (-12734.1, -809.4, 1434.8) | 0 | 1 | 4331 |  |
| 45967 | (-12740.6, -809.4, 1434.8) | 0 | 1 | 4331 |  |
| 45968 | (-12734.1, -809.4, 1424.8) | 0 | 1 | 4331 |  |
| 45969 | (-12740.6, -809.4, 1424.8) | 0 | 1 | 4331 |  |
| 45970 | (-12734.1, -809.4, 1414.8) | 0 | 1 | 4331 |  |
| 45971 | (-12740.6, -809.4, 1414.8) | 0 | 1 | 4331 |  |
| 45972 | (-12734.1, -809.4, 1404.8) | 0 | 1 | 4331 |  |
| 45973 | (-12740.6, -809.4, 1404.8) | 0 | 1 | 4331 |  |
| 46003 | (-12467.5, -788.2, -6871.7) | 82 | 1 | 4376 |  |
| 46004 | (-12559.5, -788.2, -6886.3) | -97 | 1 | 4376 |  |
| 46006 | (-29022.9, -895.8, -6882.4) | -90 | 1 | 4334 |  |
| 46215 | (-20825.8, -945.1, -6997.3) | -71 | 1 | 4333 |  |
| 46216 | (-20849.3, -945.1, -6970.5) | -41 | 1 | 4333 |  |
| 46217 | (-20874.8, -944.9, -6895.3) | 187 | 1 | 4333 |  |
| 46218 | (-20843.2, -944.9, -6862.6) | 73 | 1 | 4333 |  |
| 46219 | (-20737.3, -944.7, -6853.1) | -45 | 1 | 4333 |  |
| 46220 | (-20700.7, -945.6, -6897.9) | -5 | 1 | 4333 |  |
| 46222 | (-20687.5, -944.8, -6932.6) | 90 | 1 | 4333 |  |
| 46223 | (-20724.4, -945.2, -6938.8) | 231 | 1 | 4333 |  |
| 46224 | (-20709.9, -945.5, -6932.4) | 90 | 1 | 4333 |  |
| 46229 | (-12430.7, -788.2, -6863.2) | 81 | 1 | 4502 | objective 2878: 'Force a Fumble on Hut-Hut within the next 30 seconds'; objective 2879: 'Score without fumbling the Protostar Intern'; objec |
| 46259 | (-28667.8, -22.3, -2910.2) | 77 | 1 | 4337 |  |
| 46260 | (-28705.5, -22.1, -2857.2) | 25 | 1 | 4337 |  |
| 46261 | (-28735.5, -22.8, -2839.9) | -5 | 1 | 4337 |  |
| 46262 | (-28806.9, -20.4, -2871.7) | -45 | 1 | 4337 |  |
| 46263 | (-28833.2, -22.5, -2909.0) | -77 | 1 | 4337 |  |
| 46312 | (-25028.6, -954.3, -11118.1) | 180 | 1 | 4343 |  |
| 46320 | (-29052.5, -938.4, 1497.9) | 190 | 1 | 4336 |  |
| 46321 | (-29015.0, -938.4, 1544.3) | 65 | 1 | 4336 |  |
| 46322 | (-29077.3, -938.4, 1552.6) | -48 | 1 | 4336 |  |
| 46323 | (-29046.7, -940.8, 1532.8) | 197 | 1 | 4336 | objective 2873: 'Allow the Incinerator's On Fire debuff to hit only one party' |
| 46351 | (-16883.0, -763.5, 5627.9) | 0 | 1 | 4348 |  |
| 46417 | (-24991.9, -958.2, -11051.8) | 0 | 1 | 4343 |  |
| 46455 | (-25085.1, -959.8, -11090.2) | -58 | 1 | 4343 |  |
| 46456 | (-24970.0, -959.0, -11160.8) | -89 | 1 | 4343 |  |
| 46457 | (-25063.6, -958.0, -11168.6) | 185 | 1 | 4343 |  |
| 46458 | (-24961.2, -961.5, -11076.0) | 143 | 1 | 4343 |  |
| 46473 | (-21245.0, -886.1, -10797.0) | 0 | 180 | 4347 | objective 2669: 'Use the Power Plunge to bounce on cubigs and cuboars'; objective 2860: 'As a team, make 30 consecutive plunges without fall |
| 46505 | (-12452.7, -788.2, -6831.0) | 80 | 1 | 4376 |  |
| 46506 | (-12449.6, -788.2, -6849.4) | 80 | 1 | 4376 |  |
| 46507 | (-12445.9, -788.2, -6869.3) | 82 | 1 | 4376 |  |
| 46508 | (-12442.5, -788.2, -6889.8) | 83 | 1 | 4376 |  |
| 46509 | (-12440.0, -788.2, -6910.0) | 82 | 1 | 4376 |  |
| 46510 | (-12553.3, -788.2, -6930.0) | -100 | 1 | 4376 |  |
| 46511 | (-12555.1, -788.2, -6916.2) | -101 | 1 | 4376 |  |
| 46512 | (-12557.4, -788.2, -6901.1) | -103 | 1 | 4376 |  |
| 46513 | (-12561.6, -788.2, -6872.3) | -93 | 1 | 4376 |  |
| 46514 | (-12563.7, -788.2, -6856.8) | -95 | 1 | 4376 |  |
| 46515 | (-12565.3, -788.2, -6842.8) | -100 | 1 | 4376 |  |
| 46516 | (-12438.0, -788.2, -6820.5) | -90 | 1 | 4502 |  |
| 46517 | (-12436.0, -788.2, -6833.8) | -92 | 1 | 4502 |  |
| 46518 | (-12433.0, -788.2, -6848.9) | -96 | 1 | 4502 |  |
| 46519 | (-12430.7, -788.2, -6863.4) | -100 | 1 | 4502 |  |
| 46520 | (-12428.7, -788.2, -6878.8) | -99 | 1 | 4502 |  |
| 46521 | (-12426.4, -788.2, -6894.0) | -99 | 1 | 4502 |  |
| 46522 | (-12424.1, -788.2, -6908.8) | -107 | 1 | 4502 |  |
| 46599 | (-21491.1, -482.5, -10974.8) | 0 | 1 | 4347 |  |
| 47438 | (-12737.4, -807.9, 1519.2) | 0 | 1 | 4331 |  |
| 47544 | (-16474.6, -864.0, -10998.5) | 0 | 1 | 4351 | Spell75292.effTeleport.db0 |
| 48368 | (-21407.8, -954.0, -10836.1) | 213 | 1 | 4347 |  |
| 48480 | (-21407.4, -954.0, -10797.7) | 0 | 1 | 4347 |  |
| 48481 | (-24996.9, -956.6, -11040.9) | 0 | 1 | 4343 |  |
| 48482 | (-16897.2, -798.9, 5593.5) | -111 | 1 | 4348 |  |
| 48484 | (-16539.9, -907.6, -10976.9) | -51 | 1 | 4351 |  |
| 48485 | (-12231.0, -197.5, 5288.6) | 173 | 1 | 4352 |  |
| 48486 | (-12733.8, -809.4, 1508.3) | 0 | 1 | 4331 |  |
| 48487 | (-29028.4, -940.6, 1572.9) | 24 | 1 | 4336 |  |
| 48488 | (-28989.7, -895.3, -6887.1) | 116 | 1 | 0 |  |
| 48489 | (-28753.6, -22.2, -2926.1) | 177 | 1 | 4337 |  |
| 48490 | (-20812.4, -946.0, -7027.1) | 174 | 1 | 4333 |  |
| 48491 | (-12423.8, -788.2, -6861.5) | 73 | 1 | 4502 |  |
| 48989 | (-28752.0, -22.8, -2886.4) | 0 | 1 | 4337 |  |
| 49343 | (-16934.1, -795.1, 5563.2) | 231 | 1 | 4348 |  |
| 49453 | (-12568.7, -788.2, -6887.4) | -99 | 1 | 4376 |  |
| 49661 | (-12548.7, -774.2, -2761.5) | -82 | 1 | 4330 |  |
| 49662 | (-12538.3, -774.5, -2758.7) | 41 | 1 | 4330 |  |
| 49663 | (-12540.1, -773.8, -2767.4) | 151 | 1 | 4330 |  |
| 49664 | (-20863.0, -945.6, -6873.9) | 194 | 1 | 4333 |  |
| 49665 | (-20732.1, -945.3, -6914.2) | -64 | 1 | 4333 |  |
| 49666 | (-20788.1, -946.1, -7011.8) | 84 | 1 | 4333 |  |
| 49682 | (-20721.3, -944.9, -6926.2) | -33 | 1 | 4333 |  |
| 49683 | (-20711.7, -945.7, -6945.5) | 167 | 1 | 4333 | objective 2855: 'Undetectable - Defeat the $(creature=62324) within the time '; objective 4742: '' |
| 49684 | (-20703.2, -943.1, -6926.9) | 90 | 3 | 4333 |  |
| 49691 | (-20700.7, -945.6, -6897.3) | 0 | 1 | 4333 |  |
| 49692 | (-20844.4, -946.0, -7000.5) | 0 | 1 | 4333 |  |
| 49693 | (-20878.0, -946.5, -6967.3) | 0 | 1 | 4333 |  |
| 49694 | (-20892.1, -946.3, -6917.5) | 0 | 1 | 4333 |  |
| 49695 | (-20813.8, -946.3, -6839.8) | 0 | 1 | 4333 |  |
| 49696 | (-20760.6, -946.3, -6853.4) | 0 | 1 | 4333 |  |
| 49697 | (-20728.3, -946.4, -6879.7) | 0 | 1 | 4333 |  |
| 49708 | (-20888.4, -946.3, -6952.8) | -16 | 1 | 4333 |  |
| 49709 | (-20886.3, -945.6, -6881.9) | 54 | 1 | 4333 |  |
| 49710 | (-20785.8, -946.2, -6841.8) | 124 | 1 | 4333 |  |
| 49711 | (-20718.4, -946.2, -6902.1) | 180 | 1 | 4333 |  |
| 49824 | (-20819.1, -940.9, -7005.4) | 0 | 5 | 0 | objective 2847: 'Hack the $(creature=62987) to enter the Prototentiary' |
| 49826 | (-16536.9, -907.6, -10974.0) | 0 | 1 | 4351 |  |
| 50029 | (-12430.5, -785.2, -6863.0) | 0 | 1 | 4502 |  |
| 50149 | (-28987.2, -891.8, -6882.5) | 90 | 1 | 4334 |  |
| 50154 | (-16895.8, -795.5, 5588.4) | 0 | 1 | 4348 |  |
| 50156 | (-24992.0, -953.2, -11038.6) | 0 | 1 | 4343 |  |
| 51035 | (-12719.1, -809.4, 1504.8) | 90 | 1 | 4331 |  |
| 51036 | (-12719.1, -809.4, 1494.8) | 90 | 1 | 4331 |  |
| 51037 | (-12719.1, -809.4, 1484.8) | 90 | 1 | 4331 |  |
| 51038 | (-12719.1, -809.4, 1474.8) | 90 | 1 | 4331 |  |
| 51039 | (-12719.1, -809.4, 1464.8) | 90 | 1 | 4331 |  |
| 51040 | (-12719.1, -809.4, 1454.8) | 90 | 1 | 4331 |  |
| 51041 | (-12719.1, -809.4, 1444.8) | 90 | 1 | 4331 |  |
| 51042 | (-12719.1, -809.4, 1434.8) | 90 | 1 | 4331 |  |
| 51043 | (-12719.1, -809.4, 1424.8) | 90 | 1 | 4331 |  |
| 51044 | (-12719.1, -809.4, 1414.8) | 90 | 1 | 4331 |  |
| 51045 | (-12719.1, -804.4, 1404.8) | 90 | 1 | 4331 |  |
| 51046 | (-12719.1, -799.4, 1394.8) | 90 | 1 | 4331 |  |
| 51047 | (-12719.1, -794.4, 1384.8) | 90 | 1 | 4331 |  |
| 51048 | (-12719.1, -794.4, 1374.8) | 90 | 1 | 4331 |  |
| 51049 | (-12757.1, -809.4, 1504.8) | -90 | 1 | 4331 |  |
| 51050 | (-12757.1, -809.4, 1494.8) | -90 | 1 | 4331 |  |
| 51051 | (-12757.1, -809.4, 1484.8) | -90 | 1 | 4331 |  |
| 51052 | (-12757.1, -809.4, 1474.8) | -90 | 1 | 4331 |  |
| 51053 | (-12757.1, -809.4, 1464.8) | -90 | 1 | 4331 |  |
| 51054 | (-12757.1, -809.4, 1454.8) | -90 | 1 | 4331 |  |
| 51055 | (-12757.1, -809.4, 1444.8) | -90 | 1 | 4331 |  |
| 51056 | (-12757.1, -809.4, 1434.8) | -90 | 1 | 4331 |  |
| 51057 | (-12757.1, -809.4, 1424.8) | -90 | 1 | 4331 |  |
| 51058 | (-12757.1, -809.4, 1414.8) | -90 | 1 | 4331 |  |
| 51059 | (-12757.1, -804.4, 1404.8) | -90 | 1 | 4331 |  |
| 51060 | (-12757.1, -799.4, 1394.8) | -90 | 1 | 4331 |  |
| 51061 | (-12757.1, -794.4, 1384.8) | -90 | 1 | 4331 |  |
| 51062 | (-12757.1, -794.4, 1374.8) | -90 | 1 | 4331 |  |
| 51063 | (-12719.1, -809.4, 1474.8) | 90 | 1 | 4331 |  |
| 51064 | (-12719.1, -809.4, 1464.8) | 90 | 1 | 4331 |  |
| 51065 | (-12719.1, -809.4, 1454.8) | 90 | 1 | 4331 |  |
| 51066 | (-12719.1, -809.4, 1444.8) | 90 | 1 | 4331 |  |
| 51067 | (-12719.1, -809.4, 1434.8) | 90 | 1 | 4331 |  |
| 51068 | (-12719.1, -809.4, 1424.8) | 90 | 1 | 4331 |  |
| 51069 | (-12719.1, -809.4, 1414.8) | 90 | 1 | 4331 |  |
| 51070 | (-12719.1, -809.4, 1404.8) | 90 | 1 | 4331 |  |
| 51071 | (-12719.1, -809.4, 1394.8) | 90 | 1 | 4331 |  |
| 51072 | (-12719.1, -809.4, 1384.8) | 90 | 1 | 4331 |  |
| 51073 | (-12719.1, -804.4, 1374.8) | 90 | 1 | 4331 |  |
| 51074 | (-12719.1, -799.4, 1364.8) | 90 | 1 | 4331 |  |
| 51075 | (-12719.1, -794.4, 1354.8) | 90 | 1 | 4331 |  |
| 51076 | (-12719.1, -794.4, 1344.8) | 90 | 1 | 4331 |  |
| 51077 | (-12757.1, -809.4, 1474.8) | -90 | 1 | 4331 |  |
| 51078 | (-12757.1, -809.4, 1464.8) | -90 | 1 | 4331 |  |
| 51079 | (-12757.1, -809.4, 1454.8) | -90 | 1 | 4331 |  |
| 51080 | (-12757.1, -809.4, 1444.8) | -90 | 1 | 4331 |  |
| 51081 | (-12757.1, -809.4, 1434.8) | -90 | 1 | 4331 |  |
| 51082 | (-12757.1, -809.4, 1424.8) | -90 | 1 | 4331 |  |
| 51083 | (-12757.1, -809.4, 1414.8) | -90 | 1 | 4331 |  |
| 51084 | (-12757.1, -809.4, 1404.8) | -90 | 1 | 4331 |  |
| 51085 | (-12757.1, -809.4, 1394.8) | -90 | 1 | 4331 |  |
| 51086 | (-12757.1, -809.4, 1384.8) | -90 | 1 | 4331 |  |
| 51087 | (-12757.1, -804.4, 1374.8) | -90 | 1 | 4331 |  |
| 51088 | (-12757.1, -799.4, 1364.8) | -90 | 1 | 4331 |  |
| 51089 | (-12757.1, -794.4, 1354.8) | -90 | 1 | 4331 |  |
| 51090 | (-12757.1, -794.4, 1344.8) | -90 | 1 | 4331 |  |
| 51104 | (-12737.4, -796.4, 1361.0) | 180 | 1 | 4331 |  |
| 51265 | (-12737.5, -806.2, 1512.5) | 0 | 1 | 4331 |  |
| 51518 | (-28750.0, -19.3, -2925.2) | 175 | 1 | 4337 |  |

