# The Hycrest Insurrection to Level 2 (2026-10-13)

Wave E. The adventure's research is `docs/dungeons/hycrest-insurrection.md`; this note is what was built from it, with the basis of each
choice and a client test checklist. Every placement, ability, rule and number in the data carries a label (derived from the client tables,
reference from a public source, guess) and a basis; the choices are in `docs/design/designed-values.md` ("The Hycrest Insurrection"). The
generator is `tools/research/hycrest_insurrection.py` (it patches `hycrest-insurrection.json` and writes events 418-434 and 445 into
`public_event_dungeons.json`; both are already in `provenance.json`), and `docs/community/wildstar-delta.md`,
`docs/community/instance-testing.md` and the semantic reports are regenerated.

## Level reached

| Part | Level | What stops it there |
|---|---|---|
| Entry (`!instance enter 1149`, the Simulation Entrance 53117), start at the barn, exit portal 36869 beside it and after the finale, no lockout | 1 | exit positions and display are guesses |
| Intro (event 418: the group starts in the hold of the Dominion drop ship 17722 parked at node 1 of Spline2 4643, about 100 m above the barn; Dawson on board, the 20 s briefing, the jump down to Vesna at the barn) and the bypass vote 54 | 2 | the ship does not fly its loop and the intro camera (GC217 70555-70574) is not played; the ship's deck height and Dawson's spot are guesses; vote 54's tie to this event is a guess |
| The run: votes 45-49, the branch table, regroups (event 445), stage restart, medal clocks, deaths and wipes | 2 | stage 3 for two pairs follows the missions' Merciful/Tactical/Militant tags (guess, #272) |
| The Farmer's Daughter, The Science of Revenge (Groo), Leveling the Field | 2 | positions; the Shield Malfunction payoff (#271) |
| The Great Escape, The Keymaster (Field Intelligence Agent and two waves), Jailbreak | 2 | the CSI minigame of the stabilizers, the jetpack is a push (#271) |
| Breach of Protocol (Arsenax in the ambush), The Thresher Initiative, Midnight Counterstrike | 2 | whether retail opened all four basement entrances at once; no buff to dispel |
| Clearance, Raid Warning, The Underground | 2 | piloting the Securitybot, the memory minigame, the tunnel region (#271) |
| All Aboard (Suppressionbot Mk. II), Priority Target (Arsenax Severus), Coup de Grace (Twilo Pim, Major Rhadman, Lieutenant Feraakh) | 2 | All Aboard's train follows a retail video; the cadence of the orbital strikes is ours |
| Hide in Crowds | 2 (stand-in) | the Disguise effect (#271) |
| Medal (event 419: bronze 5000, silver 7500, gold 10000 points) | 2 | the times are the guides'; the points and carriers are ours (#272) |
| Loot (group-boss tier) | 1 | no tables (#233, #269) |
| Achievements (Rebel ... Insurrection Master) | 2 | the guild and Realm First rows (4160, 5094) are the engine's |
| The rookie challenge 5183 | 0 | #270 |

## Sources used

* The client tables: `PublicEvent` (418-434, 445, with parents), `PublicEventObjective` (text, count, failure time, anchor, **flags**: 0x01 initial and
  0x10 "completes the event" give the order of every stage), `PublicEventVote` 45-49 and 54, `TargetGroup`, `WorldLocation2`, `InstancePortal` 96
  (level 15, expected time 30 minutes), `Creature2` (the stage tags: "PE424 Tactical 2", "T5 Mercy", "Hide in Crowds"), `Spell4` (Arsenax's two spells, the
  "Major Rhadmina" seals, the "T5 Mercy" Suppressionbot kit, the Hide Players tooltip).
* Guides (cached outside the repository, 2014 launch era): GameSkinny (the branch table and the stage details), Wildstar Life (stage details, boss
  health and behaviour, the crowd tip, "blue gear at each regroup"), elijaa.org (the medals and achievements).
* Archived Jabbithole creature pages (Drop 4 and 5, 2015-2017, before the final game; fetched once each, one request every few seconds, nothing
  stored): level 15, rank, health and ability list of Arsenax, Rhadman, Feraakh, Groo, Twilo Pim, the Field Intelligence Agent, the Suppressionbot Mk. II
  and of the trash (Ambusher, Guardbot, Scientist, Shocktrooper, Soldier, ICI Assassin and Agent Corkus, Intelligence Recovery Agent, Rapid Response
  Commando, Responsebot, Vanguard, Watchman), and each page's map point. Eight bosses and minibosses are in the fact store (`python3 -I tools/ground_truth/query.py creature 17928`); the trash pages were fetched the same way into the cache outside the repository and their figures are cited by URL in the data.
* Not found: a Dulfy guide for the adventure (Dulfy's coverage predates it), a video-based timing.

## What the tables gave, and what they did not

The creature health is the corrected formula (`BaseHealth' + 14 x Stamina'`, `docs/research/2026-10-13-creature-health.md`) and it equals the archived figure for
every creature checked, so **no boss has a health tuning**; the props (control panels, skiffs, piles) have at most 31,380 health, so none needs the
tuning that the Ultimate Protogames crate does. The tables do not hold the branch rules, any position but the anchors, the cadence of abilities, the movement
speeds, the medal rule or the use of the Suppressionbot's lever and force fields.

## Engine additions (small, additive)

* Map-script hooks `on_public_event_objective(event, objective, status, count)` and `on_public_event_vote(event, vote, winner)` (`Script`, `ScriptHooks`): a
  director hears the objectives and votes of the sub-events it starts.
* `locations` in a public event definition (`PublicEvent.new/3`, `Definitions`): a WorldLocation2 for an objective the table leaves without one (objective 1962).
* Everything else is data (`script.encounter`, `tuning`, `hazard`, `actions`, `enrage`, the event definitions) and the modules below.

## The scripts

* `Scripts.HycrestInsurrection` (map script, once per instance): the run described in its moduledoc, the stage triggers (`Stage`), walkers (escorts, families),
  ground hazards (the tunnel's falling rocks), medal carriers, retry of a failed stage, the finale, the crowd rule, a GM `"stage"` signal.
* `...Stage`: the stage data (`routes.stages` of the instance document): a trigger is a condition (`start`, `active:N`, `done:N`, `cleared:group`, `killed:id`,
  `activated:id`, `timer:name`, `walked:id`, `signal:name`) and verbs (spawn, despawn, advance, push, aura, walk, hazard, ...); the engine does the rest of each event
  from its objective rows (kills and activations by TargetGroup, presence, timed waits, the sequence and `credit` of the definition).
* `...Mine` (Shatterforce Mine fuse, Land Mine proximity), `...Crowd` (Hide in Crowds), the data-driven `Script.Encounter` for the eight bosses and 21 kits.

Telemetry and game events: `encounter.phase`, `encounter.defeated`, `encounter.reset`, `encounter.mechanic` (`stage <id> started / done / failed`, `vote <id>`,
`regroup`), `expedition.phase` (the stage number), `instance.completed`.

## Tests

40 zone and data tests (client oracle on every packet) and one headless end-to-end test; the full world suite was run once at the end.

* `apps/bezgelor_world/test/bezgelor_world/script/hycrest_insurrection_test.exs`: the data (labels, spells, creatures, anchors, every stage trigger against the
  events' objectives and the client's TargetGroups, health against the archived figures), the branches (the vote options in the client's order, all nine
  pairs, the draw, every path reaches a finale) and the medal rule.
* `.../hycrest_insurrection_boss_test.exs`: zone tests with the client oracle on every packet for the bosses and mines (Arsenax's Onslaught and mines and his flight,
  the end boss not leaving, the mines, Rhadman's seals, Feraakh's Razordisk, Groo, Twilo Pim and his mines, the Field Intelligence Agent, the Suppressionbot's phases
  and lever, the enrage).
* `.../hycrest_insurrection_run_test.exs`: the director in a zone: the intro, the first vote, a stage to its regroup and the second vote, every stage starting, the
  mechanics of Leveling the Field, The Great Escape, Jailbreak, Breach of Protocol, Clearance, All Aboard (to the end of the adventure), the stage restart, Priority
  Target, Coup de Grace, the medal clocks, wipes and the crowd rule.
* `apps/bezgelor_world/test/e2e/hycrest_insurrection_session_test.exs`: a headless client enters, skips the briefing, votes The Science of Revenge, kills the scientists,
  pulls Groo (Shell Storm as a spell start), kills him, regroups and reaches the second vote.

## Open questions (need the client)

1. Does the Bypass Intro vote render, and do the vote windows show the options with their texts?
2. Do the Disarming, Overloading and Pulling Lever activations open their minigames (#271)?
3. Are the stage positions on the floor (offsets from anchors)?
4. Does the medals window show the objectives of event 419 and our points?

## Client test checklist

See the client-test issue #268 (steps for every stage).

## Issues

Client test: #268. Leftovers (enhancement): #269 Level 3, #270 the rookie challenge, #271 stand-in mechanics, #272 open questions. Related: #242 (hard-coded
objective ids: this adventure keeps its ids in data), #169 (damage scale), #233 (loot).

Entrance (adopted): the group starts at WorldLocation2 13390 (-2532.2, -825.9, -1148.6, yaw 78.3; zone 4149 "Abandoned Orchards",
world 1149), about 100 units above the abandoned barn (13091). It lies in the hold of the Dominion drop ship 17722 (Platform, display
23787, `PRP_Ship_Imperium_Transport_001`), parked at node 1 of Spline2 4643 (-2522, -824, -1147; facing 82.25), the closed 184 s loop
the ship flies above the barn. Archived Jabbithole sightings put Vice-Marshal Dawson (18365) on that loop 98 times, about 5 m to the
side and 4.4 m below the spline: he rides the ship. A 2015 retail video (https://www.youtube.com/watch?v=yzNJAjNUurc) starts in the
dark hold; the rear hatch opens after the briefing and the player jumps and lands unhurt at the barn after about 6 s of falling.
The jump uses Spell4 47734 "Hycrest Adventure - Fire Jetpack / Rocketpack" (3 s GravityMultiplier 0.1, FallingDamageMultiplier 0;
the server casts it on a player stepping off the ship). Not built: the ship's loop and the intro camera (creatures 70555-70574 in GC217).
