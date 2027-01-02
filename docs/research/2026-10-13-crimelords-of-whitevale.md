# Crimelords of Whitevale to Level 2 (2026-10-13)

Wave E. The adventure's research is `docs/dungeons/crimelords-of-whitevale.md`; this note is what was built from it, with the basis of
each choice and a client test checklist. Every placement, ability, rule and number in the data carries a label (derived from the client
tables, reference from a public source, guess) and a basis; the choices are in `docs/design/designed-values.md` ("Crimelords of
Whitevale"). The generator is `tools/research/crimelords.py` (with `crimelords_bosses.py`, `crimelords_kits.py`, `crimelords_events.py`,
`crimelords_common.py`, `crimelords_jh.py`); it patches `crimelords-of-whitevale.json` and writes events 146 and the 41 sub-events into
`public_event_dungeons.json` (both already in `provenance.json`). `docs/community/wildstar-delta.md` and
`docs/community/instance-testing.md` are regenerated.

## Level reached

| Part | Level | What stops it there |
|---|---|---|
| Entry (`!instance enter 1323`, Sim Core 51915), start at the clubhouse, no lockout | 1 | the start position is the clubhouse anchor (guess) |
| The adventure flow (intro, Retaliation vote, six rounds, interludes, Null Point, finale, medals) | 2 | the rule that picks the next event is ours (the tables give the votes, not the rule) |
| The 41 sub-events (chains, creatures, credit, counts, deadlines, variants) | 2 | places are anchors or ring points (guess); bikes, carrying, CSI and two of the finding objectives stand in or are missing (#263, #264); the escorts and the hideouts are built |
| Goonbot, Captain Onghr, Cap'n Barugh, Tragg, Overbot, Haggar the Hammer | 2 | cadences and thresholds are guesses; Barugh's Blazing Sword chase and laser, Overbot's shield, Onghr's tether are not built (#265) |
| Bad Cop Skarn (and the K-9 hound), Kozrek, "Ma" and "Pa" Thrasher, the three deserters, the three contractors, the four Krogg lieutenants (twice), the Hackerbot | 2 | the archived ability lists with guessed cadences; the antidote, stealth, gates and barrels are not built (#265) |
| Gang trash (32 kits) | 2 | cadences are guesses |
| Medals | 2 | the three objectives are our reading of 5225-5227 (guess); notoriety is not built (#266) |
| Loot (group boss tier) | 1 | no dungeon tables exist in the client; Catalog data is #217 |
| Veteran | 2 | health from the archived veteran pages; Tragg's is a guess |

## Sources used

* Archived Jabbithole NPC pages (Wayback Machine, Drop 4 and 5, snapshots 2015-2022), read through the fact store where it holds the
  creature (Goonbot, Cap'n Barugh, Captain Onghr, Tragg) and from the cache otherwise (about 100 pages were fetched for this work,
  politely, into `$XDG_DATA_HOME/bezgelor/re/ground-truth-cache/jabbithole/npcs`, never committed): **health, level, rank and the ability lists
  with Spell4 ids** of every boss and gang creature (`tools/research/crimelords_jh.py` keeps the facts and the citation of each, not the
  pages). The event pages `crimelords-of-whitevale-146` and `liquid-leverage-291` were read: they list the 10 missions and the 38 sub
  events; they add nothing to the tables.
* The client tables (World 1323, PublicEvent, PublicEventObjective with its flags, PublicEventVote 24 and 28-38, Creature2 with its
  `PE<n>` descriptions, Spell4 with casts, telegraphs and effects, WorldLocation2 anchors).
* The research doc's wiki page ([WOA]) as summarised there: the gold route, the tracking cleave, the tether mines, the trooper waves.
  The page itself is not in the Wayback Machine (the availability API returns no snapshot), so nothing was added from it.
* Searched and not found: a Dulfy guide (its WildStar coverage stops before the adventure), a page of numbers for any boss cadence.
  Every order, cadence and threshold is therefore a guess, labelled.

## What the tables gave, and what they did not

The tables give 43 events with parents, 244 objectives (type, count, failure time, flags, anchors), the six vote rows, the creatures named
for each event and every spell of the bosses. They do not give the rule that picks the next event, the order of the objectives inside an
event, or any server behaviour. The archived pages give the one thing no table has: which spells each creature used and how much health
it had.

## Engine additions (small, additive)

* `no_complete` in a public event definition: objectives whose completes-the-event flag (0x10) does not end the event (a script plays
  the event as a chain and ends it itself). Five events (281-285) flag every objective this way.
* Everything else is data and the modules below (`Script.Encounter`, `hazard`, `while_casting`, `tuning`, veteran bindings, medals by
  points, `instance.completed`).

## The scripts

* `Scripts.CrimelordsOfWhitevale` (map script, once per instance): starts events 146 and 109, relays the votes, plays six rounds, the
  interludes, the Null Point event 151 and the finale of the chosen gang; counts deaths (gold) and the hour (silver); finishes the
  match.
* `Scripts.CrimelordsOfWhitevale.Event` (one script per running event, bound to all 42 event ids): a variant is a chain of steps; the
  next step's objectives activate and its creatures arrive (the instance spawns of the step's phase) when the step is done; the last
  step won wins the event; a deadline (Galixio's 360 s) loses it; the event's creatures are removed when it ends; votes and the
  finales' onslaught and boss objectives are relayed to the map script.
* `Scripts.CrimelordsOfWhitevale.Flow`: the rounds as pure functions (candidates, the vote that offers a pair, alliances, interludes).
* The bosses and the 32 kits are data (`encounters[].script`, `trash[].script`), run by `Script.Encounter`.

Telemetry and game events: `encounter.phase`, `encounter.defeated`, `encounter.reset`, `encounter.mechanic` (`retaliation`, `round N`,
`event N`, `finale`), `instance.completed` (with the medal), `instance.entered`.

## Tests

* `apps/bezgelor_world/test/bezgelor_world/script/crimelords_test.exs` (9): the data (every boss and kit labelled, bound to both
  difficulties once, spells exist, health matches the archived figures, Level 1 facts) and the events: each of the 41 sub-events,
  every variant, is won on the pure event engine by crediting its objectives in chain order; every credited creature is spawned at
  least as often as its objective needs.
* `apps/bezgelor_world/test/bezgelor_world/script/crimelords_zone_test.exs` (about 40): zone tests with the client oracle on every packet:
  each of 21 bosses casts its rotation (telegraphs accepted), Barugh's waves, Skarn's hound, Tragg's phase, the veteran extras; the
  flow (`Flow` pure; the intro's chain step by step with its creatures; the Retaliation vote; a chain to its end and the next round;
  a missed deadline; six rounds to the Null Point; the Redmoon finale to the medals; a death costing gold, the hour silver);
  the veteran instance bringing the veteran rows at level 50.
* `apps/bezgelor_world/test/e2e/crimelords_session_test.exs`: a headless client enters, advances the intro's chain, pulls Goonbot (spell
  start), kills him (objective 274, loot on the floor, no lockout).

## Open questions (need the client)

1. Do talk-to credits (Ric, Galixio, Barugh, Zok, Mister Fuzion) and activation credits (crates, bikes, canisters) arrive from the
   client's interactions on units that have no quest or vendor?
2. Do the sub-event trackers read right in chain order, and do the votes 24 and 28-37 open with their options?
3. Does the War in the Streets event end at its last step, or at the first flagged objective as the flag read literally says?
4. Are the Thermock districts (rings round the Null Point) on streets?

## Client test checklist

See the client-test issue #262.

## Issues

Client test: #262. Leftovers (enhancement): #263 bikes and carrying, #264 CSI minigames, escorts and finding objectives, #265 boss
mechanics beyond the ability lists, #266 notoriety, the rookie challenge, the rematch and the hub, #267 Level 3. The registry lint
(#242) finds no per-id objective references in the new scripts: the chains and credit are data.

Entrance (2026-12): the group now arrives at WorldLocation2 32423 (zone 2244, the Blood Scions Clubhouse, facing 34.3 degrees),
the start in contributed world data (michaeln23), instead of the clubhouse anchor 32286 that objectives 1394, 1398 and 1411 ("Get
to the Blood Scions Clubhouse") use as their goal (guess; `tools/research/crimelords.py`).

## The hideouts (2027-01, #264)

Seven events play in four interiors, which lie in the same world as the city, 430 to 920 m from their doors. Until now their creatures
stood in the street in front of the doors, since nothing led inside. What the client has:

| Hideout | Zone | Pad outside, inside (WorldLocation2; map props) | Captive, and the spline from there to the pad | Outside |
|---|---|---|---|---|
| The Meatlocker | 2556 | 18197, 18198; 2461582, 2461581 | 30739, Spline2 11654 | 30745 |
| The Void's Fury | 2558 | 18202, 18200; 2461584, 2461583 | 30740, 11655 | 30746 |
| Sub-Basement 101 | 2496 | 18201, 18199; 2461578, 2461577 | 30741, 11656 | 30747 |
| The Holding Cells | 2565 | 32003, 32004; 2461580, 2461579 | 32017, 11952 | 32044 |

* The eight props are `PRP_Quest_Teleporter_000`. The units of that model outside are 38961, 38962, 38963 and 39855 ("(Teleporter)"); inside it
  is 45167 "Teleport Pad - Generic Micro Exit - AdvWhitevale (Teleporter)". None has an activate spell, so they work by being stepped onto
  (`eldan_teleporters.json`).
* The four splines lie on the floor all the way and are used by nothing else in the tables. They were walked on the client's geometry with
  `tools/placement_check`: three shut doors stand in the way (see "Crimelords of Whitevale" in `docs/design/designed-values.md`), the rest
  is open, with ledges of 0.8 to 1.7 m.
* "Find" a hostage (1175, 1180, 1185 and their like) has a failure time of 180 s.

Still open in #264: the minigames of events 286 and 288, the finding objectives of the Deserters and the Assassination, the police of the
curfew (313), the poison gas (55491), and the gates between the contractors' rooms (Spell4 41548, 41560 to 41562).
