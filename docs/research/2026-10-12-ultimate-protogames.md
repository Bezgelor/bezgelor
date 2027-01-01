# Ultimate Protogames to Level 2 (2026-10-12)

Wave E. The dungeon's research is `docs/dungeons/ultimate-protogames.md`; this note is what was built from it, with the
basis of each choice and a client test checklist. Every placement, ability, rule and number in the data carries a label
(derived from the client tables, reference from a public source, guess) and a basis; the choices are in
`docs/design/designed-values.md` ("Ultimate Protogames"). The generator is `tools/research/ultimate_protogames.py` (it patches
`ultimate-protogames.json` and writes event 594 into `public_event_dungeons.json`; both are already in `provenance.json`), and
`docs/community/wildstar-delta.md` and `docs/community/instance-testing.md` are regenerated.

## Level reached

| Part | Level | What stops it there |
|---|---|---|
| Entry (portal 68506, `!instance enter 2980`), the lobby with the Start Button, exit portals in the lobby and by the last room, no lockout | 1 | positions of the lobby units are offsets from the anchor (guess) |
| The run (six rooms, boss rooms 2/4/6, three drawn event rooms, transfers, wipe regroup) | 2 | the slot assignment and the teleporters are guesses |
| Bev-O-Rage | 2 | the Anti-Theft shield (a 75 s cast), the obstacle course |
| Slimy Feast | 2 | Hangry buffs; the food rule is ours |
| Hut-Hut | 2 | the football: a damage threshold stands in for scoring |
| Elemental Master (and five waves) | 2 | beacons, the intern, toxic air |
| Gatekeeper and Warden (and two halls of stealth) | 2 (kits guessed) | the Spotlights, the Sniper, the keypad, the Cage Console, the Deputy |
| Mondo's Monstrosity (and 80 crates) | 2 | the crates' random contents, the edge |
| Bubbles (and six Squirg waves) | 2 | the 55 s channel of Call of the Squirg, Jump Jump |
| Incinerator and three tanks | 2 | the Incinerator's line does not hurt the tanks |
| Ruffles (Pest Control) | 2 | Another Jabbit, Damage Control |
| H.M.S. Phineas | 1-2 | the Cosmic Kick is a kill |
| Proto-Plunge | 0 | needs the Power Plunge jump action; not drawn |
| Medals (event 594 by points, optionals and challenges per room) | 2 | all points and thresholds are ours; 50 of the 72 optional and challenge objectives of the ten rooms are built to be earned (the other 22 fail at the room's start; the other 12 of the table are Proto-Plunge's, 2889 "[DELETE]" and ones no room owns, such as 5182 "Guide the rookie") |
| Loot (group boss tier) | 1 | no dungeon tables; Jabbithole drops are noted for #250 |

## Sources used

* Archived Jabbithole creature pages through the fact store (`python3 -I tools/ground_truth/query.py creature <id>`, snapshots
  2015-2022, Drop 4 and 5): level 50, Group, **health** and ability names of Hut-Hut (2,400,000), Bev-O-Rage (2,538,856),
  Slimy Feast (2,500,014), the Elemental Master (1,302,657), the Warden (830,314), Mondo's Monstrosity (1,369,030), Bubbles
  (1,430,014), the Incinerator (1,000,000), Ruffles (3,420,014), the red tank (1,563,977), the light marauder (62,700). No page
  lists the Gatekeeper. Drop "chances" are shares of recorded drops, not rates (noted for #250).
* The Drop 4 patch notes (2015-02-03, Wayback copy of the forum post): "All dungeons now use a point system to calculate medal
  rewards ... earn points by defeating enemies, completing challenges and optional objectives, completing the dungeon under the
  timer and having no deaths"; Ultimate Protogames: "randomly selected event rooms ... optional objectives to earn bonus points
  and challenges to earn point multipliers"; "Exact Change 3.0 will now cast Beverage Barrage properly".
* The patch notes of 2015-03-03 (Reboot removes the Carbonated Destruction DoT; Hut-Hut: "Players now respawn inside of the starter
  ring upon a wipe") and 2015-09-29 (Bev-O-Rage resets in his Vend-bot position; the Squirg ink phase; the marauders' weakspot
  debuff; the end-of-run medal comm call).
* The final-game rows: where a creature has a later "BEAX" row than Jabbithole's Drop 4 list (Ruffles), the later row is used.
* Searched and not found: a Dulfy guide (its WildStar coverage stops in August 2014, before the dungeon), an archived Fandom
  page for the dungeon or its bosses (bot challenge; no Wayback copy), a wsguides.wordpress.com page. Every order and cadence
  is therefore a guess, and stays labelled.

## What the tables gave, and what they did not

Creature2 links to no spell, so a boss's kit is the Spell4 rows whose developer text names the encounter. Casts, telegraphs,
interrupt armor ("InterruptArmor=0" of Carbonated Destruction and Gastric Rupture), the Moments of Opportunity (79329, 72392,
72820, 76675, 71612, 77314) and the objectives (123 rows: text, count, failure time, category) are the tables'. All 123 objectives
have a `medalPointValue` of 0; the structure of the event (three boss slots, eleven turnstiles, a room counter of 10) is read from
the initial objectives and the "[DNT]" holders.

## Engine additions (small, additive)

* The `points` field of a public event definition (`PublicEvent.Definitions`, `PublicEvent.new/3`): medal points for objectives whose
  client row has none. Everything else is data and the modules below.

## The scripts

`Scripts.UltimateProtogames` (map script, once per instance): the lobby, the draw and the six rooms, waves (timed, or one after
the other), the bosses of a room (the instance spawns' `phase`, `Scripts.Expedition.phase_actions/3`), and the **rules** that the
optional and challenge objectives become: `within` (a clock between two moments: the room, a boss's spawn, engage, down),
`no_death`, `hits` (a spell that hit a player more than `max` times, optionally distinct players), `kills` (n of a kind, in a
window), `event` (reported by a boss or the room, counted or forbidden), `unbuilt` (failed at the start). Objectives with a failure
time are not activated early (the event's own clock would run them); the script activates, advances or fails them when decided.
`...Boss` (`extra.armored` casts with interrupt armor, `extra.burst`), `...SlimyFeast` (food and bombs), `...HutHut` (the charge
and its shield), `...Bubbles` (Pulverize's pounds, the Ink Shield), `...Fuse` (creatures with a short fuse). The other fights are
data only (`Script.Encounter`).

Telemetry and game events: `encounter.phase`, `encounter.defeated`, `encounter.reset`, `encounter.mechanic` (casts up / interrupted /
failed, food, ink shield, going all the way, run started, `room <key>` done / failed), `instance.completed`, `instance.entered`.

## Tests

* `apps/bezgelor_world/test/bezgelor_world/script/ultimate_protogames_test.exs` (54): the data (labels, spells belong to their
  room, creatures exist, tuning, Level 1 facts, the rooms and every rule against the event template and its points), the medal
  rule, zone tests with the client oracle on every packet for each boss (Bev-O-Rage's armored cast, interrupt, failure, burst,
  Sparks and Reboot; the food of Slimy Feast, denial, buffs, binge, bomb and Gastric Rupture; Hut-Hut's fumble and score; the forms
  of the Elemental Master; the Gatekeeper, Warden, Mondo, Bubbles' Pulverize, pounds and Ink Shield, Incinerator, Ruffles; the fuses)
  and the map script (the plan, the lobby, the Elemental Hospital through five waves and the Master, a boss room with its challenges,
  deaths and the regroup, the Prototentiary, Lost and Found through 80 crates, the Derby and its timeout, Pest Control, H.M.S.
  Phineas, Squirgnasium, and a whole run to the medal).
* `apps/bezgelor_world/test/bezgelor_world/script/ultimate_protogames_rooms_test.exs` (9): every room's start against the floor
  measured under it, the wall and the eight gates as the client is told of them, the player's place at each transfer of a whole
  run, after a wipe, after entering during a run (by a login and by the portal) and after its end, a move that the client lost,
  and a tester's way to a room by its name.
* `apps/bezgelor_world/test/bezgelor_world/script/prototentiary_test.exs` (5): the drones, the alarm, its guards and its panel, the traps.
* `apps/bezgelor_world/test/e2e/ultimate_protogames_session_test.exs`: a headless client enters, finds the Start Button and the
  exit in the lobby, presses the button, goes to Bev-O-Rage's room, pulls him, sees Carbonated Destruction as a spell start, interrupts
  it, takes him through his four phases, kills him (objective 2680, the room scored, loot on the floor, no lockout).

## Open questions (need the client)

1. Does the Start Button's 3 s cast work with the automatic transfer, and do the turnstile objectives read right?
2. Does the medals window show the optionals and challenges of the rooms played and our points?
3. Do the food units of Slimy Feast read as something to destroy, and Pulverize's pounds as something to dodge?
4. ~~Are the room starts (offsets from the anchors) on the floor?~~ Measured on the client's geometry on 2026-12-23
   (`tools/placement_check/room_walk.py ultimate-protogames`): seven were, Bev-O-Rage's, Hut-Hut's and the Prototentiary's were
   not in a place a group can play from, and doors nobody opened stood in two rooms. Repaired; the table is in
   `docs/dungeons/ultimate-protogames.md` ("The rooms on the client's floors"). Not yet seen in the client: whether the wall
   across Bev-O-Rage's lane, a prop with one shape only, lets go when its unit says open.

## Client test checklist

See the client-test issue #246 (steps for every room).

## Issues

Client test: #246. Leftovers (enhancement): #247 the football, Proto-Plunge and the Cosmic Kick, #248 the rest of the Prototentiary's stealth and
the Gatekeeper's kit, #249 the challenges failed at the start, #250 Level 3 (tuning, scores, positions, loot pools).
