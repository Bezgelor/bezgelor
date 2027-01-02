# Progression: achievements, titles and reputation (2026-10-11)

Wave A. Built together because they share one event feed
(`BezgelorWorld.Progress`). Replaces the invented achievement handler
(`AchievementHandler`, `ServerAchievementEarned`, the PubSub wiring, a wrong
points table) and the dropped title and reputation tables with
NexusForever-faithful ones.

## 1. What a player gets

| | |
|---|---|
| Achievements | Progress and completion for the 16 criteria types that systems on main can drive (1,068 of 4,943 player achievements). ServerAchievementInit at login, ServerAchievementUpdate on progress. Points (10 / 25 / 50). Title rewards. |
| Titles | The list at login (ServerTitles), grants from achievements, paths and the TitleGrant spell effect (ServerTitleUpdate: the client shows "You have earned the title ..."), choosing one (ClientTitleSet -> ServerTitleSet to the zone), the title on the player entity, timed titles. |
| Reputation | Standing per Faction2 (the client's level ladder), gains from quests and kills (ServerReputationUpdate deltas), the list in ServerPlayerCreate at login. |
| Admin | Achievements, Titles and Reputation tabs on the character page (search, grant, revoke, set, audit log, realm-first board); the player's own page shows them read-only. GM chat commands. |

Not possible, because the client has no message for it: **tracking or claiming
an achievement.** The Achievements addon "sends no client messages" and the
only client message in the family is `ClientSteamAchievements` (0x0823, a Steam
blob). Achievements are complete the moment the server says so; there is
nothing to claim.

## 2. Evidence

### NexusForever (NF)

`Game/Achievement/*` (`BaseAchievementManager`, `Achievement`, `AchievementInfo`),
`Game/Entity/TitleManager` + `Title` + `ClientTitleSetHandler` +
`HandleEffectTitleGrant`, `Game/Reputation/*` (a skeleton: `ReputationManager`,
`FactionNode`, `FactionLevel`; reputation only changes through a GM command).

NF names five achievement criteria types (1 KillCreatureEntry, 2
KillCreatureGroup, 3 QuestComplete, 53 MapComplete, 80 ItemConsume) and
checks only three of them anywhere. It stores `Data0`, `Data1` and
`DateCompleted`, completes a counter at `Data0 == Value` and a checklist when
every row's bit is set, and gives 10 / 25 / 50 points.

### The client (decompiled; `$XDG_DATA_HOME/bezgelor/re/ghidra`)

* **ServerReputationUpdate (handler at 0x1403cae70): `Value` is a delta.** The
  client adds it to the total it holds (the PlayerCreate list gives the
  starting totals), ignores the update for the player's own base faction, for
  a delta of 0, and for a Faction2 with flag bit 0 set or no name, then shows
  the chat line and floater, raises `ReputationLevel` when a level boundary
  is crossed (and `ReputationBoundryWarning` shortly before the next level) and
  `ReputationChanged` for the window.
* **The level function (0x1407a2a00)** with its constants read from the
  executable: Beloved at 32,000, Esteemed 16,000, Popular 8,000, Accepted
  4,000, Liked 2,000, Neutral between -2,000 and 2,000, then Wary, Disliked,
  Shunned, Hated and Reviled at -2,000, -4,000, -8,000, -16,000 and -32,000.
  NF has the positive half; its negative half is one level off.
* **ServerTitleUpdate (0x1403ca390)** adds the title to the client's list itself
  (with its CharacterTitle `lifeTimeSeconds`), or marks it revoked, then fires
  PlayerTitleUpdate and `AlertTitle` with text 95656 "You have earned the title
  %s." (95657 "already earned", 97219 "lost").
* **ServerTitleSet** -> `PlayerTitleChange` for the player's own unit,
  `UnitTitleChanged` for others. **ServerTitles** replaces the whole list.
* **ServerAchievementUpdate (0x140611f20)** hands each entry to the
  achievement cache, then fires `AchievementUpdated` (or
  `ProfessionAchievementUpdated`); completion events come from the cache. A set
  `Deleted` bit forgets the entries.
* **ClientTitleSet** packs 14 bits (0x14007a610).

### The UI (docs/community/lua-api)

* Achievements addon: reads `AchievementsLib` (category tree, per-category
  lists, recent 10, points) and `Achievement` (IsComplete, GetNumCompleted /
  GetNumNeeded, checklist items, rewards: **only `strTitle` is shown**).
  Events `AchievementUpdated`, `AchievementGranted`. Sends nothing. Tier
  chains (`achievementIdParentTier`) are walked by the client.
* Reputation addon: `GameLib.GetReputationInfo()` (name, parent, order,
  level, current, label) and `GetReputationLevels()` (min, max, name), updated
  on `ReputationChanged`. A header is a Faction2 with flag bit 1.
* Character window titles: `CharacterTitle.GetAvailableTitles`, `SetTitle`
  (`nil` clears).

### The client tables (`tools/tbl_extractor`)

`Achievement` (4,943 rows, 83 types), `AchievementChecklist` (6,568),
`AchievementCategory`, `CharacterTitle` (427), `CharacterTitleCategory` (20),
`Faction2` (1,189), `Faction2Relationship` (1,964), `Quest2` (the
`faction2IdRewardReputation00/01` and `rewardReputationOverride00/01` columns),
`Quest2Reward` (228 type-2 rows), `Quest2Difficulty.repRewardMultiplier`,
`XpPerLevel.baseRepRewardPerLevel`, `PathReward.characterTitleId` (49),
`TargetGroup`, `Prerequisite`. `TradeskillAchievementReward` gives schematics
and talent points (no faction or item rewards: its `faction2Id` is 0 in all 761
rows). Achievement.tbl has **no item rewards** at all: titles and points are
the whole reward.

## 3. Protocol

| Message | Dir | Where | Oracle |
|---|---|---|---|
| ServerAchievementInit 0x00AE | S->C | login (world entry), from the tracker | yes |
| ServerAchievementUpdate 0x00AF | S->C | progress, completion, deletion | yes (+ field order) |
| ServerRealmFirstAchievement 0x075F | S->C | first completion of a "Realm First" | yes |
| ServerTitles 0x018B | S->C | map entry, after ServerPlayerCreate (NF order) | yes |
| ServerTitleUpdate 0x018A | S->C | grant, already owned, revoke, expiry | yes |
| ServerTitleSet 0x0189 | S->C zone | new active title | yes |
| ClientTitleSet 0x078E | C->S | `TitleHandler` | reader test of the pack layout |
| ServerReputationUpdate 0x01A5 | S->C | a gain or loss | yes |
| ServerPlayerCreate 0x025E | S->C | now carries the reputation list | yes |
| ServerEntityCreate 0x0262 | S->C | `title` is the stored active title | (existing tests) |

Deleted: `ServerAchievementEarned` (no such client message). The old
`ServerAchievementUpdate` (two uint32s) was wrong.
Not used: `ServerReputationOverrideAdd/Remove` (per-unit overrides, a later
feature) and the Steam message.

## 4. Achievement criteria

### How an achievement advances

An achievement has an `achievementTypeId` that no client table explains, an
`objectId` / `objectIdAlt` / `value`, and optional AchievementChecklist rows.
Three **styles** cover what the data does:

* **count**: `Data0` counts events matching `objectId` (0 = any), completes at
  `value`;
* **checklist**: each row is a bit (`Data0` for bits < 32, `Data1` above) set
  when an event matches the row's `objectId` (and `objectIdAlt`); complete when
  every row is set, or `value` of them when `value` is 2 to rows-1 ("find and
  complete 15 quests", 27 rows);
* **reach**: `Data0` follows a level the event reports (character level, path
  level, titles owned).

Achievement-level prerequisites (almost all are the faction filter: 18 =
Dominion, 19 = Exile) and the checklist row's own must hold for an event to
count. Guild achievements (flag 4) are not tracked.

### Survey of the 83 types

16 implemented, 67 not reachable yet. Totals are of all 4,943 rows; 1,068
player achievements are in implemented types.

| type | achievements | status |
| 1 | 98 | implemented: kill_creature (count) |
| 2 | 426 | implemented: kill_group (count) |
| 3 | 10 | guild: guild quest completions (guild achievements are a separate tree) |
| 5 | 135 | implemented: kill_creature (checklist) |
| 6 | 436 | implemented: quest (checklist) |
| 7 | 233 | tradeskill: schematics plus quests (mixed checklist: ids are ambiguous) |
| 8 | 7 | implemented: zone (checklist) |
| 9 | 88 | implemented (2026-12-05): item_acquired (checklist; 86 of the 88 have rows that are all Item2 ids) |
| 12 | 842 | script: scripted counters and events (842 achievements): objectId is a script id |
| 13 | 19 | script: scripted collections: checklist rows have no resolvable ids |
| 14 | 2 | script: used an item during an event |
| 15 | 29 | script: interacted with a scripted object (datacubes, lockboxes) |
| 16 | 21 | script: lore journals (checklist of datacube ids) |
| 22 | 1 | script: lit lanterns at night |
| 26 | 5 | implemented: casts of a spell (count) |
| 33 | 44 | tradeskill: salvaged items |
| 35 | 797 | tradeskill: crafted items (797 achievements) |
| 37 | 45 | tradeskill: reached a tradeskill tier |
| 38 | 19 | script: pre-order and edition unlocks (entitlements) |
| 40 | 215 | tradeskill: crafted every piece of a set |
| 42 | 26 | implemented: reputation (count) |
| 44 | 161 | tradeskill: learned schematics (mixed checklist) |
| 45 | 23 | implemented: quest (checklist) |
| 46 | 3 | items: items collected and turned in to a quest giver (objectId = item) |
| 53 | 22 | map: MapComplete: zone map reveal (no map exploration yet) |
| 54 | 21 | implemented: level (reach) |
| 55 | 2 | pvp: rated arena seasons |
| 56 | 3 | implemented: title_count (reach) |
| 57 | 124 | instances: medals in dungeons and public events |
| 61 | 70 | pvp: kill streaks |
| 62 | 12 | implemented: path_mission (count) |
| 63 | 47 | script: path mission sub-types and helped-NPC events |
| 64 | 4 | implemented: path_level (reach) |
| 65 | 27 | script: found a hidden spot / jumped a waterfall (trigger volumes) |
| 66 | 12 | script: Soldier disguise gun |
| 67 | 3 | guild: guild reputations |
| 68 | 5 | script: burned corpses, fed jabbits (event counters) |
| 72 | 7 | guild: guild challenges |
| 73 | 4 | misc: access to a raid |
| 75 | 5 | implemented: currency (count) |
| 76 | 73 | tradeskill: crafting counts |
| 77 | 33 | tradeskill: salvage counts |
| 79 | 37 | script: no description; objectId is a script id |
| 80 | 129 | items: ItemConsume: no consumable use yet |
| 82 | 18 | script: found a Secret Stash (interaction) |
| 83 | 4 | misc: settler structures |
| 85 | 1 | challenges: challenges in a zone |
| 86 | 3 | challenges: gold challenges |
| 87 | 16 | pvp: player kills |
| 88 | 150 | pvp: control point kills |
| 89 | 4 | guild: guild influence |
| 92 | 3 | guild: guild path levels |
| 94 | 20 | pvp: personal arena rating |
| 96 | 120 | pvp: battleground match statistics |
| 97 | 3 | pvp: duels fought (`duel.finished` does not feed the counter yet) |
| 98 | 3 | pvp: duels won |
| 101 | 2 | implemented: taxi (checklist) |
| 102 | 16 | pvp: team arena rating |
| 103 | 24 | guild: guild class levels |
| 104 | 12 | implemented: emote (checklist) |
| 105 | 10 | guild: guild critical hits |
| 106 | 2 | guild: joined a guild or circle |
| 107 | 1 | implemented: group_joined (count) |
| 108 | 1 | social: added a friend (friends are not on main yet) |
| 109 | 1 | implemented (2026-12-26): housing_neighbour (count) |
| 111 | 4 | implemented (2026-12-26): housing_plugs (reach; the different plugs placed; 4802 is withdrawn) |
| 112 | 4 | implemented (2026-12-26): housing_visitors (reach) |
| 113 | 4 | implemented (2026-12-26): housing_decor_bought (count) |
| 114 | 2 | implemented (2026-12-26): house_type (count; objectId = HousingPlotType) |
| 116 | 86 | instances: realm firsts (dungeon and raid kills) |
| 118 | 1 | misc: two-step verification |
| 121 | 24 | challenges: bronze or better per zone |
| 129 | 3 | contracts: reward tracks |
| 130 | 2 | contracts: contracts by level |
| 131 | 2 | contracts: contracts by kind |
| 133 | 7 | contracts: contracts |
| 137 | 20 | implemented: account currency (total) |
| 140 | 1 | implemented (2026-12-26): plug_kit (checklist of HousingPlugItem ids) |
| 141 | 10 | items: costume sets owned |
| 143 | 22 | instances: boss kills in later content |
| 152 | 3 | misc: primal essences collected |
| 156 | 3 | misc: primal matrix spending |
| 157 | 6 | instances: unlock tiers |

The implemented types and what they listen to:

| Type(s) | Event published | By |
|---|---|---|
| 1, 2, 5 | `{:kill, creature_id, faction}` | the zone's kill credit (`credit_kill`); type 2 resolves TargetGroups (creature ids, races, factions, groups of groups) in `Progress.Targets` |
| 6, 45 | `{:quest_complete, quest_id}` | `PlayerQuests` on Completed |
| 8 | `{:zone_entered, zone_ids, world_id}` | `PlayerQuests.zone_entered` (with the zone's parents) |
| 54 | `{:level, level}` | `PlayerQuests.levels_gained`, and once at tracker start so a character past a level gets it |
| 42 | `{:reputation_level, faction, level}` | the tracker, after any reputation change |
| 56 | `{:title_count, n}` | the tracker, after any title change |
| 62, 64 | `{:path_mission_completed, path}`, `{:path_level, path, level}` | `PlayerPaths` |
| 75 | `{:currency, type, amount}` | loot (`give_loot`) and quest rewards (`PlayerQuests`) |
| 137 | `{:account_currency, type, collected}` | any gain of an account currency, and the login (`Progress.AccountCurrency`) |
| 101 | `{:taxi_node, id}` | `TaxiHandler.purchase` (origin and destination) |
| 107 | `{:group_joined}` | `Group.Manager` (a new member) |
| 104 | `{:emote, creature_id, emote_id}` | `EmoteHandler` (an emote aimed at a creature) |

### Points and rewards

Points: 10 / 25 / 50 for `achievementPointEnum` 1 / 2 / 3 (NF; the old code's
5 / 10 / 25 was invented). The client sums points itself from the completed
achievements; the server's total is for the portal and logs.
Reward: `characterTitleId` (228 achievements, 194 titles). Nothing else exists.

## 5. Titles

Port of `TitleManager`: rows (title, time remaining, revoked), the active
title in `characters.title`. Grants: achievements (`characterTitleId`), path
level rewards (`PathReward.characterTitleId`, now wired), the `TitleGrant`
spell effect (type 0x42, `dataBits00`), GM and portal. Quests grant titles
through the achievements the data links them to (for example "Becoming the
Puzzle Master": quest 6167 -> achievement 1720 -> title 71); Quest2 and
Quest2Reward have no title column. Timed titles (11 in the table, all test or
event) count down once a minute while online and are revoked at 0, which also
clears the active title if it was that one. The active title is shown to the
zone through `Zone.Instance.title_changed/3` (ServerTitleSet to everyone, kept
in the player's character record for later arrivals) and in
`ServerEntityCreate` at login.

## 6. Reputation

* Faction2 is a tree. Flag bit 0: not tracked (the client ignores it), bit 1: a
  header, bit 2: a tab (The Exiles 903, The Dominion 914, Unaligned 984,
  Tradeskills 796, ...). "Window factions" are tracked, non-header factions
  under a tab (the Algoroc Accord 260 under Settlements 974 under The Exiles).
* **Quests:** the `faction2IdRewardReputation0N` columns of 2,265 quests (the
  override or `Quest2Difficulty.repRewardMultiplier x
  XpPerLevel.baseRepRewardPerLevel`) plus the 228 Quest2Reward type-2 rows.
  Example: "Tree Hugger" (4949, difficulty 2, level 6): 188 with the Algoroc
  Accord.
* **Kills:** a creature of faction C gives +5 reputation with each window
  faction F that a Faction2Relationship row says C treats as an enemy (level
  Reviled or Hated), unless the player's base faction is at odds with F, up to
  4,000. For example Deadstar Marauders -> the Algoroc Accord. Designed; see
  designed-values.md. Nothing takes reputation away.
* Persistence: `character_reputations` (faction, amount). The list is in
  ServerPlayerCreate at every map entry.
* Not done: reputation does not yet change dispositions or vendor access
  (`BezgelorWorld.Faction` ignores it), and the quest reputation prerequisites
  of Quest2 (`factionIdPreq*`) are not checked.

## 7. Architecture

```
zone / quests / paths / loot / taxi / groups / emotes
        | Progress.publish(character_id, event)      (a message, never a call)
        v
Progress.Tracker  (one per online character, DynamicSupervisor, Registry)
        | Progress.Engine.handle/3   (pure: state + event -> state + effects)
        v
Progress.Effects  -> Store (write-through) | packets to the connection |
                     Zone.Instance.title_changed | logs | telemetry
```

* The zone never waits: `publish/2` is a Registry lookup and a `send`. With no
  tracker (logged out, a test) the event is dropped and counted
  (`[:bezgelor, :progress, :dropped]`).
* The tracker is not linked to the connection or the zone. A bad event is
  logged, counted and dropped (state unchanged); a crash restarts nothing
  (`:temporary`) and the next world entry starts a fresh one from the database,
  which already has everything (writes are upserts of absolute values, one
  per event).
* Lifetime: started at world entry (kept across teleports), stopped on logout
  (`Connection.leave_world`) or when its connection dies (monitor).
* Pure modules: `Progress.Achievements`, `Titles`, `Reputation`, `Engine`,
  `Targets`. Process and I/O: `Tracker`, `Effects`, `Store` (`DbStore`,
  `MemoryStore` for tests).
* Offline characters: `Progress.command/2` runs the same engine on the stored
  data (no packets), so the portal works for everyone.

## 8. Persistence

Migration `20261011131500_nexusforever_progression` (reversible; `down`
restores the old columns and backfills `progress` and `completed`):

* `achievements`: NF's `Data0`, `Data1`, `DateCompleted` (was `progress`,
  `criteria_progress`, `completed`, `points_awarded`);
* `character_titles` (title, time remaining, revoked);
* `character_reputations` (faction, amount).

`accounts.active_title_id` is left where the F1 cleanup kept it (dropping it
would break a server still selecting it); nothing reads it.

## 9. Observability

Logs: `[Achievement]`, `[Title]`, `[Reputation]`, `[Progress]` with
`character_id` / `character` metadata; info for player-visible changes,
warning for refusals (title not owned, untracked faction, unknown title).
Telemetry: `[:bezgelor, :achievement, :completed]` (points),
`[:bezgelor, :title, :granted | :revoked | :set]`,
`[:bezgelor, :reputation, :changed]` (delta),
`[:bezgelor, :progress, :event]` (duration, effects), `:dropped`, `:error`,
`[:bezgelor, :portal, :progress]`.

## 10. Admin portal

Character page (`/admin/characters/:id`), three tabs
(`BezgelorPortalWeb.Admin.CharacterProgressComponent`):

* **Achievements:** totals, search across all achievements by id, name,
  description or category, progress `have/need`, Grant / Revoke, "not driven by
  the game yet" and guild markers, and the **first on the realm** board
  (earliest completer per achievement).
* **Titles:** owned titles with the active one, search all 427, Grant, Set
  active, Clear, Revoke.
* **Reputation:** per faction with the level and bar, search window factions,
  Add / Set / Reset.

An online character is changed through its tracker (its client sees it); an
offline one's rows are edited. Permissions: `collections.grant_achievements`,
`collections.grant_titles`, `characters.modify_reputation` (new); without
them the tabs are read-only. Every change is in the audit log
(`character.achievement_grant|revoke`, `character.title_grant|revoke|set`,
`character.reputation_add|set|reset`). The player's own page
(`/characters/:id`) shows the same tabs read-only.

## 11. Invented code removed

`AchievementHandler` (and its PubSub subscription), `ServerAchievementEarned`,
the old `AchievementTypes` / `AchievementIndex` (guessed types), `titles.json`
and `factions.json`, the `BezgelorData` title functions (`titles_for_*`), the
old `Achievement` schema columns, `Account.active_title_id` in the schema, the
2025 reputation/titles/achievement-wiring plan documents.

## 12. Deviations from NF

* Client ladder for negative reputation levels; `Data1` for checklist bits >= 32
  (NF shifts into `Data0` only); completion at `value` rows for "N of M"
  checklists; achievement prerequisites also gate checklists; points stop at
  `value` instead of overshooting; reputation sources (NF has none); more
  prerequisite types; TargetGroup resolution; timed titles tick per minute.

## 13. Open questions (need the client)

1. **Display of "N of M" checklists** (Quest Finder: Algoroc, 15 of 27): does
   the window show `x/15` or `x/27`, and does the client treat the achievement
   as complete only from `DateCompleted`? We complete at 15.
2. **Beloved's maximum:** the bar in the Reputation window needs the top of the
   Beloved level; we store up to 42,000.
3. **Kill reputation** is our design; confirm it feels right (+5, stops at
   4,000) or tune `config :bezgelor_world, :kill_reputation`.
4. **Reputation window population:** does a faction appear after the first
   ServerReputationUpdate only, or from the PlayerCreate list? We send both.
5. Taxi nodes: "unlocked all major taxi kiosks" needs node unlocking, which
   isn't modelled; a bought flight counts its two nodes.
6. Prerequisite type 109 (WorldRequirement) is a guess from the data.

## 14. Tests

* Protocol oracle: `test/client_oracle/progression_packets_test.exs` (10 tests:
  every new packet accepted whole and rejected cut short, field order of the
  update, `ClientTitleSet` layout, PlayerCreate with reputations).
* Data: `AchievementTypesTest` (survey = 83 types, 4,943 rows, no unknown),
  `AchievementIndexTest`.
* Logic: `Progress.EngineTest` (30: kills, quests, levels, zones, paths,
  currency, taxi, group, emote, titles incl. timed, reputation incl. kills,
  commands), `ReputationTest` (16: ladder from the client, bounds, quest and
  kill rewards).
* Targets: `Progress.TargetsTest` (TargetGroup types 9, 12, 3, 10).
* Process: `Progress.TrackerTest` (persist and restart, bad event, connection
  death, timed expiry, catch-up level achievements).
* Zone: `ZoneProgressTest` (a kill grants an achievement and a title; a quest
  turn-in gives reputation and ticks Quest Finder; a title reaches the zone;
  drops without a tracker), every packet through the oracle.
* End to end (`--include database`): `ProgressionSessionTest`: log in, level to
  10, see the achievement and title packets, choose the title with
  `ClientTitleSet`, a refused one, reputation, relog and find it all in the
  login packets.
* DB: `achievements_test.exs`; LiveView: `character_progress_test.exs` (11).

## 15. Client test checklist (Tester: Exile Warrior, level 3, Northern Wilds)

GM commands are enabled in dev (`gm_commands_for_all`). Open the windows from
the Progress Log (Achievements tab) and the Character window (Titles,
Reputation tabs).

**A. Login**
1. Log in. Open Progress Log -> Achievements: the window opens with the
   category tree; total points 0. No error dialog.
2. Character window -> Titles: opens, empty (or whatever the character has).
   Reputation tab: opens.

**B. Achievement and title (the real event path)**
3. `!character level 10`. Expect the level-up, then an achievement alert
   ("Level Up") and a title alert "You have earned the title Greenhorn."
4. Progress Log -> Achievements -> General: "Level Up - You reached level 10"
   is complete with its date; the points total is 10. (Level 20 is not.)
5. Character window -> Titles: "Greenhorn" is listed. Select it: your name
   plate and the Character window show "Greenhorn Tester". Another character in
   the zone (second client, or a GM `!teleport`) sees it too.
6. Pick a different title if you have one; pick "none": the plate clears.
7. `!title add 71` -> "You have earned the title Puzzle Master"; `!title add
   71` again -> "You have already earned the title". `!title revoke 71` ->
   "You have lost the title"; it leaves the list (and the plate if worn).
8. `!title all` (a bulk list; the client must not crash), then `!title none`.
9. Relog: the Greenhorn title is still owned and worn; the level achievement
   is complete (no completion spam on login).

**C. More achievements**
10. `!achievement grant 4127` ("Gut Gouger", 25 points): alert, title "Gut
    Gouger". `!achievement info` shows the totals. `!achievement revoke 4127`
    removes it from the window.
11. `!achievement progress 4260 6000000` (Credit Where Credit is Due, 10
    platinum): the window shows partial progress; granting the rest completes it.
12. A checklist achievement: `!achievement grant 4747` ("Welcome to the
    Planet", Exile, 4 items, title 218): every item shows as done.
13. Group two characters (`Safety In Numbers`, 4885): the achievement
    completes on joining.

**D. Reputation**
14. `!reputation add 260 500`: chat line "Your reputation with The Algoroc
    Accord has increased by 500", a floater, and the Reputation tab shows a
    Settlements -> The Algoroc Accord bar at Neutral.
15. `!reputation add 260 2000` -> crosses into **Liked** (ReputationLevel
    notice). Check the bar bounds: Liked spans 2,000-4,000.
16. `!reputation add 260 29500` -> Beloved (32,000): the "Popularity Contest:
    Algoroc" achievement completes. Look at the Beloved bar.
17. `!reputation add 260 -5000` shows a decrease. `!reputation reset 260`
    removes the bar.
18. `!reputation add 171 100` (Exile, an NPC group faction): see whether it
    shows (we send it; the client may hide it).
19. Relog: the reputation is still there (it comes from the player-create
    list).

**E. Quests**
20. Complete a quest that has a reputation reward (for example "Tree Hugger"
    in Algoroc, or any Algoroc / Deradune quest once you're there): +188 with
    the Algoroc Accord and the "Quest Finder: Algoroc" progress ticks.
21. In Northern Wilds, finishing the first quests moves "Episode Completion:
    Arrival" / "Shipwrecked" if they apply to your race.

**What to look at and report:** anything shown wrongly (a progress number that
looks like x/27 instead of x/15, a Beloved bar with a wrong maximum, a title
alert that doesn't appear, a crash on `!title all`), packets that don't
arrive after relog, and error dialogs. The server log lines to quote are
tagged `[Achievement]`, `[Title]`, `[Reputation]`.

## 16. Portal checklist (admin)

1. Open `/admin/characters/<id>` -> Achievements: search "Level Up", Grant on
   the level 10 row; with the character online the client shows the alert.
2. Titles: search "Greenhorn", Set active; the plate changes in game.
3. Reputation: search "Algoroc", Add 500; the bar in game moves.
4. Audit log shows each action. The first-on-the-realm board lists the
   character for the level 10 achievement.
5. The player's own page (`/characters/<id>`) shows all three read-only.

## 17. Suite status (after rebasing on main 8d17522)

World 463 tests: 2 failures, both flaky under load and unrelated
(`InstanceSupervisorTest`, and `DuelSessionTest`, which passes alone). Data 75
pass. Protocol (two files set aside, as the baseline): 17 failures, all the
old Realm / Framing / ClientHello tests. DB: my 5 achievements/titles/reputation
tests pass; the 57 other failures are old tests that predate `realm_id`. Portal:
the one failure is `PageControllerTest`. The achievement integration test of the
invented handler is deleted.
