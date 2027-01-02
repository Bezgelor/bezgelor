# Settler projects and public safety: how projects work, and the group quests (design note)

Status: **projects changed** (2026-12-22, GitHub #2726, #993), **public safety not changed**. Evidence for the first
version of this note: the first path-interleave run of the Exile Medic Settler lane, levels 15 to 22 (episodes 57 and
123): 8 projects and 7 public safety missions, all unsupported. The bot plays the projects and reports what it cannot
do with the reason (`DayOne.SettlerPlan`).

## Projects (Infrastructure 21)

* Using the builder (`PathSettlerInfrastructure.creature2IdDepot`) starts the zone's project. A resource unit gives one
  stack (up to `maxStackCountResource00-02`) and its carry spell (`spell4IdResource00-02`); the next use of the builder
  takes them, and `count` stacks build the project for `maxTime` (`Zone.PathHooks`, `Path.Settler`; the values we
  chose are in [designed-values.md](designed-values.md), "Settler projects").
* **21 of the 43 project rows name no resource creature** (`creature2IdResource00-02` are all 0), among them every
  project of episodes 57 and 123. This note used to call them unplayable. The client links those the other way: the
  creature's activate spell is the project's resource spell, or its activation condition names that spell or the
  project (`tools/tbl_extractor/path_mission_targets.py`). Every project now has a creature for each of its resources.
* Captured resource units are used where they stand. A resource the zone has none of gets six on a ring round the
  builder (designed).
* A project that stands takes no parts from a Settler whose own mission is done; they keep them, and the builder says so.

### What the client needs to show a project

* `ServerPathSettlerInfrastructureUpdated` (0x0674) is enough. Its handler (WildStar64.exe 0x1403ed09d) stores the state
  and the percent on the project, and `PlayerPathLib.GetInfrastructureStatusForMission` (0x1406f02e0) reads only those
  two. For Built (2) it works out the time left as `maxTime` times the percent.
* With it a finished project shows "Remaining Resources" and the percent in the mission window
  (`PathSettlerMissions.lua`), and the time left in the path tracker for a Settler whose mission is done
  (`PathTracker.lua`).
* `ServerPathSettlerInfrastructureComplete` (0x0673, 0x1403ed10a) and `...Started` (0x0675, 0x1403ed0fa) each only raise
  a Lua event of the same name, with no arguments, and change no state. No add-on of the client registers for either,
  so the server does not send them.

### Not done

* The buildings a finished project puts up.
* Three projects whose builder was never captured and so does not stand in the world: missions 3093 (Wilderrun), 3259
  (Grimvault, Dominion) and 2378 (Halon Ring).

## Public safety (Sheriff 26): group quests

* The mission is its quests (`PathSettlerSheriff.quest2IdSheriff00-07`); `PathHooks.quests_changed/5` sets the bit when
  a Settler completes one while the mission is open. A quest completed before, on another path or outside the mission's
  zone, sets it when the character enters the zone as a Settler or takes up the path there (`PathHooks.entered/3`).
  `public_safety_test.exs` tests both in a real zone; there is no wire test.
* 44 of the 50 quests are "[GROUP 2+]" quests (WANTED elites, "Topple the Colossus"); all seven Exile 15-22 missions
  are of that kind. The bot plays alone and takes no group quest, by an earlier decision, so it reports them.
* The 6 solo quests (1806, 1807, 1808, 2905, 7734, 7735) are left to the quest loop; a mission is credited
  there at the hand-in, or when the loop next enters the mission's zone as a Settler.
* Needed to cover the rest: a group of bots (a different harness), or a decision to let a bot at much higher level take
  a group quest alone. Neither is made here.
