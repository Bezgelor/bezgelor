# Game event stream (foundation F12)

Design and the user's decisions: `docs/plans/2026-10-11-event-stream.md`.
This note records what was built, the final taxonomy, the overhead measured,
storage estimates, the player view's privacy rules and the client/portal test
checklist. Designed values are in `docs/design/designed-values.md`, area
"Event stream (F12)".

## What was built

| Piece | Where |
|---|---|
| `Bezgelor.Events.emit/2`, the event row, the taxonomy | `apps/bezgelor_events` (new app): `Bezgelor.Events`, `.Event`, `.Taxonomy` |
| Per-node buffer (1 s / 500 events, drop and count past 50 000) | `Bezgelor.Events.Buffer` |
| Tier 2: per-minute rollups (counters in the emitter, gauges in a process) | `Bezgelor.Events.Rollups` |
| Tier 3: debug toggles (per character, global; persisted, expiring) | `Bezgelor.Events.Debug` |
| Sink behaviour; Postgres and memory sinks | `Bezgelor.Events.Sink`, `.Sink.Postgres`, `.Sink.Memory` |
| Monthly partitions ahead, retention (debug 14 d, raw IP 30 d) | `Bezgelor.Events.Partitions`, `.Retention`, `.Maintenance` |
| Salted IP hash, email hash for unknown accounts | `Bezgelor.Events.Ip` |
| Audit log mirror (`admin.action`) | `BezgelorDb.Authorization.log_action/6` fires `[:bezgelor, :admin, :audit]`, `Bezgelor.Events.AuditBridge` emits |
| Queries: explorer, timelines, dashboards, CSV | `Bezgelor.Events.Query` |
| The player's own view and export | `Bezgelor.Events.PlayerView` |
| Migration (reversible) | `20261013120000_create_game_event_stream.exs`: `game_events` and `event_rollups` (partitioned by month), `game_events_debug`, `event_debug_targets`, `event_settings` |
| Achievements consume the stream | `BezgelorWorld.Progress.Feed` |
| Zone hooks (kills, hits, deaths, mounts, zone start) | `BezgelorWorld.Zone.EventHooks` |
| Economy helpers (currency with source/sink, item deltas) | `BezgelorWorld.EconomyEvents`, `Inventory.commit/2`, `Inventory.item_deltas/1` |
| Gross abuse detectors | `BezgelorWorld.Telemetry.Abuse` (raised by `Telemetry.Alerts`) |
| Packet events (unhandled, debug) | `BezgelorProtocol.PacketEvents` |
| GM command | `!events debug on|off [hours]`, `!events debug <name> on|off`, `!events debug global on|off`, `!events status` (`BezgelorWorld.EventStreamCommands`) |
| Portal | `/admin/event-stream` (explorer, CSV), `/admin/insights` (dashboards), `/admin/abuse`, `/admin/event-stream/debug`, the Timeline tab of the admin character page, `/activity` (player dashboard, CSV/JSON export) |

### Why a new app

Every server emits: auth (logins), realm and world connections (protocol),
the world (gameplay), the portal (admin actions). The buffer must start after
`BezgelorDb.Repo` (it writes through it) and before any server. An app between
bezgelor_db and the servers gives that start order for free and is its own
failure domain (a crashed buffer loses only what it held; emitters count
drops while it restarts). Putting the API in bezgelor_core would have meant a
buffer that starts before the Repo, and bezgelor_db cannot call the stream at
all; so the audit log reaches the stream through a telemetry bridge.

### One system

- `emit/2` fires `:telemetry` under the type's name (`quest.completed` →
  `[:bezgelor, :quest, :completed]`), which is F9's convention, so most F9
  names carried over. F9's overlapping names moved onto the stream:
  `social.login` → `session.world_entered`, `social.chat_line` →
  `chat.message`, `spell.cast_request` → `combat.cast`, `combat.damage` →
  `combat.damage_dealt` (now players' damage to anything, and
  `combat.damage_taken`, `combat.healing` added), `script.encounter.*` →
  `encounter.*`. `BezgelorWorld.Telemetry.metrics/0` and the metrics store
  count the stream's names.
- F9's polled aggregates (`zone.population` with tick p50/p95/max,
  `world.online`, `connection.queues`, `packet.totals`, `vm.system`) are
  emitted through the stream every 10 s: the live charts still read F9's
  in-memory ring; the stream keeps per-minute count, mean, min and max
  forever.
- `BezgelorWorld.Progress` no longer has callers of its own: game code emits
  stream events and `Progress.Feed` (a telemetry handler on 15 stream events)
  turns them into tracker messages. Reward *commands* (a quest's title or
  reputation) still go straight to the tracker, whose results are stream
  events (`title.granted`, `reputation.changed`). Lore inputs added by the
  exploration work (datacube activation, positions for the zone map) also stay
  direct tracker inputs: they are inputs, not facts, and positions are never
  stored outside the debug tier. Achievement and progression tests stayed
  green.
- Alerts: the stream's own health (`events_dropped`, `events_lost`) and the
  abuse detectors are F9 alert rules; raising one is an `alert.raised` stream
  event with the abuse key (account, character, IP hash) as the actor.

## Row shape

`game_events`: `occurred_at`, `type`, `category`, `v` (schema version),
`node`, actor (`account_id`, `character_id`, `conn_id`), location (`world_id`,
`world_zone_id`, `instance_id`), `subject_type`/`subject_id`,
`participant_character_ids` (`bigint[]`, GIN), `amount`, `ip_hash`, `ip`
(scrubbed after 30 days), `data` (JSONB). Indexes: BRIN on time; btree on
character, account, type, IP hash and subject; GIN on participants. A player's
query is "actor = me OR me = ANY(participants)" and uses the character and GIN
indexes.

`event_rollups`: `minute`, `type`, `scope` (character, zone, global),
`scope_key`, `field`, `count`, `sum`, `min`, `max`; upserted.

Data conventions: keys ending in `_character_id` are other characters (the
player view shows their names); keys ending in `_account_id` are never shown
to players; never chat text, never positions outside the debug tier.

## Final taxonomy

Tier 1 rows are kept forever; tier 2 is summed per minute (forever); tier 3 is
written only while debug recording is on (14 days). "Player" types can appear
in a player's own view and export; "staff" types never do.

| Type | Category | Tier | Subject | Visible to | Meaning and attributes |
|---|---|---|---|---|---|
| `session.connected` | session | 1 |  | staff | A client TCP connection was accepted. `server` (auth, realm, world), `ip`. |
| `session.login` | session | 1 |  | player | An account logged in with its password at the auth server (STS). `server`, `ip`. (The realm and world token hand-overs are not separate logins; their failures are `session.login_failed`.) |
| `session.login_failed` | session | 1 |  | staff | A login was refused. `server`, `reason`, `email_hash` when the account is unknown, `ip`. |
| `session.world_entered` | session | 1 |  | player | A character entered the world (character select, or a relog). `level`, location columns. |
| `session.logout` | session | 1 |  | player | A character left the world. `reason` (logout, disconnect, kick, timeout), `played_s` (this session). |
| `session.disconnected` | session | 1 |  | staff | A world connection closed. `reason`, `duration_s`, `packets_in`. |
| `session.zone_changed` | session | 1 |  | player | A character moved to another map. `from_world_id`; the location columns are the destination. |
| `session.teleported` | session | 1 |  | player | A teleport. `kind` (gm, recall, portal, spell, taxi, instance), `from_world_id`, destination in the location columns. |
| `taxi.flight` | session | 1 | taxi_node | player | A taxi flight bought. `taxi_node_id` is the origin; `destination`, `cost`, `kind`. |
| `instance.entered` | session | 1 |  | player | A character entered an instanced map. `kind`, `difficulty`, location columns. |
| `instance.left` | session | 1 |  | player | A character left an instanced map. `reason`. |
| `character.created` | character | 1 |  | player | A character was created. `race`, `class`, `sex`, `faction`, `path`, `name`. |
| `character.deleted` | character | 1 |  | player | A character was deleted. `level`, `name`. |
| `character.renamed` | character | 1 |  | player | A character was renamed. `from`, `to`. |
| `character.level_up` | character | 1 |  | player | A character reached a level. `level`, `from`. |
| `path.changed` | character | 1 |  | player | The active path changed. `path`, `from`. |
| `ability.spec_switch` | character | 1 |  | player | The active action set (LAS spec) changed. `spec`. |
| `ability.committed` | character | 1 |  | player | Ability tiers and AMPs were committed. `spec`, `tiers`, `amps`, `added`, `removed`. |
| `quest.accepted` | progression | 1 | quest | player | A quest was accepted. |
| `quest.completed` | progression | 1 | quest | player | A quest was turned in. `xp`, `credits` (rewards). |
| `quest.abandoned` | progression | 1 | quest | player | A quest was abandoned. |
| `quest.turn_in_rolled_back` | progression | 1 | quest | player | A turn-in failed half way and was undone: nothing was granted, the quest stays Achieved. `reason`. |
| `quest.turn_in_refused` | progression | 1 | quest | player | A turn-in was refused because the bags cannot hold every item reward: nothing was given or taken, the quest stays Achieved. `reason`. |
| `quest.ability_granted` | progression | 1 | quest | player | A quest ability (SpellSuccess objective spell) was put on the tracker. `spell4_id`, `objective_id`. |
| `quest.ability_cast` | progression | 1 |  | player | A quest ability was cast with the CastObjectiveAbility key. `spell4_id`, `allowed` (false when it was not on the tracker). |
| `quest.communicator_call` | progression | 1 |  | player | The server rang a communicator call (ServerCommunicatorMessage). `call_id`, `world_zone_id`. |
| `achievement.completed` | progression | 1 | achievement | player | An achievement was completed. `points`. |
| `title.granted` | progression | 1 | title | player | A title was granted. `source`. |
| `title.revoked` | progression | 1 | title | player | A title was removed or expired. |
| `reputation.changed` | progression | 1 | faction | player | Reputation with a faction changed. `amount` (delta), `total`, `source`. |
| `path.mission_completed` | progression | 1 | path_mission | player | A path mission was completed. `path`, `mission_type`. |
| `path.level_up` | progression | 1 |  | player | A path level was reached. `path`, `level`. |
| `path.reward_mailed` | progression | 1 | item | player | A path level's or episode's item went by mail because the bags were full. `path`, `level` or `episode_id`, `count`. |
| `datacube.found` | progression | 1 | datacube | player | A datacube or journal volume (part) was found. `kind`, `complete`, `progress`. |
| `zone.map_completed` | progression | 1 | map_zone | player | A character revealed the whole map of a zone (exploration). |
| `zone.entered` | progression | 1 |  | player | A character entered a sub-zone (WorldZone; the `world_zone_id` column). `parents` (the enclosing zones). |
| `combat.kill` | combat | 1 | creature | player | A creature died to players. The actor is the killing blow's player (if any); `participant_character_ids` are every credited character (threat list and group). `level`, `faction`, `group_id`. |
| `combat.death` | combat | 1 |  | player | A player died. `killer_type` (creature, player, environment, script), `killer_id`. |
| `combat.resurrected` | combat | 1 |  | player | A dead player came back. `method` (here, holocrypt, spell, gm). |
| `duel.started` | combat | 1 | duel | player | A duel started. Participants are both duellists. |
| `duel.finished` | combat | 1 | duel | player | A duel ended. The actor is the winner (none on a draw); `loser_id`, `reason`, `duration_ms`. |
| `encounter.phase` | combat | 1 |  | player | A scripted encounter changed phase. `name`, `creature_id` (the boss), `world_id` and `instance_id` (where), `phase`, `health_pct`, `fight_ms`, `players` (in the zone); `from_phase`. |
| `encounter.defeated` | combat | 1 |  | player | A scripted encounter (boss) was defeated. `name`, `creature_id` (the boss), `world_id` and `instance_id` (where), `phase`, `health_pct`, `fight_ms`, `players` (in the zone). |
| `encounter.reset` | combat | 1 |  | player | A scripted encounter reset (a wipe or leash). `name`, `creature_id` (the boss), `world_id` and `instance_id` (where), `phase`, `health_pct`, `fight_ms`, `players` (in the zone). |
| `encounter.enrage` | combat | 1 |  | player | A scripted encounter enraged. `name`, `creature_id` (the boss), `world_id` and `instance_id` (where), `phase`, `health_pct`, `fight_ms`, `players` (in the zone). |
| `encounter.engaged` | combat | 1 |  | player | A scripted encounter (boss) was pulled. `name`, `difficulty`. |
| `encounter.mechanic` | combat | 1 |  | player | A boss mechanic resolved in a dungeon: an interrupt window broken or completed, a wipe mechanic, a challenge lost. `name`, `mechanic`, `outcome`. |
| `combat.cast` | combat | 2 | spell4 | player | A player cast a spell (client request accepted). Debug rows carry `spell4_id`, `target`. |
| `combat.damage_dealt` | combat | 2 |  | player | Damage a player dealt (overkill excluded). Debug rows carry `target_type`, `target_id`, `spell4_id`. |
| `combat.damage_taken` | combat | 2 |  | player | Damage a player took. Debug rows carry `source_type`, `source_id`. |
| `combat.healing` | combat | 2 |  | player | Healing a player received (effective). |
| `currency.changed` | economy | 1 | currency | player | A character's or account's currency changed. `amount` (signed), `balance`, `source` (gains: loot, quest, vendor_sell, mail, admin, refund, ...) or `sink` (costs: vendor_buy, repair, mail_postage, cod, bank_slot, taxi, respec, ...). |
| `item.acquired` | economy | 1 | item | player | Items entered a character's inventory. `amount` (count), `source` (loot, quest, vendor, mail, admin, ...). |
| `item.removed` | economy | 1 | item | player | Items left a character's inventory. `amount` (count), `sink` (vendor, destroy, mail, consumed, ...). |
| `store.purchased` | economy | 1 | offer | player | A storefront purchase went through. `offer_id`, `offer_name`, `kind`, `category_id`, `quantity`, `currency_id`, `price` (charged; 0 in free mode), `list_price`, `mode` (paid or free), `gift` and `gift_account_id`. |
| `store.purchase_refused` | economy | 1 | offer | player | A purchase was refused and nothing changed. `offer_id`, `reason` (invalid_offer, invalid_price, insufficient_funds, ineligible_recipient, limit_reached, generic). |
| `store.catalog_opened` | economy | 2 |  | staff | The storefront catalog was sent to a client. `mode`. |
| `reward.track_points` | progression | 1 |  | player | Reward track points were earned. `track_type`, `track_id`, `amount`, `balance`, `source` (store, challenge, admin). |
| `reward.track_claimed` | progression | 1 |  | player | A reward point of a track was claimed. `track_id`, `track_type`, `rewards_id`, `cost_index`, `reward_type`, `reward_id`; `source` reward. |
| `reward.track_chosen` | progression | 1 |  | player | A track was made the active one of its type. `track_id`. |
| `reward.daily_login` | progression | 1 |  | player | An account's login day was counted. `total_days`, `streak_days`. |
| `reward.daily_claimed` | progression | 1 |  | player | Daily login rewards were claimed. `from_day`, `to_day`, `account_item_ids`; `source` reward. |
| `reward.two_step` | progression | 1 |  | player | The 2-Step Verification reward (entitlement 9, title 294) was granted or revoked at world entry. `result`. |
| `repair.done` | economy | 1 |  | player | Items repaired at a vendor. `amount` (copper), `items`. |
| `bank.slot_bought` | economy | 1 |  | player | A bank bag slot bought. `amount` (copper), `slot`. |
| `durability.lost` | economy | 1 |  | player | Equipped items lost durability on death. `percent`, `items`. |
| `market.order_placed` | economy | 1 | item | player | A commodity exchange order was posted. `order_id`, `side` (buy, sell), `quantity`, `unit_price`, `immediate` (Buy Now / Sell Now), `rests` (units left resting), `amount` (credits the resting part holds). |
| `market.trade` | economy | 1 | item | player | Units changed hands on the commodity exchange (the price history). `quantity`, `unit_price`, `amount` (total), `fee` (the seller's cut), `buyer_character_id`, `seller_character_id`, `buy_order_id`, `sell_order_id`. The actor is the incoming order's owner, the resting order's owner a participant. |
| `market.order_cancelled` | economy | 1 | item | player | A commodity order was cancelled (by its owner or staff). `order_id`, `side`, `remaining`, `unit_price`, `amount` (credits or the value of items returned), `admin_account_id`. |
| `market.order_expired` | economy | 1 | item | player | A commodity order ran out its seven days. `order_id`, `side`, `remaining`, `unit_price`, `amount`. |
| `market.auction_listed` | economy | 1 | item | player | An item was listed on the auction house. `auction_id`, `quantity`, `min_bid`, `buyout`, `amount` (the listing fee). |
| `market.auction_bid` | economy | 1 | item | player | A bid or buyout on an auction. `auction_id`, `amount` (the bid), `buyout` (true when it bought the item out). The seller and an outbid leader are participants. |
| `market.auction_sold` | economy | 1 | item | player | An auction ended with a buyer (bought out or won). `auction_id`, `quantity`, `amount` (the price), `fee` (the seller's cut), `buyer_character_id`, `seller_character_id`, `bids`. |
| `market.auction_expired` | economy | 1 | item | player | An auction ended with no bidder; the item went back to the seller. `auction_id`, `quantity`. |
| `market.auction_cancelled` | economy | 1 | item | player | An auction was cancelled (by its seller, or by staff). `auction_id`, `quantity`, `amount` (the bid returned), `admin_account_id`. |
| `market.fee` | economy | 1 | item | player | Credits the marketplace destroyed: a sink. `kind` (buy_tax when a buy order is posted, commodity_cut and auction_cut when a sale completes, listing when an item is listed), `amount`, `sink: market`. |
| `market.status_changed` | economy | 1 |  | admin | Staff switched the commodity exchange or the auction house on or off. `disabled` (the list of switched-off exchanges). |
| `friend.added` | social | 1 |  | player | A friendship was made. The other character is a participant. |
| `friend.removed` | social | 1 |  | player | A friendship was removed. |
| `group.joined` | social | 1 | group | player | A character joined a group. `size`. |
| `group.left` | social | 1 | group | player | A character left a group. `reason`. |
| `guild.created` | social | 1 | guild | player | A guild or circle was registered. The founder is the actor. `type` (GuildType). |
| `guild.joined` | social | 1 |  | player | A character joined a guild or circle (or founded it). `type`. |
| `guild.left` | social | 1 | guild | player | A character left a guild or circle. `reason` (quit, kicked, admin), `type`. |
| `guild.disbanded` | social | 1 | guild | player | A guild or circle was disbanded. Participants are its members. `type`. |
| `mail.sent` | social | 1 | mail | player | A mail was sent. `kind` (player, system, admin), `credits`, `items`, `cod`. The recipient is a participant. |
| `mail.taken` | social | 1 | mail | player | Mail attachments taken. `credits`, `items`. |
| `chat.message` | social | 1 |  | player | A chat line was accepted. `channel`, `length`, `recipient_kind` (channel, character, group, guild). Never the text. |
| `social.emote` | social | 1 | creature | player | An emote aimed at a creature. `emote_id`. |
| `social.mute` | social | 1 |  | staff | A character was muted. `by`, `duration_s`, `reason`. |
| `social.unmute` | social | 1 |  | staff | A mute was lifted. `by`. |
| `player.reported` | social | 1 |  | staff | A player used the client's Report Player window (ClientIncidentReport). `reason` (spam, bot, cheat, afk), `source`, `target_character_id`, `ignore`. |
| `public_event.joined` | content | 1 | public_event | player | A character joined a public event. |
| `public_event.finished` | content | 1 | public_event | player | A public event ended for a character. `tier` (medal 0-3), `outcome`. |
| `challenge.completed` | content | 1 | challenge | player | A challenge was completed: once a run, with its first medal (a time-tiered one: with its only one). `tiers` (that medal), `first_gold`. |
| `challenge.medal` | content | 1 | challenge | player | A later medal of the same run of a challenge. `tiers` (that medal), `first_gold`. |
| `loot.roll` | content | 1 | item | player | A need/greed roll resolved. The actor is the winner (none if all passed); participants are every roller. `rolls`, `mode`. |
| `instance.lockout` | content | 1 |  | player | A character got an instance lockout. `encounter`, `expires_at`. |
| `instance.completed` | content | 1 |  | player | A character finished a dungeon run (its last boss died). `world_id`, `difficulty`, `duration_s`, `medal` (0-3), `medal_points`, `deaths`, `challenges` (won). |
| `matching.queued` | content | 1 |  | player | A character's request was queued for the group finder (once per request: the participants are its members). `match_type`, `party`, `random`, `solo_match`. |
| `matching.refused` | content | 1 |  | player | A queue request was refused. `match_type`, `reason`. |
| `matching.left_queue` | content | 1 |  | player | A request left its queue. `match_type`, `reason` (left, declined, removed_by_server...), `waited_ms`. |
| `matching.role_check` | content | 1 |  | player | A group's role check started, ended or expired. `match_type`, `result`. |
| `matching.proposal` | content | 1 |  | player | A team was found and offered to its members. `match_type`, `map_id`, `how` (full, short, solo, forced, backfill). |
| `matching.accepted` | content | 1 |  | player | Every member accepted a proposal; the match is made. `match_type`, `map_id`. |
| `matching.declined` | content | 1 |  | player | A proposal fell through. `match_type`, `reason`; the participants are the players who declined or did not answer. |
| `matching.match_started` | content | 1 | match | player | A match started: its group and instance exist, the members are sent in. `match_id`, `match_type`, `map_id`, `world_id`. |
| `matching.member_entered` | content | 1 | match | player | A match member entered the match's instance. `match_id`, `match_type`, `map_id`. |
| `matching.member_left` | content | 1 | match | player | A member left a match. `match_id`, `reason` (left, exited, kicked, left_group, ...). |
| `matching.match_finished` | content | 1 | match | player | A match's content was finished. `match_id`, `result` (success, failure), `duration_ms`. |
| `matching.match_closed` | content | 1 | match | player | A match closed and its instance was reset. `match_id`, `reason` (closed, empty, idle, disbanded, gm). |
| `matching.backfilled` | content | 1 | match | player | Replacement players joined a running match. `match_id`. |
| `matching.vote_kick` | content | 1 | match | player | A vote to kick a match member started, passed or failed. `match_id`, `result` (started, kicked, failed); the participants are initiator and target. |
| `pvp.state` | content | 1 | match | player | A battleground changed state. `match_id`, `map_id`, `state` (initialized, preparation, in_progress, finished). |
| `pvp.finished` | content | 1 | match | player | A battleground ended. `match_id`, `map_id`, `winner` (0 Red, 1 Blue, draw), `reason` (completed, forfeit, time_expired, cancelled), `duration_ms`. |
| `pvp.kill` | combat | 1 | match | player | A player killed another in a battleground. The actor is the killer; `victim_character_id`, `match_id`, `killer_team`, `assists` (character ids). |
| `pvp.objective` | content | 1 | match | player | An objective event in a battleground. `match_id`, `objective` (mask_picked_up, mask_stolen, mask_dropped, mask_recovered, mask_placed), `team`, `score` (the team's after it). |
| `pvp.reward` | economy | 1 | match | player | A battleground reward was paid. `match_id`, `result` (win, loss, draw), `prestige`. |
| `pvp.respawn` | content | 1 | match | player | A dead arena player was brought back at its team's start, taking one of the team's respawns. `match_id`, `team`, `lives` (the team's left), `how` (timer, wake_here). |
| `pvp.deserter` | social | 1 | match | player | A player left a battleground under way and was closed out of the queue. `match_id`. |
| `expedition.phase` | content | 1 |  | player | An expedition's public event began a phase (a new room). `event_id`, `phase`, `instance_id`. |
| `housing.claimed` | content | 1 | residence | player | A character got its residence (its plot). `property_info_id`, `reason` (level, command, admin, visit). |
| `housing.entered` | content | 1 | residence | player | A character entered a residence: a visit or going home. `relation` (owner, roommate, neighbour, visitor); the owner is a participant. |
| `housing.decor_placed` | content | 1 | residence | player | Decor went into the world (from the crate or bought straight into it). `decor_info_id`, `count`, `bought`. |
| `housing.decor_removed` | content | 1 | residence | player | Placed decor went back to the crate, or decor was destroyed. `how` (crated, destroyed, crate_all, plug_removed, admin), `count`. |
| `housing.decor_acquired` | content | 1 | residence | player | Decor entered a residence's crate. `decor_info_id`, `count`, `source` (vendor, item, admin, gm); the price is a `currency.changed` (sink `housing`). |
| `housing.decor_moved` | content | 2 |  | player | Placed decor moved, rotated or scaled (counted per minute). |
| `housing.remodelled` | content | 1 | residence | player | A residence was remodelled. `fields`. |
| `housing.plug_placed` | content | 1 | residence | player | A plug (house or FABkit) was placed on a plot. `plug_item_id`, `plot`, `facing`. |
| `housing.plug_removed` | content | 1 | residence | player | A plug was removed from a plot. `plug_item_id`, `plot`. |
| `housing.privacy_changed` | content | 1 | residence | player | A residence's privacy changed. `level` (0 public .. 3 private). |
| `housing.renamed` | content | 1 | residence | player | A residence was renamed. |
| `housing.neighbour_added` | social | 1 | residence | player | Two residences became neighbours. The other character is a participant. |
| `housing.neighbour_removed` | social | 1 | residence | player | A neighbour was evicted (both ways). The other character is a participant. |
| `housing.permission_changed` | social | 1 | residence | player | A neighbour's permission changed. `permission` (0 neighbour, 1 roommate, 2 account); the neighbour is a participant. |
| `housing.refused` | content | 2 |  | staff | A housing request was refused (counted per minute). Debug rows carry `result`. |
| `mount.unlocked` | collection | 1 | spell4 | player | A mount was unlocked. |
| `mount.summoned` | collection | 1 | spell4 | player | A mount was summoned. |
| `pet.unlocked` | collection | 1 | spell4 | player | A vanity pet was unlocked. |
| `pet.summoned` | collection | 1 | creature | player | A vanity pet was summoned. |
| `costume.saved` | collection | 1 |  | player | A costume slot was saved. `slot`, `cost`. |
| `dye.unlocked` | collection | 1 | dye | player | A dye colour was learned. |
| `collection.unlocked` | collection | 1 |  | player | Another collectable unlocked (pet flair, generic unlock). `kind`, `id`. |
| `server.started` | system | 1 |  | staff | A server started. `server`, `version`. |
| `server.stopped` | system | 1 |  | staff | A server stopped. `server`, `reason`. |
| `zone.started` | system | 1 |  | staff | A zone instance process started. `kind`. |
| `zone.stopped` | system | 1 |  | staff | A zone instance process stopped. `reason`, `uptime_s`. |
| `script.error` | system | 1 |  | staff | A zone script hook raised. `module`, `hook`. |
| `alert.raised` | system | 1 |  | staff | An F9 alert started firing (including abuse detectors). `rule`, `severity`, `message`, `key`. |
| `alert.cleared` | system | 1 |  | staff | An alert stopped firing. `rule`. |
| `packet.unhandled` | system | 1 |  | staff | A client message with no handler. `opcode`, `server`. |
| `admin.action` | system | 1 |  | staff | A portal admin action (the audit log's twin). `action`, `target_type`, `target_id`; the actor account is the admin. |
| `gm.command` | system | 1 |  | staff | A GM chat command was run. `command` (the verb only), `allowed`. |
| `bug.reported` | system | 1 | bug_report | player | A player filed a bug report. `source` (chat, client_window), `area`, `quest_id`, `length` (never the text). |
| `bug.cancelled` | system | 1 |  | staff | A `!bug` conversation ended without a report. `reason` (cancelled, expired), `step`. |
| `bug.refused` | system | 1 |  | staff | A bug report was refused. `source`, `reason` (rate_limited, too_soon, empty, too_long). |
| `bug.filed` | system | 1 | bug_report | staff | The sync job created a bead for a report. `bead_id`, `area`. |
| `bug.status_changed` | system | 1 | bug_report | player | A report's status changed with its bead. `from`, `to`, `bead_id`. |
| `bug.reply_sent` | system | 1 | bug_report | player | The player was mailed the reply to a report. `status`, `mail_id`. |
| `memory.recorded` | system | 1 | memory | player | A player recorded what they remember of the original game (`!remember`). `zone_id`, `target_creature_id`, `quest_id`, `encounter_id`, `length` (never the text). |
| `memory.refused` | system | 1 |  | staff | A `!remember` was refused. `reason` (rate_limited, too_soon, empty, too_long, no_account). |
| `stuck.started` | character | 1 |  | player | A player asked `!stuck` and the wait began. `world_id`, `zone_id`, `wait_s`. |
| `stuck.cancelled` | character | 1 |  | staff | A `!stuck` wait ended without a move. `reason` (moved, damaged, combat, died, left, cancelled, teleported). |
| `stuck.refused` | character | 1 |  | staff | A `!stuck` was refused. `reason` (cooldown, combat, encounter, dead, mounted, taxi, pending, not_in_world, already_waiting). |
| `player.unstuck` | character | 1 |  | player | `!stuck` moved a player. `from_world_id`, `from_zone_id`, `from_x`, `from_y`, `from_z`, `to_world_id`, `to_zone_id`, `to_x`, `to_y`, `to_z`, `destination` (resurrection_point, instance_start, bind_point, zone_entry, faction_start), `distance`. Repeated starts at one place are a map bug. |
| `why.asked` | system | 1 |  | player | A player asked `!why`. `about` (quest, target, ability, item, nothing_found), `answer` (blocked, nothing_wrong, unknown_condition, not_found), `quest_id`, `creature_id`. |
| `guess.asked` | system | 1 |  | player | A player asked `!guess`. `level` (the fidelity level shown), `scope` (zone, instance), `guesses` (how many were listed). |
| `zone.population` | system | 2 |  | staff | Per zone instance, sampled every 10 s by F9's poller. |
| `world.online` | system | 2 |  | staff | Players online and running zone instances. |
| `connection.queues` | system | 2 |  | staff | World connection send queues (mailbox lengths). |
| `packet.totals` | system | 2 |  | staff | Packets and bytes sent since start (monotonic: a minute's traffic is the difference of maxima). |
| `vm.system` | system | 2 |  | staff | BEAM numbers. |
| `debug.position` | system | 3 |  | player | A position sample (every 2 s while moving). `x`, `y`, `z`, `rotation`. |
| `debug.packet` | system | 3 |  | player | A client message received. `opcode`, `bytes`. |

Not instrumented, because the code does not exist (checked 2026-10-11):
player renames (only the portal's admin rename, which emits
`character.renamed`), item use/consume, auction/commodity/trade (stubs), realm
selection as its own event (the realm list is not a player action worth a
row), world bosses as such (their scripts' encounters emit `encounter.*`).
Taxi flights are `taxi.flight`; zone completion is shown in the portal from
`zone.map_completed`, `datacube.found` and quest rows.

## Where the events come from

| Category | Emitted at |
|---|---|
| session | `Sts.Connection` and `AuthHandler` (connect, login, refusals), `Connection.start_session/5`, `RealmAuthHandler`, `WorldAuthHandler` (refusals), `WorldEntryHandler.spawn_player/2` (world entry, first per session), `Connection.leave_world/2` and `terminate/2` (logout with reason and play time, disconnect), `Teleport.do_teleport/2` (teleport with its kind, zone change), `TaxiHandler`, `Instances.Manager` (enter, leave, lockout) |
| character | `CharacterCreateHandler`, `CharacterDeleteHandler`, `PlayerQuests.levels_gained/2`, `PlayerPaths.activate_path/3`, `SpecHooks` (spec switch, AMP commit and respec), the portal rename |
| progression | `PlayerQuests.state_changed/3` (accepted, completed, abandoned), `PlayerQuests.zone_entered/4`, `PlayerPaths` (missions, path levels), `Progress.Effects` (achievement, title, reputation, datacube, zone map) |
| combat | `Zone.EventHooks` (kill with credited participants, death with killer, resurrection, hits and heals as rollups), `CastSpellHandler` (casts, rollup), `DuelHooks`, `Script.Encounter` |
| economy | `Vendor.apply_currency/3` (vendor, repair, taxi, AMP costs, bank slot), `Loot.give_credits/5`, `PlayerQuests` (quest and script rewards), `Mail` (postage, sent credits, taken credits, COD), `Costumes`, `Account.Currencies`, GM and portal grants; items from `Inventory.commit/2` with the operation's reason; `repair.done`, `bank.slot_bought`, `durability.lost` |
| social | `Social.Friends.add_entry/3` and `remove/3`, `Group.Manager.run/2` (join, leave), `Guild.Manager` (created, joined, left, disbanded), `Mail` (sent, taken; recipient or sender as participant), `ClientChatHandler.accept/3` and `Whisper.deliver/4` (channel, length, recipient kind), `EmoteHandler`, `Moderation` (mute, unmute) |
| content | `Zone.PublicEvents` (joined, finished with medal), `PlayerChallenges`, `Zone.Loot` (roll: winner and rollers), `Instances.Manager` (lockout) |
| collection | `Zone.EventHooks.mount/4` (unlock, summon), `AppearanceHooks` (pet unlock, summon), `Costumes.save/2`, `Account.Unlocks` (dyes, other unlocks) |
| system | the three applications (server start/stop), `Zone.Instance.init/1`, `InstanceSupervisor.stop_instance/2`, `Zone.Scripts.failed/7`, `Telemetry.Alerts`, `PacketEvents.unhandled/2`, the audit bridge, `ClientChatHandler` (GM commands) |
| debug | `MovementHandler.apply_movement/3` (positions, 2 s), `PacketEvents.received/3` (client messages), the combat rollups (every cast and hit, with spell and target) |

## Gross abuse detection

`BezgelorWorld.Telemetry.Abuse` counts six stream events into one-minute
buckets per key, in the emitting process. `Telemetry.Alerts` evaluates the
windows every 10 s: a detector over its threshold is an F9 alert (`[Alert]`
log, banner, `alert.raised` row with the key as the actor, the portal's Abuse
page) until it falls back. Thresholds (designed, to tune): logins per account
10 in 5 min, per IP hash 20 in 5 min, connections per IP hash 30 per minute,
character create+delete per account 10 per hour, player mail per character 30
in 10 min, chat lines per character 60 per minute. Nothing is blocked
automatically; fine-grained abuse handling is #86.

## Overhead measured

`scripts/bench_event_stream.exs` (`cd apps/bezgelor_world && MIX_ENV=test mix
run ../../scripts/bench_event_stream.exs`), 200 000 calls per line, with the
production handlers attached (F9's store, `Progress.Feed`, the abuse
detectors), the buffer drained between 20 000-call chunks. The machine was
shared with other agents' test runs: **load average 80 to 115 on 20 cores**,
so absolute numbers are several times F9's (F9 measured a telemetry span at
1.3 us; the same `:telemetry.execute` with the same handlers measured 10.2 us
in this run). The ratios to that baseline are the meaningful numbers:

| Call (in the emitting process) | Run 1 (load ~115) | Run 2 (load ~80) | vs `:telemetry.execute` alone (run 2) |
|---|---|---|---|
| `:telemetry.execute`, same handlers (baseline) | - | 10.2 us | 1.0x |
| tier 1 `quest.completed` (telemetry + buffer send) | 16.5 us | 23.2 us | 2.3x |
| tier 1 `combat.kill` (Progress.Feed fans out to 3 trackers) | 16.0 us | 30.4 us | 3.0x |
| tier 2 `combat.damage_dealt` (3 scopes of `update_counter`) | 7.6 us | 22.5 us | 2.2x |
| tier 3 emit with no toggle on | 0.22 us | 0.36 us | (a `:persistent_term` read) |
| `debug?/1` with no toggle on | 0.07 us | 0.18 us | |

On a quiet machine (F9's scale) that is about 3 us per tier-1 event and 2 to
3 us per hit. **Per zone tick:** the stream adds nothing to an idle tick (no
emit runs per tick or per entity). A busy tick with 100 player hits and 5
kills adds 100 x 22.5 + 5 x 30.4 = 2.4 ms in run 2 (0.8 ms in run 1), about
0.3 ms on a quiet machine: under 1 % of the 250 ms budget even at this load,
compared with F9's span overhead of 0.0005 % of the budget per tick. The work
that waits (building rows, JSON, inserts) runs in the buffer and rollup
processes, never in a zone or connection.

Buffer and sink (same runs): 100 000 tier-1 events emitted in a tight loop
reached the sink at 81 000 events/s (run 1, none dropped); in run 2 the
loop outran the buffer under load and 10 000 were dropped and counted, which
is the designed behaviour (bounded memory, an `events_dropped` alert). The
Postgres sink inserted 6 000 rows/s (run 1; 3 300 in run 2) in batches of 500
from one process.

## Storage estimates

Measured: **350 to 380 bytes per tier-1 row** including all indexes, for a
realistic mix (quest, kill with a participant, currency, item, chat, sub-zone,
login with IP), in `game_events_default` after 21 000 rows.

Rows per player-hour, estimated for levelling play (the rates of this
server's content: ~60-100 kills an hour, 6-10 quests, loot on most kills):

| Source | Rows per player-hour |
|---|---|
| kills (`combat.kill`, one per kill; a group kill is one row for everyone) | 60-100 |
| loot: credits and items (`currency.changed`, `item.acquired`) | 100-180 |
| quests: accepted, completed, rewards (currency, items, reputation) | 30-50 |
| vendor and repair (`item.removed`, `currency.changed`, `repair.done`) | 10-30 |
| sub-zones entered, achievements, levels, titles, path missions | 20-40 |
| chat (metadata), mail, friends, groups | 10-40 |
| session, teleports, deaths, resurrections, mounts | 5-15 |
| **tier 1 total** | **about 250-450** |
| tier 2: combat rollups for the character (4 types x minutes in combat), its share of zone and global rows | about 150-250 |

So about 400 rows and **about 150 KB per player-hour** (tier 1 ~ 120 KB, tier
2 ~ 30 KB; rollup rows are smaller, ~120 bytes with the primary key). A
server with 100 players online for 4 hours a day writes about 60 MB a day, 22
GB a year, kept forever (monthly partitions keep the indexes per month;
the partitions can be moved to cheaper storage or exported with another
sink). The debug tier adds about 1 800 position rows per recorded
player-hour plus every cast and hit (~250 KB per hour), deleted after 14 days.

## The player's view (privacy)

`/activity` (logged-in players) and its exports `/activity/export/csv` and
`/activity/export/json`:

- events where one of the account's characters is the actor or a participant
  (a group kill they were credited for, a mail they received, a duel they
  fought, a loot roll they were in), plus the account's own character-less
  events (logins, account currencies, account unlocks); one character or all;
- player-visible types only: never moderation (mutes), abuse detector alerts,
  audit entries, system events, failed logins or connection rows;
- metadata only; other players by character name, only on these shared
  events; never IPs, IP hashes, email hashes, connection ids, nodes or account
  ids;
- players are **not** shown their own raw login IPs (designed: the raw
  address is for staff investigations; a shared portal session or account
  would expose it; login times answer "was that me?");
- the dashboard: counts (quests, achievements, kills, deaths, levels), play
  time per day, levels reached, where credits came from and went, combat
  totals from their per-minute rollups, social counts, the timeline;
- the JSON export holds every presented event and their combat rollups; the
  CSV export holds the events.

Tests: `query_test.exs` (own and participated only; other accounts' and
staff-only types excluded; export completeness), `activity_live_test.exs`
(the page, the exports, login required).

## Admin surface

| Page | Permission | What |
|---|---|---|
| `/admin/event-stream` | `stream.view` | filter by type, category, character (id or name; actor or participant), account, IP hash, time; keyset pages; per-type counts; row detail |
| `/admin/event-stream/export` | `stream.export` | the filter as CSV (100 000 rows max), audited `stream.export` |
| `/admin/insights` | `stream.view` | population, casts and damage per hour/day, worst zone tick p95, currency sources and sinks, quest funnel, zone activity; day/week/month; live tiles from F9's ring |
| `/admin/abuse` | `stream.view` | detectors firing, busiest keys, history |
| `/admin/event-stream/debug` | view `stream.view`, toggle `stream.debug` | global and per-character toggles (audited `events.debug_on`/`debug_off`), a character's debug rows |
| admin character page, Timeline tab | `stream.view`, toggle `stream.debug` | the character's events (actor or participant) by category, its debug toggle |

Run the seeds (`mix run apps/bezgelor_db/priv/repo/seeds.exs`) to add the
three permissions; the Admin role gets `stream.view`.

## Full fidelity inside; the anonymised export hook (Milestone P)

User decision: the internal stream stays full fidelity (stable character and
account ids, microsecond timestamps), plainly usable for retention and
cohorts, performance, debugging, abuse investigations and the economy.
Nothing is anonymised or coarsened internally; only the raw IP is scrubbed
after 30 days (decision 4), its salted hash kept.

Milestone P will publish daily anonymised exports through an open-source
anonymiser (defaults in master plan section 12b: 7-day delay, daily rotating
pseudonyms, hour-level timestamps for session and social events, k=5
small-group suppression, no names, free text, IPs or social pairs). It is not
built here; the schema keeps a per-day export cheap:

- `game_events` and `event_rollups` are partitioned by month on the time
  column and `game_events` has a BRIN index on `occurred_at`, so "one day,
  seven days ago" reads a contiguous slice of one partition;
- the actor (`account_id`, `character_id`), `participant_character_ids`,
  `type` and `category` are explicit columns (no JSON digging to pseudonymise
  or to drop social pairs), and `data` keys follow the `_character_id` /
  `_account_id` conventions, so an anonymiser can find every identifier;
- the export would be another `Bezgelor.Events.Sink`-style reader over
  `Query.stream_rows/2` with `%{from: day, to: day + 1}`.

## Open questions

- Rates and thresholds of the abuse detectors are designed; tune them on real
  traffic.
- The overhead numbers were taken at a load average of 80-115; rerun the bench
  on a quiet machine for absolute figures.
- `session.login` is the STS login; a player who stays logged in to the
  launcher and re-enters the world from character select produces
  `session.world_entered` without a new `session.login` (as intended).
- Quest turn-in is checked in the zone test, not over the wire (the e2e test
  accepts the quest and kills for it).

## Verification

World 1454 tests, 0 failures; portal 213, 0; protocol 718, 0 (with the two
known-broken files set aside); events 38, 0; auth 15, 0; the event stream's
e2e test (`client_session_test.exs`, "the event stream records...") passes.
The migration rolls back and forward cleanly; `bezgelor_dev` is migrated.

## Client and portal test checklist

Tester (Exile Warrior, level 3, Northern Wilds). Dev server on main after the
merge; run `mix ecto.migrate` (the dev database `bezgelor_dev`) and the seeds;
portal on :4000 as an admin with TOTP.

1. Log in through the launcher and enter the world. Portal
   `/admin/event-stream`: the newest rows are `session.connected` (auth,
   realm, world), `session.login` (auth, with an IP hash), and
   `session.world_entered` for Tester. Click a row: the detail shows the IP
   hash and "(kept, 30 days)".
2. Kill two creatures (`!creature attack` or fight). Rows `combat.kill` with
   Tester as actor, `currency.changed` (source loot) and `item.acquired`
   (source loot) when you loot. After the next minute, `/admin/insights` (day)
   shows casts and damage for this hour.
3. Accept and turn in a quest (Reporting for Duty at Durek): `quest.accepted`,
   `quest.completed`, `currency.changed` (source quest),
   `reputation.changed` if it rewards reputation. The quest funnel on
   `/admin/insights` shows it.
4. Die to a creature, wake up: `combat.death` (killer_type creature, the
   creature id), `durability.lost`, `combat.resurrected`.
5. Say a line in /say and whisper someone: two `chat.message` rows with
   channel, length and recipient kind, and no text anywhere.
6. Sell an item to a vendor and repair: `item.removed` (sink vendor),
   `currency.changed` (source vendor_sell), `currency.changed` (sink repair),
   `repair.done`.
7. `!teleport location <id>`: `session.teleported` (kind gm) and, across
   maps, `session.zone_changed`.
8. `!events debug on 1`, walk for 20 s, cast a few abilities, `!events debug
   off`. `/admin/event-stream/debug?character=<Tester's id>`: about ten
   `debug.position` rows, `combat.cast` and `combat.damage_dealt` rows with
   spell and amount, `debug.packet` rows. The audit log has
   `events.debug_on`/`events.debug_off`.
9. Admin character page for Tester, Timeline tab: the rows above, the debug
   toggle; switch debug on for 1 h and off again (audited).
10. Log out to character select, then quit the client:
    `session.logout` (reason logout, `played_s`) and later
    `session.disconnected` (reason closed).
11. `/admin/event-stream?character=Tester&type=combat.kill`, then Export CSV:
    a CSV with those rows, IP hashes but no raw IPs; the audit log has
    `stream.export`.
12. Abuse: fail the launcher login (wrong password) more than 10 times in 5
    minutes. Within 10 s `/admin/abuse` shows
    `abuse_login_account` firing (and the banner on `/admin`); it clears five
    minutes later.
13. As Tester's account (no admin needed), open `/activity`: the counts,
    play time, "Where your money came from/went", the timeline with your
    kills, quests and chats (no mutes, no alerts, no IPs). Export CSV and JSON:
    only your characters' events; another player appears only by name on a
    shared event (duel, group kill, mail).
14. `curl localhost:4002/health` still OK; `/admin/metrics` charts still move
    (the live data comes from F9's ring).
