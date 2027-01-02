# The Bay of Betrayal to Level 2 (2026-10-13)

Wave E. The adventure's research is `docs/dungeons/bay-of-betrayal.md`; this note is what was built from it, with the basis of each choice and a client test checklist.
Every placement, ability, rule and number in the data carries a label (derived from the client tables, reference from a public source, guess) and a basis; the
choices are in `docs/design/designed-values.md` ("The Bay of Betrayal"). The generator is `tools/research/bay.py` (with `bay_events.py`, `bay_bosses.py`,
`bay_kits.py`, `bay_common.py`, `bay_jh.py`; the last is rebuilt from the page cache by `bay_jh_build.py`); it patches `bay-of-betrayal.json` and writes
events 672-676 and 695 into `public_event_dungeons.json` (both already in `provenance.json`). `docs/community/wildstar-delta.md`,
`docs/community/instance-testing.md` and the semantic, reconciliation and fidelity reports are regenerated.

## What it is

An adventure (World 3176 `AdventureLevianBay`, level 50, group of five, no lockout). The group poses as an acolyte of Calidor Antevian's Ascendancy and races
two teams of rival acolytes through Levian Bay with the instance-only ability **Technopathy**, which drains energy from Eldan pylons and batteries and spends it on
Eldan tech and on augmented creatures ([DD], the official Deep Dive of 2015-04-16). The client has only a veteran queue ("Veteran: Bay of Betrayal",
MatchingGameMap 86) and every creature row is level 50, so the content is the same at both difficulties.

## Level reached

| Part | Level | What stops it there |
|---|---|---|
| Entry (`!instance enter 3176`), the arrival at WorldLocation2 49003, the exit portal, no lockout, group of five | 1 | the way in from Star-Comm Basin (the Simulation Entrance 67597) has no capture (#309) |
| The run: the intro (672), the Trials of Will (674), Cunning (675) and Endurance (676), the Charging Station (695), Calidor, the adventure's event (673) | 2 | where each pack stands is ours (guess, #337) |
| Technopathy: drain, spend, the charge's decay; the bomb, the sentry, the tether, the analyzer, mind control of augmented creatures, the thumpers, the pillars | 2 | the client's ability and rows; the button's place and some numbers are ours (guess, #336) |
| The rival teams: four of five drawn two by two, the 45 s windows, the 240 s race, killed or moved on, the tailoring by the group's earlier medals | 2 | the teams and every number are ours (guess, #338) |
| The canimids and the battery (the flood, the drain, the 12 percent stand, the control of both at once, the dig) | 2 | quadrant and battery numbers are ours (guess) |
| Calidor: Variance Protocol, Point of Division (six interrupts), Fractured Symmetry (the waltz, three tiers), Siphoning Power with the four batteries, the Terminus Blast | 2 | cadences, thresholds and shares are ours (guess, #335) |
| The corridors (thumpers, red floors), the security room (panels, pillars, grapple), the gauntlet and the Battery Packs | 2 | numbers ours; the hazards the tables name beyond these are not built (#337) |
| Trash (24 kits) and the 20 acolytes' kits | 2 | the family rows stand in where no page survives (guess) |
| Medals | 2 | the rules are ours (guess, #338) |
| Loot (group boss tier) | 1 | no dungeon tables exist in the client; Catalog data is #217 |

## Sources used

* The client tables: World 3176, PublicEvent 672-676 and 695 with their 36 objectives (type, count, failure time, flags, locations, quest directions), the
  QuestDirection and QuestDirectionEntry rows 2376-2381 and 3814-3828, TargetGroup, 160 WorldLocation2 anchors, Creature2 with its descriptions (the 20 acolytes,
  the bosses, the stage and setpiece creatures, the machines) and activation spells, Spell4 with casts, telegraphs and effects (every spell named "... Levian Bay
  Adventure", about 650 rows), MatchingGameMap 86 and InstancePortal 169.
* Archived Jabbithole NPC pages (Wayback Machine, Drop 5, snapshots 2016-2021, zones 307, 350, 351 and 352): 26 pages fetched politely (one request every 2.5 s) into
  `$XDG_DATA_HOME/bezgelor/re/ground-truth-cache/jabbithole/npcs`, never committed: health, level, rank and the ability lists with Spell4 ids of Calidor, nine acolytes and
  the stage creatures (`tools/research/bay_jh.py` keeps the facts and the citation, not the pages). The fact store (`tools/ground_truth/query.py`) holds Calidor and agrees.
* [DD] the Deep Dive; [QT] Queue Times' PTR walkthrough (2015-05-05, the rooms in order, every mechanic in prose); [JH] Jabbithole's public event and zone pages; [AWA] the
  archive wiki's Adventure page. Cached under `$XDG_DATA_HOME/bezgelor/re/ground-truth-cache/bay`, never committed.
* Searched and not found: a Dulfy or Ten Ton Hammer guide to the adventure, any medal threshold, any retail kill time, the room layouts, the speeches. Every number of those
  kinds is therefore a guess, labelled.

## What the tables gave, and what they did not

They gave the events with their objectives (every timer: 45 s, 240 s, 38 s, 30 s, 28 s, 18 s), the creatures and every spell of every mechanic (the Terminus Blast's five
rows, Fractured Symmetry's three tiers, the Discharge pies, the Defense Grid and Plate rows, the Technopathy rows), the interactables' activation spells (only the
Unstable Node, the panels, the receptacle and the pads have one), and **the geography as anchors in order**: the QuestDirection rows 2376-2381 list the waypoints from the
objective back to the start, which orders the shore, the den, Star-Comm Station, the tunnel, Sublevel Theta, the Elder Vault and Security Hub Sigma. They did not give where
the packs stand, the length of the waves, how a charge is held, which team the walkthrough's healers belong to, or any server behaviour.

The walkthrough's room names map to the events like this (our reading; the objectives' directions say which anchors belong to which objective): the first hallway and
room are the Trial of Will; the second hallway and room, with the canimids and the tunnel, the Trial of Cunning; the third hallway (the thumpers, Sublevel Theta), the
vault's security room and the gauntlet are the Trial of Endurance, the gauntlet being the Charging Station.

## Engine additions (small, additive)

* `PublicEvent.all_required_done?/1` no longer lets an event end by the "every required main objective" rule when its definition lists `no_complete` (a script plays it as a
  chain and ends it itself): the Trial of Will ended after its third step because the client marks the waves as optional progress (flag 0x04). The chains of the
  Crimelords of Whitevale and the Malgrave Trail end through `AdventureChain` as before.
* Everything else runs on the shared engine: `Scripts.AdventureChain` (the five sub-events), `Script.Encounter` (bosses, rivals and kits, `tuning`, `hazard`), the
  public-event definitions (`credit`, `counts`, `locations`, `no_complete`), medals by points with held objectives, and `instance.completed`.

## The scripts

* `Scripts.BayOfBetrayal` (map script, once per instance): starts the adventure's event (673) and the intro (672); the sub-events in order, the tracker's objectives
  advanced as each ends; **Technopathy** (the Logic Charge of each player, moved by the pulses of the ability's two channels, and what the units do that obey); the bomb, the sentry, the tether, the
  analyzer, the controlled augmented creatures; the waves of the Trial of Will; **the rival teams** (appearance, window, engagement, killed, moved on, the race clock);
  **the canimids' room** (flood, battery, the window of control, the dig); the corridors (pulses until their machines are controlled); the security room (panels, pillars,
  grapple); the gauntlet and the Battery Packs; the teleporter; Security Hub Sigma; the medals and the end.
* `.Event`: the sub-events' chains (`AdventureChain`). `.Pulse`: Technopathy's two channels (Spell4 76096, 76099), each pulse passed to the map script. `.Technopathy`, `.Rivals`, `.Corridor`: pure.
* `.Calidor`: Point of Division's armor window, Fractured Symmetry's tier and beats, Siphoning Power (batteries, shield, blast), stronger for the teams killed. `.Canimid`: the stand at
  12 percent, recuperating, controlled.
* The acolytes, the trash and the other bosses' rotations are data (`units`, `trash`, `encounters[].script`), run by `Script.Encounter`.

Telemetry and game events: `encounter.phase`, `encounter.defeated`, `encounter.reset`, `encounter.mechanic` (`event n started`, `technopathy`, `team alpha appears / engaged /
killed / moved on`, `canimids ready / controlled / recuperate`, `battery flood`, `bomb`, `panel A disabled`, `gauntlet`, `teleporter`, `sigma`, `siphoning power`, `terminus blast`,
`fractured symmetry`, `point of division`), `instance.completed` (with the medal), `instance.entered`.

GM signals (`!script signal <name>`): `skip`, `charge`, `panels`, `packs_<n>`.

## Tests

* `apps/bezgelor_world/test/bezgelor_world/script/bay_test.exs`: the data (every boss, acolyte and kit labelled and bound once, spells and creatures exist, health matches the
  archived figures, the twenty acolytes as four teams, events against the client's objectives, places against anchors) and the pure parts (the Logic Charge on a negative clock, corridors, teams,
  medals).
* `apps/bezgelor_world/test/bezgelor_world/script/bay_zone_test.exs`: zone tests with the client oracle on every packet: each of the 47 bosses, acolytes and kits casts its rotation
  (telegraphs accepted); Technopathy (drain, spend, bomb, sentry, beacon, analyzer, mind control); the intro and the Trial of Will to the first team; the team engaged and killed or
  moved on; the canimids' room (flood, drain, the window, both controlled, recuperating); Sublevel Theta's thumpers; the vault's panels; the gauntlet, the packs and the teleporter;
  Sigma to the kill; Calidor's mechanics; the four medal outcomes and the lost race; two whole runs, one of each faction. A unit is used only when the client offers it, and Technopathy
  is pressed as the client sends it.
* `apps/bezgelor_world/test/e2e/bay_session_test.exs`: a headless client enters with `!instance enter 3176`, the GM skips the intro and the Trial of Will, Team Alpha waits,
  the client engages Zekoza (his script wakes, ServerSpellStart), kills him (loot on the floor, no lockout, `encounter.defeated`) and the other four (the kill objective).

## Open questions (need the client)

1. Does the button of Technopathy on the event tracker accept a pylon, a thumper and a canimid (#336)? None of them has an activate spell, so the client offers no use of them.
2. Did the run begin further out? Places that players' add-ons recorded in retail (https://datacube.nexus) show the herald and the first mobs about 700 m from our start, near WorldLocation2 48316, 49811 and 49019 (#337).
3. Do the hazard casters' telegraphs (the Defense Grid strip, the strikes of Fractured Symmetry, the Discharge pies) show where a player expects them?
4. Does Calidor's Siphoning Power read right (the shield as a refund, the batteries' heal, the blast by batteries left)?
5. Do the controlled creatures and the sentry look right (no projectile is drawn: hurts only)?

## Client test checklist

See the client-test issue #339.

## Issues

Client test: #339. Leftovers (enhancement): #334 Level 3; #335 boss and kit mechanics beyond the ability lists; #336 Technopathy (the client's ability is in; the button's place is open); #337 places, hazards and flavour;
#338 rookie challenge (5188), achievements (category 330), medal rewards, the tailored difficulty's memory. The registry lint (#242) finds no per-id objective references in the new
scripts beyond the data's own objective ids (`adventure.objectives`, `rivals.objectives`, `medals.carriers`); the chain steps are data.

Entrance candidate (not adopted): contributed world data (michaeln23) starts the group at WorldLocation2 49019 (-3835.6, -995.7,
-6447.9; zone 4599 "Jagged Cove", world 3176), about 744 units from our start 49003 beside Herald Anku'mar's anchors. No client
table names either row as the arrival; which one is right needs the client.
