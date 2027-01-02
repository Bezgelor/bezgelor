# Observability

How to see what the server is doing: logs, telemetry events, metrics, the
portal pages, health and alerts (master plan foundation F9). Design notes and
measurements: `docs/research/2026-10-11-observability.md`.

## Where to look

| What | Where | Needs |
|---|---|---|
| Live charts: zone tick times, players, gameplay rates, queues, VM | portal `/admin/metrics` | `server.view_metrics` |
| Saving player progress: write-behind queue, oldest queued write, lag, retries, dropped writes | portal `/admin/metrics`, card "Saving player progress"; `write_behind` in `/health` | `server.view_metrics` |
| Everything else (every metric, request logger, processes, ETS, Ecto stats) | portal `/admin/dashboard` (Phoenix LiveDashboard) | `server.view_metrics` |
| Log level per subsystem | portal `/admin/logging` | view `server.view_metrics`, change `server.set_log_levels` |
| Database: the wait for a pool connection and the query time (p50, p95, max over the last 4,096 queries; p95 over the last 30 minutes), the share of queries that waited, the pool size | portal `/admin/insights`, card "Database: pool wait and query time" | `stream.view` |
| Client messages that have no handler, ranked by the connections that sent them | portal `/admin/insights`, card "Client messages without a handler" | `stream.view` |
| Prometheus metrics for a local agent | `GET http://127.0.0.1:$METRICS_PORT/metrics` (off unless `METRICS_PORT` is set; [Prometheus endpoint](#prometheus-endpoint)) | none (loopback only) |
| Alerts | banner on `/admin` and `/admin/metrics`; `[Alert]` warnings in the log | `server.view_metrics` |
| Grafana dashboards, when a Grafana server is set up | portal `/admin/grafana/` ([Grafana in the admin area](#grafana-in-the-admin-area)) | `server.view_metrics` (Viewer); `server.manage_monitoring` as well (Admin) |
| Health | `GET :4002/health` (JSON, 503 when down), `GET :4002/health/live`, `scripts/health.sh` | none |
| Logs | console, `logs/dev.log` (dev), JSON lines in production (`LOG_FORMAT=json`) | |

Run `mix run apps/bezgelor_db/priv/repo/seeds.exs` after pulling this change:
it adds the two permissions and gives the Admin role `server.view_metrics`
(Super Admin has every permission).

## Logging

### Format and metadata

Every feature logs with a `[Feature]` tag at the start of the message:
`info` for player-visible state changes, `warning` for refused requests (with the
reason), `debug` for packet detail.

`Logger.metadata` carries the context of a line:

| Key | Set by | Console shows |
|---|---|---|
| `conn_id` | each connection (`Connection.start_session`) | value |
| `account` | world auth | value (the email) |
| `char`, `character_id` | character select (and chat/social/mail handlers) | `char` as value |
| `zone_id`, `instance_id` | each `Zone.Instance` on init | `zone=3/1` |
| `service` | realm-wide services: world manager, group, mail, presence, friends, moderation, realm monitor, metrics, alerts | `svc=mail` |
| `script` | the zone script hook while it runs | `script=Kraggar` |

Console line: `2026-10-11 07:04:44.767 [warning] [Loot] refused | acct@x, Tester, c1, zone=3/1`.
The keys the console and the JSON formatter can see are listed in
`config/config.exs` (`config :logger, :default_formatter, metadata: [...]`).

### JSON output (production)

Set `LOG_FORMAT=json` (read in `config/runtime.exs`) for one JSON object per
line, formatted by `BezgelorCore.LogFormatter.JSON`:

```json
{"time":"2026-10-11T07:04:44.767123Z","level":"warning","message":"[Loot] refused: full_bags","feature":"Loot","zone_id":3,"instance_id":1,"character_id":42,"char":"Tester","module":"BezgelorWorld.Zone.Loot","function":"BezgelorWorld.Zone.Loot.refuse/4","pid":"#PID<0.512.0>"}
```

`feature` is the leading `[Tag]` of the message; every other key is logger
metadata. `LOG_LEVEL=debug|info|notice|warning|error` sets the primary level in
production (default `info`, `config/prod.exs`). At `debug` the line of a crash also
prints the state of the process, and a website page's state can hold what was typed
into its form, a password too: set it for a short time, and treat such a log as secret.

To write JSON without the environment variable:

```elixir
config :logger, :default_formatter,
  format: {BezgelorCore.LogFormatter.JSON, :format},
  metadata: :all
```

### Levels per subsystem

`BezgelorWorld.Telemetry.LogLevels` groups module namespaces into subsystems
(packets, handlers, zone loop, spells, scripts, loot, mail, social, progression,
quests, groups, duels, auth/realm, database, game data, portal) and sets a level
for a subsystem with `Logger.put_module_level/2`, so one subsystem can be set to
`debug` while the rest stays at `info`. The portal's Logging page does this at
runtime and writes an audit entry (`logging.set_level` / `logging.set_global`)
with the previous level. From a console: `BezgelorWorld.Telemetry.LogLevels.set(:spells, :debug)`.
Runtime changes last until restart; defaults are `config :bezgelor_world,
:log_levels, [packets: :info]` (set in `config/dev.exs`: per-packet debug lines
are off by default so the console and `logs/dev.log` stay readable).

## Telemetry catalogue

**One taxonomy (F12).** Player and game-system events are emitted with
`Bezgelor.Events.emit/2` (the game event stream, `apps/bezgelor_events`), which
stores them and fires the `:telemetry` event of the same name
(`quest.completed` → `[:bezgelor, :quest, :completed]`). The list of those names
is `Bezgelor.Events.Taxonomy` (catalogue in
`docs/research/2026-10-11-event-stream.md`); the tables below keep the
performance spans and the feature-internal counters that are telemetry only.
The polled performance events (`zone.population`, `world.online`,
`connection.queues`, `packet.totals`, `vm.system`) are emitted through the
stream too, which keeps their per-minute count, mean, min and max in
`event_rollups` forever.

Convention: `[:bezgelor, :<feature>, :<event>]` (the database app's own events: `[:bezgelor_db, ...]`, as Ecto's), the feature in the singular;
counts are `%{count: n}`; durations are native time units (convert with
`System.convert_time_unit/3`); `zone_id` is the world id. Tested by
`BezgelorWorld.Telemetry.EventNamesTest`. Spans (`:telemetry.span/3`) emit
`:start`, `:stop` and `:exception` with the span name as prefix.

### Performance (spans and polled)

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:bezgelor, :zone, :tick, :start / :stop / :exception]` | span (`duration`) | `zone_id`, `instance_id`; stop: `players`, `creatures`, `queue_len`, `lateness_us` (how long after its due time the tick started; `nil` when unknown) | `Zone.Instance` (250 ms tick) via `Telemetry.Observe.zone_tick/3` |
| `[:bezgelor, :zone, :slow_message]` | `duration_us`, `queue_len`, `reductions`, `gcs`, `full_sweep`, `heap_words` (the zone process's own work and garbage collection during the message) | `zone_id`, `instance_id`, `kind` (`{:cast \| :call \| :info, tag}`) | `Zone.SlowMessages`, for a message the zone took 250 ms or more over (`:zone_slow_message_ms`); also logged as `[ZoneSlow]` |
| `[:bezgelor, :zone, :slow_tick]` | `duration_us` (the tick), the time of each of its parts: `creature_tick_us`, `units_us`, `casts_us`, `scripts_us`, `auras_us`, `players_us`, `loot_us`, `player_views_us`, `other_us` (they add up to `duration_us`); and, while `Zone.SlowMessages` is on, the zone's messages since the tick before: `view_diff_us`/`_count`, `relay_us`/`_count`, `enter_us`/`_count`, `messages_us`/`_count`; and, while `Telemetry.SysMonitor` runs, its process's garbage collections longer than `count_gc_ms` (10) since the tick before, up to this tick's end: `full_gcs`, `full_gc_ms`, `small_gcs`, `small_gc_ms` (on the line as `long clean-ups`, when there are any) | `zone_id`, `instance_id`, `players`, `creatures` | `Zone.TickPhases`, for every tick of 40 ms or more (`:zone_slow_tick_ms`, `ZONE_SLOW_TICK_MS`); also logged as `[ZoneSlow] zone W/I: tick took ...`, at most once per zone every 10 s (`:zone_slow_tick_log_every_ms`, `ZONE_SLOW_TICK_LOG_EVERY_MS`), the line counting the slow ticks in between (`+N more slow ticks since the last line`); when a stretch ends before the next line, the count is logged once no slow tick came for that time (`[ZoneSlow] zone W/I: N more slow ticks since the last line; none for S s since`) |
| `[:bezgelor, :sysmon, :long_gc \| :long_schedule \| :large_heap \| :busy_dist_port]` | `duration_ms` (the collection or the run), `heap_words` | `pid`, `name` (`"zone 51/1"`, a registered name or the initial call), `info` | `Telemetry.SysMonitor`, for a collection or a scheduler run of `long_gc_ms` / `long_schedule_ms` (default 100) or more, a heap over `large_heap_words`, or a blocked distribution port (`config :bezgelor_world, :sys_monitor`); also logged as `[SysMon]` |
| `[:bezgelor, :zone, :creature_tick, :start / :stop / :exception]` | span (`duration`) | `zone_id`; stop: `casts` | `Observe.creature_tick/2` around `Zone.Creatures.tick/4` |
| `[:bezgelor, :packet, :encode]` | `duration`, `bytes` (1 packet in 64) | `opcode` | `Connection`, via `BezgelorProtocol.PacketStats` |
| `[:bezgelor, :zone, :population]` | `players`, `creatures`, `queue_len`, `tick_p50_ms`, `tick_p95_ms`, `tick_max_ms`, `lateness_p95_ms`, `lateness_max_ms` | `zone_id`, `instance_id` | poller, 10 s |
| `[:bezgelor, :world, :online]` | `players`, `zones` | | poller |
| `[:bezgelor, :connection, :queues]` | `count`, `total`, `max` (mailbox lengths of connections) | | poller |
| `[:bezgelor, :packet, :totals]` | `packets`, `bytes` | | poller |
| `[:bezgelor, :vm, :system]` | `process_count`, `port_count`, `schedulers_online`, `ets_tables`, `atom_count` | | poller |
| `[:vm, :memory]`, `[:vm, :total_run_queue_lengths]` | VM numbers | | `telemetry_poller` defaults |
| `[:bezgelor_db, :repo, :query]` | `total_time`, `queue_time`, `query_time`, `decode_time` | `source`, `query` | Ecto |
| `[:bezgelor_db, :write_behind, :written]` | `duration_ms` (the job), `lag_ms` (queued to committed) | `tag`, `character_id`, `what`, `batch_size` | `BezgelorDb.WriteBehind.Writer`, per job, after its batch commits |
| `[:bezgelor_db, :write_behind, :retried]` / `:dropped` | `count` | `tag`, `character_id`, `what` (`dropped`: `reason`) | the writer: a job failed and is retried; a job failed its last attempt |
| `[:bezgelor_db, :write_behind, :session]` | `count` | `tag`, `result` (`:hit` served from memory, `:miss` read from the database, `:stale` a fill or a put refused because a write came between) | `BezgelorDb.WriteBehind.session_read/2`, `session_fill/4`, `session_put/4`; the totals are in `BezgelorDb.WriteBehind.Stats.snapshot/1` (`session`) |
| `[:bezgelor_db, :write_behind, :flush]` | `duration_ms` (time waited) | `character_id` | `BezgelorDb.WriteBehind.flush/3` when something was queued |

### Gameplay counters

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:bezgelor, :session, :world_entered]` / `[:bezgelor, :session, :logout]` (stream) | `count` | `character_id`, `account_id`, `reason`, `played_s` | world entry handler, `Connection.leave_world/2` (was `social.login`/`logout`) |
| `[:bezgelor, :combat, :cast]` (stream, rollup) | `count` | `character_id`, `zone_id` | `CastSpellHandler` (client cast requests; was `spell.cast_request`) |
| `[:bezgelor, :combat, :damage_dealt]` / `:damage_taken` / `:healing` (stream, rollups) | `amount` (dealt: overkill excluded) | `character_id`, `zone_id`, target or source | `Zone.EventHooks` (was `combat.damage`, creatures only) |
| `[:bezgelor, :combat, :kill]` (stream) | `count` | `zone_id`, `creature_id`, `participant_character_ids` | `Zone.EventHooks.killed/4` |
| `[:bezgelor, :combat, :death]` (stream) | `count` | `zone_id`, `killer_type` | `Zone.EventHooks.died/3` (real player deaths; a duel defeat is not one) |
| `[:bezgelor, :quest, :completed]` (stream) | `count` | `character_id`, `quest_id` | `Zone.PlayerQuests` (the quests-completed counter) |
| `[:bezgelor, :progress, :event]` | `duration`, `effects` | `kind` | `Progress.Tracker` (its events come from the stream through `Progress.Feed`) |
| `[:bezgelor, :chat, :message]` (stream) | `count`, `length` | `channel`, `recipient_kind` | `ClientChatHandler`, `Whisper` (accepted lines; was `social.chat_line`) |
| `[:bezgelor, :spell, :effect]` | `count` | `type`, `outcome` (`:handled`, `:visual`, `:unhandled`) | `Spell.EffectCoverage.record/1`, every effect row run |
| `[:bezgelor, :spell, :effect, :unhandled]` | `count` | `type` | same, rows with no handler |
| `[:bezgelor, :spell, :aura]` / `:interrupt_armor` | `count` | `spell4_id`, `type` / `cc` | `Zone.Instance` |
| `[:bezgelor, :loot, :drop]` | `count` | `tier`, `source`, `quality`, `creature_id`, `zone_id` | `Zone.Loot` |
| `[:bezgelor, :loot, :tag / :roll / :refused / :pickup / :overflow / :winner / :despawn / :multiplier]` | `count` (`multiplier`: `value`) | zone, action, reason, quality, ... | `Zone.Loot`, `Loot.Settings` |
| `[:bezgelor, :mail, :sent]` | `credits`, `items` | `kind` | `Mail` (player and system mail) |
| `[:bezgelor, :mail, :admin_sent / :pushed / :deleted / :taken / :cod_paid / :returned / :expired / :refused]` | `count`, `credits`, `items` | by event | `Mail`, `Mail.Admin`, `Mail.Service`, `Mail.Expiry` |
| `[:bezgelor, :duel, :requested / :accepted / :started / :left_area / :finished / :refused / :ignore_setting]` | `count` (`finished`: `duration_ms`) | `zone_id`, `duel_id`, `reason`, `cause` | `Zone.DuelHooks`, `DuelHandler` |
| `[:bezgelor, :script, :error]` / `:disabled` | `count` | `module`, `name`, `hook`, `zone_id` | `Zone.Scripts` |
| `[:bezgelor, :script, :hook]` | `duration` | `module`, `name`, `hook`, `type`, `zone_id`, `outcome` | `Zone.Scripts.invoke/5` |
| `[:bezgelor, :script, :loaded / :unloaded / :trigger / :action / :public_event / :cinematic / :reload]` | `count` (`reload`: `modules`, `bindings`) | module, zone, hook, action | `Zone.ScriptHooks`, `Script.Registry` |
| `[:bezgelor, :encounter, :enrage / :reset / :defeated / :phase]` (stream) | `count` | `name`, `phase` | `Script.Encounter` (was `script.encounter.*`) |

### Other features

| Event | Measurements | Metadata |
|---|---|---|
| `[:bezgelor, :social, :whisper / :whisper_failed / :channel_join / :channel_refused / :friend_invite / :friend_added / :friend_invite_answer / :friend_removed / :friend_refused / :gm_whisper / :mute / :unmute / :chat_muted]` | `count` | reason, type, character ids |
| `[:bezgelor, :ability, :changes / :spec_switch / :stance / :respec / :commit / :unlock_spec / :unlock_amp / :tier_points / :admin / :refused]` | `count` + `tiers`, `amps`, `added`, `removed`, `price`, `points` | `zone_id`, `what`, `reason` |
| `[:bezgelor, :progress, :dropped / :error]` | `count` | `kind` |
| `[:bezgelor, :achievement, :completed]`, `[:bezgelor, :title, :granted / :revoked / :set]`, `[:bezgelor, :reputation, :changed]` | `points` / `count` / `delta` | `character_id`, ids (emitted through `Progress.Effects`) |
| `[:bezgelor, :bank, :opened / :slot_bought]`, `[:bezgelor, :repair, :done]`, `[:bezgelor, :durability, :lost]`, `[:bezgelor, :recall, :cast / :bound]`, `[:bezgelor, :pet, :summon]` | `count`, `copper`, `items`, `percent` | `character_id`, ... |
| `[:bezgelor, :portal, :kick / :broadcast / :grant_item / :clear_auras / :ability / :end_duel / :ignore_duels / :progress / :mute / :unmute / :gm_whisper / :close_channel / :reload_scripts / :trigger_script]` | `count` | what the admin did (audit-log twin) |
| `[:bezgelor, :client, :connection / :framerate / :watchdog]` | client-reported RTT, FPS, bytes/s | `character_name` |
| `[:bezgelor, :instance, :created / :entered / :left / :unloaded / :refused / :reset / :lockout / :lockout_reset / :removal]` | `count` | `world_id`, `kind`, `reason`, `result`, `encounter` (`Instances.Manager`, `Instances.Admin`) |
| `[:bezgelor, :alert, :raised / :cleared]` (stream) | `count` | `rule`, `severity`, the abuse key as actor |
| `[:bezgelor, :matching, :queued / :refused / :left_queue / :role_check / :proposal / :accepted / :declined / :match_started / :member_entered / :member_left / :match_finished / :match_closed / :backfilled / :vote_kick]` | `count`, `waited_ms`, `duration_ms` | `match_type`, `map_id`, `world_id`, `reason`, `result`, `party`, `random`, `solo_match` (`Matching.Core`, `Matching.Match`, run by `Matching.Manager`; the game event stream's source for the group finder) |
| `[:bezgelor, :matching, :restart_notice]` | `queued`, `in_matches` | (none) (`Matching.Manager.announce_restart/0`: the world server is stopping or an operator pressed "Announce restart to the queue"; the queue is not kept across a restart) |
| `[:bezgelor, :portal, :matching_announce_restart]` | `count` | (none) (`Portal.matching_announce_restart/0`, audited as `matching.announce_restart`) |
| `[:bezgelor, :pvp, :state / :finished / :objective / :kill / :reward / :deserter]` | `count`, `duration_ms` | `match_id`, `map_id`, `state`, `winner`, `reason`, `objective`, `team`, `score`, `result`, `prestige` (battlegrounds: `Matching.Pvp`, `Zone.PvpHooks`, `Scripts.WalatikiTemple`, `Scripts.HallsOfTheBloodsworn` (objectives: points captured, ejector panels, rounds started and won); the game event stream's `pvp.*` types) |
| `[:bezgelor, :pvp, :death / :wave]` | `count` (the wave: players brought back) | `match_id`, `killed_by_player` (`Zone.PvpHooks`) |
| `[:bezgelor, :alert, :raised / :cleared]` | `count` | `rule`, `severity` |
| `[:bezgelor, :logging, :level_set]` | `count`, `modules` | `subsystem`, `level` |
| `[:bezgelor, :bug, :reported / :cancelled / :refused / :filed / :status_changed / :reply_sent]` (stream) | `count` (+ `length` for reported) | `bug_report_id`, `source`, `area`, `quest_id`, `reason`, `bead_id`, `from`, `to` (never the text; `docs/design/bug-reports.md`) |
| `[:bezgelor, :bot, :asked / :refused / :intent / :attach / :detach / :tier_change / :unreadable / :sign_in_refused]` | `count` | `intent`, `reason`, `result`, `origin`, `from`, `to`, `message` (`BezgelorBots.Body`, `BezgelorBots.Session`; `intent` is the program's own word: never a label) |
| `[:bezgelor, :bot, :population]` | `online`, `hot`, `warm`, `parked`, `waiting`, `programs`, `memory` | (none) (`BezgelorBots.Meter`, once a minute on a server with bots) |
| `[:bezgelor, :bot, :link]` | `latency_ms` | (none) (`BezgelorBots.Session`: a bot program answered a ping, every 15 s) |
| `[:bezgelor, :bug, :sync]` | `count`, `filed`, `adopted`, `changed`, `mailed`, `mail_failed`, `duration_ms` | (none) (`BugReport.Sync.run/1`, every 5 minutes in dev) |

Normalised in F9: `[:bezgelor, :pets, :summon]` is now `[:bezgelor, :pet, :summon]`
(features are singular). Nothing else needed renaming; the event-name lint test
keeps it that way.

## Metrics

`BezgelorWorld.Telemetry.metrics/0` defines the `Telemetry.Metrics` that
LiveDashboard charts at `/admin/dashboard/metrics` (page "bezgelor"):

- **Gameplay:** logins, casts, damage, kills, deaths, quests completed, loot
  drops, mail sent, chat lines, duels, script errors, unhandled spell effects.
- **Performance:** zone tick and creature tick duration (summary per zone: p50,
  p95, max), zone players, creatures and message-queue length, connection send
  queue (longest and total), packets sent, sampled packet frame-and-encrypt
  time, database query and queue time, progression event and script hook time.
- **VM:** memory (total, processes, ETS, binary), processes, run queue, schedulers,
  ETS tables, atoms.

LiveDashboard keeps no history across page loads. The portal's `/admin/metrics`
reads `BezgelorWorld.Telemetry.Store`: ETS counters, a ring of the last 256
tick durations per zone (p50/p95/max) and a history of 360 samples taken every
5 s (30 minutes; the page shows the last 10). Readers never call a zone.

The same store keeps Ecto's `[:bezgelor_db, :repo, :query]` event as two rings of the
last 4,096 queries: `queue_time` (the wait for a connection of the pool, `POOL_SIZE`,
shared by the website, auth and world; only a query that took a connection from the
pool has one) and `query_time` (the database's round trip). `Store.db_stats/0` gives
their p50, p95 and max in ms, the share of checkouts that waited more than 1 ms and the
pool size; every history sample carries it as `db`. The wait is the number to watch:
a query that waits is waiting for the pool, not for Postgres. Per-statement timing is in
`pg_stat_statements` (runbook, "PostgreSQL settings").

## Prometheus endpoint

The portal serves the game server's metrics in the Prometheus text format, for an agent on the same host to scrape and
forward. It is off by default.

```bash
METRICS_PORT=9568 mix phx.server        # dev, or the instance's settings file in a release
curl -s http://127.0.0.1:9568/metrics
```

- **`METRICS_PORT`** (`config/runtime.exs`): the port of the endpoint. Unset or empty: nothing starts and nothing
  listens. A value that is not a port number stops the release. `deploy/env.example` carries it for every instance;
  `bezgelor-instance add` allocates 9568, 9569, ... (`--metrics-port N` sets it) and checks that no other instance
  uses it.
- **Loopback only.** The listener binds `127.0.0.1` (a Bandit listener serving `Peep.Plug`) and the firewall rules do
  not open it. Only `GET /metrics` answers; any other path is a 404.
- **Reporter.** [Peep](https://hexdocs.pm/peep) holds the series in ETS (`BezgelorPortalWeb.Telemetry.Exporter`) and
  aggregates in the process that emits the event, so no process sits between a zone tick and the metric. Measured
  overhead of the zone tick event: about 0.2 microseconds per event on one process (472 ns against 267 ns without
  the handler), with the tick at 4 per second per zone instance.
- **The list.** `BezgelorPortalWeb.Telemetry.export_metrics/0` (`Telemetry.Export`) derives it from the list
  LiveDashboard charts, which does not change.

### No per-instance and no per-player labels

Peep keeps every series it has seen until the node stops, and dungeon and housing instances get a new id each time one
opens. A label with an unbounded set of values would grow the endpoint, the scrape and the store without limit. So:

- No exported metric has `instance_id`, a character, account or player name or id, an IP, or any other label whose
  values are not a small fixed set. Zone gauges are per `zone_id` (the world id), aggregated over the zone's running
  instances by the poller.
- The labels an exported metric may carry are `zone_id`, `server`, `tier`, `channel`, `kind`, `reason`, `match_type`,
  `result`, `type`, `hook`, `route`, `detector` and `rule` (`Telemetry.Export.allowed_tags/0`). A metric with any
  other label is not exported, and a warning is logged at start.
- Left out of the list for that reason: the per-instance zone population gauges (`bezgelor.zone.population.*`, replaced
  by the per-zone gauges below), the client-reported connection, framerate and watchdog statistics (tagged with the
  character name), and the Phoenix socket and channel metrics (tagged with client-chosen event names).
- An abuse detector is exported by detector, as the highest count over its keys. The key (an account, a character or an
  IP hash) is never a label.

### Types and units

Summaries (zone tick, creature tick, packet encode, script hook, progress event, Ecto query and queue time, Phoenix
request time) are exported as histograms with fixed buckets, since Peep has no summaries. The `_duration` and
`_time` metrics keep the unit of the LiveDashboard metric: milliseconds (`zone`, `creature`, Ecto, Phoenix) or
microseconds (`packet`, `script`, `progress`). A sample goes into the first bucket whose bound is above it. Memory
metrics are in megabytes. Counters count since the node started; a restart resets them, which `rate()` and
`increase()` handle.

| Histogram | Bounds |
|---|---|
| `bezgelor_zone_tick_duration` (ms) | 5, 10, 25, 50, 100, 125, 175, 250, 500, 1000 |
| `bezgelor_zone_creature_tick_duration` (ms) | 0.5, 1, 2, 5, 10, 25, 50, 100, 250 |
| `phoenix_endpoint_duration`, `phoenix_router_dispatch_duration`, `bezgelor_bot_link_latency_ms` (ms) | 5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000 |
| `bezgelor_db_repo_query_total_time` (ms) | 1, 2, 5, 10, 25, 50, 100, 250, 500, 1000, 5000 |
| `bezgelor_db_repo_query_queue_time` (ms) | 0.5, 1, 5, 10, 25, 50, 100, 250, 1000 |
| `bezgelor_packet_encode_duration` (us) | 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000 |
| `bezgelor_script_hook_duration`, `bezgelor_progress_event_duration` (us) | 10, 50, 100, 500, 1000, 5000, 10000, 50000, 250000 |

The zone tick bounds put the 125 ms alert threshold and the 250 ms tick period on a bucket edge. The other bounds are
designed values ([designed-values.md](design/designed-values.md#metrics-endpoint)).

### Exported metrics

A span's `.stop` is not part of its name: `[:bezgelor, :zone, :tick, :stop]` is `bezgelor_zone_tick_duration`.

| Metric | Type | Labels | Meaning |
|---|---|---|---|
| `bezgelor_zone_tick_duration` | histogram | `zone_id` | Zone tick time (250 ms budget), all instances of the zone together |
| `bezgelor_zone_creature_tick_duration` | histogram | `zone_id` | Creature AI step of the zone tick |
| `bezgelor_zone_players` | gauge | `zone_id` | Players in the zone, summed over its running instances |
| `bezgelor_zone_creatures` | gauge | `zone_id` | Creatures in the zone, summed over its instances |
| `bezgelor_zone_instances` | gauge | `zone_id` | Running instances of the zone |
| `bezgelor_zone_queue_len` | gauge | `zone_id` | Longest zone process message queue at the last tick, over the instances |
| `bezgelor_zone_tick_p95_ms` | gauge | `zone_id` | Tick p95 over the last 256 ticks, the worst instance (as `Telemetry.Alerts` reads it) |
| `bezgelor_zone_tick_max_ms` | gauge | `zone_id` | Longest tick of the last 256, the worst instance |
| `bezgelor_zone_lateness_p95_ms` | gauge | `zone_id` | Tick start lateness p95, the worst instance |
| `bezgelor_zone_lateness_max_ms` | gauge | `zone_id` | Longest tick lateness, the worst instance |
| `bezgelor_zone_tick_samples`, `bezgelor_zone_lateness_samples` | gauge | `zone_id` | Samples behind the two p95 values; the fewest over the instances (the alert rules need 20) |
| `bezgelor_zone_tick_age_max_ms` | gauge | `zone_id` | Longest time since a running instance of the zone last ticked (a stalled zone: over 5000) |
| `bezgelor_events_dropped_total` | counter | none | Events the event stream dropped (buffer full), since start |
| `bezgelor_events_lost_total` | counter | none | Events the event stream's sink lost, since start |
| `bezgelor_write_behind_oldest_ms` | gauge | none | Age of the oldest queued player-progress write |
| `bezgelor_write_behind_lag_p95_ms` | gauge | none | p95 lag, queued to committed, over the last 5 minutes |
| `bezgelor_write_behind_queued` | gauge | none | Writes queued now |
| `bezgelor_write_behind_dropped_total` | counter | none | Writes dropped after their last attempt, since start |
| `bezgelor_abuse_value` | gauge | `detector` | The detector's highest window count over all keys |
| `bezgelor_abuse_threshold` | gauge | `detector` | The detector's threshold |
| `bezgelor_alert_active` | gauge | `rule`, `zone_id` | 1 while the in-app alert rule fires; 0 after it cleared. `zone_id` is empty for a rule that is not about a zone |
| `bezgelor_session_world_entered_count`, `bezgelor_quest_completed_count`, `bezgelor_mail_sent_count`, `bezgelor_mail_admin_sent_count` | counter | none | Characters entering the world, quests completed, mails sent |
| `bezgelor_session_login_count` | counter | `server` | Account logins |
| `bezgelor_combat_cast_count`, `bezgelor_combat_kill_count`, `bezgelor_combat_death_count`, `bezgelor_duel_started_count`, `bezgelor_script_error_count` | counter | `zone_id` | Casts requested, creatures killed, players killed, duels started, script hook errors |
| `bezgelor_combat_damage_dealt_amount`, `bezgelor_combat_damage_taken_amount` | counter (sum) | `zone_id` | Damage dealt and taken by players |
| `bezgelor_loot_drop_count` | counter (sum) | `tier` | Items and currency dropped |
| `bezgelor_chat_message_count` | counter | `channel` | Accepted chat lines |
| `bezgelor_instance_created_count` | counter | `kind` | Instanced map instances created |
| `bezgelor_instance_refused_count`, `bezgelor_matching_refused_count`, `bezgelor_matching_declined_count` | counter | `reason` | Instance entries refused, group finder requests refused, proposals declined |
| `bezgelor_matching_queued_count`, `bezgelor_matching_proposal_count`, `bezgelor_matching_match_started_count` | counter | `match_type` | Group finder requests queued, proposals made, matches started |
| `bezgelor_matching_match_finished_count` | counter | `result` | Matches finished |
| `bezgelor_spell_effect_unhandled_count` | counter | `type` | Spell effect rows with no handler |
| `bezgelor_bot_population_online`, `_hot`, `_warm`, `_parked`, `_waiting`, `_programs`, `_memory` | gauge | none | Player bots, by how awake they are, those that wait to enter, the connected programs, and the bots' memory in bytes |
| `bezgelor_bot_asked_count`, `bezgelor_bot_attach_count`, `bezgelor_bot_sign_in_refused_count`, `bezgelor_bot_unreadable_count` | counter | none | What bots were asked, bots given to a program, programs not let in, server messages a bot's client could not read |
| `bezgelor_bot_refused_count`, `bezgelor_bot_detach_count` | counter | `reason` | What bots were refused, and why bots left |
| `bezgelor_bot_link_latency_ms` | histogram | none | How long bot programs take to answer a ping |
| `bezgelor_progress_event_duration` | histogram | `kind` | Progression event time |
| `bezgelor_script_hook_duration` | histogram | `hook` | Zone script hook time |
| `bezgelor_packet_encode_duration` | histogram | none | Frame and encrypt time of 1 packet in 64 |
| `bezgelor_db_repo_query_total_time`, `bezgelor_db_repo_query_queue_time` | histogram | none | Database query time and wait for a pool connection |
| `phoenix_endpoint_duration` | histogram | none | Website request time |
| `phoenix_router_dispatch_duration` | histogram | `route` | Website request time by route pattern |
| `bezgelor_world_online_players`, `bezgelor_world_online_zones` | gauge | none | Players online, running zone instances |
| `bezgelor_connection_queues_max`, `bezgelor_connection_queues_total` | gauge | none | Longest and total connection send queue |
| `bezgelor_packet_totals_packets`, `bezgelor_packet_totals_bytes` | counter | none | Packets and bytes sent since start |
| `vm_memory_total`, `vm_memory_processes_used`, `vm_memory_ets`, `vm_memory_binary` | gauge | none | VM memory in megabytes |
| `vm_total_run_queue_lengths_total`, `_cpu`, `_io` | gauge | none | Scheduler run queues |
| `bezgelor_vm_system_process_count`, `_schedulers_online`, `_ets_tables`, `_atom_count` | gauge | none | VM processes, schedulers, ETS tables, atoms |

How the totals are exported: the event stream, the write-behind queue and the abuse detectors keep their own counts, so
the poller reads them every 10 s and emits the cumulative value as a telemetry event
(`[:bezgelor, :stream, :stats]`, `[:bezgelor, :write_behind, :stats]`, `[:bezgelor, :abuse, :detector]`). Peep has no
way to count an externally kept total, so these are `last_value` metrics typed as Prometheus counters
(`reporter_options: [prometheus_type: "counter"]`): the scraped value is the cumulative count, and `increase()` over
it is the number of events in the window. The zone gauges come from `[:bezgelor, :zone, :by_zone]`, emitted by
`BezgelorWorld.Telemetry.Poller.zones/0` every 10 s from the same statistics `Telemetry.Alerts` and `/health` read.
A zone with no running instance gets one last all-zero event (`bezgelor_zone_instances` 0), so its gauges stop showing
old values.

`bezgelor_alert_active` is emitted by `Telemetry.Alerts` at each check (10 s): 1 for every `{rule, zone_id}` firing
(several instances of one zone are one series), and a single 0 for each pair that stopped. A cleared alert therefore
reads 0 and stays at 0; a series is never removed. It exists to compare the in-app alerts with rules evaluated from
the other metrics, and is not needed once those rules are the only ones.

## Health

`GET http://localhost:4002/health` (the API app):

```json
{"status":"ok","build":"3f9c1a2b7e","uptime_seconds":1234,
 "listeners":{"auth":{"status":"up","port":6600},"realm":{"status":"up","port":23115},"world":{"status":"up","port":24000}},
 "database":{"status":"up","latency_ms":2},
 "zones":{"count":4,"players":2,"tick_p95_ms":3.1,"tick_lag_ms":12,"lateness_p95_ms":0.9,"stalled":[]},
 "write_behind":{"queued":3,"oldest_ms":180,"lag_p95_ms":240,"lag_max_ms":610,"retried":0,"dropped":0},
 "alerts":[]}
```

`status` is `down` (HTTP 503) when the database or an enabled listener is down,
`degraded` (HTTP 200) when an alert is active or a zone has stopped ticking,
else `ok`. A server switched off with `start_server: false` shows `disabled`.
`build` is the short git commit the server runs from (`BEZGELOR_BUILD` overrides it; in a release the commit of its `release_info.json`; after a hot deploy the deployed commit; `unknown` when none is available).
`tick_lag_ms` is how far past its 250 ms schedule the most overdue zone is.
`lateness_p95_ms` is the worst zone's tick lateness p95: a tick message carries the
time it is due, and its lateness is how long after that it started (its wait in the
zone's mailbox behind casts, loot and movement). `tick_p95_ms` is execution time only,
so a busy mailbox shows here, not there. `/api/v1/zones` gives each zone instance its
own `tick_p95_ms`, `lateness_p95_ms`, `lateness_max_ms` and `queue_len` (read from the
metrics store, not from the zone).
`write_behind` is saving player progress (`BezgelorDb.WriteBehind.Stats`): jobs
queued now, the age of the oldest, the p95 and worst lag (queued to committed)
of the last 5 minutes, and retries and dropped writes since the server started.
A lag over the threshold or a recent dropped write is an alert, so the report is
`degraded`; `deploy/bin/bezgelor-health` logs it as a warning with the queue and
the dropped count.
`/health/live` returns `OK` with no checks. `scripts/health.sh [--wait SECONDS]`
prints the report and exits 1 when down.

## Alerts

Rules run every 10 s (`BezgelorWorld.Telemetry.Alerts`):

| Rule | Fires when | Default |
|---|---|---|
| `zone_tick_p95` | a zone's tick p95 over its last 256 ticks (at least 20) is above the threshold | 125 ms |
| `zone_tick_lateness` | a zone's tick lateness p95 over its last 256 ticks (at least 20) is above the threshold | 50 ms (`zone_tick_lateness_p95_ms`) |
| `zone_tick_missed` | a zone's worst tick lateness over its last 256 ticks (at least 20) is above the threshold: a whole tick missed | 250 ms (`zone_tick_lateness_max_ms`) |
| `zone_queue` | a zone's message queue at its last tick is over the raise threshold; once raised it clears only under the clear threshold | 100 / 50 (`zone_queue_len`, `zone_queue_clear_len`) |
| `zone_stalled` | a zone has not ticked for | 5 s |
| `script_errors` | script hook errors in the last minute exceed | 5 per minute |
| `events_dropped`, `events_lost` | the event stream dropped events (buffer full) or its sink lost a batch since the last check | any |
| `abuse_*` | a gross abuse detector is over its threshold (`Telemetry.Abuse`, portal `/admin/abuse`) | see `config :bezgelor_world, :abuse` |
| `write_behind_lag` | saving player progress lags: the oldest queued write, or the p95 lag of the last 5 minutes, is over the threshold | 5 s (`write_behind_lag_ms`) |
| `db_pool_wait` | the wait for a database pool connection has a p95 over the threshold across the last 4,096 queries (at least 200 checkouts recorded): the pool is too small, or something holds connections too long. Raise `POOL_SIZE` (the server has 100 connections; Arboria takes its own) or find the long query in `pg_stat_statements` | 50 ms (`db_pool_wait_p95_ms`), 200 checkouts (`db_pool_min_samples`) |
| `write_behind_dropped` | a queued write failed its last attempt and was dropped (the player was told of a change the database never got); stays up for the window | any, 10 minutes (`write_behind_drop_window_ms`) |

A rule that starts firing logs one `[Alert]` warning, emits
`[:bezgelor, :alert, :raised]` and shows as a banner on `/admin` and
`/admin/metrics`; when it stops, an info line and `:cleared`.

A raised `zone_stalled` also logs what the zone's process is doing: two `[ZoneStall]` lines, one second apart
(`BezgelorWorld.Telemetry.StallReport`). The reductions decide more than the status word:

- they rise by many thousands between the two lines: the zone works or loops, and the stack says where;
- they stay almost the same, with the same stack: the zone waits for an answer, and the stack says whose;
- no answer to the look: a collection of a large heap, native code that does not yield, or a machine that does not run
  the process.

The lines hold function names, source lines and numbers, never arguments or player data. There is at most one report per
zone every 10 minutes and 20 zones per check; one line counts the zones left out. A stall of under 15 s can end before a
check sees it. In production a logged stack holds 20 calls (`config :phoenix, :stacktrace_depth`), for exceptions too.

Thresholds:

```elixir
config :bezgelor_world, :alerts,
  zone_tick_p95_ms: 100, zone_stalled_ms: 5_000, script_errors_per_min: 10, check_ms: 10_000
```

## Grafana in the admin area

The portal can show a Grafana server at `https://<site>/admin/grafana/`, signed in with the portal account. Grafana
runs on its own host and is not part of the release. Turning it on:

1. In Grafana's `grafana.ini`, then restart Grafana:

   ```ini
   [server]
   root_url = https://<site>/admin/grafana/
   serve_from_sub_path = true

   [auth.proxy]
   enabled = true
   header_name = X-WEBAUTH-USER
   header_property = username
   auto_sign_up = true
   headers = Email:X-WEBAUTH-EMAIL Name:X-WEBAUTH-NAME Role:X-WEBAUTH-ROLE
   whitelist = <the portal server's address, as Grafana sees it>
   ```

2. Allow Grafana's port (3000 by default) from the portal server only. Grafana believes the `X-WEBAUTH-*` headers of
   any request from a whitelisted address, so nothing else may reach that port.
3. On the portal server, add to `/etc/bezgelor/<i>.env`:

   ```bash
   GRAFANA_UPSTREAM=<grafana host>:3000
   GRAFANA_PATH=/admin/grafana/
   ```

4. Run `bezgelor-instance add <i> --host <site>` again, with the options the instance was created with (`--www`,
   `--auth`): it keeps the settings file, writes the Grafana route into the instance's Caddy site, checks it and
   reloads Caddy. Then `systemctl restart bezgelor@<i>`, which adds the Grafana link to the admin sidebar.
5. Sign in to the portal and open Admin, Server, Grafana.

To turn it off, remove the two lines and repeat step 4.

**Who may open it.** The admin pages' rule (`BezgelorPortalWeb.AdminAccess`): an open account with two-factor
authentication and `server.view_metrics` is a Grafana Viewer; with `server.manage_monitoring` as well (Super Admin
holds it) it is a Grafana Admin. A visitor without a session is sent to the sign-in page and brought back to the
Grafana page afterwards; a signed-in account without the permission gets HTTP 403. Grafana creates the user at its
first visit. The login is `account-<id>`, from the account id, which never changes; the email address is sent
too and can change. Accounts have no display name, so no name is sent and Grafana shows the login.

**How it works.** For every request under `/admin/grafana/`, Caddy first asks the portal, `GET /admin/grafana-auth`
with the visitor's cookie (`forward_auth`). On HTTP 200 it copies the answer's `X-Webauth-User`, `X-Webauth-Email`
and `X-Webauth-Role` onto the request and passes it to `GRAFANA_UPSTREAM`; any other answer goes back to the
visitor. Caddy removes `X-Webauth-*` headers the visitor sent before asking, so a request cannot name its own user
or role. The answers say `Cache-Control: no-store`. The route is the `grafana` block of `deploy/caddy-site.tmpl`,
written only when `GRAFANA_UPSTREAM` is set.

## Adding telemetry to a feature

1. A player or game-system action: add it to `Bezgelor.Events.Taxonomy` and
   `Bezgelor.Events.emit(:name, %{character_id: ..., ...})` at the key action;
   that stores it and fires the telemetry. A feature-internal counter or a
   duration: `:telemetry.execute([:bezgelor, :<feature>, :<event>], %{count: 1}, %{...})`
   (not per packet, not per tick per entity).
2. Log with `Logger` and a `[Feature]` tag; set `Logger.metadata` in the process
   that owns the context.
3. Add the event to the table above. If it should be charted, add a metric to
   `BezgelorWorld.Telemetry.metrics/0`, and a counter in `Telemetry.Store`'s
   `@counter_events` if the portal's metrics page should chart its rate.
4. If your module namespace is new, add it to a subsystem in
   `BezgelorWorld.Telemetry.LogLevels` so its level can be set from the portal.
