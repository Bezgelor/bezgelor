# Explorer scavenger hunts, doors and activate checklists: what the data cannot play (design note, server gaps)

Status: the clue types were corrected on 2026-12-15 (hunts, below); the other gaps are **not changed**. The day-one bot plays Explorer vistas, areas, doors, scavenger hunts and cartography
(`DayOne.ExplorerPlan`, `DayOne.SettlerPlan`) and reports the missions the server cannot credit as
`path_mission_unsupported` with "server gap" in the detail. This note records what is missing. Evidence: the first
path-interleave run of the Exile Medic Explorer lane, levels 15 to 22 (episodes 49 and 120), where 7 hunts and 5
doors came back unsupported and one activate checklist (3205) stuck; counts below are over the whole path data,
each mission in the world of its episode, from `ExplorerPlan` (tests in `explorer_plan_test.exs`). A hunt is counted
under the first gap the plan meets (start creature, then clues in order), so its other gaps are not in the counts.

## Scavenger hunts (13): 47 of 56 can be played

The server starts a hunt on activating its start creature and solves a clue on a kill (CreatureDrop, type 0), an
activation (ActivateCreature, type 1) or a search within the clue's radius (Dig, type 2) (`Zone.PathHooks.hunt_unit/7`,
`search/4`). The numbers are the client's own: it registers `PathMission.ExplorerScavengerClueType_CreatureDrop` as 0,
`_ActivateCreature` as 1 and `_Dig` as 2 (WildStar64.exe `0x14067b41b` to `0x14067b474`).

**Corrected (2026-12-15).** The server had types 0 and 1 the other way round, and an earlier version of this note asked why
20 "kill" clues named crates, lockboxes and mounds: they are ActivateCreature clues. The data agrees in every case that can be
checked. Clue texts of type 0 say "Slay the bird" and "Kill Gnarlfoot Razortails", and their units have no activate spell;
no unit named by a type 1 clue and spawned is a fighting one, and many of their descriptions say "Scavenger Hunt - Activate
Target". With the types swapped, 12 hunts could be credited, and only the two that are all digging (1309, 1956) without using a
hostile unit that the client offers no use for. With them right, 30 can, the 12 among them, and no hunt lost its way to the end:
311, 700, 792, 816, 843, 879, 881, 1132, 1140, 1156, 1189, 1309, 1325, 1338, 1385, 1689, 1701, 1716, 1746, 1843, 1853, 1949,
1954, 1956, 2094, 3059, 3062, 3165, 3169 and 3234.

**Clues whose row leaves the unit out (2026-12-23).** Eight activate clues have creature 0 and target group 0 while a unit
made for the hunt stands at their place. The server now takes that unit (`Path.Explorer.clue_units/0`, listed with its basis
in designed-values.md), which makes six more hunts playable: 787, 815, 880, 1483, 2082 and 2311. 796 and 831 have their
unit too but still lack another one (796 the Secured Chest of its first clue, 831 its start creature).

**A clue's unit from an archived page (2026-12-23).** The second clue of 713 names no unit either, and none stood there. The
archived Jabbithole page of the Slush Crate names the hunt and shows where players saw the crate, so six crates (22310)
stand inside the clue's circle, and 713 can be played.

**Farside (counted 2026-12-23).** World 1421 has its units since 2026-12-14 (`creature_spawns_jabbithole.json`), but this
note still listed its five hunts as without a start creature. They can be played: 1583, 2274, 2310, 2356 and 2959.

**Units of five more hunts (2026-12-28).** The warpigs of 2204 and 2382 ("Searching For Scrap") stood there all along: their
clue's target group is of type 9 and lists unit name ids, which the server read as a spider of Celestion and a hologram
(`BezgelorData.UnitNameGroups`). 3209 gets its Chua Stink Bomb (GitHub #3873), 3090 its start creature, and 3090 and 3094
their Wandering Corruptlings; no capture and no archived page has them, so each stands in the middle of its clue's circle
or on the nearest free ground.

**A started hunt stays started (2026-12-15).** The client reads a hunt as Started from state flag bit 30 of the mission
(GetMissionState `0x14056b410`), fires PlayerPathExplorerScavengerHuntStarted when the bit comes on (`0x14056b690`), and shows the
clue list, the clues' proximity and the dig button only for a started hunt. The server sent no such bit and forgot the hunt when
the player left the zone. It now saves and sends the bit and sends the open clues again on entry. A hunt begun before this
change is started again at its start creature; its solved clues are kept.

Two activate clues (792 clue 0, 881 clue 0) name objects without an activate spell ("Disturbed Snow Mound", "Submerged Locker"). The
server credits a plain use of them (ClientActivateUnit). By its code the client offers one to an Explorer on every unit of an
open clue (WildStar64.exe `0x140571850`); it has not been tried in a client.

The rest cannot be finished, each counted under its first gap:

* **Start creature without a spawn (5 hunts):** 831, 868, 2234, 2268, 3092.
* **Clues that name no creature (3 hunts):** 796, 2536, 3135. 796 has an activate clue with creature 0 and target
  group 0 whose unit stands nowhere in its world. 2536 and 3135 have a kill clue whose target group names a faction
  (type 3), which `target_group_creatures/1` does not read.
* **Clue creatures without a spawn (1 hunt):** 2335.

## Doors (12): 19 of 36 could be played (2026-12-15)

Activating or killing one of a door's targets completes it (`Path.Explorer.door_targets/1`). A door without targets can
complete in its inside zone (`Path.Explorer.door_inside?/2`, 2026-12-27); `door_by_entrance?/2` says when the use of its
entrance completes it.

* **8 doors name no creature**: no activate or kill group, and entrance rows whose surface creature is 0 (entrance types 1 and 3
  by place only), e.g. 704 (door 4) and 1339 (door 36). There is nothing to use; the zone inside
  (`worldZoneIdInsideMicro`) can complete such a door (`Path.Explorer.door_inside?/2`). `creature2IdMicro` is not modelled.
* **9 doors name creatures with no spawn** in the episode's world.

## Activate checklists (17): units counted once

Mission 3205 wants six units of creature 53771; the world has four spawns. A checklist counts a unit once, and again after its
respawn period (a designed 300 s when the spawn has none), so it needs a wait longer than the 300 s path slice. The bot reports
the stuck mission with that reason (`ExplorerPlan.checklist_hint/2`); it does not wait for a respawn inside a slice.
