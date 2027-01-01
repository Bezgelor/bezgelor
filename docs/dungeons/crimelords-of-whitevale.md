# Crimelords of Whitevale

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/crimelords-of-whitevale.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [WOA] | https://wildstaronline-archive.fandom.com/wiki/Crimelords_of_Whitevale | Standard run, gold route, bosses |
| [JH] | http://web.archive.org/web/20140803133449/http://www.jabbithole.com/public-events/crimelords-of-whitevale-146 and the sub-event pages (e.g. `liquid-leverage-291`, `i-captain-293`, `the-meatlocker-290`, `consumer-conference-296`) | Objectives, vote categories, gangs |
| [ACH] | https://wildstar.fandom.com/wiki/Category:Crimelords_of_Whitevale_achievements | Medal targets, titles |

Videos: veteran gold (Rikh) https://www.youtube.com/watch?v=oa94U7PND4U; Hakurai
https://www.youtube.com/watch?v=eATiQOl9980; akathecoot
https://www.youtube.com/watch?v=LezcQv86LOs.

## Overview

**Client identity (derived):**

- World.tbl row 1323: asset `Map\AdventureWhitevale`, name "", type 6, flags 20, primeLevelMax 0, veteranTierScalingType 0, rewardRotationContentId 0.
- Chunk bounds [1140, 975, 1210, 1040] (32-unit cells, origin cell 1024), so the playable box is roughly x 3712..5952, z -1568..512 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 41 `.area` files under `Map/AdventureWhitevale/`; the ones with real geometry (>20 KB) are: 3c46 (23 KB), 3c47 (296 KB), 3c48 (193 KB), 3c49 (346 KB), 3c4a (416 KB), 3c4b (225 KB), 3d46 (617 KB), 3d47 (2360 KB), 3d48 (2871 KB), 3d49 (3085 KB), 3d4a (3613 KB), 3d4b (2397 KB), 3d4c (99 KB), 3e46 (980 KB), 3e47 (4034 KB), 3e48 (4666 KB), 3e49 (4729 KB), 3e4a (3953 KB), 3e4b (2249 KB), 3f46 (410 KB), 3f47 (3513 KB), 3f48 (3064 KB), 3f49 (4936 KB), 3f4a (3694 KB), 3f4b (2194 KB), 4046 (259 KB), 4047 (3061 KB), 4048 (3559 KB), 4049 (3214 KB), 404a (3092 KB), 404b (1896 KB), 4147 (141 KB), 4148 (327 KB), 4149 (147 KB), 414a (142 KB), 414b (57 KB), 0708 (55 KB), 0709 (119 KB), 0809 (51 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 137 "Whitevale"; 240 "Thermock Hold" (parent 138); 1099 "Thermock Lake East" (parent 138); 1221 "Softsnow Woods" (parent 1248); 1613 "The Last Man Standing" (parent 240); 2145 "Whitevale" (parent 137); 2147 "Lakeshore Depot" (parent 2145); 2148 "Thermock Heights" (parent 2145); 2149 "Downtown" (parent 2145); 2150 "The Docks" (parent 2145); 2151 "Frozen Flats" (parent 2145); 2152 "Brewer's Row" (parent 2145); 2153 "Clocker's Corner" (parent 2145); 2154 "The Null Point" (parent 2145); 2155 "Reclamation Alley" (parent 2145); 2156 "The Heapyard" (parent 2145); 2157 "Synergy Park" (parent 2145); 2158 "Rocktown" (parent 2145); 2159 "Little Mikros" (parent 2145); 2208 "Hilltop Gentlemen's Club" (parent 2145); 2244 "Blood Scions Clubhouse" (parent 2145); 2369 "Thermock Point Police Station" (parent 2145); 2496 "Sub-Basement 101" (parent 2312); 2497 "Sub-Basement 101" (parent 2312); 2498 "Sub-Basement 101" (parent 2312); 2499 "Sub-Basement 101" (parent 2312); 2500 "Sub-Basement 101" (parent 2312); 2501 "Sub-Basement 101" (parent 2312); 2556 "The Meatlocker" (parent 2334); 2557 "The Meatlocker" (parent 2334); 2558 "The Void's Fury" (parent 2233); 2559 "The Void's Fury" (parent 2233); 2560 "The Void's Fury" (parent 2233); 2561 "The Void's Fury" (parent 2233); 2565 "Holding Cells" (parent 2234); 2568 "Holding Cells" (parent 2234).
- MatchingGameMap 25: "Crimelords of Whitevale", game type 18 "Adventures - 40+" (team 5, level 40-50), recommended item level 40, achievement category 82.
- MatchingGameMap 51: "Veteran: Crimelords of Whitevale", game type 44 "Veteran Adventures - 50+" (team 5, level 50-50), recommended item level 60, achievement category 82.

- The players are the Blood Scions gang near Thermock Hold; they return to find
  their members killed and must find the killers, take revenge and become the
  biggest gangsters in town (reference, [WOA]). Both factions, no documented
  difference.
- Entrance: Sim Core 51915 (InstancePortal 92) at (2368.7, -879.3, -4780.8) in
  Wilderrun, world 22 (derived: NF world DB capture,
  `nf-worlddb/repo/Olyssia/Wilderrun.sql` line 30675).
- Level 40 normal, 50 veteran (tier 3 rows tagged `[VETERAN]`, derived).

## Layout and progression

Main event 146 (type 12 AdventureWhitevale): Mount up -> Find out who killed the
Blood Scions -> Become the biggest gangsters in Thermock -> Return to the Clubhouse
-> Survive the onslaught -> Avenge the Blood Scions (derived). The intro is
sub-event 109 "No Place Like Home": ride into Thermock, meet Ric Longshanks, defeat
Goonbot, check 10 survivors, scout the Redmoon Marauders, the Darkspur Cartel and
Protostar (derived; mandatory unless 3 players have completed the adventure,
reference [WOA]).

**Votes (derived, PublicEventVote):**

| Vote | Question | Options |
|---|---|---|
| 24 | Retaliation: which gang is responsible? (90 s) | Darkspur Cartel / Redmoon Marauders / Protostar Corporation |
| 28-33 | What's Next? (60 s) | pairs of Vengeance / Alliance / Criminal Enterprise / War in the Streets |
| 34-37 | Which Gang? (60 s) | pairs of Rocktown Rollers / Sons of Ravok / Geargrinders |

Vote 38 "Rematch?" (the Octagon) is not this adventure's: it belongs to the public event 335 "Rematch?" of the Greylight Grapplefest
(world 1898), whose objective 1274 asks the group to decide whether it will try the event again (derived).

Vote categories (reference, [JH]): Vengeance (pursue the chosen gang), War in the
Streets (attack an enemy organisation), Criminal Enterprise (money and
reputation), Alliance (a minor gang: Geargrinders boost Criminal Enterprise,
Rocktown Rollers put muscle on the streets, Sons of Ravok boost War in the
Streets).

**Sub-event pool (derived event ids, reference descriptions):**

- Criminal Enterprise: Overclock (E111), Extortion (E112), Robbery (E113), Hoverbike
  Theft (E114, 240 s), Arson (E310, 240 s), Intimidation (E315), Marking Territory
  (E317).
- War in the Streets: Assassination (E281), Ambush (E282), Pilfer (E283), Claim Turf
  (E284), Gather Intelligence (E285), Sabotage (E286).
- Vengeance chains: Redmoon: Liquid Leverage (E291, blackmail First Mate Barugh),
  Redmoon Rescue (E292, jailbreak), I, Captain (E293, board Void's Fury, kill Captain
  Onghr); Darkspur: Sinking Suspicion (E288), Galixio's List (E289, four lieutenants
  in 360 s), The Meatlocker (E290, Tragg); Protostar: Cornering the Market (E294),
  The Contractors (E295, three assassins), Consumer Conference (E296).
- Alliances: The Rocktown Rollers (E350, 7 bar fights), The Battle of Rocktown
  (E298), Blood Feud (E299, "Ma" Thrasher), Training Day (E302, "Pa" Thrasher), Death
  Before Dishonor (E300, three deserters), Big Trouble in Little Mikros (E301), The
  Great Bot Robbery (E339), Data Distribution (E338), The Salvagers (E340).
- Hostage Rescue (E308, E320, E321: three hostages, three locations each), Protect
  Your Reputation (E309), Return to the Null Point (E313: blizzard, police,
  pickpocketing), Defend the Null Point! (E151), Loose Ends (E367-E369: the final
  clubhouse defence per gang).

Common gold route (reference, [WOA]): Redmoon moonshine blackmail -> Rocktown
Rollers alliance and curfew -> a random Criminal Enterprise -> Rollers gang war ->
jailbreak Barugh -> board Void's Fury, kill Captain Onghr -> clubhouse defence,
then Cap'n Barugh. Random events: a blizzard (stand near fire or indoors) (reference,
[WOA]).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 109 "No Place Like Home" (type 11, zone 2145):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 269 | Turnstile | 0 | TG2783 | WL17512 (4715.4, -938.7, -177.3) | 0 | main | Ride Bikes into Thermock: Ride Hoverbikes from the Clubhouse to Thermock |
| 270 | TalkTo | 1 | TG5115 | WL17448 (4658.5, -939.0, -725.5) | 0 | main | Meet with $(creature=23782) |
| 274 | KillTargetGroup | 1 | TG2562: 23843, 52112 | WL18018 (4600.3, -913.3, -841.3) r37 | 0 | main | Defeat $(creature=23843): Defeat $p(creature=24303) right-hand bot, $(creature=23843) |
| 307 | ParticipantsInTriggerVolume | 0 | TG2787 | WL18018 (4600.3, -913.3, -841.3) r37 | 0 | main | Call out the Geargrinders: Enter the Geargrinder gang's headquarters |
| 1396 | ActivateTargetGroupChecklist | 10 | TG5163: 40297, 40514 | WL17450 (4654.5, -934.0, -227.7) | 0 | main | Check for survivors: See if any $m(creature=40297) survived the attack |
| 1404 | ActivateTargetGroup | 1 | TG5183 | WL32301 (4530.6, -946.8, -634.8) | 0 | main | Scout the Redmoon Marauders: Gather information about the Redmoon Marauders |
| 1405 | ActivateTargetGroup | 1 | TG5182 | WL32302 (4485.5, -879.9, -887.1) | 0 | main | Scout the Darkspur Cartel: Gather information about the Darkspur Cartel |
| 1406 | ActivateTargetGroup | 1 | TG5185 | WL32303 (4773.7, -939.1, -763.5) | 0 | main | Scout the Protostar Corporation: Gather information about Protostar |
| 1407 | ParticipantsInTriggerVolume | 0 | TG2787 | WL33622 (4608.3, -913.1, -853.3) | 0 | main | Return to $(creature=23782): Return to $(creature=23782) at the Null Point |
| 1485 | Script | 1 | TG5115: 39707, 23782 |  | 0 | main | Follow $(creature=23782): Follow $(creature=23782) to the Null Point |

Public event 111 "Criminal Enterprise: Overclock" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 275 | ScriptWithoutCount | 0 | TG4657 |  | 0 | main | Pick up Overclock: Pick up Overclock from $m(creature=23695) in Clocker's Corner |
| 1112 | ScriptWithoutCount | 0 | TG4657 |  | 0 | main | Pick up Overclock: Pick up Overclock from $m(creature=23695) in Downtown Thermock |
| 1113 | ScriptWithoutCount | 0 | TG4657 |  | 0 | main | Pick up Overclock: Pick up Overclock from $m(creature=23695) in Synergy Park |
| 1688 | ActivateTargetGroup | 6 | TG2540 |  | 0 | main | Sell Overclock: Sell Overclock to $m(creature=23698) in Clocker's Corner |
| 1689 | ActivateTargetGroup | 6 | TG2540 |  | 0 | main | Sell Overclock: Sell Overclock to $m(creature=23698) in Downtown Thermock |
| 1690 | ActivateTargetGroup | 6 | TG2540 |  | 0 | main | Sell Overclock: Sell Overclock to $m(creature=23698) in Synergy Park |

Public event 112 "Criminal Enterprise: Extortion" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 276 | KillEventObjectiveUnit | 25 | TG2533 |  | 0 | main, 150s limit | Break Goods: Break Goods to extort money |
| 306 | TalkTo | 1 | TG2534 | WL17549 (4584.7, -915.7, -789.2) | 0 | main | Shakedown a Merchant: Shakedown a Merchant for money |
| 1117 | TalkTo | 1 | TG2534 | WL29851 (4575.2, -938.6, -657.0) | 0 | main | Shakedown a Merchant: Shakedown a Merchant for money |
| 1118 | TalkTo | 1 | TG2534 | WL29852 (4729.7, -939.4, -685.1) | 0 | main | Shakedown a Merchant: Shakedown a Merchant for money |
| 1119 | KillEventObjectiveUnit | 25 | TG2533 |  | 0 | main, 150s limit | Break Goods: Break Goods to extort money |
| 1120 | KillEventObjectiveUnit | 25 | TG2533 |  | 0 | main, 150s limit | Break Goods: Break Goods to extort money |

Public event 113 "Criminal Enterprise: Robbery" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 277 | ActivateTargetGroup | 12 | TG4664 | WL17955 (4573.0, -938.1, -669.9) r2 | 0 | main | Deliver goods to $(creature=24306): Steal goods and deliver them to $(creature=24306) |
| 1051 | ActivateTargetGroup | 12 | TG4664 | WL33408 (4216.7, -942.5, -805.6) r2 | 0 | main | Deliver goods to $(creature=24306): Steal goods and deliver them to $(creature=24306) |
| 1052 | ActivateTargetGroup | 12 | TG4664 | WL33407 (4802.2, -941.9, -849.4) r2 | 0 | main | Deliver goods to $(creature=24306): Steal goods and deliver them to $(creature=24306) |
| 1095 | ActivateTargetGroup | 12 | TG4664 | WL33406 (4457.6, -949.6, -616.3) r2 | 0 | main | Deliver goods to $(creature=24306): Steal goods and deliver them to $(creature=24306) |
| 1491 | KillEventObjectiveUnit | 1 |  |  | 0 | main | Steal Crates of Valuables: Steal Crates of Valuables for $(creature=24306) |

Public event 114 "Criminal Enterprise: Hoverbike Theft" (type 11, zone 137, parent event 146, fails after 240s):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 278 | Script | 6 |  | WL17550 (4289.2, -942.3, -860.7) | 0 | main | Steal Hoverbikes: Steal Hoverbikes and drive them to shipping containers |
| 1121 | Script | 6 |  | WL29857 (4656.8, -933.6, -705.3) | 0 | main | Steal Hoverbikes: Steal Hoverbikes and drive them to shipping containers |
| 1122 | Script | 6 |  | WL29858 (4741.2, -943.7, -777.2) | 0 | main | Steal Hoverbikes: Steal Hoverbikes and drive them to shipping containers |
| 1449 | Script | 1 |  | WL17950 (4174.9, -942.1, -853.5) | 0 | main | Return Hoverbikes to shipping container: Return stolen Hoverbikes to the shipping container |
| 1450 | Script | 1 |  | WL29859 (4531.6, -946.8, -614.4) | 0 | main | Return Hoverbikes to shipping containers: Return stolen Hoverbikes to the shipping containers |
| 1451 | Script | 1 |  | WL29860 (4917.2, -925.8, -907.3) | 0 | main | Return Hoverbikes to shipping container: Return stolen Hoverbikes to the shipping container |

Public event 146 "Crimelords of Whitevale" (type 12, zone 137):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 309 | ScriptWithoutCount | 0 |  | WL18019 (4603.8, -916.2, -814.2) | 0 | main | Mount up: Get on your Hoverbike |
| 315 | Script | 1 |  |  | 0 | main | Find out who killed the Blood Scions |
| 318 | Script | 1 |  |  | 0 | main | Become the biggest gangsters in Thermock |
| 1482 | Script | 1 |  |  | 0 | main | Return to the Blood Scions Clubhouse |
| 1483 | Script | 1 |  |  | 0 | main | Survive the onslaught: Survive the final onslaught at the Clubhouse |
| 1484 | Script | 1 |  |  | 0 | main | Avenge the Blood Scions |
| 5186 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the adventure: Guide the rookie through the adventure for extra rewards! |
| 5225 | Script | 1 |  |  | 0 | main |  |
| 5226 | Script | 1 |  |  | 0 | main |  |
| 5227 | Script | 1 |  |  | 0 | main |  |

Public event 151 "Defend the Null Point!" (type 11, zone 137):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 330 | Exterminate | 0 |  | WL18018 (4600.3, -913.3, -841.3) r37 | 0 | main | Disrupt the Darkspur robbery: Disrupt the Darkspur robbery at the Null Point |
| 331 | Exterminate | 0 |  | WL18018 (4600.3, -913.3, -841.3) r37 | 0 | main | Stop the Marauder arsonists: Stop the Marauder arsonists at the Null Point |
| 332 | KillTargetGroup | 1 | TG4770: 24737, 52256 |  | 0 | main | Find and Kill the Protostar Hackerbot: Find and kill the Protostar Hackerbot attacking the Null Point |
| 361 | Exterminate | 0 |  | WL18018 (4600.3, -913.3, -841.3) r37 | 0 | main | Put out the Fires: Put out the Fires at the Null Point |

Public event 281 "War in the Streets: Assassination" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1053 | KillEventUnit | 1 |  |  | 0 | main | Kill the Darkspur Negotiator |
| 1054 | KillEventUnit | 3 |  |  | 0 | main | Kill the Darkspur Couriers |
| 1055 | KillEventUnit | 0 |  |  | 0 | main | Kill the $(creature=24705) |
| 1056 | KillEventUnit | 1 |  |  | 0 | main | Kill the Redmoon Negotiator |
| 1057 | KillEventUnit | 3 |  |  | 0 | main | Kill the Redmoon Debt Collectors |
| 1058 | KillEventUnit | 0 |  |  | 0 | main | Kill the $(creature=24756) |
| 1059 | KillEventUnit | 1 |  |  | 0 | main | Kill the Protostar Negotiator |
| 1060 | KillEventUnit | 3 |  |  | 0 | main | Kill the Protostar Negotiators |
| 1061 | KillEventUnit | 0 |  |  | 0 | main | Kill the $(creature=24757) |
| 1170 | Script | 1 |  |  | 0 | main, 120s limit | Find the $(creature=24705) |
| 1172 | Script | 1 |  |  | 0 | main, 120s limit | Find the $(creature=24756) |
| 1173 | Script | 1 |  |  | 0 | main, 120s limit | Find the $(creature=24757) |

Public event 282 "War in the Streets: Ambush" (type 11, zone 2145, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1062 | 16 | 1 |  |  | 0 | main | Ambush the Darkspur Convoy |
| 1064 | KillEventObjectiveUnit | 1 |  |  | 0 | main | Ambush the $(creature=52075) |
| 1065 | 16 | 1 |  |  | 0 | main | Ambush the Marauder Convoy |
| 1067 | KillEventObjectiveUnit | 1 |  |  | 0 | main | Ambush the $(creature=52076) |
| 1068 | 16 | 1 |  |  | 0 | main | Ambush the Protostar Convoy |
| 1070 | KillEventObjectiveUnit | 1 |  |  | 0 | main | Ambush the $(creature=52077) |

Public event 283 "War in the Streets: Pilfer" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1071 | ActivateTargetGroup | 15 | TG4664 | WL30421 (4668.4, -933.4, -707.9) | 0 | main, 210s limit | Steal loot from the Marauders |
| 1072 | ActivateTargetGroup | 15 | TG4664 | WL30422 (4529.6, -946.8, -616.0) | 0 | main, 210s limit | Steal loot from the Marauders |
| 1073 | ActivateTargetGroup | 15 | TG4664 | WL30423 (4370.8, -952.0, -627.2) | 0 | main, 210s limit | Steal loot from the Marauders |
| 1074 | Script | 1 |  |  | 0 | main, 180s limit | Retrieve the Marauder's Hidden Stash |
| 1075 | ActivateTargetGroup | 15 | TG4664 | WL30418 (4184.4, -942.6, -842.8) r143 | 0 | main, 210s limit | Steal loot from the Darkspur |
| 1076 | ActivateTargetGroup | 15 | TG4664 | WL30419 (4304.6, -943.1, -877.7) | 0 | main, 210s limit | Steal loot from the Darkspur |
| 1077 | ActivateTargetGroup | 15 | TG4664 | WL30420 (4561.9, -917.0, -799.8) | 0 | main, 210s limit | Steal loot from the Darkspur |
| 1078 | Script | 1 |  |  | 0 | main, 180s limit | Retrieve the Darkspur's Hidden Stash |
| 1079 | ActivateTargetGroup | 15 | TG4664 | WL30425 (4765.5, -944.8, -722.6) | 0 | main, 210s limit | Steal loot from Protostar |
| 1080 | ActivateTargetGroup | 15 | TG4664 | WL30426 (4785.0, -940.2, -617.0) | 0 | main, 210s limit | Steal loot from Protostar |
| 1081 | ActivateTargetGroup | 15 | TG4664 | WL30427 (4757.6, -945.1, -824.8) | 0 | main, 210s limit | Steal loot from Protostar |
| 1082 | Script | 1 |  |  | 0 | main, 180s limit | Retrieve Protostar's Hidden Stash |
| 1472 | Script | 1 | TG4664: 24306 |  | 0 | main | Deliver loot to Rollo |

Public event 284 "War in the Streets: Claim Turf" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1097 | KillTargetGroup | 1 | TG9085: 38330, 38415, 38416 |  | 0 | main | Claim Darkspur territory |
| 1098 | Exterminate | 0 |  |  | 0 | main | Claim Darkspur territory |
| 1099 | 16 | 0 |  | WL30261 (4439.5, -886.0, -1001.4) | 0 | main | Claim Darkspur territory |
| 1100 | KillTargetGroup | 1 | TG9085: 38330, 38415, 38416 |  | 0 | main | Claim Marauder territory |
| 1101 | Exterminate | 0 |  |  | 0 | main | Claim Marauder territory |
| 1102 | 16 | 0 |  | WL30249 (4494.5, -936.9, -572.0) | 0 | main | Claim Marauder territory |
| 1103 | KillTargetGroup | 1 | TG9085: 38330, 38415, 38416 |  | 0 | main | Claim Protostar territory |
| 1104 | Exterminate | 0 |  |  | 0 | main | Claim Protostar territory |
| 1105 | 16 | 0 |  | WL30258 (4842.9, -944.8, -526.8) | 0 | main | Claim Protostar territory |

Public event 285 "War in the Streets: Gather Intelligence" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1106 | ActivateTargetGroup | 1 | TG5694 |  | 0 | main | Gather intelligence on Darkspur activity |
| 1107 | ActivateTargetGroup | 1 | TG5694 |  | 0 | main | Gather intelligence on Darkspur activity |
| 1108 | KillEventObjectiveUnit | 2 | TG4736 |  | 0 | main | Gather intelligence on Marauder activity |
| 1109 | KillEventObjectiveUnit | 2 | TG4736 |  | 0 | main | Gather intelligence on Marauder activity |
| 1110 | KillEventObjectiveUnit | 3 | TG4736 |  | 0 | main | Gather intelligence on Protostar activity |
| 1111 | KillEventObjectiveUnit | 3 | TG4736 |  | 0 | main | Gather intelligence on Protostar activity |
| 1453 | TalkTo | 1 | TG5444 |  | 0 | main | Talk to $(creature=38394) |
| 1481 | ActivateTargetGroup | 1 | TG5678 |  | 0 | main | Talk to $(creature=23841) |
| 1487 | KillEventObjectiveUnit | 2 | TG4349 |  | 0 | main | Kill the Darkspur thieves: Kill Darkspur bike thieves |

Public event 286 "War in the Streets: Sabotage" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1083 | KillTargetGroup | 8 | TG4695: 38209 |  | 0 | main | Destroy $m(creature=38209): Destroy $m(creature=38209) in Thermock Heights |
| 1084 | ActivateTargetGroupChecklist | 8 | TG4718: 38364, 52134 |  | 0 | main | Instigate $m(creature=38364) to attack $m(creature=38366) |
| 1085 | ActivateTargetGroupChecklist | 8 | TG4749: 38531 |  | 0 | main | Poison $m(creature=38531) |
| 1087 | ActivateTargetGroupChecklist | 8 | TG4706: 38298 |  | 0 | main | Activate $m(creature=38298): Activate $m(creature=38298) around the Frozen Flats |
| 1088 | KillTargetGroup | 6 | TG4734: 38451, 38453, 38454, 38452 |  | 0 | main | Throw Bottles at Marauders: Throw Bottles to Instigate Redmoon Marauders around Downtown Thermock |
| 1089 | ActivateTargetGroupChecklist | 6 | TG4738: 38471 |  | 0 | main | Sabotage $m(creature=38471): Sabotage $m(creature=38471) aboard $m(creature=38470) beyond the Frozen Flats |
| 1091 | ActivateTargetGroupChecklist | 5 | TG4767: 38574 |  | 0 | main | Hack $(creature=38574): Hack $(creature=38574) with the Freebot Code in Synergy Park |
| 1092 | ActivateTargetGroupChecklist | 8 | TG4932: 39160 |  | 0 | main | Override coordinates on $m(creature=39160): Override coordinates on $m(creature=39160) in Synergy Park |
| 1093 | ActivateTargetGroupChecklist | 6 | TG4942: 39196 |  | 0 | main | Disable $m(creature=39196): Disable $m(creature=39196) in Synergy Park |

Public event 288 "Sinking Suspicion" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1129 | Script | 1 |  | WL32186 (4558.5, -1015.1, -460.4) r65 | 0 | main | Rescue $(creature=40069): Rescue $(creature=40069) from the Darkspur |
| 1384 | Exterminate | 0 |  | WL32157 (4615.9, -950.3, -568.3) | 0 | main | Stop the Darkspur: Stop the Darkspur at the waterfront from getting rid of $(creature=40069) |
| 1385 | ActivateTargetGroup | 3 | TG5117 | WL32187 (4591.7, -950.0, -573.7) | 0 | main | Resuscitate $(creature=40069): Resuscitate $(creature=40069) on the surface |
| 1391 | TimedWin | 0 |  |  | 0 | main, 240s limit | HIDDEN TIMER |

Public event 289 "Galixio's List" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1130 | TalkTo | 1 | TG5117 | WL32188 (4612.9, -912.9, -828.0) | 0 | main | Talk to "Loose Lips" Galixio: Speak with "Loose Lips" Galixio back at the Null Point |
| 1376 | KillEventObjectiveUnit | 1 |  | WL32189 (4181.1, -942.4, -848.9) | 0 | main | Kill "Scars" Bragg: Eliminate "Scars" Bragg the Darkspur Lieutenant |
| 1377 | KillEventObjectiveUnit | 1 |  | WL32190 (4501.0, -947.4, -552.8) | 0 | main | Kill "Bigtime" Zorgg: Eliminate "Bigtime" Zorgg the Darkspur Lieutenant |
| 1378 | KillEventObjectiveUnit | 1 |  | WL32191 (4842.7, -944.8, -520.4) | 0 | main | Kill "Double Tap" Vincenzok: Eliminate "Double Tap" Vincenzok the Darkspur Lieutenant |
| 1379 | KillEventObjectiveUnit | 1 |  | WL32192 (4833.7, -939.4, -829.9) | 0 | main | Kill "Hot Stuff" Grazati: Eliminate "Hot Stuff" Grazati the Darkspur Lieutenant |
| 1386 | TimedWin | 1 |  |  | 0 | main, 360s limit | Kill all four Lieutenants: Kill all four Lieutenants within the time limit |

Public event 290 "The Meatlocker" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1131 | Turnstile | 0 | TG4495 | WL18197 (4511.3, -876.3, -930.4) | 0 | main | Get inside the Meatlocker: Get inside the Meatlocker using the teleport inside the Hilltop Gentlemen's Club |
| 1372 | Exterminate | 0 | TG4495 |  | 0 | main | Kill Darkspur Leaders: Kill Darkspur Leaders in the Meatlocker |
| 1489 | ParticipantsInTriggerVolume | 0 | TG7890: 32683, 32684, 33184, 33788, 33968, 33969, 34313 |  | 0 | main | Confront $(creature=23801): Confront $(creature=23801) inside the Meatlocker |

Public event 291 "Liquid Leverage" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1132 | KillTargetGroup | 1 | TG5051: 39785 | WL31967 (4364.1, -945.3, -620.8) r60 | 0 | main | Steal $(creature=39785): Steal $p(creature=39793) $(creature=39785) |
| 1365 | TalkTo | 1 | TG5056 | WL31968 (4450.1, -948.9, -612.5) | 0 | main | Talk to $(creature=39793) |
| 1425 | Script | 1 | TG5056: 39793, 52174 | WL31968 (4450.1, -948.9, -612.5) | 0 | main | Blackmail $(creature=39793): Blackmail $(creature=39793) with $(creature=39785) |

Public event 292 "Redmoon Rescue" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1133 | Turnstile | 1 | TG4733 | WL32003 (4566.1, -884.2, -895.2) | 0 | main | Get into the Holding Cells |
| 1367 | ActivateTargetGroup | 1 | TG5086 |  | 0 | main | Deactivate the $(creature=39877): Use the $(creature=39877) to free $(creature=39853) from his Holding Cell |
| 1368 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=39853): Protect $(creature=39853) from the Redmoon hit-squad in the Holding Cells |
| 1369 | Script | 1 |  |  | 0 | main | Escape from the Holding Cells |
| 1370 | TalkTo | 1 | TG5092 | WL32044 (4539.8, -888.5, -872.6) r3 | 0 | main | Talk to $(creature=39853): Talk to $(creature=39853) outside the Holding Cells in Thermock |

Public event 293 "I, Captain" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1134 | TalkTo | 1 | TG5833 |  | 0 | main | Meet up with Barugh: Meet up with $(creature=43478) on Void's Fury |
| 1371 | Script | 1 |  |  | 0 | main | Kill $(creature=23832): Defeat $(creature=23832) for $(creature=43478) |
| 1431 | Turnstile | 0 | TG4884 | WL18202 (4412.9, -939.2, -518.6) | 0 | main | Board Void's Fury: Board Void's Fury out on the Frozen Flats |

Public event 294 "Cornering the Market" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1135 | TalkTo | 3 | TG5034 |  | 0 | main | Talk to Thermock's $m(creature=39531): Find out what you can about $(creature= 39524) by talking to Thermock's $m(creature=39531) |
| 1373 | TalkTo | 3 | TG5114 |  | 0 | main | (Optional) Stop the $(creature=39524): Stop the $(creature=39524) from intimidating business owners |
| 1374 | TalkTo | 1 | TG5114 | WL31607 (4597.6, -913.3, -841.8) | 0 | main | Speak with the $(creature=39524) |
| 1375 | ActivateTargetGroup | 1 | TG5451 | WL31607 (4597.6, -913.3, -841.8) | 0 | main | Access the $(creature=42081): Access the $p(creature=39524) $(creature=42081) |

Public event 295 "The Contractors" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1136 | ActivateTargetGroup | 1 | TG4990 | WL31701 (4492.8, -915.6, -804.5) r4 | 0 | main | Track down the Assassin: Investigate hits on members of the Blood Scions |
| 1343 | Script | 0 |  | WL31698 (4166.7, -941.5, -861.8) r60 | 0 | main | Kill $(creature=39543): Bring $(creature=39543) to $a(creature=39543) death |
| 1344 | ActivateTargetGroup | 1 | TG4991 | WL31703 (4379.8, -944.7, -892.4) r4 | 0 | main | Track down the Assassin: Investigate hits on members of the Blood Scions |
| 1345 | Script | 0 |  | WL31699 (4577.5, -917.2, -799.2) r16 | 0 | main | Kill $(creature=39545): Bring $(creature=39545) to $a(creature=39545) death |
| 1346 | ActivateTargetGroup | 1 | TG4992 | WL31705 (4677.1, -938.7, -728.4) r4 | 0 | main | Track down the Assassin: Investigate hits on members of the Blood Scions |
| 1347 | Script | 0 |  | WL31700 (4823.2, -940.2, -861.7) r24 | 0 | main | Kill $(creature=39546): Bring $(creature=39546) to $a(creature=39546) death |
| 1352 | ActivateTargetGroup | 1 | TG4995 | WL31702 (4310.0, -943.7, -887.9) r4 | 0 | main | Track down the Assassin: Investigate hits on members of the Blood Scions |
| 1353 | ActivateTargetGroup | 1 | TG4996 | WL31704 (4437.0, -923.5, -808.5) r4 | 0 | main | Track down the Assassin: Investigate hits on members of the Blood Scions |
| 1354 | ActivateTargetGroup | 1 | TG4997 | WL31706 (4755.4, -941.6, -766.9) r4 | 0 | main | Track down the Assassin: Investigate hits on members of the Blood Scions |

Public event 296 "Consumer Conference" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1137 | TalkTo | 1 | TG5005 |  | 0 | main | Attend Protostar's "Consumer Conference": Attend Protostar's "Consumer Conference" in Sub-Basement 101 |
| 1355 | Exterminate | 0 |  |  | 0 | main | Survive the Ambush: Survive the waves of robot attackers and the poison gas in Sub-Basement 101 |
| 1356 | TalkTo | 1 | TG5018 |  | 0 | main | Confront the Protostar Executive: Confront the actual Protostar Executive in Sub-Basement 101 |
| 1426 | ActivateTargetGroup | 1 | TG5244 |  | 0 | main | Open the Door and vent the gas: Activate the Emergency Door Release to let out the gas in Sub-Basement 101 |

Public event 298 "The Battle of Rocktown" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1335 | Exterminate | 0 |  |  | 0 | main | Kill $m(creature=23847): Kill $m(creature=23847) attempting to take over Rocktown |

Public event 299 "Blood Feud" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1140 | KillEventObjectiveUnit | 1 |  | WL31492 (4531.5, -946.8, -615.6) | 0 | main | Defeat "Ma" Thrasher: Defeat "Ma" Thrasher and end the threat against the Rollers |

Public event 300 "Death Before Dishonor" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1141 | TalkTo | 1 | TG4880 | WL32601 (4110.5, -940.6, -712.6) r4 | 0 | main | Talk to $(creature=39987): Talk to $(creature=39987) in Little Mikros |
| 1303 | Script | 1 |  |  | 0 | main | Find $(creature=39011): Find $(creature=39011) at possible locations |
| 1304 | KillTargetGroup | 1 | TG4894: 39011, 52149 |  | 0 | main | Kill $(creature=39011) |
| 1306 | Script | 1 |  |  | 0 | main | Find $(creature=39012): Find $(creature=39012) at possible locations |
| 1307 | KillTargetGroup | 1 | TG4895: 39012, 52150 |  | 0 | main | Kill $(creature=39012) |
| 1309 | Script | 1 |  |  | 0 | main | Find $(creature=39013): Find $(creature=39013) at possible locations |
| 1310 | KillTargetGroup | 1 | TG4896: 39013, 52151 |  | 0 | main | Kill $(creature=39013) |

Public event 301 "Big Trouble in Little Mikros" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1142 | KillEventObjectiveUnit | 1 | TG4919 | WL31122 (4171.8, -941.8, -857.9) r50 | 0 | main | Find and kill $(creature=39096) |

Public event 302 "Training Day" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1143 | Script | 10 |  | WL31153 (4280.0, -942.2, -851.8) | 0 | main | Lure $m(creature=23847) into the kill zone: Lure $m(creature=23847) into the kill zone for $(creature=39151) to assassinate |
| 1324 | Script | 5 |  | WL31153 (4280.0, -942.2, -851.8) | 0 | main | Lure $m(creature=39358) into the kill zone: Lure $m(creature=39358) into the kill zone for $(creature=39151) to assassinate |
| 1325 | Script | 1 | TG5345: 39362, 52166 | WL31326 (4166.4, -941.5, -862.9) | 0 | main | Lure $(creature=39362) into the kill zone: Lure $(creature=39362) into the kill zone for $(creature=39151) to assassinate |
| 1452 | Exterminate | 0 | TG5345 | WL37048 (4149.0, -942.1, -839.2) r4 | 0 | main | Kill $(creature=39362) and his gang |

Public event 308 "Hostage Rescue" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1147 | Turnstile | 1 | TG4495 | WL18197 (4511.3, -876.3, -930.4) | 0 | main | Get to the Meatlocker |
| 1175 | Turnstile | 1 | TG4503 |  | 0 | main, 180s limit | Find $(creature=38621) in the Meatlocker |
| 1176 | ActivateTargetGroup | 1 | TG4804 |  | 0 | main | Free $(creature=38621) |
| 1177 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38621) and escape the Meatlocker |
| 1178 | TalkTo | 1 | TG5670 | WL30745 (4498.3, -880.5, -877.2) r3 | 0 | main | Talk to $(creature=38621): Talk to $(creature=38621) in Thermock Heights |
| 1179 | Turnstile | 1 | TG4496 | WL18202 (4412.9, -939.2, -518.6) | 0 | main | Get to Void's Fury |
| 1180 | Turnstile | 1 | TG4504 |  | 0 | main, 180s limit | Find $(creature=38621) in Void's Fury |
| 1181 | ActivateTargetGroup | 1 | TG4804 |  | 0 | main | Free $(creature=38621) |
| 1182 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38621) and escape Void's Fury |
| 1183 | TalkTo | 1 | TG5670 | WL30746 (4418.4, -939.6, -525.9) r3 | 0 | main | Talk to $(creature=38621): Talk to $(creature=38621) in the Frozen Flats |
| 1184 | Turnstile | 1 | TG4497 | WL18201 (4870.9, -933.6, -570.6) | 0 | main | Get to Sub-Basement 101 |
| 1185 | Turnstile | 1 | TG4505 |  | 0 | main, 180s limit | Find $(creature=38621) in Sub-Basement 101 |
| 1186 | ActivateTargetGroup | 1 | TG4804 |  | 0 | main | Free $(creature=38621) |
| 1187 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38621) and escape Sub-Basement 101 |
| 1188 | TalkTo | 1 | TG5670 | WL30747 (4834.1, -941.6, -558.5) r3 | 0 | main | Talk to $(creature=38621): Talk to $(creature=38621) in Synergy Park |

Public event 309 "Protect Your Reputation" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1174 | Script | 6 |  | WL30744 (4548.3, -915.5, -782.4) | 0 | main, 210s limit | Beat up Thermock Haters: Beat up the Thermock Haters disparaging your gang |

Public event 310 "Criminal Enterprise: Arson" (type 11, zone 137, parent event 146, fails after 240s):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1149 | Script | 90 |  | WL29891 (4665.8, -938.1, -681.3) | 0 | main | Burn down the Bar: Burn down one of Thermock's established gang hangouts |
| 1150 | Script | 90 |  | WL29892 (4514.4, -877.8, -924.4) | 0 | main | Burn down the Club: Burn down one of Thermock's established gang hangouts |
| 1151 | Script | 90 |  | WL29893 (4820.3, -939.3, -830.1) | 0 | main | Burn down Reclamation Alley: Burn down the supply piles in Reclamation Alley |

Public event 313 "Return to the Null Point" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1156 | ParticipantsInTriggerVolume | 0 | TG2787 | WL18018 (4600.3, -913.3, -841.3) r37 | 0 | main | Return to the Null Point |
| 2206 | Script | 0 | TG2824: 26212 |  | 0 | main | Survive the Blizzard |
| 2207 | Script | 0 | TG2824: 26212 |  | 0 | main | Avoid Police |
| 2208 | Exterminate | 0 | TG1 |  | 0 | optional | Steal $(creature=52046): Steal $(creature=52046) around Thermock |
| 2209 | Exterminate | 0 | TG1 |  | 0 | optional | Pickpocket $m(creature=47110): Pickpocket $m(creature=47110) around Thermock |

Public event 315 "Criminal Enterprise: Intimidation" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1157 | Exterminate | 0 |  | WL29919 (4520.3, -916.1, -812.2) | 0 | main, 210s limit | Kill rival Gang Members: Kill rival Gang Members Downtown |
| 1158 | Exterminate | 0 |  | WL29921 (4318.3, -944.7, -892.3) | 0 | main, 210s limit | Kill rival Gang Members: Kill rival Gang Members in Thermock Heights |
| 1159 | Exterminate | 0 |  | WL29918 (4743.0, -942.9, -674.8) | 0 | main, 210s limit | Kill rival Gang Members: Kill rival Gang Members in Clocker's Corner |

Public event 317 "Criminal Enterprise: Marking Territory" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1165 | ActivateTargetGroup | 3 | TG4682 |  | 0 | main, 210s limit | Paint the Town: Tag the buildings in the Residential District |
| 1166 | ActivateTargetGroup | 3 | TG4682 |  | 0 | main, 210s limit | Paint the Town: Tag the buildings in the Business District |
| 1167 | ActivateTargetGroup | 3 | TG4682 |  | 0 | main, 210s limit | Paint the Town: Tag the buildings in the Bar area |

Public event 320 "Hostage Rescue" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1189 | Turnstile | 1 | TG4495 | WL18197 (4511.3, -876.3, -930.4) | 0 | main | Get to the Meatlocker |
| 1190 | Turnstile | 1 | TG4503 |  | 0 | main, 180s limit | Find $(creature=38619) in the Meatlocker |
| 1191 | ActivateTargetGroup | 1 | TG4805 |  | 0 | main | Free $(creature=38619) |
| 1192 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38619) and escape the Meatlocker |
| 1193 | TalkTo | 1 | TG5671 | WL30745 (4498.3, -880.5, -877.2) r3 | 0 | main | Talk to $(creature=38619): Talk to $(creature=38619) in Thermock Heights |
| 1194 | Turnstile | 1 | TG4496 | WL18202 (4412.9, -939.2, -518.6) | 0 | main | Get to Void's Fury |
| 1195 | Turnstile | 1 | TG4504 |  | 0 | main, 180s limit | Find $(creature=38619) in Void's Fury |
| 1196 | ActivateTargetGroup | 1 | TG4805 |  | 0 | main | Free $(creature=38619) |
| 1197 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38619) and escape Void's Fury |
| 1198 | TalkTo | 1 | TG5671 | WL30746 (4418.4, -939.6, -525.9) r3 | 0 | main | Talk to $(creature=38619): Talk to $(creature=38619) in the Frozen Flats |
| 1199 | Turnstile | 1 | TG4497 | WL18201 (4870.9, -933.6, -570.6) | 0 | main | Get to Sub-Basement 101 |
| 1200 | Turnstile | 1 | TG4505 |  | 0 | main, 180s limit | Find $(creature=38619) in Sub-Basement 101 |
| 1201 | ActivateTargetGroup | 1 | TG4805 |  | 0 | main | Free $(creature=38619) |
| 1202 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38619) and escape Sub-Basement 101 |
| 1203 | TalkTo | 1 | TG5671 | WL30747 (4834.1, -941.6, -558.5) r3 | 0 | main | Talk to $(creature=38619): Talk to $(creature=38619) in Synergy Park |

Public event 321 "Hostage Rescue" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1204 | Turnstile | 1 | TG4495 | WL18197 (4511.3, -876.3, -930.4) | 0 | main | Get to the Meatlocker |
| 1205 | Turnstile | 1 | TG4503 |  | 0 | main, 180s limit | Find $(creature=38618) in the Meatlocker |
| 1206 | ActivateTargetGroup | 1 | TG4806 |  | 0 | main | Free $(creature=38618) |
| 1207 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38618) and escape the Meatlocker |
| 1208 | TalkTo | 1 | TG5672 | WL30745 (4498.3, -880.5, -877.2) r3 | 0 | main | Talk to $(creature=38618): Talk to $(creature=38618) in Thermock Heights |
| 1209 | Turnstile | 1 | TG4496 | WL18202 (4412.9, -939.2, -518.6) | 0 | main | Get to Void's Fury |
| 1210 | Turnstile | 1 | TG4504 |  | 0 | main, 180s limit | Find $(creature=38618) in Void's Fury |
| 1211 | ActivateTargetGroup | 1 | TG4806 |  | 0 | main | Free $(creature=38618) |
| 1212 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38618) and escape Void's Fury |
| 1213 | TalkTo | 1 | TG5672 | WL30746 (4418.4, -939.6, -525.9) r3 | 0 | main | Talk to $(creature=38618): Talk to $(creature=38618) in the Frozen Flats |
| 1214 | Turnstile | 1 | TG4497 | WL18201 (4870.9, -933.6, -570.6) | 0 | main | Get to Sub-Basement 101 |
| 1215 | Turnstile | 1 | TG4505 |  | 0 | main, 180s limit | Find $(creature=38618) in Sub-Basement 101 |
| 1216 | ActivateTargetGroup | 1 | TG4806 |  | 0 | main | Free $(creature=38618) |
| 1217 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38618) and escape Sub-Basement 101 |
| 1218 | TalkTo | 1 | TG5672 | WL30747 (4834.1, -941.6, -558.5) r3 | 0 | main | Talk to $(creature=38618): Talk to $(creature=38618) in Synergy Park |

Public event 338 "Data Distribution" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1292 | DefendObjectiveUnit | 1 |  |  | 0 | main | Protect $(creature=38928): Protect $(creature=38928) all the way to the Heapyard |
| 1428 | TalkTo | 1 | TG5248 | WL31607 (4597.6, -913.3, -841.8) | 0 | main | Talk to $(creature=38928) |

Public event 339 "The Great Bot Robbery" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1302 | ActivateTargetGroup | 8 | TG4879 | WL30966 (4912.2, -927.5, -968.8) r6 | 0 | main | Bring $m(creature=39004) to the $(creature=39005): Deliver $m(creature=39004) to the $(creature=39005) in the Heapyard |
| 1429 | TalkTo | 1 | TG5248 | WL30966 (4912.2, -927.5, -968.8) r6 | 0 | main | Talk to $(creature=38928): Meet with $(creature=38928) in the Heapyard |
| 1488 | KillEventObjectiveUnit | 1 | TG4879 | WL35224 (4863.5, -927.0, -869.4) | 0 | main | Collect $m(creature=39004): Collect $m(creature=39004) in Reclamation Alley |

Public event 340 "The Salvagers" (type 11, zone 137, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1317 | Exterminate | 0 |  |  | 0 | main | Wrangle Haywire Bots: Use the Magnetic Resonator to wrangle Haywire Bots |
| 1433 | TalkTo | 1 | TG5248 | WL31108 (4914.1, -927.5, -966.7) | 0 | main | Talk to $(creature=38928): Meet with $(creature=38928) in the Heapyard |
| 1486 | Script | 1 |  | WL34946 (4938.6, -927.0, -968.4) | 0 | main | Lead Haywire Bots into Fix-O-Tron: Lead Haywire Bots into the Fix-O-Tron using the signaler |

Public event 350 "The Rocktown Rollers" (type 11, zone 137):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1327 | Script | 7 |  |  | 0 | main | Quell the Bar Fights: Quell the Bar Fights as they occur by beating the combatants into submission |
| 1364 | ParticipantsInTriggerVolume | 1 | TG4715: 38309 | WL31193 (4663.2, -933.4, -705.1) | 0 | main | Go to the bar in Brewer's Row |

Public event 367 "Loose Ends" (type 11, zone 2145, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1398 | ParticipantsInTriggerVolume | 0 | TG4806: 38618 | WL32286 (4651.7, -933.6, -235.2) r22 | 0 | main | Get to the Blood Scions Clubhouse |
| 1399 | ActivateTargetGroup | 1 | TG5177 | WL32232 (4709.6, -937.0, -212.7) | 0 | main | Investigate the $(creature=40256): Investigate the $(creature=40256) outside the bar |
| 1400 | KillEventObjectiveUnit | 1 |  | WL32232 (4709.6, -937.0, -212.7) | 0 | main | Defeat Overbot |
| 1408 | Script | 1 |  | WL32330 (4763.4, -941.2, -638.5) | 0 | optional | Take the Hoverbikes to the clubhouse: Take the Hoverbikes at the edge of town back to the Blood Scions Clubhouse |

Public event 368 "Loose Ends" (type 11, zone 2145, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1394 | ParticipantsInTriggerVolume | 0 | TG4806: 38618 | WL32286 (4651.7, -933.6, -235.2) r22 | 0 | main | Get to the Blood Scions Clubhouse |
| 1395 | ParticipantsInTriggerVolume | 0 | TG5198: 39023, 26155, 26154 | WL32288 (4734.8, -939.9, -198.6) r4 | 0 | main | Meet with $(creature=40311): Leave the Blood Scions Clubhouse to meet $(creature=40311) |
| 1397 | Exterminate | 0 |  | WL32297 (4720.6, -938.6, -208.3) r45 | 0 | main | Kill Redmoon Marauders: Kill Redmoon Marauders outside the Blood Scions Clubhouse |
| 1409 | Script | 1 |  | WL32330 (4763.4, -941.2, -638.5) | 0 | optional | Take the Hoverbikes to the clubhouse: Take the Hoverbikes at the edge of town back to the Blood Scions Clubhouse |

Public event 369 "Loose Ends" (type 11, zone 2145, parent event 146):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1410 | Script | 1 |  | WL32330 (4763.4, -941.2, -638.5) | 0 | optional | Take the Hoverbikes to the clubhouse: Take the Hoverbikes at the edge of town back to the Blood Scions Clubhouse |
| 1411 | ParticipantsInTriggerVolume | 0 | TG4806: 38618 | WL32286 (4651.7, -933.6, -235.2) r22 | 0 | main | Get to the Blood Scions Clubhouse |
| 1412 | ParticipantsInTriggerVolume | 0 | TG5198: 39023, 26155, 26154 | WL32359 (4736.7, -939.9, -198.9) r4 | 0 | main | Meet with $(creature=40406): Leave the Blood Scions Clubhouse to meet $(creature=40406) |
| 1413 | ScriptWithoutCount | 1 | TG5205 | WL32297 (4720.6, -938.6, -208.3) r45 | 0 | main | Survive the Darkspur attack: Survive the Darkspur attack on the Blood Scions Clubhouse |
| 1414 | KillEventObjectiveUnit | 1 |  | WL32359 (4736.7, -939.9, -198.9) r4 | 0 | main | Kill $(creature=40406): Kill $(creature=40406) outside the Blood Scions Clubhouse |

Public event 384 "War in the Streets: Sabotage" (type 0, zone 137):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 1490 | KillTargetGroup | 10 | TG4695: 38209 |  | 0 | main | Destroy $m(creature=38209): Destroy $m(creature=38209) in Thermock Heights |

## Encounters

| Boss | Creature2 N / V (derived) | Notes |
|---|---|---|
| Cap'n Barugh (Redmoon finale) | 40311 / 52186 | Veteran 422,760 HP; Slice, Slash, Flame Sheath, Wildfire, Burning (reference http://web.archive.org/web/20150416110325/http://www.jabbithole.com/npcs/capn-barugh-35-veteran); trooper waves, slow stunnable cross telegraph, Blazing Sword chase; veteran chasing laser (reference, [WOA]) |
| Captain Onghr (Void's Fury) | 23832 / 52102 | Veteran 507,260 HP; Crush, Man the Harpoons; tracking cleave, run-home stun, tether mines; veteran add waves (reference, [WOA], Jabbithole) |
| Tragg (Darkspur finale) | 23801 / 52091 | Veteran 505,440 HP; Quick Shot, Flame Blast, Lightning Dispersion (reference) |
| Goonbot (intro) | 23843 / 52112 | Veteran 398,260 HP; Bustin' Kneecaps, Electrostatic Field, Electric Shotgun, Electrostatic Burst (reference) |
| Mister Fuzion | 38928 | Objective NPC of the Geargrinder events (reference) |
| Deserters Drekaar / Kolaza / Zania | 39011-39013 / 52149-52151 | Death Before Dishonor (derived) |
| "Pa" Thrasher | 39362 / 52166 | Training Day (derived) |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Man the Harpoons | 30964 | TD2926+2 (circle r60; circle r15 x2) | cast 1.5s, cd 15s | dmg phys 6, dmg tech 1, Pull, Stun 3s | `Man the Harpoons - Redmoon Boss - Whitevale Adventure [O]` | derived |
| Crush | 31019 | TD14415 (cone 5l 180deg) |  | dmg phys 1 | `Grund 2H -  Redmoon Boss AdvWhitevale - Auto-Attack #1 [AA]` | derived |
| Crush | 31020 | TD14415 (cone 5l 180deg) |  | dmg phys 1 | `Grund 2H -  Redmoon Boss AdvWhitevale - Auto-Attack #2 [AA]` | derived |
| Detonate | 41716 | TD1991 (circle r5) | cast 10s | dmg tech 18 | `Detonate - Whitevale Adventure - Redmoon Boss [O]` | derived |
| Flame Sheath | 42069 | TD13867 (circle r10) | chan 6s | dmg tech 2/2/2/2/2/2 | `Flame Sheath - Capn Barugh - Whitevale Adventure [S]` | derived |
| Flaming Laceration | 42072 |   |  | dmg tech DoT 0.13 | `Flaming Laceration - Capn Barugh - Whitevale Adventure [O]` | derived |
| Man the Harpoons | 65852 | TD2926+2 (circle r60; circle r15 x2) | cast 1.5s, cd 15s | dmg phys 6, dmg tech 1, Pull, Stun 3s | `Man the Harpoons (at) - Redmoon Boss - Whitevale Adventure [O]` | derived |
| Crush | 65855 | TD3893 (cone 5l 180deg) |  | dmg phys 1 | `Grund 2H -  Redmoon Boss AdvWhitevale - Auto-Attack #1 [AA]` | derived |
| Crush | 65856 | TD3893 (cone 5l 180deg) |  | dmg phys 1 | `Grund 2H -  Redmoon Boss AdvWhitevale - Auto-Attack #2 [AA]` | derived |
| Flame Sheath | 66178 | TD3093 (circle r5) | chan 6s | dmg tech 0.75/0.75/0.75/0.75/0.75/0.75, npc delay 1000ms | `Flame Sheath - Capn Barugh - Whitevale Adventure [S]` | derived |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Goonbot Vignette Kick | 30696 |   |  | forced move | `Intro - Whitevale Adventure - Goonbot Vignette Kick` | derived |
| Electric Shotgun | 31026 | TD14575 (cone 15l 60deg) | cast 0.5s | dmg tech 1 | `(at) Electric Shotgun - Goonbot - Whitevale Adventure` | derived |
| Bustin' Kneecaps | 31033 | TD12250 (cone 5l 45deg) | cast 1.5s | dmg phys 2, Snare 4s | `Bustin' Kneecaps - Goonbot - Whitevale Adventure [M]` | derived |
| Electrostatic Field | 31059 | TD11741 (circle r8) | cast 0.25s | dmg tech DoT 0.35, ->s31060 | `Electrostatic Field - Goonbot - Overbot - Whitevale Adventure - Special Attack [O]` | derived |
| Electrostatic Burst | 31060 | TD2499 (circle r8) |  | dmg tech 1/2, Subdue 5sN, Stun 5sV | `Electrostatic Burst - Goonbot - Whitevale Adventure - Special Attack [W]` | derived |

**Implementation (F3, guess).** A notoriety score, a police system (line of
sight, notoriety loss) and the vote state machine: retaliation target -> repeated
"What's Next?" votes -> sub-event from the chosen category -> the Loose Ends finale
for the chosen gang.

## Trash

Gangs: Darkspur (Triggerman, Gunman, Capo), Redmoon (Bruiser, Bullseye, Slasher,
Pounder), Protostar (Hackerbot, Hammerbots), Thermock police and citizens
(derived; the creature table lists them).

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 23809 | Overbot | `[Boss] [NORMAL] Overbot - PE367 Protostar Final - Whitevale Adventure` | 40-50 | Group Prime | 14 (RangedDPS) | 219 |
| 52097 | Overbot | `[Boss] [VETERAN] Overbot - PE367 Protostar Final - WhitevaleAdv` | 50 | Group Prime | 14 (RangedDPS) | 219 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 23801 | Tragg | `[Boss] [NORMAL] PE290 - Tragg - Darkspur Boss - Whitevale Adventure` | 40-50 | Group Superior | 14 (RangedDPS) | 990 |
| 23832 | Captain Onghr | `[Boss] [NORMAL] PE293 - Captain Onghr - Marauders - Whitevale Adventure` | 40-50 | Group Superior | 10 (MeleeDPS) | 219 |
| 23843 | Goonbot | `[Boss] [NORMAL] Goonbot - Freebots - Whitevale Adventure` | 40-50 | Group Superior | 13 (RangedDPS) | 219 |
| 24705 | Darkspur Assassin | `[Trash] [NORMAL] PE281 - Darkspur Assassin - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Superior | 13 (RangedDPS) | 709 |
| 24756 | Redmoon Assassin | `[Trash] [NORMAL] PE281 - Redmoon Assassin - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Superior | 13 (RangedDPS) | 390 |
| 24757 | Protostar Bot-Hunter | `[Trash] [NORMAL] PE281 - Protostar Assassin - Protostar - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Superior | 11 (MeleeDPS) | 233 |
| 39096 | Assassin Kozrek | `[Boss] [NORMAL] PE301 - Assassin Kozrek - AdvWhitevale (Objective Target)` | 40-50 | Group Superior | 11 (MeleeDPS) | 1169 |
| 39373 | "Ma" Thrasher | `[Boss] [NORMAL] "Ma" Thrasher - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Superior | 1 (Bruiser) | 1159 |
| 39543 | "Sureshot" Semi Wric | `[Boss] [NORMAL] PE295 - "Sureshot" Semi Wric - AdvWhitevale (PCB1c)` | 40-50 | Group Superior | 13 (RangedDPS) | 1167 |
| 39545 | "Quick Draw" Jensen | `[Boss] [NORMAL] PE295 - Quick Draw Jensen - AdvWhitevale (PCB1c)` | 40-50 | Group Superior | 13 (RangedDPS) | 1167 |
| 39546 | Assassin Alcina | `[Boss] [NORMAL] PE295 - Assassin Alcina - AdvWhitevale (PCB1c)` | 40-50 | Group Superior | 11 (MeleeDPS) | 1167 |
| 40047 | "Scars" Bragg | `[Boss] [NORMAL] PE289 - "Scars" Bragg - Krogg Gang - Whitevale Adventure` | 40-50 | Group Superior | 11 (MeleeDPS) | 1160 |
| 40051 | "Bigtime" Zorgg | `[Boss] [NORMAL] PE289 - "Bigtime" Zorgg - Krogg Gang - Whitevale Adventure` | 40-50 | Group Superior | 13 (RangedDPS) | 1160 |
| 40052 | "Double Tap" Vincenzok | `[Boss] [NORMAL] PE289 - "Double Tap" Vincenzok - Krogg Gang - Whitevale Adventure` | 40-50 | Group Superior | 13 (RangedDPS) | 1160 |
| 40054 | "Hot Stuff" Grazati | `[Boss] [NORMAL] PE289 - "Hot Stuff" Grazati - Krogg Gang - Whitevale Adventure` | 40-50 | Group Superior | 14 (RangedDPS) | 1160 |
| 40311 | Cap'n Barugh | `[Boss] [NORMAL] PE368 - Cap'n Barugh - Redmoon Marauders - Whitevale Adventure` | 40-50 | Group Superior | 21 (Tank) | 656 |
| 40406 | Haggar the Hammer | `[Boss] [NORMAL] PE369 - Haggar the Hammer - Darkspur Cartel - Whitevale Adventure` | 40-50 | Group Superior | 21 (Tank) | 990 |
| 45227 | "Scars" Bragg | `[Boss] [NORMAL] PE290 - "Scars" Bragg - Krogg Gang - Whitevale Adventure` | 40-50 | Group Superior | 11 (MeleeDPS) | 990 |
| 45228 | "Hot Stuff" Grazati | `[Boss] [NORMAL] PE290 - "Hot Stuff" Grazati - Krogg Gang - Whitevale Adventure` | 40-50 | Group Superior | 14 (RangedDPS) | 990 |
| 45229 | "Double Tap" Vincenzok | `[Boss] [NORMAL] PE290 - "Double Tap" Vincenzok - Krogg Gang - Whitevale Adventure` | 40-50 | Group Superior | 13 (RangedDPS) | 990 |
| 45230 | "Bigtime" Zorgg | `[Boss] [NORMAL] PE290 - "Bigtime" Zorgg - Krogg Gang - Whitevale Adventure` | 40-50 | Group Superior | 13 (RangedDPS) | 990 |
| 47069 | "Quick Draw" Jensen | `PE295 - Quick Draw Jensen (Ricochet) - AdvWhitevale (PCB1c)` | 40-50 | Group Superior | 13 (RangedDPS) | 219 |
| 52091 | Tragg | `[Boss] [VETERAN] PE290 - Tragg - VETERAN - Darkspur Boss - Whitevale Adventure` | 50 | Group Superior | 14 (RangedDPS) | 990 |
| 52102 | Captain Onghr | `[Boss] [VETERAN] PE293 - Captain Onghr - VETERAN - Marauders - Whitevale Adventure` | 50 | Group Superior | 10 (MeleeDPS) | 219 |
| 52112 | Goonbot | `[Boss] [VETERAN] Goonbot - VETERAN - Freebots - Whitevale Adventure` | 50 | Group Superior | 13 (RangedDPS) | 219 |
| 52123 | Darkspur Assassin | `[Trash] [VETERAN] PE281 - Darkspur Assassin - VETERAN - Krogg Gang - Whitevale Adventure [` | 50 | Group Superior | 13 (RangedDPS) | 709 |
| 52125 | Redmoon Assassin | `[Trash] [VETERAN] PE281 - Redmoon Assassin - VETERAN - Marauders - Whitevale Adventure [WV` | 50 | Group Superior | 13 (RangedDPS) | 390 |
| 52126 | Protostar Bot Hunter | `[Trash] [VETERAN] PE281 - Protostar Assassin - VETERAN - Protostar - Whitevale Adventure [` | 50 | Group Superior | 11 (MeleeDPS) | 233 |
| 52153 | Assassin Kozrek | `[Boss] [VETERAN] PE301 - Assassin Kozrek - VETERAN - AdvWhitevale (Objective Target)` | 50 | Group Superior | 11 (MeleeDPS) | 1169 |
| 52167 | "Ma" Thrasher | `[Boss] [VETERAN] "Ma" Thrasher - VETERAN - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 50 | Group Superior | 1 (Bruiser) | 1159 |
| 52168 | "Sureshot" Semi Wric | `[Boss] [VETERAN] PE295 - "Sureshot" Semi Wric - VETERAN - AdvWhitevale (PCB1c)` | 50 | Group Superior | 13 (RangedDPS) | 1167 |
| 52169 | "Quick Draw" Jensen | `[Boss] [VETERAN] PE295 - Quick Draw Jensen - VETERAN - AdvWhitevale (PCB1c)` | 50 | Group Superior | 13 (RangedDPS) | 1167 |
| 52170 | Assassin Alcina | `[Boss] [VETERAN] PE295 - Assassin Alcina - VETERAN - AdvWhitevale (PCB1c)` | 50 | Group Superior | 11 (MeleeDPS) | 1167 |
| 52180 | "Scars" Bragg | `[Boss] [VETERAN] PE289 - "Scars" Bragg - VETERAN - Krogg Gang - Whitevale Adventure` | 50 | Group Superior | 11 (MeleeDPS) | 1160 |
| 52181 | "Bigtime" Zorgg | `[Boss] [VETERAN] PE289 - "Bigtime" Zorgg - VETERAN - Krogg Gang - Whitevale Adventure` | 50 | Group Superior | 13 (RangedDPS) | 1160 |
| 52182 | "Double Tap" Vincenzok | `[Boss] [VETERAN] PE289 - "Double Tap" Vincenzok - VETERAN - Krogg Gang - Whitevale Adventu` | 50 | Group Superior | 13 (RangedDPS) | 1160 |
| 52184 | "Hot Stuff" Grazati | `[Boss] [VETERAN] PE289 - "Hot Stuff" Grazati - VETERAN - Krogg Gang - Whitevale Adventure` | 50 | Group Superior | 14 (RangedDPS) | 1160 |
| 52186 | Cap'n Barugh | `[Boss] [VETERAN] PE368 - Cap'n Barugh - VETERAN - Redmoon Marauders - Whitevale Adventure` | 50 | Group Superior | 21 (Tank) | 656 |
| 52187 | Haggar the Hammer | `[Boss] [VETERAN] PE369 - Haggar the Hammer - VETERAN - Darkspur Cartel - Whitevale Adventu` | 50 | Group Superior | 21 (Tank) | 990 |
| 52198 | "Scars" Bragg | `[Boss] [VETERAN] PE290 - "Scars" Bragg - VETERAN - Krogg Gang - Whitevale Adventure` | 50 | Group Superior | 11 (MeleeDPS) | 990 |
| 52199 | "Hot Stuff" Grazati | `[Boss] [VETERAN] PE290 - "Hot Stuff" Grazati - VETERAN - Krogg Gang - Whitevale Adventure` | 50 | Group Superior | 14 (RangedDPS) | 990 |
| 52200 | "Double Tap" Vincenzok | `[Boss] [VETERAN] PE290 - "Double Tap" Vincenzok - VETERAN - Krogg Gang - Whitevale Adventu` | 50 | Group Superior | 13 (RangedDPS) | 990 |
| 52201 | "Bigtime" Zorgg | `[Boss] [VETERAN] PE290 - "Bigtime" Zorgg - VETERAN - Krogg Gang - Whitevale Adventure` | 50 | Group Superior | 13 (RangedDPS) | 990 |
| 68151 | Bad Cop Skarn | `[BOSS] Bad Cop Skarn - PE292 Marauder 2 - Whitevale Adv` | 40 | Group Superior | 15 (RangedDPS) | 1168 |
| 68152 | Bad Cop Skarn | `[BOSS] Bad Cop Skarn VETERAN - PE292 Marauder 2 - Whitevale Adv` | 50 | Group Superior | 15 (RangedDPS) | 1168 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 23804 | Darkspur Triggerman | `[Trash] [NORMAL] Darkspur Triggerman - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 13 (RangedDPS) | 709 |
| 23805 | Darkspur Gunman | `[Trash] [NORMAL] Darkspur Gunman - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 13 (RangedDPS) | 709 |
| 23806 | Darkspur Capo | `[Trash] [NORMAL] PE282 - Darkspur Capo - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 11 (MeleeDPS) | 709 |
| 23807 | Darkspur Enforcer | `[Trash] [NORMAL] Darkspur Enforcer - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 11 (MeleeDPS) | 709 |
| 23808 | Darkspur Goon | `[Trash] [NORMAL] Darkspur Goon - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 10 (MeleeDPS) | 709 |
| 23812 | Protostar Drillbot | `[Trash] [NORMAL] Protostar Drillbot - Protostar - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 21 (Tank) | 233 |
| 23816 | Protostar Battlebot | `[Trash] [NORMAL] Protostar Drillbot - Protostar - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 13 (RangedDPS) | 233 |
| 23818 | Protostar Hammerbot | `[Trash] [NORMAL] Protostar Hammerbot - Protostar - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 11 (MeleeDPS) | 233 |
| 23823 | Protostar Saboteur | `[Trash] [NORMAL] Protostar Saboteur - Protostar - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 11 (MeleeDPS) | 233 |
| 23838 | Redmoon Buccaneer | `[Trash] [NORMAL] Redmoon Buccaneer - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 13 (RangedDPS) | 390 |
| 23839 | Redmoon Pirate | `[Trash] [NORMAL] Redmoon Pirate - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 13 (RangedDPS) | 390 |
| 23840 | Redmoon Privateer | `[Trash] [NORMAL] Redmoon Privateer - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 11 (MeleeDPS) | 390 |
| 23841 | Redmoon Scallywag | `[Trash] [NORMAL] Redmoon Scallywag - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 11 (MeleeDPS) | 390 |
| 23842 | Redmoon Deckhand | `[Trash] [NORMAL] Redmoon Deckhand - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 13 (RangedDPS) | 390 |
| 23844 | Grinder Gunbot | `[Trash] [NORMAL] Grinder Gunbot - Freebots - Whitevale Adventure` | 40-50 | Group Grunt | 13 (RangedDPS) | 1120 |
| 23845 | Grinder Smashbot | `[Trash] [NORMAL] Grinder Smashbot - Freebots - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 11 (MeleeDPS) | 1120 |
| 23847 | Thrasher Thug | `[Trash] [NORMAL] Thrasher Thug - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 10 (MeleeDPS) | 1124 |
| 23848 | Roller Ruffian | `[Trash] [NORMAL] Roller Ruffian - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 11 (MeleeDPS) | 1122 |
| 23849 | Ravok Goon | `[Trash] [NORMAL] Ravok Goon - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 11 (MeleeDPS) | 1123 |
| 23852 | Police Constable | `Police Constable - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 13 (RangedDPS) | 219 |
| 23853 | Police Patrolman | `Police Patrolman - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 10 (MeleeDPS) | 219 |
| 23854 | Police Hound | `Police Hound - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 8 (DefensiveHealer) | 867 |
| 23858 | Geargrinder Leader | `Gear Grinder Leader - Freebots - Whitevale Adventure` | 40-50 | Group Minion | 7 (DefensiveHealer) | 232 |
| 23859 | VP of Alternative Investments | `VP of Alternative Investments - Protostar Faction Boss - Protostar - Whitevale Adventure` | 40 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 24014 | Rocktown Guard | `[Trash] [NORMAL] Rocktown Guard - Summoned Improvements - Whitevale Adventure` | 40-50 | Group Grunt | 21 (Tank) | 1122 |
| 24263 | Thermock Thresher | `Thermock Thresher - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 10 (MeleeDPS) | 799 |
| 24270 | Redmoon Amphibian | `Redmoon Amphibian - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 13 (RangedDPS) | 390 |
| 24427 | Indifferent Workbot | `[Trash] [NORMAL] Indifferent WorkBot - Protostar - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 11 (MeleeDPS) | 256 |
| 24453 | Darkspur Highwayman | `[Trash] [NORMAL] Darkspur Highwayman - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 13 (RangedDPS) | 709 |
| 24715 | Darkspur Plunderer | `[Trash] [NORMAL] Darkspur Plunderer - HQ Attack - Whitevale Adventure` | 40-50 | Group Minion | 14 (RangedDPS) | 709 |
| 24737 | Protostar Hackerbot | `[Trash] [NORMAL] Protostar Hackerbot - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 11 (MeleeDPS) | 233 |
| 24774 | Redmoon Torcher | `[Trash] [NORMAL] Redmoon Torcher - Marauders - Whitevale Adventure` | 40-50 | Group Minion | 5 (OffensiveHealer) | 390 |
| 25379 | Redmoon Thug | `[Trash] [NORMAL] Redmoon Thug - Marauders - Whitevale Adventure` | 40-50 | Group Minion | 10 (MeleeDPS) | 390 |
| 38050 | Biker | `[Trash] [NORMAL] [VETERAN] Biker - Raxens Riders - Gangs - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 13 (RangedDPS) | 717 |
| 38102 | Shop Keeper | `Shop Keeper - Extortion NPC - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 13 (RangedDPS) | 219 |
| 38123 | Shop Keeper | `Shop Keeper - Extortion NPC - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 11 (MeleeDPS) | 219 |
| 38129 | Shop Keeper | `Shop Keeper - Extortion NPC - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 10 (MeleeDPS) | 219 |
| 38330 | Darkspur Operative | `Darkspur Operative - Krogg Gang - Whitevale Adventure` | 40 | Group Minion | 10 (MeleeDPS) | 219 |
| 38366 | Darkspur Patron | `[Trash] [NORMAL] PE286 - Darkspur Patron - AdvWhitevale (WitS-SDB) (Objective Flavor)` | 40-50 | Group Minion | 13 (RangedDPS) | 990 |
| 38415 | Redmoon Negotiator | `Redmoon Negotiator - Krogg Gang - Whitevale Adventure` | 40 | Group Minion | 10 (MeleeDPS) | 219 |
| 38416 | Protostar Executive | `Protostar Executive - Protostar - Whitevale Adventure` | 40 | Group Minion | 10 (MeleeDPS) | 219 |
| 38525 | Darkspur Patron | `[Trash] [NORMAL] PE286 - Darkspur Patron - AdvWhitevale (WitS-SDC) (Objective Flavor)` | 40-50 | Group Challenger | 10 (MeleeDPS) | 990 |
| 38583 | Thermock Hater | `[Trash] [NORMAL] Thermock Hater - Whitevale Adventure  - Human M` | 40-50 | Group Fodder | 2 (Bruiser) | 717 |
| 38584 | Thermock Hater | `[Trash] [NORMAL] Thermock Hater - Whitevale Adventure - Aurin F` | 40-50 | Group Fodder | 2 (Bruiser) | 717 |
| 38585 | Thermock Hater | `[Trash] [NORMAL] Thermock Hater - Whitevale Adventure  - Draken M` | 40-50 | Group Fodder | 2 (Bruiser) | 717 |
| 38586 | Thermock Hater | `[Trash] [NORMAL] Thermock Hater - Whitevale Adventure  - Human F` | 40-50 | Group Fodder | 2 (Bruiser) | 717 |
| 38587 | Thermock Hater | `[Trash] [NORMAL] Thermock Hater - Whitevale Adventure - Granok M` | 40-50 | Group Fodder | 2 (Bruiser) | 717 |
| 38588 | Thermock Hater | `[Trash] [NORMAL] Thermock Hater - Whitevale Adventure - Mechari F` | 40-50 | Group Fodder | 2 (Bruiser) | 717 |
| 39011 | Deserter Drekaar | `[Boss] [NORMAL] PE300 - Deserter Drekaar - AdvWhitevale (Objective Target) [WV-A-CBC]` | 40-50 | Group Challenger | 11 (MeleeDPS) | 1169 |
| 39012 | Deserter Kolaza | `[Boss] [NORMAL] PE300 - Deserter Kolaza - AdvWhitevale (Objective Target) [WV-A-CBC]` | 40-50 | Group Challenger | 11 (MeleeDPS) | 1169 |
| 39013 | Deserter Zania | `[Boss] [NORMAL] PE300 - Deserter Zania - AdvWhitevale (Objective Target) [WV-A-CBC]` | 40-50 | Group Challenger | 13 (RangedDPS) | 1169 |
| 39129 | Darkspur Anklebiter | `[Trash] [NORMAL] Darkspur Anklebiter - Whitevale Adventure - Group Cluster [WV-A-CBC]` | 40-50 | Group Minion | 10 (MeleeDPS) | 709 |
| 39131 | Redmoon Mastclimber | `[Trash] [NORMAL] Redmoon Mastclimber - Whitevale Adventure - Group Cluster [WV-A-CBC]` | 40-50 | Group Minion | 10 (MeleeDPS) | 390 |
| 39132 | Redmoon Zookeeper | `[Trash] [NORMAL] Redmoon Zookeeper - Whitevale Adventure - Group Cluster [WV-A-CBC]` | 40-50 | Group Minion | 14 (RangedDPS) | 390 |
| 39133 | Darkspur Packmaster | `[Trash] [NORMAL] Darkspur Packmaster - Whitevale Adventure - Group Cluster [WV-A-CBC]` | 40-50 | Group Minion | 13 (RangedDPS) | 709 |
| 39151 | Mazzaki Swiftblade | `[NORMAL] [VETERAN] Mazzaki - Ravok Loyalty 3 - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 11 (MeleeDPS) | 219 |
| 39207 | Darkspur Hotshot | `[Trash] [NORMAL] Darkspur Hotshot - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 13 (RangedDPS) | 709 |
| 39233 | Ravok Aggressor | `[Trash] [NORMAL] Ravok Aggressor - Misc Gang - Whitevale Adventure` | 40-50 | Group Minion | 13 (RangedDPS) | 1123 |
| 39234 | Roller Sharpshot | `[Trash] [NORMAL] Roller Sharpshot - Misc Gang - Whitevale Adventure` | 40-50 | Group Minion | 13 (RangedDPS) | 1122 |
| 39242 | Thrasher Thug | `[Trash] [NORMAL] Thrasher Thug - Ravok Loyalty 3 - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 10 (MeleeDPS) | 1124 |
| 39358 | Thrasher Blademaster | `[Trash] [NORMAL] Thrasher Blademaster - Ravok Loyalty 3 - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 11 (MeleeDPS) | 1124 |
| 39359 | Thrasher Blademaster | `[Trash] [NORMAL] Thrasher Blademaster - Ravok Loyalty 3 - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 11 (MeleeDPS) | 1124 |
| 39362 | "Pa" Thrasher | `[Boss] [NORMAL] "Pa" Thrasher - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 11 (MeleeDPS) | 1124 |
| 39599 | Negotiation Assistant | `[Trash] [NORMAL] Negotiation Assistant - Protostar Ch 1 - Whitevale Adventure - CLD [WV-A-` | 40-50 | Group Challenger | 13 (RangedDPS) | 219 |
| 39601 | Negotiation Assistant | `[Trash] [NORMAL] Negotiation Assistant - Protostar Ch1 - Whitevale Adventure - CLD [WV-A-C` | 40-50 | Group Challenger | 21 (Tank) | 219 |
| 39641 | Protostar Executive | `Protostar Executive - Hologram - Protostar - Whitevale Adventure` | 40-50 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 39793 | First Mate Barugh | `[Boss] [NORMAL] First Mate Barugh - Redmoon Marauders - Whitevale Adventure` | 40-50 | Group Challenger | 11 (MeleeDPS) | 219 |
| 39853 | First Mate Barugh | `[Boss] [NORMAL] PE292 - First Mate Barugh - AdvWhitevale` | 40-50 | Group Challenger | 11 (MeleeDPS) | 219 |
| 39884 | Police Patrolman | `Police Patrolman - Marauder Ch.1 - Whitevale Adventure` | 40-50 | Group Challenger | 10 (MeleeDPS) | 219 |
| 39887 | Redmoon Bruiser | `Redmoon Bruiser - Marauder Ch.1 - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 10 (MeleeDPS) | 390 |
| 39983 | Cap'n Barugh | `[Boss] [NORMAL] First Mate Barugh - DISGUISE - Redmoon Marauders - Whitevale Adventure` | 40-50 | Group Challenger | 11 (MeleeDPS) | 219 |
| 40069 | "Loose Lips" Galixio | `"Loose Lips" Galixio - Darkspur Informant - Krogg Gang - Whitevale Adventure` | 40-50 | Group Challenger | 13 (RangedDPS) | 219 |
| 40237 | "Loose Lips" Galixio | `PE288 - "Loose Lips" Galixio - Darkspur Informant - Krogg Gang - Whitevale Adventure` | 40-50 | Group Challenger | 13 (RangedDPS) | 219 |
| 40326 | Protostar Delivery Specialist | `Protostar Delivery Specialist - PE367 Protostar Final - WhitevaleAdv` | 40-50 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 40745 | Ravok Reveler | `Ravok Reveler - Flavor - Whitevale Adventure` | 40-50 | Group Minion | 11 (MeleeDPS) | 219 |
| 40746 | Ravok Reveler | `Ravok Reveler F - Flavor - Whitevale Adventure` | 40-50 | Group Minion | 11 (MeleeDPS) | 219 |
| 40810 | Protostar Logistics Auditor | `Protostar Logistics Auditor - Protostar HQ Flavor - Whitevale Adventure` | 40-50 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 40811 | Protostar Maintenance Associate | `Protostar Maintenance Associate - Protostar HQ Flavor - Whitevale Adventure` | 40-50 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 40812 | Protostar Sr. Accountant | `Protostar Sr. Accountant - Protostar HQ Flavor - Whitevale Adventure` | 40-50 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 40813 | Protostar Linguistics Parser | `Protostar Linguistics Parser - Protostar HQ Flavor - Whitevale Adventure` | 40-50 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 40814 | Protostar Jr. Robotics Technician | `Protostar Jr. Robotics Technician - Protostar HQ Flavor - Whitevale Adventure` | 40-50 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 40815 | Protostar Sr. Munitions Researcher | `Protostar Sr. Munitions Researcher - Protostar HQ Flavor - Whitevale Adventure` | 40-50 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 40951 | Escaped Prisoner | `[Trash] [NORMAL] PE292 - Escaped Prisoner (Lasersaw) - Whitevale Adventure` | 40-50 | Group Minion | 13 (RangedDPS) | 218 |
| 40952 | Escaped Prisoner | `[Trash] [NORMAL] PE292 - Escaped Prisoner - Whitevale Adventure` | 40-50 | Group Fodder | 10 (MeleeDPS) | 218 |
| 40953 | Escaped Prisoner | `[Trash] [NORMAL] PE292 - Escaped Prisoner - Whitevale Adventure` | 40-50 | Group Fodder | 10 (MeleeDPS) | 218 |
| 42863 | Protostar Executive | `Protostar Hologram - Gather Intel - Whitevale Adventure` | 40-50 | Group Grunt | 8 (DefensiveHealer) | 255 |
| 43478 | First Mate Barugh | `[Boss] [NORMAL] PE293 - First Mate Barugh - Redmoon Marauders - Whitevale Adventure` | 40-50 | Group Challenger | 11 (MeleeDPS) | 219 |
| 43608 | Redmoon Negotiator | `[Trash] [NORMAL] Redmoon Negotiator - Assassination Flavor - Whitevale Adventure` | 40 | Group Minion | 10 (MeleeDPS) | 219 |
| 43612 | Darkspur Operative | `[Trash] [NORMAL] Darkspur Operative - Assassination Flavor - Whitevale Adventure` | 40 | Group Minion | 10 (MeleeDPS) | 219 |
| 44966 | Redmoon Scallywag | `[Trash] [NORMAL] Redmoon Scallywag - Marauders (Gather Intel) - Whitevale Adventure [WV-A-` | 40-50 | Group Grunt | 11 (MeleeDPS) | 219 |
| 44967 | Redmoon Deckhand | `[Trash] [NORMAL] Redmoon Deckhand - Marauders (Gather Intel) - Whitevale Adventure [WV-A-C` | 40-50 | Group Minion | 13 (RangedDPS) | 219 |
| 45232 | Redmoon Pirate | `[Trash] [NORMAL] Redmoon Pirate - Marauders - NINJA CIRCLE - Whitevale Adventure [WV-A-CBC` | 40-50 | Group Grunt | 13 (RangedDPS) | 656 |
| 45233 | Redmoon Scallywag | `[Trash] [NORMAL] Redmoon Scallywag - NINJA CIRCLE - Marauders - Whitevale Adventure [WV-A-` | 40-50 | Group Grunt | 11 (MeleeDPS) | 656 |
| 47607 | Protostar Picobot | `[Trash] [NORMAL] Protostar Picobot - Whitevale Adventure - Base Population` | 40-50 | Group Minion | 14 (RangedDPS) | 233 |
| 52063 | Darkspur Guard | `[Trash] [NORMAL] Darkspur Gunman - Ambush - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 13 (RangedDPS) | 709 |
| 52064 | Darkspur Guard | `[Trash] [NORMAL] Darkspur Enforcer - Ambush - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 11 (MeleeDPS) | 709 |
| 52066 | Darkspur Attacker | `[Trash] [NORMAL] Darkspur Goon - Ambush - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 10 (MeleeDPS) | 709 |
| 52067 | Darkspur Guard | `[Trash] [NORMAL] Darkspur Packmaster - Ambush - Whitevale Adventure - Group Cluster [WV-A-` | 40-50 | Group Minion | 13 (RangedDPS) | 709 |
| 52068 | Redmoon Guard | `[Trash] [NORMAL] Redmoon Pirate - Ambush - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 13 (RangedDPS) | 390 |
| 52069 | Redmoon Guard | `[Trash] [NORMAL] Redmoon Scallywag - Ambush - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Grunt | 11 (MeleeDPS) | 390 |
| 52070 | Redmoon Attacker | `[Trash] [NORMAL] Redmoon Deckhand - Ambush - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 13 (RangedDPS) | 390 |
| 52073 | Redmoon Guard | `[Trash] [NORMAL] Redmoon Zookeeper Ambush - Whitevale Adventure - Group Cluster [WV-A-CBC]` | 40-50 | Group Minion | 14 (RangedDPS) | 390 |
| 52074 | Protostar Guard | `[Trash] [NORMAL] Protostar Hammerbot - Ambush - Protostar - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 11 (MeleeDPS) | 233 |
| 52075 | Darkspur VIP | `[Trash] [NORMAL] PE282 - Darkspur Capo - Ambush VIP - Krogg Gang - Whitevale Adventure [WV` | 40-50 | Group Challenger | 11 (MeleeDPS) | 709 |
| 52076 | Redmoon VIP | `[Trash] [NORMAL] Redmoon Privateer - Ambush VIP - Marauders - Whitevale Adventure [WV-A-CB` | 40-50 | Group Grunt | 11 (MeleeDPS) | 390 |
| 52077 | Protostar VIB | `[Trash] [NORMAL] Protostar Drillbot - Ambush VIP - Protostar - Whitevale Adventure [WV-A-C` | 40-50 | Group Challenger | 21 (Tank) | 233 |
| 52078 | Rowdy Marauder | `[Trash] [NORMAL] Rowdy Marauder - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Challenger | 13 (RangedDPS) | 219 |
| 52079 | Rowdy Marauder | `[Trash] [NORMAL] Rowdy Marauder - Marauders - Whitevale Adventure [WV-A-CBC]` | 40-50 | Group Minion | 13 (RangedDPS) | 219 |
| 52080 | Rowdy Marauder | `[Trash] [NORMAL] Rowdy Marauder - Whitevale Adventure - Group Cluster [WV-A-CBC]` | 40-50 | Group Minion | 14 (RangedDPS) | 219 |
| 52082 | Protostar Hammerbot | `[Trash] [NORMAL] Protostar Hammerbot - CH3 NINJA - Protostar - Whitevale Adventure [WV-A-C` | 40-50 | Group Minion | 11 (MeleeDPS) | 219 |
| 52083 | Protostar Battlebot | `[Trash] [NORMAL] Protostar Drillbot - CH3 NINJA - Protostar - Whitevale Adventure [WV-A-CB` | 40-50 | Group Challenger | 13 (RangedDPS) | 219 |
| 52092 | Darkspur Triggerman{p:Darkspur Triggermen} | `[Trash] [VETERAN] Darkspur Triggerman - VETERAN - Krogg Gang - Whitevale Adventure [WV-A-C` | 50 | Group Grunt | 13 (RangedDPS) | 709 |
| 52093 | Darkspur Gunman{p:Darkspur Gunmen} | `[Trash] [VETERAN] Darkspur Gunman - VETERAN - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 50 | Group Minion | 13 (RangedDPS) | 709 |
| 52094 | Darkspur Capo | `[Trash] [VETERAN] PE282 - Darkspur Capo - VETERAN - Krogg Gang - Whitevale Adventure [WV-A` | 50 | Group Challenger | 11 (MeleeDPS) | 709 |
| 52095 | Darkspur Enforcer | `[Trash] [VETERAN] Darkspur Enforcer - VETERAN - Krogg Gang - Whitevale Adventure [WV-A-CBC` | 50 | Group Grunt | 11 (MeleeDPS) | 709 |
| 52096 | Darkspur Goon | `[Trash] [VETERAN] Darkspur Goon - VETERAN - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 50 | Group Minion | 10 (MeleeDPS) | 709 |
| 52098 | Protostar Drillbot | `[Trash] [VETERAN] Protostar Drillbot - VETERAN - Protostar - Whitevale Adventure [WV-A-CBC` | 50 | Group Challenger | 21 (Tank) | 233 |
| 52099 | Protostar Battlebot | `[Trash] [VETERAN] Protostar Drillbot - VETERAN - Protostar - Whitevale Adventure [WV-A-CBC` | 50 | Group Challenger | 13 (RangedDPS) | 233 |
| 52100 | Protostar Hammerbot | `[Trash] [VETERAN] Protostar Hammerbot - VETERAN - Protostar - Whitevale Adventure [WV-A-CB` | 50 | Group Minion | 11 (MeleeDPS) | 233 |
| 52101 | Protostar Saboteur | `[Trash] [VETERAN] Protostar Saboteur - VETERAN - Protostar - Whitevale Adventure [WV-A-CBC` | 50 | Group Minion | 11 (MeleeDPS) | 233 |
| 52103 | Redmoon Buccaneer | `[Trash] [VETERAN] Redmoon Buccaneer - VETERAN - Marauders - Whitevale Adventure [WV-A-CBC]` | 50 | Group Challenger | 13 (RangedDPS) | 390 |
| 52106 | Redmoon Pirate | `[Trash] [VETERAN] Redmoon Pirate - VETERAN - Marauders - Whitevale Adventure [WV-A-CBC]` | 50 | Group Grunt | 13 (RangedDPS) | 390 |
| 52107 | Redmoon Privateer | `[Trash] [VETERAN] Redmoon Privateer - VETERAN - Marauders - Whitevale Adventure [WV-A-CBC]` | 50 | Group Grunt | 11 (MeleeDPS) | 390 |
| 52109 | Redmoon Scallywag | `[Trash] [VETERAN] Redmoon Scallywag - VETERAN - Marauders - Whitevale Adventure [WV-A-CBC]` | 50 | Group Grunt | 11 (MeleeDPS) | 390 |
| 52110 | Redmoon Deckhand | `[Trash] [VETERAN] Redmoon Deckhand - VETERAN - Marauders - Whitevale Adventure [WV-A-CBC]` | 50 | Group Minion | 13 (RangedDPS) | 390 |
| 52114 | Grinder Smashbot | `[Trash] [VETERAN] Grinder Smashbot - VETERAN - Freebots - Whitevale Adventure [WV-A-CBC]` | 50 | Group Grunt | 11 (MeleeDPS) | 1120 |
| 52117 | Thrasher Thug | `[Trash] [VETERAN] Thrasher Thug - VETERAN - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 50 | Group Minion | 10 (MeleeDPS) | 1124 |
| 52118 | Roller Ruffian | `[Trash] [VETERAN] Roller Ruffian - VETERAN - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 50 | Group Minion | 11 (MeleeDPS) | 1122 |
| 52119 | Ravok Goon | `[Trash] [VETERAN] Ravok Goon - VETERAN - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 50 | Group Minion | 11 (MeleeDPS) | 1123 |
| 52120 | Rocktown Guard | `[Trash] [VETERAN] Rocktown Guard - VETERAN - Summoned Improvements - Whitevale Adventure` | 50 | Group Grunt | 21 (Tank) | 1122 |
| 52122 | Darkspur Highwayman{p:Darkspur Highwaymen} | `[Trash] [VETERAN] Darkspur Highwayman - VETERAN - Whitevale Adventure [WV-A-CBC]` | 50 | Group Minion | 13 (RangedDPS) | 709 |
| 52124 | Darkspur Plunderer | `[Trash] [VETERAN] Darkspur Plunderer - VETERAN - HQ Attack - Whitevale Adventure` | 50 | Group Minion | 14 (RangedDPS) | 709 |
| 52127 | Redmoon Torcher | `[Trash] [VETERAN] Redmoon Torcher - VETERAN - Marauders - Whitevale Adventure` | 50 | Group Minion | 5 (OffensiveHealer) | 390 |
| 52128 | Darkspur Handler | `[Trash] [VETERAN] Darkspur Handler - VETERAN - Krogg Gang - Whitevale Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 219 |
| 52130 | Redmoon Thug | `[Trash] [VETERAN] Redmoon Thug - VETERAN - Marauders - Whitevale Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 390 |
| 52133 | Darkspur Operative | `[Trash] [VETERAN] Darkspur Operative - VETERAN - Krogg Gang - Whitevale Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 219 |
| 52135 | Darkspur Patron | `[Trash] [VETERAN] PE286 - Darkspur Patron - VETERAN - AdvWhitevale (WitS-SDB) (Objective F` | 50 | Group Minion | 13 (RangedDPS) | 990 |
| 52136 | Redmoon Negotiator | `Redmoon Negotiator - VETERAN - Krogg Gang - Whitevale Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 219 |
| 52137 | Protostar Executive | `Protostar Executive - VETERAN - Protostar - Whitevale Adventure` | 50 | Group Minion | 10 (MeleeDPS) | 219 |
| 52143 | Darkspur Patron | `[Trash] [VETERAN] PE286 - Darkspur Patron - VETERAN - AdvWhitevale (WitS-SDC) (Objective F` | 50 | Group Challenger | 10 (MeleeDPS) | 990 |
| 52144 | Thermock Hater | `[Trash] [VETERAN] Thermock Hater - VETERAN - Whitevale Adventure  - Human M` | 50 | Group Fodder | 2 (Bruiser) | 717 |
| 52145 | Thermock Hater | `[Trash] [VETERAN] Thermock Hater - VETERAN - Whitevale Adventure - Aurin F` | 50 | Group Fodder | 2 (Bruiser) | 717 |
| 52146 | Thermock Hater | `[Trash] [VETERAN] Thermock Hater - VETERAN - Whitevale Adventure  - Draken M` | 50 | Group Fodder | 2 (Bruiser) | 717 |
| 52147 | Thermock Hater | `[Trash] [VETERAN] Thermock Hater - VETERAN - Whitevale Adventure  - Human F` | 50 | Group Fodder | 2 (Bruiser) | 717 |
| 52148 | Thermock Hater | `[Trash] [VETERAN] Thermock Hater - VETERAN - Whitevale Adventure - Granok M` | 50 | Group Fodder | 2 (Bruiser) | 717 |
| 52149 | Deserter Drekaar | `[Boss] [VETERAN] PE300 - Deserter Drekaar - VETERAN - AdvWhitevale (Objective Target) [WV-` | 50 | Group Challenger | 11 (MeleeDPS) | 1169 |
| 52150 | Deserter Kolaza | `[Boss] [VETERAN] PE300 - Deserter Kolaza - VETERAN - AdvWhitevale (Objective Target) [WV-A` | 50 | Group Challenger | 11 (MeleeDPS) | 1169 |
| 52151 | Deserter Zania | `[Boss] [VETERAN] PE300 - Deserter Zania - VETERAN - AdvWhitevale (Objective Target) [WV-A-` | 50 | Group Challenger | 13 (RangedDPS) | 1169 |
| 52154 | Darkspur Anklebiter | `[Trash] [VETERAN] Darkspur Anklebiter - VETERAN - Whitevale Adventure - Group Cluster [WV-` | 50 | Group Minion | 10 (MeleeDPS) | 709 |
| 52155 | Redmoon Mastclimber | `[Trash] [VETERAN] Redmoon Mastclimber - VETERAN - Whitevale Adventure - Group Cluster [WV-` | 50 | Group Minion | 10 (MeleeDPS) | 390 |
| 52156 | Redmoon Zookeeper | `[Trash] [VETERAN] Redmoon Zookeeper - VETERAN - Whitevale Adventure - Group Cluster [WV-A-` | 50 | Group Minion | 14 (RangedDPS) | 390 |
| 52157 | Darkspur Packmaster | `[Trash] [VETERAN] Darkspur Packmaster - VETERAN - Whitevale Adventure - Group Cluster [WV-` | 50 | Group Minion | 13 (RangedDPS) | 709 |
| 52158 | Darkspur Hotshot | `[Trash] [VETERAN] Darkspur Hotshot - VETERAN - Krogg Gang - Whitevale Adventure [WV-A-CBC]` | 50 | Group Grunt | 13 (RangedDPS) | 709 |
| 52159 | Ravok Aggressor | `[Trash] [VETERAN] Ravok Aggressor - VETERAN - Misc Gang - Whitevale Adventure` | 50 | Group Minion | 13 (RangedDPS) | 1123 |
| 52160 | Roller Sharpshot | `[Trash] [VETERAN] Roller Sharpshot - VETERAN - Misc Gang - Whitevale Adventure` | 50 | Group Minion | 13 (RangedDPS) | 1122 |
| 52161 | Thrasher Thug | `[Trash] [VETERAN] Thrasher Thug - VETERAN - Ravok Loyalty 3 - Whitevale Adventure [WV-A-CB` | 50 | Group Minion | 10 (MeleeDPS) | 1124 |
| 52162 | Thrasher Blademaster | `[Trash] [VETERAN] Thrasher Blademaster - VETERAN - Ravok Loyalty 3 - Whitevale Adventure [` | 50 | Group Grunt | 11 (MeleeDPS) | 1124 |
| 52163 | Thrasher Blademaster | `[Trash] [VETERAN] Thrasher Blademaster - VETERAN - Ravok Loyalty 3 - Whitevale Adventure [` | 50 | Group Grunt | 11 (MeleeDPS) | 1124 |
| 52166 | "Pa" Thrasher | `[Boss] [VETERAN] "Pa" Thrasher - VETERAN - Misc Gang - Whitevale Adventure [WV-A-CBC]` | 50 | Group Challenger | 11 (MeleeDPS) | 1124 |
| 52171 | Negotiation Assistant | `[Trash] [VETERAN] Negotiation Assistant - VETERAN - Protostar Ch 1 - Whitevale Adventure -` | 50 | Group Challenger | 13 (RangedDPS) | 219 |
| 52172 | Negotiation Assistant | `[Trash] [VETERAN] Negotiation Assistant - VETERAN - Protostar Ch1 - Whitevale Adventure - ` | 50 | Group Challenger | 21 (Tank) | 219 |
| 52173 | Darkspur Hitman | `[Trash] [VETERAN] Darkspur Hitman - Krogg Gang - Whitevale Adventure Veteran [WV-A-CBC]` | 50 | Group Challenger | 13 (RangedDPS) | 1019 |
| 52174 | First Mate Barugh | `[Boss] [VETERAN] First Mate Barugh - VETERAN - Redmoon Marauders - Whitevale Adventure` | 50 | Group Challenger | 11 (MeleeDPS) | 219 |
| 52175 | Redmoon Hitman | `[Trash] [VETERAN] Redmoon Hitman - Marauders - Whitevale Adventure Veteran [WV-A-CBC]` | 50 | Group Challenger | 14 (RangedDPS) | 1019 |
| 52176 | Protostar Hitman | `[Trash] [VETERAN] Protostar Hitman - Protostar - Whitevale Adventure Veteran [WV-A-CBC]` | 50 | Group Challenger | 10 (MeleeDPS) | 1019 |
| 52177 | First Mate Barugh | `[Boss] [VETERAN] PE292 - First Mate Barugh  - VETERAN - AdvWhitevale` | 50 | Group Challenger | 11 (MeleeDPS) | 219 |
| 52179 | Redmoon Bruiser | `[Trash] [VETERAN] Redmoon Bruiser - VETERAN - Marauder Ch.1 - Whitevale Adventure [WV-A-CB` | 50 | Group Challenger | 10 (MeleeDPS) | 390 |
| 52185 | "Loose Lips" Galixio | `"Loose Lips" Galixio - VETERAN - Darkspur Informant - Krogg Gang - Whitevale Adventure` | 50 | Group Challenger | 13 (RangedDPS) | 219 |
| 52192 | Escaped Prisoner | `[Trash] [VETERAN] PE292 - Escaped Prisoner (Lasersaw) - VETERAN - Whitevale Adventure` | 50 | Group Minion | 13 (RangedDPS) | 218 |
| 52193 | Escaped Prisoner | `[Trash] [VETERAN] PE292 - Escaped Prisoner - VETERAN - Whitevale Adventure` | 50 | Group Fodder | 10 (MeleeDPS) | 218 |
| 52194 | First Mate Barugh | `[Boss] [VETERAN] PE293 - First Mate Barugh - VETERAN - Redmoon Marauders - Whitevale Adven` | 50 | Group Challenger | 11 (MeleeDPS) | 219 |
| 52195 | Darkspur Operative | `[Trash] [VETERAN] Darkspur Operative - VETERAN - Assassination Flavor - Whitevale Adventur` | 50 | Group Minion | 10 (MeleeDPS) | 219 |
| 52196 | Redmoon Scallywag | `[Trash] [VETERAN] Redmoon Scallywag - Marauders (Gather Intel) - VETERAN - Whitevale Adven` | 50 | Group Grunt | 11 (MeleeDPS) | 219 |
| 52197 | Redmoon Deckhand | `[Trash] [VETERAN] Redmoon Deckhand - Marauders (Gather Intel) - VETERAN - Whitevale Advent` | 50 | Group Minion | 13 (RangedDPS) | 219 |
| 52202 | Redmoon Pirate | `[Trash] [VETERAN] Redmoon Pirate - Marauders - VETERAN - NINJA CIRCLE - Whitevale Adventur` | 50 | Group Grunt | 13 (RangedDPS) | 656 |
| 52203 | Redmoon Scallywag | `[Trash] [VETERAN] Redmoon Scallywag - VETERAN - NINJA CIRCLE - Marauders - Whitevale Adven` | 50 | Group Grunt | 11 (MeleeDPS) | 656 |
| 52204 | Protostar Picobot | `[Trash] [VETERAN]  Protostar Picobot - VETERAN - Whitevale Adventure - Base Population` | 50 | Group Minion | 14 (RangedDPS) | 233 |
| 52205 | Darkspur Guard | `[Trash] [VETERAN] Darkspur Gunman - VETERAN - Ambush - Krogg Gang - Whitevale Adventure [W` | 50 | Group Minion | 13 (RangedDPS) | 709 |
| 52206 | Darkspur Guard | `[Trash] [VETERAN] Darkspur Enforcer - VETERAN - Ambush - Krogg Gang - Whitevale Adventure ` | 50 | Group Grunt | 11 (MeleeDPS) | 709 |
| 52207 | Darkspur Attacker | `[Trash] [VETERAN] Darkspur Goon - VETERAN - Ambush - Krogg Gang - Whitevale Adventure [WV-` | 50 | Group Minion | 10 (MeleeDPS) | 709 |
| 52208 | Darkspur Guard | `[Trash] [VETERAN] Darkspur Packmaster - VETERAN - Ambush - Whitevale Adventure - Group Clu` | 50 | Group Minion | 13 (RangedDPS) | 709 |
| 52209 | Redmoon Guard | `[Trash] [VETERAN] Redmoon Pirate - VETERAN - Ambush - Marauders - Whitevale Adventure [WV-` | 50 | Group Grunt | 13 (RangedDPS) | 390 |
| 52210 | Redmoon Guard | `[Trash] [VETERAN] Redmoon Scallywag - VETERAN - Ambush - Marauders - Whitevale Adventure [` | 50 | Group Grunt | 11 (MeleeDPS) | 390 |
| 52212 | Redmoon Attacker | `[Trash] [VETERAN] Redmoon Deckhand - VETERAN - Ambush - Marauders - Whitevale Adventure [W` | 50 | Group Minion | 13 (RangedDPS) | 390 |
| 52213 | Darkspur Guard | `[Trash] [VETERAN] Darkspur Packmaster - VETERAN - Ambush - Whitevale Adventure - Group Clu` | 50 | Group Minion | 13 (RangedDPS) | 709 |
| 52214 | Protostar Guard | `[Trash] [VETERAN] Protostar Hammerbot - VETERAN - Ambush - Protostar - Whitevale Adventure` | 50 | Group Minion | 11 (MeleeDPS) | 233 |
| 52215 | Darkspur VIP | `[Trash] [VETERAN] PE282 - Darkspur Capo - VETERAN - Ambush VIP - Krogg Gang - Whitevale Ad` | 50 | Group Challenger | 11 (MeleeDPS) | 709 |
| 52216 | Redmoon VIP | `[Trash] [VETERAN] Redmoon Privateer - VETERAN - Ambush VIP - Marauders - Whitevale Adventu` | 50 | Group Grunt | 11 (MeleeDPS) | 390 |
| 52217 | Protostar VIB | `[Trash] [VETERAN] Protostar Drillbot - VETERAN - Ambush VIP - Protostar - Whitevale Advent` | 50 | Group Challenger | 21 (Tank) | 233 |
| 52218 | Protostar Hammerbot | `[Trash] [VETERAN] Protostar Hammerbot - VETERAN - CH3 NINJA - Protostar - Whitevale Advent` | 50 | Group Minion | 11 (MeleeDPS) | 219 |
| 52219 | Protostar Battlebot | `[Trash] [VETERAN] PE296 - Protostar Drillbot - VETERAN - CH3 NINJA - Protostar - Whitevale` | 50 | Group Challenger | 13 (RangedDPS) | 219 |
| 52255 | Thermock Hater | `[Trash] [VETERAN] Thermock Hater - VETERAN - Whitevale Adventure - Mechari F` | 40-50 | Group Fodder | 2 (Bruiser) | 717 |
| 52256 | Protostar Hackerbot | `[Trash] [VETERAN] Protostar Hacker Bot - VETERAN - Whitevale Adventure [WV-A-CBC]` | 50 | Group Challenger | 11 (MeleeDPS) | 233 |
| 52343 | Parasite Probe | `[Trash] [VETERAN] Parasite Probe - PE367 Protostar Final - WhitevaleAdv` | 50 | Group Fodder | 27 (Townie) | 218 |
| 52366 | Protostar Cleanerbot | `[Trash] [VETERAN] PE296 - Protostar Cleaner Bot - VETERAN - Whitevale Adventure` | 50 | Group Challenger | 14 (RangedDPS) | 233 |
| 52387 | Onghr Loyalist | `[Trash] [VETERAN] Onghr Loyalist - VETERAN - Marauders - Whitevale Adventure` | 50 | Group Grunt | 10 (MeleeDPS) | 390 |
| 52388 | Onghr Supporter | `[Trash] [VETERAN] Onghr Supporter - VETERAN - Marauders - Whitevale Adventure [WV-A-CBC]` | 50 | Group Grunt | 13 (RangedDPS) | 390 |
| 68153 | K-9 Attack Hound | `[BOSS] K-9 Attack Hound - PE292 Marauder 2 - Whitevale Adv` | 40 | Group Minion | 10 (MeleeDPS) | 1168 |
| 68154 | K-9 Attack Hound | `[BOSS] K-9 Attack Hound VETERAN - PE292 Marauder 2 - Whitevale Adv` | 50 | Group Fodder | 10 (MeleeDPS) | 1168 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 23609 | Turbocharged Hoverhog | `Outlaw Hoverhog - Turbocharged - Whitevale Adventure` | 35 | Minion | 28 (Townie) | 219 |
| 23685 | Hoverbike  Powerup - Turbocharged | `Hoverbike -Turbocharged - Whitevale Adventure - Test` | 40 |  | 29 (Townie) | 219 |
| 23686 | Hoverbike  Powerup - Rocket Launcher | `Hoverbike - Rocket Launcher - Whitevale Adventure - Test` | 40 |  | 29 (Townie) | 219 |
| 23695 | Shady Character | `PE111 - Shady Character - Whitevale Adventure - Criminal - Overclock` | 40-50 |  | 29 (Townie) | 219 |
| 23698 | Clockhead Freebot | `PE111 - Clockhead Freebot - Whitevale Adventure - Criminal - Overclock DY` | 40-50 | Minion | 25 (Townie) | 219 |
| 23743 | Patrolling Officer | `Patroling Officer - Whitevale Adventure - Hazard Unit` | 45-50 | Superior | 5 (OffensiveHealer) | 219 |
| 23782 | Ric Longshanks | `Ric Longshanks - PE288 Darkspur 1 - Flavor - WhitevaleAdv` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23786 | Hoverbike | `Hoverbike - Whitevale Adventure - Intro` | 40 |  | 28 (Townie) | 219 |
| 23802 | Chest of Loot | `Chest of Loot - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 23803 | Pile of Loot | `Pile of Loot - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 23846 | Grinder Patchbot | `[Trash] [NORMAL] [DEPR] Grinder Patchbot - Freebots - Whitevale Adventure` | 40-50 | Grunt | 10 (MeleeDPS) | 1120 |
| 23891 | Thermock Citizen | `Thermock Citizen - Whitevale Adventure - Gal Farmer Human Male Flavor - DY` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23892 | Thermock Citizen | `Thermock Citizen 02 - Whitevale Adventure - Aurin Female` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23893 | Thermock Citizen | `Thermock Citizen 03 - Whitevale Adventure - Draken Male` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23894 | Thermock Citizen | `Thermock Citizen 04 - Whitevale Adventure  - Human Female` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23895 | Thermock Citizen | `Thermock Citizen 05 - Whitevale Adventure - Flavor 2 Sexy Human Female` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23899 | Thermock Citizen | `Thermock Citizen 06 - Whitevale Adventure - Male Granok` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23900 | Thermock Citizen | `Thermock Citizen 07 - Whitevale Adventure - Chua Male` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23901 | Thermock Citizen | `Thermock Citizen 08 - Whitevale Adventure - Draken Male` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23902 | Thermock Citizen | `Thermock Citizen 09 - Whitevale Adventure - Aurin Male - DY` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23903 | Thermock Citizen | `Thermock Citizen 10 - Whitevale Adventure - Rowdy Chua Male - DY` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23906 | Thermock Citizen | `Thermock Citizen 11 - Whitevale Adventure - Human Male - Flavor` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23907 | Thermock Citizen | `Thermock Citizen 11 - Whitevale Adventure - Human Male Gray - DY` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23908 | Thermock Citizen | `Thermock Citizen 12 - Whitevale Adventure - Lopp Flavor` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23914 | Thermock Citizen | `Thermock Citizen 13 - Whitevale Adventure - Draken Female` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23915 | Thermock Citizen | `Thermock Citizen 14 - Whitevale Adventure - Draken Female 2` | 40-50 | Grunt | 25 (Townie) | 219 |
| 23944 | Oil Slick 1 | `Oil Slick 1 - Whitevale Adventure - Escape Stage` | 40 | Minion | 29 (Townie) | 219 |
| 23945 | Bomberbot | `Bomber Bot - Whitevale Adventure - Fodder - Escape` | 40-50 | Minion | 27 (Townie) | 219 |
| 23948 | Oil Slick 2 | `Oil Slick 2 - Whitevale Adventure - Escape Stage` | 40 | Minion | 29 (Townie) | 219 |
| 23949 | Oil Slick 3 | `Oil Slick 3 - Whitevale Adventure - Escape Stage` | 40 | Minion | 29 (Townie) | 219 |
| 23950 | Oil Slick 4 | `Oil Slick 4 - Whitevale Adventure - Escape Stage` | 40 | Minion | 29 (Townie) | 219 |
| 24151 | Player Gang Graffiti | `Whitevale Adventure - Player Gang Grafitti - Player HQ Fluff Creature` | 1 |  | 29 (Townie) | 219 |
| 24170 | Protostar Weapon Prototype | `Protostar Weapon Prototype - Whitevale Adventure` | 1 | Group Grunt | 29 (Townie) | 219 |
| 24189 | Crate of Parts | `Merchant Crate - Criminal - Extortion - Whitevale Adventure` | 40-50 | Grunt | 29 (Townie) | 988 |
| 24190 | Barrel of Fish | `Merchant Crate - Criminal - Extortion - Whitevale Adventure` | 40-50 | Grunt | 29 (Townie) | 988 |
| 24191 | Container of Spices | `Merchant Crate - Criminal - Extortion - Whitevale Adventure` | 40-50 | Grunt | 29 (Townie) | 988 |
| 24192 | Merchant Andus | `Andus - Whitevale Adventure - Stage 1 - Extortion` | 40 | Challenger | 25 (Townie) | 219 |
| 24193 | Merchant Zolo | `Zolo - Whitevale Adventure - Stage 1 - Extortion` | 40 | Challenger | 25 (Townie) | 219 |
| 24194 | Quartermaster Hillary | `Hillary - Whitevale Adventure - Stage 1 - Extortion` | 40 | Challenger | 25 (Townie) | 219 |
| 24295 | Darkspur Hoverbike | `PE114 - Darkspur Hoverbike - Vehicle - Whitevale Adventure - Criminal Enterprise - Theft` | 40-50 | Minion | 28 (Townie) | 219 |
| 24302 | Crate of Valuables | `Crate of Valuables - Whitevale Adventure - Criminal - Robbery` | 40 |  | 29 (Townie) | 219 |
| 24303 | Mister Fuzion | `[Boss] [NORMAL] Mister Fuzion - Whitevale Adventure - Geargrinder Faction Leader - Flavor` | 40-50 | Group Prime | 25 (Townie) | 219 |
| 24304 | Big Junior | `Big Junior - Whitevale Adventure - Flavor` | 40-50 | Grunt | 25 (Townie) | 219 |
| 24306 | Rollo the Fence | `Rollo the Fence - Whitevale Adventure - Criminal - Robbery` | 40 |  | 29 (Townie) | 219 |
| 24316 | Sunken Valuables | `Sunken Valuables 1 - Whitevale Adventure - Stage 1` | 40 | Minion | 29 (Townie) | 219 |
| 24317 | Sunken Valuables | `Sunken Valuables 2 - Whitevale Adventure - Stage 1` | 40 | Minion | 29 (Townie) | 219 |
| 24365 | Darkspur Hoverbike | `PE114 - Darkspur Hoverbike - Activate - Whitevale Adventure - Criminal Enterprise - Theft` | 40 |  | 29 (Townie) | 219 |
| 24380 | Hoverbike Drop-Off Indicator | `Hoverbike Drop-Off Indicator - Whitevale Adventure ` | 1 |  | 29 (Townie) | 219 |
| 24381 | Degenerate Freebot | `Degenerate Freebot 1 - Whitevale Adventure - CD` | 40-50 | Minion | 25 (Townie) | 219 |
| 24382 | Degenerate Freebot | `Degenerate Freebot 2 - Whitevale Adventure - CD` | 40-50 | Minion | 25 (Townie) | 219 |
| 24383 | Junior Intern | `Junior Intern - Whitevale Adventure - CD` | 40-50 | Minion | 25 (Townie) | 219 |
| 24413 | Protostar Equipment | `Protostar Equipment - Stage 1 - Whitevale Adventure` | 40 |  | 29 (Townie) | 0 |
| 24414 | Protostar Equipment | `Protostar Equipment - Stage 1 - Whitevale Adventure` | 40 |  | 29 (Townie) | 0 |
| 24416 | Protostar Equipment | `Protostar Equipment - Stage 1 - Whitevale Adventure` | 40 |  | 29 (Townie) | 0 |
| 24476 | Thermock Bartender | `Thermock Bartender - Whitevale Adventure - CLD` | 40-50 | Grunt | 25 (Townie) | 219 |
| 24522 | Upgrades - Protostar HQ | `Whitevale Adventure - Upgrade Depot - Protostar HQ` | 40 |  | 29 (Townie) | 219 |
| 24541 | Upgrades - Protostar Business District | `Whitevale Adventure - Upgrade Depot - Protostar Business District` | 40 |  | 29 (Townie) | 219 |
| 24542 | Upgrades - Protostar Robot Slums | `Whitevale Adventure - Upgrade Depot - Protostar Robot Slums` | 40 |  | 29 (Townie) | 219 |
| 24543 | Upgrades - Protostar Arms Market | `Whitevale Adventure - Upgrade Depot - Protostar Arms Market` | 40 |  | 29 (Townie) | 219 |
| 24544 | Upgrades - Marauder Bar | `Whitevale Adventure - Upgrade Depot - Marauder Bar` | 40 |  | 29 (Townie) | 219 |
| 24545 | Upgrades - Marauder Docks | `Whitevale Adventure - Upgrade Depot - Marauder Docks` | 40 |  | 29 (Townie) | 219 |
| 24546 | Upgrades - Marauder Flotilla | `Whitevale Adventure - Upgrade Depot - Marauder Flotilla` | 40 |  | 29 (Townie) | 219 |
| 24547 | Upgrades - Marauder HQ | `Whitevale Adventure - Upgrade Depot - Marauder HQ` | 40 |  | 29 (Townie) | 219 |
| 24548 | Upgrades - Darkspur Warehouse District | `Whitevale Adventure - Upgrade Depot - Darkspur Warehouse District` | 40 |  | 29 (Townie) | 219 |
| 24549 | Upgrades - Darkspur Residential Area | `Whitevale Adventure - Upgrade Depot - Darkspur Residential Area` | 40 |  | 29 (Townie) | 219 |
| 24550 | Upgrades - Darkspur HQ | `Whitevale Adventure - Upgrade Depot - Darkspur HQ` | 40 |  | 29 (Townie) | 219 |
| 24551 | Upgrades - Darkspur Shops | `Whitevale Adventure - Upgrade Depot - Darkspur Shops` | 40 |  | 29 (Townie) | 219 |
| 24575 | Upgrades - Player HQ | `Whitevale Adventure - Upgrade Depot - Player HQ` | 40 |  | 29 (Townie) | 219 |
| 24611 | Freebot Ruffian | `Freebot Ruffian 1 - Whitevale Adventure - CD` | 40-50 | Minion | 25 (Townie) | 219 |
| 24612 | Freebot Hooligan | `Freebot Hooligan - Whitevale Adventure - CD` | 40-50 | Minion | 25 (Townie) | 219 |
| 24709 | Wanted Poster | `Wanted Poster 0 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24710 | Wanted Poster | `Wanted Poster 1 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24711 | Wanted Poster | `Wanted Poster 2 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24712 | Wanted Poster | `Wanted Poster 3 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24721 | Neon Sign | `Neon Sign 1 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24722 | Neon Sign | `Neon Sign 2 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24723 | Neon Sign | `Neon Sign 3 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24724 | Neon Sign | `Neon Sign 4 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24725 | Neon Sign | `Neon Sign 5 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24726 | Neon Sign | `Neon Sign 6 - Whitevale Adventure - Fluff Spawn` | 1 |  | 29 (Townie) | 0 |
| 24733 | Micro Portal | `Micro Portal - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 24736 | Protostar Signal Beacon | `Whitevale Adventure - Protostar Signal Beacon` | 1 |  | 29 (Townie) | 219 |
| 24741 | Protostar Signal Beacon | `Whitevale Adventure - Final Protostar Signal Beacon` | 1 |  | 29 (Townie) | 0 |
| 24773 | Big Fire | `Big Fire - Whitevale Adventure` | 40 | Fodder | 29 (Townie) | 219 |
| 24956 | Rocketeer's Hoverhog | `Outlaw Hoverhog - Rocketlauncher - Whitevale Adventure` | 35 | Minion | 28 (Townie) | 219 |
| 24957 | Slick Hoverhog | `Outlaw Hoverhog - Oil Slick - Whitevale Adventure` | 35 | Minion | 28 (Townie) | 219 |
| 24958 | Pyromaniac's Hoverhog | `Outlaw Hoverhog - Flamethrower - Whitevale Adventure` | 35 | Minion | 28 (Townie) | 219 |
| 25002 | Darkspur Hostage | `Darkspur Hostage - Human M - Whitevale Adventure - Fluff Spawn` | 1 | Minion | 29 (Townie) | 0 |
| 25003 | Darkspur Hostage | `Darkspur Hostage - Human F - Whitevale Adventure - Fluff Spawn` | 1 | Minion | 29 (Townie) | 0 |
| 25004 | Darkspur Hostage | `Darkspur Hostage - Krogg - Whitevale Adventure - Fluff Spawn` | 1 | Minion | 29 (Townie) | 0 |
| 25005 | Protostar Hostage | `Protostar Hostage - Whitevale Adventure - Fluff Spawn` | 1 | Minion | 29 (Townie) | 0 |
| 25007 | Redmoon Hostage | `Redmoon Hostage - Eeklu - Whitevale Adventure - Fluff Spawn` | 1 | Minion | 29 (Townie) | 0 |
| 25008 | Redmoon Hostage | `Redmoon Hostage - Grund - Whitevale Adventure - Fluff Spawn` | 1 | Minion | 29 (Townie) | 0 |
| 25009 | Redmoon Hostage | `Redmoon Hostage - Ograh - Whitevale Adventure - Fluff Spawn` | 1 | Minion | 29 (Townie) | 0 |
| 25010 | Hired Gun | `Hired Gun - Human F - Whitevale Adventure - Fluff Spawn` | 1 | Minion | 29 (Townie) | 0 |
| 25011 | Hired Gun | `Hired Gun - Human M - Whitevale Adventure - Fluff Spawn` | 1 | Minion | 29 (Townie) | 0 |
| 25034 | Darkspur Legitimate Businessman | `Darkspur Legitimate Businessman - Krogg Gang - Whitevale Adventure` | 40-50 | Minion | 10 (MeleeDPS) | 990 |
| 25081 | Getaway Hoverhog | `Darkspur Getaway Hoverhog - Whitevale Adventure` | 35 |  | 28 (Townie) | 219 |
| 25111 | Off Duty Constable | `Police Flavor 1 - Whitevale Adventure` | 40-50 | Minion | 25 (Townie) | 0 |
| 25112 | Off Duty Constable | `Police Flavor 2 - Whitevale Adventure` | 40-50 | Minion | 25 (Townie) | 0 |
| 25114 | Thermock Police Chief | `Thermock Police Chief - Whitevale Adventure` | 40-50 | Minion | 25 (Townie) | 0 |
| 25144 | Hanging Spotlight | `Whitevale Adventure - Flavor - Hanging Spotlight` | 1 |  | 29 (Townie) | 0 |
| 25166 | Invisible Unit | `Whitevale Adventure - Invisible Unit - Fire Target` | 25 |  | 29 (Townie) | 219 |
| 25630 | Dominion Transport | `Dominion Transport - Whitevale Adventure - Flavor` | 1 |  | 29 (Townie) | 219 |
| 25647 | Shadowy Figure | `Shadowy Figure - Whitevale Adventure - Flavor` | 40 |  | 29 (Townie) | 219 |
| 25691 | Stolen Goods Drop-Off Indicator | `Stolen Goods Indicator - Whitevale Adventure - Criminal - Robbery` | 1 |  | 29 (Townie) | 219 |
| 26154 | Honeyhive Sentinel | `Honeyhive Sentinel - Standard D2` | 16-18 | Challenger | 14 (RangedDPS) | 901 |
| 26155 | Honeyhive Guardian | `Honeyhive Guardian - Fodder D1` | 16-18 | Minion | 10 (MeleeDPS) | 901 |
| 37801 | Contraband Pallet | `PE282 - Contraband Pallet - Whitevale Adventure - Ambush` | 40 | Fodder | 29 (Townie) | 218 |
| 37816 | Burning Building | `Burning Building - Whitevale Adventure - Criminal - Arson` | 45-50 | Group Challenger | 29 (Townie) | 219 |
| 37841 | Invisible Unit for Ambush Events | `Whitevale Adventure -  Invisible Unit for Ambush Events` | 1 | Fodder | 29 (Townie) | 219 |
| 37842 | Cartel Firefighter | `[Trash] [NORMAL] Firefighter - Criminal - Arson - Whitevale Adventure` | 40-50 | Superior | 5 (OffensiveHealer) | 988 |
| 37929 | Tagging Target | `Tagging Target - Whitevale Adventure - Criminal - Tagging` | 1 |  | 29 (Townie) | 219 |
| 37967 | Crate of Contraband | `Crate of Contraband - Whitevale Adventure - Pilfer A` | 1 |  | 29 (Townie) | 219 |
| 37999 | Murdered Thermock Citizen | `Murdered Thermock Citizen - Whitevale Adventure - Gal Farmer Human Male - Flavor` | 40-50 |  | 11 (MeleeDPS) | 219 |
| 38000 | Murdered Thermock Citizen | `Murdered Thermock Citizen 02 - Whitevale Adventure - Aurin Female - Flavor` | 40-50 |  | 25 (Townie) | 219 |
| 38001 | Murdered Thermock Citizen | `Murdered Thermock Citizen 03 - Whitevale Adventure - Draken Male - Flavor` | 40-50 |  | 11 (MeleeDPS) | 219 |
| 38002 | Murdered Thermock Citizen | `Murdered Thermock Citizen 04 - Whitevale Adventure - Human Female - Flavor` | 40-50 |  | 11 (MeleeDPS) | 219 |
| 38003 | Murdered Thermock Citizen | `Murdered Thermock Citizen 06 - Whitevale Adventure - Male Granok - Flavor` | 40-50 |  | 25 (Townie) | 219 |
| 38006 | Murdered Thermock Citizen | `Murdered Thermock Citizen 12 - Corpse - Whitevale Adventure - Lopp - Flavor` | 40-50 |  | 29 (Townie) | 219 |
| 38008 | Murdered Redmoon Deckhand | `Murdered Redmoon Deckhand - Marauders - Whitevale Adventure - Flavor` | 40-50 |  | 13 (RangedDPS) | 390 |
| 38009 | Murdered Redmoon Pirate | `Murdered Redmoon Pirate - Marauders - Whitevale Adventure - Flavor Corpse` | 40-50 |  | 13 (RangedDPS) | 390 |
| 38010 | Murdered Clockhead Freebot | `Murdered Clockhead Freebot - Whitevale Adventure - Flavor` | 40-50 |  | 25 (Townie) | 219 |
| 38011 | Murdered Grinder Patchbot | `Murdered Grinder Patchbot - Freebots - Whitevale Adventure - Flavor` | 40-50 |  | 7 (DefensiveHealer) | 233 |
| 38209 | Darkspur Speeder | `PE286 - Darkspur Speeder - AdvWhitevale (WitS-SDA) (Objective Target) - FA` | 40 | Fodder | 29 (Townie) | 219 |
| 38298 | Poison Barrel | `PE286 - Poison Barrel - AdvWhitevale (WitS-SMA) (Objective Target) - FA` | 40 | Fodder | 29 (Townie) | 219 |
| 38350 | Blood Splatter | `Blood Splatter Unit - Whitevale Adventure - Flavor` | 44 |  | 29 (Townie) | 219 |
| 38353 | Black Blood Splatter | `Black Blood Splatter Unit - Whitevale Adventure - Flavor` | 44 |  | 29 (Townie) | 219 |
| 38364 | Darkspur Goon | `[Trash] [NORMAL] PE286 - Darkspur Goon - AdvWhitevale (WitS-SDB) (Objective Target)` | 40-50 | Challenger | 13 (RangedDPS) | 990 |
| 38370 | Crate of Valuables{p:Crates of Valuables} | `Crate of Valuables - Whitevale Adventure - Pilfer B - Real` | 1 |  | 29 (Townie) | 219 |
| 38371 | Crate of Valuables{p:Crates of Valuables} | `Crate of Valuables - Whitevale Adventure - Pilfer B - Decoy` | 1 |  | 29 (Townie) | 219 |
| 38394 | Tony Two-Tongues | `Tony Two-Tongues - Gather Intel - Whitevale Adventure` | 40 | Group Fodder | 25 (Townie) | 219 |
| 38451 | Redmoon Bruiser | `[Trash] [NORMAL] PE286 - Redmoon Bruiser - AdvWhitevale (WitS-SMB) (Objective Target) - FA` | 40-50 | Challenger | 10 (MeleeDPS) | 219 |
| 38452 | Redmoon Bullseye | `[Trash] [NORMAL] PE286 - Redmoon Bullseye - AdvWhitevale (WitS-SMB) (Objective Target) - F` | 40-50 | Superior | 13 (RangedDPS) | 219 |
| 38453 | Redmoon Slasher | `[Trash] [NORMAL] PE286 - Redmoon Slasher - AdvWhitevale (WitS-SMB) (Objective Target) - FA` | 40-50 | Challenger | 11 (MeleeDPS) | 219 |
| 38454 | Redmoon Pounder | `[Trash] [NORMAL] PE286 - Redmoon Pounder - AdvWhitevale (WitS-SMB) (Objective Target) - FA` | 40-50 | Challenger | 21 (Tank) | 219 |
| 38470 | Redmoon Ship | `PE286 - Redmoon Ship - AdvWhitevale (WitS-SMC) (Objective Flavor) - FA` | 40-50 |  | 29 (Townie) | 219 |
| 38471 | Ship Controls | `PE286 - Ship Controls - AdvWhitevale (WitS-SMC) (Objective Target) - FA` | 40-50 |  | 29 (Townie) | 219 |
| 38531 | Darkspur Drink | `PE286 - Darkspur Drink - AdvWhitevale (WitS-SDC) (Objective Target)` | 40 |  | 29 (Townie) | 990 |
| 38549 | Empty Crate | `Empty Crate - Gathering Intel - Whitevale Adventure` | 40-50 |  | 29 (Townie) | 219 |
| 38571 | Protostar Aggressor | `PE286 - Protostar Aggressor - AdvWhitevale (WitS-SPA) (Objective Flavor)` | 40 | Minion | 25 (Townie) | 256 |
| 38573 | Freebot Aggressor | `PE286 - Freebot Aggressor - AdvWhitevale (WitS-SPA) (Objective Flavor)` | 40 | Minion | 25 (Townie) | 256 |
| 38574 | Assembly Controls | `PE286 - Assembly Controls - AdvWhitevale (WitS-SPA) (Objective Target)` | 40 |  | 29 (Townie) | 219 |
| 38576 | Associate Roboticist | `PE286 - Associate Roboticist - AdvWhitevale (WitS-SPA) (Objective Flavor)` | 40 | Minion | 25 (Townie) | 256 |
| 38618 | Cogs | `[Trash] [NORMAL] Cogs - AdvWhitevale (Hostage-Gear)` | 40-50 | Grunt | 11 (MeleeDPS) | 219 |
| 38619 | Bloody Zena | `[Trash] [NORMAL] Bloody Zena - AdvWhitevale (Hostage-Ravok)` | 40-50 | Grunt | 11 (MeleeDPS) | 219 |
| 38621 | Mercenary Krugar | `[Trash] [NORMAL] Mercenary Krugar - AdvWhitevale (Hostage-Merc)` | 40-50 | Grunt | 10 (MeleeDPS) | 219 |
| 38928 | Mister Fuzion | `[Boss] [NORMAL] Mister Fuzion - Gear Grinders - Whitevale Adventure` | 40-50 | Group Superior | 25 (Townie) | 1126 |
| 38952 | Magnetic Land Mine | `[Trash] [NORMAL] [VETERAN] Landmine - Whitevale Adventure` | 40-50 | Challenger | 29 (Townie) | 233 |
| 38961 | Darkspur HQ | `Darkspur HQ - AdvWhitevale (Teleporter)` | 40 |  | 29 (Townie) | 219 |
| 38962 | Marauder HQ | `Marauder HQ - AdvWhitevale (Teleporter)` | 40 |  | 29 (Townie) | 219 |
| 38963 | Protostar HQ | `Protostar HQ - AdvWhitevale (Teleporter)` | 40 |  | 29 (Townie) | 219 |
| 39004 | Bot Part | `Bot Parts - Whitevale Adventure - Loyalty - Robbery` | 40 |  | 29 (Townie) | 219 |
| 39005 | Bot Depositorium | `Bot Depositorium - Whitevale Adventure - Loyalty - Robbery` | 40 |  | 29 (Townie) | 219 |
| 39074 | Haywire Bot | `Haywire Bot - Gear Grinders - Whitevale Adventure` | 40-50 | Superior | 25 (Townie) | 219 |
| 39099 | Medical Station | `PE301 - Medical Station - AdvWhitevale (Objective Flavor)` | 40 |  | 29 (Townie) | 219 |
| 39130 | Fix-O-Tron | `Bot Reprogrammer - Loyalty - Whitevale Adventure` | 40 | Challenger | 29 (Townie) | 219 |
| 39160 | Arriving Shipment | `PE286 - Arriving Shipment - AdvWhitevale (WitS-SPB) (Objective Target)` | 40 | Fodder | 29 (Townie) | 255 |
| 39196 | Currency Inconspicuator | `PE286 - Currency Inconspicuator - AdvWhitevale (WitS-SPC) (Objective Target)` | 40 |  | 29 (Townie) | 255 |
| 39498 | Scion Recruit | `PE295 - Dead Scion Recruit - AdvWhitevale (PCB1a)` | 40-50 | Fodder | 25 (Townie) | 219 |
| 39499 | Scion Recruit | `PE295 - Dead Scion Recruit - AdvWhitevale (PCB1b)` | 40-50 | Fodder | 25 (Townie) | 219 |
| 39500 | Scion Recruit | `PE295 - Dead Scion Recruit - AdvWhitevale (PCB2a)` | 40-50 | Fodder | 25 (Townie) | 219 |
| 39501 | Scion Recruit | `PE295 - Dead Scion Recruit - AdvWhitevale (PCB2b)` | 40-50 | Fodder | 25 (Townie) | 219 |
| 39502 | Scion Recruit | `PE295 - Dead Scion Recruit - AdvWhitevale (PCB3a)` | 40-50 | Fodder | 25 (Townie) | 219 |
| 39503 | Scion Recruit | `PE295 - Dead Scion Recruit - AdvWhitevale (PCB3b)` | 40-50 | Fodder | 25 (Townie) | 219 |
| 39524 | Protostar Accruals Agent | `Protostar Accruals Agent - Protostar - Whitevale Adventure` | 40 | Fodder | 10 (MeleeDPS) | 219 |
| 39531 | Business Owner | `Business Owner 1 - Protostar Info - Whitevale Adventure` | 40 | Challenger | 25 (Townie) | 1129 |
| 39539 | Business Owner | `Business Owner 2 - Protostar Info - Whitevale Adventure` | 40 | Challenger | 25 (Townie) | 1129 |
| 39540 | Business Owner | `Business Owner 3 - Protostar Info - Whitevale Adventure` | 40 | Challenger | 25 (Townie) | 1129 |
| 39677 | Shiphand Door | `Shiphand Door - Can Open - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 39678 | Shiphand Door - CLOSED | `Shiphand Door - CLOSED - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 39707 | Ric Longshanks | `Ric Longshanks - Protostar CH.1 Version - Whitevale Adventure` | 40 | Grunt | 25 (Townie) | 219 |
| 39717 | Energized Electrode | `PE295 - Energized Electrode - AdvWhitevale` | 40-50 | Superior | 29 (Townie) | 219 |
| 39785 | Mama Barugh's Moonshine | `Crate of Moonshine - Marauder Ch.1 - Whitevale Adventure` | 40 | Fodder | 29 (Townie) | 1277 |
| 39786 | Cache of Explosives | `Cache of Explosives - Marauder Ch.1 - Whitevale Adventure` | 40 | Fodder | 29 (Townie) | 1277 |
| 39787 | Razortail Pen | `Razortail Pen - Marauder Ch.1 - Whitevale Adventure` | 40 | Fodder | 29 (Townie) | 1277 |
| 39788 | Fur Trader Supplies | `Fur Trader Supplies - Marauder Ch.1 - Whitevale Adventure` | 40 | Fodder | 29 (Townie) | 1277 |
| 39789 | Pitch Supply | `Pitch Supply - Marauder Ch.1 - Whitevale Adventure` | 40 | Fodder | 29 (Townie) | 1277 |
| 39806 | Shipping Container | `PE295 - Shipping Container - AdvWhitevale` | 40 |  | 29 (Townie) | 219 |
| 39807 | Lifter Controls | `PE295 - Lifter Controls - AdvWhitevale` | 40 |  | 29 (Townie) | 219 |
| 39839 | Redmoon Tether Bomb | `[Trash] [NORMAL] [VETERAN] Redmoon Tether Bomb - Whitevale Adventure - Remoon Boss Fight` | 40-50 | Fodder | 10 (MeleeDPS) | 218 |
| 39855 | Holding Cells | `Holding Cells - AdvWhitevale (Teleporter)` | 40-50 |  | 29 (Townie) | 219 |
| 39877 | Gate Controls | `PE292 - Gate Controls - AdvWhitevale` | 40 |  | 29 (Townie) | 219 |
| 39878 | Prison Gate | `PE292 - Prison Gate - AdvWhitevale` | 40 |  | 29 (Townie) | 219 |
| 39890 | Pitch | `Pitch - Marauder Ch.1 - Whitevale Adventure` | 40 | Minion | 29 (Townie) | 219 |
| 39903 | Tundra Jabbit | `Tundra Jabbit - Marauder Ch.1 - Whitevale Adventure` | 1 | Fodder | 3 (Commander) | 174 |
| 39982 | Body Bag | `Body Bag - Darkspur Ch.1 - Whitevale Adventure` | 40-50 | Fodder | 29 (Townie) | 219 |
| 39986 | Wanda Jae | `Wanda Jae - Whitevale Adventure - Rocktown Rollers Faction Leader - Flavor` | 40-50 | Group Prime | 25 (Townie) | 219 |
| 39987 | Zok the Butcher | `Zok the Butcher - Whitevale Adventure - Sons of Ravok Faction Leader - Flavor` | 40-50 | Group Prime | 25 (Townie) | 219 |
| 39988 | Body Bag Anchor | `Body Bag Anchor - Darkspur Ch.1 - Whitevale Adventure` | 40-50 | Fodder | 29 (Townie) | 219 |
| 40256 | Protostar Special Delivery | `PE367 - Protostar Special Delivery - PE367 Protostar Final - WhitevaleAdv` | 40 |  | 29 (Townie) | 219 |
| 40289 | Protostar Special Delivery | `- Protostar Special Delivery - Gib Unit - PE367 Protostar Final - WhitevaleAdv` | 40 | Fodder | 29 (Townie) | 0 |
| 40297 | Blood Scion Grunt | `Blood Scion [Exile] - Whitevale Adventure - Intro` | 40-50 |  | 29 (Townie) | 219 |
| 40358 | Hoverbike | `Exile Hoverbike - Whitevale Adventure - Outro` | 40 |  | 28 (Townie) | 219 |
| 40363 | Flammable Canister | `Flammable Canister - Whitevale Adventure - Intro` | 1 |  | 29 (Townie) | 219 |
| 40369 | Map of Thermock | `Map of Thermock - Whitevale Adventure - Intro` | 1 |  | 29 (Townie) | 219 |
| 40372 | Darkspur Hoverbike | `Darkspur Hoverbike - Whitevale Adventure - Intro` | 1 |  | 29 (Townie) | 219 |
| 40408 | Scion Recruit | `Scion Recruit - AdvWhitevale - Human M - Flavor` | 40-50 | Fodder | 25 (Townie) | 219 |
| 40409 | Scion Recruit | `Scion Recruit - AdvWhitevale - Human F - Flavor` | 40-50 | Fodder | 25 (Townie) | 219 |
| 40410 | Scion Recruit | `Scion Recruit - AdvWhitevale - Human M 2 - Flavor` | 40-50 | Fodder | 25 (Townie) | 219 |
| 40411 | Scion Recruit | `Scion Recruit - AdvWhitevale - Human F 2 - Flavor` | 40-50 | Fodder | 25 (Townie) | 219 |
| 40421 | Sons of Ravok Banner | `Sons of Ravok Banner - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40422 | Sons of Ravok Brazier | `Sons of Ravok Brazier - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40423 | Sons of Ravok Horn | `Sons of Ravok Horn - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40425 | Rocktown Rollers Beer 1 | `Rocktown Rollers Beer 1 - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40426 | Rocktown Rollers Beer 2 | `Rocktown Rollers Beer 2 - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40427 | Rocktown Rollers Beer 3 | `Rocktown Rollers Beer 3 - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40428 | Rocktown Rollers Drop Pod Closed | `Rocktown Rollers Drop Pod Closed - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40429 | Geargrinders Transformer | `Geargrinders Transformer - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40430 | Geargrinders Fencepost | `Geargrinders Fencepost - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40431 | Geargrinders Speakerbot | `Geargrinders Speakerbot- Whitevale Adv - Flavor` | 1 | Fodder | 29 (Townie) | 219 |
| 40437 | Geargrinders Radiator | `Geargrinders Radiator - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40440 | Darkspur Felon | `[Trash] [NORMAL] PE369 - Darkspur Felon - FHuman Pistols FlakShot - Whitevale Adventure` | 40-50 | Challenger | 13 (RangedDPS) | 709 |
| 40441 | Darkspur Gunman | `[Trash] [NORMAL] PE369 - Darkspur Gunman - FHuman Rifle ShellStorm - Whitevale Adventure` | 40-50 | Challenger | 13 (RangedDPS) | 709 |
| 40442 | Darkspur Button Man | `[Trash] [NORMAL] PE369 - Darkspur Button Man - MHuman Pistols FlakShot - Whitevale Adventu` | 40-50 | Challenger | 13 (RangedDPS) | 709 |
| 40443 | Darkspur Lackey | `[Trash] [NORMAL] PE369 - Darkspur Lackey - MHuman Rifle ShellStorm - Whitevale Adventure` | 40-50 | Challenger | 13 (RangedDPS) | 709 |
| 40447 | Rocktown Rollers Drop Pod Opened | `Rocktown Rollers Drop Pod Opened - Whitevale Adv - Flavor` | 1 |  | 29 (Townie) | 219 |
| 40471 | Blood Splatter | `Blood Splatter - Whitevale Adventure - Intro` | 44 |  | 29 (Townie) | 219 |
| 40473 | Burning Building | `Burning Building - Whitevale Adventure - Intro` | 40-50 | Group Challenger | 29 (Townie) | 219 |
| 40514 | Blood Scion Grunt | `Blood Scion [Dominion]- Whitevale Adventure - Intro` | 40-50 |  | 29 (Townie) | 219 |
| 40801 | Emergency Door Release | `Emergency Door Release - Protostar Chapter 3 - Whitevale Adventure` | 40 |  | 29 (Townie) | 219 |
| 40802 | Tundra Jabbit | `Tundra Jabbit - Whitevale Adventure -  Critter` | 1 | Fodder | 3 (Commander) | 174 |
| 40850 | Explosive Barrel | `PE295 - Explosive Barrel - Whitevale Adventure (Flavor)` | 40 | Fodder | 29 (Townie) | 219 |
| 40866 | Companionbot | `Companionbot - Whitevale Adventure - Flavor` | 40-50 | Grunt | 25 (Townie) | 219 |
| 40912 | Hoverbike | `Hoverbike - Whitevale Adventure - Sons of Ravok` | 40 |  | 28 (Townie) | 219 |
| 40913 | Hoverbike | `Hoverbike - Whitevale Adventure - Geargrinders` | 40 |  | 28 (Townie) | 219 |
| 40914 | Hoverbike | `Hoverbike - Whitevale Adventure - Rocktown Rollers` | 40 |  | 28 (Townie) | 219 |
| 40926 | Reformed Bot | `Reformed Bot - Geargrinders - Loyalty 3 - Whitevale Adventure` | 40-50 | Superior | 29 (Townie) | 219 |
| 40935 | Door | `Door (Controller Unit) - Whitevale Adventure` | 40 |  | 29 (Townie) | 219 |
| 40949 | Police Constable | `PE292 - Police Constable (Dead) - Whitevale Adventure` | 40 |  | 13 (RangedDPS) | 219 |
| 40950 | Police Patrolman | `PE292 - Police Patrolman (Dead) - Whitevale Adventure` | 40 |  | 10 (MeleeDPS) | 219 |
| 41426 | Blank Canvas | `Blank Canvas - Whitevale Adventure - Criminal - Tagging` | 1 |  | 29 (Townie) | 219 |
| 41768 | Protostar Accruals Supervisor | `Protostar Accruals Supervisor - Gather Intel - Whitevale Adventure` | 40 | Fodder | 25 (Townie) | 219 |
| 41773 | Misplaced Datachron | `Misplaced Datachron - Gather Intel - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 42081 | Dropped Ledger | `Dropped Ledger - Protostar 1 - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 42212 | Crate | `Crate - Whitevale Adventure - NCB Arson Target` | 40 |  | 29 (Townie) | 219 |
| 42213 | Barrel | `Barrel - Whitevale Adventure - NCB Arson Target` | 40 |  | 29 (Townie) | 219 |
| 42264 | Darkspur Speeder | `Darkspur Speeder - Whitevale Adventure - NCB Hotwire Target` | 40 |  | 29 (Townie) | 219 |
| 42647 | B&E Invisible Unit | `Invisible Unit - B&E - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 42653 | Hacking Invisible Unit | `Invisible Unit - Hacking - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 42707 | Spraypaint Invisible Unit | `Spraypaint Invisible Unit - Spraypaint - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 42861 | Blood Scion Hoverbike | `Hoverbike - Gather Intel - Whitevale Adventure` | 40 |  | 29 (Townie) | 219 |
| 42895 | Cogs | `[Trash] [NORMAL] Cogs - AdvWhitevale (Hostage-Gear) (Freed)` | 40-50 | Grunt | 11 (MeleeDPS) | 219 |
| 42896 | Bloody Zena | `[Trash] [NORMAL] Bloody Zena - AdvWhitevale (Hostage-Ravok) (Freed)` | 40-50 | Grunt | 11 (MeleeDPS) | 219 |
| 42897 | Mercenary Krugar | `[Trash] [NORMAL] Mercenary Krugar - AdvWhitevale (Hostage-Merc) (Freed)` | 40-50 | Grunt | 10 (MeleeDPS) | 219 |
| 43051 | Stolen Hoverbike | `Hoverbike - Gather Intel - Whitevale Adventure` | 40 | Fodder | 29 (Townie) | 219 |
| 43344 | Hoverbike | `Hoverbike - Whitevale Adventure - Null Point to Rocktown` | 40 |  | 28 (Townie) | 219 |
| 43415 | Hoverbike | `Hoverbike - Whitevale Adventure - Null Point to Heapyard` | 40 |  | 28 (Townie) | 219 |
| 43416 | Hoverbike | `Hoverbike - Whitevale Adventure - Null Point to Little Mikros` | 40 |  | 28 (Townie) | 219 |
| 43427 | Hoverbike | `Hoverbike - Whitevale Adventure - Flavor Only` | 40 |  | 28 (Townie) | 219 |
| 43686 | Cable Installer | `Cable Installer - Flavor - Whitevale Adventure` | 40-50 | Fodder | 25 (Townie) | 219 |
| 44926 | Club Performer | `Club Performer - Whitevale Adventure - Draken Female` | 40-50 | Grunt | 25 (Townie) | 219 |
| 44927 | Club Performer | `Club Performer - Whitevale Adventure - Aurin Female` | 40-50 | Grunt | 25 (Townie) | 219 |
| 44928 | Club Performer | `Club Performer - Whitevale Adventure  - Human Female` | 40-50 | Grunt | 25 (Townie) | 219 |
| 45167 | Teleport Pad | `Teleport Pad - Generic Micro Exit - AdvWhitevale (Teleporter)` | 40 |  | 29 (Townie) | 219 |
| 45265 | Captured Scion Recruit | `Scion Recruit - AdvWhitevale - Human M - Flavor` | 40-50 | Fodder | 25 (Townie) | 219 |
| 47110 | Wandering Citizen | `PE313 - Wandering Citizen - Whitevale Adventure` | 40-50 | Fodder | 25 (Townie) | 219 |
| 47419 | Twitchy Jabbit | `Twichy Jabbit - Murkmire T2 - Whitevale Adventure Flavor - DY/JN` | 1 | Fodder | 3 (Commander) | 174 |
| 52046 | Unwatched Goods | `PE313 - Unwatched Goods - Whitevale Adventure` | 1 |  | 29 (Townie) | 219 |
| 52116 | Grinder Patchbot | `[Trash] [VETERAN] [DEPR] Grinder Patchbot - VETERAN - Freebots - Whitevale Adventure` | 50 | Grunt | 10 (MeleeDPS) | 1120 |
| 52131 | Cartel Firefighter | `[Trash] [VETERAN] Firefighter - VETERAN - Criminal - Arson - Whitevale Adventure` | 50 | Superior | 5 (OffensiveHealer) | 988 |
| 52134 | Darkspur Goon | `[Trash] [VETERAN] PE286 - Darkspur Goon - VETERAN - AdvWhitevale (WitS-SDB) (Objective Tar` | 50 | Challenger | 13 (RangedDPS) | 990 |
| 52138 | Redmoon Bruiser | `[Trash] [VETERAN] PE286 - Redmoon Bruiser - VETERAN - AdvWhitevale (WitS-SMB) (Objective T` | 50 | Challenger | 10 (MeleeDPS) | 219 |
| 52140 | Redmoon Bullseye | `[Trash] [VETERAN] PE286 - Redmoon Bullseye - VETERAN - AdvWhitevale (WitS-SMB) (Objective ` | 50 | Superior | 13 (RangedDPS) | 219 |
| 52141 | Redmoon Slasher | `[Trash] [VETERAN] PE286 - Redmoon Slasher - VETERAN - AdvWhitevale (WitS-SMB) (Objective T` | 50 | Challenger | 11 (MeleeDPS) | 219 |
| 52142 | Redmoon Pounder | `[Trash] [VETERAN] PE286 - Redmoon Pounder - VETERAN - AdvWhitevale (WitS-SMB) (Objective T` | 50 | Challenger | 21 (Tank) | 219 |
| 52152 | Haywire Bot | `[Trash] [VETERAN] Haywire Bot - VETERAN - Gear Grinders - Whitevale Adventure` | 50 | Superior | 25 (Townie) | 219 |
| 52188 | Darkspur Felon | `[Trash] [VETERAN] PE369 - Darkspur Felon - VETERAN - FHuman Pistols FlakShot - Whitevale A` | 50 | Challenger | 13 (RangedDPS) | 709 |
| 52189 | Darkspur Gunman | `[Trash] [VETERAN] PE369 - Darkspur Gunman - VETERAN - FHuman Rifle ShellStorm - Whitevale ` | 50 | Challenger | 13 (RangedDPS) | 709 |
| 52190 | Darkspur Button Man | `[Trash] [VETERAN] PE369 - Darkspur Button Man - VETERAN - MHuman Pistols FlakShot - Whitev` | 50 | Challenger | 13 (RangedDPS) | 709 |
| 52191 | Darkspur Lackey | `[Trash] [VETERAN] PE369 - Darkspur Lackey - VETERAN - MHuman Rifle ShellStorm - Whitevale ` | 50 | Challenger | 13 (RangedDPS) | 709 |
| 52377 | Toxic Sludge | `PE296 - Toxic Sludge - Protostar 3 - Whitevale Adventure Veteran` | 50 | Fodder | 29 (Townie) | 219 |
| 52405 | Blast Radius | `Ion Blast Radius - Marauder Final - Whitevale Adventure Veteran` | 50 | Challenger | 29 (Townie) | 0 |
| 54685 | Whitevale Boss Loot Creature | `Whitevale Boss Loot Creature - Whitevale Adventure` | 40-50 | Group Prime | 29 (Townie) | 218 |
| 61384 | Fire | `PE313 - Fire - Whitevale Adventure - Return Event Blizzard Hazard` | 1 |  | 29 (Townie) | 219 |
| 62408 | Thermock Citizen | `Bar Patron Thermock Citizen - Whitevale Adventure - Gal Farmer Human Male Flavor - DY` | 40-50 | Grunt | 25 (Townie) | 219 |
| 62409 | Thermock Citizen | `Bar Patron Thermock Citizen 14 - Whitevale Adventure - Draken Female 2` | 40-50 | Grunt | 25 (Townie) | 219 |
| 62410 | Thermock Citizen | `Bar Patron Thermock Citizen 06 - Whitevale Adventure - Male Granok` | 40-50 | Grunt | 25 (Townie) | 219 |
| 62411 | Thermock Citizen | `Bar Patron Thermock Citizen 02 - Whitevale Adventure - Aurin Female` | 40-50 | Grunt | 25 (Townie) | 219 |
| 62412 | Thermock Citizen | `Bar Patron Thermock Citizen 05 - Whitevale Adventure - Flavor 2 Sexy Human Female` | 40-50 | Grunt | 25 (Townie) | 219 |

## Rewards and medals

- Medals combine deaths, completion time and notoriety (reference, [WOA]).
  Achievements: under 60 minutes, no team deaths, take down each major gang, win
  each minor gang; titles "Don" (veteran gold), "The Street Rat" (reference, [ACH]).
  Achievement category 82 (derived).

## Implementation status (2026-10-13)

Built to **Level 2** (`docs/research/2026-10-13-crimelords-of-whitevale.md`; client test #262, leftovers #263-#267; data and generator: `crimelords-of-whitevale.json`,
`tools/research/crimelords.py`; the choices: `docs/design/designed-values.md`, "Crimelords of Whitevale").

| Part | Built as |
|---|---|
| Entry and exit | `!instance enter 1323 [veteran]`, the Sim Core 51915 (InstancePortal 92) in Wilderrun; the start is the Blood Scions Clubhouse; no lockout (reference) |
| The adventure | map script `Scripts.CrimelordsOfWhitevale` + `.Event` + `.Flow`: the intro, the Retaliation vote (24), six rounds of "What's Next?" votes (28-33) and "Which Gang?" votes (34-37), interludes, the Null Point attack (151), the finale of the chosen gang (367-369), medals |
| The 42 events | `public_event_dungeons.json`: each sub-event is a chain of steps (objectives, creatures, credit by kill / activation / conversation / presence, counts, deadlines); variants for districts, gangs and prisons |
| Goonbot, Onghr, Cap'n Barugh, Tragg, Overbot, Haggar, Bad Cop Skarn, Kozrek, Ma and Pa Thrasher, the three deserters, the three contractors, the four Krogg lieutenants (twice: Galixio's list and the Meatlocker), the Hackerbot | encounter scripts from the archived ability lists and health (reference), phases where a source names them, waves, mines and hounds |
| Trash | 32 kits (`trash[]`) for the gang creatures of the events: the archived ability lists; nine base-population packs and eight citizens |
| Notoriety | `.Notoriety`: the client's window with the bar (0 to 100) and the three gangs' loyalty; won events raise it, deaths and a slow defence of the Null Point lower it (the amounts are guesses) |
| Medals | bronze / silver / gold = the objectives 5225-5227 held unless the adventure is lost, an hour passes, someone dies (1000 points each) |

Not built (labelled in the data, filed as enhancement issues): the Hoverbikes (mounting, the ride, the theft), carrying (crates, parts,
loot), the CSI minigames (hacking, disabling, reviving), the escort of the hostages and of First Mate Barugh, the finding objectives
(Deserters, Assassination, hostages), the poison gas and the blizzard's cold, the gates between the contractors' rooms, Cap'n Barugh's
Blazing Sword chase and veteran laser, Overbot's Power Surge shield, Kozrek's antidote, the police and the notoriety they take, the
vendors and upgrade depots of the hub, and every position that is not an anchor of the tables.

## Open questions

1. The scoring formula (how much an event, a death or a slow defence is worth in notoriety) and medal thresholds (built: three held
   objectives, 1000 points each, which do not read the notoriety).
2. Which "What's Next?" vote is offered when (28-33 are the six pairs; the rule that
   picks the pair is not documented; built as six rounds, see "Implementation status").
3. Positions: the city is large (475 WorldLocation2 rows); most are unreferenced.
4. Whether the completes-the-event flag (0x10) on every objective of the five War in the Streets events means "any one of these"
   (built as: a chain, the event ends with its last step).

## Appendix: other derived abilities


#### Other adventure spells

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Hotwire Phase 1 | 30426 |   |  | ->s30427 | `Hotwire - CSI Activating w/proxy - Whitevale Adventure` | derived |
| Hotwire Phase 2 | 30427 |   |  | ->s30428 | `Hotwire - CSI w/proxy - Whitevale Adventure` | derived |
| Hotwire Phase 3 | 30428 |   |  |  | `Hotwire - CSI Activating w/porxy - Whitevale Adventure` | derived |
| Carrying Overclock | 30452 |   | cast 3s |  | `Carrying Overclock  - Whitevale Adventure` | derived |
| Negotiating Overclock Chip Price | 30455 |   | cast 6s |  | `Negotiating Overclock Chip Price  - Whitevale Adventure` | derived |
| Crime Detected | 30458 |   |  | ->s42007 | `Crime Detected  - Whitevale Adventure - Police Hazard` | derived |
| Whitevale Adventure Testing Buff | 30570 |   |  | prop7=10000, prop0=1500, prop1=1200, prop2=1500, prop3=1000, prop3=1500 | `Whitevale Adventure Testing Buff` | derived |
| Overclocked Freebot | 30679 |   |  |  | `Overclocked Freebot - Whitevale Adventure` | derived |
| Precision Rocket Fire | 30891 | TD11751 (circle r3) | cast 2s, chan 3s | dmg phys 2, Knockdown 2s | `Precision Rocket Fire - Hitman - Whitevale Adventure Veteran [M]` | derived |
| Focus Fire | 30905 | TD7604 (cone 12l 45deg) | chan 3s | dmg phys 1 | `Unloaded Aggression Proxy - Hitman - Whitevale Adventure Veteran [W]` | derived |
| Unloaded Aggression | 30906 | TD7606+2 (cone 12l 45deg; cone 12l 120deg x2) | chan 3s | dmg phys 0.75, ->s30905 | `Unloaded Aggression Base - Hitman - Whitevale Adventure Veteran [M]` | derived |
| Suicidebot | 30926 |   | cast 1.5s, cd 1s | dmg magic 4, Knockdown 2s | `Suicide Bot - Whitevale Adventure (Protostar Saboteur) [S]` | derived |
| Fire Extinguisher | 30945 | TD2526 (cone 11l 30deg) | chan 8s, cd 2s | despawn | `Fire Extinguisher - Whitevale Adventure` | derived |
| Lightning Grenade | 30947 |   | cast 1.5s | ->s30952 | `Darkspur Boss - Lightning Grenade - Whitevale Adv` | derived |
| Stuck Lightning Grenade | 30952 | TD2339 (circle r5) |  | ->s30956, Snare 8s | `Darkspur Boss - Stuck Lightning Grenade - Whitevale Adv` | derived |
| Lightning Dispersion | 30956 |   |  | dmg tech 0.05/0.05, Snare 1s | `Darkspur Boss - Lightning Dispersion - Whitevale Adv [M]` | derived |
| Flame Blast | 30959 | TD3873 (cone 15l 30deg) | chan 5s | dmg magic 1, npc delay 500ms, Snare 0.5s | `Darkspur Boss - Flame Blast - Whitevale Adv [W]` | derived |
| Flamethrower | 30960 |   | chan 4s, cd 1s | npc delay 4000ms | `Flamethrower - Redmoon Torchers - Whitevale Adventure` | derived |
| Short Circuit | 30971 | TD11742 (circle r15) | cast 3s, chan 3s, cd 5s | dmg tech 2, Knockdown 3s | `Short Circuit - Overbot - Whitevale Adventure [M]` | derived |
| Overload | 30992 | TD4593+6 (circle r4; ring 4-7; ring 7-10; ring 10-13; ring 13-16; ring 16-19; ring 19-22) | cast 0.75s | dmg tech 1.5, absorb, ->s30995, forced move | `Overload - Overbot - PE367 Protostar Final - WhitevaleAdv` | derived |
| Remove Carrying Object | 30993 |   |  |  | `Whitevale Adventure - Remove Carrying Object` | derived |
| Power Surge | 30995 |   | cast 8s | SupportRating=3, AssaultRating=3 | `Power Surge - Overbot - PE367 Protostar Final - WhitevaleAdv` | derived |
| Police Faction Change - Aggro | 31024 |   |  |  | `Police Faction Change - Aggro - Whitevale Adventure` | derived |
| Carrying Cargo | 31030 |   |  |  | `Whitevale Adventure - Carrying Cargo` | derived |
| View Route | 31127 |   | cd 5s |  | `Whitevale Adventure - View Hoverbike Theft Route` | derived |
| Carrying Crate | 39360 |   |  | despawn | `Carrying Crate - Whitevale Adventure` | derived |
| Molotov Cocktail | 40701 | TD10981 (circle r10) | chan 4.1s, cd 8s |  | `Molotov Cocktail - Criminal - Arson - Whitevale Adventure` | derived |
| Burning | 40707 | TD966 (circle r8) |  | dmg phys DoT 2, summon c37842 | `Burning - Criminal - Arson - Whitevale Adventure` | derived |
| Carrying Contraband | 40759 |   | cast 3s | despawn | `Carrying Contraband - Whitevale Adventure - PE283 Pilfer` | derived |
| Spray Painting | 40768 | TD3459 (cone 5l 30deg) | cast 6s | despawn | `Activate - Criminal - Tagging - Whitevale Adventure` | derived |
| Delivering Contraband | 40770 |   | cast 2s |  | `Delivering Contraband - Whitevale Adventure` | derived |
| Igniting | 40774 |   | cast 4s | ->s40776 | `PE286 - Igniting - AdvWhitevale (WitS-SDA) (Objective Target) - FA` | derived |
| Speeder Explosion | 40775 |   |  | dmg phys DoT 0.05, dmg phys 2/2/0.12 | `PE286 - Speeder Explosion - AdvWhitevale (WitS-SDA) (Objective Target) - FA [O]` | derived |
| Speeder Explosion | 40776 | TD2659 (circle r10) |  | ->s40775 | `PE286 - Speeder Explosion - AdvWhitevale (WitS-SDA) (Objective Target) - FA` | derived |
| Releasing Poison | 40787 |   | cast 4s | ->s40788 | `PE286 - Releasing Poison - AdvWhitevale (WitS-SMA) (Objective Target) - FA` | derived |
| Poison Release | 40788 | TD2665+8 (circle r13; cone 13l 15deg x8) |  | ->s40789 | `PE286 - Poison Release - AdvWhitevale (WitS-SMA)` | derived |
| Poison Release | 40789 | TD2674+7 (cone 13l 15deg x8) |  | dmg phys DoT 0.05/0.1 | `PE286 - Poison Release - AdvWhitevale (WitS-SMA) (Damage) [O]` | derived |
| Punch | 40809 |   |  | dmg phys 2 | `PE286 - Punch - AdvWhitevale (WitS-SDB)` | derived |
| Bottle Toss | 40810 |   | cast 0.2s |  | `PE286 - Bottle Toss - AdvWhitevale (WitS-SDB)` | derived |
| Carrying Contraband | 40819 |   | cast 2s | despawn | `Carrying Contraband - Whitevale Adventure - Pilfer B` | derived |
| Activate | 40823 |   |  | despawn | `Activate - Gather Intelligence - Whitevale Adventure` | derived |
| Bottle Toss | 40839 |   | cast 0.2s | Stun 4s | `PE286 - Bottle Toss - AdvWhitevale (WitS-SMB)` | derived |
| Sabotaging | 40844 |   | cast 4s | despawn | `PE286 - Sabotaging - AdvWhitevale (WitS-SMC) (Objective Target) - FA` | derived |
| Puke | 40865 |   | cast 5s, chan 3s | dmg phys 2 | `PE286 - Puke - AdvWhitevale (WitS-SDC)` | derived |
| Poisoning | 40872 |   |  |  | `PE286 - Poisoning - AdvWhitevale (WitS-SDC)` | derived |
| Poisoning | 40875 |   |  |  | `PE286 - Poisoning Failed - AdvWhitevale (WitS-SDC)` | derived |
| Hacking Assembly Controls | 40921 |   |  |  | `PE286 - Hacking Assembly Controls (CSI) - AdvWhitevale (WitS-SPA)` | derived |
| Assembly Controls Security Protocol | 40924 |   |  | Knockdown 4s | `PE286 - Assembly Controls Security Protocol - AdvWhitevale (WitS-SPA)` | derived |
| Freebot Uppercut | 40939 |   |  | forced move, despawn | `PE286 - Freebot Uppercut - AdvWhitevale (WitS-SPA)` | derived |
| Freeing | 41025 |   | cast 4s |  | `Freeing - AdvWhitevale (Hostage)` | derived |
| Detonate | 41103 | TD1371 (circle r10) | cast 9s | dmg phys 0.35/4, Knockdown 2s | `Detonate - Geargrinders - Loyalty 1 - Whitevale Adventure [O]` | derived |
| Bot Parts | 41154 |   | cast 2s | despawn, proc | `Pick Up Bot Parts - Geargrinders - Loyalty 2 - Whitevale Adventure` | derived |
| Dropbot Parts | 41155 |   | chan 60s | summon c39004 | `Drop Bot Parts - Geargrinders - Loyalty 2 - Whitevale Adventure` | derived |
| Delivering Bot Parts | 41156 |   | cast 2s, cd 3s |  | `Delivering Bot Parts - Geargrinders - Loyalty 2 - Whitevale Adventure` | derived |
| Feedback Loop | 41193 |   | cast 0.5s, cd 5s | Snare 8s | `Feedback - Geargrinders - Loyalty 3 - Whitevale Adventure` | derived |
| Haywire | 41227 | TD2389 (circle r15) |  | ->s41228, MoveSpeed=1.25 | `Haywire - Geargrinders - Loyalty 3 - Whitevale Adventure` | derived |
| Electric Burst | 41228 | TD2389 (circle r15) |  | dmg tech 1N/1N/2V/3V | `Electric Burst - Geargrinders - Loyalty 3 - Whitevale Adventure [W]` | derived |
| Magnetized | 41234 |   |  |  | `Magnetize - Geargrinders - Loyalty 3 - Whitevale Adventure` | derived |
| Magnetized | 41235 | TD2388 (circle r25) |  |  | `Magnetize Proxy - Geargrinders - Loyalty 3 - Whitevale Adventure` | derived |
| Kozrek Slice | 41256 | TD109+7 (square 4w x 2l x7; square 11.5w x 1.5l) | cast 1s, cd 5s | dmg phys 2.5, npc delay 500ms, ->s41259 | `PE301 - Kozrek Slice [Lateral Slice] - AdvWhitevale [M]` | derived |
| Kozrek's Toxin | 41259 |   | cd 4s | dmg phys DoT 0.05, prop8=0, prop163=0.25 | `PE301 - Kozrek's Toxin - AdvWhitevale [O]` | derived |
| Receiving Antidote | 41264 |   |  | heal | `PE301 - Receiving Antidote - AdvWhitevale` | derived |
| Demagnetized | 41265 |   |  |  | `De-Magnetize - Geargrinders - Loyalty 3 - Whitevale Adventure` | derived |
| Kezrek's Stealth | 41278 |   | cd 4s | proc | `PE301 - Kezrek's Stealth - AdvWhitevale` | derived |
| Stealth Removal | 41281 |   |  |  | `PE301 - Removes Stealth - AdvWhitevale` | derived |
| Start Turf War | 41301 |   |  |  | `Start Turf War - Whitevale Adventure` | derived |
| Overriding Destination | 41310 |   |  |  | `PE286 - Arriving Shipment - AdvWhitevale (WitS-SPB) (Objective Target)` | derived |
| Overriding Destination | 41313 |   |  | Knockdown 5s | `PE286 - Arriving Shipment Fail - AdvWhitevale (WitS-SPB) (Objective Target)` | derived |
| Leap | 41322 |   |  | dmg phys 5, forced move, Knockdown 3s | `Leap - Ravok 3 - Whitevale Adventure` | derived |
| Disabling | 41342 |   |  |  | `PE286 - Disabling (CSI) - AdvWhitevale (WitS-SPC) (Objective Target)` | derived |
| Disabling | 41345 |   |  | Knockdown 4s | `PE286 - Disabling Fail - AdvWhitevale (WitS-SPC) (Objective Target)` | derived |
| Taunt | 41446 |   |  |  | `Taunt - WhitevaleAdv - PE298 Rocktown 2` | derived |
| Coup De Grace | 41447 |   | cast 0.6s | dmg phys 5 | `Coup de Grace - Assassin Instant Kill - Whitevale Adventure` | derived |
| Family Pride | 41448 |   |  | absorb | `Family Pride - Loyalty - Ravok 3 - Whitevale Adventure` | derived |
| Poison Gas | 41494 |   |  | dmg phys DoT 0.02 | `Poison Gas - Whitevale Adventure - Protostar Chapter 3 [O]` | derived |
| Investigating | 41511 |   | cast 4s |  | `PE295 - Investigating - AdvWhitevale` | derived |
| Gate | 41548 |   | cast 0.533s | teleport WL31832, npc delay 1435ms | `PE295 - Gate - AdvWhitevale` | derived |
| Gate | 41560 |   | cast 0.533s | teleport WL31833, npc delay 1435ms | `PE295 - Gate - AdvWhitevale` | derived |
| Gate | 41561 |   | cast 0.533s | teleport WL31834, npc delay 1435ms | `PE295 - Gate - AdvWhitevale` | derived |
| Gate | 41562 |   | cast 0.533s | teleport WL31835, npc delay 1435ms | `PE295 - Gate - AdvWhitevale` | derived |
| Plasma Shot | 41563 |   |  | dmg tech 1 | `PE295 - Rifle AA - AdvWhitevale (Extra Range) [AA]` | derived |
| Dodge | 41565 |   |  | forced move, npc delay 0ms | `PE295 - Dash Forward 1 - AdvWhitevale` | derived |
| Dodge | 41607 |   |  | forced move, npc delay 0ms | `PE295 - Dash Forward 2 - AdvWhitevale` | derived |
| Dodge | 41608 |   |  | forced move, npc delay 0ms | `PE295 - Dash Backward 1 - AdvWhitevale` | derived |
| Dodge | 41609 |   |  | forced move, npc delay 0ms | `PE295 - Dash Backward 2 - AdvWhitevale` | derived |
| Dodge | 41610 |   |  | ->s41565 | `PE295 - Dash Random - AdvWhitevale` | derived |
| Concussive Kicks | 41616 | TD4573 (cone 8l 90deg) | cd 8s | dmg phys 0.5, Disorient 4s, forced move | `PE295 - Concussive Kicks - AdvWhitevale [W]` | derived |
| Flourishing Combo | 41619 | TD4582 (cone 5l 45deg) | cast 1s, cd 12s | dmg phys 1/1.5/2, forced move, Knockdown 1.5s, npc delay 1700ms | `PE295 - Flourishing Combo - AdvWhitevale [M]` | derived |
| Electrostatic Discharge | 41656 |   |  | dmg tech DoT 0.03 | `PE295 - Electrostatic Discharge (Proxy) - AdvWhitevale [O]` | derived |
| Activating | 41661 |   |  |  | `Activate - Protostar Ch.1 Business Owners - Whitevale Adventure` | derived |
| Crate Name Replace | 41691 |   |  |  | `Crate Name Replace - Marauder Ch.1 - Whitevale Adventure` | derived |
| Scanning Crate | 41692 |   |  |  | `Scanning Crate - Marauder Ch.1 - Whitevale Adventure` | derived |
| Container Release | 41695 | TD2927+1 (square 13w x 5l x2) | cast 2.9s | dmg phys 2, forced move, Knockdown 4s | `PE295 - Container Release - AdvWhitevale` | derived |
| Violent Explosion | 41702 | TD1371 (circle r10) | cast 0.5s | dmg phys 0.75, Knockdown 1.5s | `Violent Explosion - Marauder Ch.1 - Whitevale Adventure [O]` | derived |
| The Ol' Bomb and Chain | 41709 |   | cast 1.5s | Tether 11s | `The Ol' Bomb and Chain - Whitevale Adventure` | derived |
| Stuck in Pitch | 41711 | TD1371 (circle r10) |  | despawn, Snare | `Stuck in Pitch - Marauder Ch.1 - Whitevale Adventure` | derived |
| Releasing | 41735 |   | cast 4s |  | `PE292 - Releasing - AdvWhitevale` | derived |
| Stuck in Pitch | 41741 | TD2017 (circle r5) |  | Snare, despawn | `Stuck in Pitch - Marauder Ch.1 - Whitevale Adventure` | derived |
| Knockout | 41744 |   |  | Knockdown 30s, heal | `PE292 - Knockout - AdvWhitevale` | derived |
| Tether | 41781 |   |  | ->s41782 | `Tether - Darkspur ch.1 - Whitevale Adventure` | derived |
| Tether Proxy | 41782 |   |  |  | `Tether Proxy - Darkspur ch.1 - Whitevale Adventure` | derived |
| Reviving | 41835 |   | cd 0.1s |  | `PE288 - Reviving (CSI) - Darkspur 1 - Whitevale Adventure` | derived |
| Untie Anchor | 41838 |   | cd 0.5s |  | `Tether Activate - Darkspur ch.1 - Whitevale Adventure` | derived |
| Taser | 41865 |   | cast 1s | Knockdown 3.5s | `Taser - Police - Whitevale Adventure` | derived |
| Freezing Waters | 41880 |   |  | MoveSpeed=0.8 | `Freezing Waters 1 - Whitevale Adventure - Hazard - CLD` | derived |
| Freezing Waters | 41882 |   |  | dmg phys DoT 0, MoveSpeed=0.65, ->s41887 | `Freezing Waters 2 - Whitevale Adventure - Hazard - CLD [O]` | derived |
| Freezing Waters | 41884 |   |  | dmg phys DoT 0, MoveSpeed=0.5, ->s41887 | `Freezing Waters 3 - Whitevale Adventure - Hazard - CLD [O]` | derived |
| Hypothermia | 41887 |   |  | Stun 6s | `Freezing Waters - Whitevale Adventure - Hazard - CLD` | derived |
| Police Spotlight | 41915 |   |  |  | `Police Spotlight - Whitevale Adventure` | derived |
| Crate Explosion | 41962 | TD1371 (circle r10) | cast 2s | dmg phys 0.75, Knockdown 1.5s | `Crate Explosion - Final Fight - Whitevale Adventure [O]` | derived |
| Smash | 41964 |   |  | dmg phys 2 | `Crate Target Gib - Instant Kill - Whitevale Adventure` | derived |
| Police Target Check | 41999 |   |  |  | `Police Target Check - Whitevale Adventure` | derived |
| Police Hazard Lockout | 42007 |   |  |  | `Police Hazard Lockout - Whitevale Adventure` | derived |
| Whitevale Adventure - Intro Sky | 42036 |   |  |  | `Whitevale Adventure - Intro Sky` | derived |
| Whitevale Adventure - Main Stage Sky | 42037 |   |  |  | `Whitevale Adventure - Main Stage Sky` | derived |
| Whitevale Adventure - End Stage Sky | 42038 |   |  |  | `Whitevale Adventure - End Stage Sky` | derived |
| Examine Blood Scion | 42106 |   | cast 2s |  | `Whitevale Adventure - Intro - Blood Scion` | derived |
| Gang Reputation Collected | 42246 |   |  |  | `Gang Reputation Collected - Whitevale Adventure Loot Spell` | derived |
| Blast | 42274 |   | cd 5s | ->s42275 | `PE295 - Explosive Barrel Hit - AdvWhitevale` | derived |
| Explosive Barrel Blast | 42275 |   |  | dmg phys DoT 0.02, dmg phys 0.25/0.1, despawn, ->s45684, Knockdown 8s | `PE295 - Explosive Barrel Blast - AdvWhitevale [O]` | derived |
| Formatting | 42316 |   |  | despawn | `Formatting - Geargrinders - Loyalty 3 - Whitevale Adventure` | derived |
| Laser Saw | 42339 |   | cast 12s, chan 12s, cd 4s |  | `PE292 - Lasersaw - AdvWhitevale` | derived |
| Invincible | 42528 |   |  | DmgTakenPhys=0, DmgTakenTech=0, DmgTakenMagic=0 | `Invincible - Loyalty - Ravok 3 - Whitevale Adventure` | derived |
| Smash | 42570 |   |  | dmg phys 2 | `Crate Target Gib - Instant Kill - Whitevale Adventure` | derived |
| Committing a Crime | 42577 |   |  |  | `Committing Crimes - Police Check - Whitevale Adventure` | derived |
| Remove Spray Painting | 42651 |   |  |  | `Remove Spray Painting - Tagging - Whitevale Adventure` | derived |
| Igniting | 42718 |   | cast 8s | despawn | `Igniting - Whitevale Adventure - NCB Flavor` | derived |
| Hotwiring | 42730 |   | cast 8s | despawn | `Hotwiring - Whitevale Adventure - NCB Flavor` | derived |
| Activate Lockout | 42815 |   |  |  | `PE286 - Activate Lockout - AdvWhitevale (WitS-SPA)` | derived |
| Hacking Assembly Controls | 42816 |   |  | ->s40921 | `PE286 - Hacking Assembly Controls (Base) - AdvWhitevale (WitS-SPA)` | derived |
| Activate Lockout | 42859 |   |  |  | `PE286 - Activate Lockout - AdvWhitevale (WitS-SPC)` | derived |
| Disabling | 42860 |   |  | ->s41342 | `PE286 - Disabling (Base) - AdvWhitevale (WitS-SPC) (Objective Target)` | derived |
| Whitevale Adventure Volume Lockout | 42954 |   |  | forced move | `Whitevale Adventure Volume Lockout` | derived |
| Mount Bike | 43070 |   |  |  | `Mount Bike - Whitevale Adventure - Intro` | derived |
| Biker Bomb | 43083 | TD3735 (circle r20) | cast 3s | dmg tech 0.25, Knockdown 2s | `Biker Bomb - Gather Intel - Whitevale Adventure [O]` | derived |
| Holographic Fluff | 43304 |   |  |  | `Holographic Fluff - Whitevale Adventure` | derived |
| Committing a Crime | 43330 |   |  |  | `Stealing Hoverbike - Police Check - Whitevale Adventure` | derived |
| Penalty Box | 43342 |   |  |  | `Penalty Box - Whitevale Adventure - Final Stage` | derived |
| Slow Walk | 43584 |   |  | MoveSpeed=0.4 | `Slow Walk - Whitevale Adv - Flavor Effect` | derived |
| Biker Bomb | 43617 |   |  | ->s43083 | `Biker Bomb Base - Gather Intel - Whitevale Adventure` | derived |
| Resonate | 44185 |   | cd 3s | ->s41265 | `Resonate Base - Geargrinders - Loyalty 3 - Whitevale Adventure` | derived |
| Homing | 44187 |   |  | MoveSpeed=1.4, prop8=0, MoveSpeed=0.6 | `Resonate Effect - Geargrinders - Loyalty 3 - Whitevale Adventure` | derived |
| Reviving | 44197 |   | cd 0.1s | ->s41835 | `PE288 - Reviving (Base) - Darkspur 1 - Whitevale Adventure` | derived |
| Activate Lockout | 44198 |   |  |  | `PE288 - Activate Lockout - AdvWhitevale` | derived |
| Whitevale Adventure - End Sequence Music | 44239 |   |  |  | `Whitevale Adventure - End Sequence Music` | derived |
| Kozrek Wave | 44244 | TD585+20 (cone 7l 20deg x9; circle r2.2 x3; cone 7l 5deg x9) | cast 1s, cd 5s | dmg phys 2, Knockdown 2s, ->s41259, npc delay 500ms | `PE301 - Kozrek Wave [Rending Wave] - AdvWhitevale [M]` | derived |
| Kozrek Leap | 44261 | TD3901 (circle r7) | cast 3s, cd 4s | forced move, ->s44266 | `PE301 - Kozrek Leap - AdvWhitevale` | derived |
| Kozrek Leap | 44266 | TD585+20 (cone 7l 20deg x9; circle r2.2 x3; cone 7l 5deg x9) | cd 5s | dmg phys 2, Knockdown 2s, ->s41259, npc delay 500ms | `PE301 - Kozrek Leap [Instant Cast] [Rending Wave] - AdvWhitevale [M]` | derived |
| Explosive Barrel Blast | 45684 |   |  | Vulnerability 6s | `PE295 - Explosive Barrel Blast (CCs) - AdvWhitevale` | derived |
| Ricochet Shot | 45772 | TD4548 (rect 1w x 30l) | cast 0.8s | ->s45774 | `PE295 - Ricochet Shot - AdvWhitevale [O]` | derived |
| Ricochet Shot | 45774 |   |  | dmg magic 0.7 | `PE295 - Ricochet Shot (Damage) - AdvWhitevale [O]` | derived |
| Ricochet Shot | 45776 | TD4548 (rect 1w x 30l) |  | ->s45774, npc delay 2000ms | `PE295 - Ricochet Shot (Ricochet) - AdvWhitevale [O]` | derived |
| Eyes Wide Open | 45802 | TD7596 (cone 5l 140deg) |  |  | `PE313 - Eyes Wide Open (Aura) - Mugging - WhitevaleAdv` | derived |
| Mug | 45809 |   |  |  | `PE313 - Mug (Proxy) - Mugging - WhitevaleAdv` | derived |
| Haymaker | 45813 | TD4574+7 (cone 8l 300deg x8) | cast 1.5s, cd 12s | dmg phys 2, Knockdown 2s, npc delay 1500ms | `PE295 - Haymaker - AdvWhitevale [M]` | derived |
| Mug | 45841 |   |  | ->s45809 | `PE313 - Mug (Base) - Mugging - WhitevaleAdv` | derived |
| Electrostatic Discharge | 45870 | TD2512 (circle r10) | cast 2s, cd 5s | dmg tech DoT 0.05, dmg tech 0.25, ->s41656 | `PE295 - Electrostatic Discharge (Base) - AdvWhitevale [O]` | derived |
| Whitevale Adventure Trash Buff | 46050 |   |  | DmgDealtPhys=1.2, DmgDealtTech=1.2, DmgDealtMagic=1.2 | `Whitevale Adventure Trash Buff -  Whitvale Adventure` | derived |
| Frigid Air | 53406 |   |  | MoveSpeed=0.75 | `PE313 - Frigid Air 1 - Blizzard - WhitevaleAdv` | derived |
| Frigid Air | 53407 |   |  | dmg phys DoT 0.02, MoveSpeed=0.6, ->s53410 | `PE313 - Frigid Air 2 - Blizzard - WhitevaleAdv` | derived |
| Frigid Air | 53408 |   |  | dmg phys DoT 0.03, MoveSpeed=0.4, ->s53410 | `PE313 - Frigid Air 3 - Blizzard - WhitevaleAdv` | derived |
| Hypothermia | 53410 |   | cd 8s | Stun 12s | `PE313 - Hypothermia - Blizzard - WhitevaleAdv` | derived |
| Warming Up | 53411 |   |  |  | `PE313 - Warming Up (Instant) - Blizzard - WhitevaleAdv` | derived |
| Warming Up | 53412 |   |  |  | `PE313 - Warming Up (Tick) - Blizzard - WhitevaleAdv` | derived |
| Breaking Curfew | 53532 |   |  |  | `PE313 - Breaking Curfew - WhitevaleAdv` | derived |
| Carrying Stolen Goods | 53799 |   | cast 4s | MoveSpeed=0.95, despawn | `PE313 - Carrying Stolen Goods - WhitevaleAdv` | derived |
| Mugging | 54146 |   |  | ->s54147, Root 4s | `PE313 - Mugging (Base) - WhitevaleAdv` | derived |
| Mugging | 54147 |   |  | despawn | `PE313 - Mugging (CSI 1) - WhitevaleAdv` | derived |
| Mugging | 54148 |   |  |  | `PE313 - Mugging (Lockout) - WhitevaleAdv` | derived |
| Mugging | 54149 |   |  | despawn | `PE313 - Mugging (CSI 2) - WhitevaleAdv` | derived |
| Mugging | 54150 |   |  | despawn | `PE313 - Mugging (CSI 3) - WhitevaleAdv` | derived |
| Blizzard Sky | 54207 |   |  |  | `PE313 - Blizzard Sky - Blizzard - WhitevaleAdv` | derived |
| Loyalty Stat Debuff - Whitevale Adventure | 54294 |   |  | prop42=0.9, prop41=0.9, prop7=0.95, AssaultRating=0.8, SupportRating=0.8 | `Loyalty Stat Debuff - Whitevale Adventure` | derived |
| Fiery Offense | 54301 | TD7709 (circle r200) |  | proc | `Firey Offense - Whitevale Adventure` | derived |
| Sapping Attacks | 54309 | TD7709 (circle r200) |  | proc | `Sapping Attacks - Whitevale Adventure` | derived |
| Explosive Blows | 54310 | TD7709 (circle r200) |  | proc | `Explosive Blows - Whitevale Adventure` | derived |
| Vital Strikes | 54314 | TD7709 (circle r200) |  | proc | `Vital Strikes - Whitevale Adventure` | derived |
| Fiery Blast | 54315 |   |  | dmg magic 0.5 | `Fiery Blast - Fiery Offense - Aura - Whitevale Adventure [O]` | derived |
| Life Sap | 54316 |   |  |  | `Life Sap -Sapping Attacks - Aura - Whitevale Adventure [O]` | derived |
| Explosive Blow | 54328 | TD7704 (circle r2) |  | dmg tech 0.5, forced move | `Explosive Blow - Explosive Blows - Aura - Whitevale Adventure [W]` | derived |
| Vital Bleed | 54330 |   |  | dmg phys DoT 0.2 | `Vital Bleed -Sapping Attacks - Aura - Whitevale Adventure [O]` | derived |
| Lacerate | 54406 | TD7696 (circle r2) | cast 5.5s | dmg phys 0.5, Snare 2s | `Lacerate - PE367 Protostar Final - WhitevaleAdv [O]` | derived |
| Parasite Probe Release | 54430 |   |  | proc, ->s54548 | `Parasite Probe Release (Base) - PE367 Protostar Final - WhitevaleAdv` | derived |
| Parasite Probe Release | 54431 |   | cd 6s |  | `Parasite Probe Release (Proc) - PE367 Protostar Final - WhitevaleAdv` | derived |
| Toxic Sludge | 54506 | TD4708 (circle r2) | cast 1.2s | dmg magic DoT 0.5 | `Toxic Sludge - Protostar 3 - Whitevale Adv Veteran [O]` | derived |
| Drop Sludge | 54529 |   | cast 1.2s, cd 15s | summon c52377 | `Drop Sludge - Protostar 3 - Whitevale Adv Veteran` | derived |
| Parasitic Restoration | 54545 |   | cast 0.2s |  | `Parasitic Restoration (Proxy) - PE367 Protostar Final - WhitevaleAdv` | derived |
| Parasitic Restoration | 54548 |   |  | ->s54545 | `Parasitic Restoration (Base) - PE367 Protostar Final - WhitevaleAdv` | derived |
| Ion Blast | 54582 |   | cast 4s, chan 4s | summon c52397 | `Ion Blast Fire - Void's Fury - Whitevale Adventure Veteran` | derived |
| Ion Blaster | 54589 | TD7732 (circle r3) | cast 4s, chan 6s | dmg phys 0.25/0.35/0.45/0.55/0.65, forced move | `Ion Blaster - Void's Fury - Whitevale Adventure Veteran [O]` | derived |
| Condensed Poison Gas | 55491 |   |  | dmg magic DoT 0.08 | `PE296 - Condensed Poison Gas - Protostar 3 - Whitevale Adventure` | derived |
| Short Circuit | 65853 | TD2389 (circle r15) | cast 3s, chan 3s, cd 5s | dmg tech 2, Knockdown 3s | `Short Circuit (at) - Whitevale Adventure [M]` | derived |
| Kozrek Slice | 66171 | TD109+7 (square 4w x 2l x7; square 11.5w x 1.5l) | cast 1s, cd 5s | dmg phys 2.5, npc delay 500ms, ->s69242 | `PE301 - Kozrek Slice [Lateral Slice] - AdvWhitevale [M]` | derived |
| Plasma Shot | 66172 |   |  | dmg tech 0.4 | `PE295 - Rifle AA - AdvWhitevale (Extra Range) [AA]` | derived |
| Concussive Kicks | 66173 | TD4573 (cone 8l 90deg) | cd 8s | dmg phys 0.25, Disorient 3s, forced move | `PE295 - Concussive Kicks - AdvWhitevale [W]` | derived |
| Flourishing Combo | 66174 | TD4582 (cone 5l 45deg) | cast 1s, cd 12s | dmg phys 1/1.5/2, forced move, Knockdown 1.5s, npc delay 1700ms | `PE295 - Flourishing Combo - AdvWhitevale [S]` | derived |
| The Ol' Bomb and Chain | 66175 |   | cast 1.5s | Tether 11s | `The Ol' Bomb and Chain - Whitevale Adventure` | derived |
| Kozrek Wave | 66206 | TD585+20 (cone 7l 20deg x9; circle r2.2 x3; cone 7l 5deg x9) | cast 1s, cd 5s | dmg phys 2, Knockdown 2s, ->s69242, npc delay 500ms | `PE301 - Kozrek Wave [Rending Wave] - AdvWhitevale [S]` | derived |
| Haymaker | 66242 | TD4574+7 (cone 8l 300deg x8) | cast 1.5s, cd 12s | dmg phys 2, Knockdown 1.75s, npc delay 1500ms | `PE295 - Haymaker - AdvWhitevale` | derived |
| Committing a Crime | 66707 |   |  |  | `PE112 Extortion - Committing Crimes - Police Check - Whitevale Adventure` | derived |
| Kozrek's Toxin | 69242 |   | cd 4s | dmg phys DoT 0.05, prop8=0, prop163=0.25 | `PE301 - Kozrek's Toxin - AdvWhitevale` | derived |
| Kozrek Leap | 69269 | TD585+20 (cone 7l 20deg x9; circle r2.2 x3; cone 7l 5deg x9) | cd 5s | dmg phys 2, Knockdown 2s, ->s41259, npc delay 500ms | `PE301 - Kozrek Leap [Instant Cast] [Rending Wave] - AdvWhitevale` | derived |
| Stealth | 76782 |   | cd 1s |  | `Stealth - Mazzaki PE302 Ravok 3 - Whitevale Adv` | derived |
| Strength in Numbers | 77188 | TD2435 (circle r10) |  | DmgDealtPhys=1.15, DmgDealtTech=1.15, DmgDealtMagic=1.15 | `Strength in Numbers - Merc Loyalty 3 - Whitevale Adventure` | derived |
| Electrocute | 77205 | TD14270+1 (rect 4w x 19l x2) | chan 3s | dmg tech 8N/9V, ->s77206 | `Bad Cop - Electrocute (base) - PE292 Marauder 2- Whitevale Adv` | derived |
| Electrocute | 77206 |   |  | DmgDealtTech=0.03 | `Bad Cop - Electrocute (proxy) - PE292 Marauder 2 - Whitevale Adv` | derived |
| Flash Bang | 77207 | TD14328 (circle r6) | cast 1.5s, chan 60s | dmg phys 2N/3V, Disorient 5sN, Subdue 5sN, Disorient 6.5sV, Subdue 6.5sV | `Bad Cop - Flash Bang - PE292 Marauder 2 - Whitevale Adv` | derived |
| Sicced | 77223 |   |  |  | `Bad Cop - Sicced - PE292 Marauder 2 - Whitevale Adv` | derived |
| Pulse Blast | 77224 | TD212+5 (cone 29l 10deg x2; cone 18l 30deg x2; cone 13l 60deg x2) | cast 1.25s | ->s77225 | `Bad Cop - Pulse Blast - PE292 Marauder 2 - Whitevale Adv` | derived |
| Pulse Blast | 77225 | TD213+2 (cone 29l 10deg; cone 18l 30deg; cone 13l 60deg) |  | dmg phys 12/10/8 | `Bad Cop - Pulse Blast (proxy) - PE292 Marauder 2 - Whitevale Adv` | derived |
| Family Ties | 77584 |   |  | DmgDealtPhys=1.45, DmgDealtTech=1.45, DmgDealtMagic=1.45 | `Family Ties - Rocktown 3 - Whitevale Adventure` | derived |

## Appendix: anchors referenced by the client

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 17448 | (4658.5, -939.0, -725.5) | 0 | 1 | 2152 | objective 270: 'Meet with $(creature=23782)' |
| 17450 | (4654.5, -934.0, -227.7) | -100 | 1 | 2244 | objective 1396: 'See if any $m(creature=40297) survived the attack' |
| 17512 | (4715.4, -938.7, -177.3) | 230 | 1 | 2244 | objective 269: 'Ride Hoverbikes from the Clubhouse to Thermock' |
| 17549 | (4584.7, -915.7, -789.2) | 0 | 1 | 2149 | objective 306: 'Shakedown a Merchant for money' |
| 17550 | (4289.2, -942.3, -860.7) | 0 | 1 | 2148 | objective 278: 'Steal Hoverbikes and drive them to shipping containers' |
| 17950 | (4174.9, -942.1, -853.5) | 0 | 1 | 1221 | objective 1449: 'Return stolen Hoverbikes to the shipping container' |
| 17955 | (4573.0, -938.1, -669.9) | 0 | 2 | 2150 | objective 277: 'Steal goods and deliver them to $(creature=24306)' |
| 18018 | (4600.3, -913.3, -841.3) | 0 | 37 | 2154 | PublicEvent313: 'Return to the Null Point'; objective 274: 'Defeat $p(creature=24303) right-hand bot, $(creature=23843)'; objective 307: 'En |
| 18019 | (4603.8, -916.2, -814.2) | 0 | 1 | 2149 | objective 309: 'Get on your Hoverbike' |
| 18197 | (4511.3, -876.3, -930.4) | 180 | 1 | 2208 | QuestDirectionEntry1167: ''; objective 1131: 'Get inside the Meatlocker using the teleport inside the Hill'; objective 1147: 'Get to the Mea |
| 18198 | (4826.8, -908.1, -1294.7) | 108 | 1 | 2556 | WorldZone2556.worldLocation2IdExit'The Meatlocker' |
| 18199 | (5004.1, -957.9, -1303.6) | 90 | 1 | 2496 | WorldZone2496.worldLocation2IdExit'Sub-Basement 101' |
| 18200 | (5053.0, -1024.5, -1172.6) | 90 | 1 | 2558 | WorldZone2558.worldLocation2IdExit'The Void's Fury' |
| 18201 | (4870.9, -933.6, -570.6) | 117 | 1 | 2157 | QuestDirectionEntry1097: ''; objective 1184: 'Get to Sub-Basement 101'; objective 1199: 'Get to Sub-Basement 101'; objective 1214: 'Get to S |
| 18202 | (4412.9, -939.2, -518.6) | -37 | 1 | 2151 | QuestDirectionEntry1174: ''; objective 1179: 'Get to Void's Fury'; objective 1194: 'Get to Void's Fury'; objective 1209: 'Get to Void's Fury |
| 29851 | (4575.2, -938.6, -657.0) | 0 | 1 | 2150 | objective 1117: 'Shakedown a Merchant for money' |
| 29852 | (4729.7, -939.4, -685.1) | 0 | 1 | 2153 | objective 1118: 'Shakedown a Merchant for money' |
| 29857 | (4656.8, -933.6, -705.3) | 0 | 1 | 2152 | objective 1121: 'Steal Hoverbikes and drive them to shipping containers' |
| 29858 | (4741.2, -943.7, -777.2) | 0 | 1 | 2153 | objective 1122: 'Steal Hoverbikes and drive them to shipping containers' |
| 29859 | (4531.6, -946.8, -614.4) | 0 | 1 | 2150 | objective 1450: 'Return stolen Hoverbikes to the shipping containers' |
| 29860 | (4917.2, -925.8, -907.3) | 0 | 1 | 2155 | objective 1451: 'Return stolen Hoverbikes to the shipping container' |
| 29891 | (4665.8, -938.1, -681.3) | 0 | 1 | 2152 | objective 1149: 'Burn down one of Thermock's established gang hangouts' |
| 29892 | (4514.4, -877.8, -924.4) | 0 | 1 | 2208 | objective 1150: 'Burn down one of Thermock's established gang hangouts' |
| 29893 | (4820.3, -939.3, -830.1) | -11 | 1 | 2155 | objective 1151: 'Burn down the supply piles in Reclamation Alley' |
| 29918 | (4743.0, -942.9, -674.8) | 0 | 1 | 2153 | objective 1159: 'Kill rival Gang Members in Clocker's Corner' |
| 29919 | (4520.3, -916.1, -812.2) | 0 | 1 | 2149 | objective 1157: 'Kill rival Gang Members Downtown' |
| 29921 | (4318.3, -944.7, -892.3) | 0 | 1 | 2148 | objective 1158: 'Kill rival Gang Members in Thermock Heights' |
| 30249 | (4494.5, -936.9, -572.0) | 0 | 1 | 2150 | objective 1102: 'Claim Marauder territory' |
| 30258 | (4842.9, -944.8, -526.8) | 0 | 1 | 2157 | objective 1105: 'Claim Protostar territory' |
| 30261 | (4439.5, -886.0, -1001.4) | 0 | 1 | 2148 | objective 1099: 'Claim Darkspur territory' |
| 30418 | (4184.4, -942.6, -842.8) | 0 | 143 | 2147 | objective 1075: 'Steal loot from the Darkspur' |
| 30419 | (4304.6, -943.1, -877.7) | 0 | 1 | 2148 | objective 1076: 'Steal loot from the Darkspur' |
| 30420 | (4561.9, -917.0, -799.8) | 0 | 1 | 2149 | objective 1077: 'Steal loot from the Darkspur' |
| 30421 | (4668.4, -933.4, -707.9) | 0 | 1 | 1613 | objective 1071: 'Steal loot from the Marauders' |
| 30422 | (4529.6, -946.8, -616.0) | 0 | 1 | 2150 | objective 1072: 'Steal loot from the Marauders' |
| 30423 | (4370.8, -952.0, -627.2) | 0 | 1 | 2151 | objective 1073: 'Steal loot from the Marauders' |
| 30425 | (4765.5, -944.8, -722.6) | 0 | 1 | 2153 | objective 1079: 'Steal loot from Protostar' |
| 30426 | (4785.0, -940.2, -617.0) | 0 | 1 | 2157 | objective 1080: 'Steal loot from Protostar' |
| 30427 | (4757.6, -945.1, -824.8) | 0 | 1 | 2153 | objective 1081: 'Steal loot from Protostar'; Spell30426.effProxy.db0 |
| 30739 | (4593.3, -912.2, -1208.4) | 0 | 3 | 2557 | QuestDirectionEntry1189: '' |
| 30740 | (4796.0, -1018.7, -1149.2) | -60 | 3 | 2561 | QuestDirectionEntry1190: '' |
| 30741 | (4824.3, -966.3, -1349.0) | 0 | 3 | 2499 | QuestDirectionEntry1191: '' |
| 30744 | (4548.3, -915.5, -782.4) | 0 | 1 | 2149 | objective 1174: 'Beat up the Thermock Haters disparaging your gang' |
| 30745 | (4498.3, -880.5, -877.2) | -6 | 3 | 2148 | objective 1178: 'Talk to $(creature=38621) in Thermock Heights'; objective 1193: 'Talk to $(creature=38619) in Thermock Heights'; objective  |
| 30746 | (4418.4, -939.6, -525.9) | 141 | 3 | 2151 | objective 1183: 'Talk to $(creature=38621) in the Frozen Flats'; objective 1198: 'Talk to $(creature=38619) in the Frozen Flats'; objective  |
| 30747 | (4834.1, -941.6, -558.5) | -62 | 3 | 2157 | objective 1188: 'Talk to $(creature=38621) in Synergy Park'; objective 1203: 'Talk to $(creature=38619) in Synergy Park'; objective 1218: 'T |
| 30966 | (4912.2, -927.5, -968.8) | -78 | 6 | 2156 | objective 1302: 'Deliver $m(creature=39004) to the $(creature=39005) in the H'; objective 1429: 'Meet with $(creature=38928) in the Heapyard |
| 31108 | (4914.1, -927.5, -966.7) | -26 | 1 | 2156 | objective 1433: 'Meet with $(creature=38928) in the Heapyard' |
| 31122 | (4171.8, -941.8, -857.9) | 0 | 50 | 2147 | objective 1142: 'Find and kill $(creature=39096)' |
| 31153 | (4280.0, -942.2, -851.8) | 0 | 1 | 2148 | objective 1143: 'Lure $m(creature=23847) into the kill zone for $(creature=39'; objective 1324: 'Lure $m(creature=39358) into the kill zone  |
| 31193 | (4663.2, -933.4, -705.1) | 0 | 1 | 2152 | objective 1364: 'Go to the bar in Brewer's Row' |
| 31326 | (4166.4, -941.5, -862.9) | 164 | 1 | 2147 | objective 1325: 'Lure $(creature=39362) into the kill zone for $(creature=391' |
| 31492 | (4531.5, -946.8, -615.6) | 0 | 1 | 2150 | objective 1140: 'Defeat "Ma" Thrasher and end the threat against the Rollers' |
| 31607 | (4597.6, -913.3, -841.8) | 0 | 1 | 2154 | objective 1374: 'Speak with the $(creature=39524)'; objective 1375: 'Access the $p(creature=39524) $(creature=42081)'; objective 1428: 'Talk |
| 31638 | (4858.0, -966.2, -1336.8) | 0 | 1 | 2499 | QuestDirectionEntry1102: '' |
| 31698 | (4166.7, -941.5, -861.8) | 0 | 60 | 2147 | objective 1343: 'Bring $(creature=39543) to $a(creature=39543) death' |
| 31699 | (4577.5, -917.2, -799.2) | 0 | 16 | 2149 | objective 1345: 'Bring $(creature=39545) to $a(creature=39545) death' |
| 31700 | (4823.2, -940.2, -861.7) | 0 | 24 | 2155 | objective 1347: 'Bring $(creature=39546) to $a(creature=39546) death' |
| 31701 | (4492.8, -915.6, -804.5) | 0 | 4 | 2149 | objective 1136: 'Investigate hits on members of the Blood Scions' |
| 31702 | (4310.0, -943.7, -887.9) | 0 | 4 | 2148 | objective 1352: 'Investigate hits on members of the Blood Scions' |
| 31703 | (4379.8, -944.7, -892.4) | 0 | 4 | 2148 | objective 1344: 'Investigate hits on members of the Blood Scions' |
| 31704 | (4437.0, -923.5, -808.5) | 0 | 4 | 2149 | objective 1353: 'Investigate hits on members of the Blood Scions' |
| 31705 | (4677.1, -938.7, -728.4) | 0 | 4 | 2152 | objective 1346: 'Investigate hits on members of the Blood Scions' |
| 31706 | (4755.4, -941.6, -766.9) | 0 | 4 | 2153 | objective 1354: 'Investigate hits on members of the Blood Scions' |
| 31832 | (4135.2, -927.8, -863.1) | -95 | 1 | 2147 | Spell41548.effTeleport.db0 |
| 31833 | (4156.8, -927.3, -900.5) | 187 | 1 | 2147 | Spell41560.effTeleport.db0 |
| 31834 | (4211.6, -928.1, -846.1) | 66 | 1 | 2147 | Spell41561.effTeleport.db0 |
| 31835 | (4184.5, -941.4, -870.3) | 99 | 1 | 2147 | Spell41562.effTeleport.db0 |
| 31838 | (4890.8, -955.8, -1305.0) | -103 | 3 | 2501 | QuestDirectionEntry1179: '' |
| 31967 | (4364.1, -945.3, -620.8) | 0 | 60 | 2151 | objective 1132: 'Steal $p(creature=39793) $(creature=39785)' |
| 31968 | (4450.1, -948.9, -612.5) | 0 | 1 | 2150 | objective 1365: 'Talk to $(creature=39793)'; objective 1425: 'Blackmail $(creature=39793) with $(creature=39785)' |
| 32003 | (4566.1, -884.2, -895.2) | 145 | 1 | 2149 | QuestDirectionEntry1194: ''; objective 1133: 'Get into the Holding Cells' |
| 32004 | (4961.6, -997.8, -1016.4) | 180 | 1 | 2565 | QuestDirectionEntry1197: ''; WorldZone2565.worldLocation2IdExit'Holding Cells' |
| 32017 | (4961.7, -991.9, -871.8) | 0 | 3 | 2568 | QuestDirectionEntry1196: '' |
| 32026 | (4803.6, -1018.7, -1165.6) | 90 | 3 | 2561 | QuestDirectionEntry1170: '' |
| 32044 | (4539.8, -888.5, -872.6) | -60 | 3 | 2149 | objective 1370: 'Talk to $(creature=39853) outside the Holding Cells in Therm' |
| 32140 | (4607.4, -915.1, -1234.4) | -26 | 30 | 2557 | QuestDirectionEntry1168: '' |
| 32157 | (4615.9, -950.3, -568.3) | -111 | 1 | 2150 | objective 1384: 'Stop the Darkspur at the waterfront from getting rid of $(cr' |
| 32186 | (4558.5, -1015.1, -460.4) | 0 | 65 | 2151 | objective 1129: 'Rescue $(creature=40069) from the Darkspur' |
| 32187 | (4591.7, -950.0, -573.7) | 0 | 1 | 2150 | objective 1385: 'Resuscitate $(creature=40069) on the surface' |
| 32188 | (4612.9, -912.9, -828.0) | 0 | 1 | 2154 | objective 1130: 'Speak with "Loose Lips" Galixio back at the Null Point' |
| 32189 | (4181.1, -942.4, -848.9) | 0 | 1 | 2147 | objective 1376: 'Eliminate "Scars" Bragg the Darkspur Lieutenant' |
| 32190 | (4501.0, -947.4, -552.8) | 0 | 1 | 2150 | objective 1377: 'Eliminate "Bigtime" Zorgg the Darkspur Lieutenant' |
| 32191 | (4842.7, -944.8, -520.4) | 0 | 1 | 2157 | objective 1378: 'Eliminate "Double Tap" Vincenzok the Darkspur Lieutenant' |
| 32192 | (4833.7, -939.4, -829.9) | 0 | 1 | 2155 | objective 1379: 'Eliminate "Hot Stuff" Grazati the Darkspur Lieutenant' |
| 32232 | (4709.6, -937.0, -212.7) | -96 | 1 | 2244 | objective 1399: 'Investigate the $(creature=40256) outside the bar'; objective 1400: 'Defeat Overbot' |
| 32286 | (4651.7, -933.6, -235.2) | -119 | 22 | 2244 | objective 1394: 'Get to the Blood Scions Clubhouse'; objective 1398: 'Get to the Blood Scions Clubhouse'; objective 1411: 'Get to the Blood  |
| 32288 | (4734.8, -939.9, -198.6) | 66 | 4 | 2244 | objective 1395: 'Leave the Blood Scions Clubhouse to meet $(creature=40311)' |
| 32297 | (4720.6, -938.6, -208.3) | 0 | 45 | 2244 | objective 1397: 'Kill Redmoon Marauders outside the Blood Scions Clubhouse'; objective 1413: 'Survive the Darkspur attack on the Blood Scion |
| 32301 | (4530.6, -946.8, -634.8) | 0 | 1 | 2150 | objective 1404: 'Gather information about the Redmoon Marauders' |
| 32302 | (4485.5, -879.9, -887.1) | 0 | 1 | 2148 | objective 1405: 'Gather information about the Darkspur Cartel' |
| 32303 | (4773.7, -939.1, -763.5) | 0 | 1 | 2153 | objective 1406: 'Gather information about Protostar' |
| 32330 | (4763.4, -941.2, -638.5) | 0 | 1 | 2157 | objective 1408: 'Take the Hoverbikes at the edge of town back to the Blood Sc'; objective 1409: 'Take the Hoverbikes at the edge of town bac |
| 32359 | (4736.7, -939.9, -198.9) | 69 | 4 | 2244 | objective 1412: 'Leave the Blood Scions Clubhouse to meet $(creature=40406)'; objective 1414: 'Kill $(creature=40406) outside the Blood Scio |
| 32601 | (4110.5, -940.6, -712.6) | -86 | 4 | 2159 | objective 1141: 'Talk to $(creature=39987) in Little Mikros' |
| 33406 | (4457.6, -949.6, -616.3) | 0 | 2 | 2150 | objective 1095: 'Steal goods and deliver them to $(creature=24306)' |
| 33407 | (4802.2, -941.9, -849.4) | 0 | 2 | 2155 | objective 1052: 'Steal goods and deliver them to $(creature=24306)' |
| 33408 | (4216.7, -942.5, -805.6) | 0 | 2 | 2147 | objective 1051: 'Steal goods and deliver them to $(creature=24306)' |
| 33622 | (4608.3, -913.1, -853.3) | 11 | 1 | 2154 | objective 1407: 'Return to $(creature=23782) at the Null Point' |
| 34946 | (4938.6, -927.0, -968.4) | 117 | 1 | 2156 | objective 1486: 'Lead Haywire Bots into the Fix-O-Tron using the signaler' |
| 35224 | (4863.5, -927.0, -869.4) | 0 | 1 | 2155 | objective 1488: 'Collect $m(creature=39004) in Reclamation Alley' |
| 35288 | (4598.2, -913.1, -1213.3) | -20 | 4 | 2557 | QuestDirectionEntry1166: '' |
| 37048 | (4149.0, -942.1, -839.2) | 0 | 4 | 2147 | objective 1452: 'Kill $(creature=39362) and his gang' |
| 37692 | (4875.2, -963.4, -1270.3) | 0 | 1 | 2499 | QuestDirectionEntry1178: '' |
| 38145 | (4992.6, -958.4, -1303.6) | 0 | 12 | 2496 | QuestDirectionEntry1098: ''; WorldZone2497.worldLocation2IdExit'Sub-Basement 101' |
| 38147 | (4944.5, -958.2, -1303.6) | 0 | 12 | 2498 | QuestDirectionEntry1099: ''; WorldZone2498.worldLocation2IdExit'Sub-Basement 101' |
| 38148 | (4869.2, -963.2, -1266.6) | 0 | 8 | 2499 | QuestDirectionEntry1100: ''; WorldZone2499.worldLocation2IdExit'Sub-Basement 101' |
| 38149 | (4808.4, -963.3, -1338.3) | 0 | 12 | 2500 | WorldZone2500.worldLocation2IdExit'Sub-Basement 101' |
| 38150 | (4902.0, -955.1, -1303.6) | 0 | 8 | 2501 | QuestDirectionEntry1101: ''; WorldZone2501.worldLocation2IdExit'Sub-Basement 101' |
| 38494 | (4720.7, -910.7, -1311.8) | 0 | 12 | 2556 | QuestDirectionEntry1169: ''; WorldZone2557.worldLocation2IdExit'The Meatlocker' |
| 38497 | (5019.5, -1024.7, -1171.5) | 0 | 12 | 2558 | QuestDirectionEntry1171: ''; WorldZone2559.worldLocation2IdExit'The Void's Fury' |
| 38498 | (4931.7, -1024.7, -1169.3) | 0 | 12 | 2559 | QuestDirectionEntry1172: ''; WorldZone2560.worldLocation2IdExit'The Void's Fury' |
| 38499 | (4891.4, -1024.7, -1168.1) | 0 | 12 | 2560 | QuestDirectionEntry1173: ''; WorldZone2561.worldLocation2IdExit'The Void's Fury' |
| 38503 | (4866.2, -966.3, -1327.4) | 0 | 40 | 2499 | QuestDirectionEntry1177: '' |
| 38529 | (4961.6, -998.1, -982.6) | 0 | 7 | 2568 | QuestDirectionEntry1195: ''; WorldZone2568.worldLocation2IdExit'Holding Cells' |
| 38530 | (5011.5, -995.0, -961.7) | 0 | 2 | 2568 | WorldZone2566.worldLocation2IdExit'Holding Cells' |
| 38531 | (4911.9, -995.0, -961.6) | 0 | 2 | 2568 | WorldZone2567.worldLocation2IdExit'Holding Cells' |
| 48749 | (4632.2, -939.1, -161.5) | 0 | 8 | 2244 | QuestDirectionEntry3699: '' |
| 48751 | (4643.9, -910.3, -864.7) | 0 | 8 | 2145 | QuestDirectionEntry3700: '' |

