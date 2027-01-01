# Where Bezgelor stands

This page is rebuilt from our automated tests each time they are published, so it says what the tests saw, not what we hope. It covers levels 1 to 15, the end-to-end tested part of release 1.0: both factions, every class and every path. What exists beyond, and how well it is tested, is on the [roadmap](roadmap.md).

**How old the numbers are.** The play-through below is of 2026-10-17 and the data check of 2026-10-24. Releases after those dates have repaired quests that this page still counts as open: see the [release notes](../players/release-notes.md).

Two kinds of test feed it:

* **The data check** reads every quest in these zones and asks whether the server has everything the quest needs: the person who gives it, the creatures and objects of each objective, a rule for each kind of objective and the spell effects it uses.
* **The play-through** starts a real server, makes a test character of the right faction, class and path, takes it to the quest giver and plays the quest to the hand-in, sending the messages the game client would.

A quest that fails either is on our list below. Passing both shows that the server can run the quest, not yet that you can: the game client makes its own checks before it sends anything (whether it lets you talk to someone, click an object or use an ability), and the test character skips them. Only people playing find those, so if something in a quest won't respond, please tell us.

## In numbers

* **804 quests** in the release zones; the data check finds everything needed for **757** of them.
* 13 more quests are left out: the game itself stopped offering them to characters of these levels.
* **464 path missions**; the data check finds everything needed for **464** of them.
* The play-through covered **817** quests: **660** played to the end, 37 stopped part way and 120 were not tried (the data check had already found a gap, or another test plays them, as for the tutorial).

## Zone by zone

| Zone | Faction | Quests | Data check finds all it needs | Played to the end | Stopped part way | Not tried | Play-through |
|---|---|---:|---:|---:|---:|---:|---|
| Tutorial (New Player Experience) | Exile and Dominion | 10 | 10 | 0 | 0 | 10 | [2026-10-17](test-reports/coverage-sweep-tutorial-2026-10-17.md) |
| Northern Wilds | Exile | 30 | 29 | 26 | 1 | 9 | [2026-10-17](test-reports/coverage-sweep-northern_wilds-2026-10-17.md) |
| Everstar Grove | Exile | 31 | 30 | 23 | 1 | 12 | [2026-10-17](test-reports/coverage-sweep-everstar_grove-2026-10-17.md) |
| Crimson Isle | Dominion | 36 | 32 | 28 | 0 | 9 | [2026-10-17](test-reports/coverage-sweep-crimson_isle-2026-10-17.md) |
| Levian Bay | Dominion | 35 | 30 | 24 | 4 | 8 | [2026-10-17](test-reports/coverage-sweep-levian_bay-2026-10-17.md) |
| Algoroc | Exile | 119 | 115 | 104 | 4 | 11 | [2026-10-17](test-reports/coverage-sweep-algoroc-2026-10-17.md) |
| Celestion | Exile | 129 | 124 | 113 | 3 | 13 | [2026-10-17](test-reports/coverage-sweep-celestion-2026-10-17.md) |
| Deradune | Dominion | 153 | 142 | 124 | 9 | 20 | [2026-10-17](test-reports/coverage-sweep-deradune-2026-10-17.md) |
| Ellevar | Dominion | 116 | 109 | 97 | 10 | 9 | [2026-10-17](test-reports/coverage-sweep-ellevar-2026-10-17.md) |
| Galeras (to level 15) | Exile | 56 | 55 | 50 | 2 | 4 | [2026-10-17](test-reports/coverage-sweep-galeras-2026-10-17.md) |
| Auroria (to level 15) | Dominion | 48 | 45 | 41 | 2 | 5 | [2026-10-17](test-reports/coverage-sweep-auroria-2026-10-17.md) |
| Thayd | Exile | 23 | 19 | 16 | 1 | 6 | [2026-10-17](test-reports/coverage-sweep-thayd-2026-10-17.md) |
| Illium | Dominion | 18 | 17 | 14 | 0 | 4 | [2026-10-17](test-reports/coverage-sweep-illium-2026-10-17.md) |

## What is not done yet

What the data check found, by kind. A quest can be in more than one line.

* Someone or something the quest needs is not placed in the world yet: 32 quests.
* An objective of a kind the server does not understand yet: 5 quests.
* Too few of the creatures or objects to use, so it can take a while: 4 quests.
* A spell effect the quest relies on that the server does not run yet: 7 quests.

Where the play-through stopped:

* An objective did not count when it was done: 20 quests.
* The objectives were done but the quest did not become ready to hand in: 18 quests.
* The quest could not be accepted: 10 quests.
* Something else went wrong (see the zone report): 3 quests.
* A quest item was not used up as it should be: 1 quests.

Each zone report lists the quests one by one, with what the test character did and saw.

## Help us find the rest

The tests only find what they know to look for. If something in the game does not work as you remember it, or as the quest text says, please open an issue on [GitHub](https://github.com/Bezgelor/bezgelor/issues): where you were, what you did and what happened. Every report helps.

For the release bar, the platforms and how to help test, see [testing status](testing-status.md).

All published reports: [test reports](test-reports/README.md). Data check of 2026-10-24: [report](test-reports/coverage-audit-2026-10-24.md).
