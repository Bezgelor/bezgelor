# How we build, test and tune instances and bosses

Dungeons, expeditions, raids and world bosses are the part of WildStar the client files tell us least about. The client has the creatures, the spells and the telegraphs; it does not have the spawn lists, the order bosses use their abilities in, how long a fight lasted, or what anything dropped. This page says how we fill that gap, how we test the result without a person at the keyboard, and, boss by boss, how far each fight has got and how sure we are of it. It is written for players who want to know what to expect, for contributors who want to improve a fight, and for anyone curious about how an emulator gets tested.

It builds on the work of the [NexusForever](https://github.com/NexusForever/NexusForever) project, whose message models and captured world data are the foundation under all of it. For where our data differs from retail and how sure we are, see [Bezgelor and WildStar: where we differ](wildstar-delta.md).

## What we build, and how sure we are

Every instance and world boss is built in three levels (master plan, section 11). They are the instance tests of the one scale on [the fidelity map](fidelity-map.md#the-scale) (0 Unbuilt, 1 Working, 2 Complete, 3 Checked; a + is partway to the next level):

1. **Level 1, Working.** Spawns and trash, bosses using their real abilities, phases, an enrage where there is one, loot, entry and exit, lockouts.
2. **Level 2, Complete.** Every documented mechanic: telegraphs, interrupt armor, add waves, medals, adventure branches, with timers taken from guides.
3. **Level 3, Checked (tuned).** Timings checked against video, positions refined, health and damage balanced by simulating a group, and headless-group tests end to end.

Every instance and world boss is aimed at Level 2. Level 3 is only for the flagships (Stormtalon's Lair, Genetic Archives and one world boss), because they build the tooling the rest reuse. The **stopping rule** keeps this honest: we stop on a detail when the only evidence left is guesswork, or when it needs a check in the real client. That detail stays labelled **guess**. There is also a time box of about two hours per instance beyond Level 1, so Level 2 means "everything we could document", not "everything".

### Where the data comes from

* **The client's own tables.** Creature, spell, telegraph, public event and objective rows. A boss's ability list is read from the spell rows whose developer text names the encounter (for example `e444 - Grond - ...`). Creatures link to no spells in the client, so which spells a boss uses is itself something we derive.
* **NexusForever captures.** Their world database was built from retail captures. It has spawns for some open-world zones and for Evil from the Ether, and nothing for dungeons or raids.
* **Guides and wikis.** Archived wiki pages, guild guides (Dulfy's veteran guides are the best), patch notes, boss-mod addon source, Jabbithole's archived NPC pages. They give phases, thresholds, interrupt armor and some health values.
* **Video.** Normal and veteran runs on video show what a fight looks like. See "How we compare with retail" for exactly how little we use them for timing.

### The labels

Every generated record carries one of three labels and a note on its basis ([provenance convention](../design/provenance.md)):

* **reference**: taken straight from a retail source (a client table row used as it is, the NexusForever world database, a cited guide or patch note).
* **derived**: computed from client data by a rule we wrote. The inputs are retail; the combination is ours.
* **guess**: extrapolated or designed, with the reasoning in the basis. A boss cadence nobody published is a guess.

Values we chose in code rather than in data are listed in [designed-values.md](../design/designed-values.md). The labelled guesses of every instance are collected in [wildstar-delta.md](wildstar-delta.md).

## How an encounter is tested

Four layers, from cheap to slow. None of them needs a person.

### 1. Zone tests with the client's own parser

Each instance has tests that start a real zone process: the instance's spawns, its map script and its encounter scripts, then drive the boss through its phases and check what happens (a barrier going down, an interrupt breaking a cast, a door opening, a medal being awarded). The packets such a test makes the server send are checked by the **client oracle**: the WildStar client's own message parser, run on our bytes. A packet the real client would reject fails the test. See [the oracle](oracle/README.md).

### 2. Headless end-to-end runs

A headless client logs in through the real protocol (the same login, realm and world servers a player uses), forms a group, enters the instance and fights, with the oracle checking what it receives. Four dungeons (Stormtalon's Lair, Ruins of Kel Voreth, Skullcano, Sanctuary of the Swordmaiden), the expeditions, the battlegrounds and Slaughterdome, and Kraggar have one (`apps/bezgelor_world/test/e2e/`).

What these runs do and do not prove: they prove a group can get in, see the right things, trigger the mechanics and finish the content over the wire. In the Stormtalon's Lair run, for example, the bosses are brought down with a GM damage command and the mechanics that need a strike or an interrupt are triggered on the zone's scripts. The real fights, with every ability on both sides, are the simulator's.

### 3. The encounter simulator

The simulator (`BezgelorWorld.EncounterSim`, `apps/bezgelor_world/lib/bezgelor_world/encounter_sim*`) fights a boss for real, with scripted bots, and measures what happens.

**What it does.**

* Starts a **real zone instance**: the instance's own spawns, map script and encounter scripts, the real spell pipeline for every ability on both sides, the real AI, threat, interrupt armor and Moments of Opportunity. Nothing is faked on the zone's side; the bots use the same public calls a player's connection does (`cast_spell`, `player_moved`).
* Fields a **bot group** with roles: a tank, a healer and damage dealers, from a Warrior, Medic, Stalker, Spellslinger and Engineer for a dungeon group, and mixed classes for raids.
* Gives the bots **level-appropriate gear** from the item tables (green and blue quest gear at level 20; purple dungeon gear at level 50, where a Warrior has about 46,000 health and 10,000 armor).
* Has them **dodge telegraphs and ground zones**: each bot steps out of a telegraph whose cast gives it half a second or more with a chance of 0.7, and keeps out of a boss's persistent ground zones. It has them **interrupt** a cast when the boss's interrupt armor is finite, and the healers **heal** allies below 95%: each picks the heal, and the way to face, that reaches the most missing health, and walks up when none of its heals reaches the hurt.
* Handles **raid sizes** (10, 20, 30 players or any other number; one or two tanks, one healer per eight players, the rest damage) and **mid-fight joiners** (players who enter the zone partway through, as a world boss's crowd does).
* Runs in real time: a pull lasts as long as it would in the game.

**What it measures.** Time to kill, deaths, wipes (and the reset), the phases reached, which mechanics hit whom and how often, the health each of their spells took, damage dealt and taken per bot, and the Moments of Opportunity created. Each run is written to a dated JSON file (schema `bezgelor.encounter_sim.v1`) and a Markdown report with the command that reproduced it, in [test-reports](test-reports/).

**Known limits** (tracked in [#171](https://github.com/Bezgelor/bezgelor/issues/171)):

* The bots have **unlimited resources**. Their damage is paced only by global cooldown, ability cooldowns and cast times, so it is higher than a real player's. Fights end faster than they should.
* The **healer logic is simple.** It does not weigh how strong a heal is, keep a heal back for a hit that is coming, or use shields.
* Bots **do not use** tier-upgraded abilities, AMPs, defensive cooldowns, call-outs or positional play. Players do.
* **Damage per spell** is health lost. What a shield or an absorb held is not counted. Reports written before it was measured show a dash.
* Runs are slow (a full Stormtalon's Lair report of five encounters, twice each, takes about 25 minutes of real time).
* The bots are not real characters, so a few database rows (for example public event history) are refused. That is logged and harmless.

Because of those limits, a simulated time is a relative measure that tells us whether a fight is wildly off, not a prediction of what a group of players will do.

### 4. People in the real client

The last layer is the only one that can say whether a fight feels right: whether a telegraph looks like the footage, whether a mechanic is readable, whether a boss is fun. Each instance has a `client-test` issue with the exact steps. See "How to help".

## How tuning is done

An encounter can override health or damage by difficulty. For example, Blade-Wind on Normal uses this health value:

```json
{"tuning": {"normal": {"health": 117590}}}
```

* **Health.** Bezgelor targets the final live game. The server's creature formula (BaseHealth' + 14 x Stamina' from the creature's level row, multipliers and Creature2OverrideProperties; [semantic registry](semantic-registry.md)) reproduces the final-era retail captures and most archived pages, so a boss without a tuned health uses it. Older guides and archived pages that differ (Dulfy 2014, Jabbithole Drop 5) are an earlier era: the final build's rows are higher, and we keep the final build's value. Where we set a number ourselves (a simulator tuning) it is labelled designed. The three Normal bosses in Stormtalon's Lair use recorded health: 117,590 for Blade-Wind, 137,250 for Aethros and 225,000 for Stormtalon.
* **Damage scale.** A multiplier on everything the boss deals. Dungeons, adventures, expeditions and world bosses use **1.0**, the client formula unscaled, as retail. So do the raids. One list holds a value for every place (`held_attacks.json`), and each of them is 1.0.

**Why it was 0.08.** Until 2026-12 normal-difficulty dungeon bosses used 0.08. Found by the simulator ([#169](https://github.com/Bezgelor/bezgelor/issues/169)): five level 20 bots in level 18 to 20 green gear (about 11,500 health each) wiped against every Stormtalon's Lair boss within 20 to 90 seconds at the damage the client's creature formula gives, whatever they did. A scale of 0.08 is the value at which the simulated group clears the bosses with few deaths. It is a designed value, labelled as such, not a retail one.

**Was the formula wrong?** We checked, and found no formula bug. With the damage calculator on the real spell rows, the inputs match the client's shape and NexusForever's; one of Aethros's veteran Torrent rows comes out at 20,500 to 28,200 after a level 50 player's armor, against the guide's "about 20k"; and the ratio of a hit to a player's health is the same at level 20 and level 50. What the bots lack that players have is what probably caused the wipes: shields, upgraded abilities and AMPs, defensive cooldowns, call-outs for interrupts and positions, and a healer that heals. So **the damage scale was a tuning knob for what the bots cannot do, not a fix for a formula**. Since real players have all of that, the dungeons, adventures, expeditions, world bosses and raids are back at 1.0; measured hits on this server at 1.0 match retail videos (Protogames Academy, Fragment Zero, Infestation). The raids' health is still the one tuned for the simulated raid. One real bug turned up on the way and is fixed: scripted spawns without a captured level took a random level from 1 to 50, so Kraggar spawned at level 11.

**Target kill times.** The Stormtalon's Lair test asserts a kill within 5 minutes for Blade-Wind, 6 for Aethros and Stormtalon, and 4 for the minibosses; these are designed upper bounds, because retail times are only roughly known (next section). For Kraggar the target is a kill by 20 bots within 10 minutes with most of the group alive, inside a 5 to 15 minute range that is a guess. Within those bounds, health stays at the reference value until the simulator models resources; then we retune from a new run.

## How we compare with retail

This is the part to read carefully, because it is easy to overstate.

**None of these kill times was measured from footage.** Players' recordings have since settled details of some fights and quest scenes, but, as of release 1.2.11, no kill time. The "retail" kill times below are estimates made from video lengths, descriptions, and guide text, not measured from footage. So:

* The "retail" kill times in our reports are **estimates**, made from the lengths and descriptions of normal-mode videos and from guide text. They are not measured from footage and not timed against any particular run.
* Every one is a **guess** in our labelling. The only exception would be a source that states a kill time outright, and for these encounters we have found none.
* The comparison is a **coarse sanity check**: is the simulated kill within a factor of two or three of "a few minutes", or is it ten seconds or an hour? It is not a timing match.

Exactly what was used:

* **Stormtalon's Lair.** The dungeon doc says normal-mode videos show kills of about 1.5 to 4 minutes per boss and a 25 to 35 minute run, and that no guide gives ability cooldowns. The report's per-boss figures (Blade-Wind 2 to 3 minutes, Aethros 2.5 to 3.5, Stormtalon 3 to 4, minibosses about 1.5) sit inside that span; they are not individually sourced. Only Blade-Wind's carries the words "guess from their length" in the report.
* **Kraggar.** No retail kill time is published at all. The only retail fact is an official 2015 post saying he was balanced for 20 players. The 5 to 15 minute range is a guess for a boss of that size, and the simulated 6:32 is, in the research doc's words, "a target, not a measurement".
* **Level 2 dungeons and expeditions.** No retail time is recorded, and none is simulated.

The Stormtalon's Lair report also says that Blade-Wind and Aethros "fall in or near the retail range" and that Stormtalon and the minibosses die "2 to 4 times faster than in the normal-mode videos". Read those as "against our estimate": Aethros at about 2:00 is below his 2.5 to 3.5 minute estimate, not in it, and "the videos" were not timed.

A timed comparison needs a person (or footage with a timestamp). If you have one, see the next section.

**Numbers are different from timings.** Boss health, level, interrupt armor and phase thresholds do not need footage: archived Jabbithole pages and Dulfy's guides state them, and [the ground-truth reconciliation](ground-truth-reconciliation.md) checks our data against them boss by boss. Those comparisons are labelled **reference**, unlike the kill times above. They find, for example, that our interrupt armor agrees with the veteran guides for 7 of 8 bosses and mechanics checked, and that the formula gives the six veteran bosses of Stormtalon's Lair and the Ruins of Kel Voreth 1,396,641 health each where the guides say 1,000,000 to 1,200,000.

<!-- results:begin (generated by tools/community/instance_results.py) -->

## Results

<!-- Generated by `python3 -I tools/community/instance_results.py` (check with `--check`). Regenerate after any change to a sim report, a `tuning` block or an instance level. -->

Updated automatically from the instance data files and the newest simulator report of each instance in [test-reports](test-reports/); see [how](../../tools/community/instance_results.py).

How to read the columns:

* **Level**: the fidelity level reached (1 Working, 2 Complete, 3 Checked, which for an instance means tuned; see above).
* **Health (data)** and **Damage scale**: the `tuning` of the encounter in the data file, normal difficulty. "(formula)" means no override: the server's creature formula (the final build's tables, BaseHealth' + 14 x Stamina'; [semantic registry](semantic-registry.md)) at the instance's normal level. A damage scale of 1.0 is the client formula unscaled (retail) (see how tuning is done).
* **Simulated kill**: median and range over the simulator runs of the newest report, and how many of the runs killed the boss. The bots are not players: read it as a relative measure, not a prediction.
* **Wipes / deaths**: totals over all runs.
* Simulator results describe the settings used for the linked run. The Stormtalon's Lair run predates the changes to boss health and the removal of the damage reductions. Its kill times and wipe counts need a new run with the current settings.
* At Level 2 (not simulated), health is the published figure where a guide gives one and an estimate otherwise (Sanctuary of the Swordmaiden: only the Ravager's veteran health is published), and the damage scale in the data file is the retail 1.0; no simulation has tuned either for these dungeons.
* **Retail reference (label)**: what the report compares against. Always **guess**: see "How we compare with retail".

## Dungeons

### Stormtalon's Lair (dungeon, level 20)

Fidelity level 3. Simulated with report [stormtalons-lair-sim-2026-10-13.md](test-reports/stormtalons-lair-sim-2026-10-13.md) (commit `64505404`), 2026-10-13.

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Blade-Wind the Invoker | 3 | 117,590 (sim ran at 117,600) | 1.0 (default) | 2:30 (2:29 to 2:30), 2 of 2 killed | 0 / 0 | 2-3 min (guess: estimate from normal-mode video lengths and descriptions); label: guess | #179, #169, #170, #171, #168 |
| Aethros | 3 | 137,250 (sim ran at 220,000) | 1.0 (default) | 3:11 (3:08 to 3:13), 2 of 2 killed | 0 / 5 | 2.5-3.5 min, two Tempests (guess: estimate from normal-mode video lengths and descriptions); label: guess | #179, #169, #170, #171, #168 |
| Stormtalon | 3 | 225,000 (sim ran at 650,000) | 1.0 (default) | 3:37 (3:19 to 3:55), 2 of 2 killed | 0 / 0 | 3-4 min, two Static Waves (guess: estimate from normal-mode video lengths and descriptions); label: guess | #179, #169, #170, #171, #168 |
| Arcanist Breeze-Binder (optional, random) | 2 | 128,375 (sim ran at 260,000) | 1.0 (default) | 1:25 (1:24 to 1:27), 2 of 2 killed | 0 / 0 | about 1.5 min (guess: estimate from normal-mode video lengths and descriptions); label: guess | #179, #169, #170, #171, #168 |
| Overseer Drift-Catcher (optional, random) | 2 | 128,375 (sim ran at 260,000) | 1.0 (default) | 1:09 (1:08 to 1:10), 2 of 2 killed | 0 / 0 | about 1.5 min (guess: estimate from normal-mode video lengths and descriptions); label: guess | #179, #169, #170, #171, #168 |

Issues: [#179](https://github.com/Bezgelor/bezgelor/issues/179) (client test); #169 damage scale, #170 telegraph sizes, #171 simulator limits, #168 leftovers.

What the retail reference rests on: The dungeon doc (`docs/dungeons/stormtalons-lair.md`, "Timings") says: no guide gives ability cooldowns, and normal-mode videos show kills of about 1.5 to 4 minutes per boss and a 25 to 35 minute run. Those are read from the videos' lengths and descriptions, not from timed footage. The per-boss figures in the table are the simulator test's own estimates inside that span; none is cited individually.

### Ruins of Kel Voreth (dungeon, level 25)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Grond the Corpsemaker | 2 | 341,284 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #177, #176, #172, #173, #174, #175 |
| Darkwitch Gurka (optional) | 2 | 170,642 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #177, #176, #172, #173, #174, #175 |
| Slavemaster Drokk | 2 | 213,178 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #177, #176, #172, #173, #174, #175 |
| Forgemaster Trogun | 2 | 248,048 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #177, #176, #172, #173, #174, #175 |

Issues: [#177](https://github.com/Bezgelor/bezgelor/issues/177) (client test); #176 Level 3, #172 veteran, #173 veteran, #174 Gurka, #175 challenge 846.

### Skullcano (dungeon, level 35)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Stew-Shaman Tugga (optional) | 2 | 376,569 (formula) | 1.0 | not simulated yet |  | none recorded | #202, #207, #203, #204, #205, #206 |
| Thunderfoot | 2 | 355,709 (formula) | 1.0 | not simulated yet |  | none recorded | #202, #207, #203, #204, #205, #206 |
| Bosun Octog | 2 | 327,049 (formula) | 1.0 | not simulated yet |  | none recorded | #202, #207, #203, #204, #205, #206 |
| Quartermaster Gruh'ar (optional) | 2 | 244,019 (formula) | 1.0 | not simulated yet |  | none recorded | #202, #207, #203, #204, #205, #206 |
| Mordechai Redmoon | 2 | 354,679 (formula) | 1.0 | not simulated yet |  | none recorded | #202, #207, #203, #204, #205, #206 |

Issues: [#202](https://github.com/Bezgelor/bezgelor/issues/202) (client test); #207 Level 3, #203 jump-aware tremor, #204 Mordechai, #205 veteran, #206 environment.

### Sanctuary of the Swordmaiden (dungeon, level 40)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Deadringer Shallaos | 2 | 527,747 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Ondu Lifeweaver | 2 | 1,097,747 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Moldwood Overlord Skash | 2 | 582,747 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Rayna Darkspeaker | 2 | 536,907 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Spiritmother Selene the Corrupted | 2 | 468,037 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Corrupted Edgesmith Torian (miniboss) | 2 | 394,873 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Corrupted Lifecaller Khalee (miniboss) | 2 | 458,083 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Corrupted Deathbringer Dareia (miniboss) | 2 | 407,113 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Hammerfist Moldjaw (miniboss) | 2 | 401,033 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Lifeweaver Guardian (miniboss) | 2 | 407,113 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Flame-Crazed Demon (miniboss) | 2 | 248,873 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |
| Elder Moldwood Ravager (miniboss) | 2 | 407,113 (formula) | 1.0 | not simulated yet |  | none recorded | #201, #199, #195, #198, #194 |

Issues: [#201](https://github.com/Bezgelor/bezgelor/issues/201) (client test); #199 Level 3, #195 Shallaos, #198 unmodelled spells, #194 Rayna challenge.

### Protogames Academy (dungeon, level 10)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Invulnotron | 2 | 49,350 | 1.0 (default) | not simulated yet |  | none recorded | #223, #227, #224, #225, #226 |
| Gromka the Flamewitch | 2 | 65,690 | 1.0 (default) | not simulated yet |  | none recorded | #223, #227, #224, #225, #226 |
| Iruki Boldbeard | 2 | 65,690 | 1.0 (default) | not simulated yet |  | none recorded | #223, #227, #224, #225, #226 |
| Seek-N-Slaughter | 2 | 105,000 | 1.0 (default) | not simulated yet |  | none recorded | #223, #227, #224, #225, #226 |
| Icebox Mk. 2 | 2 | 105,000 | 1.0 (default) | not simulated yet |  | none recorded | #223, #227, #224, #225, #226 |
| Super-Invulnotron | 2 | 110,000 | 1.0 (default) | not simulated yet |  | none recorded | #223, #227, #224, #225, #226 |
| Wrathbone | 2 | 130,690 | 1.0 (default) | not simulated yet |  | none recorded | #223, #227, #224, #225, #226 |

Issues: [#223](https://github.com/Bezgelor/bezgelor/issues/223) (client test); #227 Level 3, #224 veteran, #225 interactions, #226 unguided fights.

### Ultimate Protogames (dungeon, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Bev-O-Rage (vending machine) | 2 | 2,538,856 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| Slimy Feast | 2 | 2,500,014 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| Hut-Hut (football) | 2 | 2,400,000 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| Elemental Master (Elemental Hospital) | 2 | 1,302,657 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| The Gatekeeper (Sneaky Prison) | 2 | 771,409 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| The Warden (Sneaky Prison) | 2 | 830,314 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| Mondo's Monstrosity (Lost and Found) | 2 | 1,369,030 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| Bubbles (Squirgnasium) | 2 | 1,430,014 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| The Incinerator (Destruct-O-Derby) | 2 | 1,000,000 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| Ruffles (Protostar Petting Zoo) | 2 | 3,420,014 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |
| Grimvoid marauders (H.M.S. Phineas) | 2 | 62,700 | 1.0 | not simulated yet |  | none recorded | #246, #250, #247, #248, #249 |

Issues: [#246](https://github.com/Bezgelor/bezgelor/issues/246) (client test); #250 Level 3, #247 player-action rooms, #248 stealth, #249 unbuilt challenges.

## Adventures

### Crimelords of Whitevale (adventure, level 40)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Goonbot (No Place Like Home) (miniboss) | 2 | 202,720 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Captain Onghr (I, Captain) | 2 | 339,080 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Cap'n Barugh (Loose Ends: Redmoon) | 2 | 257,920 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Tragg (The Meatlocker) | 2 | 266,270 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Overbot (Loose Ends: Protostar) | 2 | 471,010 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Haggar the Hammer (Loose Ends: Darkspur) | 2 | 217,000 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Bad Cop Skarn (Redmoon Rescue) | 2 | 252,462 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Assassin Kozrek (Big Trouble in Little Mikros) (miniboss) | 2 | 208,500 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Sureshot" Semi Wric (miniboss) | 2 | 203,500 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Quick Draw" Jensen (miniboss) | 2 | 223,500 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Assassin Alcina (miniboss) | 2 | 208,500 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Ma" Thrasher (Blood Feud) (miniboss) | 2 | 433,800 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Pa" Thrasher (Training Day) (miniboss) | 2 | 135,840 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Deserter Drekaar (miniboss) | 2 | 135,850 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Deserter Kolaza (miniboss) | 2 | 140,560 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Deserter Zania (miniboss) | 2 | 134,670 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| Protostar Hackerbot (Defend the Null Point!) (miniboss) | 2 | 109,620 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Scars" Bragg (miniboss) | 2 | 215,600 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Bigtime" Zorgg (miniboss) | 2 | 205,600 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Double Tap" Vincenzok (miniboss) | 2 | 205,600 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Hot Stuff" Grazati (miniboss) | 2 | 245,600 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Scars" Bragg (miniboss) | 2 | 215,600 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Bigtime" Zorgg (miniboss) | 2 | 205,600 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Double Tap" Vincenzok (miniboss) | 2 | 205,600 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |
| "Hot Stuff" Grazati (miniboss) | 2 | 245,600 | 1.0 | not simulated yet |  | none recorded | #262, #267, #263, #264, #265, #266 |

Issues: [#262](https://github.com/Bezgelor/bezgelor/issues/262) (client test); #267 Level 3, #263 bikes and carrying, #264 CSI and escorts, #265 boss mechanics, #266 notoriety.

### The Hycrest Insurrection (adventure, level 15, Exile)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Arsenax Severus (Priority Target) | 2 | 58,900 (formula) | 1.0 | not simulated yet |  | none recorded | #268, #269, #270, #271, #272 |
| Arsenax Severus (Breach of Protocol) | 2 | 58,900 (formula) | 1.0 | not simulated yet |  | none recorded | #268, #269, #270, #271, #272 |
| Major Rhadman | 2 | 108,900 (formula) | 1.0 | not simulated yet |  | none recorded | #268, #269, #270, #271, #272 |
| Lieutenant Feraakh | 2 | 61,020 (formula) | 1.0 | not simulated yet |  | none recorded | #268, #269, #270, #271, #272 |
| "Twitchy" Groo | 2 | 60,383 (formula) | 1.0 | not simulated yet |  | none recorded | #268, #269, #270, #271, #272 |
| Twilo Pim | 2 | 60,383 (formula) | 1.0 | not simulated yet |  | none recorded | #268, #269, #270, #271, #272 |
| Field Intelligence Agent | 2 | 28,076 (formula) | 1.0 | not simulated yet |  | none recorded | #268, #269, #270, #271, #272 |
| Suppressionbot Mk. II | 2 | 63,569 (formula) | 1.0 | not simulated yet |  | none recorded | #268, #269, #270, #271, #272 |

Issues: [#268](https://github.com/Bezgelor/bezgelor/issues/268) (client test); #269 Level 3, #270 achievements, #271 stand-in mechanics, #272 open questions.

### The Malgrave Trail (adventure, level 45)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Gurk (the Blacksun Bash Brothers) | 2 | 1,137,139 | 1.0 | not simulated yet |  | none recorded | #281, #285, #282, #283, #284 |
| Murk (the Blacksun Bash Brothers) | 2 | 1,137,139 | 1.0 | not simulated yet |  | none recorded | #281, #285, #282, #283, #284 |
| Elemental Horror (Seaview Plateau) | 2 | 464,517 | 1.0 | not simulated yet |  | none recorded | #281, #285, #282, #283, #284 |
| Blisterbone Dreglord (Blisterbone Staging Grounds) | 2 | 521,809 | 1.0 | not simulated yet |  | none recorded | #281, #285, #282, #283, #284 |
| Ob'mar (Bonebreaker Village) | 2 | 1,336,090 | 1.0 | not simulated yet |  | none recorded | #281, #285, #282, #283, #284 |
| Skywing Stormmother (Skywing Outpost) | 2 | 352,010 | 1.0 | not simulated yet |  | none recorded | #281, #285, #282, #283, #284 |
| Sunfeather Eviscerator (Sunfeather Nesting Grounds) (miniboss) | 2 | 531,161 | 1.0 | not simulated yet |  | none recorded | #281, #285, #282, #283, #284 |

Issues: [#281](https://github.com/Bezgelor/bezgelor/issues/281) (client test); #285 Level 3, #282 Path actions and carrying, #283 boss mechanics, #284 mine, resource bar, achievements.

### The Siege of Tempest Refuge (adventure, level 30)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Advanced Warbot (Warbot Boss) | 2 | 422,570 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Esper Moko (Esper Boss) | 2 | 371,600 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Elementalist Vermilius (Elementalist Boss) | 2 | 397,610 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Legion Assault Tank (Tank Boss) | 2 | 271,050 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Corporal Vizrek (Berserker Boss) | 2 | 422,570 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Agent Razios (Stalker Boss) | 2 | 388,780 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Chief Engineer Vortec (Engineer Boss) | 2 | 400,460 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Marksman Decimus (Spellslinger Boss) | 2 | 423,800 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Siren Aria (Sonic Boss) | 2 | 244,400 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Physician Astius (Medic) (miniboss) | 2 | 155,910 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Bruiser Shuni (Brute) (miniboss) | 2 | 167,940 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Bloodshaman Vakaza (Frost) (miniboss) | 2 | 159,840 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Saboteur Arminex (Reaper) (miniboss) | 2 | 159,840 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Exile Warbot (Warbot Boss) | 2 | 422,570 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Esper Alderblade (Esper Boss) | 2 | 371,600 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Elementalist Blazewood (Elementalist Boss) | 2 | 397,610 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| FCON Defense Tank (Tank Boss) | 2 | 271,050 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Sergeant Berog (Berserker Boss) | 2 | 422,570 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Agent Blackwatch (Stalker Boss) | 2 | 388,780 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| "Dynamite" Dax (Engineer Boss) | 2 | 400,460 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Sharpshooter Sparks (Spellslinger Boss) | 2 | 423,800 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Evoker Peale (Sonic Boss) | 2 | 244,400 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Medic Springwell (Medic) (miniboss) | 2 | 155,910 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Trooper Bashok (Brute) (miniboss) | 2 | 167,940 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Elementalist Frostleaf (Frost) (miniboss) | 2 | 159,840 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |
| Reaper Ludov (Reaper) (miniboss) | 2 | 159,840 | 1.0 | not simulated yet |  | none recorded | #295, #298, #296, #297 |

Issues: [#295](https://github.com/Bezgelor/bezgelor/issues/295) (client test); #298 Level 3, #296 boss mechanics, #297 lanes, troop numbers, vignette, achievements.

### War of the Wilds (adventure, level 25)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Lord Hoarfrost (neutral shrine boss, the middle) | 2 | 255,850 | 1.0 | not simulated yet |  | none recorded | #319, #318, #313, #314, #315, #316, #317 |
| The Frozen Corrupter (neutral shrine boss, the north) | 2 | 242,850 | 1.0 | not simulated yet |  | none recorded | #319, #318, #313, #314, #315, #316, #317 |
| Glaciax (neutral shrine boss, the south) | 2 | 264,520 | 1.0 | not simulated yet |  | none recorded | #319, #318, #313, #314, #315, #316, #317 |
| Samu-Samu Chieftain (the Moodie shaman on the Giant Totem) | 2 | 115,114 | 1.0 | not simulated yet |  | none recorded | #319, #318, #313, #314, #315, #316, #317 |
| Giant Moodie Totem | 2 | 285,761 | 1.0 (default) | not simulated yet |  | none recorded | #319, #318, #313, #314, #315, #316, #317 |
| Giant Skeech Totem | 2 | 285,761 | 1.0 (default) | not simulated yet |  | none recorded | #319, #318, #313, #314, #315, #316, #317 |

Issues: [#319](https://github.com/Bezgelor/bezgelor/issues/319) (client test); #318 Level 3, #313 map: control points, lanes, #314 armies, promotions, level, #315 champion kits, #316 boss mechanics, #317 rookie challenge, achievements, rewards.

### The Bay of Betrayal (adventure, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Calidor Antevian (Security Hub Sigma) | 2 | 1,175,000 | 1.0 (default) | not simulated yet |  | none recorded | #339, #334, #335, #336, #337, #338 |
| Varmintron (Trial of Cunning) | 2 | 423,000 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #339, #334, #335, #336, #337, #338 |
| Gopherzoid (Trial of Cunning) | 2 | 423,000 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #339, #334, #335, #336, #337, #338 |

Issues: [#339](https://github.com/Bezgelor/bezgelor/issues/339) (client test); #334 Level 3, #335 boss mechanics, #336 Technopathy, #337 places, hazards, flavour, #338 rookie challenge, achievements, rewards.

## Expeditions

### Evil from the Ether (expedition, level 20 to 26)

Fidelity level 1-2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Security Chief Kondovich | 1-2 | 28,300 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #167, #146 |
| Insane Crew Chief (miniboss) | 1-2 | 11,279 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #167, #146 |
| Katja Zarkhov | 1-2 | 28,300 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #167, #146 |

Issues: [#167](https://github.com/Bezgelor/bezgelor/issues/167) (client test); #146 kits are guesses.

### Outpost M-13 (expedition, level 12 and up)

Fidelity level 1-2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| "Ransacker" Rorgh | 1-2 | 4,813 (formula) | 1.0 (default) | not simulated yet |  | none recorded | #167, #146 |
| Hive Queen | 1-2 | 10,489 | 1.0 (default) | not simulated yet |  | none recorded | #167, #146 |

Issues: [#167](https://github.com/Bezgelor/bezgelor/issues/167) (client test); #146 kits are guesses.

### They Came from Fragment Zero! (expedition, level 6)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Prototype Alpha | 2 | 3,012 | 1.0 | not simulated yet |  | none recorded | #362, #355, #357, #361 |
| Prototype Beta | 2 | 3,012 | 1.0 | not simulated yet |  | none recorded | #362, #355, #357, #361 |
| Prototype Delta | 2 | 3,012 | 1.0 | not simulated yet |  | none recorded | #362, #355, #357, #361 |
| Project "Matron" | 2 | 3,012 | 1.0 | not simulated yet |  | none recorded | #362, #355, #357, #361 |
| Life-Overseer | 2 | 2,375 | 1.0 | not simulated yet |  | none recorded | #362, #355, #357, #361 |

Issues: [#362](https://github.com/Bezgelor/bezgelor/issues/362) (client test); #355 Level 3, #357 beams, Boon, veteran objectives, #361 veteran, doors.

### Infestation (expedition, level 19)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Cyclopean Parasite | 2 | 32,993 | 1.0 | not simulated yet |  | none recorded | #362, #355, #358, #361 |
| Lashing Fiend (miniboss) | 2 | 9,106 | 1.0 | not simulated yet |  | none recorded | #362, #355, #358, #361 |

Issues: [#362](https://github.com/Bezgelor/bezgelor/issues/362) (client test); #355 Level 3, #358 vignette, decompression, the fiend, #361 veteran, doors.

### Rage Logic (expedition, level 27)

Fidelity level 1. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Axiom | 1 | 34,881 | 1.0 | not simulated yet |  | none recorded | #362, #356, #359, #355, #361 |

Issues: [#362](https://github.com/Bezgelor/bezgelor/issues/362) (client test); #356 Level 2, #359 speeders, hoverbikes, #355 Level 3, #361 veteran, doors.

### Space Madness (expedition, level 31)

Fidelity level 1+. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Inferno Intensity | 1+ | 54,574 | 1.0 | not simulated yet |  | none recorded | #362, #356, #360, #355, #361 |
| Thunder Surger | 1+ | 41,738 | 1.0 | not simulated yet |  | none recorded | #362, #356, #360, #355, #361 |
| Decrepit Atrocity | 1+ | 54,574 | 1.0 | not simulated yet |  | none recorded | #362, #356, #360, #355, #361 |
| Exact Change 3.0 | 1+ | 41,738 | 1.0 | not simulated yet |  | none recorded | #362, #356, #360, #355, #361 |

Issues: [#362](https://github.com/Bezgelor/bezgelor/issues/362) (client test); #356 Level 2, #360 stages, sanity, #355 Level 3, #361 veteran, doors.

### Deep Space Exploration (expedition, level 33)

Fidelity level 1. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Captain Rotfin | 1 | 47,096 | 1.0 | not simulated yet |  | none recorded | #362, #356, #359, #355, #361 |
| Riptide the Stone Serpent | 1 | 47,096 | 1.0 | not simulated yet |  | none recorded | #362, #356, #359, #355, #361 |
| Irontide the Venom Snake (miniboss) | 1 | 47,096 | 1.0 | not simulated yet |  | none recorded | #362, #356, #359, #355, #361 |
| Biolancer Goliath (miniboss) | 1 | 17,623 | 1.0 | not simulated yet |  | none recorded | #362, #356, #359, #355, #361 |

Issues: [#362](https://github.com/Bezgelor/bezgelor/issues/362) (client test); #356 Level 2, #359 ship transitions, #355 Level 3, #361 veteran, doors.

### The Gauntlet (expedition, level 41)

Fidelity level 1. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Shock King | 1 | 82,094 | 1.0 | not simulated yet |  | none recorded | #362, #356, #360, #355, #361 |
| Slice (miniboss) | 1 | 65,807 | 1.0 | not simulated yet |  | none recorded | #362, #356, #360, #355, #361 |
| Dice (miniboss) | 1 | 55,284 | 1.0 | not simulated yet |  | none recorded | #362, #356, #360, #355, #361 |
| "Bonebreaker" Zoragg (miniboss) | 1 | 33,907 | 1.0 | not simulated yet |  | none recorded | #362, #356, #360, #355, #361 |

Issues: [#362](https://github.com/Bezgelor/bezgelor/issues/362) (client test); #356 Level 2, #360 arenas, dance-off, #355 Level 3, #361 veteran, doors.

## Raids

### Datascape (raid, level 50, 20 players)

Fidelity level 2. Simulated with report [datascape-sim-2026-10-14.md](test-reports/datascape-sim-2026-10-14.md) (commit `7d770218`), 2026-10-15.

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| System Daemons | 2 | 14,400,014 (sim ran at 5,000,000) | 1.0 | no kill in 1 run | 0 / 0 | no published kill time; label: guess | #261, #256, #257, #258, #259, #260 |
| Maelstrom Authority | 3 | 28,350,000 (sim ran at 4,500,000) | 1.0 | 5:27 (5:27 to 5:27), 1 of 1 killed | 0 / 6 | no published kill time; label: guess | #261, #256, #257, #258, #259, #260 |
| Gloomclaw | 3 | 21,000,014 (sim ran at 7,000,000) | 1.0 | 7:53 (7:53 to 7:53), 1 of 1 killed | 0 / 0 | no published kill time; label: guess | #261, #256, #257, #258, #259, #260 |
| Volatility Lattice | 2 | 22,087,976 (sim ran at 9,939,589) | 1.0 (default) | no kill in 1 run | 1 / 20 | no published kill time; label: guess | #261, #256, #257, #258, #259, #260 |
| Avatus | 2 | 72,000,016 (sim ran at 12,000,000) | 1.0 | no kill in 1 run | 1 / 20 | no published kill time; label: guess | #261, #256, #257, #258, #259, #260 |
| Limbo Infomatrix | 2 | client formula | 1.0 (default) | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Elemental Pair, Vortex Alpha (Megalith and its weekly partner) | 1+ | client formula | 1.0 (default) | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Elemental Pair, Vortex Beta (Hydroflux and its weekly partner) | 1+ | client formula | 1.0 (default) | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Elemental Pair, Vortex Delta (Visceralus and its weekly partner) | 1+ | client formula | 1.0 (default) | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Optimized Memory Probe P2-Z (miniboss) | 1 | 15,950,014 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Bio-Enhanced Broodmother (miniboss) | 1 | 18,000,000 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Fully-Optimized Canimid (miniboss) | 1 | 22,280,014 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Logic Guided Rockslide (miniboss) | 1 | 12,350,014 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Frost-Boulder Avalanche (miniboss) | 1 | 14,500,014 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Frostbringer Warlock (miniboss) | 1 | 15,900,000 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Warmonger Agratha (miniboss) | 1 | 12,500,000 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Warmonger Chuna (miniboss) | 1 | 12,500,000 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Warmonger Talarii (miniboss) | 1 | 12,500,000 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Grand Warmonger Tar'gresh (miniboss) | 1 | 14,500,000 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Abstract Augmentation Algorithm (miniboss) | 1 | 10,980,000 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Hyper-Accelerated Skeledroid (miniboss) | 1 | 21,330,000 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |
| Augmented Herald of Avatus (miniboss) | 1 | 9,120,000 | 1.0 | not simulated yet |  | none recorded | #261, #256, #257, #258, #259, #260 |

Issues: [#261](https://github.com/Bezgelor/bezgelor/issues/261) (client test); #256 pairs, #257 minibosses and trash, #258 geometry and menu, #259 unbuilt mechanics, #260 Level 3.

### Genetic Archives (raid, level 50, 20 players)

Fidelity level 2. Simulated with report [genetic-archives-sim-2026-10-14.md](test-reports/genetic-archives-sim-2026-10-14.md) (commit `7d770218`), 2026-10-15.

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Experiment X-89 | 3 | 23,170,014 (sim ran at 5,792,504) | 1.0 | 3:18 (3:18 to 3:18), 1 of 1 killed | 0 / 11 | no enrage (running out of floor); no published kill time; label: guess | #241, #208, #209, #210, #211, #212 |
| Kuralak the Defiler | 3 | 29,001,722 (sim ran at 10,150,603) | 1.0 | 6:21 (6:21 to 6:21), 1 of 1 killed | 0 / 1 | 16-egg enrage: the fifth Cultivate, 73 + 4 x 66 = 337 s into phase 2 (RaidCore); label: guess | #241, #208, #209, #210, #211, #212 |
| Phagetech Prototypes | 3 | 8,501,722 (sim ran at 3,825,775) | 1.0 | 6:02 (6:02 to 6:02), 1 of 1 killed | 0 / 0 | berserk at 585 s (RaidCore); label: guess | #241, #208, #209, #210, #211, #212 |
| Phage Maw | 3 | 18,351,722 (sim ran at 8,258,275) | 1.0 | 6:02 (6:02 to 6:02), 1 of 1 killed | 0 / 0 | bomb waves 20/49/78 s, timeout 104 s, air phase 45 s (RaidCore); label: guess | #241, #208, #209, #210, #211, #212 |
| Phageborn Convergence | 3 | 10,001,722 each of its four bosses (sim ran at 2,500,000; the encounter's own unit is an invisible controller) | 1.0 | 6:13 (6:13 to 6:13), 1 of 1 killed | 0 / 0 | midphase at 87 s then every 60 s, 29.5 s each; Equalize 31.5 s then 37 s (RaidCore); label: guess | #241, #208, #209, #210, #211, #212 |
| Dreadphage Ohmna | 2 | 24,500,000 (sim ran at 5,000,000) | 1.0 | no kill in 2 runs | 1 / 39 | Torrent every 60 s (40 s with the Maws); leech every ~25 s (RaidCore); label: guess | #241, #208, #209, #210, #211, #212 |
| Hideously Malformed Mutant (miniboss) | 1 | 10,251,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |
| Gravitron Operator (miniboss) | 1 | 11,711,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |
| Fetid Miscreation (miniboss) | 1 | 12,401,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |
| Genetic Monstrosity (miniboss) | 1 | 12,501,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |
| Phagetech Guardian C-148 (miniboss) | 1 | 11,111,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |
| Phagetech Guardian C-432 (miniboss) | 1 | 11,111,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |
| Malfunctioning Battery{p:Malfunctioning Batteries} (miniboss) | 1 | 14,001,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |
| Malfunctioning Piston (miniboss) | 1 | 14,001,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |
| Malfunctioning Dynamo (miniboss) | 1 | 14,001,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |
| Malfunctioning Gear (miniboss) | 1 | 14,001,722 | 1.0 | not simulated yet |  | none recorded | #241, #208, #209, #210, #211, #212 |

Issues: [#241](https://github.com/Bezgelor/bezgelor/issues/241) (client test); #208 platforms and tiles, #209 phase realm, throw, #210 minibosses and trash, #211 Kuralak, Convergence, timings, #212 simulator.

### Redmoon Terror (raid, level 50, 20 players)

Fidelity level 2. Simulated with report [redmoon-terror-sim-2026-10-14.md](test-reports/redmoon-terror-sim-2026-10-14.md) (commit `7d770218`), 2026-10-15.

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Swabbie Ski'Li (the Shredder) | 3 | 43,660,000 (sim ran at 15,000,000) | 1.0 | 6:58 (6:58 to 6:58), 1 of 1 killed | 0 / 0 | the saws at the end of each leg, waves at 11/45/66 % of a leg, lanes W/M/E (RaidCore); no published kill time; label: guess | #333, #328, #329, #330, #331, #332 |
| Robomination | 3 | 80,000,000 (sim ran at 6,000,000) | 1.0 | 5:35 (5:35 to 5:35), 1 of 1 killed | 0 / 0 | Crush 7.5 s then 17.5 s, laser 18.5 s then 42.5 s, belch 15.6 s then 31.75 s, arms every 45 s, mazes at 75 and 50 % (RaidCore); no published kill time; label: guess | #333, #328, #329, #330, #331, #332 |
| Chief Engineer Wilbargh and Head Engineer Orvulgh | 3 | 38,000,000 (sim ran at 10,000,000) | 1.0 | 6:03 (6:03 to 6:03), 1 of 1 killed | 0 / 0 | Liquidate 12 s then 22 s, Electroshock 11 s then 18 s, cores at 30 %, Engine Heat (RaidCore); no published kill time; label: guess | #333, #328, #329, #330, #331, #332 |
| Mordechai Redmoon | 3 | 75,000,000 (sim ran at 5,000,000) | 1.0 | 5:55 (5:55 to 5:55), 1 of 1 killed | 0 / 0 | airlocks at 85/60/35/10 %, Shatter Shock 11 s then 22 s, Vicious Barrage 19 s then 44 s, orbs 22 s then 27 s (RaidCore); the challenge asks for under 4 minutes; no published kill time; label: guess | #333, #328, #329, #330, #331, #332 |
| Star-Eater the Voracious | 3 | 126,000,000 (sim ran at 11,000,000) | 1.0 | 7:47 (7:47 to 7:47), 1 of 1 killed | 0 / 0 | Chaos Orbs at 85 % then 80 s and 85 s, the Supernova at 65/35/5 % with a 25 s wipe (RaidCore); no published kill time; label: guess | #333, #328, #329, #330, #331, #332 |
| Starmap (Navigation Core) | 3 | 150,000,000 (sim ran at 8,000,000) | 1.0 | 6:36 (6:36 to 6:36), 1 of 1 killed | 0 / 0 | an asteroid every 26 s, a World Ender from 52 s every 78 s, Catastrophic Solar Event at 75/45/12 % (RaidCore); no published kill time; label: guess | #333, #328, #329, #330, #331, #332 |
| Laveka the Dark-Hearted | 3 | 160,000,000 (sim ran at 7,000,000) | 1.0 | 5:35 (5:35 to 5:35), 1 of 1 killed | 0 / 0 | barriers at 75/50/25 % (RaidCore), 25 Apparitions within 15 s (challenge 5354); no published kill time; label: guess | #333, #328, #329, #330, #331, #332 |
| Chief Warden Lockjaw (miniboss) | 1 | 42,243,177 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Assistant Technician Skooty (miniboss) | 1 | 45,000,000 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Chief Engine Scrubber Thrag (miniboss) | 1 | 45,000,000 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Fry-Cook Yagar (miniboss) | 1 | 40,243,177 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Mixmaster Kino (miniboss) | 1 | 40,243,177 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Cropper Gho'Deke (miniboss) | 1 | 40,243,177 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Rackmaster Antru (miniboss) | 1 | 40,243,177 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Lootwatcher Korgh (miniboss) | 1 | 28,293,383 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Bilgebreath (miniboss) | 1 | 40,243,177 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Munitions Specialist Luk'ki and Torpedo Technician Dud'li (miniboss) | 1 | 48,243,177 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Marauder Officers (miniboss) | 1 | 28,293,383 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Bonedoctor Muburu (miniboss) | 1 | 28,293,383 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Headshrinker W'gasa (miniboss) | 1 | 49,243,177 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Untombed Horror (miniboss) | 1 | 55,000,000 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |
| Tiny (miniboss) | 1 | 75,000,000 | 1.0 | not simulated yet |  | none recorded | #333, #328, #329, #330, #331, #332 |

Issues: [#333](https://github.com/Bezgelor/bezgelor/issues/333) (client test); #328 minibosses and trash, #329 unbuilt mechanics, #330 places and geometry, #331 Level 3, #332 loot.

### Initialization Core Y-83 (raid, level 50, 20 players)

Fidelity level 3. Simulated with report [initialization-core-y83-sim-2026-10-14.md](test-reports/initialization-core-y83-sim-2026-10-14.md) (commit `2272db22`), 2026-10-14.

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Prime Evolutionary Operants | 3 | 14,963,560 (sim ran at 2,400,000) | 1.0 | 8:13 (8:13 to 8:13), 1 of 1 killed | 0 / 0 | Radiation Bath first at 27 s, then every ~26 s, 40 s after a Transmission; switches at 60 and 20 % (RaidCore); Nanostrain Infusion at 15 stacks corrupts a Purifier; the developers called the raid a boss in a box, under 30 minutes in all; no published kill time; label: guess | #352, #347, #348, #349, #350 |

Issues: [#352](https://github.com/Bezgelor/bezgelor/issues/352) (client test); #347 unbuilt mechanics, #348 places and geometry, #349 loot and quests, #350 Level 3 follow-ups.

## World bosses

### Kraggar the Earth-Render (world boss, level 50)

Fidelity level 3. Simulated with report [kraggar-sim-2026-10-15.md](test-reports/kraggar-sim-2026-10-15.md) (commit `8d2df792`), 2026-10-15. Health is the client formula for a level 50 raid boss; the damage scale is 1.0.

| Group | Level | Health | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Kraggar, 20 players, 4 more joining mid-fight | 3 | 16,781,287 | 1.0 | 10:20 (10:20 to 10:20), 1 of 1 killed | 0 / 9 | none published; balanced for 20 (official 2015 post); 5-15 min is the guess; label: guess | #184, #180, #181, #182, #171 |

Deaths are totals over the runs; nobody is resurrected during a pull. Issues: [#184](https://github.com/Bezgelor/bezgelor/issues/184) (client test); #180 Seismic Wave, Landslides, #181 Data Cache, respawn, #182 ground telegraphs, #171 simulator limits.

What the retail reference rests on: No retail kill time is published. The 5 to 15 minute range is a guess for a world boss that an official 2015 post says was balanced for 20 players (1 to 2 tanks, 2 to 3 healers, the rest damage).

### Metal Maw (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Metal Maw | 2 | 16,781,287 (formula) | 1.0 | not simulated yet |  | none recorded | #279, #273, #274, #278, #181 |

Issues: [#279](https://github.com/Bezgelor/bezgelor/issues/279) (client test); #273 instant casts, #274 jump-aware Shockwave, #278 simulator, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published for him and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20.

### Metal Maw Prime (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Metal Maw Prime | 2 | 16,781,287 (formula) | 1.0 | not simulated yet |  | none recorded | #279, #273, #277, #278, #181 |

Issues: [#279](https://github.com/Bezgelor/bezgelor/issues/279) (client test); #273 instant casts, #277 aura, dome, drones, #278 simulator, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published for him and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20.

### Scorchwing (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Scorchwing | 2 | 15,633,211 (formula) | 1.0 | not simulated yet |  | none recorded | #279, #273, #274, #275, #278, #181 |

Issues: [#279](https://github.com/Bezgelor/bezgelor/issues/279) (client test); #273 instant casts, #274 Wind Buffet push, #275 egg, Scorchlings, yetis, #278 simulator, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published for her and she has not been simulated: the damage scale (0.4) is Kraggar's (tier 5 instead of 6), tuned for a group of about 20.

### Dreamspore (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Dreamspore | 2 | 16,781,287 (formula) | 1.0 | not simulated yet |  | none recorded | #279, #273, #276, #278, #181 |

Issues: [#279](https://github.com/Bezgelor/bezgelor/issues/279) (client test); #273 instant casts, #276 spore heal, hallucination, #278 simulator, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published for her and she has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20.

### Gargantua (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Gargantua | 2 | 16,781,287 (formula) | 1.0 | not simulated yet |  | none recorded | #288, #273, #274, #278, #289, #181 |

Issues: [#288](https://github.com/Bezgelor/bezgelor/issues/288) (client test); #273 instant casts, #274 jump, pulls, #278 simulator, #289 bubble, Lethargic, Euthanize, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20 (#278).

### Grendelus the Guardian (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Grendelus the Guardian | 2 | 16,781,287 (formula) | 1.0 | not simulated yet |  | none recorded | #288, #273, #278, #290, #181 |

Issues: [#288](https://github.com/Bezgelor/bezgelor/issues/288) (client test); #273 instant casts, #278 simulator, #290 bomb, tower, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20 (#278).

### King Honeygrave (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| King Honeygrave | 2 | 14,264,586 (formula) | 1.0 | not simulated yet |  | none recorded | #288, #273, #278, #291, #181 |

Issues: [#288](https://github.com/Bezgelor/bezgelor/issues/288) (client test); #273 instant casts, #278 simulator, #291 heal phase numbers, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20 (#278).

### Mechathorn (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Mechathorn | 2 | 16,781,287 (formula) | 1.0 | not simulated yet |  | none recorded | #288, #273, #274, #278, #292, #181 |

Issues: [#288](https://github.com/Bezgelor/bezgelor/issues/288) (client test); #273 instant casts, #274 pull, float, #278 simulator, #292 plates, Accelerite Dust, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20 (#278).

### King Plush (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| King Plush | 2 | 16,781,287 (formula) | 1.0 | not simulated yet |  | none recorded | #304, #273, #274, #278, #299, #303, #181 |

Issues: [#304](https://github.com/Bezgelor/bezgelor/issues/304) (client test); #273 instant casts, #274 jump, #278 simulator, #299 jump, Dust Devil, #303 delayed Proxy effects, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20 (#278).

### Zoetic (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Zoetic | 2 | 16,781,287 (formula) | 1.0 | not simulated yet |  | none recorded | #304, #273, #278, #300, #181 |

Issues: [#304](https://github.com/Bezgelor/bezgelor/issues/304) (client test); #273 instant casts, #278 simulator, #300 Storm Shield, tornado, armor, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20 (#278).

### Tower-Engineer Renhakul (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Tower-Engineer Renhakul | 2 | 13,215,140 (formula) | 1.0 | not simulated yet |  | none recorded | #304, #273, #278, #301, #181 |

Issues: [#304](https://github.com/Bezgelor/bezgelor/issues/304) (client test); #273 instant casts, #278 simulator, #301 machines, armor, the cycle, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20 (#278).

### Sulak the Xenophage (world boss, level 50)

Fidelity level 2. **Not simulated yet.**

| Boss | Level | Health (data) | Damage scale | Simulated kill, median (range) | Wipes / deaths | Retail reference (label) | Issues |
|---|---:|---:|---:|---|---|---|---|
| Sulak the Xenophage | 2 | 9,659,956 (formula) | 1.0 | not simulated yet |  | none recorded | #304, #273, #278, #302, #181 |

Issues: [#304](https://github.com/Bezgelor/bezgelor/issues/304) (client test); #273 instant casts, #278 simulator, #302 Binding, Pheromones, the cave, #181 Data Cache, respawn.

What the retail reference rests on: No retail kill time is published and he has not been simulated: the damage scale (0.4) is Kraggar's, the same creature class tuned for a group of about 20 (#278).

Doomthorn the Ancient is retired in the final game: the client keeps his corpse and no fight, so there is nothing to build and he has no row (Level 1 is Level 2 for him; [#288](https://github.com/Bezgelor/bezgelor/issues/288), `docs/world-bosses/doomthorn-the-ancient.md`).

## Everything else

### Researched, not built to Level 2

These have client data and a research doc (labelled reference, derived or guess) and no encounter script yet, so they have no tuning and no simulation. They have not been built beyond that.

| Instance | Kind | Bosses in the data |
|---|---|---:|

Every world boss with an encounter in the data has a script (Level 2 or 3).

<!-- results:end -->

## How to help

* **Run a client checklist.** Every instance and world boss with a client test has an issue with exact steps (linked under each results table). You need the WildStar client and a test account; the checklists say which GM commands to use to get there. Report what you saw: did a telegraph match the footage you remember, was a mechanic readable, did a fight feel too short or too deadly, did anything look wrong?
* **Report feel and timing.** For a fight you have done, tell us how long it took, how many deaths, what the group looked like, and what killed people. Say which version or era (launch, Reloaded, veteran, normal).
* **Contribute footage-based timings.** A video link with timestamps for the pull and the kill of a boss, or a cooldown you timed yourself, is the best way to turn a guess into a reference. It beats a guess in a report; please say if you can be cited. We label it reference with your citation in the basis.
* **Fix a fight.** Everything under "Issues" in the results is open. Many are small. Each fight's design doc (`docs/dungeons/`, `docs/world-bosses/`, `docs/raids/`) lists what is built and what is not.
* **Improve the simulator.** The healer logic and the resource model ([#171](https://github.com/Bezgelor/bezgelor/issues/171)) are the two changes that would make the simulated numbers most trustworthy.

<!-- Reruns and new work: any change to a sim report, a `tuning` block, or an instance's level must regenerate this page with `python3 -I tools/community/instance_results.py` (check with `--check`). -->
