# Gargantua, Grendelus, King Honeygrave and Mechathorn to Level 2; Doomthorn checked (2026-10-13)

Wave E, master plan section 11: the second batch of open-world bosses of the "[GROUP 20+]" public events built from
**playable** (Level 1: the spawn place, the summon and respawn rules, real abilities, phases, enrage, loot and event
credit) to **faithful** (Level 2: every documented mechanic, with timers from the guides). The first batch (Metal Maw,
Metal Maw Prime, Scorchwing, Dreamspore) and the shared pieces are in
`docs/research/2026-10-13-world-bosses-level-2.md`; the template is the same: the `WorldBoss` map script for the
lifecycle, the generic encounter runner plus an encounter module for the mechanics, `Scripts.BossKit` for the timed
ground zones, the public event tracker and its rewards, the summon, arrival and countdown flow. The target is the
**final live game** (the Reloaded build of 2015-09-29 and what followed, to the 2018 shutdown); sources of an older era
are labelled with it.

Labels as everywhere (docs/design/provenance.md): **derived** (the client's tables), **reference** (the public record),
**guess**, **designed** (our choice, listed in `docs/design/designed-values.md`, "World bosses: Level 2 (Gargantua, ...)").

## Level reached

| Boss | Level | Why |
|---|---|---|
| Gargantua | 2 | the bubble, the Vein, Euthanize, Lethargic, Languid Spores, Isolation, Neutralize, Upheaval, Forlorn Rage; Level 3 needs the simulator (#278) |
| Grendelus the Guardian | 2 | Infuse Ground, the Augmentation Bomb, the Probes and their beams, the Empowered Eldan Tower |
| King Honeygrave | 2 | the three heal phases and the hives, Stir the Swarm, Wandering Swarms, Honey Blast, Stinger Flurry, Encircling Swarm |
| Mechathorn | 2 | the pressure plates, the Field Generators and their two fields, Singularity after Reverse Polarity, Emergency Beacon, Seismic Disturbance, Asteroid Smash |
| Doomthorn the Ancient | 1 = 2 | retired by the Reloaded patch: the final game has the corpse and no fight; the corpse is in the spawn data, a test holds the data to that |

## Evidence

| Source | Era | What it gave |
|---|---|---|
| Client tables (`world-bosses.json`, the final build) | final | Every Spell4 row of the four kits with cast times, channels, telegraphs and coefficients; the Creature2 rows of the bosses and their adds; PublicEvent 852 / 593 / 372 / 586 and their objectives; the anchors; the Data Cache |
| Reloaded patch notes, 2015-09-29 (archived Fandom) | final | Gargantua: "Lethargic debuff now functions properly"; King Honeygrave: "will no longer leave his encounter space"; "a new Eldan facility has been uncovered near the location of the Defensive Protocol Unit"; Big Mama "not exploitative when used against group creatures, like Gargantua"; "world bosses will now properly grant players world boss achievements" |
| Patch notes 2014-09-11 and 2014-07-31 (archived Fandom / Dulfy) | launch | The Defensive Protocol Unit "will no longer despawn one minute after it spawns" and its achievement "There is No Moon"; the quest "Monster Hunter" tracks Doomthorn, Grendelus, King Honeygrave; "King Honeygrave should now correctly drop the Sauteed Buzzbing recipe"; "Grendelus: certain area FX will now despawn correctly" |
| Patch notes 2015-10-21 and 2015-12-09, official post 2015-11-12 | final | No closed tagging, reward bags for everyone who takes part; two minute spawn delay for all world bosses; balanced for 20 (1 to 2 tanks, 2 to 3 healers); back after one to two days |
| Dulfy, world boss attunement guide 2014-07-24 (archived) | launch | King Honeygrave and the Defensive Protocol Unit are bugged (he resets mid-fight, "always up"); Doomthorn about 2.9 million HP, "respawns much more frequently", title Doomfeller; Grendelus needs "a good sized group due to some of his mechanics that drop AoEs in large areas"; the DPU's title The Defiant |
| Archived Jabbithole NPC pages (cache outside the repository): `gargantua-155`, `grendelus-the-guardian-5`, `king-honeygrave-6`, `doomthorn-the-ancient-14`, `defensive-protocol-unit-28` | Drop 3 to 5 (older) | Gargantua level 50, 9,659,957, abilities Tainted Soul, Waves of Corruption, Corporal Punishment, Swipe, Pound, Putrid Pugilance, Noxious Breath; Grendelus level 11, 1,371,100, Infuse Ground, Energy Boulder, Swipe, Pound; King Honeygrave level 19, 2,544,921, Sting, Stinger Flurry, Needle, Honey Blast, Stinger Charge, Lingering Venom, Mending Swarm; Doomthorn level 22, 2,902,520, Pollinate, Whipping Bite, Lashing Jaw; the Defensive Protocol Unit level 35, 4,749,947, Lashing Jaw, Whipping Bite, Reverse Polarity |
| Gaiscioch world boss thread | final | Gargantua: "kill the centre of his bubble and dodge his slow effect"; Grendelus: "interrupt his bomb immediately"; King Honeygrave: "he goes invulnerable to heal; kill the healing hives during those phases"; Mechathorn: "an augmented stemdragon" |
| The ground truth fact store (`tools/ground_truth/query.py`) | | `creature 56829 / 33734 / 29688 / 44195 / 45570`: no fact; `guide Doomthorn`: 2,900,000 hp (Dulfy); `guide Gargantua / Grendelus / Honeygrave / Mechathorn`: nothing |
| NexusForever world database | final | the Doomthorn corpse at (6251.9, -896.7, -2468.1) in Mudraker Roost; **no capture of Farside**, so no Mechathorn arena, plates or generators; none of the Defile, the Grove of the Guardian or the Honeyworks arenas' props |

The final-era Spell4 kits differ from the Jabbithole lists (Gargantua's Tainted Soul / Noxious Breath, Grendelus' Energy
Boulder, Honeygrave's Stinger Charge / Lingering Venom are not in the final tables under those names; Neutralize,
Upheaval, Forlorn Rage, Languid Spores and Contaminated Containment are not on the Drop 5 page). The tables are the
authority for the final game, as the earlier batch did: the older lists confirm that a name existed, nothing more.

What no source gives for any of the four: an ability cadence, a phase threshold, an enrage, a kill time, the loot
table. **No guide, post or video description states a kill time**, so the kill time of a 20-player group is a guess
everywhere (Kraggar's simulator run is the only measurement; see Tuning).

## Level 1 for each boss

| | Gargantua | Grendelus | King Honeygrave | Mechathorn |
|---|---|---|---|---|
| Event, world | 852, 1061 (Blighthaven's world, with Scorchwing) | 593, 51 (Eastern, with Kraggar and Metal Maw Prime) | 372, 22 (Western, with Metal Maw and Dreamspore) | 586, 1421 (Farside) |
| Anchor (WorldLocation2) | 43960 (4617.6, -955.3, -4526.8) | 45780 (2772.4, -966.1, -1454.9) | 32687 (-746.6, -828.7, -2238.2) | 45734 (3755.6, -717.8, -5817.5) |
| Level, health | 50, 16,781,287 | 50, 16,781,287 | 50, 14,264,586 | 50, 16,781,287 |
| Summon | GM `!script signal summon gargantua`, portal trigger (Scorchwing answers a signal naming no boss), natural timer 24 to 48 h (reference), Data Cache not built (#181) | `... grendelus` | `... king-honeygrave` | `... mechathorn` |
| Wait before he arrives | countdown 5039 (120 s), kill objective 5040 | 5028 (120 s), 2662 | 5006 (120 s), 1427 | **no countdown**: objective 2654 (the plates) and the 120 s; kill objective 2655 |
| Abilities | 5 spells and the autos | 4 spells and the autos | 5 spells, the heal phases and the autos | 6 spells and the autos |
| Phases, enrage | one, none documented | one, none documented | three heal phases (75, 50, 25%: guess), no enrage documented | one, none documented |
| Loot, credit | generic Raid Prime table; the event ends in success with the tracker, history rows and reward bags for everyone who took part | same | same | same |

## What Level 2 added

Shared pieces (this batch):

* **`world_boss.default_in_world`**: a world now holds up to three bosses; a signal that names no boss (the portal's
  trigger) goes to the boss flagged in the data: Kraggar (Eastern), Dreamspore (Western), Scorchwing (Blighthaven's world).
  That keeps the behaviour of "the first by slug" the earlier bosses had. `data.boss` (a slug) and a GM's position still win.
* **`world_boss.plates`**: an arrival that waits on a script objective with places to stand on (Mechathorn's
  2654). While the boss arrives the script looks once a second for a live player within 2.5 m of every plate; then the
  boss arrives at once, as the Data Cache would bring him. The objective id, the plates and their basis are data
  (#242: no objective id in the code).
* Public event definitions for 852, 593, 372, 586 (`public_event_definitions.json`, written by `wb_scripts_events.py`).
* `tools/research/wb_scripts.py` writes the four new script blocks next to the first four.

### Gargantua (`Scripts.Gargantua`)

| Ability | First | Every | Cast | What it does |
|---|---|---|---|---|
| Neutralize 82967 | 12 s | 20 s | 1.75 s | cone 270 degrees, 6 m; magic damage; Lethargic (Proxy 82929) |
| Upheaval 82950 | 25 s | 35 s | 2.5 s | circle 6 m and rings 13-17, 23-27, 33-37, 43-47 m (jump: #274) |
| Forlorn Rage 82939 | 30 s | 45 s | | 6 m circle tracks a player 2 s; Isolation Barrier 71981 stands 7.1 s; knockdown |
| Languid Spores 82980 | 20 s | 50 s | 3.0 s | 5 x 45 m line, burns 30 s from the cast's end: magic, 1.0 x support power a second |
| Contaminated Containment 82916 | 45 s | 120 s | 30 s | Containment Vein 71976 (450,014 health) and Barrier 71978 30 m toward a player; bubble 23 m for 30 s, magic damage every 2 s, Lethargic inside; the Vein casts Euthanize 82979 (27 s): alive at the end, everyone inside is killed; killed, the bubble ends at once |

Lethargic (82929: CC state 21, less damage dealt) has no duration in the tables and the retail game removes it with a dash
(Shake It Off 82965); the server has no dash, so it wears off 10 s after a player last stood in the bubble (designed).

### Grendelus the Guardian (`Scripts.Grendelus`)

| Ability | First | Every | Cast | What it does |
|---|---|---|---|---|
| Infuse Ground 63215 | 8 s | 22 s | 1.0 s | 4 m circle under the tank, stays 180 s (spell 63220): 1.0 x assault power a second; at most six pools |
| Augmentation Bomb 63364 | 20 s | 45 s | 1.55 s | bomb 57006 (720,000 health) where a player stood; Augmentation Explosion 63431 is a 15 s cast: alive, it explodes (4.0 x assault power within 30 m); killed first, it is stopped |
| Summon Probe 63484 | 30 s | 60 s | | four Probes 56993 for 30 s, each casts Scorching Beam 63478 (channel 30 s, 3 m) at a different player |
| Empower Tower 63556 | 50 s | 90 s | | the Empowered Eldan Tower 57042, 25 m from him toward a player, casts Energy Overload 63464: 5 s warning, then 40 s of a circle 20 m and nine arcs (22.5, 34, 45.5 m rings, 120 degrees apart), 1.0 x assault power tech a second |

### King Honeygrave (`Scripts.KingHoneygrave`)

| Ability | First | Every | Cast | What it does |
|---|---|---|---|---|
| Stinger Flurry 64829 | 10 s | 22 s | | cone 50 degrees 15 m, three stings, then a 6 m knockdown |
| Honey Blast 41430 | 18 s | 40 s | 6.3 s | five missiles, honey pools that snare 60% and hurt every second |
| Stir the Swarm 41521 | 25 s | 30 s | 3.0 s | three raid-wide pulses of Sting of the Swarm 41520, 3 s apart, 1.0 x support power |
| Wandering Swarms 65454 | 35 s | 60 s | 1.0 s + 10 s | a Wandering Swarm 72182 every 2 s near a random player, 15 s each |
| Encircling Swarm 83335 | 60 s | 75 s | 8.0 s | rings close in from the edge, physical damage in the whole 100 m at the end |
| Heal phase | 75, 50, 25% | | | invulnerable; three Buzzbing Hives 39458 (1,352,393 health) round him, each mends 0.25% of his health every 2 s; ends with the last hive or after 60 s |

### Mechathorn (`Scripts.Mechathorn`, and `WorldBoss` for the plates)

| Ability | First | Every | Cast | What it does |
|---|---|---|---|---|
| Seismic Disturbance 82962 | 20 s | 50 s | 11.2 s | a 100 m line, physical damage and a push |
| Asteroid Smash 83112 | 14 s | 28 s | 3.3 s | three 8 m squares turned 120 degrees apart under a player, knockdown 2 s (a hazard unit casts it) |
| Deploy Field Generator 65457 | 24 s | 45 s | 1.0 s | 15 m impact; Field Generator 54017; 2 s later a 15 m field for 30 s: Compression 68798 (grounded, snared, physical damage every second) and Inversion 59225 (snared, the gravity turned over) in turn |
| Reverse Polarity 66733 | 40 s | 100 s | 5.0 s | 70 m pull and tech damage (the pull is #274), then Singularity 66731, 5.5 s after it starts: 10 s cast over 100 m |
| Emergency Beacon 66640 | 55 s | 90 s | 16 s | four Protocol SubUnits 58574; each starts Explosion 66645 (3 s, 7 m) on itself 5 s later |
| Pressure plates | | | | six plates on a 25 m ring: (3780.6, -5817.5), (3768.1, -5795.8), (3743.1, -5795.8), (3730.6, -5817.5), (3743.1, -5839.1), (3768.1, -5839.1); a player on each ends the wait |

### Doomthorn the Ancient

The final game has no Doomthorn fight (see `docs/world-bosses/doomthorn-the-ancient.md`, "Level 2"): the Reloaded patch
replaced him with King Plush, and the client keeps only the corpse (Creature2 45570, difficulty 0, "Retired ... Boss Corpse")
and a retired hallucination unit (57056). There is no PublicEvent 591 and no `[WB]` Spell4 row. The corpse is a spawn of
the capture (world 51, faction 241). Nothing else is built, on purpose.

## Tuning

Damage scale **0.4** for all four, health **untouched** (16,781,287; King Honeygrave 14,264,586). Basis: Kraggar is the
same creature class (Raid Prime, level 50, tier 6) and the encounter simulator tuned him to 0.4 for a group of about 20
(`docs/community/test-reports/kraggar-sim-2026-10-12.md`); the official 2015 post says the bosses are balanced for 20.
**These four have not been simulated** (#278): the number is Kraggar's, labelled guess; the adds hit at 0.4 too. The
kill time of a 20-player group is therefore unknown. The numbers a zone test saw (Sting of the Swarm about 2,100 a
pulse, the bomb about 8,400 a player, the Vein's Euthanize a kill) are against level 50 test characters with 50 million
health; they say the rule runs, not that the fight is balanced.

## Not built, with the reason

#273 (a warning before instant creature casts: Infuse Ground, Honey Blast, Stinger Flurry, Wandering Swarms, Deploy Field
Generator and Emergency Beacon carry NpcExecutionDelay rows too), #274 (the jump that avoids Upheaval and the pulls and
pushes: the Hive Explosion knockback, Reverse Polarity's pull, the bubble's ForcedMove, the Inversion Field's float),
#278 (the simulator, for all eight), #181 (the Data Cache summon). New leftovers: #289 (Gargantua), #290 (Grendelus), #291 (King Honeygrave)
and #292 (Mechathorn). The stopping rule applies: the rest of what is missing is
guesswork or needs the client.

## Tests

* `test/bezgelor_world/script/gargantua_test.exs`, `grendelus_test.exs`, `king_honeygrave_test.exs`,
  `mechathorn_test.exs`: the data and the registry bindings; the lifecycle (summon, arrival at the anchor at level 50,
  the kill and the event); every mechanic above through a zone instance with players; the addressing of signals in the
  shared worlds (Blighthaven's, Eastern, Western); the wipe (everything the fight spawned goes with the reset); and one
  test per boss that fires its telegraphed abilities and has the **client oracle** check every packet that reaches the
  players (spell starts and goes, creature spawns).
* `test/bezgelor_world/script/doomthorn_test.exs`: the corpse spawn, and nothing else for him.
* `test/e2e/king_honeygrave_session_test.exs`: five headless clients of different classes log in into the Protostar
  Honeyworks, group up, call him (`!script signal summon king-honeygrave`), he arrives, the group takes him to the heal
  phase (invulnerable: a hit changes nothing; three hives), kills the hives, a sixth client logs in mid-fight and delivers
  the kill; all six get the event's end packet and a history row, the group the loot. Packets checked by the oracle (sampled).
* The first batch's tests changed in one line each: the sets of bosses bound to Western (three), Eastern (three) and
  Blighthaven's world (two).

## Admin and observability

`/admin/scripts` shows each boss's map script (lifecycle phase, and for Mechathorn the `:plates` timer) and encounter
state: `zones` (the lines, bubble, pools, tower circle with their kind, position, end), Gargantua's `bubble` (centre, started),
Grendelus' `pools` and `bombs`, King Honeygrave's `healing` and `healed`, Mechathorn's `fields`. The Trigger hook drives
`on_timer` / `on_signal` (for example `:euthanize` for Gargantua, `:heal_end` for King Honeygrave, `:probes` for Mechathorn,
`{:ability, n}`). GM: `!script signal summon | spawn_now | despawn [boss]`, `!script damage <percent>`. Logs `[Script]`; events
through `Bezgelor.Events.emit/2`: `encounter.engaged`, `.phase`, `.defeated`, `.reset` (the runner's) and `encounter.mechanic`
for each mechanic cast (neutralize, upheaval, forlorn_rage, languid_spores, containment (cast, euthanized, vein_killed),
infuse_ground, augmentation_bomb (cast, exploded, stopped), summon_probe, empower_tower, stinger_flurry, honey_blast,
stir_the_swarm, wandering_swarms, encircling_swarm, heal_phase (started, hives_dead, time_up), seismic_disturbance,
asteroid_smash, deploy_field_generator, field (compression, inversion), reverse_polarity, singularity, emergency_beacon,
pressure_plates (bypassed)); `public_event.*` per player.

## Open questions (need the client or footage)

1. Gargantua: is the bubble the 30 s cast with a Vein 30 m away, and what does Euthanize do when the Vein lives? Is
   Lethargic worn off by a dash only? Does the bubble pull players in?
2. Grendelus: is "interrupt the bomb" killing it, or interrupting a cast? Where does the Eldan Tower stand, and do the
   arcs turn? Do the Infused Ground pools really last 180 s?
3. King Honeygrave: at what health does he shield, how many hives, and does the order matter? What do Lingering Venom and
   Stinger Charge (older lists) do in the final game?
4. Mechathorn: where are the six plates, and does standing on them skip the wait, bypass a shield or do something else?
   Which field does a generator make, and does the Accelerite Dust crystal feed the damage buff?
5. Kill time for 20: none has a published or simulated figure.
6. Interrupt armor: none of the four kits has a Moment of Opportunity spell of its own (searched the Spell4 descriptions
   for the kits' names: no "MoO"), so every cast has infinite armor here.

## Client test checklist

Tester: Exile Warrior "Tester"; GM commands on. `!character level 50` first. Each boss has its own place; use `!teleport
coordinates x y z world`. Solo is enough to see the mechanics; `!script damage <percent>` moves the fight along, and the
tracker, the countdown and the kill can be seen without a group. Issue #288 ("Client test: World bosses Level 2, second batch") has the same steps per boss.

**Gargantua** (the Defile, world 1061): `!teleport coordinates 4617 -955 -4526 1061`. `!script signal summon gargantua`
(Scorchwing shares the world; a signal that names no boss goes to her).
1. The tracker "Gargantua [GROUP 20+]" and the two minute countdown (`!script signal spawn_now` skips it). He appears at the anchor, level 50.
2. Neutralize (a cone round him), Upheaval (a circle and rings), Forlorn Rage (a circle follows you; a barrier closes round you for 7 s).
3. Languid Spores: a long strip toward you, then burning for 30 s.
4. Contaminated Containment: a 30 s cast with a huge circle; a Containment Vein appears 30 m away inside a 23 m circle that hurts every 2 s and slows you. Kill the Vein (`!script damage 100` on it) and the bubble ends; wait the 27 s and everyone inside dies.
5. Kill him (`!script damage 100`): the event ends in success with rewards and loot bags.

**Grendelus the Guardian** (Celestion, world 51): `!teleport coordinates 2772 -966 -1455 51`. `!script signal summon grendelus`.
1. Tracker, countdown, level 50 giant. Infuse Ground leaves a 4 m pool under the tank that stays (at most six).
2. Augmentation Bomb: a circle on you, then a bomb with a 15 s cast bar; kill it before it ends (otherwise everyone within 30 m is hurt).
3. Summon Probe: four probes with beams on players for 30 s. Empower Tower: a tower 25 m away; 5 s of warning, then a circle and nine arcs burn for 40 s.

**King Honeygrave** (Auroria, world 22): `!teleport coordinates -746 -828 -2238 22`. `!script signal summon king-honeygrave`
(Western has three bosses: name him).
1. Tracker, countdown, level 50 king. Stinger Flurry (cone, then a knockdown circle), Honey Blast (six seconds of missiles, sticky pools), Stir the Swarm (raid damage three times), Wandering Swarms (swarms for 15 s), Encircling Swarm (an 8 s cast, rings close in).
2. `!script damage 26`: at 75% he shields himself and three hives appear; he cannot be hurt; kill the hives (`!script damage 100` on each) and the shield ends. Again at 50% and 25%.
3. Kill him: the event ends in success.

**Mechathorn** (Farside, world 1421): `!teleport coordinates 3755 -717 -5817 1421`. `!script signal summon mechathorn`.
1. The tracker shows "The defense system is deteriorating. Stand on all 6 pressure plates" (0/6). Stand on one plate; with six players on the six plates (3780.6 -5817.5; 3768.1 -5795.8; 3743.1 -5795.8; 3730.6 -5817.5; 3743.1 -5839.1; 3768.1 -5839.1) he arrives at once; alone, he arrives after two minutes (`spawn_now` skips it).
2. Seismic Disturbance (a long line), Asteroid Smash (three squares under you), Deploy Field Generator (a generator and a 15 m field: grounded and hurt, or snared), Reverse Polarity then Singularity (a 10 s cast over the whole arena), Emergency Beacon (a 16 s cast, four small robots that explode).
3. Kill him: the event ends in success.

**Doomthorn the Ancient** (Eastern, world 51): `!teleport coordinates 6251 -896 -2468 51`: his corpse stands at Mudraker Roost; nothing happens.

Issues: the client test #288, leftovers #289 to #292, #273, #274, #278, #181, #219 (footage).
