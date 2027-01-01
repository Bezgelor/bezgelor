# Shiphands: the six remaining missions (2026-10-13)

Shiphands (the final client calls them expeditions) are the 1 to 5 player instanced missions of the group finder. Evil from the Ether and Outpost M-13
were built first (`docs/research/2026-10-11-matching.md`); this pass builds the other six. Fidelity levels are those of master-plan section 11
([How we test instances](../community/instance-testing.md)). Which mission reached which level:

| Mission | World | Event | Entry level | Level reached |
|---|---|---|---|---|
| They Came from Fragment Zero! | 3180 | 680 | 6 | Fragment Zero: Level 2 |
| Infestation | 1232 | 95 | 19 | Infestation: Level 2 |
| Rage Logic | 1627 | 213, 214 | 27 | Rage Logic: Level 1 |
| Space Madness | 2149 | 390 | 31 | Space Madness: Level 1+ |
| Deep Space Exploration | 2188 | 447 | 33 | Deep Space Exploration: Level 1 |
| The Gauntlet | 2183 | 446 | 41 | The Gauntlet: Level 1 |

Level 1+ is Level 1 with some Level 2 parts (Space Madness: its waves come one after the other). Level 1 means: the entrance, the whole objective chain with its credit rules, the creatures of each step, the bosses with their retail abilities and health, completion with the medal
and the reward, no lockout. Level 2 adds the mechanics the sources document. Every mission also has the ability kits of its main trash creatures that the archived pages list (`trash` in the documents: the Skeech, the parasites, the nightmares and livestock, the Ragebots, the Steelfin, the Gauntlet's contestants and Darkspur), cast in the rotation described in the designed values. Level 3 (timings checked against video, a simulated group) has not been done for any of them. Evil from the Ether
and Outpost M-13 stay at "1 to 2". The two Level 2 missions were chosen as the ones a levelling player meets first (Fragment Zero at 6 and Infestation at 19); the other four are complete runs that
a group can finish, with the limits listed below.

## Sources

* **Client tables** (`$XDG_DATA_HOME/bezgelor/client-data/DB`, read with `tools/tbl_extractor`; derived): `PublicEvent` and `PublicEventObjective` (the events and their 12 to 38 objectives each), `TargetGroup`,
  `WorldLocation2` (the anchors), `Creature2` (the descriptions name the world and the event: `W2149 - PE390`, `Shiphand: Space Madness`, `[SH6-CBC] Shiphand Six`), `Spell4` and its telegraphs and effects,
  `MatchingGameMap` (the queues: 72, 79 and 115 for Fragment Zero, and so on for Normal, Veteran and Prime).
* **Archived Jabbithole** (Wayback Machine; reference): the seven event pages (objectives, NPCs, levels) and 516 NPC pages of the shiphand zones (health, level, rank, the game version a page was last
  seen in, and the ability list with Spell4 ids). Facts only are kept, in `tools/research/shiphand_jh.py`, rebuilt from the page cache by `shiphand_jh_build.py` (`tools/ground_truth/harvest.py` fetched the
  pages, 2 s apart). Event pages: `jabbithole.com/public-events/shiphand-infestation-95`, `shiphand-rage-logic-213` and `-214`, `shiphand-space-madness-390`, `shiphand-the-gauntlet-446`, `deep-space-disappearance-447`,
  `they-came-from-fragment-zero-680`; the NPC pages are `jabbithole.com/npcs/<name>-<zone id>` (25 Infestation, 94 and 96 Rage Logic, 121 Space Madness, 141 to 144 Deep Space, 133 and 134 the Gauntlet,
  277 to 280 Fragment Zero), each with the snapshot date in `shiphand_jh.py`.
* **Patch notes** (Dulfy's 2014 notes and the fandom archive's, in the ground-truth cache; reference): 2014-07-01 ("Shiphand instances will now use the rallying system"), 2014-07-15 (the livestock
  objective of Space Madness could not be completed), 2014-07-31 (players are teleported to the start of the gauntlet), 2015-05-05 (the Roandoe and Roanstag pursue further; a flashlight on a ledge in
  Fragment Zero), 2015-09-29 Reloaded (shiphands renamed expeditions; each expedition's quest placed inside; Matron's new look; the Dance Off prompt 8 s; the Cryo-Tranquilizer; security cameras cannot be
  damaged; the veteran medbay holdout boss always spawns).
* **The fandom wiki page "Shiphand Missions"** (reference): 1 to 5 players, 15 to 45 minutes, they scale with the group, they are repeatable, the first is at about level 6.
* **NexusForever's world database** (derived): the map entrance of each (`Instance/Expedition/*.sql`); nothing else exists for these maps.

No guide (Dulfy, Fandom) for these missions survives in the archives we have; so the order of the steps is read from the tables, and said to be a guess.

## What was built

Every mission is a data document (`apps/bezgelor_data/priv/data/instances/<slug>.json`: spawns by phase, encounters, trash, a `shiphand` block), an event definition in
`public_event_expeditions.json`, and two two-line scripts (`Scripts.Shiphand`, the shared map script; `Scripts.Shiphand.Phases`, the event script). Nothing in the code names an objective, creature, spell
or place: the ids are in the data (#242). The generators are `tools/research/shiphand_<mission>.py`; each record carries `provenance` and `basis`.

### They Came from Fragment Zero! (Level 2)

Look for Freight Supervisor Lola's missing crew on an asteroid the Skeech infest: follow the friendly Skeech into an ambush, then follow the Life-Overseer's projections through three wings in turn (the
Incubation Complex with Prototypes Alpha, Beta and Delta; the Biomatics Chamber with Project "Matron"; the Creche with the Life-Overseer) to Captain Hugo, and run back to the ship with him.
Optional: the Skeech hordes, ten cargo crates, the two lost recordings, 30 Xenobite eggs, the three defence panels, the 30 minute timer (gold needs all).

Level 2: Fragment Zero's low gravity and space helmet on every player; the ambush root (6 s); eggs let hatchlings out; the surface refills while the hordes are the goal; Hugo's escort run with Escape Skeech
at four anchors; the Skeech's ability kits (Shaman, Fighter, Berserker, Exploder, Trapper); the five bosses' archived abilities and health (3,012 for a prototype or Matron at level 6; the veteran 86,744 to 117,596).

Not built: the veteran objectives (Black Box, the 50 to 250 horde counts, 100 crates), the Pell cinematics, the forcefield doors and the Gronyx wing's security beams, Life-Overseer's Boon, the speed,
regeneration, absorption and critical buffs.

### Infestation (Level 2)

Close three vents on the Blue Sparrow, board the X-82 cargo ship, seal six hull breaches (rescuing trapped shiphands), kill the Lumbering Parasites, find medical supplies, find and defend the medical bay,
kill the Cyclopean Parasite. Optional: the rescue, healing four contaminated shiphands, six cargo containers, the 18 minute timer.

Level 2: open vents contaminate (Bio Contamination) until closed; the medical bay is attacked in packs while its fiend lives; the Lumbering Parasite, Lashing Horror and Scuttling Shredder kits; the
Cyclopean Parasite's abilities and health (32,993). The holdout's fiend is a veteran row; on normal a Lashing Terror stands in (designed). Not built: the Bartlett vignette, the explosive decompression,
the corrupt vending machine (Creature2 36472, in no objective), the journals.

### Rage Logic (Level 1)

Two events in one world: choose a speeder on the Positron and drive it through the lower hatch (213, `Scripts.RageLogicSpeeders`), then the assault on asteroid DU-23 (214). From the start: 50 Ragebots (783), the three thrusters (784) and the optional scanners.
The Overseerbots (1499, optional) come when the 50 are done, the way into the factory (786, the whole group) when they and the thrusters are; its door is shut until the group is there. In the factory: six machines, 20 defenders and the
optional Drillers together; then the signal relay, the teleporter to the corridor before Axiom's control room, Axiom. The order is a player's account of the retail mission; the creatures stand
where the Jabbithole archive's players saw them on normal (`tools/research/shiphand_rage_logic_spots.py`: 2,163 sightings), which agrees with the client: target group 12644 of objective 783 lists
the surface's creatures only. The three Overseerbots have to fall within a minute of each other (the client: "within a few seconds"), and the Drillers are hacked with the tracker's ability (Spell4 43616) and then
fight the Ragebots, one at a time (`Scripts.RageLogicAsteroid`). The teleporter's spell 35942 names WorldLocation2 24962, the far end of the corridor from Axiom. Each speeder has its own bar (ActionBarShortcutSets 311, 398, 399), and the Scanners fly. On veteran, 100 rammed
Ragebots (4688) are optional too. The three cinematics (the arrival, Axiom's entrance, the departure) are rebuilt from the client's models, and Axiom's Smash N' Trash brings debris and Trash Crawlers down (`Scripts.RageLogicAxiom`). Not built:
the broadcast transmitter (4691, a veteran boss), the infected Freebots' objective (788, flag NotRequired, not in that account).

### Space Madness (Level 1+)

Venture Labs' station has gone mad: the captain and the major, the airlock, the panicked workers, the lab, the hazmat suit, the lab's four waves of hallucinations (the last Exact Change 3.0, a vending
machine), the livestock, the air scrubbers' six waves (a fire, electric or shadow theme drawn at random, its boss in the sixth), the engineering computer. The waves are the Level 2 part: one after
the other, each counted when it is cleared (`holdouts` of the document's `shiphand` block), and the Hookfoot, Eye, Buzzbing, Frizlet, livestock and Fire Establisher kits. Not built: the sanity meter and
the hazmat protection, the vents and showers, Rowsdower explosions; wave 1 of each theme and the lab's waves 1 and 2 are guesses. The station's doors work as
recordings show them: some stand open, some open for who comes near, the airlock's inner one when the group is in the airlock (`doors` of the `shiphand` block, `Scripts.Shiphand.Doors`).
On veteran an escaped experiment stands in the lab during each of its first three waves and is collected by using it (4709 to 4712, `collects` of the block); the medal does not ask for them.

### Deep Space Exploration (Level 1)

The Galactic Observer is abducted by the Steelfin's Steel Serpent: life support while the ship stands on end, the hatch, the lasers, the specimen cells, the Steelfin forces, Captain Rotfin, the crew,
the cortex, the escape hatch; the upside-down ship's engine room (valves, Riptide the Stone Serpent), the restabilizer; the crew at the Starlab. The group is teleported between the four places.
Optional: Clamp's parts and his assembly, the clogged engines, eight frozen Terramaws, Irontide, the 50 minute timer. Not built: the ship transitions as effects, the vents, laser fences, cages, the
maintenance drone, the Ikthian guns. The doors work as recordings show them: some stand open, most open for who comes near, and the Airlock Hatch is the ship's own shut door, which the players
open (`doors` of the `shiphand` block, `Scripts.Shiphand.Doors`).

### The Gauntlet (Level 1)

A game show: Pilot Taboro (objective 1821, the one with the client's start flag 0x1), the shuttle's airlock (1818), the flight to the Proving Ground, the Bash Brothers, the electrified room, the Handler, the Swarm Pit's waves, the Chamber of Choices, Faction Friction, the Main Event's three
rounds, the judges. Optional: rescued contestants, ten golden skulls, an endorsement, the 20 minute timer. Not built: the penalty boxes, the dance-off, the Splorg trial, score tokens, the Charnel Chamber, the
other fights the tables hold, Brick Braggor's veteran fight.

## Logging, events and the portal

* Logging: `[Shiphand]` (a mission starts and ends with its medal, time and deaths; an escort sets off), `[PublicEvent]` for the objectives, `[Script]` for failures. Telemetry
  `[:bezgelor, :shiphand, :started | :finished | :wave | :escort]`; the event stream gets `instance.completed` per player (difficulty, duration, medal, deaths, outcome) and the encounter events
  (`encounter.phase | defeated | reset`) of every boss.
* Admin: the running instances (shiphands included, from the instance documents) are on `/admin/instances`, the queues and matches on `/admin/matching`, a script's state and errors in the
  script list; GM commands `!instance enter <world>`, `!event advance <event> <objective> <n>`, `!script damage`. The public catalog (`/features/dungeons`) lists the six, with a plain line each.
* The `shiphand` block of a document can be edited as data: a wave's pack size, cap and interval, a holdout's waves, an aura's range, an escort's path.

## Designed values

Every choice that is ours is in [designed-values.md](../design/designed-values.md), "Shiphands". The main ones: where creatures stand; the order of steps where the tables do not say; the boss rotation
(archived ability lists in the page's order, the first cast at 5 s, one special every 4.5 s); the damage scale (0.08, the dungeons'); the medal rule; the Level 2 mechanics' numbers.

## Tests

* `apps/bezgelor_world/test/shiphand/*_test.exs`: the data of all six (valid documents, definitions that name their event's objectives, every phase has creatures, every creature and spell exists, bosses are
  bound), and a zone test for each mission that plays it from its first step to its last in a real zone instance (the oracle checks every packet the player's connection receives), with the Level 2
  mechanics of Fragment Zero and Infestation.
* `apps/bezgelor_world/test/e2e/shiphand_session_test.exs`: a headless client completes Fragment Zero over the wire, five bosses through their encounters, a gold medal.
* `test/bezgelor_world/public_event/public_event_test.exs` lists the new worlds.

## Client test checklist

As the Exile Warrior "Tester" (level 3; use `!character level 40` for the later missions). Enter with `!instance enter <world>` or the group finder (Matching, Expeditions), or the open-world door where one is
listed. Then, for each mission:

1. Fragment Zero (`!instance enter 3180`, doors: Deradune, Algoroc, Ellevar, Celestion "Transport to Fragment Zero"): you feel light (low gravity); walk south to the first search; the ambush roots you
   for 6 s; follow the projections through the three wings; smash eggs (hatchlings come out); kill the five bosses (watch their telegraphs); talk to Hugo and run to the ship with him; the end window shows the medal.
2. Infestation (`!instance enter 1232`; doors: Galeras and Auroria "Transport to Blue Sparrow"): the vents hurt until you close all three; breaches; parasites; the medical bay's waves; the Cyclopean Parasite.
3. Rage Logic (`!instance enter 1627`): board a speeder on the Positron and drive it through the lower hatch; you land on the asteroid with it; ragebots, thrusters, the factory, the relay, the teleporter, Axiom.
4. Space Madness (`!instance enter 2149`): the airlock and the lab open as you come near; the lab's four waves follow one another; the livestock; the six waves of the air scrubbers (a theme and its boss); the engineering computer.
5. Deep Space Exploration (`!instance enter 2188`): the doors open as you come near; gather and talk on the Starhelm; you are taken from place to place; the Steel Serpent; Riptide; the Starlab.
6. The Gauntlet (`!instance enter 2183`, door: the Nightflare Ladder in Malgrave): talk to Taboro, then step into the shuttle's airlock; you land in the Proving Ground; the arenas; the judges.

Things to look for: creatures that stand in walls or in the air (the positions are guesses), a step that does not advance (the objective text says what it wants), a boss telegraph that is wrong, a teleport
that lands nowhere. Report with `!bug`.
