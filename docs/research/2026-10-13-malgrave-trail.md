# The Malgrave Trail to Level 2 (2026-10-13)

Wave E. The adventure's research is `docs/dungeons/malgrave-trail.md`; this note is what was built from it, with the basis of each choice and a
client test checklist. Every placement, ability, rule and number in the data carries a label (derived from the client tables, reference from a
public source, guess) and a basis; the choices are in `docs/design/designed-values.md` ("The Malgrave Trail"). The generator is
`tools/research/malgrave.py` (with `malgrave_nodes.py`, `malgrave_events.py`, `malgrave_bosses.py`, `malgrave_kits.py`, `malgrave_common.py`,
`malgrave_jh.py`; the last is rebuilt from the page cache by `malgrave_jh_build.py`); it patches `malgrave-trail.json` and writes event 53 and the 33
sub-events into `public_event_dungeons.json` (both already in `provenance.json`). `docs/community/wildstar-delta.md`,
`docs/community/instance-testing.md` and the semantic reports are regenerated.

## Level reached

| Part | Level | What stops it there |
|---|---|---|
| Entry (`!instance enter 1181`, Sim Core 53083), start at Thirsty Creek, no lockout | 1 | the start is the anchor of Braithwait's story (guess) |
| The adventure: Exodus, the 19 route votes, 20 destinations, the road and its events, the camp, ships, the teleporter, Fort Westwatch, medals | 2 | the graph between destinations is our reading of the votes and trails (guess) |
| The caravan: members, food, water, kurg feed, fatigue, Path buffs, Reloaded tuning | 2 | every rate is a guess (#285) |
| The 33 events | 2 | places are anchors or rings (guess); the parts at Rusty's Scrapyard and Winged Fury Crest are carried, other carrying and Path-gated actions stand in (#282) |
| Gurk and Murk, Elemental Horror, Blisterbone Dreglord, Ob'mar, Skywing Stormmother, Sunfeather Eviscerator | 2 | cadences and thresholds are guesses; the Horror's shared health and spin attack are not built (#283) |
| Trash (62 kits, 20 ambient packs) | 2 | cadences are guesses |
| Medals | 2 | three held objectives (guess that 5222-5224 are the medals) |
| Loot (group boss tier) | 1 | no dungeon tables exist in the client; Catalog data is #217 |
| Veteran | 2 | health from the archived veteran pages; one creature row serves both difficulties |

## Sources used

* The client tables: World 1181, PublicEvent 28-104, 219-239, 513-515 with the 100 objectives (type, count, failure time, flags, anchors),
  PublicEventVote 2-23 and 55 (options in order, labels, descriptions, durations), Creature2 with its descriptions (**the setpiece of every
  creature: "Settler 1" to "Scientist 5"**, the water hole trails, the three taxis), Spell4 with casts, telegraphs and effects,
  WorldLocation2 anchors, VirtualItem 273 and 274.
* Archived Jabbithole NPC pages (Wayback Machine, Drop 4 and 5, snapshots 2014-2025, zone "The Malgrave Trail"): about 250 pages were fetched
  for this work, politely, into `$XDG_DATA_HOME/bezgelor/re/ground-truth-cache/jabbithole/npcs`, never committed: **health, level, rank and the ability
  lists with Spell4 ids** of every boss and the 62 creatures (`tools/research/malgrave_jh.py` keeps the facts and the citation, not the pages). The fact
  store (`tools/ground_truth/query.py`) held Gurk, the Elemental Horror and the Blisterbone Dreglord and agrees with the pages.
* The Reloaded patch notes (`wildstar.fandom.com/wiki/Patch_09/29/2015`, cached under `fandom/`): the caravan is 10 percent faster, armed members
  15 percent stronger, the Settler bonus doubled, fatigue falls faster while camping, the Protostar ship leaves after 30 s, Uboshwa to Fort Westwatch is
  direct, the speedster achievement is 55 minutes.
* The research doc's wiki page ([WOA]) as summarised there: the resources, the Path buffs, the easy route, the bosses. The page itself and the
  adventure's Dulfy guide are not in the Wayback Machine (the availability API returns no snapshot), so nothing was added from them.
* Searched and not found: any page of numbers for the caravan (consumption, fatigue), any boss cadence. Every rate, order and threshold is
  therefore a guess, labelled.

## What the tables gave, and what they did not

They gave the 34 events with their objectives, **the graph in outline** (the four trails of five stages with the taxis, and the 19 votes with
their options), the creatures of each destination, the prices of the Protostar ship (10 and 25 of each resource), the teleporter's caps (20, 25, 15), and every
spell of the bosses. They did not give which vote follows which destination (built so that each vote's options are the destination's successors and the
easy route is a path), the rules of the resources, or any server behaviour. The archived pages gave the one thing no table has: how much health each
creature had and which spells it used.

## Engine additions (small, additive)

* `Scripts.AdventureChain`: the chain of a sub-event (steps of objectives, the creatures of a step, a deadline, removal at the end), taken out of
  `Scripts.CrimelordsOfWhitevale.Event` (which now calls it) so that both adventures run on it. A spec with `"relative": true` has its spawns as offsets
  from the place the event happens at (the road events).
* `Script.Context.player_view` carries the player's Path (`path`), read by the caravan.
* Everything else is data and the modules below (`Script.Encounter`, `tuning`, `hazard`, medals by points, `instance.completed`, the Crimelords'
  `no_complete`).

## The scripts

* `Scripts.MalgraveTrail` (map script, once per instance): starts event 53 and Exodus (56); asks the votes (2 to 19, 22, 55, camp 20 and 21, clan 23) and goes
  where the group votes (nobody voting: the destination nearest the end); walks the caravan (a timer of distance over speed) with road events that stop
  it; puts Braithwait, three kurg and six members at each destination and starts its event; applies each event's gains, rewards and costs; keeps the caravan
  (every ten seconds it eats, tires, and loses members to hunger or exhaustion); offers a camp when fatigue is high; carries the group across a ship or the
  teleporter (a push to the destination) and leaves members above a cap behind; fails the medal objectives when members are lost; wins at Fort Westwatch,
  loses with no member left; casts the brothers' Mourning and Confused Rage.
* `Scripts.MalgraveTrail.Event` (one script per running event, bound to all 34 event ids): runs the chain through `AdventureChain`, relays votes of event
  53 and the progress of gathering objectives to the map script.
* `Scripts.MalgraveTrail.Caravan` and `.Route`: the caravan and the graph as pure functions.
* The bosses and the 62 kits are data (`encounters[].script`, `trash[].script`), run by `Script.Encounter`.

Telemetry and game events: `encounter.phase`, `encounter.defeated`, `encounter.reset`, `encounter.mechanic` (`vote N`, `leg a to b`, `destination X`,
`event N`, `road event N`, `camp`, `lost to hunger`, `mourning`, `fort westwatch`), `instance.completed` (with the medal), `instance.entered`.

## Tests

* `apps/bezgelor_world/test/bezgelor_world/script/malgrave_test.exs` (23): the data (every boss and kit labelled, bound once, spells exist, health matches
  the archived figures, Level 1 facts), the route (every vote, every destination reaches the end, the easy route, the default, the Protostar prices and the
  teleporter caps, the legs), the caravan (eating, fatigue, hunger, the Paths, caps, medals) and the events (each of the 33 sub-events, every variant, is won
  on the pure event engine by crediting its objectives in chain order, and an objective with the completes flag does not end it early).
* `apps/bezgelor_world/test/bezgelor_world/script/malgrave_zone_test.exs` (about 35): zone tests with the client oracle on every packet: each of the seven
  bosses casts its rotation (telegraphs accepted), the Horror's split, the Stormmother's Stormcallers, the Dreglord's and Ob'mar's second rotation, the brothers'
  mourning; the flow (Exodus step by step, the first vote, the walk, arrival with Braithwait and the kurg, Greenleaf Ridge's water, a road event round the
  stopped caravan and its end, a lost road event's cost, Braithwait Ranch's rewards, the teleporter good and rough with its caps and the medals they cost, the
  Protostar ship with and without the discount and with no money, the clan vote, the camp and its fire, hunger, the loss of the adventure, the Soldier trail to
  Uboshwa and the Marauder ship to the win with three medals, a walk to the fort, the veteran level).
* `apps/bezgelor_world/test/e2e/malgrave_session_test.exs`: a headless client enters, hears Braithwait, the GM sets the caravan down at the Blisterbone Staging
  Grounds, the chain brings the Dreglord, the group pulls him (spell start), kills him (objective 181, loot on the floor, no lockout).

## Open questions (need the client)

1. Do the talk-to credits (Braithwait, the survivors, Protostar employees) and the activation credits (supplies, thumpers, eggs, caches) arrive from the client's
   interactions on units that have no quest or vendor?
2. Do the 19 route votes open with their options in the table's order, and does a vote nobody casts take the default?
3. Is walking to the destination (the group alone, the caravan appearing on arrival) acceptable, or must Braithwait and the kurg walk the road?
4. Do the gathering places of the ships (45 units round the volume) and the pushes read right?
5. Does the completes-the-event flag on Bonebreaker Village's 39 and Exodus's 175 end those events in retail (built as: the chain does)?

## Client test checklist

See the client-test issue #281.

## Issues

Client test: #281. Leftovers (enhancement): #282 Path-gated actions, the rest of the carrying and virtual items; #283 boss mechanics beyond the ability lists; #284 the Abandoned Mine,
stills, hellfire flowers, veteran food, the resource bar, the rookie challenge, achievements, a walking caravan; #285 Level 3. The registry lint (#242) finds no per-id
objective references in the new scripts: the chains, the credit and the gains are data.
