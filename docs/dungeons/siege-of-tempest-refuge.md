# The Siege of Tempest Refuge

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/siege-of-tempest-refuge.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [ML] | https://web.archive.org/web/20260516233708/http://wildstar.mmorpg-life.com/guides/siege-tempest-refuge-adventure-guide/ | Waves, morale, bosses with HP, shields and IA |
| [GS] | https://web.archive.org/web/20260316093358/https://www.gameskinny.com/tips/wildstar-adventure-guide-siege-of-the-tempest-refuge/ | Entrances, medals |
| [JH] | https://web.archive.org/web/20251207064809/https://www.jabbithole.com/public-events/the-siege-of-tempest-refuge-173 and the division pages (57-76) | Objective strings |

Videos: veteran strategy (Pulse) https://www.youtube.com/watch?v=JgyIRGkxlZo; veteran
gold https://www.youtube.com/watch?v=qtK1E1js8gI, https://www.youtube.com/watch?v=68r8hZJiD2Y.

## Overview

**Client identity (derived):**

- World.tbl row 1233: asset `Map\AdventureGaleras`, name "", type 6, flags 20, primeLevelMax 0, veteranTierScalingType 0, rewardRotationContentId 0.
- Chunk bounds [1170, 930, 1214, 960] (32-unit cells, origin cell 1024), so the playable box is roughly x 4672..6080, z -3008..-2048 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 92 `.area` files under `Map/AdventureGaleras/`; the ones with real geometry (>20 KB) are: 3647 (1113 KB), 3648 (1211 KB), 3649 (1107 KB), 364a (1109 KB), 364b (1245 KB), 364c (1159 KB), 364d (937 KB), 364e (320 KB), 3747 (3233 KB), 3748 (3712 KB), 3749 (3384 KB), 374a (3221 KB), 374b (3312 KB), 374c (3359 KB), 374d (2433 KB), 374e (843 KB), 3847 (4692 KB), 3848 (4081 KB), 3849 (3671 KB), 384a (3132 KB), 384b (2211 KB), 384c (2935 KB), 384d (2496 KB), 384e (962 KB), 3947 (2911 KB), 3948 (3998 KB), 3949 (4177 KB), 394a (3939 KB), 394b (2675 KB), 394c (2608 KB), 394d (2990 KB), 394e (1377 KB), 3a47 (2771 KB), 3a48 (3920 KB), 3a49 (4306 KB), 3a4a (4257 KB), 3a4b (4110 KB), 3a4c (4197 KB), 3a4d (3412 KB), 3a4e (1461 KB), 3b47 (3002 KB), 3b48 (4540 KB), 3b49 (4484 KB), 3b4a (4468 KB), 3b4b (4156 KB), 3b4c (4038 KB), 3b4d (3239 KB), 3b4e (1612 KB), 3c47 (3703 KB), 3c48 (4321 KB), 3c49 (3536 KB), 3c4a (4036 KB), 3c4b (3657 KB), 3c4c (3678 KB), 3c4d (3120 KB), 3c4e (1625 KB), 3d47 (2489 KB), 3d48 (3091 KB), 3d49 (2985 KB), 3d4a (3630 KB), 3d4b (3031 KB), 3d4c (2762 KB), 3d4d (3088 KB), 3d4e (1504 KB), 3e47 (3638 KB), 3e48 (4510 KB), 3e49 (4510 KB), 3e4a (3622 KB), 3e4b (3342 KB), 3e4c (2819 KB), 3e4d (3285 KB), 3e4e (1361 KB), 3f47 (635 KB), 3f48 (542 KB), 3f49 (895 KB), 3f4a (919 KB), 3f4b (768 KB), 3f4c (628 KB), 3f4d (733 KB), 3f4e (248 KB), 0609 (83 KB), 0708 (64 KB), 0709 (417 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 29 "Galeras"; 979 "Skywatch" (parent 973); 1101 "Tempest Refuge" (parent 32); 4122 "Western Siege" (parent 2388); 4123 "Tempest Refuge" (parent 2388); 4124 "Soldier's Rest" (parent 2388); 4126 "Skywatch" (parent 2388); 4127 "Eastern Siege" (parent 2388).
- MatchingGameMap 52: "The Siege of Tempest Refuge", game type 45 "Adventures - 30+" (team 5, level 30-50), recommended item level 30, achievement category 85.
- MatchingGameMap 53: "Veteran: The Siege of Tempest Refuge", game type 44 "Veteran Adventures - 50+" (team 5, level 50-50), recommended item level 60, achievement category 85.

- Tower defence. Both factions, mirrored: PublicEvent 173 (Exile defenders,
  Dominion attackers) and 174 (Dominion defenders, Exile attackers), type 14
  AdventureGaleras (derived).
- Entrance: Sim Core 51593 (InstancePortal 89) at (2700.9, -1226.0, 928.5) in
  Whitevale, world 51 (derived: NF world DB capture,
  `nf-worlddb/repo/Alizar/Whitevale.sql` line 50911): in the middle of Calmwater
  Lake, you dive (reference, [ML]). The adventure map is Galeras's Tempest Refuge
  (derived: world 1233 "AdventureGaleras").
- Level 30 normal, 50 veteran (tier 3, derived).

## Layout and progression

- **Position Your Troops** (E204): deploy 5 forces, command troops (derived).
  The generator is in the west; attackers come from three entrances, North, Mid
  and South; flags mark troop spots; the boss always comes through Mid (reference,
  [ML], [GS]).
- **Waves**: objective 564/565 "Defeat waves of attackers" counts 5 (derived). Four
  trash waves then a boss, five times; 5 of 10 divisions per run (reference,
  [ML]). Each division is a sub-event (derived):

| Exile defends (173): attacker division | Boss | Dominion defends (174): attacker division | Boss |
|---|---|---|---|
| E57 Dominion Cybernetics Corps | Dominion Warbot | E67 FCON Combat Engineers | Exile Warbot |
| E58 DRED Tactical Squad | Esper Moko | E68 FCON Light Arms | Esper Alderblade |
| E59 Dominion Incendiaries Division | Elementalist Vermilius | E69 FCON Pyrotechs | Elementalist Blazewood |
| E60 Dominion Armored Division | Legion Assault Tank | E70 Tanks'n'Guns Brigade | FCON Defense Tank |
| E61 Dominion Anti-Infantry Division | Corporal Vizrek (22168) | E71 Groundbreakers Brigade | Sergeant Berog |
| E62 Royal Flying Corps | Agent Razios | E72 FCON Bombers | Agent Blackwatch |
| E63 Dominion Sappers Division | Chief Engineer Vortec | E73 FCON Demolitions | "Dynamite" Dax |
| E64 Ranged Assault Division | Marksman Decimus | E74 Sparky's Rangers | Sharpshooter Sparks |
| E65 Jaeger Guard | Astius, Shuni, Vakaza, Arminex | E75 FCON Commandos | Springwell, Bashok, Frostleaf, Ludov |
| E66 Dominion Special Tactics Division | Siren Aria (22176) | E76 FCON Special Forces | Evoker Peale (21557 / 51590 V) |

  Every division also has "Survive Waves of Enemies" (4) and timed avoid
  objectives ("Avoid the Artillery Barrage", "Avoid Land Mines", 30 s) (derived).
- **Regroup** (E78): level up surviving troopers and redeploy (5) (derived).
  Grunts level up and specialise: Melee, Ranged, Technical, then e.g. Sniper or
  Demolitions; Jabbithole unit names Vanguard, Commando, Sniper, Grenadier,
  Demolitionist, Pyro, Engineer, Medic, Shock Troop (reference, [ML],
  https://web.archive.org/web/20140607152509/http://www.jabbithole.com:80/zones/the-siege-of-tempest-refuge-23).
- **Morale**: drains over time and faster on deaths; at 60, 30 and 0 players are
  Exhausted (-5/-10/-15% output, -20/-30/-40% dash regen); respawn timers grow;
  no resurrection during boss fights (reference, [ML]; client spells "Galeras
  Adventure - Morale", "Combat Fatigue", "Second Wind", derived).
- **Finale**: after wave 5, "Fall back to the Generator" (20 s, objective
  1703/1704) and "Hold out against the Assault" (25 s, 2204/2205) while an airstrike
  hits (derived; reference [ML], [GS]). Generator Structural Integrity is a
  100-point bar (1701/1702). If the generator falls, the group falls back across the
  bridge to Skywatch (E83/E84, derived), which limits the medal to bronze
  (reference, [ML]).
- **Debriefing** (E90 Exile: Commander Kriton, Kit Brinny; E91 Dominion: Colonel
  Audax, Lieutenant Feraakh) (derived; reference [JH]).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 57 "Dominion Cybernetics Corps" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 75 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Rocket Troopers |
| 76 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid the Artillery Barrage |
| 77 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Riflemen |
| 78 | TimedWin | 0 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 155 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Warbot |
| 1531 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 58 "DRED Tactical Squad" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 79 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Saboteurs |
| 80 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Snipers |
| 81 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Saboteurs |
| 82 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 156 | Exterminate | 0 |  |  | 0 | main | Kill Esper Moko |
| 1532 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 59 "Dominion Incendiaries Division" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 83 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Specialists |
| 84 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Bunker Buster and its Guardians: Destroy the Dominion Bunker Buster and its Bomb Guardians |
| 85 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Hellfire Tank |
| 86 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Specialists |
| 157 | Exterminate | 0 |  |  | 0 | main | Kill Elementalist Vermilius |
| 1533 | Script | 4 |  |  | 0 | main | Survive the Waves of Enemies |
| 4468 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Rocket Troopers |

Public event 60 "Dominion Armored Division" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 87 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid the Artillery Barrage |
| 88 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Assault Tank |
| 89 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Rocket Troopers |
| 90 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Hellfire Tank |
| 158 | Exterminate | 0 |  |  | 0 | main | Destroy the Legion Assault Tank |
| 1534 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 61 "Dominion Anti-Infantry Division" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 91 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Shocktroopers |
| 92 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Assault Tank |
| 93 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Saboteurs |
| 94 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Shocktroopers |
| 176 | Exterminate | 0 |  |  | 0 | main | Kill Corporal Vizrek |
| 1535 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 62 "Royal Flying Corps" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 95 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 96 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Riflemen |
| 97 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Saboteurs |
| 98 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 159 | Exterminate | 0 |  |  | 0 | main | Kill Agent Razios |
| 1536 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 63 "Dominion Sappers Division" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 99 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid the Artillery Barrage |
| 100 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Rocket Troopers |
| 101 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Specialists |
| 102 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Bunker Buster and its Guardians: Destroy the Dominion Bunker Buster and its Bomb Guardians |
| 160 | Exterminate | 0 |  |  | 0 | main | Kill Chief Engineer Vortec |
| 1537 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 64 "Ranged Assault Division" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 103 | TimedWin | 0 |  |  | 0 | main, 30s limit | Avoid the Artillery Barrage |
| 104 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Riflemen |
| 105 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Snipers |
| 106 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Riflemen |
| 177 | Exterminate | 0 |  |  | 0 | main | Kill Marksman Decimus |
| 1538 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 65 "Jaeger Guard" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 107 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Assault Tank |
| 108 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Shocktroopers |
| 109 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Snipers |
| 110 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Bunker Buster and its Guardians: Destroy the Dominion Bunker Buster and its Bomb Guardians |
| 161 | Exterminate | 0 |  |  | 0 | main | Kill Physician Astius, Bruiser Shuni, Bloodshaman Vakaza, and Saboteur Arminex: Defeat the Jaeger Guard |
| 1539 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |
| 4470 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Saboteurs |

Public event 66 "Dominion Special Tactics Division" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 111 | Exterminate | 0 |  |  | 0 | main | Destroy the Dominion Hellfire Tank |
| 112 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Saboteurs |
| 113 | Exterminate | 0 |  |  | 0 | main | Kill Dominion Riflemen |
| 114 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 162 | Exterminate | 0 |  |  | 0 | main | Kill Siren Aria |
| 1540 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 67 "FCON Combat Engineers" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 115 | Exterminate | 0 |  |  | 0 | main | Kill Exile Rocket Troopers |
| 116 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid the Artillery Barrage |
| 117 | Exterminate | 0 |  |  | 0 | main | Kill Exile Riflemen |
| 118 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 163 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Warbot |
| 1541 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 68 "FCON Light Arms" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 119 | Exterminate | 0 |  |  | 0 | main | Kill Exile Saboteurs |
| 120 | Exterminate | 0 |  |  | 0 | main | Kill Exile Snipers |
| 121 | Exterminate | 0 |  |  | 0 | main | Kill Exile Saboteurs |
| 122 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 164 | Exterminate | 0 |  |  | 0 | main | Kill Esper Alderblade |
| 1542 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 69 "FCON Pyrotechs" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 123 | Exterminate | 0 |  |  | 0 | main | Kill Exile Specialists |
| 124 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Bunker Buster and its Guardians: Destroy the Exile Bunker Buster and its Bomb Guardians |
| 125 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Hellfire Tank |
| 126 | Exterminate | 0 |  |  | 0 | main | Kill Exile Specialists |
| 165 | Exterminate | 0 |  |  | 0 | main | Kill Elementalist Blazewood |
| 1543 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |
| 4469 | Exterminate | 0 |  |  | 0 | main | Kill Exile Rocket Troopers |

Public event 70 "Tanks'n'Guns Brigade" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 127 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid the Artillery Barrage |
| 128 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Assault Tank |
| 129 | Exterminate | 0 |  |  | 0 | main | Kill Exile Rocket Troopers |
| 130 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Hellfire Tank |
| 166 | Exterminate | 0 |  |  | 0 | main | Destroy the FCON Defense Tank |
| 1544 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 71 "Groundbreakers Brigade" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 131 | Exterminate | 0 |  |  | 0 | main | Kill Exile Shocktroopers |
| 132 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Assault Tank |
| 133 | Exterminate | 0 |  |  | 0 | main | Kill Exile Saboteurs |
| 134 | Exterminate | 0 |  |  | 0 | main | Kill Exile Shocktroopers |
| 167 | Exterminate | 0 |  |  | 0 | main | Kill Sergeant Berog |
| 1545 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 72 "FCON Bombers" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 135 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 136 | Exterminate | 0 |  |  | 0 | main | Kill Exile Riflemen |
| 137 | Exterminate | 0 |  |  | 0 | main | Kill Exile Saboteurs |
| 138 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 178 | Exterminate | 0 |  |  | 0 | main | Kill Agent Blackwatch |
| 1546 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 73 "FCON Demolitions" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 139 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid the Artillery Barrage |
| 140 | Exterminate | 0 |  |  | 0 | main | Kill Exile Rocket Troopers |
| 141 | Exterminate | 0 |  |  | 0 | main | Kill Exile Specialists |
| 142 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Bunker Buster and its Guardians: Destroy the Exile Bunker Buster and its Bomb Guardians |
| 168 | Exterminate | 0 |  |  | 0 | main | Kill "Dynamite" Dax |
| 1547 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 74 "Sparky's Rangers" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 143 | TimedWin | 1 |  |  | 0 | main, 45s limit | Avoid the Artillery Barrage |
| 144 | Exterminate | 0 |  |  | 0 | main | Kill Exile Riflemen |
| 145 | Exterminate | 0 |  |  | 0 | main | Kill Exile Snipers |
| 146 | Exterminate | 0 |  |  | 0 | main | Kill Exile Riflemen |
| 169 | Exterminate | 0 |  |  | 0 | main | Kill Sharpshooter Sparks |
| 1548 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 75 "FCON Commandos" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 147 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Assault Tank |
| 148 | Exterminate | 0 |  |  | 0 | main | Kill Exile Shocktroopers |
| 149 | Exterminate | 0 |  |  | 0 | main | Kill Exile Snipers |
| 150 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Bunker Buster and its Guardians: Destroy the Exile Bunker Buster and its Bomb Guardians |
| 170 | Exterminate | 0 |  |  | 0 | main | Kill Medic Springwell, Trooper Bashok, Elementalist Frostleaf, and Reaper Ludov: Defeat the FCON Commandos |
| 1549 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |
| 4471 | Exterminate | 0 |  |  | 0 | main | Kill Exile Saboteurs |

Public event 76 "FCON Special Forces" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 151 | Exterminate | 0 |  |  | 0 | main | Destroy the Exile Hellfire Tank |
| 152 | Exterminate | 0 |  |  | 0 | main | Kill Exile Saboteurs |
| 153 | Exterminate | 0 |  |  | 0 | main | Kill Exile Riflemen |
| 154 | TimedWin | 1 |  |  | 0 | main, 30s limit | Avoid Land Mines |
| 171 | Exterminate | 0 |  |  | 0 | main | Kill Evoker Peale |
| 1550 | Script | 4 |  |  | 0 | main | Survive Waves of Enemies |

Public event 78 "Regroup" (type 11, zone 29):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 173 | Script | 5 |  |  | 0 | main | Level up surviving Troopers and redeploy your forces: Redeploy your Troops |

Public event 83 "Cross the Bridge to Skywatch" (type 11, zone 29, parent event 174):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 182 | ParticipantsInTriggerVolume | 0 | TG2508: 23414 | WL15788 (5730.4, -869.0, -2536.5) | 0 | main | Cross the bridge to Skywatch |
| 221 | TimedWin | 0 | TG2508 | WL15788 (5730.4, -869.0, -2536.5) | 0 | main, 30s limit | Avoid the Artillery Barrage |

Public event 84 "Cross the Bridge to Skywatch" (type 11, zone 29, parent event 173):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 183 | ParticipantsInTriggerVolume | 0 | TG2508: 23414 | WL15788 (5730.4, -869.0, -2536.5) | 0 | main | Cross the bridge to Skywatch |
| 222 | TimedWin | 0 |  | WL15788 (5730.4, -869.0, -2536.5) | 0 | main, 30s limit | Avoid the Artillery Barrage |

Public event 90 "Debriefing" (type 11, zone 29):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 216 | TalkTo | 1 | TG6071 | WL16199 (5082.1, -905.6, -2373.0) | 0 | main | Report to $(creature=22266): Report to $(creature=22266) at the generator |
| 1513 | TalkTo | 1 | TG6070 | WL20717 (5172.0, -888.1, -2303.7) | 0 | main | Talk to $(creature=22276) |
| 2203 | TimedWin | 1 | TG6071 | WL16199 (5082.1, -905.6, -2373.0) | 0 | main, 34s limit | Listen to $(creature=22266) |

Public event 91 "Debriefing" (type 11, zone 29):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 217 | TalkTo | 1 | TG6071 | WL16199 (5082.1, -905.6, -2373.0) | 0 | main | Report to $(creature=22268): Report to $(creature=22268) at the generator |
| 1514 | TalkTo | 1 | TG6070 | WL20717 (5172.0, -888.1, -2303.7) | 0 | main | Talk to $(creature=22471) |
| 2202 | TimedWin | 1 | TG6071 | WL16199 (5082.1, -905.6, -2373.0) | 0 | main, 34s limit | Listen to $(creature=22268) |

Public event 173 "The Siege of Tempest Refuge" (type 14, zone 29):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 564 | Script | 5 |  |  | 0 | main | Defeat waves of Dominion attackers: Defend against the Dominion assault |
| 1701 | ResourcePool | 100 |  |  | 0 | main | Generator Structural Integrity: : Defend the generator against Dominion attacks |
| 1703 | TimedWin | 1 |  |  | 0 | main, 20s limit | Fall back to the Generator |
| 2204 | TimedWin | 1 |  |  | 0 | main, 25s limit | Hold out against the Assault |
| 5196 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the adventure: Guide the rookie through the adventure for extra rewards! |
| 5231 | Script | 1 |  |  | 0 | main |  |
| 5232 | Script | 1 |  |  | 0 | main |  |
| 5233 | Script | 1 |  |  | 0 | main |  |

Public event 174 "The Siege of Tempest Refuge" (type 14, zone 29):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 565 | Script | 5 |  |  | 0 | main | Defeat waves of Exile attackers: Defend against the Exile assault |
| 1702 | ResourcePool | 100 |  |  | 0 | main | Generator Structural Integrity: Defend the generator against Exile attackers |
| 1704 | TimedWin | 1 |  |  | 0 | main, 20s limit | Fall back to the Generator |
| 2205 | TimedWin | 1 |  |  | 0 | main, 25s limit | Hold out against the Assault |
| 5197 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the adventure: Guide the rookie through the adventure for extra rewards! |
| 5234 | Script | 1 |  |  | 0 | main |  |
| 5235 | Script | 1 |  |  | 0 | main |  |
| 5236 | Script | 1 |  |  | 0 | main |  |

Public event 204 "Position Your Troops" (type 11, zone 29):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 685 | Script | 5 |  |  | 0 | main | Deploy your Forces: Lead your Troopers to the positions you want them to defend |
| 1515 | ActivateTargetGroup | 5 | TG7703 |  | 0 | main | Command your Troops |

## Encounters

Bosses share kits across factions (reference, [ML]); HP from [ML]:

| Boss pair | HP / shield / IA | Abilities |
|---|---|---|
| Vizrek / Berog | 264k / 75k / 2 | ground fissure (large cross); Skull Splitter (leap to a small telegraph) |
| Aria / Peale | 153k / 105k / 2 | Sonic Scream (frontal cone); Deadly Acoustics (AoE around him) |
| Vermilius / Blazewood | 250k / none / 2 | fire bomb on a player; fire aura while chasing (client: Living Fireball, derived) |
| Moko / Alderblade | 212k / 39k / 2 | Face in the Crowd (clones); Shadow Darts; Shadow Quake (client spells, derived) |
| Razios / Blackwatch | 243k / 63k | Shadow Blink; Shadow Mines (tether) |
| Warbots | 264k / 51k / 2 | Exterminate (tracking laser, interrupt); Repulse Field |
| Assault / Defense Tank | 229k / none / 2 | Missile Swarm (client: "Tank Boss - Missile Swarm", derived); Pulse Burst; Shock Field; Assault Probes |
| Decimus / Sparks | 265k / 71k / 2 | field in front, blink stun, circles |
| Jaeger Guard / FCON Commandos | ~98k each / 28k | commando group mimicking player classes |
| Vortec / Dax | - | not documented |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Shadow Darts | 29242 | TD4195 (cone 8l 30deg) |  | dmg magic 1 | `Shadow Darts - Galeras Adventure - Esper Boss [W]` | derived |
| Dominion Disguise - Tank Boss | 29255 |   |  |  | `Dominion Disguise - Tank Boss -  Galeras Adventure` | derived |
| Dominion Disguise - A-Team Boss 4 | 29258 |   |  |  | `Dominion Disguise -  A-team Boss 4 -  Galeras Adventure` | derived |
| Dominion Disguise - A-Team Boss 3 | 29259 |   |  |  | `Dominion Disguise - A-team Boss 3 -  Galeras Adventure` | derived |
| Dominion Disguise - A-Team Boss 2 | 29260 |   |  |  | `Dominion Disguise -  A-team Boss 2 -  Galeras Adventure` | derived |
| Dominion Disguise - A-Team Boss 1 | 29261 |   |  |  | `Dominion Disguise - A-team Boss 1 -  Galeras Adventure` | derived |
| Dominion Disguise - Spellslinger Boss | 29262 |   |  |  | `Dominion Disguise - Spellslinger Boss -  Galeras Adventure` | derived |
| Dominion Disguise - Engineer Boss | 29263 |   |  |  | `Dominion Disguise - Engineer Boss -  Galeras Adventure` | derived |
| Dominion Disguise - Stalker Boss | 29264 |   |  |  | `Dominion Disguise - Stalker Boss -  Galeras Adventure` | derived |
| Dominion Disguise - Berserker Boss | 29265 |   |  |  | `Dominion Disguise - Berserker Boss -  Galeras Adventure` | derived |
| Dominion Disguise - Elementalist Boss | 29268 |   |  |  | `Dominion Disguise - Elementalist Boss -  Galeras Adventure` | derived |
| Dominion Disguise - Esper Boss | 29269 |   |  |  | `Dominion Disguise - Esper Boss -  Galeras Adventure` | derived |
| Dominion Disguise - Sonic Boss | 29279 |   |  |  | `Dominion Disguise - Sonic Boss -  Galeras Adventure` | derived |
| Dominion Disguise - Warbot | 29280 |   |  |  | `Dominion Disguise - Warbot -  Galeras Adventure` | derived |
| Living Fireball | 29286 | TD4001 (circle r7) | cast 2s | dmg magic 1, ->s29287, npc delay 1000ms | `Living Fireball - Galeras Adventure - Elementalist Boss [W]` | derived |
| Living Fireball | 29287 |   |  | dmg magic 0.6 | `Living Fireball - Proxy -Galeras Adventure - Elementalist Boss [O]` | derived |
| Flame Shield | 29288 | TD4013 (circle r5) | cast 1s, chan 8s, cd 11s | ->s29294, MoveSpeed=0.7 | `Flame Shield - Galeras Adventure - Elementalist Boss` | derived |
| Flame Shield | 29294 |   | chan 8s | dmg magic 0.1 | `Flame Shield (proxy) - Galeras Adventure - Elementalist Boss [O]` | derived |
| Face in the Crowd | 29317 |   | cast 1s | ->s29324, ->s29322, ->s44447 | `Face in the Crowd (Base) - Galeras Adventure - Esper Boss` | derived |
| Face in the Crowd | 29322 |   |  | summon c22289 | `Face in the Crowd - Dominion Adds - Galeras Adventure - Esper Boss` | derived |
| Face in the Crowd | 29324 |   |  | summon c22288 | `Face in the Crowd - Exile Adds - Galeras Adventure - Esper Boss` | derived |
| Pity Punt | 29361 | TD3967 (cone 4l 30deg) | cast 0.75s | dmg magic 0.75/0.4, forced move, Knockdown 0.9s | `ATeam Boss 2 - Pity Punt - Galeras Adventure [W]` | derived |
| Tossing out the Heals | 29377 |   |  | summon c22314, ->s29410 | `ATeam Boss 1 - Tossing out the Heals - Galeras Adventure` | derived |
| Stay Frosty | 29403 | TD1371 (circle r10) | cast 1.5s, cd 5s | dmg magic 0.38, Knockdown 3s | `ATeam Boss 3 - Stay Frosty - Galeras Adventure [W]` | derived |
| One on the House | 29408 | TD2339 (circle r5) | chan 20s | dmg magic 0.2 | `ATeam Boss 4 - One on the House - Galeras Adventure [W]` | derived |
| Tossing out the Heals | 29410 |   |  |  | `ATeam Boss 1 - Tossing out the Heals (Proxy) - Galeras Adventure` | derived |
| Medpack Heal | 29423 |   |  | despawn, heal | `ATeam Boss 1 - Medpack Heal - Galeras Adventure` | derived |
| Sonic Scream | 29428 | TD3998 (cone 15l 30deg) | chan 3s | dmg tech 0.65, forced move, Knockdown 1s | `Sonic Scream - Sonic Boss - Galeras Adventure [W]` | derived |
| Shadow Darts | 29479 |   |  | dmg magic 1.25 | `Shadow Darts (Non-Combat) - Galeras Adventure - Esper Boss [O]` | derived |
| Quick Shot | 29481 |   |  | dmg tech 0.28, dmg phys 1 | `Quick Shot - Galeras Adventure - Spellslinger Boss [O]` | derived |
| One on the House | 29538 | TD2474 (circle r7) | chan 20s | dmg magic 0.6 | `ATeam Boss 4 - One on the House - Damage - Galeras Adventure` | derived |
| Deadly Acoustics | 29548 | TD3851+5 (circle r2; ring 3-5; ring 6-8; ring 9-11; ring 12-14; circle r14) | cast 1.75s, chan 8s | dmg tech 2.4, forced move | `Deadly Acoustics - Galeras Adventure - Sonic Boss [M]` | derived |
| Ice Bolt | 32439 |   |  | dmg magic 0.45 | `ATeam Boss 3 - Ice Bolt - Galeras Adventure [W]` | derived |
| Deadly Echo | 44081 | TD3860+5 (circle r2; ring 3-5; ring 6-8; ring 9-11; ring 12-14; circle r14) | chan 8s | dmg tech 0.25, Root 1s | `Deadly Acoustics - Deadly Echo - Galeras Adventure - Sonic Boss [O]` | derived |
| Face in the Crowd | 44447 |   |  | PositionSwitch | `Face in the Crowd (AE) - Galeras Adventure - Esper Boss` | derived |
| Shadow Quake | 44486 |   | cast 1.1s | ->s44487, ->s44488 | `Shadow Quake (Base) - Galeras Adventure - Esper Boss` | derived |
| Shadow Quake | 44487 |   |  |  | `Shadow Quake (Camera Shake) - Galeras Adventure - Esper Boss` | derived |
| Shadow Quake | 44488 |   |  | ->s44489 | `Shadow Quake (Find Player) - Galeras Adventure - Esper Boss` | derived |
| Shadow Quake | 44489 | TD4017 (circle r5) |  | ->s44490 | `Shadow Quake (Telegraph) - Galeras Adventure - Esper Boss` | derived |
| Shadow Quake | 44490 | TD2335 (circle r5) |  | dmg magic 1, Disorient 8s | `Shadow Quake (Damage) - Galeras Adventure - Esper Boss [W]` | derived |
| Ground Fissure | 44513 | TD936+13 (square 3w x 3l; square 4w x 3l x6; square 3w x 4l x6; cross 2.5w x 32l) | cast 2s | dmg phys 2.7, Knockdown 2s, forced move, npc delay 1000ms | `Ground Fissure - Berserker Boss - Galeras Adventure [M]` | derived |
| Shadow Blink | 44531 |   | cast 2s | ->s44532 | `Shadow Blink (Base) - Stalker Boss - Galeras Adventure` | derived |
| Shadow Blink | 44532 |   |  | dmg phys 3, forced move, Snare 8s | `Shadow Blink (Teleport) - Stalker Boss - Galeras Adventure` | derived |
| Shadow Blink | 44534 |   |  | Taunt 8s | `Shadow Blink (Taunt) - Stalker Boss - Galeras Adventure` | derived |
| Shadow Mine | 44541 |   | cast 4s | Tether 8s | `Shadow Mine - Stalker Boss - Galeras Adventure` | derived |
| Shadow Blast | 44544 | TD2444 (circle r8) | cast 6s | dmg tech 0.6, despawn | `Shadow Blast - Shadow Mine Explosion - Stalker Boss - Galeras Adventure [O]` | derived |
| Galeras Adventure Boss Health Buff | 44936 |   |  | prop7=1.35, prop42=1.15, prop7=1.25 | `Galeras Adventure Boss Health Buff - Galeras Adventure` | derived |
| Pulse Burst | 46109 | TD347 (circle r20) | cast 2.5s | dmg tech 2.5, forced move, Knockdown 2s | `Tank Boss - Pulse Burst - Galeras Adventure [M]` | derived |
| Shock Field | 46110 | TD354+1 (rect 3w x 30l x2) | cast 1.5s | dmg tech DoT 0.3, ->s35032, ->s39496, forced move, npc delay 2500ms | `Tank Boss - Shock Field - Galeras Adventure [O]` | derived |
| Missile Swarm | 46111 |   | cast 2.733s, cd 7s | ->s35670, ->s35671, ->s35672, ->s35673, ->s35674, ->s35675 | `Tank Boss - Missile Swarm - Galeras Adventure` | derived |
| Overcharge | 52778 |   | cast 1.5s, cd 24s |  | `Overcharge (Base) - Engineer Boss - GalerasAdv` | derived |
| Overcharged | 52779 |   |  | AssaultRating=8 | `Overcharged (Exile Turret) - Engineer Boss - GalerasAdv` | derived |
| Lost in the Mob | 52784 |   |  | PositionSwitch | `Lost in the Mob (Single Target) - Galeras Adventure - Esper Boss` | derived |
| Overcharged | 52793 |   |  | AssaultRating=8 | `Overcharged (Dominion Turret) - Engineer Boss - GalerasAdv` | derived |
| Assault Probe Search | 52809 |   | cd 12s |  | `Assault Probe Search - GalerasAdv - Tank Boss` | derived |
| Assault Probe Release | 52810 |   |  | proc | `Assault Probe Release - GalerasAdv - Tank Boss` | derived |
| Assault Probe Detonation | 52811 | TD7328 (circle r4) | cast 2s, cd 2s | dmg tech 1, Blind 4s, despawn | `Assault Probe Detonation - GalerasAdv - Tank Boss [W]` | derived |
| The Big One | 52830 |   | cast 8s, cd 30s | dmg phys 0.15, forced move, ->s52838, Disable 1s, prop163=0.01 | `The Big One - Berserker Boss - Galeras Adventure Veteran [O]` | derived |
| The Big One | 52838 | TD2203 (circle r30) |  | forced move, MoveSpeed=0.4 | `The Big One Proxy - Berserker Boss - Galeras Adventure Veteran` | derived |
| Sound Tunnel | 52847 | TD7329 (square 4w x 2l) | chan 10s | ->s52850, forced move | `Sound Tunnel (Base) - GalerasAdv - Sonic Boss` | derived |
| Sound Tunnel | 52850 | TD7330 (square 4w x 2l) | chan 10s | dmg tech 2, forced move | `Sound Tunnel (Proxy) - GalerasAdv - Sonic Boss [M]` | derived |
| Sound Blast | 52851 | TD7328 (circle r4) | cast 2s, chan 10s | ->s52871 | `Sound Blast (Base) - GalerasAdv - Sonic Boss` | derived |
| Sound Blast | 52871 | TD7328 (circle r4) | chan 10s | dmg tech 4, forced move, despawn | `Sound Blast (Proxy) - GalerasAdv - Sonic Boss [S]` | derived |
| Signal Repeater | 52872 |   |  |  | `Signal Repeater - GalerasAdv - Sonic Boss` | derived |
| Living Fireball | 52891 | TD2572+1 (circle r60; circle r7) | cast 2s | dmg magic 1, npc delay 1000ms | `Living Fireball - Galeras Adventure - VETERAN - Elementalist Boss [W]` | derived |
| Living Fireball | 52892 |   |  | ->s29286, ->s52891 | `Living Fireball - Base - Galeras Adventure - Elementalist Boss` | derived |
| Bomb Threat | 52989 |   | cast 1s, cd 10s | ->s52991, ->s52992, ->s52993, npc delay 1500ms | `Bomb Threat - Warbot Boss - Galeras Adventure Veteran` | derived |
| Bomb Threat | 52991 | TD7392 (circle r2) | chan 5s | ->s52995 | `Bomb Threat 1 - Warbot Boss - Galeras Adventure Veteran` | derived |
| Bomb Threat | 52992 | TD7392 (circle r2) | chan 5s | ->s52995 | `Bomb Threat 2 - Warbot Boss - Galeras Adventure Veteran` | derived |
| Bomb Threat | 52993 | TD7392 (circle r2) | chan 5s | ->s52995 | `Bomb Threat 3 - Warbot Boss - Galeras Adventure Veteran` | derived |
| Bomb Threat | 52995 | TD7392 (circle r2) |  | dmg magic 1.5, summon c21736 | `Bomb Threat Landmines - Warbot Boss - Galeras Adventure Veteran [M]` | derived |
| Beam | 53336 |   |  | dmg tech 1, npc delay 1000ms | `Veteran - Warbot Boss - Galeras Adventure [AA]` | derived |
| Beam | 53337 |   |  | dmg tech 1.25, npc delay 1000ms | `Veteran - Warbot Boss - Galeras Adventure [AA]` | derived |
| Shadow Darts | 53338 | TD13960 (cone 15l 30deg) |  | dmg magic 1 | `Veteran - Esper Boss - Galeras Adventure [AA]` | derived |
| Shadow Darts | 53339 |   |  | dmg magic 1.25 | `Veteran - Esper Boss - Galeras Adventure [AA]` | derived |
| Arcane Bolt | 53340 |   |  | dmg magic 1 | `Veteran - Elementalist Boss - Galeras Adventure [AA]` | derived |
| Arcane Bolt | 53341 |   |  | dmg magic 1.25 | `Veteran - Elementalist Boss - Galeras Adventure [AA]` | derived |
| Slice | 53342 |   |  | dmg phys 1 | `Veteran - Berserker Boss - Galeras Adventure [AA]` | derived |
| Slash | 53343 |   |  | dmg phys 1 | `Veteran - Berserker Boss - Galeras Adventure [AA]` | derived |
| Slice | 53344 |   |  | dmg phys 1 | `Veteran - Stalker Boss - Galeras Adventure [AA]` | derived |
| Dice | 53345 |   |  | dmg phys 1 | `Veteran - Stalker Boss - Galeras Adventure [AA]` | derived |
| Wrench Strike | 53346 |   |  | dmg phys 1 | `Veteran - Engineer Boss - Galeras Adventure [AA]` | derived |
| Wrench Strike | 53347 |   |  | dmg phys 1 | `Veteran - Engineer Boss - Galeras Adventure [AA]` | derived |
| Blast | 53348 |   |  | dmg magic 0.5, dmg tech 0.7 | `Veteran - Spellslinger Boss - Galeras Adventure [AA]` | derived |
| Blast | 53349 |   |  | dmg magic 0.5, dmg tech 0.7 | `Veteran - Spellslinger Boss - Galeras Adventure [AA]` | derived |
| Perfect Aim | 53351 |   |  | dmg tech 0.35 | `Veteran - A-Team Boss 1 - Galeras Adventure [AA]` | derived |
| Strike | 53352 |   |  | dmg phys 0.35 | `Veteran - A-team Boss 2 - Galeras Adventure [AA]` | derived |
| Strike | 53353 |   |  | dmg phys 0.35 | `Veteran - A-team Boss 2 - Galeras Adventure [AA]` | derived |
| Arcane Bolt | 53354 |   |  | dmg magic 0.35 | `Veteran - A-team Boss 3 - Galeras Adventure [AA]` | derived |
| Arcane Bolt | 53355 |   |  | dmg magic 1.25 | `Veteran - A-team Boss 3 - Galeras Adventure [AA]` | derived |
| Slice | 53356 |   |  | dmg phys 0.35 | `Veteran - A-team Boss 4 - Galeras Adventure [AA]` | derived |
| Dice | 53357 |   |  | dmg phys 0.35 | `Veteran - A-team Boss 4 - Galeras Adventure [AA]` | derived |
| Zap | 53358 |   |  | dmg tech 1 | `Veteran - Sonic Boss - Galeras Adventure [AA]` | derived |
| Jolt | 53359 |   |  | dmg tech 1 | `Veteran - Sonic Boss - Galeras Adventure [AA]` | derived |
| Beam | 53364 |   |  | dmg tech 1, npc delay 1000ms | `Normal - Warbot Boss - Galeras Adventure [AA]` | derived |
| Beam | 53365 |   |  | dmg tech 1.25, npc delay 1000ms | `Normal - Warbot Boss - Galeras Adventure [AA]` | derived |
| Shadow Darts | 53366 | TD13960 (cone 15l 30deg) |  | dmg magic 1.2 | `Normal - Esper Boss - Galeras Adventure [AA]` | derived |
| Shadow Darts | 53367 |   |  | dmg magic 1.25 | `Normal - Esper Boss - Galeras Adventure [AA]` | derived |
| Arcane Bolt | 53368 |   |  | dmg magic 1 | `Normal - Elementalist Boss - Galeras Adventure [AA]` | derived |
| Arcane Bolt | 53369 |   |  | dmg magic 1.25 | `Normal - Elementalist Boss - Galeras Adventure [AA]` | derived |
| Slice | 53370 |   |  | dmg phys 1.4 | `Normal - Berserker Boss - Galeras Adventure [AA]` | derived |
| Slash | 53371 |   |  | dmg phys 1.4 | `Normal - Berserker Boss - Galeras Adventure [AA]` | derived |
| Slice | 53372 |   |  | dmg phys 1 | `Normal - Stalker Boss - Galeras Adventure [AA]` | derived |
| Dice | 53373 |   |  | dmg phys 1 | `Normal - Stalker Boss - Galeras Adventure [AA]` | derived |
| Wrench Strike | 53374 |   |  | dmg phys 1 | `Normal - Engineer Boss - Galeras Adventure [AA]` | derived |
| Wrench Strike | 53375 |   |  | dmg phys 1 | `Normal - Engineer Boss - Galeras Adventure [AA]` | derived |
| Blast | 53376 |   |  | dmg magic 0.28, dmg tech 0.75 | `Normal - Spellslinger Boss - Galeras Adventure [AA]` | derived |
| Blast | 53377 |   |  | dmg magic 0.28, dmg tech 0.75 | `Normal - Spellslinger Boss - Galeras Adventure [AA]` | derived |
| Perfect Aim | 53378 |   |  | dmg tech 0.35 | `Normal - A-Team Boss 1 - Galeras Adventure [AA]` | derived |
| Strike | 53379 |   |  | dmg phys 0.35 | `Normal - A-team Boss 2 - Galeras Adventure [AA]` | derived |
| Strike | 53380 |   |  | dmg phys 0.35 | `Normal - A-team Boss 2 - Galeras Adventure [AA]` | derived |
| Arcane Bolt | 53381 |   |  | dmg magic 0.35 | `Normal - A-team Boss 3 - Galeras Adventure [AA]` | derived |
| Arcane Bolt | 53382 |   |  | dmg magic 1.25 | `Normal - A-team Boss 3 - Galeras Adventure [AA]` | derived |
| Slice | 53383 |   |  | dmg phys 0.35 | `Normal - A-team Boss 4 - Galeras Adventure [AA]` | derived |
| Dice | 53384 |   |  | dmg phys 0.35 | `Normal - A-team Boss 4 - Galeras Adventure [AA]` | derived |
| Zap | 53385 |   |  | dmg tech 1 | `Normal - Sonic Boss - Galeras Adventure [AA]` | derived |
| Jolt | 53386 |   |  | dmg tech 1 | `Normal - Sonic Boss - Galeras Adventure` | derived |
| Shadow Darts | 65823 | TD4195 (cone 8l 30deg) |  | dmg magic 1 | `Shadow Darts (at) - Galeras Adventure - Esper Boss [W]` | derived |
| Living Fireball | 65829 | TD4001 (circle r7) | cast 2s | dmg magic 1, ->s69125, npc delay 1000ms | `Living Fireball (at) - Galeras Adventure - Elementalist Boss [W]` | derived |
| Flame Shield | 65830 | TD4013 (circle r5) | cast 1s, chan 8s, cd 11s | ->s69126, MoveSpeed=0.7 | `Flame Shield (at) - Galeras Adventure - Elementalist Boss` | derived |
| Face in the Crowd | 65831 |   | cast 1s | ->s69128, ->s69127, ->s69270 | `Face in the Crowd (at) (Base) - Galeras Adventure - Esper Boss` | derived |
| Pity Punt | 65832 | TD3967 (cone 4l 30deg) | cast 0.75s | dmg magic 0.75/0.4, forced move, Knockdown 0.9s | `ATeam Boss 2 (at) - Pity Punt - Galeras Adventure [M]` | derived |
| Tossing out the Heals | 65833 |   |  | summon c22314, ->s69129 | `ATeam Boss 1 - (at) Tossing out the Heals - Galeras Adventure` | derived |
| Stay Frosty | 65834 | TD1371 (circle r10) | cast 1.5s, cd 5s | dmg magic 0.38, Knockdown 3s | `ATeam Boss 3 (at) - Stay Frosty - Galeras Adventure [W]` | derived |
| One on the House | 65835 | TD2339 (circle r5) | chan 20s | dmg magic 0.2 | `ATeam Boss 4 - (at) One on the House - Galeras Adventure [W]` | derived |
| Sonic Scream | 65838 | TD3998 (cone 15l 30deg) | chan 3s | dmg tech 0.5, forced move, Knockdown 1s | `Sonic Scream (at) - Sonic Boss - Galeras Adventure [W]` | derived |
| Deadly Acoustics | 65844 | TD3851+5 (circle r2; ring 3-5; ring 6-8; ring 9-11; ring 12-14; circle r14) | cast 1.75s, chan 8s | dmg tech 3, forced move | `Deadly Acoustics (at) - Galeras Adventure - Sonic Boss [S]` | derived |
| Pulse Burst | 66246 | TD347 (circle r20) | cast 2.5s | dmg tech 2.5, forced move, Knockdown 2s | `Tank Boss - Pulse Burst - Galeras Adventure` | derived |
| Shock Field | 66247 | TD354+1 (rect 3w x 30l x2) | cast 1.5s | dmg tech DoT 0.25, ->s69162, ->s69235, forced move, npc delay 2500ms | `Tank Boss - Shock Field - Galeras Adventure` | derived |
| Missile Swarm | 66248 |   | cast 2.733s, cd 7s | ->s69167, ->s69168, ->s69169, ->s69170, ->s69171, ->s69172 | `Tank Boss - Missile Swarm - Galeras Adventure` | derived |
| Overcharge | 66295 |   | cast 2s, cd 24s | AssaultRating=8 | `Overcharge (Base) - Engineer Boss - GalerasAdv` | derived |
| Assault Probe Detonation | 66297 | TD7328 (circle r4) | cast 2s, cd 2s | dmg tech 1, Blind 4s, despawn | `Assault Probe Detonation - GalerasAdv - Tank Boss` | derived |
| The Big One | 66298 |   | cast 8s, cd 15s | dmg phys 0.15, forced move, ->s69311, Disable 1s, prop163=0.01 | `The Big One - Berserker Boss - Galeras Adventure Veteran` | derived |
| Living Fireball | 66299 | TD2572+1 (circle r60; circle r7) | cast 2s | dmg magic 1, npc delay 1000ms | `Living Fireball - Galeras Adventure - VETERAN - Elementalist Boss` | derived |
| Bomb Threat | 66301 |   | cast 1s, cd 10s | ->s69312, ->s69313, ->s69314, npc delay 1500ms | `Bomb Threat - Warbot Boss - Galeras Adventure Veteran` | derived |
| Beam | 66305 |   |  | dmg tech 1, npc delay 1000ms | `Veteran - Warbot Boss - Galeras Adventure` | derived |
| Shadow Darts | 66307 | TD4195 (cone 8l 30deg) |  | dmg magic 1 | `Veteran - Esper Boss - Galeras Adventure` | derived |
| Arcane Bolt | 66309 |   |  | dmg magic 1 | `Veteran - Elementalist Boss - Galeras Adventure` | derived |
| Slice | 66311 |   |  | dmg phys 1 | `Veteran - Berserker Boss - Galeras Adventure` | derived |
| Slash | 66312 |   |  | dmg phys 1 | `Veteran - Berserker Boss - Galeras Adventure` | derived |
| Slice | 66313 |   |  | dmg phys 1 | `Veteran - Stalker Boss - Galeras Adventure` | derived |
| Dice | 66314 |   |  | dmg phys 1 | `Veteran - Stalker Boss - Galeras Adventure` | derived |
| Wrench Strike | 66315 |   |  | dmg phys 1 | `Veteran - Engineer Boss - Galeras Adventure` | derived |
| Wrench Strike | 66316 |   |  | dmg phys 1 | `Veteran - Engineer Boss - Galeras Adventure` | derived |
| Blast | 66317 |   |  | dmg magic 0.5, dmg tech 1 | `Veteran - Spellslinger Boss - Galeras Adventure` | derived |
| Blast | 66318 |   |  | dmg magic 0.5, dmg tech 1 | `Veteran - Spellslinger Boss - Galeras Adventure` | derived |
| Perfect Aim | 66319 |   |  | dmg tech 0.35 | `Veteran - A-Team Boss 1 - Galeras Adventure` | derived |
| Strike | 66320 |   |  | dmg phys 0.35 | `Veteran - A-team Boss 2 - Galeras Adventure` | derived |
| Strike | 66321 |   |  | dmg phys 0.35 | `Veteran - A-team Boss 2 - Galeras Adventure` | derived |
| Arcane Bolt | 66322 |   |  | dmg magic 0.35 | `Veteran - A-team Boss 3 - Galeras Adventure` | derived |
| Slice | 66324 |   |  | dmg phys 0.35 | `Veteran - A-team Boss 4 - Galeras Adventure` | derived |
| Dice | 66325 |   |  | dmg phys 0.35 | `Veteran - A-team Boss 4 - Galeras Adventure` | derived |
| Zap | 66326 |   |  | dmg tech 1 | `Veteran - Sonic Boss - Galeras Adventure` | derived |
| Jolt | 66327 |   |  | dmg tech 1 | `Veteran - Sonic Boss - Galeras Adventure` | derived |
| Beam | 66328 |   |  | dmg tech 1, npc delay 1000ms | `Normal - Warbot Boss - Galeras Adventure` | derived |
| Shadow Darts | 66330 | TD9416 (cone 8l 30deg) |  | dmg magic 1 | `Normal - Esper Boss - Galeras Adventure` | derived |
| Arcane Bolt | 66332 |   |  | dmg magic 1 | `Normal - Elementalist Boss - Galeras Adventure` | derived |
| Slice | 66334 |   |  | dmg phys 1 | `Normal - Berserker Boss - Galeras Adventure` | derived |
| Slash | 66335 |   |  | dmg phys 1 | `Normal - Berserker Boss - Galeras Adventure` | derived |
| Slice | 66336 |   |  | dmg phys 1 | `Normal - Stalker Boss - Galeras Adventure` | derived |
| Dice | 66337 |   |  | dmg phys 1 | `Normal - Stalker Boss - Galeras Adventure` | derived |
| Wrench Strike | 66338 |   |  | dmg phys 0.4 | `Normal - Engineer Boss - Galeras Adventure` | derived |
| Wrench Strike | 66339 |   |  | dmg phys 0.5 | `Normal - Engineer Boss - Galeras Adventure` | derived |
| Blast | 66340 |   |  | dmg magic 0.28, dmg tech 0.55 | `Normal - Spellslinger Boss - Galeras Adventure` | derived |
| Blast | 66341 |   |  | dmg magic 0.28, dmg tech 0.55 | `Normal - Spellslinger Boss - Galeras Adventure` | derived |
| Perfect Aim | 66342 |   |  | dmg tech 0.35 | `Normal - A-Team Boss 1 - Galeras Adventure` | derived |
| Strike | 66343 |   |  | dmg phys 0.35 | `Normal - A-team Boss 2 - Galeras Adventure` | derived |
| Strike | 66344 |   |  | dmg phys 0.35 | `Normal - A-team Boss 2 - Galeras Adventure` | derived |
| Arcane Bolt | 66345 |   |  | dmg magic 0.35 | `Normal - A-team Boss 3 - Galeras Adventure` | derived |
| Slice | 66347 |   |  | dmg phys 0.35 | `Normal - A-team Boss 4 - Galeras Adventure` | derived |
| Dice | 66348 |   |  | dmg phys 0.35 | `Normal - A-team Boss 4 - Galeras Adventure` | derived |
| Zap | 66349 |   |  | dmg tech 1 | `Normal - Sonic Boss - Galeras Adventure` | derived |
| Jolt | 66350 |   |  | dmg tech 1 | `Normal - Sonic Boss - Galeras Adventure` | derived |
| Living Fireball | 69125 |   |  | dmg magic 0.4 | `Living Fireball - Proxy -Galeras Adventure - Elementalist Boss` | derived |
| Flame Shield | 69126 |   | chan 8s | dmg magic 0.08 | `Flame Shield - Galeras Adventure - Elementalist Boss` | derived |
| Face in the Crowd | 69127 |   |  | summon c22289 | `Face in the Crowd - Dominion Adds - Galeras Adventure - Esper Boss` | derived |
| Face in the Crowd | 69128 |   |  | summon c22288 | `Face in the Crowd - Exile Adds - Galeras Adventure - Esper Boss` | derived |
| Tossing out the Heals | 69129 |   |  |  | `ATeam Boss 1 - Tossing out the Heals (Proxy) - Galeras Adventure` | derived |
| Face in the Crowd | 69270 |   |  | PositionSwitch | `Face in the Crowd (AE) - Galeras Adventure - Esper Boss` | derived |
| Shadow Quake | 69271 |   |  |  | `Shadow Quake (Camera Shake) - Galeras Adventure - Esper Boss` | derived |
| Shadow Quake | 69272 |   |  | ->s44489 | `Shadow Quake (Find Player) - Galeras Adventure - Esper Boss` | derived |
| Shadow Quake | 69273 | TD4017 (circle r5) |  | ->s44490 | `Shadow Quake (Telegraph) - Galeras Adventure - Esper Boss` | derived |
| Shadow Quake | 69274 | TD2335 (circle r5) |  | dmg magic 0.4, Disorient 8s | `Shadow Quake (Damage) - Galeras Adventure - Esper Boss` | derived |
| The Big One | 69311 | TD2203 (circle r30) |  | forced move, MoveSpeed=0.4 | `The Big One Proxy - Berserker Boss - Galeras Adventure Veteran` | derived |
| Bomb Threat | 69312 | TD7392 (circle r2) | chan 5s | ->s52995 | `Bomb Threat 1 - Warbot Boss - Galeras Adventure Veteran` | derived |
| Bomb Threat | 69313 | TD7392 (circle r2) | chan 5s | ->s52995 | `Bomb Threat 2 - Warbot Boss - Galeras Adventure Veteran` | derived |
| Bomb Threat | 69314 | TD7392 (circle r2) | chan 5s | ->s52995 | `Bomb Threat 3 - Warbot Boss - Galeras Adventure Veteran` | derived |
| Bomb Threat | 69315 | TD7392 (circle r2) |  | dmg magic 1.5, summon c21736 | `Bomb Threat Landmines - Warbot Boss - Galeras Adventure Veteran` | derived |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Weary | 44645 |   |  | ->s53269, ->s53261 | `Galeras Adventure - Morale - Weary (Base)` | derived |
| Haggard | 44657 |   |  | ->s53270, ->s53262 | `Galeras Adventure - Morale - Haggard (Base)` | derived |
| Exhausted | 44667 |   |  | ->s53271, ->s53263 | `Galeras Adventure - Morale - Exhausted (Base)` | derived |
| Combat Fatigue | 44992 |   |  | Stun 8s | `Galeras Adventure - Combat Fatigue - Rez Limiter - T1` | derived |
| Combat Fatigue | 44993 |   |  | Stun 16s | `Galeras Adventure - Combat Fatigue - Rez Limiter - T2` | derived |
| Combat Fatigue | 44994 |   |  | Stun 24s | `Galeras Adventure - Combat Fatigue - Rez Limiter - T3` | derived |
| Exhaust Blast | 45823 | TD4593+7 (circle r4; ring 4-7; ring 7-10; ring 10-13; ring 13-16; ring 16-19; ring 19-22; circle r22) | cast 0.75s, chan 8s, cd 8s | dmg tech 2, forced move | `Assault Tank - Exhaust Blast - Galeras Adventure [M]` | derived |
| Weary | 53261 |   |  | prop138=0.9, prop139=0.9, prop140=0.9, DmgDealtPhys=0.9, DmgDealtTech=0.9, DmgDealtMagic=0.9, prop162=0.9, prop39=0.6, prop16=0.6 | `Galeras Adventure - Morale - Weary (Veteran)` | derived |
| Haggard | 53262 |   |  | prop138=0.8, prop139=0.8, prop140=0.8, DmgDealtPhys=0.8, DmgDealtTech=0.8, DmgDealtMagic=0.8, prop162=0.8, prop39=0.4, prop16=0.4 | `Galeras Adventure - Morale - Haggard (Veteran)` | derived |
| Exhausted | 53263 |   |  | prop138=0.7, prop139=0.7, prop140=0.7, DmgDealtPhys=0.7, DmgDealtTech=0.7, DmgDealtMagic=0.7, prop162=0.7, prop39=0.2, prop16=0.2 | `Galeras Adventure - Morale - Exhausted (Veteran)` | derived |
| Weary | 53269 |   |  | prop138=0.95, prop139=0.95, prop140=0.95, DmgDealtPhys=0.95, DmgDealtTech=0.95, DmgDealtMagic=0.95, prop162=0.95, prop39=0.8, prop16=0.8 | `Galeras Adventure - Morale - Weary (Normal)` | derived |
| Haggard | 53270 |   |  | prop138=0.9, prop139=0.9, prop140=0.9, DmgDealtPhys=0.9, DmgDealtTech=0.9, DmgDealtMagic=0.9, prop162=0.9, prop39=0.7, prop16=0.7 | `Galeras Adventure - Morale - Haggard (Normal)` | derived |
| Exhausted | 53271 |   |  | prop138=0.85, prop139=0.85, prop140=0.85, DmgDealtPhys=0.85, DmgDealtTech=0.85, DmgDealtMagic=0.85, prop162=0.85, prop39=0.6, prop16=0.6 | `Galeras Adventure - Morale - Exhausted (Normal)` | derived |
| Second Wind | 63704 |   |  | heal, prop107=1.3, prop108=1.3 | `Second Wind - Galeras Adventure - Combat Fatigue - Rez Limiter - T1` | derived |
| Second Wind | 63706 |   |  | heal, prop107=1.6, prop108=1.6 | `Second Wind - Galeras Adventure - Combat Fatigue - Rez Limiter - T2` | derived |
| Second Wind | 63707 |   |  | heal, prop107=1.9, prop108=1.9 | `Second Wind - Galeras Adventure - Combat Fatigue - Rez Limiter - T3` | derived |

## Trash

Attackers (reference, [ML], [GS]): Shocktroopers, Riflemen, Rocket Troopers
(22-48k; Mortar Barrage on a player); Saboteurs (~24k, stealthed, disable turrets
and plant bombs on the generator; defusable); Specialists (66k, blind); Snipers
(25k, knockdown); Assault Tanks (109k, rush the generator); Hellfire Tanks (109k,
Hellfire Probes, Bomb Guardians); Bunker Busters (300k, slow; destroy the
generator on arrival). Creature ids are in the table below (tag "Galeras Adventure").

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Rocket Launcher Equipped | 29104 |   |  |  | `Rocket Launcher Equipped - Galeras Adventure` | derived |
| Rocket Launcher Equipped | 29115 |   |  |  | `Rocket Launcher Equipped - Galeras Adventure` | derived |
| Barricade Buster Rocket | 29145 |   | cast 3s | dmg phys 0.1 | `Barricade Buster Rocket - Galeras Adventure - Rocket Trooper [O]` | derived |
| Dominion Disguise - Rocket Trooper | 29251 |   |  |  | `Dominion Disguise - Rocket Trooper -  Galeras Adventure` | derived |
| Shock Trooper Training | 34336 |   |  |  | `L3 Melee Minion Training - Shock Trooper - Galeras Adventure` | derived |
| Tempest Refuge Shock Troop | 34379 |   | cast 1s | prop41=2.5, proc, prop176=1.5, ->s52942, prop42=1.6 | `L3 Melee Minion Training - Shock Troop Exile - Galeras Adventure` | derived |
| Tempest Refuge Shock Troop | 34391 |   | cast 1s | prop41=2, proc, prop176=1.5, ->s52942, prop42=1.6 | `L3 Melee Minion Training - Shock Troop Dominion - Galeras Adventure` | derived |
| Commanding Troops | 43992 |   |  |  | `Minion Training - Commanding Troops - Galeras Adventure` | derived |
| Whirlwind | 44016 | TD3835 (circle r6) | cast 1.9s | dmg phys 1/1/1/1, npc delay 1000ms | `Whirlwind - Galeras Adventure - Minion - Shock Troop [M]` | derived |
| Demoralizing Leap | 44020 | TD3841 (circle r2) | cast 2.5s | dmg phys 2.5, forced move, Knockdown 1.5s, AssaultRating=0.8, SupportRating=0.8 | `Demoralizing Leap - Galeras Adventure - Minion - Shock Troop [M]` | derived |
| Technical Soldier Boost | 44644 | TD2397 (circle r25) |  | AssaultRating=1.1 | `Technical Soldier Boost - Aura(Self) - Galeras Adventure - Minion Auras` | derived |
| Melee Soldier Boost | 44651 | TD2397 (circle r25) |  | prop41=1.2, prop178=0.8 | `Melee Soldier Boost - Aura(Self) - Galeras Adventure - Minion Auras` | derived |
| Ranged Soldier Boost | 44659 | TD2397 (circle r25) |  | prop102=1.1, prop127=1.1 | `Ranged Soldier Boost - Aura(Self) - Galeras Adventure - Minion Auras` | derived |
| Defended Assault | 44668 |   |  | AssaultRating=3 | `Minion Training - Defended Assault - Galeras Adventure - Exile - Tempest Refuge Shock Troop` | derived |
| Remove Defended Assault | 44669 |   |  |  | `Minion Training - Remove Defended Assault - Galeras Adventure - Exile - Tempest Refuge Shock Troop` | derived |
| Technical Soldier Boost | 52939 | TD2397 (circle r25) |  | AssaultRating=1.2 | `Technical Soldier Boost - Aura(Self) - Lvl 2 - Galeras Adventure - Minion Auras` | derived |
| Melee Soldier Boost | 52942 | TD2397 (circle r25) |  | prop41=1.4, prop178=0.6 | `Melee Soldier Boost - Aura(Self) - Lvl 2 - Galeras Adventure - Minion Auras` | derived |
| Ranged Soldier Boost | 52948 | TD2397 (circle r25) |  | prop102=1.2, prop127=1.2 | `Ranged Soldier Boost - Aura(Self) - Lvl 2 - Galeras Adventure - Minion Auras` | derived |
| Demoralizing Leap | 66204 | TD3841 (circle r2) | cast 2.5s | dmg phys 2.5, forced move, Knockdown 1.5s, AssaultRating=0.8, SupportRating=0.8 | `Demoralizing Leap - Galeras Adventure - Minion - Shock Troop [M]` | derived |

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 21544 | Exile Warbot | `Exile Warbot - Warbot Boss - Galeras Adventure` | 30-50 | Group Prime | 21 (Tank) | 171 |
| 21545 | Esper Alderblade | `Esper Alderblade - Esper Boss - Galeras Adventure` | 30-50 | Group Prime | 13 (RangedDPS) | 171 |
| 21546 | Elementalist Blazewood | `Elementalist Blazewood - Elementalist Boss - Galeras Adventure` | 30-50 | Group Prime | 14 (RangedDPS) | 171 |
| 21547 | FCON Defense Tank | `FCON Defense Tank - Galeras Adventure - Tank Boss - Literally a tank` | 30-50 | Group Prime | 20 (Tank) | 171 |
| 21549 | Sergeant Berog | `Sergeant Berog - Berserker Boss - Galeras Adventure` | 30-50 | Group Prime | 21 (Tank) | 171 |
| 21550 | Agent Blackwatch | `Agent Blackwatch - Stalker Boss - Galeras Adventure` | 30-50 | Group Prime | 11 (MeleeDPS) | 171 |
| 21551 | "Dynamite" Dax | `"Dynamite" Dax - Engineer Boss - Galeras Adventure` | 30-50 | Group Prime | 11 (MeleeDPS) | 171 |
| 21552 | Sharpshooter Sparks | `Spellslinger Boss - Galeras Adventure` | 30-50 | Group Prime | 13 (RangedDPS) | 171 |
| 21557 | Evoker Peale | `Evoker Peale - GalerasAdv - Sonic Boss` | 30-50 | Group Prime | 7 (DefensiveHealer) | 171 |
| 22166 | Esper Moko | `Esper Moko - Galeras Adventure - Dominion` | 30 | Group Prime | 5 (OffensiveHealer) | 171 |
| 22167 | Elementalist Vermilius | `Elementalist Boss - Galeras Adventure - Dominion` | 30 | Group Prime | 5 (OffensiveHealer) | 171 |
| 22168 | Corporal Vizrek | `Berserker Boss - Galeras Adventure - Dominion` | 30 | Group Prime | 20 (Tank) | 171 |
| 22169 | Agent Razios | `Agent Razios - Stalker Boss - Galeras Adventure - Dominion` | 30 | Group Prime | 10 (MeleeDPS) | 171 |
| 22170 | Chief Engineer Vortec | `Chief Engineer Boss - Galeras Adventure - Dominion` | 30 | Group Prime | 13 (RangedDPS) | 171 |
| 22171 | Marksman Decimus | `Spellslinger Boss - Galeras Adventure - Dominion` | 30 | Group Prime | 13 (RangedDPS) | 171 |
| 22176 | Siren Aria | `Siren Aria - Dominion - GalerasAdv - Sonic Boss` | 30 | Group Prime | 5 (OffensiveHealer) | 171 |
| 22199 | Legion Assault Tank | `Legion Assault Tank - Galeras Adventure - Tank Boss - Literally a tank - Dominion` | 30 | Group Prime | 20 (Tank) | 171 |
| 22244 | Advanced Warbot | `Warbot Boss - Galeras Adventure - Disguise - Dominion` | 30 | Group Prime | 14 (RangedDPS) | 171 |
| 22288 | Esper Alderblade | `Esper Alderblade (Projection) - Galeras Adventure - Esper Boss - Exile` | 30-50 | Group Prime | 13 (RangedDPS) | 171 |
| 22289 | Esper Moko | `Esper Moko (Projection) - Galeras Adventure - Esper Boss - Dominion` | 30-50 | Group Prime | 13 (RangedDPS) | 170 |
| 51576 | Exile Warbot | `Exile Warbot - VETERAN - Warbot Boss - Galeras Adventure` | 50 | Group Prime | 21 (Tank) | 171 |
| 51577 | Esper Alderblade | `Esper Alderblade - VETERAN - Esper Boss - Galeras Adventure` | 50 | Group Prime | 13 (RangedDPS) | 171 |
| 51578 | Elementalist Blazewood | `Elementalist Blazewood - VETERAN - Elementalist Boss - Galeras Adventure` | 50 | Group Prime | 14 (RangedDPS) | 171 |
| 51579 | FCON Defense Tank | `FCON Defense Tank - VETERAN - Galeras Adventure - Tank Boss - Literally a tank` | 50 | Group Prime | 20 (Tank) | 171 |
| 51580 | Sergeant Berog | `Sergeant Berog - VETERAN - Berserker Boss - Galeras Adventure` | 50 | Group Prime | 21 (Tank) | 171 |
| 51582 | Agent Blackwatch | `Agent Blackwatch - VETERAN - Stalker Boss - Galeras Adventure` | 50 | Group Prime | 11 (MeleeDPS) | 171 |
| 51583 | "Dynamite" Dax | `"Dynamite" Dax - VETERAN - Engineer Boss - Galeras Adventure` | 50 | Group Prime | 13 (RangedDPS) | 171 |
| 51584 | Sharpshooter Sparks | `Spellslinger Boss - VETERAN - Galeras Adventure` | 50 | Group Prime | 13 (RangedDPS) | 171 |
| 51590 | Evoker Peale | `Evoker Peale - VETERAN - GalerasAdv - Sonic Boss` | 50 | Group Prime | 7 (DefensiveHealer) | 171 |
| 51591 | Esper Alderblade | `Esper Alderblade (Projection) - VETERAN - Galeras Adventure - Esper Boss - Exile` | 50 | Group Prime | 13 (RangedDPS) | 171 |
| 51592 | Esper Moko | `Esper Moko (Projection) - VETERAN - Galeras Adventure - Esper Boss - Dominion` | 50 | Group Prime | 13 (RangedDPS) | 170 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 21553 | Medic Springwell | `Medic Springwell - A-team Boss 1 - Galeras Adventure` | 30-50 | Group Superior | 13 (RangedDPS) | 171 |
| 21554 | Trooper Bashok | `Trooper Bashok - A-team Boss 2 - Galeras Adventure` | 30-50 | Group Superior | 21 (Tank) | 171 |
| 21555 | Elementalist Frostleaf | `Elementalist Frostleaf - A-team Boss 3 - Galeras Adventure` | 30-50 | Group Superior | 13 (RangedDPS) | 171 |
| 21556 | Reaper Ludov | `Reaper Ludov - A-team Boss 4 - Galeras Adventure` | 30-50 | Group Superior | 11 (MeleeDPS) | 171 |
| 51586 | Medic Springwell | `Medic Springwell - VETERAN - A-team Boss 1 - Galeras Adventure` | 50 | Group Superior | 13 (RangedDPS) | 171 |
| 51587 | Trooper Bashok | `Trooper Bashok - VETERAN - A-team Boss 2 - Galeras Adventure` | 50 | Group Superior | 21 (Tank) | 171 |
| 51588 | Elementalist Frostleaf | `Elementalist Frostleaf - VETERAN - A-team Boss 3 - Galeras Adventure` | 50 | Group Superior | 13 (RangedDPS) | 171 |
| 51589 | Reaper Ludov | `Reaper Ludov - VETERAN - A-team Boss 4 - Galeras Adventure` | 50 | Group Superior | 11 (MeleeDPS) | 171 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 21284 | Exile Rifleman{p:Exile Riflemen} | `Exile Rifleman - Big Gun - Galeras Adventure - Human M` | 30-50 | Group Minion | 14 (RangedDPS) | 171 |
| 21286 | Exile Enforcer | `Exile Enforcer - Beefy Tank - Galeras Adventure - Mechari M / Granok M` | 30-50 | Group Grunt | 21 (Tank) | 171 |
| 21287 | Exile Sniper | `Exile Sniper - Big Guns - Galeras Adventure - Human F` | 30-50 | Group Grunt | 14 (RangedDPS) | 171 |
| 21292 | Exile Saboteur | `Exile Saboteur - Esper - Galeras Adventure - Aurin / Chua` | 30-50 | Group Grunt | 13 (RangedDPS) | 1177 |
| 21478 | Exile Shocktrooper | `Exile Shocktrooper - Beefy Tank - Galeras Adventure - Mechari M / Granok M` | 30-50 | Group Grunt | 21 (Tank) | 171 |
| 21499 | Exile Rocket Trooper | `Exile Rocket Trooper - Heavy Gun - Galeras Adventure - Mechari M / Granok M` | 30-50 | Group Grunt | 13 (RangedDPS) | 171 |
| 21512 | Exile Specialist | `Exile Specialist - Melee DPS - Galeras Adventure - Mordesh / Draken` | 30-50 | Group Grunt | 10 (MeleeDPS) | 171 |
| 22172 | Physician Astius | `A-team Boss 1 - Galeras Adventure - Dominion` | 30 | Group Grunt | 13 (RangedDPS) | 171 |
| 22173 | Bruiser Shuni | `A-team Boss 2 - Galeras Adventure - Dominion` | 30 | Group Grunt | 20 (Tank) | 171 |
| 22174 | Bloodshaman Vakaza | `A-team Boss 3 - Galeras Adventure - Dominion` | 30 | Group Grunt | 5 (OffensiveHealer) | 171 |
| 22175 | Saboteur Arminex | `A-team Boss 4 - Galeras Adventure - Dominion` | 30 | Group Grunt | 10 (MeleeDPS) | 171 |
| 22206 | Dominion Specialist | `Dominion Specialist - Melee DPS - Galeras Adventure - Mordesh / Draken` | 30-50 | Group Grunt | 10 (MeleeDPS) | 171 |
| 22402 | Sparks | `Lynix - Summoned DPS Bot - Galeras Adventure` | 30-50 | Group Grunt | 26 () | 219 |
| 22403 | Hack | `Uniks - Summoned DPS Bot - Galeras Adventure` | 30-50 | Group Grunt | 20 (Tank) | 219 |
| 22725 | Tank Guardian | `Exile Tank Guardian - Galeras Adventure` | 30-50 | Group Fodder | 20 (Tank) | 171 |
| 22726 | Tank Guardian | `Dominion Tank Guardian - Galeras Adventure` | 30-50 | Group Fodder | 20 (Tank) | 170 |
| 51532 | Exile Rifleman{p:Exile Riflemen} | `Exile Rifleman - Big Gun - VETERAN - Galeras Adventure - Human M` | 50 | Group Minion | 14 (RangedDPS) | 171 |
| 51533 | Exile Enforcer | `Exile Enforcer - Beefy Tank - VETERAN - Galeras Adventure - Mechari M / Granok M` | 50 | Group Minion | 21 (Tank) | 171 |
| 51534 | Exile Sniper | `Exile Sniper - Big Guns - VETERAN - Galeras Adventure - Human F` | 50 | Group Minion | 14 (RangedDPS) | 171 |
| 51535 | Exile Saboteur | `Exile Saboteur - Esper - VETERAN - Galeras Adventure - Aurin / Chua` | 50 | Group Minion | 13 (RangedDPS) | 1177 |
| 51536 | Exile Shocktrooper | `Exile Shocktrooper - Beefy Tank - VETERAN - Galeras Adventure - Mechari M / Granok M` | 50 | Group Minion | 21 (Tank) | 171 |
| 51539 | Exile Rocket Trooper | `Exile Rocket Trooper - VETERAN - Heavy Gun - Galeras Adventure - Mechari M / Granok M` | 50 | Group Minion | 13 (RangedDPS) | 171 |
| 51540 | Exile Specialist | `Exile Specialist - Melee DPS - VETERAN - Galeras Adventure - Mordesh / Draken` | 50 | Group Grunt | 10 (MeleeDPS) | 171 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 20732 | Control Panel | `Control Panel - Laser Barricade - Galeras Adventure` | 30 |  | 29 (Townie) | 219 |
| 21407 | Target Yeti | `Target Yeti - Galeras Adventure Test` | 1 | Challenger | 30 (Guard) | 196 |
| 21495 | Exile Attack Ship | `Exile Attack Ship - Galeras Adventure` | 30 | Group Grunt | 29 (Townie) | 171 |
| 21496 | Exile Assault Tank | `Exile Assault Tank - Galeras Adventure` | 30-50 | Group Superior | 29 (Townie) | 171 |
| 21497 | Exile Hellfire Tank | `Exile Hellfire Tank - Galeras Adventure` | 30-50 | Group Superior | 29 (Townie) | 171 |
| 21568 | Exile Bunker Buster | `Exile Bunker Buster - Galeras Adventure` | 30-50 | Group Challenger | 29 (Townie) | 171 |
| 21578 | Laser Barricade | `Dominion Laser Barricade - Galeras Adventure` | 30-50 | Group Minion | 29 (Townie) | 219 |
| 21579 | Laser Barricade | `Dominion Laser Barricade  - Galeras Adventure` | 30-50 |  | 29 (Townie) | 219 |
| 21587 | Dominion Laser Knockback Unit | `Dominion Laser Knockback Unit - Galeras Adventure` | 30-50 | Minion | 29 (Townie) | 219 |
| 21633 | Defense Turret | `Dominion Laser Defense Turret - Galeras Adventure` | 30-50 | Group Fodder | 29 (Townie) | 170 |
| 21642 | Generator | `Generator - Galeras Adventure` | 30-50 | Group Grunt | 29 (Townie) | 219 |
| 21726 | Armored Division | `Artillery Strike - Galeras Adventure` | 30-50 | Fodder | 29 (Townie) | 218 |
| 21732 | Dominion Attack Ship | `Dominion Attack Ship - Galeras Adventure - DY` | 60 | Minion | 29 (Townie) | 170 |
| 21733 | Exile Attack Ship | `Exile Attack Ship - Galeras Adventure - DY` | 60 | Minion | 29 (Townie) | 170 |
| 21735 | Mine Bomb | `Mine Bomb - Galeras Adventure` | 30-50 | Minion | 29 (Townie) | 218 |
| 21736 | Land Mine | `Landmine - Galeras Adventure` | 30-50 | Fodder | 29 (Townie) | 1019 |
| 21846 | Laser Barricade | `Dominion Laser Barricade - LONG - Galeras Adventure` | 30 | Group Minion | 29 (Townie) | 219 |
| 21848 | Laser Barricade | `Dominion Laser Barricade - Long - Galeras Adventure` | 30 |  | 29 (Townie) | 219 |
| 21849 | Laser Barricade | `Dominion Laser Barricade- V LONG - Galeras Adventure` | 30 | Group Minion | 29 (Townie) | 219 |
| 21850 | Laser Barricade | `Dominion Laser Barricade- V Long - Galeras Adventure` | 30 |  | 29 (Townie) | 219 |
| 21932 | Rocket Launcher | `Rocket Launcher - Galeras Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 21940 | Rocket Launcher | `Rocket Launcher - Galeras Adventure` | 1 |  | 29 (Townie) | 219 |
| 22062 | Dominion Laser Target | `Dominion Laser Target - Galeras Adventure` | 30-50 | Group Grunt | 29 (Townie) | 219 |
| 22105 | Saboteur's Explosive Charge | `Saboteur's Explosive Charge - Galeras Adventure` | 30-50 | Group Grunt | 29 (Townie) | 219 |
| 22161 | Dominion Enforcer | `Dominion Enforcer - Beefy Tank - Galeras Adventure - Mechari M / Granok M` | 30-50 | Minion | 20 (Tank) | 171 |
| 22162 | Dominion Saboteur | `Dominion Saboteur - Esper - Galeras Adventure - Aurin / Chua` | 30-50 | Challenger | 5 (OffensiveHealer) | 171 |
| 22163 | Dominion Attack Ship | `Dominion Attack Ship - Galeras Adventure` | 30 | Group Grunt | 29 (Townie) | 171 |
| 22197 | Dominion Assault Tank | `Dominion Assault Tank - Galeras Adventure` | 30-50 | Group Grunt | 29 (Townie) | 171 |
| 22198 | Dominion Hellfire Tank | `Dominion Hellfire Tank - Galeras Adventure` | 30 | Group Grunt | 29 (Townie) | 171 |
| 22202 | Dominion Rifleman{p:Dominion Riflemen} | `Dominion Rifleman - Big Gun - Galeras Adventure - Human M` | 30 | Minion | 14 (RangedDPS) | 171 |
| 22203 | Dominion Sniper | `Dominion Sniper - Big Guns - Galeras Adventure - Human F` | 30 | Minion | 14 (RangedDPS) | 171 |
| 22204 | Dominion Shocktrooper | `Dominion Shocktrooper - Beefy Tank - Galeras Adventure - Mechari M / Granok M` | 30 | Challenger | 20 (Tank) | 171 |
| 22205 | Dominion Rocket Trooper | `Dominion Rocket Trooper - Heavy Gun - Galeras Adventure - Mechari M / Granok M` | 30 | Challenger | 14 (RangedDPS) | 171 |
| 22231 | Exile Bomb Guardian | `Exile Bomb Guardian - Beefy Tank - Galeras Adventure - Mechari M / Granok M` | 30-50 | Challenger | 20 (Tank) | 171 |
| 22247 | Dominion Bomb Guardian | `Dominion Bomb Guardian - Beefy Tank - Galeras Adventure - Mechari M / Granok M` | 30 | Minion | 20 (Tank) | 171 |
| 22253 | Dominion Bunker Buster | `Dominion Bunker Buster - Galeras Adventure` | 30 | Group Challenger | 29 (Townie) | 171 |
| 22266 | Commander Kriton | `Commander Kriton - Galeras Adventure - Flavor` | 30-50 | Challenger | 25 (Townie) | 219 |
| 22268 | Colonel Audax | `Colonel Audax - Galeras Adventure - Flavor` | 30-50 | Challenger | 25 (Townie) | 219 |
| 22276 | Kit Brinny | `Kit Brinny - Galeras Adventure - Flavor (Intro)` | 30-50 | Challenger | 13 (RangedDPS) | 219 |
| 22278 | Matthias Black | `Matthias Black - Galeras Adventure - Flavor` | 30-50 | Minion | 20 (Tank) | 219 |
| 22279 | Daniel Bronson | `Daniel Bronson - Galeras Adventure - Flavor` | 30-50 | Minion | 14 (RangedDPS) | 219 |
| 22307 | Dominion Cruiser | `Dominion Cruiser - Galeras Adventure - Escape Stage` | 1 | Minion | 29 (Townie) | 218 |
| 22314 | Combat Med Kit | `A-Team Medical Kit -Galeras Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 22331 | Dominion Ship Gun | `Dominion Ship Gun - Galeras Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 22360 | Exile Cruiser | `Exile Cruiser - Galeras Adventure - Escape Stage` | 1 | Fodder | 29 (Townie) | 218 |
| 22361 | Exile Ship Gun | `Exile Ship Gun - Galeras Adventure` | 1 | Minion | 29 (Townie) | 219 |
| 22391 | Molotov | `Molotov Unit - Galeras Adventure` | 30 |  | 29 (Townie) | 219 |
| 22433 | Lane Attack Indicator | `Lane Attack Indicator- Galeras Adventure` | 30 | Minion | 29 (Townie) | 219 |
| 22441 | Lane Attack Indicator 2 | `Lane Attack Indicator 2 - Galeras Adventure` | 30 | Minion | 29 (Townie) | 219 |
| 22471 | Lieutenant Feraakh | `Lieutenant Feraakh - Galeras Adventure - Flavor` | 30-50 | Challenger | 25 (Townie) | 219 |
| 22472 | Inventor Migo | `Inventor Migo - Galeras Adventure - Flavor` | 30-50 | Minion | 25 (Townie) | 219 |
| 22473 | Inventor Mogi | `Inventor Mogi - Galeras Adventure - Flavor` | 30-50 | Challenger | 25 (Townie) | 219 |
| 22475 | Commander Kriton | `Commander Kriton - Galeras Adventure - Flavor` | 30 | Challenger | 25 (Townie) | 219 |
| 22723 | Shadow Blink Unit | `Shadow Blink Unit - Galeras Adventure` | 30 |  | 29 (Townie) | 219 |
| 22736 | Gather Point | `Gather Point - Galeras Adventure - Initial Gather` | 55 |  | 29 (Townie) | 219 |
| 22738 | Gather Point | `Gather Point - Galeras Adventure - Bridge Fallback Gather` | 55 |  | 29 (Townie) | 219 |
| 22741 | Dead Dominion Rifleman | `Dead Dominion Rifleman - Flavor - Galeras Adventure - Human M` | 30 |  | 14 (RangedDPS) | 219 |
| 22742 | Dead Dominion Sniper | `Dead Dominion Sniper - Big Guns - Galeras Adventure - Human F` | 30 |  | 29 (Townie) | 219 |
| 22743 | Dead Dominion Shocktrooper | `Dead Dominion Shocktrooper - Flavor - Galeras Adventure - Mechari M / Granok M` | 30 |  | 20 (Tank) | 219 |
| 22744 | Dead Dominion Rocket Trooper | `Dead Dominion Rocket Trooper - Flavor - Galeras Adventure - Mechari M / Granok M` | 30 |  | 14 (RangedDPS) | 219 |
| 22745 | Dead Dominion Specialist | `Dead Dominion Specialist - Flavor - Galeras Adventure - Mordesh / Draken` | 30 |  | 10 (MeleeDPS) | 219 |
| 22746 | Dead Exile Rifleman | `Dead Exile Rifleman - Flavor - Galeras Adventure - Human M` | 30 |  | 14 (RangedDPS) | 219 |
| 22747 | Dead Exile Enforcer | `Dead Exile Enforcer - Flavor - Galeras Adventure - Mechari M / Granok M` | 30 |  | 20 (Tank) | 219 |
| 22748 | Dead Exile Sniper | `Dead Exile Sniper - Flavor - Galeras Adventure - Human F` | 30 |  | 14 (RangedDPS) | 219 |
| 22749 | Dead Exile Saboteur | `Dead Exile Saboteur - Flavor - Galeras Adventure - Aurin / Chua` | 30 |  | 10 (MeleeDPS) | 219 |
| 22750 | Dead Exile Shocktrooper | `Dead Exile Shocktrooper - Flavor - Galeras Adventure - Mechari M / Granok M` | 30 |  | 20 (Tank) | 219 |
| 23192 | Eldan Barricade Platform | `Eldan Barricade Platform  - Galeras Adventure` | 30 |  | 29 (Townie) | 219 |
| 23414 | Vindball | `Vindball - Ball` | 1 | Minion | 25 (Townie) | 1049 |
| 23590 | Artillery Strike | `Artillery Strike - Galeras Adventure` | 30-50 | Challenger | 29 (Townie) | 218 |
| 30711 | Engineer's Turret | `Engineer's Turret - Dominion - Galeras Adventure` | 30-50 | Grunt | 14 (RangedDPS) | 170 |
| 30713 | Rally Point | `Rally Point - Galeras Adventure - Exile` | 1 |  | 29 (Townie) | 219 |
| 30714 | Rally Point | `Rally Point - Galeras Adventure - Dominion` | 1 |  | 29 (Townie) | 219 |
| 30718 | Engineer's Turret | `Engineer's Turret - Exile - Galeras Adventure` | 30-50 | Grunt | 14 (RangedDPS) | 171 |
| 30725 | Tempest Refuge Grunt | `Tempest Refuge Grunt - Galeras Adventure - Exile Minion - Human M` | 30-50 | Grunt | 21 (Tank) | 171 |
| 30738 | Tempest Refuge Grunt | `Tempest Refuge Grunt - Galeras Adventure - Dominion Minion - Human M` | 30 | Grunt | 21 (Tank) | 170 |
| 30746 | Defense Turret | `Exile Laser Defense Turret - Galeras Adventure` | 30-50 | Group Fodder | 29 (Townie) | 171 |
| 34753 | Artillery Strike | `Artillery Strike - Galeras Adventure - Small Artillery` | 30-50 | Fodder | 29 (Townie) | 218 |
| 45589 | Shadow Mine | `Shadow Mine - Stalker Boss - Galeras Adventure` | 30-50 | Fodder | 11 (MeleeDPS) | 1019 |
| 45886 | Exile Assault Tank | `Exile Assault Tank (Dead) - Galeras Adventure` | 30-50 | Fodder | 29 (Townie) | 171 |
| 45887 | Dominion Assault Tank | `Dominion Assault Tank (Dead) - Galeras Adventure` | 30-50 | Fodder | 29 (Townie) | 171 |
| 45995 | Tempest Refuge Grunt | `Tempest Refuge Grunt - Galeras Adventure - Exile Minion - Human F` | 30-50 | Grunt | 21 (Tank) | 171 |
| 45997 | Tempest Refuge Grunt | `Tempest Refuge Grunt - Galeras Adventure - Dominion Minion - Human F` | 30 | Grunt | 21 (Tank) | 170 |
| 47087 | Thayd Trooper | `Thayd Trooper - Galeras Adventure - Ending Vignette` | 30-50 | Grunt | 21 (Tank) | 171 |
| 47093 | Crimson Slaughterer | `Crimson Slaughterer - Galeras Adventure - Ending Vignette` | 35-50 | Challenger | 11 (MeleeDPS) | 170 |
| 47109 | Munitioneer Ranix | `Munitioneer Ranix Ranix - Galeras Adventure - Ending Vignette` | 30-50 |  | 11 (MeleeDPS) | 170 |
| 47163 | Exile Hellfire Probe | `Exile Hellfire Probe - Galeras Adventure - Hellfire Tank` | 30-50 | Minion | 10 (MeleeDPS) | 171 |
| 47164 | Dominion Hellfire Probe | `Dominion Hellfire Probe - Galeras Adventure - Hellfire Tank` | 30-50 | Minion | 10 (MeleeDPS) | 170 |
| 47170 | Hellfire Flame | `Hellfire Flame - Galeras Adventure - Hellfire Tank` | 30-50 | Fodder | 29 (Townie) | 218 |
| 51537 | Exile Assault Tank | `Exile Assault Tank - VETERAN - Galeras Adventure` | 50 | Group Superior | 29 (Townie) | 171 |
| 51538 | Exile Hellfire Tank | `Exile Hellfire Tank - VETERAN - Galeras Adventure` | 50 | Group Superior | 29 (Townie) | 171 |
| 51541 | Exile Bunker Buster | `Exile Bunker Buster - VETERAN - Galeras Adventure` | 50 | Group Challenger | 29 (Townie) | 171 |
| 51542 | Exile Bomb Guardian | `Exile Bomb Guardian - VETERAN - Beefy Tank - Galeras Adventure - Mechari M / Granok M` | 50 | Challenger | 20 (Tank) | 171 |
| 51543 | Tempest Refuge Grunt | `Tempest Refuge Grunt - VETERAN - Galeras Adventure - Exile Minion - Human M` | 50 | Grunt | 21 (Tank) | 171 |
| 51544 | Tempest Refuge Grunt | `Tempest Refuge Grunt - VETERAN - Galeras Adventure - Dominion Minion - Human M` | 50 | Grunt | 21 (Tank) | 170 |
| 51545 | Instance Portal | `Instance Portal - Galeras Adventure` | 1 | Fodder | 29 (Townie) | 219 |
| 51594 | Tempest Refuge Grunt | `Tempest Refuge Grunt - VETERAN - Galeras Adventure - Exile Minion - Human F` | 50 | Grunt | 21 (Tank) | 171 |
| 51595 | Tempest Refuge Grunt | `Tempest Refuge Grunt - VETERAN - Galeras Adventure - Dominion Minion - Human F` | 50 | Grunt | 21 (Tank) | 170 |
| 51655 | Lightning Bolt | `Lightning Bolt - Galeras Adventure - Spellslinger Boss` | 50 | Group Prime | 29 (Townie) | 219 |
| 51717 | Exile Assault Probe | `Exile Assault Probe - GalerasAdv - Tank Boss` | 50 | Minion | 10 (MeleeDPS) | 171 |
| 51718 | Dominion Assault Probe | `Dominion Assault Probe - GalerasAdv - Tank Boss` | 50 | Minion | 10 (MeleeDPS) | 170 |
| 51719 | Sonic Tunneller | `Sonic Tunneller (Exile) - GalerasAdv - Sonic Boss` | 50 | Grunt | 10 (MeleeDPS) | 171 |
| 51731 | Sonic Tunneller | `Sonic Tunneller (Dominion) - GalerasAdv - Sonic Boss` | 50 | Grunt | 10 (MeleeDPS) | 170 |
| 51744 | Shadow Cage | `Shadow Cage - Stalker Boss - Galeras Adventure Veteran` | 50 | Minion | 27 (Townie) | 218 |
| 51748 | Shadow Trap | `Shadow Cage Target - Stalker Boss - Galeras Adventure Veteran` | 50 | Minion | 27 (Townie) | 218 |

## Rewards and medals

- Gold: first generator above 90%; silver above 1%; bronze: completion (reference,
  [ML], [GS]); veteran gold >95% per https://forum.lowyat.net/topic/3279102 (not
  confirmed).
- Later loot change: a random item from the final boss's table, gold gets 3 bonus
  rolls (reference via search snippet,
  https://mein-mmo.de/en/wildstar-thinks-olympic-gold-is-not-everything,12716).
  Achievement category 85 (derived).
- On the server a round won on veteran gives the group two or three of the adventure's own items,
  the medal one to three more, and bosses give no gear (`docs/design/designed-values.md`, "Loot").

## Implementation status (2026-10-13)

Built to **Level 2** (`docs/research/2026-10-13-siege-of-tempest-refuge.md`; client test #295, leftovers #296-#298; data and generator:
`siege-of-tempest-refuge.json`, `tools/research/siege.py`; the choices: `docs/design/designed-values.md`, "The Siege of Tempest Refuge").

**What the tables settled that this document had as open questions (derived).** The anchors give the geography: the generator (WorldLocation2 16199 and
QuestDirectionEntry 3690), **a second generator at Skywatch** (QuestDirectionEntry 3691, which the guides' "first generator" implies), three groups of three
anchors in "Western Siege" (4122) and two in "Eastern Siege" (4127), five anchors beside each generator (44031-44035, 44036-44040), the start at Kit Brinny's
place (49783). The creature table gives the troopers' tree (Spell4 34372-34395: Vanguard, Commando, Grenadier, then Engineer or Shock Troop, Sniper or
Demolitionist, Pyro or Medic), the Rally Points (30713 / 30714: the flags), the turrets, the generator, the Saboteur's charge. The divisions' objectives are in the
order of their ids: four waves (two of them 30 s "Avoid" windows in most divisions) and the boss.

| Part | Level | What stops it there |
|---|---|---|
| Entry (`!instance enter 1233`, Sim Core 51593 in Whitevale), start at Kit Brinny's place, no lockout | 1 | the start is an anchor beside the intro NPC (guess) |
| The adventure (the side, Position Your Troops, five rounds, the regroup, the finale, the debriefing, the bridge and the second generator, medals) | 2 | lanes, flags and wave sizes are our reading of the anchors and the guides (guess) |
| The defence (troopers and their classes, turrets, tanks, saboteurs and bombs, Bunker Busters, integrity, morale, fatigue) | 2 | every number is a guess (#297) |
| The 26 bosses with the kits of their archived pages and the client's spells | 2 | cadences and thresholds are guesses; position switch, tether and overcharge not built (#296) |
| Trash (22 attacker kits, helpers, mines) | 2 | cadences are guesses |
| Medals | 2 | gold above 90 percent (veteran 95), silver while the first generator stands, bronze: three held objectives (guess that 5231-5233 are the medals) |
| Loot (group boss tier; veteran gear from stages) | 1 | no dungeon tables exist in the client; Catalog data is #217 |
| Veteran | 2 | health from the archived veteran pages; the Dominion units have no veteran rows |

Not built (labelled in the data, filed): the position switch of Face in the Crowd, the Shadow Mine's tether, the Overcharge boost, no resurrection during boss
fights (#296); the ending vignette (Creature2 47087, 47093, 47109, Friendly Fire 45737), the rookie challenge (5196 / 5197), achievements (category 85), the
Signal Repeater, whether being hit fails an "Avoid" window (#297).

## Open questions

1. Flag positions, entrance lanes and the generator position: the generator is settled (16199); the entrances and flags are the anchors used as described above (#297).
2. Wave compositions per division and timers between waves: the objectives give the kinds; sizes and lanes are designed (#297).
3. Turret mechanics and the trooper upgrade tree costs: the tree is the training spells'; costs are none (a level-up is free once per regroup) (#297).
4. The guides' boss health (264k, 153k, ...) is lower than the archived Drop 5 pages' (422k, 244k, ...): the pages are used.

## Appendix: other derived abilities


#### Other adventure spells

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Artillery Strike | 29023 | TD11536 (circle r10) | cast 2s, chan 4.337s | dmg phys 0.35, forced move, despawn | `Artillery Strike - Galeras Adventure ` | derived |
| Attack Ship Gun Blast - Port | 29091 | TD3813 (circle r7) | chan 3s, cd 3s | dmg phys 0 | `Attack Ship Gun Blast - Port - Galeras Adventure Testing` | derived |
| Attack Ship Gun Blast - Starboard | 29092 | TD3813 (circle r7) | chan 3s, cd 3s | dmg phys 0 | `Attack Ship Gun Blast - Starboard - Galeras Adventure Testing` | derived |
| Barricade Burn | 29184 |   | cast 5s, chan 10s | dmg magic 0.01 | `Barricade Burn - Galeras Adventure - Flame Tank [O]` | derived |
| Grenade Throw | 29193 |   |  | dmg phys 1.5 | `Grenade Throw - Galeras Adventure - Grenadier - Non-Combat [O]` | derived |
| Galeras Adventure - Sky 1 | 29208 |   |  |  | `Galeras Adventure - Sky 1` | derived |
| Galeras Adventure - Sky 2 | 29209 |   |  |  | `Galeras Adventure - Sky 2` | derived |
| Galeras Adventure - Sky 3 | 29210 |   |  |  | `Galeras Adventure - Sky 3` | derived |
| Diffuse Bomb | 29217 |   | cast 4s | despawn, Stun | `Diffuse Bomb - Galeras Adventure - Saboteurs` | derived |
| Time Bomb | 29218 | TD9135 (circle r15) | cast 10s | dmg phys 0/0.5, despawn | `Time Bomb - Galeras Adventure - Saboteurs` | derived |
| Saboteur's Cloak | 29232 |   |  |  | `Saboteur's Cloak - Galeras Adventure - Saboteurs` | derived |
| Set Up the Bomb | 29237 |   | cast 8s | summon c22105 | `Set Up the Bomb - Galeras Adventure - Saboteurs` | derived |
| Saboteur Stab | 29238 |   | cd 10s | dmg phys DoT 0.2, Silence 8s | `Saboteur Stab - Galeras Adventure - Saboteurs` | derived |
| Main Gun Blast - Proxy | 29245 |   |  | ->s29246 | `FX-281098 Galeras Adventure - Main Gun Blast Proxy` | derived |
| Main Gun Blast - Damage | 29246 |   | chan 3s | dmg phys 0 | `FX-281098 Galeras Adventure - Main Gun Blast Damage` | derived |
| Battering Ram Bomb | 29248 |   | cd 3s | dmg phys 0.3/0.35 | `Battering Ram Bomb - Galeras Adventure` | derived |
| Dominion Disguise - Enforcer | 29249 |   |  |  | `Dominion Disguise -  Enforcer -  Galeras Adventure` | derived |
| Dominion Disguise - Specialist | 29250 |   |  |  | `Dominion Disguise - Specialist -  Galeras Adventure` | derived |
| Dominion Disguise - Shocktrooper | 29252 |   |  |  | `Dominion Disguise - Shocktrooper -  Galeras Adventure` | derived |
| Dominion Disguise - Sniper | 29253 |   |  |  | `Dominion Disguise - Sniper -  Galeras Adventure` | derived |
| Dominion Disguise - Rifleman | 29254 |   |  |  | `Dominion Disguise - Rifleman -  Galeras Adventure` | derived |
| Dominion Disguise - Hellfire Tank | 29256 |   |  |  | `Dominion Disguise - Hellfire Tank -  Galeras Adventure` | derived |
| Dominion Disguise - Assault Tank | 29257 |   |  |  | `Dominion Disguise - Assault Tank -  Galeras Adventure` | derived |
| Main Gun Blast | 29266 |   | cd 4s | dmg magic 0.1 | `Galeras Adventure - Tank Gun Blast - Non-Combat` | derived |
| Dominion Disguise - Attack Ship | 29270 |   |  |  | `Dominion Disguise - Attack Ship -  Galeras Adventure` | derived |
| Dominion Disguise - Saboteur | 29271 |   |  |  | `Dominion Disguise - Saboteur -  Galeras Adventure` | derived |
| Strike 1 - Knockback | 29276 |   |  | dmg phys 1, forced move | `Strike 1 - Knockback - Galeras Adventure [AA]` | derived |
| Strike 2 - Knockback - Galeras Adventure | 29277 |   |  | dmg phys 1, forced move | `Strike 2 - Knockback - Galeras Adventure [AA]` | derived |
| Dominion Disguise - Bomb Guardian | 29281 |   |  |  | `Dominion Disguise - Bomb Guardian -  Galeras Adventure` | derived |
| Dominion Disguise - Bunker Buster | 29282 |   |  |  | `Dominion Disguise - Bunker Buster -  Galeras Adventure` | derived |
| Aerial Bombardment | 29375 |   | cast 5s, chan 3s, cd 6s | dmg phys 0 | `Aerial Bombardment - Galeras Adventure - Dominion Ship` | derived |
| Aerial Bombardment | 29397 |   | cast 5s, chan 3s, cd 6s | dmg phys 0 | `Aerial Bombardment - Galeras Adventure - Exile Ship` | derived |
| Turret Blast | 29412 | TD4170 (rect 3w x 30l) | chan 3s, cd 1s | dmg phys 0.5 | `Turret Blast - Galeras Adventure [W]` | derived |
| Uplink Sparks | 29421 |   | cast 3s | summon c22402 | `Uplink Lynix - Summon Bot Spell - Galeras Adventure` | derived |
| Uplink Hack | 29430 |   | cast 3s | summon c22403 | `Uplink Uniks - Summon Bot Spell - Galeras Adventure` | derived |
| Galeras Adventure Testing Buff | 29440 |   |  | prop7=10000, prop23=2000, prop3=1000, prop0=1250, prop2=1250, prop1=700, prop4=1000 | `Galeras Adventure Testing Buff` | derived |
| Grenade Throw | 29477 |   | cd 3s | dmg phys 0 | `Grenade Throw - Bomb Guardian - Galeras Adventure - Grenadier - Non-Combat` | derived |
| Bomb Direct Cast | 29523 |   | cd 3s | ->s29248 | `Bomb Direct Cast - Bunker Buster - Galeras Adventure - Grenadier - Non-Combat` | derived |
| Summon Tank Guardians | 29582 |   |  | summon c22725, summon c22726 | `Summon Tank Guardians - Galeras Adventure` | derived |
| Arm Bomb | 30368 |   | cast 4s |  | `Arm Bomb - Galeras Adventure` | derived |
| Smack | 34330 |   |  | dmg phys 2, heal | `2H Wrench - Galeras Adventure - Minion [AA]` | derived |
| Thwack | 34331 |   |  | dmg phys 2, heal | `2H Wrench - Galeras Adventure - Minion [AA]` | derived |
| Ranged Combat Training | 34333 |   |  |  | `L2 Ranged Minion Training - Commando - Galeras Adventure` | derived |
| Technical Combat Training | 34334 |   |  |  | `L2 Tech Minion Training - Grenadier - Galeras Adventure` | derived |
| Combat Engineer Training | 34335 |   |  |  | `L3 Melee Minion Training - Engineer - Galeras Adventure` | derived |
| Pyro Training | 34337 |   |  |  | `L3 Tech Minion Training - Pyro - Galeras Adventure` | derived |
| Medic Training | 34338 |   |  |  | `L3 Tech Minion Training - Medic - Galeras Adventure` | derived |
| Sniper Training | 34340 |   |  |  | `L3 Ranged Minion Training - Sniper - Galeras Adventure` | derived |
| Demolitions Training | 34342 |   |  |  | `L3 Ranged Minion Training - Demolitionist - Galeras Adventure` | derived |
| Basic Level-Up Action Bar | 34343 |   |  |  | `Action Bar - L2 Generic Minion Training - Galeras Adventure` | derived |
| Melee Level-Up Action Bar | 34344 |   |  |  | `Action Bar - L3 Melee Minion Training - Galeras Adventure` | derived |
| Ranged Level-Up Action Bar | 34345 |   |  |  | `Action Bar - L3 Ranged Minion Training - Galeras Adventure` | derived |
| Tech Level-Up Action Bar | 34346 |   |  |  | `Action Bar - L3 Tech Minion Training - Galeras Adventure` | derived |
| Rifle Shot | 34358 |   |  | dmg tech 2 | `2H Gun - Galeras Adventure - Minion [AA]` | derived |
| Slash | 34364 |   |  | dmg phys 1.5 | `2H Sword - Galeras Adventure - Minion [AA]` | derived |
| Slash | 34365 |   |  | dmg phys 1.5 | `2H Sword - Galeras Adventure - Minion [AA]` | derived |
| Construct Turret | 34369 |   | cd 25s | summon c30711, summon c30718 | `Construct Turret - Galeras Adventure - Minion - Engineer` | derived |
| Tempest Refuge Vanguard | 34372 |   | cast 1s | prop41=2, AssaultRating=1.5, ->s44651, prop42=1.15 | `L2 Melee Minion Training - Vanguard Exile- Galeras Adventure` | derived |
| Tempest Refuge Commando | 34374 |   | cast 1s | AssaultRating=2, ->s44659, prop42=1.15 | `L2 Ranged Minion Training - Commando Exile - Galeras Adventure` | derived |
| Tempest Refuge Grenadier | 34375 |   | cast 1s | prop41=2, prop104=3, ->s44644, prop42=1.15 | `L2 Tech Minion Training - Grenadier Exile - Galeras Adventure` | derived |
| Tempest Refuge Engineer | 34376 |   | cast 1s | prop41=3, AssaultRating=1.5, ->s52942, prop42=1.6 | `L3 Melee Minion Training - Engineer Exile - Galeras Adventure` | derived |
| Tempest Refuge Sniper | 34380 |   | cast 1s | AssaultRating=2, prop102=3, ->s52948, ->s44788, prop42=1.6 | `L3 Ranged Minion Training - Sniper Exile - Galeras Adventure` | derived |
| Tempest Refuge Demolitionist | 34381 |   | cast 1s | AssaultRating=2, ->s52948, prop42=1.6 | `L3 Ranged Minion Training - Demolitionist Exile - Galeras Adventure` | derived |
| Tempest Refuge Pyro | 34382 |   | cast 1s | prop41=2, prop104=3, AssaultRating=2, ->s52939, prop42=1.6 | `L3 Tech Minion Training - Pyro Exile - Galeras Adventure` | derived |
| Tempest Refuge Medic | 34383 |   | cast 1s | prop41=2, prop104=4, ->s52939, prop42=1.6 | `L3 Tech Minion Training - Medic Exile - Galeras Adventure` | derived |
| Tempest Refuge Vanguard | 34387 |   | cast 1s | prop41=2, AssaultRating=1.5, ->s44651, prop42=1.15 | `L2 Melee Minion Training - Vanguard Dominion - Galeras Adventure` | derived |
| Tempest Refuge Commando | 34388 |   | cast 1s | AssaultRating=2, ->s44659, prop42=1.15 | `L2 Ranged Minion Training - Commando Dominion - Galeras Adventure` | derived |
| Tempest Refuge Grenadier | 34389 |   | cast 1s | prop41=2, prop104=3, ->s44644, prop42=1.15 | `L2 Tech Minion Training - Grenadier Dominion - Galeras Adventure` | derived |
| Tempest Refuge Engineer | 34390 |   | cast 1s | prop41=3, AssaultRating=1.5, ->s52942, prop42=1.6 | `L3 Melee Minion Training - Engineer Dominion - Galeras Adventure` | derived |
| Tempest Refuge Sniper | 34392 |   | cast 1s | AssaultRating=2, prop102=3, ->s52948, prop42=1.6 | `L3 Ranged Minion Training - Sniper Dominion - Galeras Adventurer` | derived |
| Tempest Refuge Demolitionist | 34393 |   | cast 1s | AssaultRating=2, ->s52948, prop42=1.6 | `L3 Ranged Minion Training - Demolitionist Dominion - Galeras Adventure` | derived |
| Tempest Refuge Pyro | 34394 |   | cast 1s | prop41=2, prop104=3, AssaultRating=2, ->s52939, prop42=1.6 | `L3 Tech Minion Training - Pyro Dominion - Galeras Adventure` | derived |
| Tempest Refuge Medic | 34395 |   | cast 1s | prop41=1.4, prop104=4, ->s52939, prop42=1.6 | `L3 Tech Minion Training - Medic Dominion - Galeras Adventure` | derived |
| Anti-Vehicle Rocket | 34396 |   | cast 1s | dmg tech 5 | `Anti-Vehicle Rocket - Galeras Adventure - Minion - Demolitionist [S]` | derived |
| Pistol Blast | 34402 |   |  | dmg tech 1.5 | `Pistol - Galeras Adventure - Minion [AA]` | derived |
| Pistol Blast | 34403 |   |  | dmg tech 1.5 | `Pistol - Galeras Adventure - Minion [AA]` | derived |
| Give Medpacks | 34405 |   | cast 0.9s, cd 20s | summon c30739, ->s29410, heal | `Give Medpacks - Galeras Adventure - Minion - Medic` | derived |
| Medpack Heal | 34406 |   |  | heal | `Medpack Heal -  Medic - Galeras Adventure` | derived |
| Flamethrower | 34407 | TD3833 (cone 10l 120deg) | chan 4s, cd 5s | dmg tech 1 | `Flamethrower - Galeras Adventure - Minion - Pyro [M]` | derived |
| Artillery Strike | 38741 | TD11537 (circle r7) | cast 2.5s, chan 4.337s | dmg phys 0.35, despawn, forced move | `Artillery Strike - Small - Galeras Adventure [O]` | derived |
| Land Mine Placement | 43944 |   |  | forced move | `Landmine Placement - Landmines - Galeras Adventure` | derived |
| Generator Explosion | 44014 |   |  |  | `Generator Explosion - Galeras Adventure` | derived |
| Mortar | 44017 | TD3836+4 (circle r2.5 x5) | cast 2s | dmg tech 2/2/2/2, npc delay 0ms | `Mortar - Galeras Adventure - Minion - Ranged [M]` | derived |
| Flashbang | 44024 | TD5022 (circle r5) | cast 1s, chan 1.501s | ->s47083 | `Flashbang - Galeras Adventure - Minion - Tech` | derived |
| The Best Offense | 44587 |   |  | dmg tech 0, proc, prop176=1.5, prop7=1.3 | `The Best Offense - Galeras Adventures - Shocktrooper` | derived |
| Defended Assault | 44588 |   |  | AssaultRating=1.2 | `Defended Assault - Assault Power Buff - Galeras Adventure` | derived |
| Remove Defended Assault | 44589 |   |  |  | `Remove Defended Assault - Assault Power Buff - Galeras Adventure` | derived |
| Mine Bomb Release | 44596 |   | cast 1.9s | summon c21736, ->s44599, despawn | `Mine Bomb Release - Landmines - Galeras Adventure` | derived |
| Restore Shields - Defended Assault | 44597 |   |  |  | `Restore Shields - Defended Assault - Assault Power Buff - Galeras Adventure` | derived |
| Mine Bomb Proxy | 44599 |   |  | despawn | `Mine Bomb Proxy - Landmines - Galeras Adventure` | derived |
| Snipe Target | 44611 |   | cast 2.25s, cd 4s | dmg phys 2.6, Knockdown 2s, npc delay 1000ms | `Snipe Target - Galeras Adventure - Minion - Sniper [M]` | derived |
| Flashbang | 44620 | TD11534 (circle r5) | cast 1.5s, chan 1.5s | dmg tech 1.5, Disorient 5s, Blind 5s | `Minion- Flashbang- Auto Attack - Base [M]` | derived |
| Heavily Armored | 44787 |   |  | prop42=1.25 | `Heavily Armored - Tank Buff - Galeras Adventure` | derived |
| Watchful Defender | 44788 |   |  | prop109=1 | `Watchful Defender - Player - Galeras Adventure` | derived |
| Rocket Missile | 44792 |   | cast 3s, chan 5s | dmg phys 100, despawn | `Rocket Missile - (Fluff) Bridge Event - Galeras Adventure` | derived |
| Sabotaged! | 44807 |   |  | Stun 30s | `Sabotaged! - GalerasAdv - Saboteur - Defense Turrets` | derived |
| Galeras Adventure - Sky 1 - Quick | 44874 |   |  |  | `Galeras Adventure - Sky 1 - Quick` | derived |
| Galeras Adventure - Sky 2 - Quick | 44875 |   |  |  | `Galeras Adventure - Sky 2 - Quick` | derived |
| Galeras Adventure - Sky 3 - Quick | 44876 |   |  |  | `Galeras Adventure - Sky 3 - Quick` | derived |
| Friendly Fire | 45737 | TD4515 (ring 19-120) | cast 6.2s |  | `Friendly Fire (Missile) - Ending Vignette - Galeras Adventure` | derived |
| Dominion Disguise - Ending Vignette | 45791 |   |  |  | `Dominion Disguise - Ending Vignette - Galeras Adventure` | derived |
| Anti-Personnel | 45828 |   |  | proc | `Anti-Personnel - Artillery Tank - Galeras Adventure` | derived |
| Hellfire Probe Search | 45836 |   | cd 16s |  | `Hellfire Probe Search - Galeras Adventure - Hellfire Tank` | derived |
| Hellfire Probe Release | 45840 |   |  | proc | `Hellfire Probe Release - Galeras Adventure - Hellfire Tank` | derived |
| Hellfire Probe Detonation | 45844 |   | cd 2s |  | `Hellfire Probe Detonation - Galeras Adventure - Hellfire Tank` | derived |
| Hellfire Flame Scorch | 45845 | TD4622 (circle r5) | chan 15s, cd 10s | dmg phys DoT 1, despawn | `Hellfire Flame Scorch - Galeras Adventure - Hellfire Tank [W]` | derived |
| Galeras Adventure - Sky and Music (Intro) | 45880 |   |  |  | `Galeras Adventure - Sky and Music (Intro)` | derived |
| Galeras Adventure - Sky and Music (Intro) - Quick | 45881 |   |  |  | `Galeras Adventure - Sky and Music (Intro) - Quick` | derived |
| Galeras Adventure - Sky and Music (End) | 45882 |   |  |  | `Galeras Adventure - Sky and Music (End)` | derived |
| Galeras Adventure - Sky and Music (End) - Quick | 45883 |   |  |  | `Galeras Adventure - Sky and Music (End) - Quick` | derived |
| Flashbang | 47083 |   | chan 1.501s | dmg tech 1.5, Stun 2.5s, Blind 5s | `Flashbang - Galeras Adventure - Minion - Tech [M]` | derived |
| Sparking Dash | 52728 |   |  | summon c51655 | `Sparking Dash - Galeras Adventure -  Astrovoid Adventure` | derived |
| Lightning Strike | 52731 | TD2721 (circle r2.5) | cast 2.5s | dmg tech 2, Knockdown 1.5s | `Lightning Strike - Sparking Dash - Galeras Adventure [M]` | derived |
| Unstable Vision | 52776 | TD7014 (circle r2) | cast 1s | dmg phys 2, Blind 3s, despawn | `Unstable Vision - Galeras Adventure - Veteran [M]` | derived |
| Icy Grip | 52823 |   |  | Snare 5s | `Icy Grip - Proc Spell - Galeras Adventure` | derived |
| Enraged In Memoriam | 52873 |   |  | AssaultRating=1.25 | `Enraged In Memoriam - ATeam - Galeras Adventure` | derived |
| Remove Shadow Trap | 52914 |   |  |  | `Remove Shadow Trap - Galeras Adventure Veteran` | derived |
| Envelop | 52915 | TD4708 (circle r2) | cast 0.75s | Stun 8s, proc | `Shadow Trap Proxy - Galeras Adventure Veteran` | derived |
| Shadow Trap | 52941 | TD7371 (circle r2) |  |  | `Trap 0 - Galeras Adventure Veteran` | derived |
| Insult Opponents | 53321 |   |  | Taunt 12s, Snare 12s | `Insult Opponents - Galeras Adventure - Melee Tower Taunt` | derived |
| Galeras Adventure Mob Setup | 59526 |   |  | prop7=0.75, prop41=0.8, AssaultRating=0.65, SupportRating=0.65 | `Galeras Adventure Mob Setup- Galeras Adventure` | derived |
| Turret Blast | 63430 | TD4170 (rect 3w x 30l) | chan 3s, cd 1s | dmg phys 1 | `Turret Blast - Exile - Galeras Adventure [AA]` | derived |
| Saboteur Stab | 65822 |   | cd 10s | dmg phys DoT 0.33, Silence 8s | `Saboteur Stab (at) - Galeras Adventure - Saboteur [O]` | derived |
| Turret Blast | 65836 | TD4170 (rect 3w x 30l) | chan 3s, cd 1s | dmg phys 0.5 | `Turret Blast (at) - Galeras Adventure [W]` | derived |
| Uplink Sparks | 65837 |   | cast 3s | summon c22402 | `Uplink Lynix (at) - Summon Bot Spell - Galeras Adventure` | derived |
| Uplink Hack | 65839 |   | cast 3s | summon c22403 | `Uplink Uniks (at) - Summon Bot Spell - Galeras Adventure` | derived |
| Flashbang | 66205 | TD5022 (circle r5) | cast 1s, chan 1.501s | ->s69301 | `(at) Flashbang - Galeras Adventure - Minion - Tech` | derived |
| Remove Shadow Trap | 66300 |   |  |  | `Remove Shadow Trap - Galeras Adventure Veteran` | derived |
| Insult Opponents | 66304 |   |  | Taunt 12s, Snare 12s | `Insult Opponents - Galeras Adventure - Melee Tower Taunt` | derived |
| Turret Blast | 66404 | TD4170 (rect 3w x 30l) | chan 3s, cd 1s | dmg phys 0.5 | `Turret Blast - Exile - Galeras Adventure` | derived |
| Flashbang | 69301 |   | chan 1.501s | dmg tech 1.5, Stun 2.5s, Blind 5s | `Flashbang - Galeras Adventure - Minion - Tech` | derived |
| Detonate | 72802 | TD11201 (circle r10) | cast 1.2s, cd 8s | dmg phys 0.3/0.01, Knockdown 1.5s, despawn | `Landmine Proximity (at) - Galeras Adventure [O]` | derived |

## Appendix: anchors referenced by the client

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 15788 | (5730.4, -869.0, -2536.5) | 0 | 1 | 4126 | objective 182: 'Cross the bridge to Skywatch'; objective 183: 'Cross the bridge to Skywatch'; objective 221: 'Avoid the Artillery Barrage';  |
| 16199 | (5082.1, -905.6, -2373.0) | 0 | 1 | 4123 | objective 216: 'Report to $(creature=22266) at the generator'; objective 217: 'Report to $(creature=22268) at the generator'; objective 2202 |
| 20717 | (5172.0, -888.1, -2303.7) | 0 | 1 | 4123 | objective 1513: 'Talk to $(creature=22276)'; objective 1514: 'Talk to $(creature=22471)' |
| 48742 | (5191.3, -889.0, -2295.4) | 0 | 1 | 4123 | QuestDirectionEntry3639: '' |
| 48743 | (5099.7, -896.9, -2384.7) | 0 | 8 | 4123 | QuestDirectionEntry3690: '' |
| 48744 | (5764.2, -868.1, -2557.6) | 0 | 8 | 4126 | QuestDirectionEntry3691: '' |

