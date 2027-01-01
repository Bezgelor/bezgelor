# Bezgelor modules: design (2026-12-14)

Status: **design settled.** It is built in four stages, tracked in issues #2252 to #2255. Code references are to this
repository as of 2026-12-14.

## 0. The answer in one page

A player asked whether Bezgelor could be modular like AzerothCore, naming Enhanced XP (rates 1x to 10x, per
player or per server), account-wide achievements, dungeon scaling and player bots. The proposal:

* **A module is a Mix app** under `modules/<name>/`, compiled into the release like any other app. It declares
  itself with `use Bezgelor.Module`, which says which **hook API version** it was written against, what it
  hooks, its **settings schema**, its own **migrations** (in its own Postgres schema), its **commands**, an
  optional **admin page**, and optional **bot extensions**.
* **Three kinds of hook**, not one:
  * **filters** change a value on the way through (XP awarded, a creature's stats at spawn). They run in the
    zone or connection process, synchronously, under a time budget, and are skipped entirely when no enabled
    module uses them;
  * **events** tell a module that something happened (a kill, a level, an achievement). They are built on the
    existing event stream (`Bezgelor.Events`) and delivered **asynchronously** to the module's own process, so
    a slow module never stalls a zone;
  * **contributions** are things a module adds at boot: chat commands, zone scripts (the existing
    `BezgelorWorld.Script` behaviour), settings, an admin page, bot strategies.
* **Fourteen hooks in v1**, chosen from what AzerothCore's popular modules actually use (section 2): the five v1
  modules need seven of them (hooks 1 to 5, 13 and 14).
* **Per-realm enable and settings** from the portal, no restart. **Every realm is equal**: official or
  self-hosted, modules are just modules. The **player portal lists the modules active** on each realm, with a
  link to each module's page, and events record what a module changed, so the open data stays honest.
* **dred.bezgelor.com**, a catalogue in the spirit of CurseForge: client UI addons and server modules, each with a
  page, versions, the hook API it targets and whether it builds against current core.
* **Hot loading: modules join the hot deploy we already have; code is never uploaded.** Bezgelor already loads
  logic-only changes into the running server (`deploy.sh hot`, `docs/deploy/hot-deploy.md`): a classifier decides
  HOT or RESTART from the diff, the loader swaps modules without disconnecting anyone, and a failed load falls back to
  the previous code. Module apps go through the same path under the same rules. Uploading code through the portal
  is not supported: BEAM has no sandbox, so it would turn a stolen admin login into full control of the server,
  its database and its secrets.
* **Bots are core, not a module.** The bot system has its own design (the bots spec); this document defines
  what it exposes to modules (strategies, personalities, behaviours) and the core seams it needs.

**v1 is five modules** (Kaihanga, 2026-12-14), the player's three plus two more the same player asked for:
**XP rates** (one filter, one command), **account-wide achievements** (one event, one filter), **dungeon and raid
scaling** (two filters; AzerothCore's autobalance), an **auction bot** for solo players (market events and a market
API; AzerothCore's ah-bot-plus) and a **rune broker** (a vendor stock filter; the WildStar counterpart of
AzerothCore's npc-enchanter). Player bots (playerbots) and language-model chat for bots (ollama-chat) belong to the
bots track (section 6).

### Decisions

Settled by Kaihanga (2026-12-14), all seven:

* **Decision 1: No official-realm lock.** Modules are modules, official realm or not. The player portal lists what is
  active, with links to more information (3.9).
* **Decision 2: Hot reload: no release upgrades (relup).** Module code is hot-loaded by the existing hot deploy, like core
  logic; enable, disable and settings change at runtime from the portal (4.1).
* **Decision 4: Dungeon scaling is fixed when the instance is created.** No rescaling mid-run, in or out of combat (5.3).
* **Decision 6: A catalogue now:** dred.bezgelor.com, for client UI addons and server modules (3.11).
* **Decision 7: Lua scripting later, if ever.** What matters is the hook API; a scripting layer would be one more consumer
  of it (4.3).

Approved by Kaihanga as recommended (2026-12-14):

* **Decision 3: Account-wide achievements v1 shares completions only**, not criteria progress (5.2 has the tradeoffs).
* **Decision 5: Rested XP is the module's behaviour, not a core decision.** The hook sits before the rested bonus; the XP
  rates module multiplies, and rested adds its usual +50% on top (5.1).

---

## 1. What a player is asking for, and what we already have

AzerothCore (the WotLK 3.3.5a emulator) lets server owners add features without forking the core: a module is a
directory under `modules/` with C++ scripts that register for hooks (`PlayerScript::OnGiveXP` and hundreds more),
a `.conf.dist` of settings and SQL that the database updater applies. Section 2 covers it in depth.

Bezgelor already has most of the parts, each built for one purpose:

| Part | Where | What it gives a module system |
|---|---|---|
| Zone scripts: `BezgelorWorld.Script` behaviour, 43 optional callbacks (map, creature, quest, spell, public event, player) | `apps/bezgelor_world/lib/bezgelor_world/script.ex:119` | Per-entity content hooks (AzerothCore's `CreatureScript` / `InstanceMapScript` tier), already crash-isolated, timed, returning actions instead of mutating state |
| Script registry: index in `:persistent_term`, `any?/1` guard for hot paths, `reload/0` | `script/registry.ex:44`, `:53`, `:215` | The dispatch-table pattern and the hot reload we will reuse |
| Zone hook modules: `zone/*_hooks.ex` (about 20), one-line calls from `Zone.Instance` | `zone/combat_hooks.ex`, `death_hooks.ex`, `instance_hooks.ex`, ... | Exactly where the filter call sites go |
| Event stream: `Bezgelor.Events.emit/2`, a taxonomy, `:telemetry` fired under the same name | `apps/bezgelor_events/lib/bezgelor/events.ex:44` | The event hook vocabulary; `Progress.Feed` already subscribes this way (`progress/feed.ex:56`) |
| Achievements: `Progress.Engine` (pure), a `Tracker` per online character, a `Store` behaviour | `progress/engine.ex:73`, `progress/tracker.ex`, `progress/store.ex:8` | The seam for account-wide achievements |
| All XP goes through one function: `PlayerQuests.grant_xp/3` | `zone/player_quests.ex:1930` | One filter covers kill, quest, event and exploration XP |
| Instance level scaling: `Instances.Rules.settings/1` (veteran or rallied runs set `WorldForcesLevelScaling`), creature level as `stat_overrides` at spawn, script actions `{:set_max_health, ...}` and `{:set_damage_scale, ...}` | `instances/rules.ex:196`, `zone/instance_hooks.ex:147`, `zone/script_hooks.ex:1465` | The machinery dungeon scaling needs |
| Settings persisted in a table and cached in `:persistent_term`, audited from the portal | `loot/settings.ex` (`loot_settings`) | The model for module settings |
| Chat commands: `ClientChatHandler.command/2` (a large `case`), `PlayerCommands.verbs/0`, GM gate `allowed?/1` | `handler/client_chat_handler.ex:322` | Needs a registry before modules can add commands |
| Admin LiveViews under `live_session :admin`, per-page permissions | `bezgelor_portal_web/router.ex:148` | Where the module pages mount |
| Bot seeds: `EncounterSim` with a `Strategy` behaviour (11 callbacks), the protocol-level `TestClient`, the DayOne bot | `encounter_sim/strategy.ex`, `test/support/` | Input to the bots spec |

Gaps, said plainly:

* There is **no general subscriber API**: telemetry handlers run in the emitting process (a zone), so a module
  cannot just attach one without risking the tick.
* **No XP rate setting** exists; the only XP knob is the entitlement bonus (`EntitlementEffects.apply_xp/2`).
* **Achievements are per character** (`achievements` table keyed by `character_id`, unique on
  `[character_id, achievement_id]`).
* **Mentor is not implemented** (only the `MentoringTarget` field of the group packet). The Group Finder uses
  the rally flag for level scaling; there is no per-group-size stat scaling.
* **Hot deploy exists, for logic.** `tools/deploy/hot_check.py` classifies a change as HOT or RESTART from the
  diff; `bezgelor-release hot` (production) and `bezgelor-deploy-hot` (testing) load the changed modules into the
  running node through `BezgelorCore.HotLoad` and `BezgelorWorld.HotDeploy`, check health and load the previous
  modules again on failure (`docs/deploy/hot-deploy.md`). Migrations, config, supervision, static data and changed
  process state need a restart. There are no release upgrades (relup), and process state is never migrated
  (`code_change/3` is not used): the classifier asks for a restart instead. Separately, the portal's "Reload
  scripts" reloads zone scripts (`Script.Registry.reload/0`).
* **Commands are literal `case` clauses** with one permission key for all GM commands.
* **No generic settings table**: each setting today has its own table or lives in application config.

---

## 2. AzerothCore, studied

Sources were read on 2026-12-14 (repositories at their default branch on 2026-12-14) unless marked
*unverified*. Links are in section 8.

### 2.1 How a module is built

* **Layout** (the official `skeleton-module`): `src/` (C++ and a loader), `conf/<name>.conf.dist`,
  `data/sql/db-world|db-characters|db-auth/`, `include.sh` (an installer hook), and a CI workflow that builds the
  module against current core.
* **Loading.** CMake globs `modules/*/src` and generates `AddModulesScripts()`, which calls each module's
  `Add<folder_name>Scripts()`. The `MODULES` option is `static` (default: one library linked into worldserver),
  `dynamic` (a shared library per module) or `disabled`, overridable per module. Whether dynamic loading works at
  runtime today is *unverified*; the core changelog says dynamic script variants are no longer supported.
* **Config.** The module's `.conf.dist` is copied to `etc/modules/` and read with
  `sConfigMgr->GetOption<T>("Key", default)`; `ConfigMgr::LoadModulesConfigs` runs at start and on `.reload
  config`. Environment variables can override keys.
* **SQL.** The database updater scans each enabled module's `data/sql/` for directories named after the target
  database and applies them at startup, tracked in the same `updates` table as core updates (state `MODULE`).
  Since September 2026 (core PR #27544) a module may own a whole database (`ModuleDatabasePool`); playerbots does.
* **Versioning.** There is **no manifest**: no core-version field, no hook API version. Compatibility is kept by
  CI: each module builds against core master, the core's CI builds catalogued modules, and the changelog's "How
  to upgrade" notes tell authors what to change.
* **Catalogue.** `azerothcore.org/catalogue.html` lists repositories by GitHub topic (`azerothcore-module`, ...);
  the `azerothcore` organisation holds 117 `mod-*` repositories, mostly community modules it forked in.

### 2.2 The hook catalogue

`ScriptMgr` has **49 script types and roughly 400 to 450 hooks**; `PlayerScript` alone has about 200. Each type's
registry keeps, per hook, the list of scripts that enabled it; calls go through `CALL_ENABLED_HOOKS(...)`, and
boolean `Can...` hooks let any script veto. The families:

| Family | Script types | Examples |
|---|---|---|
| Player | `PlayerScript` | `OnPlayerLogin`, `OnPlayerLogout`, `OnPlayerLevelChanged`, `OnPlayerGiveXP`, `OnPlayerQuestComputeXP`, `OnPlayerGiveReputation`, `OnPlayerAchievementComplete`, `OnPlayerCreatureKill`, `OnPlayerMapChanged`, `OnPlayerUpdate` (per tick), `OnPlayerCanGroupInvite`, item and vendor hooks |
| World and server | `WorldScript`, `ServerScript`, `SessionScript`, `DatabaseScript` | `OnBeforeConfigLoad`, `OnStartup`, `OnWorldUpdate` (per tick), `CanPacketReceive`, `OnPacketSent`, `OnModuleDatabasesLoading` |
| Combat | `UnitScript`, `FormulaScript` | `ModifyMeleeDamage`, `ModifySpellDamageTaken`, `ModifyPeriodicDamageAurasTick`, `ModifyHealReceived`, `OnDamage`, `OnPatchValuesUpdate`; `OnGainCalculation`, `OnGroupRateCalculation`, `OnHonorCalculation` |
| Per-entity content | `CreatureScript`, `GameObjectScript`, `ItemScript`, `SpellScriptLoader`, `AreaTriggerScript`, `InstanceMapScript` | AI factories, gossip, quest accept, instance scripts; bound by entry id or DB `ScriptName` |
| All entities | `AllCreatureScript`, `AllGameObjectScript`, `AllItemScript`, `AllMapScript` | `OnAllCreatureUpdate` (every creature, every update), `OnCreatureSelectLevel`, `OnCreatureAddWorld`, `OnPlayerEnterAll`, `OnPlayerLeaveAll` |
| Grab bags | `GlobalScript`, `MiscScript` | `OnAfterUpdateEncounterState`, `OnBeforeDropAddItem`, `OnItemRoll`, `CanCreateLfgProposal`, `OnDestructPlayer`, `OnAfterLootTemplateProcess` |
| Social and economy | `GroupScript`, `GuildScript`, `AccountScript`, `MailScript`, `AuctionHouseScript`, `LootScript` | invites, guild bank, account login, `OnBeforeMailDraftSendMailTo`, auction add and expire, `OnLootMoney` |
| PvP | `BGScript`, `ArenaScript`, `ArenaTeamScript`, `BattlefieldScript` | queue, rating and desertion hooks |
| Commands | `CommandScript` | `GetCommands()` returns a command table |
| Achievements | `AchievementScript`, `AchievementCriteriaScript` | criteria checks |
| Movement and misc | `MovementHandlerScript`, `ConditionScript`, `PetScript`, `TicketScript`, `VehicleScript`, `WeatherScript`, `ALEScript` | `OnPlayerMove` (anticheat) |

**The enabled-hook fix.** Until 2024 every script of a type was called for every hook of that type, empty or not;
core PR #18672 added a hook list to the constructor (`PlayerScript("Name", {PLAYERHOOK_ON_LOGIN})`), with an empty
list meaning "all hooks" for compatibility. It now covers 28 types. Many modules still use the old constructor
(individual-xp, account-achievements, solo-lfg, parts of autobalance), and the `All*Script` types have no hook
list at all, so `OnAllCreatureUpdate` is called for every creature on every update for every module that
registers one.

### 2.3 The modules the player named, and other popular ones

| Module | What it does | Hooks it uses | Notes |
|---|---|---|---|
| `mod-individual-xp` | Per-player XP rate, `.xp set` | `OnPlayerGiveXP` (multiplies), `OnPlayerLogin` / `OnPlayerLogout` (load and save the rate), `OnBeforeConfigLoad`, a command | A table `individualxp(guid, rate)`; synchronous DB query at login, write at logout |
| `mod-weekend-xp`, `mod-dynamic-xp` | Timed or level-based rates | `OnPlayerGiveXP`, `OnPlayerQuestComputeXP`, `OnPlayerGiveReputation`, `OnPlayerBeforeLootMoney`, `OnWorldUpdate` | Several modules multiply the same `uint32& amount`: the result depends on load order |
| `mod-account-achievements` | Copies achievements across an account's characters | `OnPlayerLogin` only, with synchronous SQL against the characters database on every login | No SQL of its own. Three compile-fix PRs in 2024 and 2025 after core renames; no activity since February 2025 |
| `mod-autobalance` (170 stars) | Scales dungeon and raid creatures' health, damage, mana, XP and loot to the player count | `ModifyMeleeDamage`, `ModifySpellDamageTaken`, `ModifyPeriodicDamageAurasTick`, `ModifyHealReceived`, `OnAuraApply`, `OnAllCreatureUpdate`, `OnCreatureSelectLevel`, `OnCreatureAddWorld`, `OnPlayerEnterAll` / `LeaveAll`, `OnAfterUpdateEncounterState`, `OnPlayerGiveXP`, `OnPlayerBeforeLootMoney`, a command | 100+ settings. Crash issues (#159, #160, #166, #167, #177, #222), correctness issues (#163, #178, #197, #215, #223) and a conflict with mod-dungeon-master (#225): it keeps raw creature pointers across ticks and resets stats from the database |
| `mod-solocraft` | Buffs small groups in instances instead of weakening creatures | `OnPlayerMapChanged`, `OnPlayerLogin` / `Logout`, `OnPlayerGiveXP`, config | Uses enabled-hook lists |
| `mod-playerbots` (1,257 stars, 267 open issues) | AI bots that log in as players | About 15 script types, including packet hooks, `OnDestructPlayer`, `CanCreateLfgProposal`, `CanSendObjectUpdatesToPlayer`, many per-boss spell listeners, its own database | **Requires a forked core** (`Playerbot` branch, 640 commits ahead, 274 behind): pathfinding costs, sessions and other changes upstream did not offer |
| `mod-transmog` (207 stars) | Appearance collection | about 11 player item hooks, `OnPatchValuesUpdate` (rewrites update fields), vendor NPC, command | Depends on a hook inside packet building |
| `mod-npc-buffer`, `mod-1v1-arena`, `mod-learn-spells`, `mod-solo-lfg` | Buff NPC; 1v1 rated arena; spells on level up; solo dungeon finder | gossip and login; arena-team hooks; `OnPlayerLevelChanged`; login and kill reward | Small, mostly stale but working |
| `mod-anticheat` | Movement anticheat | `OnPlayerMove`, `OnPlayerUpdate`, `OnWorldUpdate` | On the movement hot path; open false-positive reports |
| `mod-ah-bot` | Fake auction house traffic | 8 auction hooks, mail hook | A 2026 PR replaced a full auction scan per pick |

### 2.4 Hooks grouped by what modules actually use

| Group | Hooks | Used by | Bezgelor v1 |
|---|---|---|---|
| XP and rewards | `OnPlayerGiveXP`, `OnPlayerQuestComputeXP`, `OnPlayerGiveReputation`, `OnPlayerBeforeLootMoney` | individual-xp, weekend-xp, dynamic-xp, autobalance, solocraft, playerbots | `xp_award`, `reward_award` |
| Player lifecycle | login, logout, first login, level changed, map changed | nearly every module | `player_login`, `player_logout`, `character_level_up` |
| Creature and instance lifecycle | creature select level, add to world, player enter and leave map, encounter state | autobalance, zone-difficulty, solocraft, playerbots | `instance_created`, `creature_spawn_stats`, `instance_roster_changed` |
| Combat modifiers | melee, spell, periodic damage and heal modifiers | autobalance, zone-difficulty | `damage_dealt`, `healing_done` (last, benchmarked) |
| Commands | `GetCommands()` | about ten of those read | command registry |
| Config and world lifecycle | config load, startup, world update | nearly all | settings schema, `on_settings_changed`, own timers |
| Achievements and progress | achievement complete, criteria progress, quest complete, kill credit | playerbots; account-achievements uses login plus SQL | `achievement_completed`, `progress_loaded`, `creature_killed` |
| Loot | loot money, drop add item, loot template | autobalance, weekend-xp, aoe-loot | `loot_rolled` |
| Items and appearance | equip, store, vendor, update-field patching | transmog | later |
| Group, social, chat, LFG | invite, chat, LFG proposal | playerbots | bot system seams (section 6) |
| Auction and mail | auction and mail hooks | ah-bot | later |
| Network and movement | packet receive and send, movement | anticheat, aoe-loot, playerbots | **not offered** |
| Per-tick | `OnWorldUpdate`, `OnPlayerUpdate`, `OnAllCreatureUpdate` | anticheat, weekend-xp, autobalance, playerbots | **not offered**; a module runs its own timer |

### 2.5 What goes wrong

* **Hook churn.** Core PR #21020 (February 2025) renamed almost every `PlayerScript` hook (`OnGiveXP` became
  `OnPlayerGiveXP`), described by its author as a breaking change; modules outside core CI broke and some never
  recovered. Data-level changes are worse: when `playercreateinfo` moved to bitmasks, a module's SQL still
  applied but covered 65 of 100 combinations, silently.
* **Rot.** Many catalogued modules have had no commits for over 20 months; the original Eluna port is archived.
* **Hot hooks.** Per-hit damage modifiers and per-creature update hooks are where modules cost real time;
  until 2024 even empty overrides were called. Synchronous database queries in login hooks block the world thread.
* **Ordering.** Several modules multiply the same XP amount; the order is load order, undocumented. Veto hooks
  stop at the first `false`, with no priorities.
* **Config drift.** Users edit a copy of `.conf.dist`; keys added upstream never reach the copy; naming is
  inconsistent (`Solocraft.*` and `SoloCraft.*` in one module).
* **Invasive features fork the core.** Playerbots needed changes no hook could provide, so it ships with a
  forked core that lags upstream.
* **Mutating shared state.** Autobalance's crashes and conflicts come from holding raw creature pointers and
  restoring "original" stats behind other modules' backs.

### 2.6 Eluna and ALE (runtime Lua)

AzerothCore's Lua engine is now **ALE** (`mod-ale`, diverged from Eluna; the Eluna-compatible port is
`ElunaAzerothcore`). Scripts in `lua_scripts/` register callbacks (`RegisterPlayerEvent(PLAYER_EVENT_ON_LOGIN,
fn)`, `RegisterCreatureEvent(entry, ...)`, packet, map, group and gossip events); `.reload ale` re-reads them
without a rebuild, and a file watcher can do it automatically. Its own documentation calls reload
development-only: login events are not replayed, state may persist, races are possible, and production should
restart. Lua runs on the world thread with no sandbox (database, HTTP and the full object API), and engine
objects are nil'ed when the hook returns to avoid dangling pointers. ALE is itself a C++ module that re-dispatches
core hooks into Lua, so it can only offer what the core offers and must follow every rename.

### 2.7 TrinityCore and NexusForever

TrinityCore has **scripts only**: C++ under `src/server/scripts/` with a `SCRIPTS` build option and a
`ScriptReloadMgr` for dynamic script libraries (*unverified* how well it works); extending it means forking.
**NexusForever** (the WildStar emulator Bezgelor builds on) has a script system: `NexusForever.Script` with
entity-owned script interfaces (`IPlayerScript`, `IMapScript`, `IQuestScript`, `IPublicEventScript`, ...),
filter attributes for binding, and C# scripts that can be compiled from source and reloaded. Bezgelor's
`BezgelorWorld.Script` already follows it closely. Neither has a module system with config, data and versioning.

### 2.8 What we take, and what we do differently

| AzerothCore | Bezgelor |
|---|---|
| A directory convention and a generated loader | A Mix app and a `use Bezgelor.Module` declaration, with a manifest (id, version, hook API, summary, link) |
| No core-version or hook-version metadata | A versioned hook API, checked at boot; incompatible modules don't start |
| 400+ hooks, many per tick | Fourteen, none per tick, each added with a module that needs it |
| Hooks mutate shared objects in place | Filters return a new value, bounded and clamped by core; actions are carried out by the zone |
| Load order decides chained modifiers | Explicit priorities, and every change recorded on the event |
| Synchronous hooks for everything, database queries in login hooks | Events are asynchronous, in the module's own process; filters cannot call processes or the database |
| `.conf.dist` copies drift | Settings schema in code, values in the database, a generated admin form, audit |
| Module SQL in the core's update table | Each module's own Postgres schema and migrations |
| Modules outside core CI rot | Official modules in the repository and in CI |
| Bots fork the core | Bots are core; modules extend them |
| Lua reload "development only" | Modules ride the existing, classified hot deploy; no code upload |

---

## 3. The design

### 3.1 What a module is

```
modules/xp_rates/
  mix.exs                       # app :bezgelor_mod_xp_rates; deps: bezgelor_world (in_umbrella-style path dep)
  lib/bezgelor_mod_xp_rates.ex  # use Bezgelor.Module
  lib/bezgelor_mod_xp_rates/... # settings, commands, admin LiveView, processes
  priv/migrations/              # its own tables, in its own Postgres schema
  test/
  README.md  CHANGELOG.md
```

* **Compiled in.** The umbrella has one `apps_path`, so modules are path dependencies of one small umbrella app,
  `apps/bezgelor_modules`, which reads a manifest, `config/modules.exs`:
  `[xp_rates: [path: "modules/xp_rates"], ...]`. Official modules live in this repository under `modules/`;
  a self-hoster adds a directory (or a git submodule) and a line. Everything compiles into the one release, is
  covered by the same `mix test`, and shows up in compile errors when core changes under it.
* **Name and namespace.** App `bezgelor_mod_<name>`, modules under `BezgelorMod.<Name>`. Tables in the Postgres
  schema `mod_<name>`. Settings keys and event names are prefixed with the module's id.
* **Supervision.** Each module may have a supervision tree, started under `Bezgelor.Modules.Supervisor` with
  `:one_for_one` and a restart limit; a module that keeps crashing is stopped and marked `failed` in the portal.
  The game keeps running. A module process never sits in a zone's supervision tree.

#### Languages

A module is a Mix app that compiles to BEAM, so in principle any BEAM language works. The policy:

| Language | Standing | What it means |
|---|---|---|
| **Elixir** | First-class | The SDK, generator, ModuleCase, docs and `mix bezgelor.module.check` are Elixir. Hook payloads are Elixir structs and maps, and the 5µs and 50µs filter budgets are cheapest to meet in the native language. |
| **Erlang** | Accepted | Mix compiles it with no extra setup and it can implement the behaviour directly. No separate docs. |
| **Gleam** | Allowed, not supported | Builds through [mix_gleam](https://hexdocs.pm/mix_gleam/Mix.Tasks.Compile.Gleam.html), and [native Mix support](https://github.com/elixir-lang/elixir/pull/14262) has been proposed (not checked whether it has shipped). The author writes decoders or FFI for every hook payload, and the build needs the Gleam toolchain. It must pass the module check and declare its build step. |
| **Lua** | Not a module language | A sandboxed scripting tier that one module provides later (section 4.3). |
| NIFs and ports | Refused | Native code can take the whole node down. The hot-deploy classifier and DRED already refuse them. |

Whatever the language, a module meets the same behaviour and the same checks; nothing in the loader looks at the
source language.

### 3.2 The behaviour

```elixir
defmodule BezgelorMod.XpRates do
  use Bezgelor.Module,
    id: :xp_rates,
    name: "XP rates",
    version: "1.0.0",
    hook_api: "~> 1.0",              # the hook API version it was written against
    bezgelor: ">= 1.3.0",            # optional: the core versions it was tested with
    summary: "XP multiplier for the realm, or per player with /c xp",
    url: "https://dred.bezgelor.com/modules/xp_rates"   # shown in the player portal

  # What it hooks; only these are dispatched to it.
  @impl true
  def hooks, do: [filter: [xp_award: 50]]       # 50: priority, lower runs first

  @impl true
  def settings do
    [
      realm_rate: [type: :float, default: 1.0, min: 1.0, max: 10.0, doc: "XP multiplier for everyone"],
      per_player: [type: :boolean, default: false, doc: "Players may pick their own rate with /c xp"],
      max_player_rate: [type: :float, default: 10.0, min: 1.0, max: 10.0]
    ]
  end

  @impl true
  def commands, do: [{"xp", BezgelorMod.XpRates.Command, permission: :player}]

  @impl true
  def filter(:xp_award, %XpAward{} = award, ctx), do: ...
end
```

Callbacks, all optional except `hooks/0`:

| Callback | When | Notes |
|---|---|---|
| `hooks/0` | boot, reload | `[filter: [hook: priority], event: [hook, ...]]` |
| `settings/0` | boot | Schema: type, default, bounds, doc, scope (`:realm`, `:character`) |
| `child_spec/1` | enable | The module's own processes, if any |
| `filter/3` | per call | `filter(hook, payload, ctx) :: payload`. Must be pure and fast (3.5) |
| `handle_event/3` | async | `handle_event(hook, event, state)`, in the module's own process |
| `commands/0` | boot | Chat commands, through a new command registry (3.6) |
| `scripts/0` | boot | Zone script modules (`use BezgelorWorld.Script, ...`) to register |
| `admin_page/0` | boot | A LiveView module, mounted under `/admin/modules/<id>` |
| `migrations_path/0` | boot | Defaults to `priv/migrations` |
| `bot_extensions/0` | boot | Strategies, personalities, behaviours for the bot system (section 6) |
| `on_enable/1`, `on_disable/1`, `on_settings_changed/2` | runtime | No restart for any of these |

### 3.3 Three kinds of hook

**Filters** (synchronous, in the caller's process). A filter takes the value core is about to use and returns
it, changed or not. Filters of several modules run in priority order, each seeing the previous one's output.
They exist only where a module must change an outcome. Rules:

* Payloads are **structs per hook** (`%Bezgelor.Hooks.XpAward{}`), versioned with the hook API. Core validates
  the returned struct's type and bounds (XP stays a non-negative integer, a health multiplier stays in its
  range); an out-of-bounds result is clamped and counted.
* A raise or throw is caught; core uses the value from before that module, counts the error and shows it in
  the portal. After 10 errors in a minute the module is **disabled for that hook** until someone re-enables it
  (the rule zone scripts already follow).
* No filter may call a process (`GenServer.call`), write the database, write `:persistent_term` or log per
  call. Reads from ETS, `:persistent_term` and the payload are the norm.

**Events** (asynchronous, in the module's process). Built on the event stream's taxonomy: a module subscribes
to event names (`:character_level_up`, `:achievement_completed`, ...). Core attaches **one** telemetry handler
per subscribed name, which does nothing but `send/2` to each subscribing module's process (a lookup in a
`:persistent_term` table and a send: well under a microsecond for the emitter). The module's process handles
it. Mailbox bound: a module whose mailbox passes a limit (10,000 by default) has events dropped and counted, as
`Progress.publish/2` already does with `[:bezgelor, :progress, :dropped]`. Events never change what happened;
a module that wants to act afterwards does so through the module API (3.7).

**Contributions** (declared once). Commands, zone scripts, settings, an admin page, migrations, bot
extensions. These are not dispatched per call; they are registered at boot and on enable.

### 3.4 The v1 hook set

Chosen from what AzerothCore's popular modules actually hook (section 2.4): the formula and reward hooks, the
player lifecycle, creature and instance lifecycle, commands, config. Nothing that runs per creature per tick.

| # | Hook | Kind | Call site (today) | Path | Used by |
|---|---|---|---|---|---|
| 1 | `xp_award` | filter | `PlayerQuests.grant_xp/3` before the entitlement bonus (`zone/player_quests.ex:1930`) | warm: per kill, quest, event | XP rates |
| 2 | `instance_created` | filter | `Instances.Rules.settings/1` and the instance's start (`instances/rules.ex:196`) | cold: per instance | Dungeon scaling |
| 3 | `creature_spawn_stats` | filter | Instance spawn definitions, `stat_overrides` (`zone/instance_hooks.ex:147`), and open-world spawns | warm: per spawn | Dungeon scaling |
| 4 | `achievement_completed` | event | `Progress.Engine` grant effects (`progress/achievements.ex:224`) | async | Account-wide achievements |
| 5 | `progress_loaded` | filter | `Progress.Tracker` init, after `Store.load/1` | cold: per login | Account-wide achievements |
| 6 | `player_login` / `player_logout` | event | `world_entry_handler.ex:160`, `connection.ex:1258` | async | many (bots, buffers, welcome messages) |
| 7 | `character_level_up` | event | `player_quests.ex:2004` | async | rewards on level, announcements |
| 8 | `creature_killed` | event | `Zone.Instance.credit_kill/3` (`instance.ex:4816`), with participants | async | kill tracking, bounties, PvE stats |
| 9 | `instance_roster_changed` | event | Zone.Instance player enter and leave in an instance | async | bots, group tools |
| 10 | `reward_award` | filter | money, reputation and path XP awards (`PlayerQuests.reward/2`, `player_quests.ex:1893`) | warm | rate modules for currency and reputation |
| 11 | `loot_rolled` | filter | `Zone.Loot.killed/4` (`zone/loot.ex:165`), after `Roller.roll` | warm: per kill | loot rate, scaled-dungeon loot |
| 12 | `damage_dealt` / `healing_done` | filter | `DamageCalculator.calculate/4` final amount (`spell/damage_calculator.ex:171`), `heal/4` (`:364`) | **hot**: per hit | dungeon scaling (players' side), handicap and PvP balance modules |
| 13 | `market_listed` / `market_traded` | event | the existing `market.order_placed`, `market.auction_listed`, `market.trade`, `market.auction_sold` events (`BezgelorWorld.Marketplace`) | async | Auction bot |
| 14 | `vendor_stock` | filter | `BezgelorWorld.Vendor.stock/1` when a vendor opens (`vendor.ex:296`) | warm: per vendor open | Rune broker |

Plus the contribution registries (commands, scripts, settings, admin page, bot extensions) and the lifecycle
callbacks. **Priority for building:** 1 to 5, 13 and 14 with the five v1 modules (they prove filter, event,
cold and warm paths, persisted module data, and a module acting in the economy); 6 to 11 next, each landed with a
module that needs it; 12 last, behind its benchmark (3.5), because it is the only hot hook.

**Deliberately not in v1:** a per-tick or per-creature update hook (AzerothCore's `OnAllCreatureUpdate` is the
classic performance trap; modules that need periodic work run their own timer), packet send and receive hooks
(they couple modules to the wire format and are what anti-cheat and bot modules abuse), chat message filtering,
and anything that hands a module the zone's state. Each can be added later, versioned, with a module that needs
it.

### 3.5 Performance rules

The zone ticks every 250 ms (`@creature_tick_ms`, `instance.ex:158`); creature AI, casts, scripts and auras run
inside it, and `[:bezgelor, :zone, :tick]` already measures it. Modules must not be what makes a tick late.

| Class | Hooks | Budget per call (p99) | Allowed |
|---|---|---|---|
| **hot** | `damage_dealt`, `healing_done` | 5 µs | pure code on the payload; ETS and `:persistent_term` reads |
| **warm** | `xp_award`, `reward_award`, `loot_rolled`, `creature_spawn_stats` | 50 µs | the same |
| **cold** | `instance_created`, `progress_loaded` | 5 ms | ETS reads; database reads only in `progress_loaded` (runs in the tracker, not a zone) |
| **async** | events | none for the emitter | anything, in the module's process |

How it is enforced:

* **Zero cost when unused.** Each call site is `if Hooks.any?(:xp_award), do: Hooks.filter(...), else: value`,
  one `:persistent_term` read (the pattern of `Script.Registry.any?/1`). The dispatch table is rebuilt on enable,
  disable and reload only, never per call (a `:persistent_term` write triggers a global scan, fine for an admin
  action, never in a loop).
* **Measured.** Cold and warm filters are timed every call (`[:bezgelor, :module, :filter]` telemetry, about
  100 ns for two clock reads); hot filters are timed one call in 100. The portal shows p50, p99 and errors per
  module and hook.
* **Self-limiting.** A filter over 10 times its budget at p99 for a minute is disabled for that hook and flagged.
* **Checked before shipping.** `mix bezgelor.module.check` benchmarks each declared filter against the payload
  fixtures (the method of `scripts/bench_tick_overhead.exs`) and fails over budget. The fixtures are written by hand
  until recorded ones exist (3.10).

### 3.6 Settings, migrations, admin and per-realm enable

* **Settings** live in one core table, `module_settings` (module, realm id or none, key, value as JSONB,
  updated by, updated at), cached in `:persistent_term` per module and realm, changed from the portal and
  written to the admin audit log, the way `loot_settings` works. The schema declared in `settings/0` drives
  validation and the generated settings form. Per-character choices (a player's own XP rate) are the module's
  own data, in its own tables.
* **Per-realm enable**: `module_realms` (module, realm id, enabled, enabled by, at). Enabling runs the module's
  migrations if needed, starts its processes, registers its contributions, and rebuilds the dispatch table;
  disabling reverses all but the migrations. No restart for either.
* **Migrations**: each module's migrations run with `Ecto.Migrator` and the `prefix: "mod_<name>"` option, so its
  tables and its own `schema_migrations` live in its own Postgres schema. Modules never change core tables;
  they read core data through the `bezgelor_db` contexts. Uninstalling a module is dropping its schema (an
  explicit, confirmed admin action).
* **Admin**: a "Modules" page lists every compiled-in module with its version, hook API, enabled realms, status
  (ok, failed, incompatible, disabled by budget), errors and timings; each module gets a generated settings form
  and may add its own LiveView. New permissions: `modules.view`, `modules.manage`.
* **Commands**: a small `Bezgelor.Commands` registry replaces the growing `case` for new commands (existing
  verbs stay as they are). A command has a verb, a handler, a permission (`:player`, a permission key, or the
  GM gate), and help text. Module verbs are namespaced on collision (`/c xp_rates xp`).

### 3.7 What a module may do (the module API)

Modules act through a narrow API, not by reaching into zone state:

* send a system message to a character (`Bezgelor.Module.Api.notify/2`);
* grant XP, currency or items through the same contexts the GM commands use (audited, with the module as source);
* grant or revoke an achievement or title (`Progress` commands, as the portal does);
* ask a zone instance to apply script actions to its creatures (`rescale/3`, built on the existing
  `{:set_max_health, ...}` and `{:set_damage_scale, ...}` actions), carried out by the zone in its own process;
* read its settings and the character's realm, level, class, group and instance;
* own **module characters**: characters on a module account that never log in, created on enable
  (`Module.Api.character/2`), used as a seller's name in the market;
* act in the **market as a module character** (`Module.Api.Market.place_order/2`, `post_auction/2`, `bid/2`,
  `buy/2`) through the same `BezgelorDb.Marketplace` transactions players use, so fees, mail, expiry, the
  `market.*` events and the admin market pages all work unchanged, and every row carries the module as source;
* **mint** items and credits only against a per-module daily cap set in its settings, with `item.acquired` and
  `currency.changed` emitted for every mint, so the economy dashboards show exactly what a module put in. As built
  (settled 2026-12-17): the market call that sells an item (`Module.Api.Market.place_order/2`, `post_auction/2`)
  creates it inside the order's own transaction, and `Module.Api.mint/3` mints credits only (section 5.4).

### 3.8 Versioning

* **The hook API has a version** (`1.0` at launch), separate from the server's. Adding a hook, or a field to a
  payload, is a minor version. Renaming or removing a hook or field, or changing what a hook means, is a major
  version, announced one release ahead with both shapes supported during that release.
* At boot each module's `hook_api` requirement is checked; an incompatible module is **not started** and shows
  as `incompatible` in the portal; the server boots without it.
* Official modules are in this repository and in its CI, so a core change that breaks one fails before it
  merges. This is the main lesson from AzerothCore's experience (section 2.5): modules outside the core's CI rot.

### 3.9 Every realm alike, and what players see

* **No official-realm lock** (settled). Bezgelor's own realms enable modules the same way a self-hoster does;
  which ones they run is a choice made in the portal, not a rule in code.
* **The player portal lists the active modules** of each realm: name, one-line summary, version, the values
  that matter to a player (XP x3, which dungeons scale) and a link to the module's page on dred.bezgelor.com
  (or its own `url`). The same list is available from the API for launchers and realm lists.
* **Honest data.** Every filter call that changed a value adds the module to the event it produced
  (`xp` events carry `base` and `modifiers: [xp_rates: 3.0]`). Fidelity reports and the open data can then
  separate retail-rate play from modified play by the data itself, with no realm flag.
* The designed values (`docs/design/designed-values.md`) are unchanged: a module never edits a designed value,
  it filters the outcome on the realms that enable it.

### 3.10 Testing kit for module authors

* `mix bezgelor.gen.module <name>`: a skeleton module with one filter, one event, settings, a migration, a test
  and a README (AzerothCore's `mod-skeleton-module`, as a generator).
* `Bezgelor.ModuleCase` (ExUnit): enable the module with given settings in a sandboxed database, call a filter
  with a fixture payload, deliver an event and assert on the module's effects, and assert that a disabled module
  leaves the value unchanged.
* **Payload fixtures** per hook API version, shipped with core (`Bezgelor.Hooks.Fixtures`); a module's CI runs its
  filters against them.
* `mix bezgelor.module.check`: manifest, hook API compatibility, settings schema, migrations apply and roll back,
  filter budgets (3.5).
* Official modules run in `scripts/test_all.sh` (a `modules` group).

**As built (settled 2026-12-17):**

* There is no `ModuleCase.zone/2`. A module's zone checks (such as "a solo player's dungeon boss has the scaled
  health") use the `BezgelorWorld.TestHelpers` the world suite already uses, in the world app's tests.
* The payload fixtures are written by hand, one or more per hook. Payloads recorded from real play replace them
  once a bot plays the game and can record them.
* The check task's timing (runs per payload, the 99th percentile, the budget per hook) is our choice, recorded in
  `docs/design/designed-values.md`.

### 3.11 dred.bezgelor.com: the catalogue

One site for everything players and server owners add to Bezgelor, in the spirit of CurseForge:

* **Client UI addons** (Lua and XML, like the Field Kit): a page each, versions, screenshots, install notes,
  downloads.
* **Server modules**: a page each, generated from the module's manifest (id, summary, version, hook API, the
  core versions it was tested with, settings and their defaults, the hooks it uses), its source repository and
  tag, and a **compatibility badge** from a CI job that builds and tests it against current core. That badge is
  the answer to AzerothCore's rot problem for modules that live outside this repository.
* **Installing a server module stays a build step**, never an upload: `mix bezgelor.module.add dred:xp_rates@1.0`
  fetches the tagged source into `modules/`, checks its checksum against the catalogue, and adds it to
  `config/modules.exs`; the owner reviews, builds and deploys. dred distributes source, not compiled code.
* **Listing and trust**: anyone with an account may publish; official modules carry a mark; each listing shows
  who published it, the repository, and a summary of what it hooks, generated from the manifest rather than
  written by the author, so an owner can see at a glance that an "XP module" also asks for `damage_dealt`.
* **Links back**: the player portal's module list (3.9) and the admin Modules page link to each module's dred
  page; dred shows which public realms run a module, if their owners opt in.
* **Standalone** (DRED spec, decisions 11 and 12, 2026-12-17): dred is a separate service with its own accounts;
  Bezgelor is one sign-in provider (OpenID Connect) and the module install above is an optional Bezgelor feature.
  Nothing in the module system depends on dred being reachable: a module can be added from a local path (3.1).

---

## 4. Hot loading

Kaihanga asked what the security concern with hot loading is. The honest answer is that "hot loading" is two
different things, and only one of them is dangerous.

### 4.1 Hot reload through the existing hot deploy (supported)

Nothing new is needed to load module code into a running server: modules are `bezgelor_mod_*` applications in the
same release, so the hot deploy that already ships logic fixes ships them too. What changes:

* **The classifier learns `modules/`.** `tools/deploy/hot_check.py` applies its existing rules to module apps:
  pure filter and event code is HOT; a module's migrations, its supervision tree, its `defstruct` and process
  state shape, its `settings/0` schema, its `hooks/0` declaration and its manifest (`hook_api`) are RESTART. A
  change to the hook API in core is RESTART.
* **`bezgelor-release hot` accepts module apps.** Its first step already refuses anything outside the modules and
  `priv` files of the `bezgelor_*` applications; `bezgelor_mod_*` matches that prefix, so a module's code passes and
  a new module (a new application) is refused, as it should be: adding a module is a restart.
* **The dispatch table is rebuilt after a hot load.** `BezgelorWorld.HotDeploy` calls `Bezgelor.Hooks.rebuild/0`
  after loading; filters are always called fully qualified (`Module.filter/3`), so a zone runs the new code at its
  next call. The module's `:persistent_term` caches follow the loader's existing rule (cleared under `{Module, ...}`
  keys, recomputed on use).
* **Rollback is the hot deploy's own:** on a failed health check it loads the previous modules again, and only if
  that fails restarts the previous release.

**State and versions.** The hot deploy never migrates process state; a module change that would need it is
classified RESTART. So `migrate_state/2` is dropped from the behaviour. Module data lives in its own tables, its
ETS tables (rebuilt from its database on start) and its processes; never in zone state. Old and new code coexist for
a moment (a call already in the old code finishes there); payload structs belong to the hook API, which a hot
deploy cannot change, so both versions understand them.

**Migrations** follow core's rule: they run when a release is activated (the restart path), never in a hot load.
Enabling a module whose migrations have run is a runtime action.

**Runtime enable, disable and settings changes** load no code and need no restart (3.6). That is the "hot" an
admin uses day to day; code changes come through `deploy.sh hot`, which stays a deploy step, outside the portal.

No release upgrades (relup and appup files for the whole umbrella), settled.

### 4.2 Uploading code to a running server (not supported)

A portal page that accepts a module (a `.beam`, an `.ez` archive, source to compile) and loads it is **remote
code execution by design**:

* **No sandbox on BEAM.** Loaded code runs with the server's full rights: it can read the environment
  (database password, `SECRET_KEY_BASE`, `EVENTS_IP_SALT`), query every account through `BezgelorDb.Repo`, run
  shell commands (`:os.cmd/1`), open network connections, change or delete the audit log, and halt the node.
  Elixir and Erlang have no capability system that can stop this; tricks such as checking for forbidden calls in
  the bytecode are bypassed by `apply/3` with computed names.
* **It widens who can do that.** Today, running arbitrary code on the server takes SSH access and the release
  cookie. With upload it takes an admin session in a web application: a phished or reused admin password, a
  stolen session cookie, an XSS or CSRF bug in the portal, or a malicious "community module" an admin is talked
  into installing. The portal's admin actions today are bounded and audited; upload would make a portal
  compromise unbounded and able to erase its own traces.
* **Signing does not fix it.** If the server accepts only modules signed by a key that is not on the server,
  that is a deploy pipeline with extra steps; if the key is on the server, an attacker with the server can sign.

The line we draw is the one "Reload scripts" already follows: **the portal may load code the deploy put on
disk; it may never supply code.** For a self-hoster on their own machine nothing is lost: copying a module into
`modules/` and rebuilding is the install.

### 4.3 The runtime scripting alternative

AzerothCore's community often uses **Eluna** (Lua scripts reloadable in game; section 2.6) instead of C++
modules. On BEAM the equivalent would be **Luerl** (Lua implemented in Erlang), which can be sandboxed far better
than native code (no file, OS or network access unless given). Settled: later, if ever. The hook API is what
matters: as ALE is a module that re-dispatches AzerothCore's hooks into Lua, a Lua layer here would be one module
that consumes the same versioned hooks, never a second API.

**Runtimes, checked 2026-12-14.** [Luerl](https://github.com/rvirding/luerl) is Lua 5.3 written in Erlang (v1.5.1,
December 2025). [tv-labs/lua](https://github.com/tv-labs/lua) reached 1.0 in July 2026 (1.0.2 on 2026-07-29) and
describes itself as a Lua VM implemented in Elixir; its docs say it blocks io, file, os, require and load by default.
Both are interpreters, much slower than compiled Elixir, so the Lua module would be limited to cold and async hooks,
never the hot or warm ones. It is also the only route by which uploaded code could ever be safe, because a Lua
sandbox exists and a BEAM module has none.

---

## 5. The five v1 modules

### 5.1 XP rates (`bezgelor_mod_xp_rates`)

AzerothCore equivalents: `mod-individual-xp`, and the server-wide `Rate.XP.*` settings.

**Hooks:** `xp_award` (filter, warm), `player_login` (event, to warm the cache), command `xp`.

**Settings:** `realm_rate` (1.0 to 10.0), `per_player` (on or off), `max_player_rate`, `reasons` (which XP
sources it multiplies: kills, quests, events, exploration; GM grants never).

**Data:** `mod_xp_rates.player_rates (character_id, rate, updated_at)`.

```elixir
@impl true
def filter(:xp_award, %XpAward{reason: reason} = a, ctx) do
  if reason in Settings.reasons(ctx.realm) do
    rate = Rates.for(ctx.character_id, ctx.realm)          # ETS read; falls back to realm_rate
    %{a | amount: round(a.amount * rate), modifiers: [{:xp_rates, rate} | a.modifiers]}
  else
    a
  end
end

@impl true
def handle_event(:player_login, %{character_id: id}, state), do: {Rates.warm(id), state}  # DB read, ETS write
```

`/c xp` shows the rate; `/c xp 3` sets it when `per_player` is on (bounded by `max_player_rate`, 1.0 to turn it
off). At level 50 there is nothing to multiply.

**Rested XP (decision 5).** Today a kill or quest earns its XP plus a rested bonus of 50% of it, paid from the
character's rest pool until the pool is empty (`Quest.Experience.grant/5`). The hook sits before that bonus, so:

| Rate x3, a kill worth 100 | Without the module | With it |
|---|---|---|
| Earned | 100 | 300 |
| Rested bonus (+50%) | 50 | 150 |
| Pool drained by | 50 | 150 |

The total XP a full pool gives is the same either way; at x3 it is spent three times faster, and the "+50%
rested" the client shows stays true. A module that wants rested XP to last longer would filter the pool's
accrual instead, a hook it can ask for when it exists. So this is the module's behaviour, not a core decision.

### 5.2 Account-wide achievements (`bezgelor_mod_account_achievements`)

AzerothCore equivalent: `mod-account-achievements`.

Today achievements belong to a character. This module makes a completion on one character count for every
character of the account on the realm. It is a deliberate departure from per-character progress, and the
player portal's module list says so.

**Hooks:** `achievement_completed` (event), `progress_loaded` (filter, cold, in the character's progress tracker
at login).

**Settings:** `exclude` (categories never shared: realm firsts, class- and path-specific achievements, PvP
ratings), `share_titles` (on or off), `backfill_on_enable`.

**Data:** `mod_account_achievements.completions (account_id, achievement_id, first_character_id, completed_at)`.

```elixir
@impl true
def handle_event(:achievement_completed, %{account_id: acc, character_id: ch, achievement_id: id, at: t}, s) do
  unless Settings.excluded?(id), do: Completions.record(acc, id, ch, t)   # insert, on conflict nothing
  {:ok, s}
end

@impl true
def filter(:progress_loaded, %ProgressLoaded{account_id: acc} = p, _ctx) do
  shared = Completions.for_account(acc) |> Enum.reject(&(&1.id in p.completed_ids))
  %{p | grants: p.grants ++ Enum.map(shared, &{:grant, &1.id, &1.completed_at, source: :account})}
end
```

Core turns the `grants` into normal `Progress` grants (rows, packets, titles if `share_titles`), so the client
sees ordinary completed achievements. Realm-first checks (`Store.completed_by_others?/2`) ignore rows granted
with `source: :account`, which needs a `source` column on `achievements` (a small core change, useful beyond this
module). Backfill on enable reads existing completions of every account once, in the module's process, in
batches.

**Completions only, or progress too (decision 3).**

| | Completions only (v1) | Shared criteria progress |
|---|---|---|
| What players get | Anything done once counts on every character | Also: "kill 1,000 Skeech" adds up across alts |
| Data and load | One row per account and achievement, written at completion | A counter per account and criterion, written on every kill, quest or gather that feeds one |
| Rules | One: done is done | Per criterion type: counters add, checklists (bitmasks) merge, "reach level X" takes the best, "in one run" or "without dying" cannot be shared at all |
| Client | Completed achievements are sent today | In-progress updates are held back from the client today (they crashed it), so shared progress would be invisible until that encoding is fixed |
| Hooks | `achievement_completed`, `progress_loaded` | Also a warm `criteria_progress` filter |

Recommendation: completions only for v1. It is what the player asked for in practice, it costs nothing at play time,
and it has one rule. Shared progress is worth doing once in-progress achievements reach the client again, as a
second version of the module with the `criteria_progress` hook.

### 5.3 Dungeon and raid scaling (`bezgelor_mod_dungeon_scaling`)

AzerothCore equivalents: `mod-autobalance` (scales health, damage and rewards with the number of players),
`mod-solocraft` (buffs players instead).

**Hooks:** `instance_created` (filter, cold), `creature_spawn_stats` (filter, warm); optionally `loot_rolled` and
`xp_award` to scale rewards down with difficulty.

**Settings:** which instances (all dungeons, a list, or excluding raids), `level_mode` (scale creatures to the
group's level using the existing level-scaling flag, or keep the instance's level), a curve per group size for
health and damage (for example 1 player: 25% health, 40% damage), `reward_scale`.

```elixir
@impl true
def filter(:instance_created, %InstanceCreated{kind: :dungeon} = i, ctx) do
  if Settings.applies?(i.world_id, ctx.realm),
    do: %{i | forces_level_scaling: true, scale: Curve.for(i.group_size), capacity: i.group_size},
    else: i
end

@impl true
def filter(:creature_spawn_stats, %SpawnStats{instance: %{scale: s}} = st, _ctx) when s != nil,
  do: %{st | health_mult: st.health_mult * s.health, damage_mult: st.damage_mult * s.damage}
def filter(:creature_spawn_stats, st, _ctx), do: st
```

It reuses what exists: `WorldForcesLevelScaling` from `Instances.Rules.settings/1`, level as a `stat_override`,
and the `{:set_max_health, ...}` and `{:set_damage_scale, ...}` actions. Mentor, when it is built, should use the
same scaling seam rather than its own.

**Fixed at creation (decision 4, settled).** The scale is set once, when the instance is created, from the size
of the group that creates it (every member, whether or not they have zoned in yet), and it never changes for the
life of that instance: no rescaling mid-run, in or out of combat. An instance scaled for N players **admits N**:
someone who joins the group afterwards cannot enter it, so "enter alone, then invite four" cannot happen; the group
resets or starts a new instance at its new size. That one rule removes the hook on roster changes, the live
rescale action and every mid-run exploit. (Fixing the scale at creation is Kaihanga's decision; the "admits N" rule
is this design's, and easy to change.)

An example, with a dungeon tuned for five and a curve giving one player 25% health and 40% damage (illustrative):

| Moment | Live rescale (AzerothCore's autobalance) | Fixed at creation |
|---|---|---|
| Ana creates the instance alone | Every creature at the 1-player scale | The same, and the instance admits one |
| She pulls the first boss | Boss at the 1-player scale | Same |
| Four friends join her group mid-fight | They zone in; the boss jumps to the 5-player scale with the same health percentage and hits 2.5 times harder | They cannot enter; the run stays hers. To play together they reset and create a 5-player instance |
| Someone leaves a 5-player run | Creatures shrink: a group can shed players to make a fight easier | Nothing changes; the run stays at 5 |

Live rescale is what autobalance does whenever a player enters or leaves the map, and it is the source of its
known troubles: fights that change under the players, stat resets fighting with other modules (#225), and
creatures it holds onto across ticks (#222).

### 5.4 Auction bot (`bezgelor_mod_auction_bot`)

AzerothCore equivalents: `mod-ah-bot`, `mod-ah-bot-plus` (configurable listings, rule-based pricing, a buyer that
ranges from fair to stingy). For solo and small realms, where the market is empty because nobody else is selling.

WildStar has two markets, and both exist in Bezgelor (`BezgelorWorld.Marketplace`): the **commodity exchange**
(buy and sell orders for stackable goods: crafting materials, runes, consumables) and the **auction house**
(single items, bids and buyouts). In v1 the seller serves the commodity exchange only and the buyer both markets
(see "As built" below).

**Hooks:** `market_listed`, `market_traded` (events). **API:** module characters, the market API, `mint/3`.

**Settings:** which markets; listings per cycle and cycle length (ah-bot-plus adds 75 per tick); target stock per
category and quality (commodities by tradeskill tier, gear by level band); price rule (the item's vendor value,
`Vendor.item_value/1`, times a multiplier per quality and level band); the buyer's temperament (off, fair,
stingy) and the most it pays as a share of fair value; the daily mint caps for items and credits.

```elixir
@impl true
def hooks, do: [event: [:market_listed, :market_traded]]

# The seller: its own timer, never in a zone.
def handle_info(:cycle, %{seller: who} = s) do
  for want <- Stock.shortfall(s.settings), Api.mint(:item, want, s) == :ok do
    case want.kind do
      :commodity -> Api.Market.place_order(who, %{side: :sell, item: want.item, count: want.count, price: Price.of(want)})
      :gear -> Api.Market.post_auction(who, %{item: want.item, buyout: Price.of(want), bid: Price.min_bid(want)})
    end
  end
  {:noreply, schedule(s)}
end

# The buyer: reads player listings, buys what is fairly priced.
@impl true
def handle_event(:market_listed, %{seller_id: sid, item_id: item, price: p} = l, s) when sid != s.seller_id do
  if Buyer.wants?(l, Price.fair(item), s.settings), do: Api.Market.buy(s.seller, l)
  {:ok, s}
end
```

Notes: the seller's items and the buyer's credits are minted, so the module is an economy faucet by design; the
daily caps and the `source` on every event keep it measurable. Proceeds of the seller's sales go to its module
character and leave the economy.

**Settled (2026-12-17): the markets are shared between factions, so there is one seller.** From the client's own
data: no marketplace packet (`marketplace_packets.ex`) carries a faction field; no marketplace Lua file of the
client (`MarketplaceAuction`, `MarketplaceCommodity`, `MarketplaceListings`, `MarketplaceCREDD`) refers to a
faction or a realm; the client's search filter `equippable_by` takes a faction, which a shared list needs and a
per-faction one would not; and `BezgelorDb.Marketplace` has no faction column. The bot uses one module character.

**As built (differences from the sketch above):**

* Items are created by the market call that sells them (`place_order`, `post_auction`), inside the order's own
  transaction, so an item never exists outside an order or a listing and a refused order counts nothing against the
  cap. `mint/3` mints credits only (a buyer's money, a listing fee). A module character has no bag to hold an item
  in. Settled 2026-12-17.
* The seller sells commodities only in v1: it keeps the commodities named in its settings stocked on the commodity
  exchange. The buyer buys from both markets (an auction at its buyout, a commodity sell order in full), limited by
  the `markets` setting. Listing gear on the auction house, with target stock by level band, is a later item.
  Settled 2026-12-17.
* The calls take the module's context (`%{module: id, settings: map}`) and the character, and the daily caps are
  the settings `mint_items_per_day` and `mint_credits_per_day`; a module with no cap in its settings mints nothing.
* The economy events carry `source: :module` and `module: id` (two fields, not a tuple).
* The market's access rules for players (the entitlement, an open broker window) and a player's order and listing
  limits do not apply to a module character; the mint caps bound it.

### 5.5 Rune broker (`bezgelor_mod_rune_broker`)

AzerothCore equivalent: `mod-npc-enchanter` (an NPC that enchants gear). WildStar's counterpart of enchanting is
**runes**: gear has rune slots, runes are made with the Runecrafting tradeskill, and slotting works anywhere
(`BezgelorWorld.Runecrafting`: install, clear, add a slot, reroll). What a solo player lacks is the runes, so the
convenience is a vendor that sells them.

**Hook:** `vendor_stock` (filter, warm). **Settings:** which vendors carry them (by creature id: the capitals'
runecrafting vendors by default), which runes (by element, tier and level band), and the price multiplier over
the rune's vendor value.

```elixir
@impl true
def filter(:vendor_stock, %VendorStock{creature_id: id} = v, ctx) do
  if id in Settings.vendors(ctx.realm),
    do: %{v | items: v.items ++ Runes.for_sale(ctx.realm)},   # cached list, ETS read
    else: v
end
```

The client's vendor window, purchase and buyback already work (`BezgelorWorld.Vendor`), so nothing new reaches the
client. It is also the first module built from one filter and no processes: the smallest useful module, and the
template's second example. A broker NPC of its own, with its own dialog options, is not proposed: WildStar's
dialog menus come from client data, and whether the server can add options without client changes is not checked.

---

## 6. Bots: core, extended through modules

Settled with Kaihanga (2026-12-14): bots are a first-class part of the server, not a module. The bot system has its
own supervision, data, admin, budgets and API, and its design belongs to the bots spec. This section only defines
the edges between the two.

Two of the player's requests land here: **player bots** (AzerothCore's `mod-playerbots`) are the bot system
itself (`docs/plans/2026-12-14-player-bots-spec.md`), and **language-model chat for bots** (`mod-ollama-chat`) is a
brain, or a chat extension of one, on the bots spec's Bot Link. It needs opt-in and a plain notice (players' chat
goes to a model service), a local model as the default, a budget for its load, and a filter on what it says in
public chat.

### 6.1 What the bot system exposes to modules

Through `bot_extensions/0`, a module may contribute:

* **strategies**: modules implementing the bot system's strategy behaviour (the existing
  `EncounterSim.Strategy`, 11 callbacks, is the seed), for example a better healer for one dungeon;
* **personalities**: data that tunes a bot's choices and manners (pace, risk, chattiness, role preference);
* **behaviours**: activities a bot can be given (gather, run a dungeon role, do dailies), each a state machine
  the bot system schedules;
* **events about bots** (`bot.spawned`, `bot.died`, `bot.left_group`) through the normal event hooks.

The bot system, not the module, owns scheduling and budgets: a module's strategy is called inside the bot's
budget and is disabled by the same rules as a filter that overruns.

### 6.2 What bots need from core (for the bots spec)

These are core seams the bot system uses directly, not module hooks (several exist in part today):

* a **session without a socket**: a character logged in and driven by a process, through the same handlers a
  client's packets reach (the `TestClient` and DayOne bot do this over a real socket today);
* **perception**: a read-only snapshot of what a character can see, as `Zone.Instance.command_snapshot` gives
  `!why` and `!progress`;
* **actions** through the client's own paths: move, cast, interact, loot, accept quests, resurrect;
* **social signals** to a bot: group invites, whispers and party chat, trade and duel requests, ready checks,
  Group Finder offers;
* **budgets**: bot thinking counted per zone, with a cap per zone and per realm, measured like the tick.

Hooks 6 to 9 (login, level up, kill, instance roster) serve bots and modules alike; nothing here should be a bot-only fork of
core, which is how AzerothCore's playerbots ended up needing a patched core (section 2.5).

---

## 7. Build order

1. Core: `Bezgelor.Module` behaviour, `Bezgelor.Hooks` dispatch table, `apps/bezgelor_modules` and the manifest,
   `module_settings` and `module_realms`, the Modules admin page and the player portal's module list, the
   command registry.
2. Hooks 1 to 5, 13 and 14, the module characters, market and mint API, and the five v1 modules, each with
   `ModuleCase` and zone tests.
3. Testing kit: generator, fixtures, `mix bezgelor.module.check`, the `modules` test group.
4. Module apps in the hot deploy classifier and `bezgelor-release hot`; dispatch table rebuilt after a hot load.
5. Hooks 6 to 11 as modules need them; hook 12 behind its benchmark.
6. Documentation for module authors (`docs/modules/`); dred.bezgelor.com with addon and module listings, the
   compatibility CI job and `mix bezgelor.module.add`.

---

## 8. Sources

AzerothCore: [the modular structure](https://www.azerothcore.org/wiki/the-modular-structure),
[create a module](https://www.azerothcore.org/wiki/create-a-module), [catalogue](https://www.azerothcore.org/catalogue.html),
[core](https://github.com/azerothcore/azerothcore-wotlk) (`ScriptMgr.h`, `ScriptDefines/`, `modules/CMakeLists.txt`,
`UpdateFetcher.cpp`, `doc/changelog/master.md`), PRs [#18672](https://github.com/azerothcore/azerothcore-wotlk/pull/18672)
(enabled hooks), [#21020](https://github.com/azerothcore/azerothcore-wotlk/pull/21020) (PlayerScript rename),
[#27544](https://github.com/azerothcore/azerothcore-wotlk/pull/27544) (module databases);
[skeleton-module](https://github.com/azerothcore/skeleton-module), [mod-individual-xp](https://github.com/azerothcore/mod-individual-xp),
[mod-account-achievements](https://github.com/azerothcore/mod-account-achievements),
[mod-autobalance](https://github.com/azerothcore/mod-autobalance) (issues #222, #225; PRs #204, #229),
[mod-solocraft](https://github.com/azerothcore/mod-solocraft), [mod-transmog](https://github.com/azerothcore/mod-transmog),
[mod-anticheat](https://github.com/azerothcore/mod-anticheat), [mod-ah-bot](https://github.com/azerothcore/mod-ah-bot),
[mod-ale](https://github.com/azerothcore/mod-ale), [mod-playerbots](https://github.com/mod-playerbots/mod-playerbots) and its
[core fork](https://github.com/mod-playerbots/azerothcore-wotlk). Also [TrinityCore](https://github.com/TrinityCore/TrinityCore)
and [NexusForever](https://github.com/NexusForever/NexusForever) (`Source/NexusForever.Script*`).

Bezgelor (this repository, read 2026-12-14): `apps/bezgelor_world/lib/bezgelor_world/script.ex`, `script/registry.ex`,
`zone/instance.ex`, `zone/player_quests.ex`, `zone/instance_hooks.ex`, `zone/script_hooks.ex`, `instances/rules.ex`,
`progress/{engine,tracker,store,feed}.ex`, `spell/damage_calculator.ex`, `zone/loot.ex`, `loot/settings.ex`,
`handler/client_chat_handler.ex`, `apps/bezgelor_events/lib/bezgelor/events.ex`, `encounter_sim/strategy.ex`,
`apps/bezgelor_portal/lib/bezgelor_portal_web/router.ex`, `scripts/bench_tick_overhead.exs`,
`docs/plans/2026-10-11-event-stream.md`, `docs/design/player-commands.md`.
