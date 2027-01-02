# Path missions, Wave B: holdouts, scans, explorer, settler (2026-10-11)

Every remaining path mission type now advances server-side, so a new
character of any path can progress its starter episode. Before this, only
Soldier Assassinate/SWAT/Demolition/Rescue and Explorer ActivateChecklist
moved (`docs/research/2026-10-10-paths.md`); everything else needed the
`!path mission complete` GM command. NexusForever handles **none** of these
messages, so the behaviour is designed from the client: its tables, its
decompiled mission methods and message layouts, its Lua UI and Lua enums.
Every designed value is in `docs/design/designed-values.md` ("Path missions").

## Summary

| Path | Type (enum) | How it advances here | Basis |
|---|---|---|---|
| Soldier | Holdout (0) - Holdout, Defend, Timed, WhackAMole, StopTheThieves | Activate the beacon (Creature2 with `pathMissionIdSoldier`, spell 1817) or `!path holdout <id>`: a zone script runs the waves; win completes the mission for every participant | event/waves: PathSoldierEvent(Wave); messages and enums: client; attackers: derived; rules: designed |
| Scientist | Scan (2), ScanChecklist (14), FieldStudy (20), SpecimenSurvey (23) | Summon the scanbot (path action / `!path scanbot`), target a scan target within 30 m: scanned after 3.2 s; +20% (Scan) or a bit; the scan buff is cast | profile + creature info: client tables; targets: derived; trigger: designed |
| Scientist | Datacube (24) | Activate a datacube creature (Creature2.datacubeId) of the zone | tables; needed: designed |
| Scientist | Experimentation (22) | Activate the experiment unit: window opens; any attempt completes | messages: client; rules: placeholder |
| Explorer | Vista/Surveillance (15), Area / Staking Claim (3) | Reach the node (PathExplorerNode place): client report (ClientPathExplorerProgressReport), sent by the Place button within a quarter of the place's radius and checked against the place; 46 places with no proven way to them count on arrival | tables + client code; radius slack: designed |
| Explorer | Cartography (16) | Client report, or entering 75% of the zone's subzones | client computes its own percent; fallback designed |
| Explorer | Scavenger hunt (13) | Activate the start creature: clues sent (units / dig place); activate, kill or dig to solve | tables + messages; flow designed |
| Explorer | Power map (18) | Follow a unit to the end of its way; [design note](../design/explorer-cartography-and-power-maps.md) | client messages and tables, recordings |
| Explorer | Door (12) | Activate or kill a door target, or activate its surface entrance | tables; designed |
| Settler | Hub / Expansion (19) | Gather resources from Settler resource nodes, build at a depot: costs taken, buff station, +contribution | tables (costs, durations, contribution); nodes and buffs: designed |
| Settler | Infrastructure / Project (21) | Collect project resources (carry spell), turn in at the builder | tables; designed |
| Settler | Mayor / Civil service (25) | A build at the depot at a task's place | tables (task places = depots); designed |
| Settler | Sheriff / Public safety (26) | Completing the row's quest | table |
| Settler | Scout / Cache (27) | Reach the cache node (as Explorer nodes) | tables |

Plus: achievement type 63 ("You completed 10 holdout missions", objectId =
PathMissionType) now counts, fed by `{:path_mission_completed, path, type}`
on the progression feed.

## Evidence

* **PathMission** (1,064 rows) and the type tables, all extracted with
  `tools/tbl_extractor` into `apps/bezgelor_data/priv/data` (23 new:
  PathSoldierEvent/EventWave/TowerDefense, PathExplorerArea/Node/ScavengerHunt/
  ScavengerClue/PowerMap/Door/DoorEntrance, PathScientistCreatureInfo/
  ScanBotProfile/DatacubeDiscovery/FieldStudy/SpecimenSurvey/Experimentation/
  ExperimentationPattern, PathSettlerHub/ImprovementGroup/Improvement/
  Infrastructure/Mayor/Sheriff; plus Datacube) and served by `BezgelorData.Paths`.
* **Client mission methods**: `GetNumCompleted` (`0x14056d0d0`: count vs
  popcount vs flag per type; ScanChecklist percent = popcount x 100 /
  CreatureInfo.checklistCount; ExploreZone percent from the client's own map)
  and `GetNumNeeded` (`0x14056d330`: node counts, clue counts,
  PowerMap.collectQuantity, Hub/Infrastructure missionCount, non-empty Mayor/
  Specimen/FieldStudy texts, Sheriff quests, 100 for Scan).
* **Client Lua enums** (`0x67ac55`...): PlayerPathSoldierResult (FailTimeOut 1,
  FailDefenceDeath 2, FailLostResources 3, FailNoParticipants 4,
  FailLeaveArea 5, FailDeath 6, FailParticipation 7, ScriptCancel 8,
  Success 9), PathSoldierEventType (Holdout 0 ... StopTheThievesTimed 8),
  PlayerPathSoldierEventMode (Inactive 0, Setup 1, InitialDelay 2, Active 3),
  ExplorerScavengerClueType (CreatureDrop 0, ActivateCreature 1, Dig 2).
* **Message layouts**: `docs/community/protocol/families/paths.md` (from the
  client's pack/unpack functions).
* **Lua UI**: PathSoldierContent (the holdout window: GetType, GetState,
  GetWavesReleased, GetWaveCount, GetMaxTime/GetElapsedTime, defend units;
  events SoldierHoldoutStatus/NextWave/Death/End), PathExplorerContent
  (PathAction at a vista/area node, hunt clue list and dig type, power map
  range finder), PlayerPathLib (PathAction traces to ClientPathExplorerProgressReport,
  ClientPathExplorerPowerMapProgress and the scanbot messages).
* **Creature2**: `pathMissionIdSoldier` (holdout beacons), designer
  descriptions tagged `M<mission>` (holdout attackers, defend units, scan
  targets), `datacubeId`, `pathScientistExperimentationId`, and the
  "<item> - Common Settler Resource" creatures (no spawns in the data).
  `tools/tbl_extractor/path_mission_targets.py` derives
  `path_mission_targets.json` from them, labelling each part
  reference/derived/guess.

## Protocol (all oracle-tested: `test/client_oracle/path_mission_packets_test.exs`)

Server: ServerPathSoldierHoldoutStatus (0x067B), HoldOutNextWave (0x0679),
HoldoutEnd (0x067C), HoldoutDeath (0x067F); ServerPathScientistScanbotState
(0x0669), AddCreatureInfoToCreature (0x08B2), AddSpecimenSurveyToCreature
(0x08B4), AddFieldStudyToCreature (0x08B5), ExperimentationInvoke (0x0667);
ServerPathExplorerScavengerHuntClueAddWorldLocation (0x06B8), AddUnitList
(0x06B9), RemoveByClueId (0x06B7), PowerMapStarted/Entered/Exited/Failed/
Waiting (0x00F5-0x00FA); ServerPathSettlerBuildInvoke (0x066D), BuildResult
(0x066C), BuildStatus (0x0671), BuildStatusList (0x066E), HubReward (0x066F),
AddImprovementInfoToUnit (0x08B6), InfrastructureStarted/Updated/Complete
(0x0675/0x0674/0x0673). Each accepted whole and refused cut short; values
checked in the client's unpacked struct. Client readers: ClientPathExplorerProgressReport
(0x00F3), ClientCastPathExplorerSearching (0x0099), ClientPathExplorerPowerMapProgress
(0x00F9), ClientPathScientistRequestScanbot (0x0180), DismissScanbot (0x00F0,
0x015F), ClientPathMissionAttemptScientistExperimentation (0x066A),
ClientPathSettlerImprovementBuildTier (0x0670). One macro
(`PathMissionPacket.defmessage`) defines them from their field lists.

## Architecture

* `BezgelorWorld.Path.Missions` (pure): `style/1`, `needed_for/1`,
  `advance/3` (`{:add, n}`, `{:bit, i}`, `:complete`) for every type.
* Pure per-path rules: `Path.Holdout`, `Path.Scientist`, `Path.Explorer`,
  `Path.Settler`.
* `Zone.PlayerPaths.advance/3` (the player's progress: saved, sent, rewarded
  with path XP and the episode reward, published to the progression feed).
* `Zone.PathHooks` (zone-wide state in `state.path_hooks`: scanbots, settler
  improvements and nodes, hunts, projects) with one-line hooks in
  `zone/instance.ex`: entry, leave, move, unit activation and interaction,
  kill credit, zone change, quest log change, the creature tick (1 s gate),
  `path_mission/3` for client messages and GM commands, `path_summary/1` and
  `path_admin/3` for the portal.
* **Scripting layer** (`docs/research/2026-10-11-scripting.md`): a holdout is
  an on-demand map-type script instance (`ScriptHooks.start/6`, key
  `{:path_holdout, mission}`) of `BezgelorWorld.Scripts.PathHoldout`: waves
  are `:spawn` actions, the clock is script timers, the window is `:packet`s,
  and two new actions, `{:path_mission, player, mission, step}` and
  `{:finish}`, complete the mission and unload it. Crashes are contained by
  the script runtime; logout/leave fires `on_remove_from_map` (participant
  leaves), deaths `on_unit_death` (FailDeath when all are dead).
* **Aura framework**: settler buff stations and scan buffs are casts through
  the spell pipeline (`{:player_cast, ...}`), so their auras, durations and
  refreshes are the normal ones.
* **Progression feed**: `{:path_mission_completed, path, type}` (achievement
  types 62 and 63).
* **Zone completion**: not merged on main at the time of writing; when it
  lands it can listen to the same feed event.
* Logging `[Path]` / `[PathHoldout]`; telemetry `[:bezgelor, :path, :mission,
  :progress]`, `[:bezgelor, :path, :holdout, :started | :ended]`,
  `[:bezgelor, :path, :scientist, :scanbot | :scan]`, `[:bezgelor, :path,
  :explorer, :node]`, `[:bezgelor, :path, :settler, :resource | :build]`,
  `[:bezgelor, :path, :admin]`.

## Admin portal

Character page, **Paths** tab (`CharacterPathsComponent`): each path's level,
XP and lock; every mission of the active path's episodes (its progress or
the current episode) with type, episode, state (`x/needed`, `open`,
`complete`) and its `!teleport location` target. With
`characters.manage_paths` (new permission, seeded for the admin roles):
**Complete** and **Reset** per mission, audited as
`character.path_mission_complete` / `character.path_mission_reset`. Online
characters are changed in their zone (the client gets the update, or a fresh
path log after a reset); offline ones in the stored progress. The player's
own character page has the same tab read-only. World side:
`BezgelorWorld.Path.Admin`.

## GM commands

* `!path` - path, level, episode and every mission with progress and
  `!teleport location`.
* `!path activate <soldier|settler|scientist|explorer>` / `!path unlock <path>`.
* `!path mission complete <id>` / `!path mission reset <id>`.
* `!path holdout <id>` (start here or join) / `!path holdout <id> cancel`.
* `!path scanbot` (toggle the scanbot), `!path node <mission> <index>` (as
  the client's report: checked against your position).
* `!path xp <n>`.

## Tests

* Oracle: `apps/bezgelor_protocol/test/client_oracle/path_mission_packets_test.exs`.
* Rules: `test/bezgelor_world/path/mission_rules_test.exs` (needed/style of
  every starter type, holdout plans for every starter holdout, nodes,
  cartography, hunts, scans, datacubes, settler costs/bundles/contribution/
  civil service/public safety/projects).
* Zone (ScriptCase, oracle on every packet): `test/bezgelor_world/zone/path_missions_zone_test.exs`
  (holdout win, timed win, leaving, joining and cancel; vista by walking and
  by checked report; scanbot scan; online admin complete/reset) and
  `path_settler_zone_test.exs` (database: resource nodes, depot builds,
  refusal, scavenger hunt).
* Progress: `test/progress/engine_test.exs` (type 63).
* E2E over the wire: `test/e2e/path_missions_session_test.exs` (one mission per
  path: holdout won, vista reported, scanbot scan, settler gather + build).
* Portal: `apps/bezgelor_portal/test/bezgelor_portal_web/live/admin/character_paths_test.exs`.

## Open questions (need the client)

1. **Scanning**: does PathAction with a target send anything we don't handle?
   We scan the player's current target automatically while the scanbot is
   out. Does the scanbot appear and follow (it is sent as a pet)? Do units
   show as scannable after ServerPathScientistAddCreatureInfoToCreature?
2. **Holdout window**: does ServerPathSoldierHoldoutStatus open the holdout
   UI with the right timer/wave count, and is HoldoutEnd's Success really 9
   (the win sound and "complete" text)? Are the defend-unit list entries
   `{unit, 0}` right?
3. **Vistas**: does the client send ClientPathExplorerProgressReport after the
   path action at a vista (node index 0)? If not, walking onto the place
   still completes it.
4. **Cartography**: does the client report reaching 100%? (Fallback: subzones.)
5. **Settler depot**: does ClientActivateUnitCast or ClientEntityInteract
   arrive on a depot, and does ServerPathSettlerBuildInvoke open the build
   window? Is BuildResult 0 "built"?
6. **Datacube discovery**: does the client's own needed count match ours
   (15 in Algoroc)?
7. Experimentation, power maps and doors are minimal (first attempt, client
   orbs, any target) - check the windows open.

## Client test checklist

The tester is Exile Warrior "Tester", level 3, Northern Wilds (Soldier). Use
`!path activate <path>` (and `!path unlock <path>` first if refused) to
switch; the path log should switch to that path's Northern Wilds episode.

**Soldier (Northern Wilds, episode 8)**
1. `!teleport location 8866` (Conquer the Yeti). Right-click the Soldier
   beacon (control point) - or `!path holdout 156`. Expect: the holdout window
   with a countdown ("initial delay"), then a screen flash and yetis attacking
   in waves; the last wave has the boss (Alpha). Kill all four waves: "Holdout
   complete", mission 156 complete in the path log, path XP.
2. `!path holdout 34` at `!teleport location 9285` (Timed): survive 60 s;
   complete when the timer runs out.
3. `!path holdout 33` at `!teleport location 7760`, then run 100 m away: the
   holdout fails (left area) and the mission stays open.
4. Report: window/timer/wave counter shown? Correct result text?

**Explorer (`!path activate explorer`, episode 9)**
1. `!teleport location 8912` (Direct Survivors to Camp): the vista marker;
   press the path action key at the overlook. Expect: mission 35 complete
   (report whether the action plays a beacon animation). Also try walking
   onto it without the key on 158 (`!teleport location 8910`).
2. Walk through Northern Wilds' subzones: Cartography 1254 completes after
   most of them (or when the map says 100%).
3. Algoroc (`!character level 6`, Algoroc via `!teleport location 14472`):
   right-click the scavenger hunt start (mission 700): clue markers on the
   map; solve them.

**Scientist (`!path activate scientist`, episode 28)**
1. Press the scanbot key (or `!path scanbot`): the scanbot appears and
   follows you.
2. `!teleport location 16909` (Vitalium Crystals): target a crystal; after ~3 s
   mission 160 goes to 20%, and you get the "Vitalium Glow" buff. Scan four
   more different crystals: complete.
3. Report: scannable marker on crystals? Scan beam? Does the path action with
   a target send a message (client log)?

**Settler (`!path activate settler`, episode 82)**
1. `!teleport location 17542`: Salvaged Machine Parts nodes (resource
   creatures) at the place; right-click one: a Salvaged Machine Part in your
   bags (the node vanishes, back after 60 s). `!item add 14400 20` for more.
2. `!teleport coordinates 4250 -742 -5658 426` (the Settler's Reach depot): right-click the depot.
   Expect: the build window with Medical Station / Shield Charging / Assault
   Power / Banking Box. Build the Medical Station: parts taken, mission 650 1/4,
   the health buff on you and players nearby (and again every 30 s for 5 min).
3. Build the same again: a second bundle (longer time). Build without parts:
   refused.

**Portal**: the character page's Paths tab lists the episode's missions with
progress and teleport targets; Complete and Reset work (the client updates
at once when online) and appear in the audit log; the player's page shows
the tab read-only.

## Starter missions and where they are

Teleport targets are WorldLocation2 ids (`!teleport location <id>`); vistas
use their node's place. Levian Bay, Deradune and Ellevar are Dominion (use a
Dominion character); Northern Wilds, Algoroc and Celestion Exile.

### Northern Wilds

| Path | Mission | Type | Needs | Teleport |
|---|---|---|---|---|
| Soldier | 33 DEFEND: Conquer the Coldburrow Skeech | Holdout | - | `!teleport location 7760` |
| Soldier | 34 HOLDOUT: Conquer the Dominion | Holdout | - | `!teleport location 9285` |
| Soldier | 156 HOLDOUT: Conquer the Yeti | Holdout | - | `!teleport location 8866` |
| Explorer | 35 VISTA: Direct Survivors to Camp | Vista | 1 | `!teleport location 8912` |
| Explorer | 36 SURVEILLANCE: Sniper Support | Vista | 1 | `!teleport location 9286` |
| Explorer | 158 VISTA: Signal for Help | Vista | 1 | `!teleport location 8981` |
| Explorer | 1254 CARTOGRAPHY: Northern Wilds Survey | Cartography | - | - |
| Scientist | 42 ANALYSIS: Turning the Tide | Scan | 100 | `!teleport location 9327` |
| Scientist | 160 CHEMISTRY: Vitalium Crystals | Scan | 100 | `!teleport location 16909` |
| Scientist | 648 BIOLOGY: Skeech Physiology | Scan | 100 | `!teleport location 13579` |
| Settler | 650 EXPANSION: Settler's Reach | Hub | 4 | `!teleport location 17545` |
| Settler | 651 EXPANSION: Icefury | Hub | 1 | `!teleport location 13609` |
| Settler | 652 EXPANSION: Coldburrow | Hub | 4 | `!teleport location 17668` |

### Levian Bay

| Path | Mission | Type | Needs | Teleport |
|---|---|---|---|---|
| Soldier | 1261 HOLDOUT: Fray in the Fog | Holdout | - | `!teleport location 19380` |
| Soldier | 1356 DEFEND: Unruly Sentries | Holdout | - | `!teleport location 20068` |
| Soldier | 1361 HOLDOUT: Fire in the Sky | Holdout | - | `!teleport location 20093` |
| Explorer | 1264 VISTA: Cutting Through the Fog | Vista | 1 | `!teleport location 19704` |
| Explorer | 1340 SURVEILLANCE: Hacking the Grid | Vista | 1 | `!teleport location 20055` |
| Explorer | 1359 CARTOGRAPHY: Levian Bay | Cartography | - | - |
| Explorer | 1364 VISTA: Artillery Support | Vista | 1 | `!teleport location 20145` |
| Scientist | 1262 BOTANY: Gloomshroud Plants | Scan | 100 | `!teleport location 25261` |
| Scientist | 1365 ARCHAEOLOGY: Eldan Enigma | Scan checklist | 6 | `!teleport location 19383` |
| Scientist | 1370 ANALYSIS: Reversal of Fortune | Scan | 100 | `!teleport location 20178` |
| Settler | 1263 EXPANSION: Zin's Landing | Hub | 4 | `!teleport location 19724` |
| Settler | 1310 EXPANSION: Star-Comm Station | Hub | 3 | `!teleport location 19768` |
| Settler | 1312 EXPANSION: Greyshore | Hub | 2 | `!teleport location 19782` |

### Algoroc

| Path | Mission | Type | Needs | Teleport |
|---|---|---|---|---|
| Soldier | 200 SWAT: Seeing Deadstars | SWAT | 5 | `!teleport location 13892` |
| Soldier | 208 HOLDOUT: Chua Target Practice | Holdout | - | `!teleport location 9482` |
| Soldier | 256 HOLDOUT: Counting Crowes | Holdout | - | `!teleport location 10118` |
| Soldier | 267 DEFEND: A Grim Affair | Holdout | - | `!teleport location 10140` |
| Soldier | 314 HOLDOUT: Mechanical Hostiles | Holdout | - | `!teleport location 10779` |
| Soldier | 315 SWAT: Mastering the Magnetron | SWAT | 8 | `!teleport location 10770` |
| Soldier | 679 DEMOLITION: Anchors Away | Demolition | 3 | `!teleport location 13903` |
| Soldier | 685 SWAT: Caving In | SWAT | 8 | `!teleport location 13975` |
| Soldier | 716 SWAT: Flaming Stumpkins | SWAT | 5 | `!teleport location 14686` |
| Soldier | 717 RESCUE OP: Gallow's Duskfall | Rescue | 6 | `!teleport location 14690` |
| Soldier | 830 ASSASSINATION: Slushed and Slurried | Assassinate | 1 | `!teleport location 16073` |
| Soldier | 1028 SWAT: Fire in the Hole | SWAT | 8 | `!teleport location 17567` |
| Soldier | 1029 ASSASSINATION: Kill the Protector | Assassinate | 1 | `!teleport location 28072` |
| Soldier | 3170 ASSASSINATION: Removing a Cartographer | Assassinate | 1 | `!teleport location 41829` |
| Soldier | 3172 DEMOLITION: Staving Off Disaster | Demolition | 5 | `!teleport location 41866` |
| Soldier | 3174 ASSASSINATION: Overlooking the Dig Site | Assassinate | 1 | `!teleport location 41934` |
| Explorer | 311 SCAVENGER HUNT: Uncovering the Past | Scavenger hunt | 2 | `!teleport location 14569` |
| Explorer | 312 SURVEILLANCE: XAS Excavation Sites | Vista | 1 | `!teleport location 10766` |
| Explorer | 694 EXPLORATION: Hidden in the Grotto | Door | - | `!teleport location 17177` |
| Explorer | 700 SCAVENGER HUNT: Scouring Tremor Ridge | Scavenger hunt | 3 | `!teleport location 14472` |
| Explorer | 713 SCAVENGER HUNT: Hunt for Gallow's Lost Relic | Scavenger hunt | 3 | `!teleport location 28101` |
| Explorer | 819 STAKING CLAIM: Algoroc | Area | 16 | `!teleport location 16065` |
| Explorer | 820 VISTA: A Loftite Landscape | Vista | 1 | `!teleport location 9452` |
| Explorer | 821 VISTA: Ganther's Mining Outlook | Vista | 1 | `!teleport location 9466` |
| Explorer | 822 SURVEILLANCE: Crowe Family Prospect | Vista | 1 | `!teleport location 10116` |
| Explorer | 823 VISTA: Gallow Fields | Vista | 1 | `!teleport location 10136` |
| Explorer | 1780 CARTOGRAPHY: Algoroc | Cartography | - | - |
| Explorer | 1977 TRACKING: Gravitic Anomaly | Power map | 4 | `!teleport location 14691` |
| Explorer | 3173 SURVEILLANCE: Demonclaw Pass | Vista | 1 | `!teleport location 41907` |
| Explorer | 3180 OPERATIONS: Rockridge Recovery | Activate checklist | 4 | `!teleport location 42030` |
| Scientist | 201 BIOLOGY: Irradiated Wildlife | Scan | 100 | `!teleport location 9456` |
| Scientist | 218 CHEMISTRY: Loftite Crystals | Scan | 100 | `!teleport location 9484` |
| Scientist | 262 ANALYSIS: Darkspur Cartel Terminals | Scan checklist | 5 | `!teleport location 14663` |
| Scientist | 264 BIOLOGY: Grimstone Girrok | Scan | 100 | `!teleport location 10234` |
| Scientist | 266 BOTANY: Fiera Flowers | Scan | 100 | `!teleport location 10238` |
| Scientist | 701 ARCHAEOLOGY: Excavated Artifacts | Scan checklist | 8 | `!teleport location 14471` |
| Scientist | 826 BIOLOGY: Gronyx | Scan | 100 | `!teleport location 14403` |
| Scientist | 827 BIOLOGY: Stumpkins | Scan | 100 | `!teleport location 10222` |
| Scientist | 1978 BIOLOGY: Augmented Scientists | Scan | 100 | `!teleport location 14458` |
| Scientist | 2132 ANALYSIS: DREDplex Weapon Designs | Scan checklist | 10 | `!teleport location 27152` |
| Scientist | 2133 ANALYSIS: Deadeye and the Deadstar | Scan checklist | 3 | `!teleport location 32298` |
| Scientist | 2136 DATACUBE DECRYPTION: Algoroc | Datacube | 15 | `!teleport location 114` |
| Scientist | 2138 SPECIMEN SURVEY: Augmented Life | Specimen survey | 3 | `!teleport location 17273` |
| Scientist | 2139 ANALYSIS: Eldan Constructs | Scan | 100 | `!teleport location 29641` |
| Scientist | 3106 EXPERIMENTATION: Augmented Beginnings | Experimentation | - | `!teleport location 40123` |
| Settler | 191 EXPANSION: Tremor Ridge | Hub | 85 | `!teleport location 17638` |
| Settler | 269 EXPANSION: Gallow | Hub | 100 | `!teleport location 17635` |
| Settler | 756 EXPANSION: XAS Dig Site | Hub | 104 | `!teleport location 17640` |
| Settler | 1980 PROJECT: Tremor Ridge Marketplace | Project | 10 | `!teleport location 28098` |
| Settler | 1988 PROJECT: Gallow Prison | Project | 10 | `!teleport location 40141` |
| Settler | 2000 PROJECT: XAS Field Lab | Project | 10 | `!teleport location 40758` |
| Settler | 2117 CACHE: Tremor Ridge | Cache | 1 | `!teleport location 29437` |
| Settler | 2120 PUBLIC SAFETY: Tremor Ridge Terror | Public safety | 1 | `!teleport location 29442` |
| Settler | 2121 CIVIL SERVICE: Pioneers and Prospectors | Civil service | 6 | `!teleport location 17564` |
| Settler | 2123 CACHE: Gallow | Cache | 3 | `!teleport location 17635` |
| Settler | 2124 PUBLIC SAFETY: Grisly Gallow | Public safety | 1 | `!teleport location 29486` |
| Settler | 2125 CIVIL SERVICE: Crime and Punishment | Civil service | 7 | - |
| Settler | 2129 CACHE: XAS Datachrons | Cache | 6 | `!teleport location 28479` |
| Settler | 2130 PUBLIC SAFETY: The Dredger Danger | Public safety | 1 | `!teleport location 29527` |
| Settler | 2131 CIVIL SERVICE: XAS Troubles | Civil service | 3 | `!teleport location 28479` |

### Celestion

| Path | Mission | Type | Needs | Teleport |
|---|---|---|---|---|
| Soldier | 1711 SWAT: Emberwood Extinguisher | SWAT | 6 | `!teleport location 23987` |
| Soldier | 1712 DEMOLITION: Fuel for the Fire | Demolition | 5 | `!teleport location 24000` |
| Soldier | 1718 ASSASSINATION: Duskfang | Assassinate | 1 | `!teleport location 24085` |
| Soldier | 1721 DEFEND: The Hunted | Holdout | - | `!teleport location 24095` |
| Soldier | 1722 ASSASSINATION: Umballah of the Darkloam | Assassinate | 1 | `!teleport location 24110` |
| Soldier | 1723 SWAT: Lightning Strike | SWAT | 20 | `!teleport location 24111` |
| Soldier | 1829 DEMOLITION: Nanite Pylons | Demolition | 4 | `!teleport location 25716` |
| Soldier | 1831 FIRST STRIKE: Eldan Constructs | Holdout | - | `!teleport location 25721` |
| Soldier | 1836 ASSASSINATION: ICI Equalizer Cyboc | Assassinate | 1 | `!teleport location 25759` |
| Soldier | 1837 ASSASSINATION: The Munchking | Assassinate | 1 | `!teleport location 25761` |
| Soldier | 1844 RESCUE OP: Black Hood Operatives | Rescue | 6 | `!teleport location 25781` |
| Soldier | 1849 DEMOLITION: The Bombs We Forge | Demolition | 5 | `!teleport location 37408` |
| Soldier | 1850 HOLDOUT: They're Dead! They're All Dead! | Holdout | - | `!teleport location 25865` |
| Soldier | 1852 HOLDOUT: The Constant Gardener | Holdout | - | `!teleport location 25899` |
| Soldier | 1863 ASSASSINATION: Vitara's Rose | Assassinate | 1 | `!teleport location 26319` |
| Soldier | 1864 RESCUE OP: Savin' Jabbits | Rescue | 4 | `!teleport location 26332` |
| Explorer | 1713 VISTA: Celestial Falls | Vista | 1 | `!teleport location 24038` |
| Explorer | 1716 SCAVENGER HUNT: Celestial Alchemist | Scavenger hunt | 3 | `!teleport location 24039` |
| Explorer | 1729 OPERATIONS: Aurin Shrines | Activate checklist | 3 | `!teleport location 24156` |
| Explorer | 1759 EXPLORATION: Harehollow Cavern | Door | - | `!teleport location 24734` |
| Explorer | 1782 CARTOGRAPHY: Celestion | Cartography | - | - |
| Explorer | 1834 VISTA: Hijunga Village | Vista | 1 | `!teleport location 25738` |
| Explorer | 1838 OPERATIONS: Blades of Power | Activate checklist | 4 | `!teleport location 37682` |
| Explorer | 1839 EXPLORATION: Virtual Data Archives | Door | - | `!teleport location 25768` |
| Explorer | 1843 SCAVENGER HUNT: Relics in the Rubble | Scavenger hunt | 2 | `!teleport location 25786` |
| Explorer | 1848 EXPLORATION: Petrich's Last Stand | Door | - | `!teleport location 25839` |
| Explorer | 1851 OPERATIONS: Lingering Night | Activate checklist | 3 | `!teleport location 26701` |
| Explorer | 1853 SCAVENGER HUNT: Verdant Research | Scavenger hunt | 3 | `!teleport location 25941` |
| Explorer | 1856 TRACKING: Exo-Site Scrambler | Power map | 4 | `!teleport location 26091` |
| Explorer | 1872 STAKING CLAIM: Celestion | Area | 15 | `!teleport location 26846` |
| Scientist | 1714 ANALYSIS: Hoogle Totems | Scan | 100 | `!teleport location 42215` |
| Scientist | 1719 ANALYSIS: Draken Implements | Scan | 100 | `!teleport location 45725` |
| Scientist | 1724 BOTANY: Weave Portals | Scan checklist | 3 | `!teleport location 24116` |
| Scientist | 1725 ARCHAEOLOGY: Moodie Mojo | Scan | 100 | `!teleport location 24125` |
| Scientist | 1828 BIOLOGY: Augmented Creatures | Scan | 100 | `!teleport location 25147` |
| Scientist | 1830 CHEMISTRY: Lessons in Love | Scan checklist | 10 | `!teleport location 26435` |
| Scientist | 1840 BIOLOGY: That Special Glow | Scan | 100 | `!teleport location 25427` |
| Scientist | 1841 DIAGNOSTICS: Mordesh Machinery | Scan | 100 | `!teleport location 25472` |
| Scientist | 1842 EXPERIMENTATION: Search for a Cure | Experimentation | - | `!teleport location 42825` |
| Scientist | 1845 CHEMISTRY: Water of Life | Scan checklist | 5 | `!teleport location 25783` |
| Scientist | 1847 BIOLOGY: Ravenous Ruminations | Scan | 100 | `!teleport location 25478` |
| Scientist | 1854 ANALYSIS: Eldan Communications | Scan checklist | 4 | `!teleport location 25956` |
| Scientist | 1859 DIAGNOSTICS: Switching Safeguards | Scan checklist | 3 | `!teleport location 26220` |
| Scientist | 3104 DATACUBE DECRYPTION: Celestion | Datacube | 16 | `!teleport location 1607` |
| Settler | 1705 EXPANSION: Woodhaven | Hub | 92 | `!teleport location 23582` |
| Settler | 1740 PROJECT: Woodhaven Pavilion | Project | 5 | `!teleport location 24912` |
| Settler | 1817 EXPANSION: Sylvan Glade | Hub | 105 | `!teleport location 25554` |
| Settler | 1855 PROJECT: Arboria Memorial Arboretum | Project | 10 | `!teleport location 25969` |
| Settler | 1858 EXPANSION: Darkwhisper Enclave | Hub | 107 | `!teleport location 26729` |
| Settler | 1868 PROJECT: Mordesh Vitality Apparatus | Project | 9 | `!teleport location 40760` |
| Settler | 3031 CACHE: Woodhaven | Cache | 1 | `!teleport location 23583` |
| Settler | 3032 PUBLIC SAFETY: Death in the Forest | Public safety | 1 | `!teleport location 37296` |
| Settler | 3033 CIVIL SERVICE: Woodhaven | Civil service | 6 | `!teleport location 23581` |
| Settler | 3042 CACHE: XAS Survey | Cache | 3 | `!teleport location 25554` |
| Settler | 3043 PUBLIC SAFETY: Monsters in the Woods | Public safety | 2 | `!teleport location 37608` |
| Settler | 3045 CIVIL SERVICE: Sylvan Glade | Civil service | 4 | `!teleport location 25554` |
| Settler | 3050 CACHE: XAS Anthropological Study | Cache | 6 | `!teleport location 26729` |
| Settler | 3051 PUBLIC SAFETY: Killing the Dead | Public safety | 1 | `!teleport location 37873` |
| Settler | 3052 CIVIL SERVICE: Darkwhisper Enclave | Civil service | 7 | `!teleport location 26729` |

### Deradune

| Path | Mission | Type | Needs | Teleport |
|---|---|---|---|---|
| Soldier | 860 HOLDOUT: Guardians of Pride's Rest | Holdout | - | `!teleport location 7282` |
| Soldier | 863 HOLDOUT: Moodie Mysticism | Holdout | - | `!teleport location 16468` |
| Soldier | 865 ASSASSINATION: Operation Monkeywrench | Assassinate | 1 | `!teleport location 16475` |
| Soldier | 867 SWAT: Monkeyshines | SWAT | 8 | `!teleport location 16495` |
| Soldier | 1009 HOLDOUT: Mercenary Madness | Holdout | - | `!teleport location 30500` |
| Soldier | 1116 DEFEND: Chua Augmentation Gone Wrong | Holdout | - | `!teleport location 7842` |
| Soldier | 1148 SWAT: Toxic Aurin | SWAT | 10 | `!teleport location 18424` |
| Soldier | 1160 RESCUE OP: Falkrin Prisoners | Rescue | 6 | `!teleport location 25072` |
| Soldier | 1180 ASSASSINATION: Deathmite Queen | Assassinate | 1 | `!teleport location 18564` |
| Soldier | 1184 HOLDOUT: Terminite Terror | Holdout | - | `!teleport location 18662` |
| Soldier | 1188 SWAT: Field Zapper 2000 | SWAT | 8 | `!teleport location 27188` |
| Soldier | 1284 ASSASSINATION: Mor'ghin the Red | Assassinate | 1 | `!teleport location 19653` |
| Soldier | 1290 SWAT: Eldan EMP | SWAT | 5 | `!teleport location 27232` |
| Soldier | 1354 ASSASSINATION: Moruk the Wormeaten | Assassinate | 1 | `!teleport location 20183` |
| Soldier | 1367 HOLDOUT: Skele-Tar | Holdout | - | `!teleport location 20163` |
| Soldier | 1369 SWAT: Flamin' Tarnation | SWAT | 70 | `!teleport location 20228` |
| Explorer | 43 STAKING CLAIM: Deradune | Area | 14 | `!teleport location 6643` |
| Explorer | 44 SURVEILLANCE: Cradle of the Canopy Tree | Vista | 1 | `!teleport location 7315` |
| Explorer | 47 SURVEILLANCE: Deadwind Hollow | Vista | 1 | `!teleport location 7318` |
| Explorer | 49 SURVEILLANCE: Ungala Cascade | Vista | 1 | `!teleport location 9195` |
| Explorer | 868 SCAVENGER HUNT: Razortail Isle | Scavenger hunt | 2 | `!teleport location 16553` |
| Explorer | 897 EXPLORATION: The Lost Caverns | Door | - | `!teleport location 22712` |
| Explorer | 1167 EXPLORATION: The Hatch | Door | - | `!teleport location 25339` |
| Explorer | 1173 TRACKING: The Flow of Primal Air | Power map | 1 | `!teleport location 18556` |
| Explorer | 1189 SCAVENGER HUNT: Hillscourge Hunt | Scavenger hunt | 3 | `!teleport location 18877` |
| Explorer | 1288 OPERATIONS: Camera Conundrum | Activate checklist | 5 | `!teleport location 19676` |
| Explorer | 1304 EXPLORATION: Dark Mysteries | Door | - | `!teleport location 19750` |
| Explorer | 1363 TRACKING: Witchwake Ridge | Power map | 5 | `!teleport location 9253` |
| Explorer | 1385 SCAVENGER HUNT: Secrets Under the Tar | Scavenger hunt | 3 | `!teleport location 27086` |
| Explorer | 1781 CARTOGRAPHY: Deradune | Cartography | - | - |
| Scientist | 66 BOTANY: Cinderbloom | Scan | 100 | `!teleport location 27197` |
| Scientist | 67 BIOLOGY: Deadwind Moodies | Scan | 100 | `!teleport location 16751` |
| Scientist | 68 BIOLOGY: Gnarlfoot Razortail | Scan | 100 | `!teleport location 7294` |
| Scientist | 70 BOTANY: Bloodfire Sawgrass | Scan | 100 | `!teleport location 8589` |
| Scientist | 71 CHEMISTRY: Accelerite Crystals | Scan | 100 | `!teleport location 7292` |
| Scientist | 167 BOTANY: Grove Strangler | Scan | 100 | `!teleport location 18313` |
| Scientist | 1153 DIAGNOSTICS: Feralplain Security Checkpoints | Scan checklist | 15 | `!teleport location 7751` |
| Scientist | 1182 ANALYSIS: Terminite Mutations | Scan checklist | 5 | `!teleport location 18574` |
| Scientist | 1298 BOTANY: Supersized Flora | Scan checklist | 15 | `!teleport location 19725` |
| Scientist | 1345 BIOLOGY: The Risen Dead | Scan | 100 | `!teleport location 8410` |
| Scientist | 1366 BIOLOGY: Oozing Sludgeons | Scan | 100 | `!teleport location 20157` |
| Scientist | 1877 DATACUBE DECRYPTION: Deradune | Datacube | 17 | `!teleport location 3487` |
| Scientist | 1878 EXPERIMENTATION: Botanical Engineering | Experimentation | - | `!teleport location 27066` |
| Scientist | 1887 BIOLOGY: Falkrin and Primal Air | Scan | 100 | `!teleport location 46064` |
| Settler | 168 EXPANSION: Bloodfire Village | Hub | 70 | `!teleport location 27044` |
| Settler | 173 EXPANSION: Feralplain Collective | Hub | 95 | `!teleport location 20596` |
| Settler | 178 EXPANSION: Endless Vigil | Hub | 104 | `!teleport location 26381` |
| Settler | 1869 PROJECT: Vigil Crafting Stations | Project | 25 | `!teleport location 28456` |
| Settler | 1883 PROJECT: Bloodfire Arena | Project | 5 | `!teleport location 27260` |
| Settler | 1912 PROJECT: Feralplain Shield Augmenter | Project | 10 | `!teleport location 40792` |
| Settler | 2344 CACHE: Bloodfire Village | Cache | 1 | `!teleport location 31982` |
| Settler | 2345 PUBLIC SAFETY: Bold in Bloodfire | Public safety | 1 | `!teleport location 31986` |
| Settler | 2346 CIVIL SERVICE: Bloodfire Savannah | Civil service | 5 | `!teleport location 27044` |
| Settler | 2351 CACHE: Feralplain | Cache | 3 | `!teleport location 20596` |
| Settler | 2353 PUBLIC SAFETY: Bug Hunt in the Feralplain | Public safety | 1 | `!teleport location 32062` |
| Settler | 2355 CIVIL SERVICE: Feralplain | Civil service | 7 | `!teleport location 20596` |
| Settler | 2357 CACHE: Leviathan Datachrons | Cache | 6 | `!teleport location 26382` |
| Settler | 2359 PUBLIC SAFETY: Owanee Basin | Public safety | 1 | `!teleport location 32115` |
| Settler | 2360 CIVIL SERVICE: Firewalker Savannah | Civil service | 6 | `!teleport location 26379` |

### Ellevar

| Path | Mission | Type | Needs | Teleport |
|---|---|---|---|---|
| Soldier | 1696 HOLDOUT: Raging Dagun | Holdout | - | `!teleport location 23376` |
| Soldier | 1697 DEMOLITION: Clearing the Air | Demolition | 5 | `!teleport location 24226` |
| Soldier | 1698 ASSASSINATION: Stormseeker Ice-Heart | Assassinate | 1 | `!teleport location 24227` |
| Soldier | 1699 RESCUE OP: All Tangled Up | Rescue | 10 | `!teleport location 23746` |
| Soldier | 1704 DEMOLITION: Taste of Their Own Medicine | Demolition | 8 | `!teleport location 23984` |
| Soldier | 1720 SWAT: Chain Lightning | SWAT | 12 | `!teleport location 29114` |
| Soldier | 1727 SECURITY: Securing the Eldan Artifact | Holdout | - | `!teleport location 28653` |
| Soldier | 1731 RESCUE OP: Alien Abduction! | Rescue | 15 | `!teleport location 24215` |
| Soldier | 1732 ASSASSINATION: The Roboticist | Assassinate | 1 | `!teleport location 28327` |
| Soldier | 1790 ASSASSINATION: MAU 9000 | Assassinate | 1 | `!teleport location 25549` |
| Soldier | 1791 HOLDOUT: Combat Training | Holdout | - | `!teleport location 25180` |
| Soldier | 1792 SWAT: Trouble Shooting | SWAT | 9 | `!teleport location 25182` |
| Soldier | 1805 FIRST STRIKE: Shaky Ground | Holdout | - | `!teleport location 25291` |
| Soldier | 1832 DEMOLITION: Rockhorde Eradication | Demolition | 9 | `!teleport location 25734` |
| Soldier | 1833 ASSASSINATION: Blacktalon | Assassinate | 1 | `!teleport location 25743` |
| Soldier | 1994 ASSASSINATION: Deathcap | Assassinate | 1 | `!teleport location 28424` |
| Explorer | 1688 EXPLORATION: Hidden History | Door | - | `!teleport location 24182` |
| Explorer | 1689 SCAVENGER HUNT: The Shiniest Shinies | Scavenger hunt | 3 | `!teleport location 23548` |
| Explorer | 1690 TRACKING: Primal Mutation | Power map | 3 | `!teleport location 23568` |
| Explorer | 1691 VISTA: Waterstair | Vista | 1 | `!teleport location 24414` |
| Explorer | 1746 SCAVENGER HUNT: Explosive Exploration | Scavenger hunt | 3 | `!teleport location 38432` |
| Explorer | 1747 SURVEILLANCE: Bouncing the Signal | Vista | 1 | `!teleport location 24395` |
| Explorer | 1764 CARTOGRAPHY: Ellevar | Cartography | - | - |
| Explorer | 1810 VISTA: Crumbled Glory | Vista | 1 | `!teleport location 25394` |
| Explorer | 1811 OPERATIONS: Shrine of the Masters | Activate checklist | 1 | `!teleport location 25422` |
| Explorer | 3044 EXPLORATION: Troubling Rumblings | Door | - | `!teleport location 38269` |
| Explorer | 3056 STAKING CLAIM: Ellevar | Area | 15 | `!teleport location 38170` |
| Explorer | 3145 TRACKING: They Call Him The Lopp | Power map | 6 | `!teleport location 41401` |
| Explorer | 3155 VISTA: Clearing the Lines | Vista | 1 | `!teleport location 41592` |
| Explorer | 3162 OPERATIONS: Ikthian Probe Data | Activate checklist | 6 | `!teleport location 41729` |
| Scientist | 1692 BIOLOGY: Ravenok Nesting Grounds | Scan | 100 | `!teleport location 25347` |
| Scientist | 1693 ARCHAEOLOGY: Forgotten Filtration | Scan | 100 | `!teleport location 24507` |
| Scientist | 1694 CHEMISTRY: Stoneridge Gronyx | Scan | 100 | `!teleport location 23685` |
| Scientist | 1695 BOTANY: Highland Aloe | Scan | 100 | `!teleport location 24504` |
| Scientist | 1702 ARCHAEOLOGY: Icons of Faith | Scan checklist | 6 | `!teleport location 23519` |
| Scientist | 1707 DIAGNOSTICS: Copperworth Irrigation | Scan | 100 | `!teleport location 23623` |
| Scientist | 1738 ANALYSIS: Ikthian Technology | Scan checklist | 8 | `!teleport location 28630` |
| Scientist | 1748 BIOLOGY: Mutated Wildlife | Scan | 100 | `!teleport location 24363` |
| Scientist | 1806 BOTANY: Weeping Bluepine | Scan | 100 | `!teleport location 25335` |
| Scientist | 1807 ARCHAEOLOGY: Eldan Answers | Scan | 100 | `!teleport location 25182` |
| Scientist | 1808 EXPERIMENTATION: Primal Engineering | Experimentation | - | `!teleport location 25360` |
| Scientist | 2007 ARCHAEOLOGY: Eldan Circuitry | Scan checklist | 4 | `!teleport location 28589` |
| Scientist | 3071 SPECIMEN SURVEY: Spider Sampling | Specimen survey | 7 | `!teleport location 25096` |
| Scientist | 3105 DATACUBE DECRYPTION: Ellevar | Datacube | 15 | `!teleport location 715` |
| Settler | 1737 EXPANSION: West Ellevar | Hub | 88 | `!teleport location 24254` |
| Settler | 1769 EXPANSION: East Ellevar | Hub | 96 | `!teleport location 24849` |
| Settler | 1818 EXPANSION: South Ellevar | Hub | 90 | `!teleport location 25587` |
| Settler | 1976 PROJECT: Vigilant Church Statue | Project | 20 | `!teleport location 27971` |
| Settler | 1979 PROJECT: Supply Port | Project | 20 | `!teleport location 28023` |
| Settler | 3053 CACHE: Lightreach Mission | Cache | 1 | `!teleport location 24288` |
| Settler | 3055 CIVIL SERVICE: Lightreach Mission | Civil service | 5 | `!teleport location 24251` |
| Settler | 3061 PUBLIC SAFETY: Water War | Public safety | 1 | `!teleport location 38381` |
| Settler | 3064 PUBLIC SAFETY: The Sentinel | Public safety | 1 | `!teleport location 38493` |
| Settler | 3065 CACHE: Supply Recovery | Cache | 3 | `!teleport location 38496` |
| Settler | 3066 CIVIL SERVICE: Mistymurk | Civil service | 5 | `!teleport location 25583` |
| Settler | 3068 CACHE: Core Samples | Cache | 6 | `!teleport location 24849` |
| Settler | 3069 CIVIL SERVICE: Alien Menace | Civil service | 5 | `!teleport location 24849` |
| Settler | 3070 PUBLIC SAFETY: Leviathan | Public safety | 1 | `!teleport location 38581` |
| Settler | 3123 PROJECT: Alien Adversaries | Project | 9 | `!teleport location 40641` |
