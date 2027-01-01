# Architecture: how Bezgelor's server fits together

This is a tour of the Bezgelor server for anyone who wants to understand it or work on it. It follows a
player from launching the WildStar client to fighting in a zone, and names the real modules and files
along the way, so you can open the code next to the text. You don't need to know Elixir: where a word
might be new, it links to the [glossary](../glossary.md), and [Why Elixir & OTP](../why-elixir.md)
explains the ideas the server is built on.

The client is the original WildStar client, unchanged. Everything on these pages is the server side:
the programs that answer the client, run the game world and keep its records.

![Overview: the WildStar client talks to three servers in turn, all inside one Bezgelor server](diagrams/overview.svg)

## The parts

Bezgelor is one Elixir project split into several [apps](../glossary.md#umbrella-app), each a folder
under `apps/`. They are built and started together.

| App | What it does | Start reading at |
|---|---|---|
| `bezgelor_auth` | The login server ([STS](../glossary.md#sts)): checks the password and hands out a game token | `apps/bezgelor_auth/lib/bezgelor_auth/sts/handler.ex` |
| `bezgelor_realm` | The realm server: turns the game token into a session key and points the client at the world server | `apps/bezgelor_realm/lib/bezgelor_realm/application.ex` |
| `bezgelor_world` | The world server: characters, zones, creatures, spells, quests, groups, mail and everything else in the game | `apps/bezgelor_world/lib/bezgelor_world/zone/instance.ex` |
| `bezgelor_protocol` | The client's binary protocol: [frames](../glossary.md#frame), encryption, [packets](../glossary.md#packet), [handlers](../glossary.md#handler), and the network listeners | `apps/bezgelor_protocol/lib/bezgelor_protocol/connection.ex` |
| `bezgelor_data` | The game's static data (creatures, spells, items, zones, quests), extracted from the client's files and held in memory | `apps/bezgelor_data/lib/bezgelor_data/store.ex` |
| `bezgelor_db` | The database: accounts, characters, inventories, guilds, mail and the rest, through [Ecto](../glossary.md#ecto) | `apps/bezgelor_db/lib/bezgelor_db/characters.ex` |
| `bezgelor_events` | The event system: one record of what happens in the game, for the website, the admin pages and our own analysis | `apps/bezgelor_events/lib/bezgelor/events.ex` |
| `bezgelor_portal` | The website: public pages (including this one), the player account pages and the admin pages, in [Phoenix](../glossary.md#phoenix) and [LiveView](../glossary.md#liveview) | `apps/bezgelor_portal/lib/bezgelor_portal_web/router.ex` |
| `bezgelor_api` | A small status API: server status, zones, players online, health checks | `apps/bezgelor_api/lib/bezgelor_api/router.ex` |
| `bezgelor_bots` | Player bots: programs sign in over a WebSocket and play characters of their own, under the same rules as everybody. Off unless the server turns it on | `apps/bezgelor_bots/lib/bezgelor_bots/body.ex` |
| `bezgelor_core` | Game rules that don't need a process: entities, unit ids, telegraph shapes, creature AI, movement paths, the spatial grid | `apps/bezgelor_core/lib/bezgelor_core/` |
| `bezgelor_crypto` | The ciphers and key exchange the client expects (SRP6, RC4, the packet cipher), password verifiers and two-factor codes | `apps/bezgelor_crypto/lib/bezgelor_crypto/` |
| `bezgelor_dev` | A development aid that records packets the server doesn't handle yet, to help work out the protocol | `apps/bezgelor_dev/lib/bezgelor_dev.ex` |
| `bezgelor_module_api` | The interface a server module is written against: the module behaviour, its settings, and the hooks (payloads that a module may filter or receive as events). It depends on nothing else, and core never depends on a module | `apps/bezgelor_module_api/lib/bezgelor/hooks.ex` |
| `bezgelor_modules` | The registry that starts the modules compiled into a build, enables them per realm, builds the hook table, and runs a module's migrations and event process | `apps/bezgelor_modules/lib/bezgelor/modules.ex` |
| `bezgelor_mod_xp_rates` | A server module: a realm-wide experience multiplier | `apps/bezgelor_mod_xp_rates/lib/bezgelor_mod/xp_rates.ex` |
| `bezgelor_mod_account_achievements` | A server module: an achievement one character completes counts for the account's other characters | `apps/bezgelor_mod_account_achievements/lib/bezgelor_mod/account_achievements.ex` |
| `bezgelor_mod_dungeon_scaling` | A server module: a dungeon or raid made for a small group admits that many players and scales its creatures' health and damage to match | `apps/bezgelor_mod_dungeon_scaling/lib/bezgelor_mod/dungeon_scaling.ex` |
| `bezgelor_mod_rune_broker` | A server module: vendors a realm chooses also sell runes | `apps/bezgelor_mod_rune_broker/lib/bezgelor_mod/rune_broker.ex` |
| `bezgelor_mod_auction_bot` | A server module: a seller and a buyer for the commodity exchange and the auction house, for realms with few players | `apps/bezgelor_mod_auction_bot/lib/bezgelor_mod/auction_bot.ex` |
| `bezgelor_mod_rulesets` | A server module: rules a player takes on for a new character, such as Hardcore, with rewards for keeping to them | `apps/bezgelor_mod_rulesets/lib/bezgelor_mod/rulesets.ex` |

## One server, one program

All of it runs as one program: one [BEAM](../glossary.md#beam) node, started with `iex -S mix phx.server`
(`scripts/start.sh`). The three game servers, the website and the status API are separate listeners
inside it, each on its own port (`config/config.exs`):

| Listener | Port | App |
|---|---|---|
| Login (STS) | 6600 | `bezgelor_auth` |
| Realm | 23115 | `bezgelor_realm` |
| World | 24000 | `bezgelor_world` |
| Website | 4000 | `bezgelor_portal` |
| Status API | 4002 | `bezgelor_api` |
| Bot Link (off by default) | 4510 | `bezgelor_bots` |
| PostgreSQL (the database, a separate program) | 5433 | used by `bezgelor_db` |

Because everything shares one node, the website can ask the world server who is online, or move a stuck
character, by calling its functions directly (`BezgelorWorld.Portal`). There is no internal network API
between the parts.

Inside the node, the work is done by thousands of small [processes](../glossary.md#process): one for each
player's connection, one for each running zone, one for each character's achievement tracker, and so on.
They share nothing and talk by [messages](../glossary.md#message). That design, and the reasons for it,
run through every part of this walkthrough.

## The walkthrough

1. [Logging in](1-logging-in.md): the login server, the realm server, and the character screens.
2. [The wire](2-the-wire.md): how bytes become packets and packets become actions, and how the real client checks our packets.
3. [Into the world](3-into-the-world.md): the world server's processes, zone instances, entities and movement.
4. [Fighting](4-fighting.md): spells, telegraphs, creatures, death, loot, experience and quests.
5. [Behind the scenes](5-behind-the-scenes.md): the game data in memory, the database and how player progress is saved, the event system, the website and its admin pages, and the tests.

## Finding your way in the code

- Each app keeps its code in `apps/<app>/lib/` and its tests in `apps/<app>/test/`. A module named
  `BezgelorWorld.Zone.Instance` lives in `apps/bezgelor_world/lib/bezgelor_world/zone/instance.ex`: the name
  tells you the path.
- Most modules start with a `@moduledoc`, a plain-language description of what the module is for. It is the
  best first thing to read.
- `scripts/test_all.sh` runs every app's tests and prints a summary. The repository's `README.md` explains
  how to set up a machine.
- Values we chose ourselves, rather than took from the client or from retail sources, are listed with their
  reasons in `docs/design/designed-values.md`. How we label data by how sure we are is in
  [Where we differ](../wildstar-delta.md).
- Bezgelor began as a port of [NexusForever](../glossary.md#nexusforever), the C# WildStar server, and many
  modules say which NexusForever class they follow. NexusForever's source is the best second opinion on how
  the protocol works. [Where Bezgelor's messages differ from NexusForever's](../../protocol_deviations.md)
  lists the differences, with the date we compared them.
- `docs/architecture.md` is an older, longer document from an earlier stage. Some of its diagrams name
  processes that no longer exist; where it and these pages disagree, these pages and the code are current.
