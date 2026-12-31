# Skullcano to Level 2 (2026-10-12)

Wave E. The dungeon's research is `docs/dungeons/skullcano.md`; this note is
what was built from it, with the basis of each choice and a client test
checklist. Every placement, ability and number in the data carries a label
(derived from the client tables, reference from a public guide, guess) and a
basis; the choices are in `docs/design/designed-values.md` ("Skullcano"). The
generator is `tools/research/skullcano.py` (it patches `skullcano.json` and
writes event 148 into `public_event_dungeons.json`; the files are already in
`provenance.json`), and `docs/community/wildstar-delta.md` is regenerated.

## Level reached

| Part | Level | What stops it there |
|---|---|---|
| Entry (the Whitevale boat 32444, `!instance enter 1263`), start, exit portal 40772 and boat 32419, no lockout, group instances | 1 | the entrance and exit positions of the portals are not in any table (guess) |
| Spawns and trash (29 kits, 61 Redmoon spawns for objective 334, five Jailor packs, objects of 333 / 335 / 365) | 2 for kits, 1 for places | places are points on the route between derived anchors, no capture of the dungeon exists |
| Stew-Shaman Tugga (optional) | 2 | the quick-time break of Into the Stew is not built (the root runs its 20 s) |
| Thunderfoot | 2 | whether a player jumped is read from the height (guess); the tremor hits everyone because a spell's hit cannot be refused |
| Molten Chasm gauntlet (Laveka, fissures, totems, Flame Walls, Magma Waves, seven essences) | 2 | Molten Tide, Scorching Embers, Blazing Slag and Melted Armor have no known user; the essences are gathered by proximity, not by a jump |
| Molten Cavern gauntlet (Kaskalak's escort, heat, vents, cave-ins, Flame-Crazed Grim-Grim, ten lava nodes) | 2 | the route's order is a guess; the talk-to with Kaskalak (820) is replaced by walking up to him |
| Bosun Octog | 2 | the Ink Shield is a rule of ours (see below) |
| Quartermaster Gruh'ar (optional) | 2 | the veteran disarm of Fatal Shot is not built (only its kill) |
| Mordechai Redmoon | 2 | the lasers are crosses cast in turn, not a rotating beam; the veteran small counter-rotating beams and the Chaingun are not built |
| Loot (F5, Group Prime / Superior tiers) | 1 | no dungeon tables exist in the client |
| Medals (points: bronze / silver / gold, challenges, timer bonus) | 2 | thresholds are a guess; 820, 362, 372, 376, 364, 1989 and 5179 are not built (no points) |
| Adventure branches | n/a | the dungeon's own branch (Chasm or Cavern) is built; there is no group vote in the tables |

## What the tables gave, and what they did not

Creature2 links to no spell, so a boss's kit is the Spell4 rows whose developer
text names the encounter (`e321 - Tugga - ...`, `e322 - Thunderfoot - ...`,
`e323 - Bosun Octog - ...`, `e324 - Mordechai - ...`, `Miniboss - Quartermaster
Gruh - ...`, `Trash - ...`, `e328 - Lava Tube - ...`, `e329 - Molten Chasm -
...`). Casts, cooldowns, telegraphs, coefficients, the interrupt armor spells of
Tugga (43556, 43557, 74841), the Moments of Opportunity of Thunderfoot (31147,
5 s) and Octog (83306, 5 s) and Seared Eyes (63397) are the spells' own. The
walkthrough gives the phases and the mechanics; the cadence, first casts and
geometry are ours. Client texts used: 291636 (Tugga's frenzy), 322512 / 323047 /
323156 (the Terraformer), 363719 (Thunderfoot's rage). Several creatures have
one Creature2 row for both difficulties (the vents, cave-ins, mushroom): their
veteran spell is looked up when they cast (`veteran_spell4_id`).

## Engine additions (small, additive)

* `hazard.damage_scale` (opt-in): a hazard unit that stands for a boss's attack
  gets the boss's damage scale, so that Octog's pod and Mordechai's beams are
  tuned like the boss. Without it nothing changes (Kel Voreth's hazards are as
  they were).
* The script player view carries `rotation` (the facing, for Mordechai's
  overcharge).
* Everything else is data (`script.module`, `tuning`, `hazard`, `burst`, per-
  difficulty values, `fixate`, `set_phase_after`, the `points` medal rule, phased
  spawns and `instance.completed`, all of main's engine) and the modules below.

## The scripts

`Scripts.Skullcano` (map script, once per instance): starts public event 148,
spawns and opens the doors, the branch (random at Thunderfoot's death, or forced
with `!script signal branch_chasm|branch_cavern`), the two gauntlets (Kaskalak's
walk and the heat; the chasm's far end), the challenges, the timer bonus and
the end. `...Event` (event 148): the path's phase spawns. `...Tugga`,
`...Thunderfoot`, `...Octog`, `...Gruhar`, `...Mordechai`: the bosses'
mechanics on top of their data (Into the Stew and Devour Flesh; mushrooms and
tremors; Shred, the pod, the shield, Broken Armor; Fatal Shot; the lasers, the
pit and the overcharge). `...Meat`, `...Squirg`, `...MonkeyMine`, `...Jailor`,
`...Prisoner`, `...Essence`, `...FlameWall`, `...Kaskalak`: the adds and objects.
The bosses and trash are data: `encounters[].script` and `trash[].script` of the
instance JSON.

Telemetry and game events: `encounter.phase`, `encounter.defeated`,
`encounter.reset`, `encounter.mechanic` (branch, into_the_stew, devour_flesh,
mushroom, seismic_tremor, shred, ink_shield, broken_armor, fatal_shot,
laser_phase, overcharge, challenge N), `instance.completed`, and the existing
`instance.entered` / `instance.left`.

## Tests

* `apps/bezgelor_world/test/bezgelor_world/script/skullcano_test.exs` (45): the
  data (labels, spells belong to their encounter, texts, hazards, spawns and doors
  exist, difficulty resolution, objective counts reachable, Level 1 facts), the
  medal rule on both paths, and zone tests with the client oracle on every packet:
  Tugga (rotation and totems, the frenzy, Into the Stew rooted / interrupted,
  armor, meat), Thunderfoot (rotation, mushrooms and the Moment of Opportunity,
  Fury and the phase, tremors on the ground and in the air), Octog (Hookshot then
  Shred, the pod and Razooki, the Ink Shield and its Squirgs, Broken Armor), Gruh'ar
  (rotation, Fatal Shot killing or interrupted), Mordechai (the laser phase, the
  pit, the boss phase and the second laser phase, the overcharge), and the map script
  (the branch on both paths, the escort and the heat, the chasm, the doors, the
  challenges, the Jailors, the essences, the timer bonus and the end).
* `apps/bezgelor_world/test/e2e/skullcano_session_test.exs`: a headless client
  enters, walks to Tugga, pulls him (spell starts), enters the frenzy, kills him
  (objective 321, loot on the floor, no lockout), kills Thunderfoot (322) and
  one of the two paths opens with its creatures and objectives.

## Open questions (need the client)

1. Do the Molten Torrent crosses read as a turning beam (a new one every 2 s,
   each warned for 4 s)? Can a group find the gaps?
2. Does a jumping player's height show in the position the server gets? (The
   tremor challenge reads it; it is also the stand-in for the essences' jump.)
3. Is the client's yaw the one the overcharge test assumes (a player looking
   at the Terraformer is blinded)?
4. Do the Branch Doors, Mordechai's door and the cavern's walk (3.5 m/s, 600 m)
   feel right? Does Kaskalak walk where the tube is?
5. Does the Ink Shield read (Octog untouchable, the Squirgs growing)?

## Client test checklist

Tester: Exile Warrior, a group of any size, GM commands on.

1. `!character level 35`, `!instance enter 1263`. Expect the public event
   tracker ("No Merrier Place Than Hell") with Thunderfoot's objective and the
   optional ones.
2. Tugga (508.5, -978.9, -367.9): cast bars and circles (Molten Rain, Magma
   Plume crosses from two totems). At 75% (`!script damage 25`) "enters a
   feeding frenzy!", meat on the floor: use it. Interrupt Into the Stew (a
   player is rooted if you do not).
3. Thunderfoot (153.9, -922.3, -519.8): Thunder Pound / Pulverize, then a 100 m
   tremor: jump. Stand a mushroom in the pound's circles: he is stunned
   (Vulnerability).
4. `!script damage 100` on Thunderfoot: a branch door opens and its path's creatures
   appear. `!script signal branch_chasm` / `branch_cavern` before he dies forces a path.
5. Cavern: walk up to Chief Kaskalak (-42, -904, -460), follow him; stay beyond
   10 m and you burn. Chasm: Laveka's circles under your feet, fissures, Flame
   Walls; jump through the seven essences.
6. Octog (-670.8, -877.2, -1003.2): Hookshot then Shred (interrupt it), Scab Stab
   lines, Razooki's pod. `!script damage 32`: the Ink Shield and the Squirgs; kill
   them before they explode (10 s).
7. Gruh'ar (-1187, -692, -360.5) and the Redmoon Entrenchment (35 kills).
8. Mordechai (-787.3, -692.7, -457.9): a laser phase (crosses around the
   Terraformer in the middle of the arena, the centre kills), then the boss phase;
   when "The Terraformer is overcharging!" look away. Medals at the end: bronze with
   all optionals, silver in 45 minutes, gold with the challenges.
9. Portal `/admin/scripts`: the Skullcano map script, the event and the encounters
   per instance; `/admin/instances`.

## Issues

Client test: #202. Leftovers (enhancement): #203 jump-aware Seismic Tremor and
essences, #204 Mordechai's leftovers (rotating beam, Plasma Ball, Evasive
Maneuver, Chaingun, veteran counter-rotation), #205 veteran health and interrupt
armor, the Into the Stew quick-time break, Fatal Shot's disarm, #206 the unbuilt
environment (Molten Tide, Scorching Embers, Blazing Slag, mushroom traps,
Ammunition Deposits, missile consoles, Kaskalak's talk-to, Comm Calls,
datacubes), #207 Level 3 (positions from video, group simulation, the damage
scale at level 35).
