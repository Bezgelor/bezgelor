defmodule Bezgelor.Events.Taxonomy do
  @moduledoc """
  Every event type the game emits, in one place (foundation F12). There is no
  other list: `Bezgelor.Events.emit/2` refuses a name that is not here, the
  `:telemetry` event it fires is derived from the type, and the portal's
  filters, the player view and the catalogue in
  `docs/research/2026-10-11-event-stream.md` are generated from it.

  ## An entry

      {name, type, category, tier, opts}

  - `name`: the atom passed to `emit/2` (`:quest_completed`).
  - `type`: `"<feature>.<event>"` (`"quest.completed"`), stored in the row.
    The `:telemetry` event is `[:bezgelor, :<feature>, :<event>]`, which is
    F9's naming convention, so F9's metrics and handlers subscribe to the
    same names.
  - `category`: the classification of the design: `:session`, `:character`,
    `:progression`, `:combat`, `:economy`, `:social`, `:content`,
    `:collection`, `:system`.
  - `tier`:
    - `:event`: one `game_events` row per occurrence, kept forever;
    - `:rollup`: high-frequency activity; never a row of its own, summed per
      minute into `event_rollups` (forever). With a character in the
      attributes and that character's debug toggle on, also a
      `game_events_debug` row;
    - `:debug`: only written while the character's (or the global) debug
      toggle is on, to `game_events_debug` (14 days).
  - `opts`:
    - `:subject`: the kind of the thing acted on; the attribute
      `<subject>_id` fills the `subject_type`/`subject_id` columns
      (`subject: :quest` takes `quest_id`).
    - `:visibility`: `:player` (default) when the actor or a participant may
      see the event in their own portal page and export; `:admin` for
      staff-only types (moderation, abuse, audit, system, technical).
    - `:rollup`: for `:rollup` types, `kind` (`:counter`: count and integer
      sums, updated lock-free by the emitter; `:gauge`: samples, with min,
      max and mean per minute), `scopes` (`:character`, `:zone`, `:global`)
      and `fields` (the measured attributes; `[]` counts occurrences).
    - `:doc`: what it means and the attributes it carries.

  Version: `version/0` is the schema version stamped on every row (`v`).
  Bump it when an existing type changes the meaning of its attributes; add
  new types freely.
  """

  @version 2

  @categories ~w(session character progression combat economy social content collection system)a

  # credo:disable-for-next-line
  @entries [
    # ---- session -------------------------------------------------------------------------
    {:session_connected, "session.connected", :session, :event,
     visibility: :admin, doc: "A client TCP connection was accepted. `server` (auth, realm, world), `ip`."},
    {:session_login, "session.login", :session, :event,
     doc: "An account logged in with its password at the auth server (STS). `server`, `ip`. (The realm and world token hand-overs are not separate logins; their failures are `session.login_failed`.)"},
    {:session_login_failed, "session.login_failed", :session, :event,
     visibility: :admin, doc: "A login was refused. `server`, `reason` (invalid_token, token_expired, account_banned, ...), `email_hash` when the account is unknown, `ip`."},
    # 2-Step Verification (BezgelorDb.TwoFactor; `channel`: game or portal)
    {:login_2fa_required, "login.2fa_required", :session, :event,
     visibility: :admin, doc: "A login needs an authenticator code (the game keypad or the portal form). `channel`, `ip`."},
    {:login_2fa_succeeded, "login.2fa_succeeded", :session, :event,
     doc: "An authenticator or backup code was accepted. `channel`, `method` (totp, backup), `ip`."},
    {:login_2fa_failed, "login.2fa_failed", :session, :event,
     doc: "A code was refused. `channel`, `reason` (invalid, replay, locked), `ip`."},
    {:login_2fa_locked, "login.2fa_locked", :session, :event,
     doc: "Too many wrong codes: code entry is locked (game and portal). `until`."},
    {:login_2fa_trusted_ip, "login.2fa_trusted_ip", :session, :event,
     visibility: :admin, doc: "A login skipped the code from a remembered IP. `channel`, `ip`."},
    {:login_2fa_enabled, "login.2fa_enabled", :session, :event, doc: "The account turned 2-Step Verification on."},
    {:login_2fa_disabled, "login.2fa_disabled", :session, :event, doc: "The account turned 2-Step Verification off."},
    {:login_2fa_reset, "login.2fa_reset", :session, :event,
     doc: "Staff reset the account's 2-Step Verification (also in the audit log)."},
    {:session_world_entered, "session.world_entered", :session, :event,
     doc: "A character entered the world (character select, or a relog). `level`, location columns."},
    {:session_logout, "session.logout", :session, :event,
     doc: "A character left the world. `reason` (logout, disconnect, kick, timeout), `played_s` (this session)."},
    {:session_disconnected, "session.disconnected", :session, :event,
     visibility: :admin, doc: "A world connection closed. `reason`, `duration_s`, `packets_in`."},
    {:session_zone_changed, "session.zone_changed", :session, :event,
     doc: "A character moved to another map. `from_world_id`; the location columns are the destination."},
    {:session_teleported, "session.teleported", :session, :event,
     doc: "A teleport. `kind` (gm, recall, portal, spell, taxi, instance), `from_world_id`, destination in the location columns."},
    {:taxi_flight, "taxi.flight", :session, :event,
     subject: :taxi_node, doc: "A taxi flight bought. `taxi_node_id` is the origin; `destination`, `cost`, `kind`."},
    {:instance_entered, "instance.entered", :session, :event,
     doc: "A character entered an instanced map. `kind`, `difficulty`, location columns."},
    {:instance_left, "instance.left", :session, :event, doc: "A character left an instanced map. `reason`."},

    # ---- character -----------------------------------------------------------------------
    {:character_created, "character.created", :character, :event,
     doc: "A character was created. `race`, `class`, `sex`, `faction`, `path`, `name`."},
    {:character_deleted, "character.deleted", :character, :event, doc: "A character was deleted. `level`, `name`."},
    {:character_renamed, "character.renamed", :character, :event, doc: "A character was renamed. `from`, `to`."},
    {:character_level_up, "character.level_up", :character, :event, doc: "A character reached a level. `level`, `from`."},
    {:path_changed, "path.changed", :character, :event, doc: "The active path changed. `path`, `from`."},
    {:ability_spec_switch, "ability.spec_switch", :character, :event,
     doc: "The active action set (LAS spec) changed. `spec`."},
    {:ability_committed, "ability.committed", :character, :event,
     doc: "Ability tiers and AMPs were committed. `spec`, `tiers`, `amps`, `added`, `removed`."},

    # ---- progression ---------------------------------------------------------------------
    {:quest_accepted, "quest.accepted", :progression, :event, subject: :quest, doc: "A quest was accepted."},
    {:quest_completed, "quest.completed", :progression, :event,
     subject: :quest, doc: "A quest was turned in. `xp`, `credits` (rewards)."},
    {:quest_abandoned, "quest.abandoned", :progression, :event, subject: :quest, doc: "A quest was abandoned."},
    {:quest_turn_in_rolled_back, "quest.turn_in_rolled_back", :progression, :event,
     subject: :quest,
     doc: "A turn-in failed half way and was undone: nothing was granted, the quest stays Achieved. `reason`."},
    {:quest_turn_in_refused, "quest.turn_in_refused", :progression, :event,
     subject: :quest,
     doc: "A turn-in was refused because the bags cannot hold every item reward: nothing was given or taken, the quest stays Achieved. `reason`."},
    {:quest_refused, "quest.refused", :progression, :event,
     subject: :quest,
     doc: "The server refused a quest accept or turn-in and told the player why (one chat line per quest in 3 seconds; the log line is always written). `op` (accept, turn_in), `reason` (the server's reason, e.g. no_quest_giver, not_achieved, inventory_full)."},
    {:quest_ability_granted, "quest.ability_granted", :progression, :event,
     subject: :quest, doc: "A quest ability (SpellSuccess objective spell) was put on the tracker. `spell4_id`, `objective_id`."},
    {:quest_ability_cast, "quest.ability_cast", :progression, :event,
     doc: "A quest ability was cast with the CastObjectiveAbility key. `spell4_id`, `allowed` (false when it was not on the tracker), `in_reach` (false when a zone ability had none of its units in reach and the press was refused). `target_creature_id` (the Creature2 id of the unit it was aimed at; empty for a player or no unit)."},
    {:communicator_call, "quest.communicator_call", :progression, :event,
     doc: "The server rang a communicator call (ServerCommunicatorMessage). `call_id`, `world_zone_id`."},
    {:achievement_completed, "achievement.completed", :progression, :event,
     subject: :achievement, doc: "An achievement was completed. `points`."},
    {:title_granted, "title.granted", :progression, :event, subject: :title, doc: "A title was granted. `source`."},
    {:title_revoked, "title.revoked", :progression, :event, subject: :title, doc: "A title was removed or expired."},
    {:reputation_changed, "reputation.changed", :progression, :event,
     subject: :faction, doc: "Reputation with a faction changed. `amount` (delta), `total`, `source`."},
    {:path_mission_completed, "path.mission_completed", :progression, :event,
     subject: :path_mission, doc: "A path mission was completed. `path`, `mission_type`."},
    {:path_mission_started, "path.mission_started", :progression, :event,
     subject: :path_mission, doc: "A Soldier mission was started at its beacon. `path`, `mission_type`."},
    {:path_tool_spell, "path.tool_spell", :progression, :event,
     subject: :path_mission, doc: "A started mission's tool spell (a SWAT gun) was put on the path tracker. `spell4_id`."},
    {:path_level_up, "path.level_up", :progression, :event, doc: "A path level was reached. `path`, `level`."},
    {:path_reward_mailed, "path.reward_mailed", :progression, :event,
     subject: :item, doc: "A path level's or episode's item went by mail because the bags were full. `path`, `level` or `episode_id`, `count`."},
    {:datacube_found, "datacube.found", :progression, :event,
     subject: :datacube, doc: "A datacube or journal volume (part) was found. `kind`, `complete`, `progress`."},
    {:zone_map_completed, "zone.map_completed", :progression, :event,
     subject: :map_zone, doc: "A character revealed the whole map of a zone (exploration)."},
    {:zone_entered, "zone.entered", :progression, :event,
     doc: "A character entered a sub-zone (WorldZone; the `world_zone_id` column). `parents` (the enclosing zones)."},

    # ---- combat (outcomes) ---------------------------------------------------------------
    {:combat_kill, "combat.kill", :combat, :event,
     subject: :creature,
     doc:
       "A creature died to players. The actor is the killing blow's player (if any); `participant_character_ids` are every credited character (threat list and group). `level`, `faction`, `group_id`; the `world_zone_id` column is the zone the creature was spawned in, or the killer's."},
    {:combat_death, "combat.death", :combat, :event,
     doc: "A player died. `killer_type` (creature, player, environment, falling, script), `killer_id`."},
    {:combat_resurrected, "combat.resurrected", :combat, :event,
     doc: "A dead player came back. `method` (here, holocrypt, spell, gm)."},
    {:combat_heal_aggro, "combat.heal_aggro", :combat, :event,
     visibility: :admin,
     doc: "A creature put a healer on its threat list because of their healing (not their damage). `creature_id`, `target_character_id`."},
    {:duel_started, "duel.started", :combat, :event,
     subject: :duel, doc: "A duel started. Participants are both duellists."},
    {:duel_finished, "duel.finished", :combat, :event,
     subject: :duel,
     doc: "A duel ended. The actor is the winner (none on a draw); `loser_id`, `reason`, `duration_ms`."},
    {:encounter_phase, "encounter.phase", :combat, :event,
     doc: "A scripted encounter changed phase. `name`, `creature_id` (the boss), `world_id` and `instance_id` (where), `phase`, `health_pct`, `fight_ms`, `players` (in the zone); `from_phase`."},
    {:encounter_defeated, "encounter.defeated", :combat, :event, doc: "A scripted encounter (boss) was defeated. `name`, `creature_id` (the boss), `world_id` and `instance_id` (where), `phase`, `health_pct`, `fight_ms`, `players` (in the zone)."},
    {:encounter_reset, "encounter.reset", :combat, :event, doc: "A scripted encounter reset (a wipe or leash). `name`, `creature_id` (the boss), `world_id` and `instance_id` (where), `phase`, `health_pct`, `fight_ms`, `players` (in the zone)."},
    {:encounter_enrage, "encounter.enrage", :combat, :event, doc: "A scripted encounter enraged. `name`, `creature_id` (the boss), `world_id` and `instance_id` (where), `phase`, `health_pct`, `fight_ms`, `players` (in the zone)."},
    {:encounter_engaged, "encounter.engaged", :combat, :event,
     doc: "A scripted encounter (boss) was pulled. `name`, `difficulty`."},
    {:encounter_mechanic, "encounter.mechanic", :combat, :event,
     doc: "A boss mechanic resolved in a dungeon: an interrupt window broken or completed, a wipe mechanic, a challenge lost. `name`, `mechanic`, `outcome`."},

    # ---- combat (per-minute rollups) -----------------------------------------------------
    {:combat_cast, "combat.cast", :combat, :rollup,
     subject: :spell4,
     rollup: [kind: :counter, scopes: [:character, :zone, :global], fields: []],
     doc: "A player cast a spell (client request accepted). Debug rows carry `spell4_id`, `target`."},
    {:combat_moment_of_opportunity, "combat.moment_of_opportunity", :combat, :rollup,
     subject: :spell4,
     rollup: [kind: :counter, scopes: [:zone, :global], fields: []],
     doc: "A player interrupted a creature's cast: Moment of Opportunity (stun, +50% damage taken). Debug rows carry `spell4_id` (the interrupted cast)."},
    {:combat_damage_dealt, "combat.damage_dealt", :combat, :rollup,
     rollup: [kind: :counter, scopes: [:character, :zone, :global], fields: [:amount]],
     doc: "Damage a player dealt (overkill excluded). Debug rows carry `target_type`, `target_id`, `spell4_id`."},
    {:combat_damage_taken, "combat.damage_taken", :combat, :rollup,
     rollup: [kind: :counter, scopes: [:character, :zone, :global], fields: [:amount]],
     doc: "Damage a player took. Debug rows carry `source_type`, `source_id`."},
    {:combat_healing, "combat.healing", :combat, :rollup,
     rollup: [kind: :counter, scopes: [:character, :zone, :global], fields: [:amount]],
     doc: "Healing a player received (effective)."},
    {:combat_heal_threat, "combat.heal_threat", :combat, :rollup,
     rollup: [kind: :counter, scopes: [:character, :zone, :global], fields: [:amount]],
     doc: "Threat a player's heal or absorb generated on creatures that list the target (the amount is the threat, summed over the creatures). Debug rows carry `target_character_id`."},

    # ---- economy -------------------------------------------------------------------------
    {:currency_changed, "currency.changed", :economy, :event,
     subject: :currency,
     doc:
       "A character's or account's currency changed. `amount` (signed), `balance`, `source` (gains: loot, quest, vendor_sell, mail, admin, refund, group_kill, ...) or `sink` (costs: vendor_buy, repair, mail_postage, cod, bank_slot, taxi, respec, ...). `group_kill` carries `creature_id`, `world_id`, `group_size`, `took_part`."},
    {:item_acquired, "item.acquired", :economy, :event,
     subject: :item, doc: "Items entered a character's inventory. `amount` (count), `source` (loot, quest, vendor, mail, admin, ...)."},
    {:item_removed, "item.removed", :economy, :event,
     subject: :item, doc: "Items left a character's inventory. `amount` (count), `sink` (vendor, destroy, mail, consumed, ...)."},
    # The storefront (BezgelorWorld.Storefront), the reward tracks and the daily login
    # reward (BezgelorWorld.Rewards). Currency changes of a purchase come as
    # currency.changed with `sink: store`, a reward's as `source: reward`.
    {:store_purchased, "store.purchased", :economy, :event,
     subject: :offer,
     doc:
       "A storefront purchase went through. `offer_id`, `offer_name`, `kind`, `category_id`, `quantity`, `currency_id`, `price` (charged; 0 in free mode), `list_price`, `mode` (paid or free), `gift` and `gift_account_id`."},
    {:store_purchase_refused, "store.purchase_refused", :economy, :event,
     subject: :offer,
     doc: "A purchase was refused and nothing changed. `offer_id`, `reason` (invalid_offer, invalid_price, insufficient_funds, ineligible_recipient, limit_reached, generic)."},
    {:store_catalog_opened, "store.catalog_opened", :economy, :rollup,
     rollup: [kind: :counter, scopes: [:global], fields: []],
     doc: "The storefront catalog was sent to a client (the character list and the in-game store both ask). `mode`."},
    {:reward_track_points, "reward.track_points", :progression, :event,
     doc:
       "Reward track points were earned. `track_type` (0 contract PvP, 1 contract PvE, 2 Loyalty, 3 Challenge), `track_id` (not for Loyalty, whose tiers follow the balance), `amount`, `balance`, `source` (store, challenge, admin)."},
    {:reward_track_claimed, "reward.track_claimed", :progression, :event,
     doc:
       "A reward point of a track was claimed. `track_id`, `track_type`, `rewards_id`, `cost_index`, `reward_type` (0 item, 1 account item), `reward_id`; `source` reward."},
    {:reward_track_chosen, "reward.track_chosen", :progression, :event, doc: "A track was made the active one of its type. `track_id`."},
    {:reward_daily_login, "reward.daily_login", :progression, :event,
     doc: "An account's login day was counted (the first world entry of a UTC day). `total_days`, `streak_days`."},
    {:reward_daily_claimed, "reward.daily_claimed", :progression, :event,
     doc: "Daily login rewards were claimed. `from_day`, `to_day`, `account_item_ids`; `source` reward."},
    {:reward_two_step, "reward.two_step", :progression, :event,
     doc: "The 2-Step Verification reward (entitlement 9, title 294) was granted or revoked at world entry to match the account's 2FA state. `result` (granted, revoked)."},
    {:repair_done, "repair.done", :economy, :event, doc: "Items repaired at a vendor. `amount` (copper), `items`."},
    {:bank_slot_bought, "bank.slot_bought", :economy, :event, doc: "A bank bag slot bought. `amount` (copper), `slot`."},
    {:durability_lost, "durability.lost", :economy, :event, doc: "Equipped items lost durability on death. `percent`, `items`."},
    # Player-to-player trade (BezgelorWorld.Trade). The initiator is the actor and the
    # target a participant; the item and credit moves also come as item.* and currency.*
    # events with source/sink `trade` and the same `trade_id`.
    {:trade_started, "trade.started", :economy, :event,
     subject: :trade, doc: "The target accepted a trade invite and the window opened. `trade_id`, `target_character_id`."},
    {:trade_declined, "trade.declined", :economy, :event,
     subject: :trade,
     doc: "An invite did not become a trade. `trade_id`, `reason` (declined, busy, range, combat, dead, ignoring, ...), `target_character_id`."},
    {:trade_cancelled, "trade.cancelled", :economy, :event,
     subject: :trade,
     doc: "An open trade ended without an exchange. `trade_id`, `reason` (cancelled, range, death, combat, logout, zone_change, timeout, error), `by_character_id` when a player did it, `phase`, `target_character_id`."},
    {:trade_refused, "trade.refused", :economy, :event,
     subject: :trade,
     doc: "Both players accepted but the exchange was refused and nothing moved. `trade_id`, `reason` (inventory_full, insufficient_funds, item_missing, item_refused, conflict, ...), `blame_character_id`, `target_character_id`."},
    {:trade_completed, "trade.completed", :economy, :event,
     subject: :trade,
     doc: "A trade exchanged items and credits. `trade_id`, `target_character_id`, `items_out` and `items_in` (`[[item_id, quantity]]` for the actor), `credits_out`, `credits_in`, `duration_s`. `amount` is the credits that changed hands."},

    # Marketplace (commodity exchange and auction house; docs/research/2026-10-12-marketplace.md).
    # Credits a player pays in are `currency.changed` with `sink: market`, what comes back by mail is
    # collected as `source: market`; items sold from the bags are `item.removed` with `sink: market`,
    # bought or returned ones `item.acquired` with `source: market`.
    {:market_order_placed, "market.order_placed", :economy, :event,
     subject: :item,
     doc:
       "A commodity exchange order was posted. `order_id`, `side` (buy, sell), `quantity`, `unit_price`, `immediate` (Buy Now / Sell Now), `rests` (units left resting), `amount` (credits the resting part holds)."},
    {:market_trade, "market.trade", :economy, :event,
     subject: :item,
     doc:
       "Units changed hands on the commodity exchange (the price history). `quantity`, `unit_price`, `amount` (total), `fee` (the seller's cut), `buyer_character_id`, `seller_character_id`, `buy_order_id`, `sell_order_id`. The actor is the incoming order's owner, the resting order's owner a participant."},
    {:market_order_cancelled, "market.order_cancelled", :economy, :event,
     subject: :item,
     doc: "A commodity order was cancelled (by its owner or staff). `order_id`, `side`, `remaining`, `unit_price`, `amount` (credits or the value of items returned), `admin_account_id`."},
    {:market_order_expired, "market.order_expired", :economy, :event,
     subject: :item, doc: "A commodity order ran out its seven days. `order_id`, `side`, `remaining`, `unit_price`, `amount`."},
    {:market_auction_listed, "market.auction_listed", :economy, :event,
     subject: :item, doc: "An item was listed on the auction house. `auction_id`, `quantity`, `min_bid`, `buyout`, `amount` (the listing fee)."},
    {:market_auction_bid, "market.auction_bid", :economy, :event,
     subject: :item, doc: "A bid or buyout on an auction. `auction_id`, `amount` (the bid), `buyout` (true when it bought the item out). The seller and an outbid leader are participants."},
    {:market_auction_sold, "market.auction_sold", :economy, :event,
     subject: :item,
     doc: "An auction ended with a buyer (bought out or won). `auction_id`, `quantity`, `amount` (the price), `fee` (the seller's cut), `buyer_character_id`, `seller_character_id`, `bids`."},
    {:market_auction_expired, "market.auction_expired", :economy, :event,
     subject: :item, doc: "An auction ended with no bidder; the item went back to the seller. `auction_id`, `quantity`."},
    {:market_auction_cancelled, "market.auction_cancelled", :economy, :event,
     subject: :item, doc: "An auction was cancelled (by its seller, or by staff). `auction_id`, `quantity`, `amount` (the bid returned), `admin_account_id`."},
    {:market_fee, "market.fee", :economy, :event,
     subject: :item,
     doc:
       "Credits the marketplace destroyed: a sink. `kind` (buy_tax when a buy order is posted, commodity_cut and auction_cut when a sale completes, listing when an item is listed), `amount`, `sink: market`."},
    {:market_status_changed, "market.status_changed", :economy, :event,
     visibility: :admin, doc: "Staff switched the commodity exchange or the auction house on or off. `disabled` (the list of switched-off exchanges)."},

    # ---- social --------------------------------------------------------------------------
    {:friend_added, "friend.added", :social, :event, doc: "A friendship was made. The other character is a participant."},
    {:friend_removed, "friend.removed", :social, :event, doc: "A friendship was removed."},
    {:group_joined, "group.joined", :social, :event, subject: :group, doc: "A character joined a group. `size`."},
    {:group_left, "group.left", :social, :event, subject: :group, doc: "A character left a group. `reason`."},
    {:guild_created, "guild.created", :social, :event,
     subject: :guild, doc: "A guild or circle was registered. The founder is the actor. `type` (GuildType)."},
    {:guild_joined, "guild.joined", :social, :event, doc: "A character joined a guild or circle (or founded it). `type`."},
    {:guild_left, "guild.left", :social, :event,
     subject: :guild, doc: "A character left a guild or circle. `reason` (quit, kicked, admin), `type`."},
    {:guild_disbanded, "guild.disbanded", :social, :event,
     subject: :guild, doc: "A guild or circle was disbanded. Participants are its members. `type`."},
    {:mail_sent, "mail.sent", :social, :event,
     subject: :mail,
     doc: "A mail was sent. `kind` (player, system, admin), `credits`, `items`, `cod`. The recipient is a participant."},
    {:mail_taken, "mail.taken", :social, :event, subject: :mail, doc: "Mail attachments taken. `credits`, `items`."},
    {:chat_message, "chat.message", :social, :event,
     doc: "A chat line was accepted. `channel`, `length`, `recipient_kind` (channel, character, group, guild). Never the text."},
    {:social_emote, "social.emote", :social, :event,
     subject: :creature, doc: "An emote aimed at a creature. `emote_id`."},
    {:social_mute, "social.mute", :social, :event,
     visibility: :admin, doc: "A character was muted. `by`, `duration_s`, `reason`."},
    {:social_unmute, "social.unmute", :social, :event, visibility: :admin, doc: "A mute was lifted. `by`."},
    {:player_reported, "player.reported", :social, :event,
     visibility: :admin,
     doc: "A player used the client's Report Player window (ClientIncidentReport). `reason` (spam, bot, cheat, afk), `source`, `target_character_id`, `ignore`."},

    # ---- content -------------------------------------------------------------------------
    {:public_event_joined, "public_event.joined", :content, :event,
     subject: :public_event, doc: "A character joined a public event."},
    {:public_event_finished, "public_event.finished", :content, :event,
     subject: :public_event, doc: "A public event ended for a character. `tier` (medal 0-3), `outcome`."},
    {:challenge_completed, "challenge.completed", :content, :event,
     subject: :challenge,
     doc: "A challenge was completed: once a run, with its first medal (a time-tiered one: with its only one). `tiers` (that medal), `first_gold`."},
    {:challenge_medal, "challenge.medal", :content, :event,
     subject: :challenge, doc: "A later medal of the same run of a challenge. `tiers` (that medal), `first_gold`."},
    {:loot_roll, "loot.roll", :content, :event,
     subject: :item,
     doc: "A need/greed roll resolved. The actor is the winner (none if all passed); participants are every roller. `rolls`, `mode`."},
    {:instance_lockout, "instance.lockout", :content, :event, doc: "A character got an instance lockout. `encounter`, `expires_at`."},
    {:instance_completed, "instance.completed", :content, :event,
     doc: "A character finished a dungeon run (its last boss died). `world_id`, `difficulty`, `duration_s`, `medal` (0-3), `medal_points`, `deaths`, `challenges` (won)."},
    {:matching_queued, "matching.queued", :content, :event, doc: "A character's request was queued for the group finder (once per request: the participants are its members). `match_type`, `party`, `random`, `solo_match`."},
    {:matching_refused, "matching.refused", :content, :event, doc: "A queue request was refused. `match_type`, `reason`."},
    {:matching_left_queue, "matching.left_queue", :content, :event, doc: "A request left its queue. `match_type`, `reason` (left, declined, removed_by_server...), `waited_ms`."},
    {:matching_role_check, "matching.role_check", :content, :event, doc: "A group's role check started, ended or expired. `match_type`, `result`."},
    {:matching_proposal, "matching.proposal", :content, :event, doc: "A team was found and offered to its members. `match_type`, `map_id`, `how` (full, short, solo, forced, backfill)."},
    {:matching_accepted, "matching.accepted", :content, :event, doc: "Every member accepted a proposal; the match is made. `match_type`, `map_id`."},
    {:matching_declined, "matching.declined", :content, :event, doc: "A proposal fell through. `match_type`, `reason`; the participants are the players who declined or did not answer."},
    {:matching_match_started, "matching.match_started", :content, :event, subject: :match, doc: "A match started: its group and instance exist, the members are sent in. `match_id`, `match_type`, `map_id`, `world_id`."},
    {:matching_member_entered, "matching.member_entered", :content, :event, subject: :match, doc: "A match member entered the match's instance. `match_id`, `match_type`, `map_id`."},
    {:matching_member_left, "matching.member_left", :content, :event, subject: :match, doc: "A member left a match. `match_id`, `reason` (left, exited, kicked, left_group, ...)."},
    {:matching_match_finished, "matching.match_finished", :content, :event, subject: :match, doc: "A match's content was finished. `match_id`, `result` (success, failure), `duration_ms`."},
    {:matching_match_closed, "matching.match_closed", :content, :event, subject: :match, doc: "A match closed and its instance was reset. `match_id`, `reason` (closed, empty, idle, disbanded, gm)."},
    {:matching_backfilled, "matching.backfilled", :content, :event, subject: :match, doc: "Replacement players joined a running match. `match_id`."},
    {:matching_vote_kick, "matching.vote_kick", :content, :event, subject: :match, doc: "A vote to kick a match member started, passed or failed. `match_id`, `result` (started, kicked, failed); the participants are initiator and target."},
    # ---- battlegrounds (pvp.*) -------------------------------------------------------------
    {:pvp_state, "pvp.state", :content, :event,
     subject: :match, doc: "A battleground changed state. `match_id`, `map_id`, `state` (initialized, preparation, in_progress, finished)."},
    {:pvp_finished, "pvp.finished", :content, :event,
     subject: :match,
     doc: "A battleground ended. `match_id`, `map_id`, `winner` (0 Red, 1 Blue, draw), `reason` (completed, forfeit, time_expired, cancelled), `duration_ms`."},
    {:pvp_kill, "pvp.kill", :combat, :event,
     subject: :match,
     doc: "A player killed another in a battleground. The actor is the killer; `victim_character_id`, `match_id`, `killer_team`, `assists` (character ids)."},
    {:pvp_objective, "pvp.objective", :content, :event,
     subject: :match,
     doc: "An objective event in a battleground. `match_id`, `objective` (Walatiki Temple: mask_picked_up, mask_stolen, mask_dropped, mask_recovered, mask_placed; Halls of the Bloodsworn: point_captured, ejector, round_started, round_won), `team`, `score` (the team's after it; for Halls the point captured, the burst, or the round). Round events have no player."},
    {:pvp_reward, "pvp.reward", :economy, :event,
     subject: :match, doc: "A battleground reward was paid. `match_id`, `result` (win, loss, draw), `prestige`."},
    {:pvp_respawn, "pvp.respawn", :content, :event,
     subject: :match,
     doc: "A dead arena player was brought back at its team's start, taking one of the team's respawns. `match_id`, `team`, `lives` (the team's left), `how` (timer, wake_here)."},
    {:pvp_deserter, "pvp.deserter", :social, :event,
     subject: :match, doc: "A player left a battleground under way and was closed out of the queue. `match_id`."},
    {:expedition_phase, "expedition.phase", :content, :event, doc: "An expedition's public event began a phase (a new room). `event_id`, `phase`, `instance_id`."},

    # ---- housing (BezgelorWorld.Housing; docs/research/2026-10-11-housing.md) -------------
    {:housing_claimed, "housing.claimed", :content, :event,
     subject: :residence, doc: "A character got its residence (its plot). `property_info_id`, `reason` (level, command, admin, visit)."},
    {:housing_entered, "housing.entered", :content, :event,
     subject: :residence,
     doc: "A character entered a residence: a visit or going home. `relation` (owner, roommate, neighbour, visitor), `visitors` (the players in it now who are not the owner); the owner is a participant (`owner_character_id`)."},
    {:housing_decor_placed, "housing.decor_placed", :content, :event,
     subject: :residence, doc: "Decor went into the world (from the crate or bought straight into it). `decor_info_id`, `count`, `bought`."},
    {:housing_decor_removed, "housing.decor_removed", :content, :event,
     subject: :residence, doc: "Placed decor went back to the crate, or decor was destroyed. `how` (crated, destroyed, crate_all, plug_removed, admin), `count`."},
    {:housing_decor_acquired, "housing.decor_acquired", :content, :event,
     subject: :residence,
     doc: "Decor entered a residence's crate. `decor_info_id`, `count`, `source` (vendor, item, admin, gm); from the vendor also `paid` (it had a price) and the buyer's `relation`. The price is a `currency.changed`."},
    {:housing_decor_moved, "housing.decor_moved", :content, :rollup,
     rollup: [kind: :counter, scopes: [:character, :global], fields: []],
     doc: "Placed decor moved, rotated or scaled (counted per minute)."},
    {:housing_remodelled, "housing.remodelled", :content, :event,
     subject: :residence, doc: "A residence was remodelled (roof, wallpaper, entryway, door, sky, music, ground, interior wallpaper). `fields`."},
    {:housing_plug_placed, "housing.plug_placed", :content, :event,
     subject: :residence, doc: "A plug (house or FABkit) was placed on a plot. `plug_item_id`, `plot`, `facing`, `source` (owner, gm, empty: the Construction Yard a removed house leaves), `different` (how many different plugs the owner has placed so far)."},
    {:housing_plug_removed, "housing.plug_removed", :content, :event,
     subject: :residence, doc: "A plug was removed from a plot. `plug_item_id`, `plot`."},
    {:housing_plug_paid, "housing.plug_paid", :economy, :event,
     subject: :residence,
     doc: "A plug was paid for (placement or repair). `plug_item_id`, `plot`, `what` (place, repair), `credits`, `renown`, `items` (item ids and counts). The money and items are also `currency.changed` and `item.removed` (sink housing)."},
    {:housing_plug_repaired, "housing.plug_repaired", :content, :event,
     subject: :residence, doc: "A decayed plug was repaired (upkeep paid). `plug_item_id`, `plot`."},
    {:housing_plug_decayed, "housing.plug_decayed", :content, :event,
     subject: :residence, doc: "A plug with upkeep ran out (its harvest nodes stop until it is repaired). `plug_item_id`, `plot`."},
    {:housing_harvest_shared, "housing.harvest_shared", :economy, :event,
     subject: :residence,
     doc: "A neighbour harvested a node on the owner's plot and the owner's share of the yield was mailed to the owner. `plug_item_id`, `plot`, `percent`, `items` (item ids and counts sent); the owner is a participant (`owner_character_id`)."},
    {:housing_interior_buffs, "housing.interior_buffs", :content, :event,
     subject: :residence,
     doc: "A character in a residence got the decor buffs, or they changed with the decor. `spells` (Spell4 ids, empty: none left), `rested_bonus`, `entered` (true on arrival, false for a change of the decor)."},
    {:housing_active_prop, "housing.active_prop", :content, :rollup,
     rollup: [kind: :counter, scopes: [:character, :global], fields: []],
     doc: "Usable decor spawned or removed its creature (counted)."},
    {:housing_privacy_changed, "housing.privacy_changed", :content, :event,
     subject: :residence, doc: "A residence's privacy changed. `level` (0 public, 1 neighbours, 2 roommates, 3 private)."},
    {:housing_renamed, "housing.renamed", :content, :event, subject: :residence, doc: "A residence was renamed."},
    {:housing_neighbour_added, "housing.neighbour_added", :social, :event,
     subject: :residence, doc: "Two residences became neighbours (an accepted invite). The other character is a participant (`neighbour_character_id`)."},
    {:housing_neighbour_removed, "housing.neighbour_removed", :social, :event,
     subject: :residence, doc: "A neighbour was evicted (both ways). The other character is a participant (`neighbour_character_id`)."},
    {:housing_permission_changed, "housing.permission_changed", :social, :event,
     subject: :residence,
     doc: "A neighbour's permission changed. `permission` (0 neighbour, 1 roommate, 2 account); the neighbour is a participant (`neighbour_character_id`)."},
    {:housing_refused, "housing.refused", :content, :rollup,
     visibility: :admin,
     rollup: [kind: :counter, scopes: [:character, :global], fields: []],
     doc: "A housing request was refused (permission, limits, bounds, money, privacy). Debug rows carry `result`."},

    # ---- tradeskills, gathering, crafting (BezgelorWorld.Tradeskills, Zone.Harvest, Crafting;
    # docs/research/2026-10-11-crafting.md) ---------------------------------------------------
    {:tradeskill_learned, "tradeskill.learned", :progression, :event,
     subject: :tradeskill,
     doc: "A tradeskill was learned or relearned at a trainer (or granted). `dropped_tradeskill_id` when it replaced one, `cost`, `relearn` (progress kept)."},
    {:tradeskill_tool_granted, "tradeskill.tool_granted", :progression, :event,
     subject: :tradeskill,
     doc: "A gathering tradeskill's Novice tool was granted (on learning, or at login for a gatherer without one). `tradeskill_id`, `item_id`."},
    {:tradeskill_dropped, "tradeskill.dropped", :progression, :event,
     subject: :tradeskill, doc: "A primary tradeskill was dropped (its progress is kept for a relearn)."},
    {:tradeskill_tier_reached, "tradeskill.tier_reached", :progression, :event,
     subject: :tradeskill, doc: "A tradeskill reached a new tier. `tier`, `xp`."},
    {:tradeskill_xp_gained, "tradeskill.xp_gained", :progression, :rollup,
     rollup: [kind: :counter, scopes: [:character, :global], fields: [:amount]],
     doc: "Tradeskill XP earned. `tradeskill_id`, `amount`, `source` (craft, harvest, fail, quest)."},
    {:tradeskill_schematic_learned, "tradeskill.schematic_learned", :progression, :event,
     subject: :schematic, doc: "A schematic was taught or discovered. `tradeskill_id`, `how` (taught, discovered, admin)."},
    {:tradeskill_talent_picked, "tradeskill.talent_picked", :progression, :event,
     subject: :tradeskill, doc: "A tech tree talent was picked. `tradeskill_id`, `bonus_id` (TradeskillBonus)."},
    {:tradeskill_talents_reset, "tradeskill.talents_reset", :progression, :event,
     subject: :tradeskill, doc: "A tradeskill's talents were reset. `tradeskill_id`, `cost` (copper)."},
    {:tradeskill_refused, "tradeskill.refused", :progression, :rollup,
     visibility: :admin,
     rollup: [kind: :counter, scopes: [:character, :global], fields: []],
     doc: "A tradeskill request was refused (max tradeskills, cooldown, money, unknown). Debug rows carry `reason`."},
    {:harvest_gathered, "harvest.gathered", :economy, :event,
     subject: :creature,
     doc: "A harvest node was gathered. `tradeskill_id`, `tier`, `drops` (item ids and counts), `xp`; location columns."},
    {:harvest_refused, "harvest.refused", :economy, :rollup,
     visibility: :admin,
     rollup: [kind: :counter, scopes: [:character, :zone, :global], fields: []],
     doc: "A harvest was refused (tradeskill tier, range, depleted). Debug rows carry `reason`."},
    {:craft_completed, "craft.completed", :economy, :event,
     subject: :schematic,
     doc: "An item was crafted. `tradeskill_id`, `item_id`, `count`, `materials` (item ids and counts consumed), `xp`, `variant_schematic_id` for a grid craft, `additives`."},
    {:craft_failed, "craft.failed", :economy, :event,
     subject: :schematic, doc: "A craft failed: a circuit craft lost its roll (the fail output and failXp are given). `tradeskill_id`, `item_id` (the fail output, 0 if none), `xp`, `kind`, `fail_chance`."},
    {:craft_salvaged, "craft.salvaged", :economy, :event,
     subject: :item,
     doc: "An item was salvaged into materials. `item_id`, `type_id`, `power_level`, `yield` (item ids and counts); item events carry the sink or source `salvage`."},
    {:craft_rune_installed, "craft.rune_installed", :economy, :event,
     subject: :item, doc: "Runes were engraved into gear. `item_id`, `runes` (the rune in each slot), `cost`."},
    {:craft_rune_removed, "craft.rune_removed", :economy, :event,
     subject: :item,
     doc:
       "A rune was cleared from gear. `item_id`, `rune_id`, `recovered` (back in the bags), `cost` (credits), `service_tokens` when paid with those."},
    {:craft_rune_slot_added, "craft.rune_slot_added", :economy, :event,
     subject: :item,
     doc:
       "A rune slot was added to gear. `item_id`, `slot_type` (1 Air to 7 Fusion), `cost` (credits), `service_tokens` when paid with those."},
    {:craft_rune_slot_rerolled, "craft.rune_slot_rerolled", :economy, :event,
     subject: :item,
     doc:
       "An empty rune slot changed element. `item_id`, `slot_type`, `cost` (credits), `service_tokens` when paid with those."},
    {:craft_discovered, "craft.discovered", :progression, :event,
     subject: :schematic, doc: "A grid craft found an undiscovered variant. `tradeskill_id`, `parent_schematic_id`."},
    {:craft_refused, "craft.refused", :economy, :rollup,
     visibility: :admin,
     rollup: [kind: :counter, scopes: [:character, :global], fields: []],
     doc: "A craft was refused (unknown schematic, no station, materials, bags full). Debug rows carry `reason`."},

    # ---- collection ----------------------------------------------------------------------
    {:mount_unlocked, "mount.unlocked", :collection, :event, subject: :spell4, doc: "A mount was unlocked."},
    {:mount_summoned, "mount.summoned", :collection, :event, subject: :spell4, doc: "A mount was summoned."},
    {:pet_unlocked, "pet.unlocked", :collection, :event, subject: :spell4, doc: "A vanity pet was unlocked."},
    {:pet_summoned, "pet.summoned", :collection, :event, subject: :creature, doc: "A vanity pet was summoned."},
    {:costume_saved, "costume.saved", :collection, :event, doc: "A costume slot was saved. `slot`, `cost`."},
    {:dye_unlocked, "dye.unlocked", :collection, :event, subject: :dye, doc: "A dye colour was learned."},
    {:collection_unlocked, "collection.unlocked", :collection, :event,
     doc: "Another collectable unlocked (pet flair, generic unlock). `kind`, `id`."},

    # ---- system --------------------------------------------------------------------------
    {:server_started, "server.started", :system, :event, visibility: :admin, doc: "A server started. `server`, `version`."},
    {:server_stopped, "server.stopped", :system, :event, visibility: :admin, doc: "A server stopped. `server`, `reason`."},
    {:zone_started, "zone.started", :system, :event, visibility: :admin, doc: "A zone instance process started. `kind`."},
    {:zone_stopped, "zone.stopped", :system, :event,
     visibility: :admin, doc: "A zone instance process stopped. `reason`, `uptime_s`."},
    {:script_error, "script.error", :system, :event, visibility: :admin, doc: "A zone script hook raised. `module`, `hook`."},
    {:alert_raised, "alert.raised", :system, :event,
     visibility: :admin, doc: "An F9 alert started firing (including abuse detectors). `rule`, `severity`, `message`, `key`."},
    {:alert_cleared, "alert.cleared", :system, :event, visibility: :admin, doc: "An alert stopped firing. `rule`."},
    {:packet_unhandled, "packet.unhandled", :system, :event,
     visibility: :admin, doc: "A client message with no handler. `opcode`, `server`."},
    {:admin_action, "admin.action", :system, :event,
     visibility: :admin,
     doc: "A portal admin action (the audit log's twin). `action`, `target_type`, `target_id`; the actor account is the admin."},
    {:gm_command, "gm.command", :system, :event,
     visibility: :admin, doc: "A GM chat command was run. `command` (the verb only), `allowed`, `via` (chat for a `!` line, slash for `/c`)."},

    # ---- player bug reports (BezgelorWorld.BugReport; docs/design/bug-reports.md) ----------
    {:bug_reported, "bug.reported", :system, :event,
     subject: :bug_report,
     doc: "A player filed a bug report. `source` (chat, client_window, field_kit), `area`, `quest_id`, `length` (never the text)."},
    {:bug_cancelled, "bug.cancelled", :system, :event,
     visibility: :admin, doc: "A `/c bug` conversation ended without a report. `reason` (cancelled, expired), `step`."},
    {:bug_refused, "bug.refused", :system, :event,
     visibility: :admin, doc: "A bug report was refused. `source`, `reason` (rate_limited, too_soon, empty, too_long)."},
    {:bug_filed, "bug.filed", :system, :event,
     visibility: :admin, subject: :bug_report, doc: "The sync job created a bead for a report. `bead_id`, `area`."},
    {:bug_status_changed, "bug.status_changed", :system, :event,
     subject: :bug_report, doc: "A report's status changed with its bead, or its player withdrew it or took that back. `from`, `to`, `bead_id`."},
    {:bug_reply_sent, "bug.reply_sent", :system, :event,
     subject: :bug_report, doc: "The player was mailed the reply to a report. `status`, `mail_id`."},

    # ---- player commands for everyone (docs/design/player-commands.md) ---------------------
    {:memory_recorded, "memory.recorded", :system, :event,
     subject: :memory,
     doc: "A player recorded what they remember of the original game (`/c remember`). `zone_id`, `target_creature_id`, `quest_id`, `encounter_id`, `length` (never the text)."},
    {:memory_refused, "memory.refused", :system, :event,
     visibility: :admin, doc: "A `/c remember` was refused. `reason` (rate_limited, too_soon, empty, too_long, no_account)."},
    {:stuck_started, "stuck.started", :character, :event,
     doc: "A player asked `/c stuck` and the wait began. `world_id`, `zone_id`, `wait_s`."},
    {:stuck_cancelled, "stuck.cancelled", :character, :event,
     visibility: :admin, doc: "A `/c stuck` wait ended without a move. `reason` (moved, damaged, combat, died, left, cancelled, teleported)."},
    {:stuck_refused, "stuck.refused", :character, :event,
     visibility: :admin, doc: "A `/c stuck` was refused. `reason` (cooldown, combat, encounter, dead, mounted, taxi, pending, not_in_world, already_waiting)."},
    {:player_unstuck, "player.unstuck", :character, :event,
     doc: "`/c stuck` moved a player. `from_world_id`, `from_zone_id`, `from_x`, `from_y`, `from_z`, `to_world_id`, `to_zone_id`, `to_x`, `to_y`, `to_z`, `destination` (resurrection_point, instance_start, instance_exit, bind_point, zone_entry, faction_start), `distance`; an instance_exit has no `to_*` or `distance` (the return location is the connection's). Repeated starts at one place are a map bug."},
    {:why_asked, "why.asked", :system, :event,
     doc: "A player asked `/c why`. `about` (quest, target, ability, item, hidden, nothing_found), `answer` (blocked, nothing_wrong, unknown_condition, not_found), `quest_id`, `creature_id`."},
    {:guess_asked, "guess.asked", :system, :event,
     doc: "A player asked `/c progress`. `level` (the fidelity level shown), `scope` (zone, instance), `guesses` (how many were listed)."},

    # ---- system (per-minute performance rollups; same names as F9's polled events) -------
    {:zone_population, "zone.population", :system, :rollup,
     visibility: :admin,
     rollup: [
       kind: :gauge,
       scopes: [:zone],
       fields: [
         :players,
         :creatures,
         :queue_len,
         :tick_p50_ms,
         :tick_p95_ms,
         :tick_max_ms,
         :lateness_p95_ms,
         :lateness_max_ms
       ]
     ],
     doc:
       "Per zone instance, sampled every 10 s by F9's poller. `lateness_*`: how long after its due time a tick started (its wait in the zone's mailbox)."},
    {:world_online, "world.online", :system, :rollup,
     visibility: :admin,
     rollup: [kind: :gauge, scopes: [:global], fields: [:players, :zones]],
     doc: "Players online and running zone instances."},
    {:connection_queues, "connection.queues", :system, :rollup,
     visibility: :admin,
     rollup: [kind: :gauge, scopes: [:global], fields: [:count, :total, :max]],
     doc: "World connection send queues (mailbox lengths)."},
    {:packet_totals, "packet.totals", :system, :rollup,
     visibility: :admin,
     rollup: [kind: :gauge, scopes: [:global], fields: [:packets, :bytes]],
     doc: "Packets and bytes sent since start (monotonic: a minute's traffic is the difference of maxima)."},
    {:vm_system, "vm.system", :system, :rollup,
     visibility: :admin,
     rollup: [kind: :gauge, scopes: [:global], fields: [:memory_mb, :process_count, :run_queue, :ets_tables]],
     doc: "BEAM numbers."},

    # ---- debug tier (only while toggled on) ----------------------------------------------
    {:debug_position, "debug.position", :system, :debug,
     doc: "A position sample (every 2 s while moving). `x`, `y`, `z`, `rotation`."},
    {:debug_packet, "debug.packet", :system, :debug, doc: "A client message received. `opcode`, `bytes`."}
  ]

  @by_name Map.new(@entries, fn {name, type, category, tier, opts} ->
             [feature, event] = String.split(type, ".", parts: 2)
             subject = Keyword.get(opts, :subject)

             {name,
              %{
                name: name,
                type: type,
                category: category,
                tier: tier,
                subject: subject && Atom.to_string(subject),
                subject_key: subject && String.to_atom("#{subject}_id"),
                visibility: Keyword.get(opts, :visibility, :player),
                rollup: opts |> Keyword.get(:rollup) |> then(&(&1 && Map.new(&1))),
                telemetry: [:bezgelor, String.to_atom(feature), String.to_atom(event)],
                doc: Keyword.fetch!(opts, :doc)
              }}
           end)

  if map_size(@by_name) != length(@entries), do: raise("duplicate event names in the taxonomy")

  types = Enum.map(@entries, &elem(&1, 1))
  if length(Enum.uniq(types)) != length(types), do: raise("duplicate event types in the taxonomy")

  for {_, _, category, _, _} <- @entries, category not in @categories,
      do: raise("unknown category #{inspect(category)}")

  @by_type Map.new(@by_name, fn {_name, entry} -> {entry.type, entry} end)

  @doc "The schema version stamped on every row."
  @spec version() :: pos_integer()
  def version, do: @version

  @doc "The categories, in the order of the design."
  @spec categories() :: [atom()]
  def categories, do: @categories

  @doc "The entry for an event name, or `nil`."
  @spec fetch(atom()) :: map() | nil
  def fetch(name), do: Map.get(@by_name, name)

  @doc "The entry for a stored type string, or `nil`."
  @spec by_type(String.t()) :: map() | nil
  def by_type(type), do: Map.get(@by_type, type)

  @doc "Every entry, in the order of the catalogue."
  @spec all() :: [map()]
  def all, do: Enum.map(@entries, fn {name, _, _, _, _} -> Map.fetch!(@by_name, name) end)

  @doc "Every event name."
  @spec names() :: [atom()]
  def names, do: Enum.map(@entries, &elem(&1, 0))

  @doc "The types of a tier (`:event`, `:rollup`, `:debug`)."
  @spec types(atom()) :: [String.t()]
  def types(tier), do: for(e <- all(), e.tier == tier, do: e.type)

  @doc "The tier-1 types a player may see in their own view (`visibility: :player`)."
  @spec player_types() :: [String.t()]
  def player_types, do: for(e <- all(), e.tier == :event, e.visibility == :player, do: e.type)

  @doc "The `:telemetry` event names of every entry (F9's handlers attach to these)."
  @spec telemetry_events() :: [[atom()]]
  def telemetry_events, do: Enum.map(all(), & &1.telemetry)

  @doc "The `:telemetry` event name of an event name (raises on an unknown one)."
  @spec telemetry_event(atom()) :: [atom()]
  def telemetry_event(name), do: Map.fetch!(@by_name, name).telemetry
end
