# Boss abilities over the wire: the instances of levels 15 to 30

Milestone 16-30. The bosses of Stormtalon's Lair, Infestation, the Ruins of Kel Voreth, War of the Wilds, Evil from the Ether,
Rage Logic and the Siege of Tempest Refuge: which abilities exist in the client data and the surviving sources, which the live
server casts in a real instance at a group of five clients, which the encounter simulator and the zone tests cover, and the gap.
Dated 2026-11-10. The instance runs this builds on: [instances-15-20.md](instances-15-20.md),
[instances-20-25.md](instances-20-25.md), [instances-25-30.md](instances-25-30.md).

## Summary

* **The premise was only partly right.** Only Stormtalon's Lair has an encounter simulator strategy. The other six instances had
  their boss kits tested in a zone process (`ScriptCase`: a fake connection, the client oracle on each packet), with the
  abilities' timers shortened and, for the Siege, only two abilities of each boss required. Infestation's Cyclopean Parasite and
  Lashing Fiend and Rage Logic's Axiom had no ability test at all. Over the wire, every boss was brought down with the GM damage
  command before it cast anything.
* **New over the wire:** three test files fight 21 bosses (counting the four of the A-team and the run's one miniboss) at a group of five clients (Warrior, Medic, Esper, Stalker,
  Spellslinger) at the data's own timings. Each client must see the boss start each ability (ServerSpellStart), the damage land on
  the group (ServerCombatLog) and the units the mechanics bring (ServerEntityCreate). All pass.
* **Two server bugs found and fixed**, each with a test that failed first:
  1. A boss's area spell hurt the creatures of its own side. Blade-Wind's Electrostatic Pulse hit his Static Wisps and the
     Thundercall Sentinels (all of faction 586, which has no relationship row towards itself). `Faction.disposition/2` answered
     neutral for the unit's own faction (NexusForever's rule); the client's rule is Beloved. Fixed: own faction with no row is
     friendly. Recorded in [designed-values.md](designed-values.md) (Combat: creatures).
  2. Slavemaster Drokk's Reorient never targeted anyone. A `cast` or `fixate` at `"target": "random_player"` in a phase's
     `on_enter` or an ability's `actions` reached the zone unresolved and failed with a CaseClauseError: the cast of 63237 on
     entering phase 4, the chasers' fixate, and Reorient's own cast of 63237. Fixed in `Script.Encounter`: such targets are picked
     when the action runs, as an ability's own target is (phase entries, ability actions and enrage actions). In the instance data
     only Drokk uses the form.
* **One open finding, not fixed:** Security Chief Kondovich's cry when pulled (the yell action of his `on_aggro`) ran in the zone
  (the script log has it) but no ServerChat reached any of the five clients in two runs. The same yell in a zone test sends the
  packet. The cause was not found within the time box; the test does not assert it.
* **What stays simulator-only or zone-only and why:** the interrupts (the clients cast no abilities), kill times, the veteran mode,
  the abilities that need a long fight (Stormtalon's Lightning Storm at five Static Charge stacks, Aethros's second cycle), the
  other 22 Siege bosses and the War of the Wilds Chieftain. See the per-instance sections and "Still not over the wire".

## Method

`apps/bezgelor_world/test/support/boss_wire.ex` (`BezgelorWorld.BossWire`) holds what the runs share:

* `pull_and_watch/5`: the group walks to a point around the boss (ClientEntityCommand), one client pulls it with the GM damage
  command (1% of its health, the only damage it takes), and every client's packets are read in turns until each has seen the
  abilities asked for, or a bound, plus 3.5 s for the last cast's hits.
* `assert_cast/4`, `assert_hurt/5`, `assert_created/3`: per client, the ServerSpellStart of each ability by the boss (or, for an
  ability cast by a unit put on a player, by any caster), a ServerCombatLog damage entry from the boss on a group member (other than
  its auto-attacks), and the ServerEntityCreate of the units a mechanic brings.

The group's health is raised to 50,000,000 (as in the instance runs) so that a fight that is watched and not won does not wipe it.
The clients do not fight back. A boss's next phase is reached with the GM damage command; a mechanic that needs an interrupt is
left to complete and its consequence is asserted. The steps of the events between the bosses are advanced the way the
`*_group_session_test.exs` runs advance them. The runs use `ExUnit.Case` with a sandbox owner of 15 minutes, because a boss run
outlasts `DataCase`'s two-minute ownership timeout.

What the runs prove: the boss's script is bound in the real instance, its abilities are cast by the server at the data's cadence and
reach every client of a group, the telegraphs hit the players standing in them, and the units and phases come. What they do not
prove: that the cadences, thresholds and numbers are retail's. Most cadences are labelled **guess** in the instance data (no guide
gives cooldowns); the spells, telegraphs and cast times are **derived** from the client's Spell4 rows; ability lists come from
archived pages (**reference**) where they exist.

## Stormtalon's Lair (world 382, level 20)

The table records the original run. The Normal test now checks Cross on the
pull, Strike after Sonic Barrier and ordinary damage to the exposed Channelers.
It follows the group back to Aethros for Tempest and checks spell damage.
Stormtalon's Wave runs on a timer and Eye begins near 55%. See the Normal
revision in `docs/design/designed-values.md` for the evidence and estimates.

Sources: `docs/dungeons/stormtalons-lair.md`; spells derived from Spell4 rows named for each boss (`[STL] e312 - Invoker ...`);
phases and mechanics reference (archived wiki, Dulfy, GameSkinny); cadences guess, tuned with the simulator.

| Boss | Abilities in the data | Cast over the wire (all five clients) | Simulator | Gap |
|---|---|---|---|---|
| Blade-Wind the Invoker (17160) | Lightning Strike 38751 (proxies 39935 player, 63331 NPC), Thunder Cross 38786; at 60% Static Discharge 26633 and Sonic Barrier 36601, invulnerable, Channeler barriers broken by strikes (63171); after the Channelers Electrostatic Pulse 39074 | all of them; Thunder Cross and the strike's proxy hurt the group; **the Channelers are broken by his real strikes**: the five stand on the Channelers and each strike that lands on one opens it; the Pulse hits players at 8 m (its 15 m circle) and at 45 m (its ring) | yes (2026-10-13) | **fixed**: the Pulse hurt his own Static Wisps and Thundercall Sentinels |
| Arcanist Breeze-Binder (24474) or Overseer Drift-Catcher (33361), one at random | Manifest Cyclone 63477, Gust Convergence 39979 / Static Paroxysm 39955, Electro Storm 39966, Gust Convergence | the kit of the one that spawns, with damage | yes, both | only one of the two per run |
| Aethros (17166) | Thunderbolt 39730, Torrent 36028; at 75% and 25% Air Shift 26621 with three Gusts (17316), then Tempest 39682; after the second cycle twisters and Air Shift - Teleport Random 70570 | Thunderbolt, Torrent, damage; Air Shift and the Gusts; **Tempest left to complete**: every player takes the wipe blow (10,000,000 before armor; 6.75 to 10 million after it) | yes | the second cycle (twisters, teleports) and the interrupt of Tempest are the simulator's |
| Stormtalon (17163) | Lightning Strike 40647, Static Charge 39613 (at five stacks Lightning Storm 39825); at 87% and 61% Thunder Call 39633 then Static Wave 39681; at 50% Eye of the Storm 39800 and Lightning Rod 39793 | Lightning Strike, Static Charge, damage; Thunder Call, Static Wave and, **left uninterrupted, its explosion 40014**; Eye of the Storm and Lightning Rod | yes | Lightning Storm (needs about a minute of Static Charge), the interrupt of Static Wave |

## Infestation (world 1232, level 19 to 20)

Sources: archived Jabbithole pages list the abilities (reference): cyclopean-parasite-25, lashing-terror-25. The spells are rows of
other creatures' kits (the Parasite's are "Dracus" spells, the Fiend's "Asura"), matched by name (derived). The rotation and timing
are ours (guess, `tools/research/shiphand_kits.py`).

| Boss | Abilities in the data | Cast over the wire | Before | Gap |
|---|---|---|---|---|
| Lashing Fiend / Lashing Terror (53820, the normal mode's stand-in) | Slashing Frenzy 39866, Tainted Frenzy 72400, Fetid Gnash 72401 | all three, with damage | no ability test anywhere | none found |
| Cyclopean Parasite (26833) | Corrosive Filth 57878, Muck Rake 57744, Splattering Slime 57008, Burrowing Assault 38501 (a unit, 56572, under a player) | all four; the unit is shown; damage | no ability test anywhere | the kit itself is a reconstruction (other creatures' spells under the archived names) |

## Ruins of Kel Voreth (world 1336, level 25)

Sources: archived wiki and Dulfy's veteran guide (reference for the mechanics), the `[KV] e444/e446/e449/e453` Spell4 rows
(derived); cadences guess. No simulator strategy.

| Boss | Abilities in the data (normal) | Cast over the wire | Zone test | Gap |
|---|---|---|---|---|
| Grond the Corpsemaker (32534) | Buck 40118, Thrash 37315, Headbutt 40117, Scratch Itch 58769 (three Corpse Fleas, 33837); below 40% Mutilate 37223. Bellow 37585 is veteran-only | all of them, the fleas, damage; Mutilate hurts the group; Bellow is not cast (as the data says) | yes (shortened timers) | veteran (Bellow, the fourth flea, the enrage) |
| Darkwitch Gurka (33049) | Deadly Defilement 44304 (a unit under each player), Blinding Dark 44315, Afflicted Soil 44303 | all three; the units are shown | yes | her phase 2 (veteran Blinding Dark) |
| Slavemaster Drokk (32536) | Homing Barrage 39342 (a unit on a player); at 80% invulnerable, three Bombshells (35538), back after 14 s with Enslave 39201 (tethers 35418) and Suppression Wave 59041; at 40% the cast 63237 on a player, the chasers (35424) fixated on a player, Reorient 74965 | all of them, after the fix | phase 1 to 3 | **fixed**: 63237 and the chasers' fixate failed (unresolved `random_player`) |
| Forgemaster Trogun (32531) | the opening (Exanite Weapon 38802, 17.6 s invulnerable), Volcanic Strike 51970, Inferno 51991, Forgemaster's Call 52512 (six spheres, 53854); at 60% the forge again, Molten Breath 53077; then Exanite Shards 51860 | all of them, the spheres, damage | yes | the spheres reaching him (the challenge) is a zone test |

## War of the Wilds (world 1393, level 25)

Sources: archived pages for health (reference), the spells of each creature family (derived); cadences guess; "one of three must
always be interrupted" (reference, [AW]).

| Boss | Abilities in the data | Cast over the wire | Zone test | Gap |
|---|---|---|---|---|
| Lord Hoarfrost (25967) | Rock Throw 69192 (a unit on a player), Unearthing Smash 66137, Devastation 66135 | all three, the unit, damage | yes | Devastation's following snare is not built (#316) |
| The Frozen Corrupter (25970) | Ravage 66180, Strain Overgrowth 62882 (a unit on a player), Call of Darkness 45390 (two Wilds Shadowlings, 46709, at its start, six more if it completes) | all three, the unit, the Shadowlings, damage | yes | the interrupt that keeps the adds at two |
| Glaciax (25968) | Ground Slam 66096, Heavy Rain 66167 (a unit on a player), Maelstrom 66133 | all three, the unit, damage | yes | none found |
| Samu-Samu Chieftain (25958), the Giant Totems | Dark Energy 31711 (the Chieftain); the Totems have none | not run | the factor by army level | the Chieftain stands on the Giant Moodie Totem and is part of the war, which the clients do not play |

## Evil from the Ether (world 3404, level 22)

Sources: NexusForever's captured spawns (reference for the rooms); the PE781 Spell4 rows (derived); thresholds and cadences guess.

| Boss | Abilities in the data | Cast over the wire | Zone test | Gap |
|---|---|---|---|---|
| Security Chief Kondovich (71287) | Security Sweep 87229; a cry when pulled and at death (Creature2ActionText 1099) | Security Sweep with damage | yes | **open**: the cry did not reach the clients (see the summary) |
| Insane Crew Chief (71467) | none (no Spell4 row names the Zarkhov crew; the data says so); cries only | not run: nothing to cast | yes | none to test; inventing a kit is out of scope |
| Katja Zarkhov (71037) | Etheric Burst 81986 (a portal, 71132, on a player); at 50% the transformation 81706 and Ravenous Burst 82855 | Etheric Burst from the portal, the portal shown; the transformation and Ravenous Burst, which has no damage of its own (knockback and crowd control): a group member is knocked down (ServerEntityCCStateSet) | yes | the threshold (half health) is a guess |

## Rage Logic (world 1627, level 27)

Sources: the archived page axiom-96 lists the abilities (reference); the spells are Warbot rows (derived); the rotation is ours
(guess).

| Boss | Abilities in the data | Cast over the wire | Before | Gap |
|---|---|---|---|---|
| Axiom (32326) | Exterminate 38727 and Missile Swarm 38625 (units on players), Liquefy 66400 | all three, the units, damage | no ability test anywhere | the kit is a reconstruction (Warbot spells under the archived names) |

## The Siege of Tempest Refuge (world 1233, level 30)

Sources: archived pages for health (reference); the "Galeras Adventure" Spell4 rows of each boss class (derived); cadences guess.
26 bosses, 13 per side, each the last step of one division.

| Boss | Abilities in the data (normal) | Cast over the wire | Zone test | Gap |
|---|---|---|---|---|
| Advanced Warbot (22244, Cybernetics Corps, division 57) | Rock 'Em Sock 'Em 38749; Exterminate 38573 and Missile Swarm 38625 (units on players). Bomb Threat 52989 is veteran-only ("Galeras Adventure Veteran") | all three, the units, damage; Bomb Threat not cast (as the data says) | yes (two abilities required) | none found |
| The A-team (22172 to 22175, Jaeger Guard, division 65) | Tossing out the Heals 29377 (Medic), Pity Punt 29361 (Brute), Ice Storm 44449 (Frost, a unit on a player), One on the House 29408 (Reaper, a unit); when one falls the others rage (Enraged In Memoriam 52873) | the four, damage; after one is killed each client sees the rage cast on the three others | yes | the Frost's Ice Bolt and Stay Frosty are not waited for |
| The other 22 (the Exile side's 13, the Dominion's Esper, Elementalist, Tank, Berserker, Stalker, Engineer, Spellslinger, Sonic) | in the data, every spell exists (zone test) | not run over the wire | yes, two abilities each, shortened timers | a division each, about a minute per boss to reach over the wire; left to the zone tests |

## Still not over the wire

* **Interrupts.** No client casts an interrupt. Tempest, Static Wave, Thunder Cross, the Corrupter's Call of Darkness and the
  others are either left to complete or not exercised. The interrupt path is the simulator's (Stormtalon's Lair) and the zone
  tests' (`on_interrupted`).
* **The clients do not fight back.** No kill time, threat on the tank or healing is measured. Kill times exist only for Stormtalon's
  Lair (simulator report 2026-10-13).
* **Veteran mode.** None of the veteran kits (Bellow, Bomb Threat, Lockdown, the second Suppression Wave, Unstable Vision, Assault
  Probes, Shadow Cage, Sound Tunnel, Sound Blast, the veteran Living Fireball) is run over the wire.
* **Long fights.** Stormtalon's Lightning Storm (five Static Charge stacks, about a minute), Aethros's second cycle (twisters,
  teleports), a second cast of each ability.
* **Bosses not reached.** The other 22 Siege bosses; the War of the Wilds Chieftain and Totems; the Insane Crew Chief has no kit.
* **Retail fidelity.** The cadences, thresholds and the reconstructed kits (Infestation, Axiom) are guesses or derived; a passing
  run says the server does what the data says, not that the data is retail's.

## Tests

| File | Tests | What |
|---|---|---|
| `test/e2e/boss_abilities_15_20_session_test.exs` | 2 | Stormtalon's Lair (Blade-Wind, the miniboss, Aethros, Stormtalon); Infestation (Lashing Fiend, Cyclopean Parasite) |
| `test/e2e/boss_abilities_20_25_session_test.exs` | 3 | the Ruins of Kel Voreth (Grond, Gurka, Drokk, Trogun); War of the Wilds (Hoarfrost, the Corrupter, Glaciax); Evil from the Ether (Kondovich, Katja) |
| `test/e2e/boss_abilities_25_30_session_test.exs` | 2 | Rage Logic (Axiom); the Siege (the Advanced Warbot, the A-team) |
| `test/bezgelor_world/script/encounter_action_targets_test.exs` | 1 | Drokk at 40%: the cast and the fixate go to a player (the fix) |
| `test/faction_test.exs` | +1 | a unit's own faction with no row is friendly (the fix) |

Run from `apps/bezgelor_world`: `mix test test/e2e/boss_abilities_15_20_session_test.exs` (and the two others). Each takes 1.5 to
6.5 minutes. They fight at real time; on a heavily loaded machine a zone tick can stall for seconds and a run time out (seen once at a
load average near 300); rerun alone.

## Test results (2026-11-10, `MIX_ENV=test`, output to a file)

* The new files alone, after the fixes: 15-20 2 tests (282 s), 20-25 3 tests (384 s), 25-30 2 tests (87 s); 0 failures.
  `encounter_action_targets_test.exs` 1 test, `faction_test.exs` 21 tests; 0 failures. `mix compile --warnings-as-errors` is clean.
* The instance set (the earlier instance session tests of the three bands, `instances_15_20_session`, `portal_25_30_session`,
  `instance_session`, `matching_session`, `shiphand_session`, `expedition_boss_session`, with `test/bezgelor_world/script`,
  `test/shiphand`, `test/matching`, `test/instances`, `test/combat` and `faction_test.exs`): 21 properties, 1262 tests, 1 failure
  (2345 s). The failure was `rage_logic_group_session_test.exs` by command, objective 786 not reached in time, at a load average of
  about 40; alone it passes (3 tests, 0 failures, 47 s).
* `test/quest`: 5 properties, 567 tests, 0 failures (312 s). The known flakes did not fail.
* Day one (`DAY_ONE_CLASSES=warrior DAY_ONE_TIME_BUDGET=1200 mix test test/e2e/day_one_test.exs --include day_one`): 1 test,
  0 failures; the warrior reached level 4 with 15 quests completed in the 1,260 s budget, one blocker (a turn-in of quest 3668
  refused, `no_quest_receiver`), not related to this change.
