# Soldier beacons, the SWAT tool, and the Skywatch hologram

Three findings from the 2026-10-14 client test (Exile Soldier, level 14,
Galeras and Thayd).

## 1. "SWAT: EMP-athizing with Spiderbots" didn't start

**The mission.** PathMission 3181, Soldier, type 7 (SWAT), episode 51
(Galeras, WorldZone 29), Exile only. PathSoldierSWAT 131: TargetGroup 8175
(Creature2 18901 "Crimson Spiderbot"), count 9, VirtualItem 954 (the
"EMP Gun" icon). Unlock text: "A horde of lonely spiderbots is wandering outside
our walls. Go show them some EMP-athy with this EMP gun!" Its beacon is
Creature2 53559 (named after the mission, `pathMissionIdSoldier` 3181, visible to
Exile only: prerequisite 19, BaseFaction 167).

**What the client sent.** Dev log, 13:00:38 to 13:00:47: ClientEntitySelect,
then four ClientActivateUnit (4 bytes, the unit id): the F key on the beacon.
Nothing in the info log answered them.

**Cause.** `Zone.PathHooks.activated/5` handled only holdout beacons (type 0);
every other Soldier mission's beacon (Assassinate 4, Demolition 5, Rescue 6,
SWAT 7: 181 missions, every one has a beacon) was ignored, silently.

**What the client expects** (decompiled client, read with capstone):

* The beacon's activation. The unit activation builder (`0x140479560`) asks,
  for a Soldier, `0x140570810` about the unit's mission. For a non-holdout
  mission that function returns 2 when the mission is complete, 3 when it is
  started, and 1 otherwise; only 1 (and 4, a holdout state) gives the unit an
  activation entry, which is what the client draws as "F - Activate Beacon"
  (LocalizedEnum 2084 ActivationPrompt_SoldierBeacon). So retail's answer to the
  F key is the mission becoming Started: then the beacon has nothing to offer.
* The tool. PathMission GetSpell (`0x140680ec0`) returns a spell only for a
  mission at least Unlocked, looked up in the client's spell shortcut list under
  (reason 0, mission id) (`0x1403ba420`). That list is filled by
  ServerQuestSpellShortcut (0x0176; its handler at `0x1403b9fb0` is the only
  writer, case 0x0176 of HandleGameMessage). The path tracker draws the spell as
  a button (PathTracker.lua: `pmMission:GetSpell()`, `ListItemSpell`, an
  ActionBarButton of content type TSMBar) for Soldier missions.
* No client table links a mission to its spell. The Spell4 rows are tagged with
  the mission in their designer descriptions: 58012 "M3181 - Galeras - T1 -
  SWAT - Emp Gun swap - base" (Path - Soldier spell type 43, 20 s cooldown,
  30 m, a Proxy of 58009 on the target and a 2.5 s outfit swap on the caster:
  the gun) and 58009 "Emp Effect - proxy" (a 3 s stun, a 10 s Vulnerability CC
  state, a 15 s fluff aura: "Blast the target with an EMP, causing their systems
  to temporarily shut down. The target will be in a state of vulnerability.").

**Fix.**
* `PathHooks.soldier_beacon/5`: the beacon (ClientActivateUnit or
  ClientActivateUnitCast) of an Assassinate, Demolition, Rescue or SWAT mission
  open for the Soldier calls `PlayerPaths.start_mission/2`: started flag set,
  saved, ServerPathMissionUpdate; again on a started mission only resends the
  state; nothing for a completed mission or another path (logged at info).
* `PlayerPaths.mission_shortcuts/1` and `sync_shortcuts/2`: a started,
  unfinished SWAT mission's tool spell goes on the path tracker
  (ServerQuestSpellShortcut reason 0, source = mission id), sent again at every
  world entry, removed when the mission completes or the path changes.
* ClientCastObjectiveAbility casts it while it is on the tracker
  (`Zone.Instance` `cast_objective_ability`).
* Data: `tools/tbl_extractor/path_mission_targets.py` writes `soldier_missions`
  (beacons and the derived tool spell, each with provenance and basis) into
  `path_mission_targets.json`; `BezgelorData.Paths.soldier_mission/1` and
  `soldier_mission_for_beacon/1`.
* Credit is unchanged: a kill of a target creature counts (9 Crimson
  Spiderbots). The EMP stuns and makes them vulnerable; whether retail counted
  only spiderbots hit by the EMP is not in the data (open question).

Logging: `[Path] Character N started path mission M at its beacon`, `... tool
spell S on the tracker`; telemetry `[:bezgelor, :path, :soldier, :started]`;
events `path.mission_started`, `path.tool_spell`.

## 2. "F - Activate Beacon" stayed on the screen

**Cause.** The same: the mission never became Started, so the beacon kept its
activation entry, and the client kept offering it. The HUD prompt
(HUDAlerts/HUDInteract.lua) is hidden only when the client's interactive unit
becomes nil (or on a world change); the interactive-unit update
(`0x1403971c0`, the only site firing `InteractiveUnitChanged`) falls back to the
player's current target when nothing is near, without a range check, as long as
the target still has an activation entry, so a targeted beacon kept the prompt
wherever the player went. With the mission Started the beacon has no entry and
the prompt goes. The same fault affected every Assassinate, Demolition, Rescue
and SWAT beacon; all are fixed by the same code. Holdout beacons were already
handled (they start the holdout script).

## 3. Skywatch: the Stormwing Striker in the Holographic Data Transmitter

**Data.** Creature2 23679: `uiFlags` 0xAF, exactly the display flags of the
object archetype (6,934 of the 7,599 rows with 0xAF are archetype 29; 0x20 hides
the nameplate), and the same as the Holographic Data Transmitter's (23682,
which also carries an attached visual, Spell4VisualGroup 14066); a fighting
Stormwing Striker (23953) has uiFlags 0 and the aggressive flag 0x4. Scale 0.55
(other Stormwings 0.7 to 1.4); visibility prerequisite 26701 (quest 4733
"Skywatch Must Hold" not taken, shared with the XAS Researcher). Its display is
the ordinary Falkrin model (Creature2DisplayInfo 21650, shared with a dozen
Falkrin), so the hologram look is not in its model; nothing in the tables
gives it a hologram material or aura. The capture (NexusForever, Galeras.sql)
has it as a NonPlayer unit with factions 278/278 at (5744.245, -865.643,
-2525.666), and the transmitter at (5744.211, -867.251, -2525.755): the same
x/z within 0.1 m, 1.6 m above the device's base: standing on the projector.

**Why it looked sunk into the device.** We send creatures NexusForever's
StateDefault; the client then derives the Walk state bit 0x100 and lowers the
unit onto the terrain (movement tick `0x1405b5070`,
docs/research/2026-10-09-client-error-logs.md), 1.6 m down, into the device.

**Fix (designed, `Zone.SceneProps`).** A creature with a visibility
prerequisite, all of uiFlags 0xAF and a non-object archetype is a scene prop:
not attackable (never aggroes, fights back or takes damage) and sent with the
explicit state (SetState 0, no Walk bit) so it stays at its captured height.
24 creatures, 179 captured spawns match: the dead and the prisoners of scenes,
an apparition, a deactivated agent, the Striker; none is a kill objective. The
faction stays 278 (what retail sent); if the client lets a player target it, the
server refuses the attack. Issue #389.

## Tests

* Oracle: `apps/bezgelor_protocol/test/client_oracle/quest_packets_test.exs`
  (ServerQuestSpellShortcut 58012 / reason 0 / 3181, add and remove, accepted
  whole and refused cut short); `scene_props_test.exs` (the Striker's
  ServerEntityCreate with SetState and its captured height, accepted).
* Zone, every packet through the oracle (`path_missions_zone_test.exs`, "Soldier
  beacons"): F on the SWAT beacon starts 3181 (state 1) and puts 58012 on the
  tracker; the tracker cast starts the spell; F again only repeats the state;
  nine spiderbot kills complete it and remove the tool; a completed mission's
  beacon does nothing; no cast before the start; a non-Soldier starts nothing.
* Rules (`mission_rules_test.exs`): beacons to missions, start, tool spells
  (3181, 716; none for Demolition 665).
* `scene_props_test.exs`: the rule on the Creature2 rows; the captured Skywatch
  spawn is not attackable and doesn't aggro.

## Open questions (client)

1. Does the "F - Activate Beacon" prompt go away as soon as the mission starts?
   (If the client recomputes the beacon's activation only on some other event,
   it may need walking away and back.)
2. Does the EMP-athizer button appear on the mission in the path tracker, and
   does pressing it cast (the server expects ClientCastObjectiveAbility; if
   nothing happens, the dev log shows what the client sent)?
3. Did retail count only spiderbots hit by the EMP? Here any kill counts.
   (2026-12-30: not answered for 3181. Recordings of other SWAT missions, all from the 2014 beta, show the count
   move with the tool and not with a kill: 3187 "Serum for the Soul!", whose targets live
   (https://www.youtube.com/watch?v=cSa5NMVEUPU&t=33), 1333 (https://www.youtube.com/watch?v=awIx49kWsW0&t=27) and 1711
   (https://www.youtube.com/watch?v=xxmGd8y-ACY&t=19), one for each use. Only 2424, whose targets cannot be killed, counts
   that way here: docs/design/designed-values.md, "Soldier beacons and SWAT tools".)
4. The Striker: does it stand on the transmitter now, and can it be targeted?
   Does it look like a hologram (it has no hologram material in the data)?

## Client test checklist (issue #397; Skywatch: #389)

Tester: Exile, Soldier (`!path activate soldier`, and `!path unlock soldier`
first if refused), level 14 or more (`!character level 15`).

1. `!teleport location 42096` (Galeras, "SWAT: EMP-athizing with Spiderbots").
   Open the path log: the mission is listed, not started.
2. Find the beacon (named after the mission) and press F. Expect: the prompt
   goes away, the mission shows as started in the tracker, with the EMP gun
   button beside it. Walk around: no "F - Activate Beacon" anywhere.
3. Target a Crimson Spiderbot and press the tracker's gun button: a 2 s cast,
   the spiderbot is stunned. Kill nine spiderbots: 1/9 ... 9/9, mission
   complete, the gun button goes.
4. Go back to the beacon: no prompt. `!path` lists 3181 complete.
5. Any other Soldier beacon (Assassinate, Demolition, Rescue) in Galeras or
   Algoroc: F starts its mission and the prompt goes.
6. `!teleport transmat Skywatch`, walk to the Holographic Data Transmitter: the
   small red Stormwing Striker should stand on the device (in its projection),
   not sunk into it, with no nameplate. Try to target and attack it: it should
   not take damage or fight.

## Follow-up (client test, same day)

**The beacon lost its prompt and path marker.** Not the scene-prop rule: the
beacon (53559) has uiFlags 0x2F and archetype 29, so it never matched. The dev
database showed mission 3181 started with 1 of 9 at 15:17:23, the moment the
tester killed a Crimson Spiderbot: the first version counted kills before the
beacon and set the started flag, and the client offers a beacon only for an
unstarted mission. Now a Soldier mission with a beacon counts nothing until
the beacon started it (`Missions.awaits_beacon?/2`). The tester's own row
(character 1, 3181, started, 1/9) is left as it is: `!path mission reset 3181`
gives the beacon back.

**The scene-prop rule was too wide.** It also caught 15 creatures (155 spawns)
that players use: prisoners and corpses with activate spells, and a scan target
(Incubating Silverscale Tidebreaker). It now also requires nothing to use (no
activate spell or text, activation flags, interaction context, quests, trainer,
station, taxi, archive unlock, path mission link) and not a path mission unit
(`BezgelorData.Paths.path_unit?/1`): 9 creatures, 24 spawns. Tested: the
beacon's ServerEntityCreate has no scene-prop mark, keeps StateDefault, is
byte-identical to the unmarked packet and is accepted by the client's parser;
no Soldier beacon, holdout unit or datacube is a scene prop.

## Follow-up 2: `!path mission reset 3181` crashed the client

**What the reset sent** (before this fix, in order): ServerPathInitialise,
ServerPathEpisodeProgress for every episode with progress, the current
episode's ServerPathEpisodeProgress (3181 fresh), ServerPathSetCurrentEpisode,
then ServerQuestSpellShortcut removing 58012 (reason 0, 3181). Each message
parses (oracle). The crash is in what the client does with them: the
ServerPathInitialise handler (`0x1404927d0`, case 0x06BC) allocates a new
player path object and deletes the old one with all its PathMission objects
(virtual destructor on `[0x140c65970]`), and the path tracker's tool button
(TSMBar content = the old `pmMission`, PathTracker.lua `SetContentId`) still
pointed at it; the shortcut removal then fires `PlayerPathMissionUpdate`, and
the tracker reads the freed mission. Retail never reset a path mid-session
with a mission tool on the tracker; the client clears its spell shortcuts
itself on a world change (`0x1403ba4a0` from `0x1403b6de0`).

**Fix.** `reset_mission/2` saves the fresh mission and sends only the tool's
removal (the mission is still known to the client); the client sees the reset
at the next map entry, and the command says so. Tool removals now go out before
the mission update (completion) or the path log (path change, unlock) that
causes them. `!path mission complete` sends the removal, then the completing
update, then the rewards: no path log.

**Character 1.** The crashed reset had already saved 3181 as new (0 of 9, not
started; checked in bezgelor_dev at 22:46:42 UTC), so logging in again shows the
mission unstarted and the beacon usable. No database change is needed.

## Follow-up 3: the beacon worked but "the mission didn't start"

Client test: F on the beacon played its activation (a hologram rose out of it
and saluted); the server started 3181 and sent the tool; the tester saw no
sound, no attackers and no tool. What the client needs, from its code:

* **(a) The tracker's "started".** ServerPathMissionUpdate (handler
  `0x14056f150` -> `0x14056ded0` -> setter `0x14079d700`) stores completed at
  mission +0x24, the objective flags at +0x1c and the state flags at +0x20;
  GetMissionState (`0x14056b410`, vtable +0xd0) gives types 4 to 7 Started (3)
  when state flag bit 0 is set (vtable +0x58 returns +0x20); `IsStarted` is
  state == 3. The oracle shows the client decodes our update as id 3181,
  completed 0, flags 0, state 1. So the mission is Started in the client; there
  is no other state bit.
* **(b) The salute.** The beacon (Creature2 53559) has no activate spell; F
  sends ClientActivateUnit, and the rising, saluting hologram is the client's
  own beacon animation. No cast is involved.
* **(c) Waves.** No. PathSoldierEvent rows belong only to holdouts (type 0,
  objectId = event); a SWAT mission's objectId is its PathSoldierSWAT row
  (target group and count). No attackers spawn for a SWAT mission: the
  spiderbots are already in the world, and the player hunts them with the tool.
* **The missing feedback.** ServerPathSoldierTriggerOrdersTextOnUnit (0x0677)
  was never sent. Its handler (`0x1406122b0`) takes the mission and a unit,
  checks that the unit's Creature2 `pathMissionIdSoldier` is that mission (so
  the unit is the beacon), and has it say the mission's SoldierOrders text
  (3181: "The spiderbots are all over the place, get out there and cause some
  havoc with the shiny new gun. Show them we can EMP-athize with 'em."). This
  is the beacon's answer at the start; it is now sent with the started update.
* **(d) The tool.** ServerQuestSpellShortcut is unpacked as spell, reason,
  source, add (`0x14008dd40`, oracle-checked); its handler files the entry
  under (reason 0, 3181) and fires `PlayerPathMissionUpdate`; the tracker
  rebuilds the mission, and GetSpell (state >= 2, then vtable +0x08 = the
  mission id, `0x140575860`) finds it. Static analysis shows nothing missing.
  The tracker draws the tool as an action button exactly over the mission's
  icon (PathTracker.xml `ListItemSpell`, 8..32 px, over `ListItemIcon`, 10..30),
  so it shows as the mission's icon turning into the EMP gun, not as a new bar
  button; it is hidden with the mission when the tracker filters it out.
  Open: check that in the client.
