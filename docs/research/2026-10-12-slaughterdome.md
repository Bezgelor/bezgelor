# The Slaughterdome, 2026-10-12

Wave C. The last unbuilt item of the wave's exit criteria ("the housing core and the
Slaughterdome are built"). Built on the group finder (`2026-10-11-matching.md`), the
instanced maps (`2026-10-11-instances.md`), the scripting layer
(`2026-10-11-scripting.md`), public events (`2026-10-11-events-challenges.md`) and the
battleground machinery (`2026-10-12-battlegrounds.md`).

Every choice that is ours is in `docs/design/designed-values.md`, "Arenas (the
Slaughterdome)". Sources are labelled **derived** (a client table, the client's Lua or
the decompiled client says it), **reference** (the public record or a retail capture) or
**guess**.

## What the Slaughterdome is in this client

**A player-versus-player team deathmatch arena, not a PvE event.** The task started
from the idea of "waves of creatures, then a boss" in an arena instance; nothing in the
client supports it, and everything says otherwise.

| Source | What it says | Label |
|---|---|---|
| `MatchingGameMap` 2, 5, 6 (rated), 46-48 and 61-63 (open): text 291765 "(2v2) The Slaughterdome" and its 3v3 and 5v5 siblings | world 1535, game types 3-5, 39-41, 49-51 | derived |
| `MatchingGameType` of those: `matchTypeEnum` 3 (Arena, rated) or 6 (OpenArena), `teamSize` 2, 3 or 5, `matchingRulesEnum` 2 (**DeathmatchPool**), `matchingRulesData01` 4, 6 or 10, `preparationTimeMS` 30 000, `matchTimeMS` 1 800 000, levels 30-49 or 50 | a team size, a respawn pool, 30 s to prepare, 30 minutes | derived |
| Map text 291766 | "Deathmatch Pool: Each Arena team has 4 respawns. Win the match by reducing the enemy team's respawns to zero and defeating any living opponents." | derived |
| `World` 1535 | asset `Map\PvPArena`, type 3; the second arena, the Cryo-Plex, is 3022 `Map\PvPArena2`; 3027 `Map\SlaughterdomeDevSpeak` is the localisation test map | derived |
| `WorldZone` 1887 "The Slaughterdome" (parent 140, `zonePvpRulesEnum` 0 below a parent with 4) | the zone text 313866 | derived |
| `PublicEvent` 205 "Arena" (type 10 PVP_Arena), objectives 739 and 740 "Defeat the Enemy Team" for the teams 6 and 7; sub events 209, 210, 211 "Complete the Arena" (type 11) with "Prepare for Battle" and "Participate in the 2v2/3v3/5v5 Arena" | the scoreboard event and its game-size sub events; **every objective has `medalPointValue` 0**: arenas have no medals | derived |
| `WorldLocation2` 23498 and 23499 and NexusForever's world database (`map_entrance (1535, 0, 23498)`, `(1535, 1, 23499)`) | the two team starts, 100 m apart along z | derived / reference |
| NexusForever's world database `Instance/Arena/The Slaughterdome.sql` | two `PvP Forcefield Door` entities (Creature2 35295 and 35296) in event 205; about 250 spectator entities (Creature2 35330 "Spectator - PVP ARENA" and its races), all commented out | reference |
| NexusForever `TheSlaughterdomeMapScript` (world 1535, event 205), `TheSlaughterdomeEventScript`, `TheSlaughterdomeSubEventScript` (event 209), `PvpMatch` | the phases Preparation, Fight, Finished; the doors open in the Fight phase; the sub event's "Prepare for Battle" ends when the match begins; the deathmatch pool is subtracted by `UpdatePool`, which nothing calls | reference |
| `MatchTracker.lua`, `death.lua`, `ContextMenuPlayer.lua`, `MatchMaker.lua`, `PublicEventStats.lua` | the HUD of the two teams' lives (`tLivesRemaining`, event `PVPDeathmatchPoolUpdated`); the Death window offers Wake Here while the team has lives and says "No lives" with none; no "vote to disband" in a pool match; the MatchMaker window has "Open Arenas" 2v2/3v3/5v5 that a **solo player may queue for**, and "Rated Arenas" that need an arena team (a guild of type ArenaTeam); the scoreboard has an arena header and "Arena Victory/Defeat" | derived |
| Decompiled client | `ServerMatchingMatchPvpPoolUpdated` 0x5E5 is the 8 bytes the HUD reads: Team 1's and Team 2's lives | derived |
| Public record (the WildStar wiki's Arena page and a 2014 PvP guide) | 2v2/3v3/5v5; open arenas from level 30, rated seasons at 50; "each team has a limited number of respawns" and the shared pool "decreases by one each time a member respawns"; no objectives besides the fight | reference |

The task's other premises were checked too. There is no open-world entrance (no
`InstancePortal` row, no NPC, no portal in Whitevale, Illium or Thayd): the arena is
entered **only through the group finder**, as the client's MatchMaker window says. The
retail public record names the Cryo-Plex (Arena Season 2, 2015) but never the
Slaughterdome, so the name comes from the client alone. Halls of the Bloodsworn, the
Bloodsworn name in the brief, is a different thing: a battleground (`2026-10-12-battlegrounds.md`).

So the Slaughterdome belongs to the PvP framework the brief allowed for ("if the
Slaughterdome turns out to be PvP"): the group-finder matching, F4 instances, the map
script and public events, and the battleground machinery. Waves, a boss and medals do
not exist for it.

## What was built (Level 2)

```
 MatchMaker window / !matching queue 46  (open arena, solo or group)
      -> Matching.Core / Matcher.try_arena: two teams of whole requests
      -> proposal (allies and enemies in the popup) -> accepted -> Matching.Manager
      -> instance of world 1535 owned by {:match, id}, no group
      -> Match.ready: {:zone_pvp, key, {:setup, rules: :pool, pool, respawn_ms, teams, team_size}}
      -> each team teleported to its own start (WorldLocation2 23498 / 23499)
 Zone.PvpHooks (teams, temporary factions, stats, kill notices)
      + Pvp.Deathmatch (pure: pool, dead, elimination, standing)
      | respawn timer / Wake Here  -> {:pvp_respawn, ...} -> ServerMatchingMatchPvpPoolUpdated to the match
      | last of a team down, pool empty -> Matching.Manager.pvp_finished -> {:finish, ...} -> announcement, Prestige
 Scripts.TheSlaughterdome (world 1535): doors, public events 205 + 209/210/211
```

* **Matching** (`Matching.Matcher.try_arena/4`, `Rules.arena?/1`, `Rules.pvp_built?/1`
  now admits match type 6): an arena team is built from whole queue requests (solo
  players and groups) of one faction (the finder's rule), the oldest request first; the
  second team is seeded by the oldest remaining request. Both full: a match. After the
  PvP fill timeout (3 minutes) a short match starts when each side has at least half the
  team size (rounded up), the requests shared out between the sides first and the larger
  side then trimmed, so two solo players of one faction play a 1v1. The proposal records
  who is on which side (`sides`) and `Match.new` reads it. Rated arenas (match type 3,
  maps 2, 5, 6) are refused with UnableToQueue as before. `Matching.Data` carries the
  map's `pool` and `respawn_ms`.
* **The match** (`Matching.Pvp`): unchanged states (initialized 10 s, preparation 30 s,
  in progress 30 min, finished); the setup carries `rules`, `pool`, `respawn_ms`,
  `team_size`; an entering member's pool is sent by the zone right after its state
  (`{:send_pool, cid}`); the zone is told who leaves the match under way
  (`{:left, cid}`; an open arena has no deserters, `Pvp.Rules.deserter_penalty?/1`); a
  side with nobody left forfeits (existing rule), and a forfeit before the fight or in
  its first 3 minutes gives no reward (`Pvp.Rules.pays?/3`). Arena rewards:
  `Pvp.Rules.arena_rewards/1`.
* **The rules** (`Pvp.Deathmatch`, pure; `Zone.PvpHooks`): a death marks the player dead
  and, if the team has respawns, schedules the automatic respawn after `respawn_ms`
  (5 s); Wake Here (`ClientResurrectAccept`) brings the player back at once; either takes
  one respawn from the team's pool, revives the player with full health at the team's
  start (the client reloads the map, as for any teleport within an instance) and tells
  the match (`ServerMatchingMatchPvpPoolUpdated`: Team 1's then Team 2's lives); with an
  empty pool the player stays dead and the client's Death window says so. A team with
  an empty pool and nobody alive has lost: the zone tells the finder, which ends the
  match (`completed`). At the time limit the team with more respawns plus living
  players wins, a draw if level. A dead member who logs out and in is alive again.
* **The map script** (`Scripts.TheSlaughterdome`, `map: 1535`): the two forcefield
  doors (both 35296; the capture's 35295 would stay drawn shut) at the retail places stand closed and open when the fight
  begins; public event 205 ("Arena") and the sub event of the game size start with the
  match; "Prepare for Battle" is active during the preparation and done when the fight
  begins, "Participate in the Arena" is active in the fight; at the end the winner's
  "Defeat the Enemy Team" is done, both events end (the scoreboard opens) and the doors
  open. No other mechanic is in the tables.
* **Scoreboard**: the shared PvP columns (damage, healing, kills, deaths, assists,
  damage and healing received, kill streak) on event 205, as for the battlegrounds; the
  client's arena header shows damage and healing.
* **Medals**: none. All arena objectives have `medalPointValue` 0 and the client draws
  no medal for a PvP event; the score is the scoreboard and the rewards.
* **Rewards** (designed): Prestige 60 win / 40 draw / 20 loss, +3 per kill, +1 per
  assist, halved below half the match, and the battleground experience formula.
* **Exit and lockout**: no lockout; the Leave button (`ClientMatchingMatchLeave`) takes the
  player back to where it queued from; leaving under way was desertion (15 minutes out of
  the arena queue) and since 2026-12-25 costs nothing in an open arena; a finished match closes after GameFormula 656 (300 s); the dead are
  brought back where they fell when the match ends.
* **Instance data** (`priv/data/instances/the-slaughterdome.json`, kind `pvp`): starts,
  doors, eight unassigned `WorldLocation2` rows (anchors), the sizes with their pools and
  sub events, timing. Every record carries `provenance` and `basis`. `public_event_pvp.json`
  gets events 205, 209, 210, 211. The invented `arenas.json` (a map 2001 that does not
  exist, brackets and ratings from nowhere) and its `Store` accessors are removed.
* **Events and telemetry**: `Bezgelor.Events.emit(:pvp_respawn, ...)` (new, "pvp.respawn")
  with the existing `pvp.state`, `pvp.kill`, `pvp.finished`, `pvp.reward`, `pvp.deserter`;
  `[:bezgelor, :pvp, :respawn]`; logs tagged `[Pvp]` for deaths, respawns, refusals and the end.
* **Admin** (`/admin/matching`): an arena shows an "arena: N respawns each" badge and, while
  the zone runs, "respawns left: Red x, Blue y; n dead". `!matching force 46 fast <name>`
  starts a 1v1 with 2 respawns, 3 s apart.
* **Protocol**: `ServerMatchingMatchPvpPoolUpdated` is sent for the first time. Its struct
  now names the fields (`lives_team1`, `lives_team2`; the bytes are unchanged);
  oracle-tested in `pvp_packets_test.exs` and `matching_packets_test.exs`. Everything
  the arena sends goes through the headless clients' oracle in the e2e tests.
* **A fix on the way**: the dead of a battleground were brought back at their start when
  the match ended; the teleport reloads the map and the reward the finder pays a moment
  later found a dead loser in transit and was lost (found by the arena's e2e). They now
  come back where they fell.

## Tests

* `test/pvp/deathmatch_test.exs` (pure rules, one property), `test/matching/arena_test.exs`
  (real data: which maps are available, pools, the instance data, teams from the queue,
  short matches, the match setup, deserters, rewards), `test/pvp/slaughterdome_zone_test.exs`
  (a real zone with the map script: doors, events, respawn pool, Wake Here, elimination,
  members who left, the time limit; every packet checked by the client oracle),
  `test/e2e/slaughterdome_session_test.exs` (two headless clients, every packet checked by
  the oracle): **a full run** (GM-forced 1v1: teams, doors, pool messages, three kills,
  an automatic respawn, a Wake Here, elimination, scoreboard before the result, Prestige,
  Leave) and **the queue path** (client queue message, short 1v1, accept, enter, a
  deserter and the forfeit, the closed-out queue), the admin page test, the oracle tests
  for the pool message.

## Open questions (what to check in the client)

* **Does the Death window wait before offering Wake Here?** The 5 s of `matchingRulesData00`
  is read as the respawn delay by analogy. If the client forces its own timer the
  automatic respawn may be too early or too late.
* **The doors**: which belongs to which team and whether they open with the fight (NF's
  script says so); the start facing (the rows face away from the arena) and the floor
  height (the starts are 20 m above the floor the spectators stand on).
* **Prestige amounts and the time-limit winner** are designed.
* **No spectators**: the 250 captured spectator creatures are decoration the world database
  keeps commented out; not placed.

## CLIENT TEST CHECKLIST

Tester: Exile Warrior "Tester" (level 3) must be at least level 30: `!character level 35`.
A second character (or a second client) is needed; both of the same faction is fine.

1. Both: `!matching maps 6` lists the six open arena maps as available and the rated ones as
   not. Open the Group Finder window, PvP, Open Arenas: 2v2 should be selectable
   (levels 30-49). Queue as solo; the second player too. Nothing happens for 3 minutes
   (the fill timeout), then a 1v1 is offered. (Faster: `!matching force 46 fast <name>`.)
2. Accept. Both are taken to "The Slaughterdome": the match HUD shows the preparation
   countdown (30 s) and **"2 : 2"** (or "4 : 4" for a normal start) as each team's respawns.
3. During the preparation you cannot hurt the other player and the forcefield doors stand in
   front of the starts; when the fight starts they open (check they actually let you out).
4. Fight. When one of you dies the Death window shows Wake Here; wait without pressing it:
   after about 5 s you should be brought back at your start and your team's number goes down
   by one on both screens. Die again and press Wake Here: immediate.
5. Die with no respawns left: the window says "No respawns left" and no button works; when
   your team's last player is down the other side wins: the scoreboard opens, then the
   Arena Victory/Defeat banner. Prestige (60 + 3 per kill for the winner, 20 for the loser)
   shows in the currencies.
6. Leave with the Leave button: you return to where you queued from. Leaving during a match
   does the same, and you can queue again at once.
7. Admin: `/admin/matching` shows the match with its respawn pool.

## Left over (GitHub issues)

The client-test issue is #191. Left over: the Cryo-Plex, the second arena (#186); rated
arenas with arena teams, ratings and seasons (#187, with #123); the spectators and the
floor anchors (#188); the PvP inactivity alert (#189); the values to confirm in the
client and a reconnecting dead member (#190, with #126).
