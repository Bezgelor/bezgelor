# Testing status

Release 1.0 came out on 28 November 2026. Levels 1 to 15 are its end-to-end tested part, for both factions and all six
classes; every level and instance is open to play, and the [roadmap](roadmap.md) says what exists beyond level 15 and
how well each part is tested. This page states how far levels 1 to 15 were tested for release 1.0, the bar the release
had to meet, and how to help. The figures are rebuilt from the published test reports each time they change; each table
gives the date of its runs.

**Since 1.0.** The test characters have also played levels 16 to 30 in runs of five levels each (1 to 5 November 2026),
for every class on both factions. As of release 1.2.12 (29 December 2026), no newer round has been published, and players have finished Protogames Academy,
Stormtalon's Lair, the Ruins of Kel Voreth, They Came from Fragment Zero!, and Infestation on the live server. What each
later release repaired is in the [release notes](../players/release-notes.md).

<!-- testing-status:generated:start -->

Strict runs of the current bot, one per lane. The latest round used a time budget of 8 h per lane. The newest run is dated 4 November 2026.

**State:** release 1.0 is met. 12 of 12 lanes can level from level 3 to 15; 12 of 12 lanes have a confirming run that reached level 15 within 8 h.

### The release bar for 1.0

Release 1.0 is met when each of the four parts below is true. A bug budget, reported after them, is information and not a condition.

**1. Levelling.** Every class of both factions can get from the start level to level 15. For each of the 12 lanes (6 classes on 2 factions) there is evidence of every level transition, from level L to level L + 1 for every L from the start level up to 14, from full runs or from drills. A lane is clear when all its transitions are evidenced. Runs made with the test-only time scale never count. A transition that only a run with overkill gear made is shown as "mechanic works": it counts toward clearing the lane, and the table says which transitions have no evidence at level. A stuck main-story quest, or a quest that is the only way forward in a level band, appears here as a gap: a transition that no run could make.

The evidence is pooled across runs of all bot versions, and the newest run behind each lane is shown; the confirming runs (part 2) check the release candidate itself. The full runs start at level 3, the veteran start, so this part measures levels 3 to 15. Levels 1 and 2 (the New Player Experience) are played by short separate runs of a new level 1 character of each class and faction up to level 3; they are on the roadmap and in the level pages.

**Where it stands:** 12 of 12 lanes can level from level 3 to 15 on the pooled evidence; 12 of 12 have done the whole climb in a single run (the newest of those is dated in the table below). Met on the pooled evidence; the confirming runs in part 2 check it on the release candidate.

| Class | Faction | Start level | Highest evidenced level | Missing transitions | Gear of the evidence | Latest evidence | Newest full climb | Lane |
|---|---|---:|---:|---|---|---|---|---|
| Warrior | Exile | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Warrior | Dominion | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Engineer | Exile | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Engineer | Dominion | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Esper | Exile | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Esper | Dominion | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Medic | Exile | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Medic | Dominion | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Spellslinger | Exile | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Spellslinger | Dominion | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Stalker | Exile | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |
| Stalker | Dominion | 3 | 15 | none | levelling | 2026-11-05, bot 15 | 2026-11-04, bot 15 | clear |

**2. Confirming runs.** Each of the 12 levelling lanes (6 classes on 2 factions) then has one full run that reaches level 15 within a time budget of 8 h, at the final release candidate. A lane that does not is acceptable only when each miss is attributed, with evidence, to the test bot, the test hosts or the time budget, never to the game and never left unexplained. Runs with a shorter budget, such as the 4 h regression check, do not count toward this part.

**Where it stands:** 12 of 12 lanes have a confirming run that reached level 15 (bot revisions 13 to 15, budget of at least 8 h). Met.

**3. No blockers.** No open priority-one server bug, and no stuck quest that is the main story or the only way forward in a level band. The second condition is covered by part 1, where it shows as a lane gap.

**Where it stands:** Met, recorded by the maintainers on 28 November 2026.

**4. Manual retest.** The maintainers' manual client retest of quests, combat and travel is clean.

**Where it stands:** Met, recorded by the maintainers on 28 November 2026.

**Bug budget (information, not a condition).** The number of quests on the 1 to 15 path that are attempted and stuck in the [coverage matrix](coverage-matrix.md) and that no run has completed, per faction. The matrix lists them under "Known broken quests (bug budget)". The matrix itself is detailed evidence and is not the release bar.

**Where it stands:** Exile 7; Dominion 9; 16 in all.

### Published rounds

A round is one bot revision, with its newest run of each lane. Only a round with a time budget of at least 8 h counts as a confirming run (part 2); a shorter round is a regression check for comparing builds.

| Bot revision | Dates | Lanes run | Time budget | Lanes at level 15 | Confirming run |
|---:|---|---:|---|---:|---|
| 15 | 4 November 2026 | 12 | 8 h | 12 | yes |
| 14 | 28 October 2026 | 12 | 8 h | 12 | yes |
| 13 | 26 October 2026 | 12 | 8 h | 11 | yes |
| 11 | 25 October 2026 | 6 | 8 h | 6 | yes |
| 9 | 24 October 2026 | 12 | 4 h | 0 | no, regression check |
| 6 | 23 October 2026 | 12 | 4 h | 8 | no, regression check |
| 5 | 22 October 2026 | 12 | 4 h | 9 | no, regression check |
| 3 | 20 October 2026 to 22 October 2026 | 8 | 4 h | 2 | no, regression check |
| 2 | 20 October 2026 | 12 | 4 h | 8 | no, regression check |
| 1 | 19 October 2026 | 11 | 4 h | 7 | no, regression check |

### Lanes in the latest round

Time budget 8 h per lane.

| Class | Faction | Result | Time to 15 | Blockers recorded | Report |
|---|---|---|---:|---:|---|
| Warrior | Exile | reached 15 in 6 h 40 min | 6 h 40 min | 3 | [report](test-reports/day-one-warrior-strict-2026-11-04-exile-human-8h-bot15.md) |
| Warrior | Dominion | reached 15 in 6 h 33 min | 6 h 33 min | 3 | [report](test-reports/day-one-warrior-strict-2026-11-04-dominion-human-8h-bot15.md) |
| Engineer | Exile | reached 15 in 6 h 40 min | 6 h 40 min | 4 | [report](test-reports/day-one-engineer-strict-2026-11-04-exile-human-8h-bot15.md) |
| Engineer | Dominion | reached 15 in 6 h 25 min | 6 h 25 min | 6 | [report](test-reports/day-one-engineer-strict-2026-11-04-dominion-human-8h-bot15.md) |
| Esper | Exile | reached 15 in 6 h 57 min | 6 h 57 min | 6 | [report](test-reports/day-one-esper-strict-2026-11-04-exile-human-8h-bot15.md) |
| Esper | Dominion | reached 15 in 7 h 2 min | 7 h 2 min | 8 | [report](test-reports/day-one-esper-strict-2026-11-04-dominion-human-8h-bot15.md) |
| Medic | Exile | reached 15 in 5 h 45 min | 5 h 45 min | 3 | [report](test-reports/day-one-medic-strict-2026-11-04-exile-human-8h-bot15.md) |
| Medic | Dominion | reached 15 in 5 h 15 min | 5 h 15 min | 3 | [report](test-reports/day-one-medic-strict-2026-11-04-dominion-human-8h-bot15.md) |
| Spellslinger | Exile | reached 15 in 7 h 43 min | 7 h 43 min | 7 | [report](test-reports/day-one-spellslinger-strict-2026-11-04-exile-human-8h-bot15.md) |
| Spellslinger | Dominion | reached 15 in 7 h 39 min | 7 h 39 min | 15 | [report](test-reports/day-one-spellslinger-strict-2026-11-04-dominion-human-8h-bot15.md) |
| Stalker | Exile | reached 15 in 6 h 1 min | 6 h 1 min | 4 | [report](test-reports/day-one-stalker-strict-2026-11-04-exile-human-8h-bot15.md) |
| Stalker | Dominion | reached 15 in 5 h 41 min | 5 h 41 min | 3 | [report](test-reports/day-one-stalker-strict-2026-11-04-dominion-human-8h-bot15.md) |

### Lanes assembled from segments

A lane run as segments is proven from level 3 to 15 when each contiguous segment covering that range has a run on the current bot revision (15) that reached its end level; the newest such run of a segment is used. Each segment was run by a character raised to its start level by a test command. An assembled lane counts with the lanes that can level and the lanes with a confirming run.

| Class | Faction | Segments | Bot revision | Verdict |
|---|---|---|---:|---|
| Warrior | Exile | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Warrior | Dominion | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Engineer | Exile | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Engineer | Dominion | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Esper | Exile | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Esper | Dominion | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Medic | Exile | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Medic | Dominion | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Spellslinger | Exile | 3-6 reached on bot revision 14, 6-9 reached on bot revision 14, 9-12 reached on bot revision 14, 12-15 reached on bot revision 14, 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Spellslinger | Dominion | 15-20 stopped short, 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Stalker | Exile | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |
| Stalker | Dominion | 15-20 reached, 20-25 reached, 25-30 reached | 15 | missing 3-15 |

<!-- testing-status:generated:end -->

## How the game is tested

Three kinds of testing feed this page.

**Automated levelling runs.** A scripted character for each class and faction starts at level 3 and plays toward
level 15: it takes quests, fights, loots, equips upgrades and hands quests in. Each quest it cannot finish, and each
place it gets stuck, is recorded with its cause. A round is twelve runs, one per lane. Several of these test players can share one game server, which lets the project run many more of them at once (see [Engineering notes](engineering-notes.md#many-test-players-on-one-server-2026-10-26)). The release bar asks for evidence of every level transition from level 3 to 15 (from full runs or
drills) and then one confirming run per lane with an eight-hour budget; rounds with a four-hour budget are
regression checks for comparing builds.
The runs play the Soldier path. The method and the results are on the [levelling tests](levelling.md) page, and each
run has a [report](test-reports/README.md).

**Automated test suites.** The server's test suites run against every change. A separate data check reads every quest
of the release zones and confirms that the server has everything each quest needs. A play-through then starts a test
character, takes it to each quest and plays the quest to the hand-in. The results are on the
[where we stand](status.md) page.

**Manual play.** The maintainers play the game in the real WildStar client on a test server to check quests, combat
and travel. Both starting experiences, Exile and Dominion, have been played through this way.

### What automation does not cover

The automated player sends the game's messages to the server directly. It skips the checks the real client makes before
it sends them: whether a character may talk to someone, click an object or use an ability. Automation also cannot judge
the client's behaviour, graphics, sound or how the game feels. Those are checked by people playing. A quest that a
scripted character finishes can still be blocked for a player, so please report anything that does not respond.

## Open known issues

Known issues are listed by kind. The counts for each kind are on the [where we stand](status.md) page.

* **Quests the automated player cannot finish.** Some are limits of the test player and some are faults in the game.
  A few quests in the early zones are in this group. See the [levelling tests](levelling.md) and
  [where we stand](status.md).
* **Quest content not yet placed in the world.** A character, creature or object that a quest needs is missing from the
  world. See [where we stand](status.md).
* **Objectives and spell effects the server does not run yet.** See [where we stand](status.md) and the
  [semantic registry](semantic-registry.md).
* **Behaviour of the real client.** Anything only the client shows is not yet covered by automation. See above.
* **Platforms not yet tested.** Steam Deck, as listed below. The Mac has been tested on one Apple silicon machine only.

## Platform status

| Platform | Status | Guide | Last verified |
|---|---|---|---|
| Windows | Supported | [Download page](/download#platform-windows) | 24 October 2026 |
| Linux | In testing: tested on Arch Linux with Intel graphics | [Linux client guide](linux-client.md) | 24 October 2026 |
| Steam Deck | Untested | [Steam Deck guide](steam-deck.md) | Not yet run |
| macOS | In testing: tested on an Apple M2 Pro with macOS 27.2 | [macOS guide](macos.md) | 20 December 2026 |

**Supported** means fully tested. **In testing** means the platform works on the configurations listed, and more reports
are wanted. **Untested** means the platform has not yet been run.

## Help us test

1. **Play, and report what you find.** In the game, use the Field Kit's Report a problem, or type `/c bug` in chat and
   follow the questions ([how reporting works](/help/reporting-bugs)). You can also open a
   [GitHub issue](https://github.com/Bezgelor/bezgelor/issues).
2. **Test a platform.** If you have a Steam Deck, a Mac, or a Linux system other than Arch, follow its guide in the
   table above and report the result, including the steps that did not work.
3. **Check a fix.** When a problem you reported is fixed on the server you play on, the game asks you to try it again.
   `/c bug retest` lists yours, and `/c bug confirm` or `/c bug reopen` with the report's number answers.

A useful report says:

* where you were: the zone, and the quest or area name;
* what you did, step by step, and what you expected to happen;
* what happened instead, including any message the game showed;
* your faction, class and path, and your platform;
* whether it happens every time.
