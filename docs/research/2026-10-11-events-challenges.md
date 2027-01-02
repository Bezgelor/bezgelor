# Public events and challenges (Wave B), 2026-10-11

Open-world public events (a NexusForever port, extended to the open world)
and challenges (designed from the client: NexusForever has none), built on
the zone scripting layer (F3, `docs/research/2026-10-11-scripting.md`).

## Evidence

| Source | What it gave |
|---|---|
| NF `Game/PublicEvent/*` (14 files) | Teams, objectives (initial flag, failure timers, dynamic max), phases, votes (default choice, tally, end), stats by mask (`StatToBitDictionary`), `Finish` with per-member End, the manager per map. NF only runs instanced events, started by scripts; nothing feeds objectives from kills. |
| NF bug | `PublicEventTeam.UpdateObjective(type, objectId)` skips an objective only when `type != t && objectId != id`, so any objective of the type, or with the id, advances. Fixed here (both must match). |
| NF network models | Names for the 26 messages; several widths are wrong (ServerPublicEventStart RewardType 64 bits, LocationUpdate ObjectId 14 bits, ObjectiveNotificationMode 15 bits, TriggerUiUpdates 14 bits, MapTrackedUnitUpdate objective 14 bits, BombStatus and UnitAdd missing their first field); the objective status fields are off by one (see below). |
| Client layouts (`docs/community/protocol/families/public-events.md`, `quests-story.md`) | Every message's bit layout. All 26 public event and 4 challenge server messages oracle-tested (`apps/bezgelor_protocol/test/client_oracle/public_event_packets_test.exs`, `challenge_packets_test.exs`). |
| Client decompile (handlers, RVAs + 0x140000000) | Objective status (objective ApplyStatus, vtable slot 0x1b0): F0 status, **F1 the count** (`GetCount`; checklist bitmask for types 4 and 18; owning team for 23/30), F2 dynamic max, F3 a 0..1 ratio, F4 unknown (reset to 3). Objective flags: 0x80 percent bar, 0x4000 force percent, 0x200 hidden, 0x800 hidden while busy, 0x400 minimap, 0x10000 minimap edge; type flag 0x02 = health bar for unit types (Count = HP, DynamicMax = max HP). `GetTotalTime` = table FailureTimeMs; countdown = FailureTimeMs - elapsed. ObjectiveStart shows a message only when the objective has a start text. Unknown event ids are dropped. Challenges: ServerChallengeUpdate handler 0x48ded0 (the `*Dt` fields are ms remaining; one active slot per type; the server's tier goals override the table), Result handler 0x48e2b0 (jump table, results 0-17), ClientChallengeChoice pack 0x8a210 (Activate 1, Abandon 2, AcceptShared 14, RejectShared 15). |
| Lua UI | PublicEventTracker (shows `GetActiveEvents()` that are active; objectives drawn when Active and not hidden; health bar, percent, "x/y", TimedWin timer), PublicEventStats (world events get no automatic window: the completed tracker row opens the scoreboard if there are participant stats), PublicEventVote (one Tally per vote, the winner shown 5 s). Challenges: ChallengeDisplay (timer bar, medals, retry/close), ChallengeLog (by zone, Ready/Cooldown filters), ChallengeTracker. No reward wheel in this client: rewards are reward-track points (GameFormula 1268: 100 per tier). |
| Tables | PublicEvent 642, PublicEventObjective 3,703, Team 13, Vote 64, Depot 36, CustomStat 24, Bomb 6, Gather 4, VirtualItemDepot 11, VirtualItem 1,046 (extracted to `apps/bezgelor_data/priv/data/public_event*.json`, replacing the invented `public_events.json`, `event_loot_tables.json`, `event_spawn_points.json`); Challenge 643, ChallengeTier 1,684. Achievement types 57 (medals: objectId = event, alt = tier), 86 (gold challenges), 121 (bronze-or-better checklists of challenge ids). |
| Spawn data (NF world database) | The boss units of the starting-world events are static spawns (Dominion Ultrabot 12526, Firestorm Tank 27575, Exile Warbot 25992, Megatech Warbot 31792, Stalagmight 18628, Draken Pikes 9993/10041). Event units with no spawn data are spawned by the event (labelled guesses). Hidden-cave events have no spawns at all. |

## Architecture

```
 zone events (kill, damage, activate, interact, cast, zone change, death,
 enter/leave, ClientPublicEventVote/RequestScoreboard, ClientChallengeChoice)
        │ one line each in Zone.Instance
        ▼
 Zone.ActivityHooks ──► Zone.PublicEvents ──► PublicEvent (pure: objectives,
        │              (per zone: definitions,  members, stats, votes, tiers)
        │               running events, history)    │ out: packets, spawns,
        │                    ▲                      │ rewards, transitions
        │                    └── ScriptHooks.public_event_transitions (script hooks)
        │                        ScriptHooks {:public_event, ...} actions ──┘
        └────────────► Zone.PlayerChallenges ──► Challenge (pure: unlock, tiers,
                       (per player in the zone)   timers, area, cooldown, share)
 the activity tick (:activity_tick, 1 s) drives both
```

* `BezgelorData.PublicEvents` builds templates (event + objectives + teams +
  custom stats) from the tables, cached in persistent_term.
* `BezgelorWorld.PublicEvent.Definitions` reads
  `apps/bezgelor_data/priv/data/public_event_definitions.json`: how each
  open-world event is driven (start kind, anchor, radius, units, spawns,
  sequence, credit, cooldown). Each entry is labelled with its basis.
* `BezgelorWorld.PublicEvent` is pure; `Zone.PublicEvents` carries out its
  output: packets (a broadcast encoded once), unit spawns through
  `ScriptHooks.spawn_unit/5`, rewards through the zone's effect function
  (`PlayerQuests.reward/2`: XP, credits, items), achievements
  (`Progress.publish(cid, {:public_event, id, tier})`), script hooks, and the
  history (`BezgelorDb.PublicEvents`, written by a Task off the zone process).
* The scripting layer's `{:public_event, :start | :advance | :activate |
  :phase | :vote | :complete, ...}` actions now drive the real events; the old
  record in `Zone.Scripts` is gone (`Instance.scripts(zone, :public_events)`
  returns the same summary shape). `WorldBoss` activates the countdown and
  kill objectives, so Kraggar (169) shows in the tracker.
* `BezgelorWorld.Challenge` is pure; `Zone.PlayerChallenges` keeps one per
  player in the zone, loads `character_challenges` at entry and writes
  changes off the zone process.
* Persistence: `public_event_runs`, `public_event_participations`,
  `character_challenges` (migration `20261011210000`, reversible).
* Logging `[PublicEvent]`, `[Challenge]`; telemetry `[:bezgelor,
  :public_event, :started | :joined | :left | :objective | :finished]`,
  `[:bezgelor, :challenge, :activated | :completed | :failed | :unlocked]`.
* Performance: the tick does nothing for zones without definitions or active
  challenges; the unit scan stops once an event has its units; packets to
  members are encoded once.
* Reliability: leaving the zone (logout, teleport) leaves every event
  (ServerPublicEventLeave, Logout) and ends active challenges without a
  cooldown; deaths count in the stats; events nobody is in end quietly after
  3 minutes and remove their spawned units; history writes can't stall or
  crash the zone.

## Public events: what runs

How events start (designed; NF starts them from scripts only):

* **proximity** - a player comes within the event's radius of its anchor while
  its static units are alive (a boss standing in its camp); it can start
  again after its cooldown, once the boss has respawned;
* **timer** - every interval (+ jitter) while players are in the world;
* **zone** - a player enters the event's zone;
* **script** - world bosses (WorldBoss), GM `!event start`, the portal.

Members are the players inside the radius (ServerPublicEventStart on joining,
ServerPublicEventLeave LeftArea beyond 1.25 x the radius). Hitting an event
unit joins from anywhere. Objectives progress from kills (TargetGroup kill
objectives match the creature's groups as quest objectives do; event-unit
objectives match the event's units), activations (ActivateTargetGroup),
interactions (TalkTo, depots), presence (ParticipantsInTriggerVolume) and
timers (TimedWin succeeds when its time runs out; other timed objectives
fail). An objective flagged 0x10 completes the event; a Main objective
failing fails it. At the end each member gets ServerPublicEventEnd with its
stats, every member's stats and the objectives, and on success a reward by
its medal tier (contribution: objective credits, unit kills, share of unit
health dealt; thresholds 25/50/100): XP and credits as a quest of difficulty
2-5 at the player's level, gear from the loot framework at silver and gold.

| World | Event | Start | Status |
|---|---|---|---|
| Northern Wilds 426 | 154 Dominion Ultrabot (Camp Icefury) | proximity | built: unit 12526 |
| Everstar Grove 990 | 252 Firestorm's Fury (Fort Firestorm) | proximity | built: unit 27575 (its objective is flagged hidden 0x200: the tracker may show only the title) |
| Levian Bay 1387 | 163 The Iron Sentry | proximity | built: unit 25992 |
| Crimson Isle 870 | 142 The Last Resistance (Megatech Station) | proximity | built: 5 Contractors (90 s), 8 Mercs (120 s), then the Warbot (120 s); contractors and mercs are spawned (guess) |
| Algoroc 51 | 169 Kraggar the Earth-Render | script (WorldBoss) | wired: countdown 507, kill 506, End and rewards |
| Algoroc 51 | 49 Pikefall Expedition | proximity | partial: Stumpkins (218) and Canimids (60) spawned, Stalagmight (61) completes; supply depots (59) and drills not built |
| Deradune 22 | 147 Marauders have Landed! | timer 20-30 min | built: 30 s warning, then 8 Redmoon Marauders (guess) |
| Deradune 22 | 96 Bloodfire Blood Ritual | proximity | built: activating Draken Pikes counts (if the pikes take ClientActivateUnit: open question) |
| Deradune 22 | 100 Bloodfire Arena | proximity | built: 10-minute TimedWin and 20 Exterminate waves of Stonetusks (wave sizes guessed) |
| Ellevar 22 | 437 Crushing Waves! | timer 30-40 min | built: the Tidal Lord spawned, health bar |
| Celestion 51 | 221 A Ravenous Rescue | proximity | built: ten minutes, nine waves through three gates, eight citizens to keep alive (waves guessed); without the gates that players repair |
| Celestion 51 | 240 Regroup | - | not built: no data |
| Deradune 22 | 577 Fights of Passage (the event of quest 5420) | proximity | built: 60 s preparation, the warpig, then the three spirits one after another |
| Algoroc / Deradune / Ellevar | 242 Kain's Arrival (sub-event of a quest), 245 Security Avatar, 520, 238, 442 Pell Water Totem, 201 Battle for Sterling Lake | - | not built: quest-driven or scripted steps with no data; GM `!event start` shows them, objectives advance by `!event advance` |
| caves | 262-264, 545-550, 569 hidden caves | - | not built: no spawns inside the caves |
| other world bosses | 150, 177, 590, 593, ... | - | the WorldBoss script runs any boss with a `script` block in world-bosses.json; only Kraggar has one |

Votes (`{:public_event, :vote, id, {vote_id, default}}` from a script) follow
NF: DetailedVoteInitiate, one Tally per vote, VoteEnd with the most chosen
option or the default; ClientPublicEventVote is handled.
ClientPublicEventRequestScoreboard answers ServerPublicEventStatsUpdate (NF
has no handler).

## Challenges: what runs

* **Unlock** on entering the challenge's area (`worldZoneIdRestriction`, else
  its zone; e.g. entering Northern Wilds unlocks Rootbrute Slayer):
  ServerChallengeUpdate + Result Unlock ("Unlocked!"). Every unlocked
  challenge is sent at world entry.
* **Start** from the log or tracker (ClientChallengeChoice Activate): refused
  on cooldown (Result 11), outside the area or away from the start location
  (Result 7); a challenge of the same type is abandoned first (Result 10).
  Combat challenges flagged 0x20 start on a qualifying kill.
* **Progress** by type: Combat - kills of the TargetGroup target; Ability -
  casts of the target spell; General - a spell/TargetGroup target, or with
  target 0 reaching the indicator location (races, vistas); Item/Collect -
  kills of the reward-pane creatures; ChecklistActivate - activations.
* **Tiers**: ChallengeTier counts (bronze, silver, gold); TierAchieved for
  each, Completed (with the tiers) at the last; time-tiered challenges
  (flag 0x08) give tiers by the time left. 5-minute timer; the timer running
  out completes with the tiers reached or fails; 10 s out of the area fails;
  30-minute cooldown (NF capture notes).
* **Rewards**: XP and credits as a quest of difficulty 2-4 by tier, gear from
  the loot framework at silver and gold, reward points recorded (100 per
  tier; reward tracks aren't built, so the client isn't told yet).
* **Sharing**: on activation, group members nearby get ServerChallengeShared;
  AcceptShared starts it for them, unanswered offers time out (30 s).
* Achievements: type 121 (bronze or better per zone), type 86 (first gold).

## Admin surface

`/admin/events` (Server > Public Events; view `server.view_logs`, actions
`events.manage`, audited as `public_events.start`, `public_events.stop`,
`public_events.advance`, `challenges.clear_cooldown`):

* running events per zone instance: members, contributions, every objective
  with its progress, **Advance** per objective, **End** as success, failure
  or reset;
* the events each zone defines (start kind, cooldown, next timer) with
  **Start**;
* the history (finished runs) and per-event totals;
* challenge totals across characters and **Clear cooldown** for a character.

Characters (admin and the player's own page): an **Events & Challenges** tab
with medal counts, recent events and challenges (completions, best tier,
points, cooldown). LiveView tests:
`apps/bezgelor_portal/test/bezgelor_portal_web/live/admin/events_live_test.exs`.

GM: `!event list | start <id> | stop <id> [success|failure|reset] | advance
<id> <objective> [n] | activate <id> <objective>`, `!challenge list | unlock
<id> | start <id> | abandon <id> | cooldown <id> | advance <id> [n]`.

## Tests

* Oracle: every server message whole and cut short, with value checks where
  the struct shows them (`client_oracle/public_event_packets_test.exs`,
  `challenge_packets_test.exs`); readers for the three client messages
  (`packets/world/public_event_challenge_readers_test.exs`).
* Unit: `test/bezgelor_world/public_event/public_event_test.exs` (templates,
  boss event, rewards by contribution, leave, health bar, sequence and
  failure, timed wins, bonus, activation credit, votes, tiers, synthetic
  events) and `challenge_test.exs` (table data, group resolution, unlock,
  tiers to gold, timer, area, refusals, auto-start, time tiers, sharing,
  login).
* Zone (ScriptCase): `public_event_zone_test.exs` (proximity start, tracker,
  kill, End, reward, cooldown; leave; GM ops; sequence spawns; vote and
  scoreboard; challenges to gold; ClientChallengeChoice) and Kraggar's
  tracker in `script/kraggar_test.exs`.
* End to end: `test/e2e/event_session_test.exs` (Northern Wilds: the Ultrabot
  event joined, killed, ended with a reward; challenges unlocked on entry,
  started from the client, bronze, silver, gold with the reward).

## Open questions (need the client)

1. Does the tracker show the Ultrabot event when you reach Camp Icefury, with
   "Defeat the Dominion Ultrabot" and no count, and a green "completed" row
   after the kill? Does clicking the row open a scoreboard with your stats?
2. RewardType Individual (1) and thresholds 25/50/100: does the End show a
   medal? Is "No Medal" shown when contribution is below 25?
3. Firestorm's Fury's only objective has flag 0x200 (hidden): what does the
   tracker show?
4. Health bars (Crushing Waves): does the bar follow the Tidal Lord's health?
5. Do Draken Pikes in Bloodfire Village accept a right-click (activation) so
   the Blood Ritual counts?
6. Challenges: does the "Unlocked!" popup appear on entering Northern Wilds
   for Rootbrute Slayer only (not a flood)? Does the challenge display show
   the 5-minute timer, count and medals; Retry and Close work? Does the
   tracker show the active challenge?
7. ExpReason 17 for event and challenge experience: is the floater labelled
   as a public event reward?

## Client test checklist

Tester: Exile Warrior level 3 in Northern Wilds (GM commands on).

**A. Dominion Ultrabot (Northern Wilds)**
1. `!teleport coordinates 4392 -699 -5135 426` (Camp Icefury, next to the
   Ultrabot). Expected: within a second or two the public event tracker
   shows "Dominion Ultrabot" with "Defeat the Dominion Ultrabot in Camp
   Icefury". (`!event list` shows it running.)
2. Kill it (it's an elite: `!character level 10` first, or target it and
   `!script damage 100`). Expected: the objective completes, the event shows
   as completed (green), experience and credits arrive; with most of the
   damage done by you, a gold medal in the summary. Click the completed row:
   a scoreboard with your stats.
3. Walk 100+ units away while an event runs (or `!event start 154` then
   leave): the event leaves the tracker.
4. `!event start 154` again right away: "already active" or it waits for the
   Ultrabot to respawn.

**B. Other starting-world events** (teleport, then watch the tracker)
* Crimson Isle, The Last Resistance: `!teleport coordinates -7962 -941 -1345 870`.
  Five Megatech Contractors appear (90 s), then eight Mercs (120 s), then the
  Warbot (120 s). Let a timer run out: the event fails (red).
* Levian Bay, The Iron Sentry: `!teleport coordinates -2434 -972 -4911 1387`.
* Everstar Grove, Firestorm's Fury: `!teleport coordinates 620 -948 -3428 990`.
* Deradune, Bloodfire Arena: `!teleport coordinates -5762 -997 -481 22`
  (a 10-minute timer and waves of Stonetusks).
* Deradune, Marauders have Landed!: `!teleport coordinates -4304 -932 -1431 22`,
  `!event start 147`: a 30 s warning, then eight marauders.
* Ellevar, Crushing Waves!: `!teleport coordinates -1358 -748 -3425 22`,
  `!event start 437`: the Tidal Lord with a health bar in the tracker.
* Algoroc, Kraggar: as in the scripting checklist (`!character level 50`,
  `!teleport coordinates 3545 -928 -3314 51`, `!script signal summon`): the
  tracker shows the event with its countdown, then "Defeat Kraggar"; the kill
  ends it with a medal.

**C. Challenges (Northern Wilds)**
1. Log in (or teleport into Northern Wilds). Expected: "Challenge Unlocked:
   Rootbrute Slayer" once. Open the Challenge log (it lists it under Northern
   Wilds).
2. `!teleport coordinates 4495 -746 -5486 426` (Rootbrute Grimspores) and kill
   one. Expected: the challenge starts by itself (5:00 timer); five kills
   complete it with a bronze medal and a reward; the log then shows a
   30-minute cooldown.
3. Start it again from the log during the cooldown: "Cooldown currently
   active". `!challenge cooldown 105` clears it; Start works; Close (abandon)
   ends it.
4. Three tiers: `!challenge unlock 77`, `!challenge start 77`, then
   `!challenge advance 77 3`, `3`, `2`: bronze, silver, then gold with
   "Complete!".
5. Leave the area of an active challenge (start 105, teleport out of Northern
   Wilds... a teleport ends it; instead walk out of the zone if you can): a
   "will fail in 10 s" warning, failing if you stay out.

**D. Portal**
1. `/admin/events`: your zone's events (Start, Advance, End buttons), the
   history after an event, challenge totals; Clear cooldown for your
   character and challenge 105.
2. Your character page, Events & Challenges tab: medals, the events and the
   challenges.
