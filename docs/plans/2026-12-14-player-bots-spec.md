# Player bots: specification (2026-12-14, revision 2.10)

Status: **approved 2026-12-14.** Implementation starts with the 1.2.4 milestone, in the phases of section 13.3.
Brains run **out of process** and connect over a low-latency JSON link, so anyone can run their own bots. The
server has no test features: the bot launcher runs tests and the bots report their own results. Revision 2.8
settles how a program signs in (R7): with a token copied from the website. Revision
2.9 adds the statistics on the user's bot page and the staff page (13.1). Revision 2.7 corrected what section 3 says
exists today and describes the body as built: a real connection without a socket. Revision 2.10 adds quests
that an item starts (4.4) and gives the basis for the warm share (11.1).

Scope: the bot system of Bezgelor: bots that play with and against each other, bots that play with people, and
bots that engineers test with. The module system has its own design
(`docs/plans/2026-12-14-modules-design.md`, issues #2252 to #2255); section 6 says where the two meet.

---

## 0. Summary (one page)

**What a bot is.** A bot is a real character on a bot account, in the database like any other. Inside the
server it has a **body**: a connection process with no game socket. The body enters the world through the same
world-entry path, and every action goes through the same packet handlers, validation, rate limits, cooldowns,
quest log, loot rules and movement checks a player's does. A fix to a player path fixes bots, and a bot finding
is a player bug.

**Brains run outside the server.** What a bot *decides* comes from a **brain** in another process, connected
over **Bot Link**: a published, versioned, low-latency JSON protocol (WebSocket). The brain receives
**percepts** (what the bot's client would know: who is in view, casts, damage, quest updates, chat). It sends
**intents** ("cast the ability in slot 3 at this target", "walk to here", "accept this quest from this
giver"). The body turns each intent into the client message a player's client would send, and the handlers
decide whether it works.

| Who runs the brain | Where | Used for |
|---|---|---|
| **Our fleet** (`bezgelor_fleet`, Elixir, its own service) | out of process, same host or a separate one | companions, the living world, engineers' test runs |
| **Anyone else** | any language, any host | league players' bots, self-hosters' own bots, experiments |
| **A test** (ExUnit) | the test process, over Bot Link | a test drives one bot step by step |

Out of process makes "no shortcuts" structural. A brain cannot call into the server because it is not in the
server: it has only Bot Link, and Bot Link has only player actions.

**Our brain** is a utility engine of the kind AzerothCore's mod-playerbots settled on:
- Strategies contribute triggers, and triggers propose actions with a relevance score.
- Multipliers scale or veto actions. Each tick the best action that is possible and useful wins.
- Above that sits a goal layer (what to do for the next hour, from the bot's personality and schedule) and a
  planner (how: a quest route, a travel route, a gathering loop).
- New skills are new strategies, dropped in as modules.

The day-one bot's quest and blocker knowledge, the NPE session's client habits and the encounter simulator's
role play move into this one brain.

**Core, not a plugin.** The bot system is core. In the server, `bezgelor_bots` owns:
- Bot Link, the bodies, bot accounts and link tokens;
- caps and budgets, labelling, the name pool and the safety rules;
- the data model, the admin pages and the metrics.

Our fleet is also the **launcher**: it owns the brain, personalities, the population director, and test runs with
their results. The server knows nothing about tests. Modules extend the fleet (strategies, personalities, phrase packs) and may read bot events in the server. They never get a
way around the body, the budgets or the safety rules.

**What it costs and how we know.** Every number in section 11 is a target to validate, not a measurement.
Phase 1 measures:
- one **Warrior** levelling 1 to 15 on a test server through real paths;
- link latency, CPU and memory per bot, and the zone tick cost.

Then a Spellslinger, to find the brain's limits.

**What is already there.** Two things bots need have shipped: movement and packet-rate checks for every
connection (`MovementCheck`, `RateLimit`), and a 200 m view range for players, so a crowded zone does not send
every movement to everyone. One setting is still to change: the movement check logs by default, and it must
reject where bots run.

**Open decisions:** none (section 15). The answers are in section 1.4.

---

### 0.1 What is built (1.2.4)

The server's half: accounts, tokens and the two roles; the ` [bot]` label wherever a name is sent; a connection without a
socket; Bot Link with its door, limits, activity tiers and kill switch; the body with the intents and percepts in
[bot-link.md](../design/bot-link.md), which is the reference for the protocol as it is; the user's bot page with
tokens and statistics; the staff page with who does what, how it runs and the tokens; and
an example program, `tools/botlink/hunter.py`. A bot enters, walks, fights, loots, dies, gets up and talks within the rules.

Where it differs from the sections below:

- `hello` may name an earlier `session`, so that a repeated `ref` is known after a lost connection.
- Telegraphs come with `cast_start` at once; there is no separate `urgent` message. A hot bot's frame waits 50 ms.
- At least 20 bots away from people are awake, whatever the share says, so that one person's few bots play.
- A bot that could not enter is reported with `not_attached`.
- `seed` works where the server allows it (`allow_seed`, never in a production build); a bot's pets, its harvest, its
  crafting and the rewards of events and challenges still use the zone's dice.
- The body steps a straight line with the terrain's height; choosing a way is the program's.
- Nameplate labels other than the name, the map, headroom, latency and per-user limits on the admin page, and the `!bots` chat commands are not built.
- No JSON Schemas or conformance kit yet.

Not built: our own brain (`bezgelor_fleet`), companions and group fill, the launcher, the living world, level gear, and every
measurement of section 11. No number there has been confirmed.

---

## 1. Goals and non-goals

### 1.1 The three uses (equal weight)

1. **Bots with and against each other: a living world.**
   - About 250 bots per faction at varied levels: questing, gathering, crafting, fighting, travelling, resting,
     dancing in the capital.
   - Later: duels, PvP and battlegrounds.
   - The world feels inhabited without hurting the people in it.
2. **People with bots.**
   - A player groups with bots. A bot follows, fights its role, loots fairly and takes simple commands.
   - A self-hosted world with one player feels populated.
   - Group content (group quests, dungeons) is playable with a tiny audience: the owner-approved group fill.
3. **Engineers testing with bots.**
   - Scripted, seeded, repeatable runs: level a class 1 to 15, run a quest chain, run a dungeon, run a
     regression drill.
   - The bots report their own results, in the published-report format.
   - Usable from a laptop against the test server, and in CI.
   - People outside the project can also run their own bots, because Bot Link is public.

### 1.2 Non-goals (for this spec)

- **Replacing creature AI.** Bots are players, not creatures. Creature AI (`BezgelorCore.AI`,
  `Zone.CreatureCombat`) is unchanged, except where a bot finds a bug in it.
- **A faster-than-real-time simulator.** The zones run on wall-clock timers (`Process.send_after`), so runs
  take real time. Section 8.3 says what determinism we can honestly promise.
- **Conversational chat, bot gear optimisation and bot economy in early phases** (owner, O3 and O10): templated
  chat now; conversation, trading and markets are later phases.
- **A navmesh in early phases** (owner, O5): a road graph now, a navmesh in a later phase.

### 1.3 Already decided elsewhere

These come from the owner's decisions of 2026-10-22 and 2026-12-14:

| Ref | Decision | Effect on this spec |
|---|---|---|
| S5 | Group-fill companions are server-run, part of the game, and stay on production and testing. | Companions are one role of this system (section 9). Server-run now means: our fleet, under the server's caps. |
| S4 | "Bots belong on the bot league instance" (production stance for *player-written* bots). | Who may connect external bots where is N2: for now our fleet only on production; production realms for bots come later. |
| S6, D26 | The league's sample bot is Python, speaks the game protocol, and sees only what the client sees. | Bot Link is the natural league connection. The sample bot moves onto it (N3). |
| D23 | Companions are labelled through the nameplate's guild-name text. | Extended to every bot, plus a "[bot]" name suffix (L1, section 10.3). |
| D24 | Companions speak the wire over loopback (same handlers and validation). | **Replaced** by the owner's O1 answer: the brain is out of process over Bot Link; the body in the server still goes through the same handlers. |
| D25 | Group fill goes to production after two weeks on testing with no companion-caused crash or stuck group. | Phase 3 exit (section 13). |
| 2026-12-14 | "Plugins and bots should be first class things. Bots can use the plugin framework but they shouldn't be just-another-plugin." | Section 6. |

### 1.4 The owner's decisions (2026-12-14)

| # | Question | Answer | Where it lands |
|---|---|---|---|
| O1 | How bots reach the handlers | **Out of process by default, over a low-latency JSON connection, so people can run their own bots externally.** | sections 4 and 12; new N1-N4 |
| O3 | Bots and the economy | Agreed: no market, trade or mail with humans; **comms, gear and economy are later phases**. | 9.4, 13 |
| O4 | Travel in test scenarios | **Configurable; the default is travel without teleports. Recalls are fine.** | 5.3 |
| O5 | Navigation | **Road graph now; navmesh a future phase.** | 5.3, 13 |
| O6 | Bot levels above 1 | **Both: levelling by play and assigned levels**, with the assigned level capped by R6. | 4.5 |
| O8 | CI budget | Agreed, but **no in-process bots**. How bots are used depends on the need; the spec supports the use cases and does not prescribe a split. | 8.2 |
| O9 | Label text | **"Bot" and "Companion" now; lore labels later.** | 10.3 |
| O10 | Chat | **Templates now; conversational in a future phase.** | 10 |
| O11 | Bot names | **Generated from lore names, and players cannot take them, like WoW warlock demon names.** | 7.4, 14 |
| O12 | Bot guilds | Agreed: not before phase 5. | 10.3 |
| O13 | Do bots count for game rules? | **Yes for game rules.** | 6.3, 10.3 |
| O14 | First class | **Warrior and Spellslinger: the simple class soon so we can test, the difficult one later to understand the limits.** | 13 |
| O2 | Population bots on production | **Not at first.** Production gets intentional companions for group activities only; population bots run on the testing realm and self-hosted worlds. Decide again after phase 4 has run on testing. | 4.5, 9, 13 |
| O7 | Server dice | First answer: a configurable deterministic mode. **Changed in 2.4: an optional seed the bot gives when it starts** (R4). | 8.3 |
| N1 | Bot Link transport | **WebSocket**, JSON text frames. | 4.4 |
| N2 | Who may connect their own bots, where | **For now:** league, players for their own bot accounts; self-hosted, the operator decides; testing realm, admins and named testers; production, our fleet only, for companions. **Later:** production realms made specifically for bots, where external bots connect. | 12, 13 |
| N3 | The league's sample bot | **Yes, move it to Bot Link** (amends S6/D26). The game protocol stays open. | 13 |
| N4 | How the fleet runs | **Its own systemd service**, started with the world, health-checked and restarted; possibly on a **separate server**, as monitoring is. | 4.2, 16 |
| L1 | How obvious bots are in game (asked after N4) | **A "[bot]" suffix on the displayed name, for now**, as the simplest marker. The guild-line label stays. Visual effects or a uniform look can come later if needed. | 10.3 |
| R1 | Limits (2.4) | **Configurable per server**: bots in total, bots per owner, login and action rates. Every bot has an owner. No per-zone cap. | 4.5, 11.3 |
| R2 | Test and setup features in the server (2.4) | **Removed; the launcher manages all of it:** the test setup command, the test-run tables, scenarios. Assigned levels stay, under R6. | 8, 14 |
| R3 | Who judges success (2.4) | **The bot reports its own results**, from what a player's client knows. The server has no test observer. Server health is read from the usual metrics. | 8.1 |
| R4 | The dice seed (2.4) | **Part of the bot-start call** (`attach`), where the server allows it. | 4.4, 8.3 |
| R5 | Full-wire load testing (2.4) | **Out of scope:** not the point of bots. | none |
| R6 | Assigned levels (2.5) | **A bot can be given any level up to the highest level on the owner's account.** | 4.5, 9.2 |
| R7 | Who may connect (2.6) | **A user with the bot role signs in to the website, copies a token from the bot page, and the program signs in to the bot API with it.** Tokens expire after 30 days (the server's setting). No program ever holds a password or a two-factor code. | 12 |
| R8 | Connections (2.6) | **One connection carries many bots**; a user may open several. Full lifecycle for 1 or 100 bots: create, list, attach, detach, delete. | 4.4 |

---

## 2. Principles

Each principle comes from the request or from research, and each says how it will be checked.

1. **Same paths, no shortcuts.**
   - A bot acts only through intents that its body turns into ordinary client messages for the real handlers.
   - A brain is a separate process and has no other way in. Bot Link has no operation that reaches a zone or
     context directly.
   - Inside the server, the body's code is checked: an `xref` test fails the build if `bezgelor_bots` calls a
     zone or database context except through the connection and the few read paths section 5 allows.
   - The encounter simulator, which calls the zone API directly with unlimited resources, stays as a tuning
     tool. It is not a bot body.

2. **Honest actions, bounded knowledge.** What a bot *does* is exactly what a player can do. What it *knows*
   is limited by a declared tier (section 5.2):
   - `client`: what the client sees, plus client tables.
   - `guide`: plus what a player with a wiki and a map knows (the spawn list, quest routes, vendor stock),
     shipped as a public data pack.

   Server internals are never given to any bot, test or otherwise.

3. **A swappable brain, in any language.** Bot Link is the brain interface. Our fleet's brain is one
   implementation. A behaviour tree, a scripted test, a learned policy, or someone's Python script attaches the
   same way. Inside our fleet the brain is also a pure Elixir behaviour (`Fleet.Brain`), so strategies can be
   unit-tested and replayed.

4. **Data over code for who a bot is.** Personality, level band, home zones, class and role, sociability,
   aggression, skill and schedule are data (section 7). Code says *how* to quest; data says *whether this bot
   likes to*.

5. **Party play is first-class, not bolted on.** Following, assisting, role play, loot etiquette and commands
   are core strategies with their own tests, from phase 3. The leader's intent outranks a bot's own goals.

6. **Bots never harm the people around them.**
   - They yield nodes, tags and quest mobs to humans. This is enforced in the server where it can be (section
     9.4), so a third-party brain cannot ignore it.
   - They stay quiet by default.
   - They never trade with humans or touch the market in early phases.
   - They are always labelled.
   - A bot that is reported for getting in someone's way is a bug.

7. **Budgets are enforced by the server, not hoped for from brains.**
   - Per-world caps, per-owner caps and activity tiers apply. Each server sets its own.
   - Intent rate limits come on top of the player packet limits.
   - A brain that sends too much is throttled; one that will not stop is detached.
   - The server never trusts a brain to be polite.

8. **Everything a bot does is observable and explainable.**
   - The server sees every intent, every refusal and every percept stream.
   - Our brain also reports its decision traces (the candidate actions, their scores, the winner) over Bot
     Link, so the admin page can answer "why is this bot standing still?"

9. **Determinism where it is possible, honesty where it is not.** Our brain is deterministic given a seed and a
   percept stream. A whole run is reproducible within a stated tolerance, not to the bit (section 8.3).

10. **One mechanism over many special cases** (AGENTS.md). A dungeon mechanic is a strategy or a multiplier,
    not an `if` in the bot loop. A class is a set of strategies, not a fork of the brain.

---

## 3. What exists today, and what carries over

### 3.1 Inventory

**Day-one bot** (`apps/bezgelor_world/test/support/day_one/`: `bot.ex` about 7,900 lines, plus `knowledge.ex`,
`wire.ex`, `report.ex` and `clock.ex`)
- What it is:
  - A wire client (`TestClient`, real framing and encryption) that levels a character 1 to 15.
  - It acts only through client messages, but decides by reading the server: `Instance.get_entity`,
    `creatures_in_range`, and the quest log in the database.
  - It has strict and fast modes, a blocker taxonomy, the report schema `bezgelor.day_one.v1` and time-budget
    runs. It is not seeded.
- Carries over into the fleet's brain:
  - `Knowledge.plan/1` (objective classification) becomes the questing planner's core.
  - The blocker taxonomy becomes the run report's blocker kinds.
  - The combat habits (v2: heal under 50%, shield under 75%, rest, repair) become class strategies.
  - The clock categories become report metrics.
- `bot.ex`'s loop is replaced by the engine; its knowledge is kept.

**NPE wire session** (`test/e2e/npe_session_test.exs`)
- What it is: a scripted wire session through the New Player Experience. It waits through unit casts and
  follows world changes.
- Carries over:
  - Its client habits (stand still through a cast, follow the right `ServerChangeWorld`, answer cinematics)
    become **body** behaviour in the server, so every brain gets them.
  - The test itself stays on the game wire as a protocol-fidelity test (section 8.4).

**Encounter simulator** (`lib/bezgelor_world/encounter_sim*`)
- What it is:
  - A five-to-forty-bot group in a real instance, socketless, calling the zone API directly.
  - Pure per-tick role decisions (`EncounterSim.Bot.decide/4`: dodge, interrupt, position, heal or attack).
  - Per-encounter `Strategy` modules for five instances, and `bezgelor.encounter_sim.v1` reports.
- Carries over:
  - The role logic and the per-encounter strategies become the fleet's combat and dungeon strategies.
  - The simulator itself stays as a tuning tool (it can scale boss health, which bots may not).
  - Real-path bot runs check its results (section 8.4).

**TestClient and `Wire`** (`test/support/`)
- What they are: a headless client with oracle checks and the client-message encoders. They import ExUnit.
- Carry over:
  - The encoders move into `bezgelor_protocol`, out of test support. The body uses them to build
    client messages.
  - `TestClient` remains for game-wire fidelity tests.

**Sweep player** (`test/support/sweep/player.ex`)
- What it is: plays one quest per fresh character through the day-one bot's handles.
- Carries over as a test family: "each quest of zone X, one per fresh character".

**Trust checks** (`movement_check.ex`, `rate_limit.ex`, `trust_checks.ex`)
- What they are: movement speed and distance checks, and per-connection message-rate limits by family. Rate
  limits reject in production (`RATE_LIMIT_MODE`); the movement check logs by default.
- Bodies pass both like any client. The movement check must be in reject mode where bots run.

**Bot kit** (`tools/botkit/`, Python)
- What it is: a game-protocol client for the bot league, with message layouts and golden vectors.
- Carries over: the layouts and vectors check the server's own percept decoders. Its sample bot later moves onto
  Bot Link (N3).

**Event stream** (`apps/bezgelor_events`)
- What it is: the one event API, its taxonomy, its tiers and the Postgres sink.
- Every event gets an `actor_kind` (`human`, `bot`), so analytics, portal achievements and leaderboards can
  tell bots apart.

**Group manager** (`group/manager.ex`, `group/core.ex`)
- What it is: accepts any process as a member's connection.
- Bodies join groups as players do. Nothing special is needed.

**Creature activity** (`zone/creature_activity.ex`)
- What it is: idle creatures sleep unless a player is within about 2 cells (100-unit cells, 200 range).
- Bodies are players to the zone, so they wake creatures. Parked bodies stand where no creatures wake
  (section 11).

### 3.2 What does not carry over

- **Writing session keys into the database** (`day_one_test.exs`). Bot sessions come from a link token, which
  reaches only its owner's bot accounts (section 12). They never apply to a human account.
- **`!teleport` as travel.** The default is travel as a player: foot, mounts, taxis, transmats and recall. A
  launcher may teleport only through an admin command its account is allowed to use (O4).
- **Reading zone state to decide.** Brains get percepts and the public data pack. Server internals go to no bot (section 5.2).

### 3.3 Server gaps that bots expose (prerequisites, not bot work)

| Gap | Evidence | Why it matters for bots | Phase |
|---|---|---|---|
| The movement check only logs by default | `TrustChecks` defaults `movement: mode: :log` | A body moving wrongly is recorded, not stopped. With third-party brains rejecting is a must. | 1 |
| Limits that only the client applies | Audited in phase 1 | A third-party brain has no client to hold it to them. Any such limit is a player bug too, and is fixed in the server, not in brains. | 1 |
| No navmesh, no pathfinding | `vanity_pets.ex:16` "no navmesh"; creatures walk straight lines | Bots in straight lines look robotic and get stuck | 1 (road graph), later navmesh |
| Connection has no transport seam | `connection.ex`: socket, crypto and handler dispatch in one GenServer | The body needs the dispatch without the socket | 0 |
| One session per account | `WorldManager` keys sessions by account | One bot account per bot character until that changes | none |

---

## 4. Architecture

### 4.1 Overview

```
  Brains (out of process)                          Server (one BEAM node per world)
 ┌───────────────────────────┐                   ┌──────────────────────────────────────────────┐
 │ bezgelor_fleet (ours)     │   Bot Link        │ bezgelor_bots (core)                         │
 │  Director, personalities  │   JSON over       │  BotLink.Endpoint   WebSocket, auth, mux     │
 │  Brain: agenda/planner/   │◀═ WebSocket ════▶ │  BotLink.Session    one per link             │
 │         engine            │   (many bots      │  Bots.Body (×bot)   client side of one bot   │
 │  Launcher: test runs,     │    per link)      │  Bots.Manager       caps, tiers, parking     │
 │          results          │                   │  Bots.Companions    group-fill requests      │
 ├───────────────────────────┤                   │  Bots.Names         lore name pool           │
 │ anyone's bot (any lang.)  │◀═════════════════▶│  Bots.Metrics       telemetry, traces        │
 ├───────────────────────────┤                   │                                              │
 │ an ExUnit test (inline)   │◀═════════════════▶│            │ client messages  ▲ server msgs  │
 └───────────────────────────┘                   │            ▼                  │              │
                                                 │  Connection (no socket) → handlers → Zone    │
                                                 └──────────────────────────────────────────────┘
```

**In the server (core, `bezgelor_bots`).**
- **`BotLink.Endpoint`**: a WebSocket listener with its own port. It checks link tokens and holds one
  `BotLink.Session` per connection. A session multiplexes many bots: one connection can drive a whole fleet.
- **`Bots.Body`**: one process per online bot, playing the part of the **game client**.
  - It starts a real `BezgelorProtocol.Connection` that has no socket, and holds the other end of it.
  - It turns intents into client messages, and the server messages it receives into percepts.
  - If either process stops, the other does too: a crash is a disconnect, cleaned up by the connection's own exit
    path and the zone's monitor.
- **`Bots.Manager`**: per-world caps, per-owner caps, activity tiers, parking, the kill switch. The server's
  half of population control.
- **`Bots.Companions`**: takes group-fill requests from players and asks a connected companion provider (our
  fleet) for bots of the missing roles.
- **`Bots.Names`**: the bot name pool (section 7.4).
- **Dependencies.** `bezgelor_bots` depends on `bezgelor_world`, `bezgelor_protocol` and `bezgelor_db`.
  `bezgelor_world` does not depend on it. Each world's configuration switches it (`bots.enabled`).

**Out of process (ours, `bezgelor_fleet`).**
- A separate Elixir release, run as its own systemd service (N4), started with the world, health-checked and
  restarted on failure. It may run on the world's host or on a separate server, as monitoring does. It can also run on a laptop against the test server, or in CI.
- It holds:
  - the brain (section 4.3) and personalities;
  - the population director (which bots to bring online, with what goals);
  - the companion provider;
  - test runs and their results (section 8).
- It uses only Bot Link. It has no Erlang distribution link to the server.

**Out of process (anyone's).** Any program that speaks Bot Link with a valid token. It is
bound by the same caps, tiers, rate limits and rules as our fleet.

### 4.2 The body

`Bots.Body` is a GenServer in the server.

**Transport seam (the one server change the body needs).**
- `Connection` owns the socket, the encryption, the rate limits, the dispatch to handlers and the player's
  `session_data`. A bot uses **the same module**, started without a socket and with a *sink*: the body's pid.
- Inbound, the body hands it `{opcode, payload}`, the bytes after decryption. They go through the same
  `handle_packet`, so the rate limits, the state checks, the reader and the handler all run.
- Outbound, what would be encrypted and written to the socket is sent to the sink as `{opcode, payload}`.
- Everything else is unchanged: the zone and the handlers keep calling `Connection.send_packet/3` and sending
  their messages to the connection's pid, and logout, disconnect and crash clean-up are the player's.
- No handler changes. The connection marks `session_data` with `bot: true`, used for labelling and metrics,
  **never to change a rule**.
- The body is a separate process, so a slow brain or a busy percept queue never blocks the connection.

**From intent to client message.**
- The body encodes each intent with the shared `Wire` writers into the bytes a client would send, and hands
  them to the connection. Every handler's `read` stays on the path, so a reader bug fails for bots too.
- The body then reports the intent's result on the link. The result is:
  - the server's own answer where the protocol has one (a cast result with its reason, a quest state change, a
    vendor error); or
  - `sent` where it has none.

**Client duties.** The body behaves like the stock client where the server expects it, so that no brain has to
know these rules:
- **World entry:** character select, world entry, the NPE awakening answer.
- **Loading:** it answers cinematics and confirms teleports (`ServerChangeWorld`, then loading done). While
  loading, intents are held.
- **Casting:** it stands still through its own casts that have a cast time. A move intent during such a cast is
  refused with `casting` unless it says `interrupt: true`.
- **Movement:** it turns `move_to` into a stream of `ClientEntityCommand` movement updates at the client's
  cadence (measured from a client capture), at the unit's real speed, following terrain height. The trust
  checks then see a normal client.
- **GCD:** it respects the global cooldown before sending, as the client's action bar does.

**Server-enforced etiquette.** The yield rules of section 9.4 (no tagging a creature a human is engaging, no
harvesting a node a human is near) are checked in the body before an intent is sent. A third-party brain cannot
ignore them. A refused intent says why (`yield_to_player`).

**Perception.**
- The body decodes the server messages it subscribes to into percepts.
- Undecoded opcodes are dropped at once, before any parsing.
- Percepts are batched per bot per link frame (section 4.4).
- **Mailbox hygiene:** a body whose mailbox passes a bound (default 10,000) is reported and parked.

**No brain attached.**
- When a bot's link drops, its body stays in the world for a grace period (default 60 s) to reconnect, as a
  player's character lingers after a disconnect. It then logs out.
- A body with no brain never acts.

### 4.3 Our brain (in `bezgelor_fleet`)

```elixir
defmodule Fleet.Brain do
  @callback init(profile :: map(), seed :: integer()) :: state
  @callback decide(state, percepts :: Fleet.Percepts.t(), now_ms :: integer()) ::
              {[Fleet.Intent.t()], state, trace :: Fleet.Trace.t() | nil}
  @callback command(state, Fleet.Command.t()) :: {:ok, state} | {:reply, String.t(), state}
end
```

- **Pure.** No processes, no network, no clock other than `now_ms`, and no randomness other than the brain's own
  seeded `:rand` state carried in `state`.
- The fleet runs one process per bot, holding the brain state and feeding it percepts from the link.
- Purity is what makes a brain unit-testable from recorded percept streams and replayable (section 8.3).

The default brain, `Fleet.Engine`, has three layers.

**1. Agenda (minutes to hours).**
- It picks the current **goal** from the personality, the schedule and the bot's state. Goals are things like
  `level_up_in(zone)`, `gather(material, n)`, `craft(item)`, `rest_in_town`, `follow(leader)`, `run(task_list)`,
  `log_off`.
- It re-evaluates on events (level up, goal done, goal failed, leader command) and at least every few minutes.
- A goal is chosen by a seeded weighted draw from goal desires, which are functions of personality and state.

**2. Planner (seconds to minutes).**
- It turns a goal into a **plan**: an ordered list of tasks with completion tests. Examples:
  - `level_up_in(zone)` becomes: quests in reach, then `plan/1` per objective (from `DayOne.Knowledge`), then
    `{:travel, giver}`, `{:accept, quest}`, `{:kill, creature, n}`, `{:turn_in, quest}`.
  - `travel` becomes a route over the road graph, taxis, transmats and recall (section 5.3).
- Plans are data, so the admin page shows them and a test asserts on them.
- A failed task gives a **blocker** (the day-one taxonomy) and a replan. A task that fails repeatedly is given
  up, recorded and avoided.

**3. Engine (sub-second): triggers, actions, values, multipliers.** This is the mod-playerbots model, adapted.
- **Engine states.** A bot is in one of `:combat`, `:non_combat` or `:dead` (plus `:loading`). Each state has
  its own active strategy set. A state change is decided only at the top of `decide/3`.
- **Strategies** are named bundles. Each contributes:
  - trigger nodes, each a trigger name with the actions it proposes and their relevance;
  - multipliers;
  - a default action set.

  Strategies come in groups, and the strategies within a group are mutually exclusive. Examples: `follow`,
  `stay` and `guard`; or `tank`, `heal` and `dps`.
- **Triggers** are cheap predicates over cached **values**, O(1) by rule. A trigger slower than 20 µs in the
  benchmark suite fails the suite.
- **Values** are named, cached computations over percepts, each with its own refresh interval. Examples:
  `nearest_hostile`, `party_lowest_health`, `in_telegraph?`, `quest_targets_in_view`.
- **Actions** have `possible?/2`, `useful?/2` and `execute/2`. `execute/2` returns intents and nothing else.
- **Selection.**
  - Every fired trigger pushes its actions into one queue with relevance r.
  - Multipliers scale r. A multiplier of 0 vetoes the action for this tick: for example, a dungeon strategy
    vetoes "stand here" while a boss's beam is coming.
  - The highest-relevance action that is possible and useful runs.
  - Non-exclusive actions may join it where the game allows: an instant cast while moving, never a cast with a
    cast time.
- **Relevance bands** (adapted from mod-playerbots' `Strategy.h`):

  | Band | Relevance | Examples |
  |---|---|---|
  | survival | 90-99 | step out of a telegraph that will land, use a defensive, drink a potion |
  | leader command | 80-89 | "stay", "come", "attack my target" |
  | interrupt / dispel | 60-79 | interrupt a cast within its armor, cleanse |
  | heal | 40-59 | by urgency: under 35%, under 60%, under 95% |
  | position | 30-39 | role position, leave a hazard, catch up with the leader |
  | rotation | 10-29 | damage and threat rotation by class |
  | task | 5-9 | the planner's current task step |
  | fallback | 1-4 | auto-attack, wait, idle animation |

- **Fallbacks are mandatory.** Every combat strategy set must include a fallback action, or the bot idles in a
  fight. This is checked when strategy sets are built.
- **Class play.** Each class is a set of strategies built from its real action set: the LAS (Limited Action
  Set) loadout the bot chose, its ability tiers, AMPs and resources. The order of work is Warrior first
  (simple), then Spellslinger (difficult), then the rest (O14).
- **Skill model.** A bot's skill (from personality) sets four things:
  - its reaction time (with jitter);
  - its chance to see and step out of a telegraph;
  - its rotation quality;
  - its mistake rate.

  Players notice perfect bots and dumb bots alike. Skill is how both are avoided, per bot.
- **Trace.** Each decision may return a trace: fired triggers, candidates with relevance before and after
  multipliers, the winner, and why the others lost. The fleet keeps the last 200 per bot and sends them on
  request, or with each blocker, over Bot Link (`trace` messages), so the server's admin page can show them.

**Ticking.**
- The fleet decides per bot when a percept batch arrives (urgent percepts come at once), and otherwise at the
  rate its server tier allows (section 11).
- The server tells each bot its tier over the link. Our brain honours it, and a third-party brain is held to it
  by intent rate limits.

### 4.4 Bot Link: the protocol

Bot Link is public and versioned (`bezgelor.botlink.v1`), with a JSON Schema for every message, published in
the public repository with a conformance test kit. Design goals:
- low latency on the same host;
- simple enough for a newcomer's script;
- one connection for thousands of bots.

**Transport.**
- WebSocket, text frames, one JSON object per frame (N1). Compression is off by default for latency, and on
  request for remote links.
- The plain port listens on loopback only, for programs on the server's host. **Remote links must use TLS**,
  through Caddy as the portal does. There is no setting that opens the plain port to the network.
- Heartbeat every 15 s; a session with no heartbeat for 45 s is closed.

**One connection, many bots (R8).** A program signs in once; after that every message names its bot. A user may
open several connections, for example to split 500 bots into groups so that one drop affects one group.

**Lifecycle.**

| Step | Message | What happens |
|---|---|---|
| 1. Connect and sign in | `hello` with the token | the server checks the token, the owner's role and the account's standing, and answers `welcome` with the owner's limits |
| 2. Create (once per bot) | `create` with a list | the server makes a bot account and a character for each, through the normal character-create handler; each gets its own result |
| 3. See what you have | `list` | the owner's bots: name, class, level, online or not |
| 4. Bring into the world | `attach` with a list | the server queues the logins at its own rate; `attached` arrives as each bot enters |
| 5. Play | `do`, `see`, `result` | intents and percepts, below |
| 6. Log out | `detach` with a list | an ordinary logout; the other bots play on |
| 7. Remove for good | `delete` with a list | removes the character and its bot account; offline bots only; the name stays reserved |

```json
→ {"op":"hello","protocol":"botlink.v1","token":"blt_…","client":"bezgelor_fleet/0.1"}
← {"op":"welcome","session":"s-91c2","world":"testing","limits":{"online":5,"owned":20,"intents_per_s":20,"logins_per_s":2}}
→ {"op":"create","ref":1,"bots":[{"class":"warrior","race":"human","faction":"exile","path":"soldier","level":12},
                                 {"class":"esper","race":"aurin","faction":"exile","path":"settler","level":40}]}
← {"op":"created","ref":1,"results":[{"ok":true,"character":"Vrenna"},{"ok":false,"reason":"level_above_owner","max":35}]}
→ {"op":"attach","ref":2,"bots":[{"character":"Vrenna","knowledge":"guide","seed":42}]}
← {"op":"queued","ref":2,"count":1,"eta_ms":500}
← {"op":"attached","ref":2,"bot":"b-7","character":"Vrenna","self":{"guid":4211,"level":12,"class":"warrior","zone":"Algoroc","pos":[1201.5,-901.2,44.0]},"tier":"hot"}
→ {"op":"detach","ref":3,"bots":["b-7"]}
```

- **One bot or 100 is the same call** with a longer list (at most 100 per message). Each entry succeeds or fails
  on its own, so one bad entry does not undo the rest. A repeated `ref` returns the first answer again, so a
  retried `create` never makes a second set of bots.
- **The server paces logins**, so callers do not have to. At 2 a second, 100 bots are in after about 50 s.
- **Going over a limit** fails those entries with `limit_online` or `limit_owned`. Nothing is queued beyond a limit.
- **After a drop**, the bots stay in the world for the grace period (4.2). `attach` with the same characters takes
  them over where they stand, with no new login. A bot attached on a live connection is refused as
  `already_attached`.
- **A program that reads too slowly** must not fill the server's memory. The server first replaces outdated
  position updates with the newest one. It never skips events such as damage, quest progress or results. If the
  backlog still passes its bound (default 4 MB or 10 s), the server closes the connection with `too_slow`.
- **Isolation.** Each bot has its own body process, so one bot's crash detaches that bot only.
- `client` in `hello` is the brain's name and version. The server shows it on the admin page and puts it on the
  bot's events; a launcher also keeps it with each result, so only like-for-like runs are compared.
- `seed` in `attach` is optional (R4, section 8.3). A server that does not allow seeds refuses that bot with
  `seed_not_allowed`, rather than ignoring the seed silently.

**Intents** (brain to server). Each has a bot id and a client-chosen `id`; each gets one `result`.

```json
→ {"op":"do","bot":"b-7","id":17,"intent":"cast","slot":3,"target":88213}
← {"op":"result","bot":"b-7","id":17,"ok":false,"reason":"cooldown","retry_ms":1200}
→ {"op":"do","bot":"b-7","id":18,"intent":"move_to","pos":[1220.0,-880.4,45.1],"run":true}
← {"op":"result","bot":"b-7","id":18,"ok":true,"state":"moving","eta_ms":3100}
```

| Intent | Client message(s) |
|---|---|
| `move_to` (`pos`, `run`, `interrupt`), `stop`, `face`, `jump` | movement updates at the client cadence |
| `target` | set target |
| `cast` (`slot`, `target`), `cast_item`, `stop_cast` | `ClientCastSpell` by bag index (the client never names a spell) |
| `interact`, `activate` | interact, activate unit |
| `accept_quest` (`quest`, or `at` for a quest an item starts), `turn_in` (`reward`), `abandon` | quest messages |
| `loot`, `roll` (`need`, `greed`, `pass`) | loot messages |
| `vendor` (`buy`, `sell`, `repair`) | vendor messages |
| `equip`, `use_item`, `las`, `amp` | inventory and builder messages |
| `say` (`channel`), `whisper`, `emote` | chat (rate-limited in the body, section 10) |
| `invite`, `accept_invite`, `leave_group`, `ready_check` | group messages |
| `taxi`, `transmat`, `recall`, `resurrect`, `mount`, `dismount` | travel and death |
| `harvest`, `craft` | tradeskill messages (phase 5) |
| `duel`, `pvp` | PvP messages (phase 5) |

- **Quests an item starts** (the item's tooltip says "Use to start quest", such as A Lurking Threat in Everstar
  Grove). Such an item carries `starts_quest` (the quest id) in the inventory percepts and in `state`.
  - A brain accepts the quest with `accept_quest` and the item's `at`: the body sends the quest accept with the
    item's place, as the client does, and the server checks that the item is there.
  - `use_item` on such an item is refused with `starts_quest` and the quest id. For a player, using it casts
    nothing: the client opens the quest offer itself.

**Percepts** (server to brain). They are batched per bot, at most one frame per bot per 50 ms unless urgent:

```json
← {"op":"see","bot":"b-7","t":1847212,"ev":[
    ["enter",88213,{"kind":"creature","id":31024,"name":"Augmented Blade","lvl":4,"pos":[1230.1,-870.0,45.0],"hp":1.0,"hostile":true}],
    ["cast_start",88213,{"spell":"Slam","ms":1500,"telegraph":{"shape":"cone","pos":[1230.1,-870.0,45.0],"r":8,"deg":90,"facing":2.1}}],
    ["hp",4211,0.72],
    ["quest",3480,{"state":"accepted","obj":[[0,3,8]]}]
  ]}
← {"op":"tier","bot":"b-7","tier":"warm","decide_ms":1500}
← {"op":"urgent","bot":"b-7","ev":["telegraph_on_me",88213,{"lands_in_ms":700}]}
```

- Percepts are what the client would know: entities entering and leaving view (within the client's view
  range), positions, health, casts and telegraphs, damage and healing, quest and inventory changes, chat
  addressed to the bot or said near it, group state, loot windows and rolls, world changes, death, and the
  results of its own actions.
- A brain asks for its own state at any time (`{"op":"state","bot":…}`: inventory, quest log, abilities,
  group). It is the same state the client holds.
- **Subscriptions.** A brain says which percept kinds it wants (`subscribe`). Fewer kinds means less encoding
  on the server, and the body decodes only what someone is subscribed to.

**Commands, chat and traces.**
- Player commands to a bot (section 9.3) arrive as ordinary chat percepts.
- A brain sends its decision traces as `trace` messages. Traces are optional for third-party brains and
  standard for ours.

**Errors.**
- An unknown op or a malformed message gets an `error`, and the session continues.
- Ten errors a second closes it.
- Over-limit intents get `throttled` results with `retry_ms`.

**Versioning.** `botlink.v1` only grows (new ops, new fields). Removing or changing anything is v2, with v1
served alongside it for at least one league season.

### 4.5 Population: the server's half and the fleet's half

**The server's half (`Bots.Manager`, core).**
- It enforces the world's caps:
  - bots online in total;
  - bots online per owner;
  - logins per second and intents per second;
  - the hot and warm budget.
- **Every bot has an owner** (R1). Each bot has its own bot-only account, because the server allows one session
  per account today, so a cap per account would mean nothing. The cap counts bots by owner: the player who runs
  them, or the server operator for our fleet. More tokens or
  connections do not raise it. A second cap limits the bots an owner has in total, online or not.
- There is no cap per zone. Crowding is handled by the measured slowdown in 11.1, which a test server may switch
  off to find its limit.
- It assigns each bot its tier (section 11), parks bots when headroom runs out, and runs the kill switch.
- It cannot be argued with by any brain.

**The fleet's half (`Fleet.Director`).**
- It decides which bots to bring online within those caps: the configured population (count, level
  distribution, faction split, zones), personalities and schedules.
- It logs bots in and out on their schedules, staggered: at most 2 logins per second per world (the
  mod-playerbots login-storm issue #2808).
- It moves bots between level-appropriate zones by playing.

**Creating bots.**
- The fleet asks the server to create a bot character (`create`, section 4.4) with a class, race, faction and
  path. The server creates it through the normal character-create handler, on a bot account, with a name
  from the bot name pool (7.4).
- **Levels (O6, R6).** A bot levels by play, or the launcher asks for a level when it creates the bot
  (`"level":30` in `create`) or raises it later.
  - **The cap:** the highest level of any character on the owner's own account, on that realm. The server checks it
    and refuses a higher level with `level_above_owner`. Bots live on their own accounts, so they never raise the cap.
  - **Companions:** the cap comes from the player who asked for the companion, not from the fleet's owner.
  - **Our fleet's other bots:** the owner is the server operator, so the operator's account needs a character at the
    highest level the world should be filled to.
  - The server gives the level's abilities and quest kit, and marks the level as assigned on the bot's profile, so
    its data never claims the level was earned.

---

## 5. Knowledge of the world

### 5.1 Perception

Percepts are the client's picture, and that matters for honesty:
- A bot cannot see a creature outside view range.
- A bot cannot know a quest objective advanced until the server says so.

The day-one bot read the zone directly (`creatures_in_range`, ignoring view range). That stops.

### 5.2 Knowledge tiers

| Tier | Includes | How a brain gets it |
|---|---|---|
| `client` | client tables: quests, creatures, spells, items, zones, texts, taxis and transmats, schematics | from the player's own client files, extracted with `tools/extract/` (as the league plan's sample bot does), plus percepts |
| `guide` | plus the spawn list (where creatures and nodes usually are), vendor stock, quest givers' places, escort routes, teleporter doors, the road graph (5.3), known blockers | **the guide pack**: a versioned public data pack built from the public repository's captured and derived data, downloadable per build |

- **Enforcement.** Bot Link carries nothing above `client`. The guide pack is files, so the server cannot stop a
  brain using them, and does not need to: it holds only public data, and every action still goes through the
  handlers.
- **Labelling.** The tier a brain declares at `attach` is kept with its results, so they say which knowledge a
  result needed.
- **Why `guide` is fair.** A player with a wiki knows where the Augmented Blades spawn. A bot with that
  knowledge still has to walk there, see them, and yield to humans.
- **The `client` tier** lets a test show what knowledge a quest needs: "the Spellslinger run, `client` tier:
  stalls at quest X because its creatures are not in any table a player sees".

### 5.3 Navigation and travel

The server has no navmesh. The owner chose a road graph now and a navmesh as a future phase (O5).

1. **Straight segments with terrain height.**
   - The body follows ground height from `BezgelorData.Terrain` when it turns `move_to` into movement updates.
   - Brains plan in segments. A segment that climbs steeper than the walkable limit, or crosses a recorded
     stuck point, is not taken.
2. **Road graph.** A per-zone graph of walkable waypoints, shipped in the guide pack. Its edges come from:
   - roads and paths in the zone's own data, where the client tables hold them (to research: WorldPath and
     the spline tables);
   - creature patrol splines and escort routes;
   - **paths bots completed**: successful segments are reported back and merged by the fleet.
   - Human movement is not a source (event-stream positions are off by design).

   Planning is A* over the graph, then straight segments.
3. **Stuck handling** (our brain).
   - On no progress for N seconds: a side-step, a jump, a different edge.
   - The edge is marked bad for that bot, and for everyone after three bots.
   - Then `!stuck`, as a player would, rate-limited as for players.
   - Every stuck point is reported and shown on the admin map: a free bug finder for map data.
4. **Navmesh** (a future phase). Built offline from the client's terrain and collision data into a data
   directory, like the terrain heights. The planner's `route(from, to)` does not change.

**Travel (O4).**
- The default is travel as a player: foot, mounts, taxis, transmats, and **recall** (the player's own recall to
  their bind point is fine, owner).
- A launcher may teleport for speed through the ordinary admin command, where its account has that right. It
  records the run as not strict.

---

## 6. Core vs modules: where the bot system stands alone and where it extends

The owner's direction (2026-12-14): bots are first-class and **not just another plugin**. Bots *use* the module
system for extension. Out of process sharpens the line: the server's half is core, and the fleet is ours and
extensible. The hook mechanism itself is the modules design's to define; this section states what bots need.

### 6.1 Core (not replaceable by a module)

| Part | Where | Why it is core |
|---|---|---|
| Bot Link, the endpoint, sessions, the bot role and tokens | server | the only way in; the guarantee "same paths as a player" lives here |
| Bodies, the socketless connection, intent → message mapping, client duties, yield rules | server | a module that could add a raw intent could bypass the handlers |
| `Bots.Manager`: caps, tiers, budgets, the kill switch | server | a world's stability cannot depend on a module or a brain behaving |
| Bot accounts, the bot marker, labelling, the name pool, the safety rules (section 12) | server | never optional, never weaker by configuration |
| Knowledge tiers (nothing above `client` on the link) | server | honesty rules |
| The data model, admin pages and metrics | server | operated by us; comparable across brains |
| The Bot Link schemas and conformance kit | public repo | what others build on |
| The fleet's engine, base strategies (movement, travel, follow, loot, rest, repair, questing, class roles, party play, dungeon basics), launcher and result format | fleet | ours; they set the quality bar |

### 6.2 Extension points

**In the fleet** (strategies run where the brain runs):

| Hook (illustrative names; the modules design names them) | A module provides | Example |
|---|---|---|
| `fleet_strategies/0`, `fleet_actions/0`, `fleet_values/0`, `fleet_triggers/0` | strategy building blocks | a better Esper healer; a new dungeon's mechanics |
| `fleet_personalities/0` | archetypes and trait presets (data) | "Grizzled Exile miner" |
| `fleet_phrases/0` | phrase packs (data, per locale) | lore-flavoured Aurin small talk |
| `fleet_tests/0` | test definitions for the launcher | a module's own regression drill for its feature |
| `fleet_goals/0` | agenda goals with desire functions | "attend the module's custom event" |
| `fleet_brains/0` | a whole alternative brain implementing `Fleet.Brain` | a behaviour-tree brain |

**In the server** (read-only, through the server's module hooks):
- `on_bot_attached`, `on_bot_blocked`, `on_bot_command`, `on_bot_detached` notifications.
- A module may read the bot marker, for example to exclude bots from its own leaderboard.

**Rules for modules.**
- Fleet modules run in the brain's purity contract: percepts, values and the guide pack in, intents out.
- They are budgeted like core strategies. A strategy that breaks the O(1) trigger rule or the per-decision
  budget is reported by name and can be switched off without a restart.
- Server modules cannot add Bot Link ops or intents, change caps, or touch bot accounts.
- And Bot Link itself is the biggest extension point: anyone's program, in any language, is a brain.

### 6.3 Modules that change the game also change bots, with no bot code

- A body goes through every player path, so a module that hooks a player path (an XP-rate module, account-wide
  achievements, dungeon scaling) applies to bots automatically. The XP-rate module's 2x makes bot levelling
  twice as fast.
- Bots count for game rules (O13, owner): event scaling, group-scaled content, world bosses and zone completion
  treat them as players.
- A module may read the bot marker to *show* something differently. It may never give bots different rules in
  combat, loot, quests or movement. The module review checklist says so.

---

## 7. Our brain's settings for variety, and names

**Personalities belong to our brain only.** A brain runs outside the server, and its operator decides how it plays.
The server stores no traits, Bot Link has no field for them, and another operator's brain needs none.

They exist because one brain plays many bots. Without them, two hundred bots in the same place make the same choice:
the same quest, the same route, the same hours online. The traits are the dials that make them differ.

- **Living world:** what they are for.
- **Playing with bots:** skill and caution matter to the people in the group; the rest hardly does.
- **Testing:** every bot runs with the same neutral settings, so that runs compare.

Names (7.4) are the server's, and apply to every bot.

### 7.1 Personality as data

A personality is a data file per archetype in the fleet (`priv/personalities/*.json`, schema
`bezgelor.bot_personality.v1`). Each bot also carries its own rolled traits, kept by the fleet.

```json
{
  "id": "exile_quester",
  "label": "Steady quester",
  "faction": "exile",
  "races": ["human", "granok", "aurin", "mordesh"],
  "classes": {"warrior": 2, "esper": 1, "medic": 1, "stalker": 1, "engineer": 1, "spellslinger": 1},
  "role_preference": {"dps": 0.7, "tank": 0.15, "heal": 0.15},
  "paths": {"soldier": 1, "settler": 1, "scientist": 1, "explorer": 1},
  "level_band": [1, 20],
  "home_zones": ["Algoroc", "Celestion", "Galeras"],
  "traits": {
    "diligence":   [0.6, 0.9],
    "sociability": [0.2, 0.5],
    "aggression":  [0.3, 0.6],
    "curiosity":   [0.2, 0.6],
    "greed":       [0.2, 0.5],
    "chattiness":  [0.0, 0.2],
    "skill":       [0.4, 0.8]
  },
  "goals": {"level_up": 1.0, "gather": 0.2, "craft": 0.1, "socialise": 0.2, "explore": 0.1},
  "schedule": {"sessions_per_day": [1, 3], "session_minutes": [40, 180], "timezone_spread": "realm"},
  "phrases": ["common", "exile_casual"]
}
```

### 7.2 Traits

Traits are ranges. A bot's own value is drawn from its seed at creation, so two steady questers differ. They
feed:
- goal desires;
- skill (reaction, dodge, rotation quality, mistakes);
- group behaviour (sociability: accepts invites, emotes back);
- aggression (pulls more, takes elites, duels later);
- greed (loots everything, gathers more);
- chattiness (whether and how often it speaks, within section 10's limits).

### 7.3 Schedule and bands

- **Schedule.** Bots come and go: online windows, session lengths, breaks (`/afk` in town). A world whose bots
  never log off feels as wrong as an empty one.
- **Band and home zones** set where the director places a bot. A bot outgrows its band by playing and moves on.
- **Archetypes for phase 4** (modules add more):
  - quester, gatherer, crafter, explorer;
  - socialite (lingers in capitals and at events);
  - duellist (phase 5);
  - companion (party-first);
  - tester (driven by a test run).

### 7.4 Names (O11)

Bot names are generated from lore name parts per race, and **players cannot take them**, as WoW keeps warlock
demon names apart from character names:
- `Bots.Names` generates candidate names from per-race lore syllable sets. The sets are data, built from the
  client's own creature and NPC names and kept with a provenance label per the project's convention.
- Each generated name is registered in `bot_names` before the character is created. Name generation skips any
  name a human character already has.
- **Character creation refuses a name in `bot_names` for a human account**, with the client's ordinary "name
  unavailable" answer. Bots never take a human's name, and humans never take a bot's.
- Retired bots keep their names reserved, so an old bot's name never appears on a human.

---

## 8. Testing with bots

### 8.1 The launcher runs tests, the bots report

Testing is a use of bots, not a feature of the server (R2, R3). The server treats a test bot like any other bot.

```
bezgelor_fleet run levelling/warrior_exile_1_15 --seed 42 --server ws://localhost:4510
```

- **The launcher** decides which bots to start (race, class, faction, path), what each should do, the time limit
  and what counts as success. How it describes a test is its own business, not part of this spec or Bot Link.
- **The bots report their own results**: level times, deaths, blockers, and each quest tried with its outcome
  (works, broken, or not finished, with the reason). They know only what a player's client knows.
  - The limit: a fault the client cannot see, such as progress that was not saved, is missed. The check is the
    one a player has: log out, log back in and compare.
  - A stuck bot may be the bot's own fault, so a quest is called broken only when the failure repeats.
- **Quest coverage** is the launcher comparing those outcomes with the full quest list in the guide pack. Quests
  no bot tried are listed as not tested, with the reason where known (group, tradeskill, path).
- **The launcher keeps the results**: the seed, the server build, the brain version, the guide pack version, the
  start and end times, and the decision traces around each blocker. Our launcher writes a format that
  `tools/day_one/publish_report.py` and `compare_runs.py` can read through an adapter.
- **Server health is not in the results.** Zone tick times, player counts and alerts are in the usual metrics; a
  run's start and end times say where to look.

### 8.2 Use cases (O8)

No bot runs inside the server: every brain, ours, a test's or a third party's, connects over Bot Link. How bots
are used depends on the need, and the spec does not prescribe a split. It only has to support the range. These
are illustrations, not requirements on structure:

| Use case | Shape | Typical home |
|---|---|---|
| A test drives one bot step by step and asserts after each step | an ExUnit test as the brain, over Bot Link; examples: the NPE to the first quest hub, "accept quest 6878 with a full bag" | `mix test` (tag `:bots`), CI |
| Many bots at once | the fleet runs levelling lanes, dungeons with five bots, a population soak | the test server, on demand anywhere |
| A person plays with companions, or a world is populated | the fleet as companion and population provider | any world |
| A player or engineer runs their own bot | any language, a Bot Link token | league, self-hosted, testing |

- A test that uses its own Bot Link client does not involve the fleet's brain, so its failure points at the
  server, not at a brain.
- `scripts/limited.sh` and the heavy-job lock apply to long runs as they do to day-one and simulator runs.

### 8.3 Determinism: what we promise

The server runs on wall-clock timers in many processes, so a run cannot repeat to the bit. We promise three
levels.

1. **Brain determinism (exact).** Given the same seed and the same percept stream, our brain returns the same
   intents.
   - Bot Link makes recording natural: the fleet records each bot's percept and result stream (`--record`).
   - `bezgelor_fleet replay` feeds it to the brain offline and checks that the intents match.
   - This turns "the bot did something odd at 1:42:10" into a unit test, and lets a strategy change be tested
     against yesterday's recording.
2. **Run reproducibility (statistical).** The same seed, test, build and configuration give the same *outcome* within a
   tolerance stated per test. Example: level 15 reached, with level time within ±10% and
   the same blocker kinds. The launcher can repeat a test N times and report the spread.
3. **The bot's own dice in the server (R4).** A bot may give a `seed` when it starts (`attach`).
   - **Covered:** dice the server rolls for that bot alone: its critical hits, damage spread and procs, and its
     own loot rolls.
   - **Not covered:** dice shared with others, such as creature wander, creature AI, and loot a group rolls for.
     One bot must not set those for everyone nearby. So this narrows the spread between runs less than a
     server-wide seed would.
   - **The server decides.** `allow_seed` is off by default and production rejects it: a player could otherwise
     try seeds until one gave lucky crits and loot. Without a seed the dice are as random as a player's.
   - **The work:** the server rolls these with the shared `:rand` today. Each covered roll has to use a generator
     kept for the character instead. Phase 1 lists the rolls and converts those that matter to levelling.

### 8.4 Retiring the old harnesses

- **The day-one bot** keeps running until the fleet's levelling runs match its results: all twelve lanes
  within ±10% of the last day-one wave, with no new blocker kinds. It is then removed from test support.
- **The NPE session test** stays on the game wire as the protocol-fidelity test, with its assertions. A Bot Link
  version is added beside it.
- **The encounter simulator stays** as a tuning tool.
  - New check: for each simulated encounter, a real-path five-bot run at the tuned values must kill within the
    sim's reported range ±25%, or the difference is investigated.
  - The sim's unlimited resources are the known gap (#171).

---

## 9. Party play

### 9.1 Behaviour in a group (our brain)

- **Follow.** Formation by role:
  - the tank leads or holds;
  - healers stay behind at range;
  - melee and ranged sit in their bands, 3 to 8 m with jitter.

  When the leader takes a taxi or transmat, followers take the same one. A bot that loses its leader for more
  than 60 s walks to the leader's last known position and says so once.
- **Assist.** Bots attack the leader's or the tank's target. They do not pull unless told, or unless they are
  the tank and the group asked for a pace.
- **Roles.**
  - The tank holds threat and positions the target away from the group.
  - The healer triages: lowest effective health first, tank-weighted, cleansing, aware of its resources.
  - Damage dealers follow the rotation, interrupt in order, and stay out of telegraphs.
- **Dungeons.** The dungeon's strategy (from the encounter simulator's per-encounter strategies) is added on
  entering the instance and removed on leaving. Mechanics are multipliers and position values.
- **Rest and recover.** Bots wait for resources between pulls, release and run back, or accept a resurrection,
  as players do.

### 9.2 Group fill and companions

- **Turning it on.** The player turns on "Allow bot group fill" (a Field Kit setting) or uses the command
  `!bots fill`.
- **Requests.**
  - The leader asks with `!bots fill` or `!bots add healer`.
  - `Bots.Companions` in the server asks a connected **companion provider** (our fleet, N4) for bots of the
    missing roles at the group's level. Parked bots are used first; otherwise the fleet creates one at that
    level, up to the highest level on the requesting player's account (R6).
  - If no provider is connected, the player is told "No companions are available right now".
- **Limits.** At most 4 companions per group (it must still contain a human), never on the bot league, and
  within a per-world cap enforced by the server.
- **Leaving.** Companions leave when:
  - the leader dismisses them;
  - the content ends;
  - the group is idle for 10 minutes;
  - the last human leaves.
- **Labels.** Companions show "Companion" (O9).
- **Population bots in a group.** In a world with population bots, a human may also invite a nearby willing
  population bot. It then follows party rules until it leaves.

### 9.3 Commands

- **Delivery.** Commands reach a bot in party chat or a whisper, as chat percepts. Who may command:
  - the group leader;
  - the human who hired the companion;
  - in test worlds, a GM.
- **Prefixes.** Commands start with `!` in whispers. In party chat they need `@all`, `@<name>` or a role tag
  (`@healer stay`), so humans can talk freely.

| Command | Effect |
|---|---|
| `follow` / `stay` / `come` / `wait here` | movement group (exclusive) |
| `attack` / `assist <name>` / `stop` | combat focus |
| `passive` / `defensive` / `aggressive` | engagement stance |
| `pull` / `pace slow\|normal\|fast` | tank behaviour |
| `role tank\|heal\|dps` | switches role if the class has it (re-slots the LAS out of combat, as a player does) |
| `loot on\|off` / `loot quest` | what the bot loots for itself |
| `rest` / `ready?` | wait for resources; report readiness |
| `status` / `why` | one line: goal, plan step, health, resources; `why` gives the top candidates and the winner |
| `leave` / `dismiss` | leave the group |
| `help` | the list, one whisper |

- Every command gets at most one short reply.
- Commands are a fleet behaviour. A third-party brain may answer them its own way; the labelling and chat
  limits still apply.

### 9.4 Loot and fairness

- **Need, greed and pass.**
  - Companions **pass** on all equipment by default. They roll need only if the leader allows it.
  - A population bot in a human group greeds or passes, and needs only on items its class can use when no
    human in the group can.
  - Bot gear beyond the level's kit and what it earns by play is a later phase (O3).
- **Quest items and personal loot** follow the server's rules for every player.
- **Yield rules, enforced in the body (core):**
  - A bot does not attack a creature that a human is targeting, attacking, or moving toward within 30 m.
  - A bot does not harvest a node with a human within 40 m.
  - A bot does not loot a shared object while a human is in range.
  - Distances are designed values, recorded in `designed-values.md` when built.
  - Our director also steers bots away from zones and hubs where humans are questing.
- **No trade, mail or market between bots and humans** in early phases (O3, owner: economy is a later phase).
  Trade requests from humans are declined with the labelled reply.

---

## 10. Chat and social behaviour

### 10.1 Default: quiet, templated

The owner chose templates now and conversation later (O10). The limits are in the body, so they hold for every
brain:

| Channel | Default |
|---|---|
| Zone and world channels | **off.** With chattiness on, at most one bot line per channel per 10 minutes for the whole world, and only on a real event |
| Say (nearby) | rare: greetings to a human who greets first, a line on a level-up near a human; per bot at most one line per 5 minutes |
| Party | role chatter when useful ("need a moment", "pulling", "lost you"); at most one line per 30 s |
| Whisper | replies only: commands and the labelled reply |
| Guild | none before phase 5 (O12) |

- **Lines come from phrase packs:** data, per locale, with personality tags, templated, short, and with no
  invented lore claims.
- **Conversational chat** (a language model behind a module, off by default) is a future phase with its own
  design: cost, moderation, and how it is labelled.

### 10.2 Social presence without spam

Presence is mostly *seen*, not heard:
- bots resting in town, sitting, dancing at the capital's plaza;
- bots riding past and gathering at a world event.

Sociability sets how much a bot lingers in public places between goals.

### 10.3 Labelling (always on, enforced by the server)

- **Name suffix.** Every bot's name is shown as `Name [bot]` (L1), companions included. The suffix is added
  by the server wherever it sends a bot's name to a client (nameplate, chat, group, `/who`, mail headers,
  combat log); it is not part of the stored name.
  - The stored name stays bare (`bot_names`, the character row). Whisper, invite and every other name lookup
    accept both `Name` and `Name [bot]`.
  - A human account cannot create a name ending in `[bot]`; the client's name rules likely refuse brackets
    already, and the server refuses them regardless.
  - **Unverified:** that the client draws brackets and the longer name everywhere (nameplate width, chat links,
    the group frame, the right-click menu). Phase 0 checks this on the test server; if a place breaks, the fallback is a
    plain suffix the client draws, chosen there.
- **Nameplate.** Every bot carries its label in the nameplate's guild-name text: **"Companion"** for
  companions and **"Bot"** for everything else (O9). Lore labels come later. The server sets it on the body; no
  brain can change it.
- **Who list, portal and counts.** `/who`, the portal's who's-online and the realm population count humans and
  bots separately. The realm list shows humans only.
- **The labelled reply.** A whisper to a bot that is not a command gets one line, from the server if the brain
  does not answer within 2 s: "I'm a bot: a program plays this character." At most once per sender per hour.
- **Data.** Bot characters' events carry `actor_kind: bot`. Bots count for game rules (O13). Leaderboards,
  portal achievements, "first to" records and the open data mark or exclude them.

---

## 11. Performance budgets

**Every number here is a target or a guess to be measured.** Where a number comes from research, the source is
given. Phase 1 replaces guesses with measurements before phase 4 scales anything.

### 11.1 Activity tiers (assigned by the server)

| Tier | Who | Decisions allowed | Percept batching | Wakes creatures |
|---|---|---|---|---|
| `hot` | within 150 m of a human (mod-playerbots' `ForceWhenInRadius 150`), in a group with one, or a companion | intents up to 20/s; urgent percepts at once | 50 ms | yes |
| `warm` | active alone (chosen by the server within headroom) | up to 4/s | 250 ms | yes |
| `parked` | not needed now | none but `move_to` a safe spot, then `detach` | none (state on request) | no (stands in town) |
| `offline` | logged out | | | |

- **Active share.** The server keeps the share of warm bots at a level the measured headroom allows. The
  mod-playerbots default is about 10% of the alone population (`BotActiveAlone 10`), throttled by update time.
  - The starting values are `max_warm_share: 0.15` and `min_warm: 20`: at most 15% of the bots online are warm,
    but never fewer than 20, so a small server still has bots about.
  - Both are guesses: 15% is a little above the mod-playerbots default, and 20 is a floor for small servers. Phase
    1 measures what a warm bot costs and replaces them. The throttle below, which watches the real tick time, is
    the guard; the share only caps the work before it is measured.
  - A load test sets `max_warm_share: 1.0` and `throttle: false`, or the parked bots make the server look faster
    than it is.
- **Throttling.** Here it is throttled by the zone tick p95 of the zones the bots are in, against the existing
  alert threshold (125 ms, `Telemetry.Alerts`):
  - above 60% of it: no new warm bots in that zone;
  - above 80%: warm bots there are told to park.
  - `throttle: false` switches this off on a server used to find its limit. Production rejects that.
- **Parking.** A parked bot walks to a safe spot first and never vanishes in front of a human. A brain that
  ignores a park order has its intents refused and, after 30 s, is detached.

### 11.2 Targets (to validate)

| Measure | Target | Basis | Measured in |
|---|---|---|---|
| Bot Link latency, same host (intent in → handler dispatched) | p50 ≤ 1 ms, p99 ≤ 5 ms | designed (the owner asked for low latency) | phase 1 |
| Bot Link latency, same host (server message → percept frame out) | p50 ≤ 2 ms beyond the batching window, p99 ≤ 10 ms | designed | phase 1 |
| Server CPU per hot bot (body, JSON encode and decode, link) | ≤ 1% of one core | guess | phase 1 |
| Server memory per online bot (body, session, link share) | ≤ 1 MB, plus the zone's own per-player state, measured separately | guess | phase 1 |
| Percept traffic per hot bot | ≤ 20 KB/s uncompressed in a busy zone | guess | phase 1 |
| Fleet brain decision time | p50 ≤ 100 µs, p95 ≤ 1 ms per `decide` | guess, from the encounter simulator's pure `decide` being cheap | phase 1 |
| Trigger cost | ≤ 20 µs each | mod-playerbots' O(1)-trigger rule | benchmark suite |
| Zone tick p95 with 50 bots in one zone (no humans) | ≤ 1.25× the same zone without bots, under the alert threshold | designed | phase 4 entry |
| 500 bots online (250 per faction), 10% warm, humans in 3 zones | every zone tick p95 under the alert threshold; server-side bot CPU ≤ 1.5 cores on the test server; the fleet on the same host ≤ 1 core | guess | phase 4 exit |
| Logins | ≤ 2 bot logins per second per world; 500 online in ≤ 5 minutes | mod-playerbots issue #2808 | phase 4 |
| Position saves | the player rule (one per 5 s while moving); 500 moving bots means at most 100 writes/s | existing rule | phase 4 (if too much, a batched saver for everyone) |
| Movement relays to a human | bounded by bots in view range, not in the zone | shipped (200 m view range); re-measured with bots | phase 4 entry |

**Reference points from research** (not our measurements): mod-playerbots reports 5,000 bots on a 6-core 5700X
with 20 GB RAM at about 10% active, and advises "as few bots as possible". Our brains run outside the server and
parked bots cost only memory, which should help. That is still to measure.

### 11.3 Per-world caps (configuration)

```elixir
bots: [
  enabled: true,
  link: [port: 4510, external: false],
  limits: [total: 600, per_owner: 5, owned: 20, logins_per_s: 2, intents_per_s: 20],
  activity: [max_hot: 150, max_warm_share: 0.15, min_warm: 20, throttle: true],
  companions: [enabled: true, per_group: 4, per_world: 100],
  chat: :quiet, allow_seed: false
]
```

- The numbers are starting guesses. Each server sets its own (R1). `per_owner` and `owned` do not apply to the operator's
  own fleet, which is held by `total`.
- Every value is admin-visible.
- A world whose configuration does not mention bots has none.

---

## 12. Safety

1. **Bots never act on real players' accounts.**
   - Bot characters belong to accounts with `kind = 'bot'`, a column the portal, auth and realm servers check:
     - no password verifier, so no portal login and no STS login;
     - no email, never listed in account admin as a person.
   - The body refuses to enter a character whose account is not a bot account.
   - There is no path by which a human account becomes a bot account, or the reverse.
   - A database constraint ties `bot_profiles.character_id` to a bot account.
2. **Who may connect (R7): your account, a bot role, and a token per program.**
   - **The role decides.** The server already has accounts, roles and permissions, so bots use them:
     - `bots.run`: may create and run bots. Granted through a "Bot user" role.
     - `bots.companions`: may supply companions to players. Our fleet's account only.
     - `bots.manage`: the admin page (13.1).
   - **Signing in happens on the website.** The user signs in as usual, with two-factor if they have it, and
     opens the bot page, which the menu shows only to users with the role. There they make a token for each program
     and copy it out.
   - **Bot Link accepts tokens, never passwords.** People will run bot programs written by strangers, and two-factor
     does not suit a program that reconnects unattended.
   - **What a token can do:** create, run and delete its owner's bots on one world, and nothing else. It cannot reach
     the owner's own characters, the website or any other account. It is shown once, stored hashed, named by the
     user, listed on their account page, and expires after 30 days (the server's setting),
     renewable there.
   - **Every bot belongs to the token's user.** Limits count per user, across all tokens and connections.
   - **Cutting off is immediate.** Revoking a token closes its connections and logs its bots out. Removing the role or
     suspending the account does that for every token the user has. These bots get no reconnect grace period.
   - **Wrong tokens are rate-limited** per address, and repeated failures are logged and raise an alert. A connection
     that has not signed in within 5 s is closed. The answer never says whether a token exists.
   - **Tokens never appear in logs**, traces or the admin page.
   - **Who gets the role where** is N2: players on the league; whoever the operator chooses on self-hosted worlds;
     admins and named testers on testing; only our fleet's account on production. On every
     world, links from outside the operator's own network also need `external: true` in the configuration.
   - **Our fleet** uses the same door: an operator-owned account with both permissions, and a token kept in the
     service's secrets.
3. **No privilege beyond a player's.**
   - Bot Link has no test or admin operation. An admin command from a bot is an ordinary chat command, and works
     only if the operator gave that account the right, with the same audit as for a person.
   - What the server does give bots, and players do not get, is short: the client duties (4.2), group fill asking
     the fleet for companions (9.2), an assigned level up to the owner's highest (4.5), and the optional seed where allowed (8.3). Everything else special to bots
     is a restriction: the label, the name pool, yielding to humans, limits and the kill switch.
4. **No exploits.**
   - Bodies pass the trust checks in reject mode: the phase 0 gate, and a must with third-party brains.
   - Every limit the client enforces that the server does not is a server bug and is fixed in the server, where it
     belongs.
   - A refused intent reports its reason. Our brain files `server_trusts_client` blockers when the server lets
     through something a client could not do.
5. **Intent limits.**
   - Per bot, per tier (11.1), on top of the per-connection packet limits the handlers apply.
   - Per session: ten protocol errors a second closes it.
6. **Economy isolation.** No mail, trade or market between bots and humans in early phases. Economy events are
   summed by `actor_kind`, and an alert fires on any bot-to-human flow outside group loot rules.
7. **Kill switch.** `!bots off` (GM), an admin button, and `enabled: false` in the configuration each:
   - park every bot within one tick;
   - refuse new attaches;
   - log bots out within a minute.

   Revoking one token, or removing one user's role, does the same for that program or user.
8. **Abuse by humans.**
   - Commands come only from leaders or hirers.
   - Bots decline invite and duel spam with a cooldown per inviter.
   - A companion led more than 5 minutes outside its band's zones says goodbye and leaves.
9. **Privacy.**
   - Percepts carry only what the bot's client would see: nothing about humans beyond that.
   - Our fleet keeps chat percepts only in the trace window. Published reports redact chat.

---

## 13. Admin, observability and phases

### 13.1 Admin

**The user's page, `/settings/bots`** (shown in the menu to users with the bot role):
- **Tokens:** make one for a program, copy it once, renew it, revoke it.
- **Now:** each bot's level, what it is doing, for how long, and what its program says about it.
- **Statistics with graphs,** for the last 24 hours, 7 days or 30 days: kills, deaths, quests, levels gained, damage
  and time played; kills, deaths and quests over time; the level race, the top hunters, the creatures hunted most, and
  a line of highlights.
- The numbers come from the event stream, which already records every character's. Bots need no tables for them.

**Portal `/admin/bots`** (a LiveView, permission `bots.manage`; read-only with `server.view_metrics`):
- **Runtime statistics with graphs,** for the last hour or 24 hours: bots in the world and near people, requests and
  refusals a minute, memory, why requests were refused, kills per hour and by owner. A sample a minute, in memory.
- **What each bot is doing,** and what its program says about it.
- **Links.** Connected sessions by user and token name: client name, bots, intents per second, errors, latency.
- **Population.** Online by world and zone, tier, level band, faction and archetype; the headroom and throttles;
  login rates.
- **Map.** Bots by zone: dots by tier, stuck points, the road graph overlay.
- **Bot detail.**
  - Profile (owner, origin, assigned level, brain name and version).
  - The goal, plan and traces the brain sent.
  - Its recent intents and results, blockers and chat.
  - Controls: park, wake, log out, send command, detach.
- **Companions.** Groups with companions, requests, refusals.
- **Users and tokens.** Who has the bot role, their tokens and bots; revoke a token, remove the role, change a user's limits.

**GM chat commands.**
- `!bots status`
- `!bots park|wake|kick <name|zone|all>`
- `!bots why <name>`
- `!bots off|on`

### 13.2 Metrics and events

- **Telemetry** under `[:bezgelor, :bot, ...]`:
  - `link` (latency, frames, bytes);
  - `intent` (kind, result);
  - `asked` (every intent that arrives), `refused` (reason);
  - `tier_change`, `attach`, `detach`, `blocker`, `stuck`, `command`, `chat_suppressed`.
- **LiveDashboard metrics** in `BezgelorWorld.Telemetry.metrics/0`.
- **The event stream** gets bot rows through `actor_kind`, plus a `bots` category, in the same taxonomy.
- **Refusals are the best signal.** A refused intent means a brain thought it could do something the server said
  it could not. Either the brain is wrong, or the server is, which is a player bug.

### 13.3 Phases and exit criteria

**Phase 0: prerequisites and measurement (server work, no bots).**
1. Run the movement check in reject mode on the test servers.
2. Start `Connection` without a socket. Pin it with a test: a socketless connection and a TCP connection given the
   same client messages produce the same server messages.
3. Move the client-message encoders out of test support.
4. Measure player-visibility fan-out with the 200 m view range: one zone, 1/10/50/100 socketless players moving, then zone tick and
   messages per second.
   Include 150 and 200: an outside load tester reports lag starting at about 200 in one zone.
5. Check the `[bot]` name suffix in the client (L1): nameplate, chat, whisper reply, group frame, `/who`,
   right-click menu, mail. Record what draws and what breaks.

Exit: trust checks in reject mode with the day-one bot passing them; the socketless-connection test green; the
fan-out table published; the name-suffix check recorded.

**Phase 1: one bot levels 1 to 15 on the test server through real paths, measured.**
- Server:
  - `bezgelor_bots` with Bot Link v1 (the intents and percepts a levelling bot needs), bodies with client
    duties, the bot role, website-issued tokens, the full lifecycle
    (create, list, attach, detach, delete), `Bots.Manager` with limits and tiers;
  - the seed on `attach`, the name pool, and the labels.
- Fleet:
  - the engine with its three layers, the questing planner from `DayOne.Knowledge`, and travel (foot, taxi,
    transmat, recall) over road-graph v1;
  - rest, repair, loot, equip, LAS and AMP choice, and death;
  - **Warrior** combat;
  - the launcher, self-reported results, traces, recording and replay;
  - the guide pack v1.
- A test in `mix test` that drives one bot over Bot Link.
- Tests of the door: a wrong, expired or revoked token, a user without the role, another user's bot, each limit,
  a bulk create with one bad entry, a retried create, a drop and takeover, and a slow reader.

Exit:
1. One Warrior (Exile, human, veteran start) reaches 15 on the test server in strict mode: no GM commands, travel as a
   player, trust checks in reject mode, within 4 h played.
2. A second run with the same seed lands within ±10% level time and the same blocker kinds.
3. Measured and published:
   - Bot Link latency both ways;
   - server CPU and memory per bot;
   - fleet decision time;
   - percept bytes per second;
   - the zone tick difference with the bot in the zone.
4. Every blocker is classified as a brain bug or a server bug.

Then **phase 1b: the Spellslinger** (O14). Same exit, to find the brain's limits. It is the historically weakest
lane (the 4 h strict Exile run stopped at 13). What it cannot do becomes the phase 2 list.

**Phase 2: testing with bots.**
- All six classes' combat.
- Launcher tests for the twelve day-one lanes, the NPE (both factions), quest coverage, and all four paths.
- Repeat runs with spread, the CI set, nightly runs on the test server, and publishing results through the existing tools.
- The Bot Link schemas and a conformance kit published.

Exit: all twelve lanes within ±10% of the last day-one wave with no new blocker kinds; the day-one bot retired;
the CI set under 10 minutes.

**Phase 3: party play.**
- Group strategies, commands, loot etiquette, companions with the fleet as companion provider, the
  "Allow bot group fill" setting, and dungeon strategies from the encounter simulator.
- Five-bot real-path dungeon runs (Stormtalon's Lair first), compared with the simulator.

Exit:
- A human with four companions completes Stormtalon's Lair normal on testing.
- Five-bot real-path runs kill within the sim's range ±25%.
- Two weeks on testing with no companion-caused crash or stuck group (D25); then production, if the owner
  approves.

**Phase 4: the living world.**
- The director, personalities, schedules, tiers and throttles at scale, yield rules, quiet chat, labels
  everywhere, and the admin page.
- Ramp on testing: 50, then 150, then 500 bots, each step held for 48 h.

Exit at each step:
- zone tick p95 under threshold;
- no human-reported bot interference left unfixed;
- costs within 11.2 (or revised with evidence).

**Phase 5: breadth.**
- Gathering, crafting, exploration, duels, PvP (battlegrounds, warplots later), world events and bosses.
- Bot guilds (O12).
- Gear beyond the level kit, then the economy (O3).

**Phase 6: open bots and modules.**
- The bot role opened to more users where N2 allows; production realms made specifically for bots.
- The league's bot kit on Bot Link (N3).
- Fleet module hooks published, with the first module-provided strategy.
- Conversational chat as a module (O10).
- The navmesh (O5).
- Lore labels (O9).

---

## 14. Data model

Bot characters are ordinary rows in `characters`, with ordinary inventory and quests. The bot system adds:

| Table | Columns | Notes |
|---|---|---|
| `accounts.kind` | `'human'` (default) \| `'bot'` | checked by auth, portal, realm and Bot Link; never changed after creation |
| `bot_profiles` | `character_id` (PK, FK to a bot account's character), `realm_id`, `owner_account_id` (required: the player who runs it, or the operator's account for our fleet), `origin` (`fleet` \| `companion` \| `external`), `assigned_level` (int, nullable), `status` | one per bot character |
| `bot_names` | `name` (citext, unique), `race`, `character_id` (nullable), `reserved_at` | the name pool; character create refuses these names to human accounts (O11) |
| `bot_link_tokens` | `id`, `account_id` (the user it belongs to), `realm_id`, `name`, `token_hash`, `created_at`, `last_used_at`, `expires_at`, `revoked_at` | never stored in clear; permissions come from the user's role, not the token |

- The schemas live in `bezgelor_db`. With D1 of the 2026-10-22 plan (one schema per instance), these are
  per-instance game tables. The exceptions are `accounts.kind` and `bot_names`, which are identity: bot names
  are reserved on every instance.
- **Not in the game database; the launcher keeps them:** strategies, personalities, traits, schedules,
  test definitions and results, blockers, the learned road graph and percept recordings.

---

## 15. Open decisions for the owner

None. Every decision asked so far is answered; the answers are in section 1.4. New questions will
come from phase 0 and phase 1 measurements and will be added here.

---

## 16. Risks

| Risk | Mitigation |
|---|---|
| Bots look robotic (straight lines, perfect timing, standing still) | the skill model, schedules, idle behaviour, the road graph, stuck handling; the feel judged by the owner on testing in phase 4 |
| Bots crowd humans out of mobs, nodes and quest hubs | yield rules enforced in the body for every brain; director placement; every interference report is a bug |
| Third-party brains find server trust gaps | trust checks in reject mode first; client-only limits fixed in the server; refusals monitored; tokens revocable |
| Bot load hurts zone ticks | server-assigned tiers, throttles tied to the existing alert, caps, the kill switch |
| JSON encoding costs too much at 500 bots | subscriptions (encode only what a brain asked for), batching per tier, parked bots get nothing; measured in phase 1 before scale |
| The fleet is down, so companions are unavailable | its own systemd service with health checks and restart (N4); a clear message to the player; companions are a convenience, never required to finish content alone |
| Test runs flake | brain determinism plus replay from recordings; repeat runs with spread; an optional per-bot dice seed (R4) |
| The day-one knowledge is a 8,000-line monolith | carried over by function (knowledge, plans, blockers, habits), with tests from recorded runs, not by porting the loop |
| Module strategies break the budget or the rules | the purity contract, budgets by strategy, switch-off without restart; server modules cannot add intents |
| A bot account is mistaken for or turned into a human one | `accounts.kind` checked everywhere, never editable, a constraint on `bot_profiles` |
| Chat annoys | quiet defaults, limits enforced in the body for every brain, phrase packs reviewed like any text |

---

## 17. References

**In this repository.**
- `apps/bezgelor_world/test/support/day_one/` (the day-one bot); `test/e2e/day_one_test.exs`; `tools/day_one/`.
- `apps/bezgelor_world/test/e2e/npe_session_test.exs`; `test/support/test_client.ex`.
- `apps/bezgelor_world/lib/bezgelor_world/encounter_sim*`; `docs/design/designed-values.md` "Encounter
  simulator".
- `apps/bezgelor_protocol/lib/bezgelor_protocol/connection.ex`, `packet_registry.ex`,
  `handler/cast_spell_handler.ex`, `handler/entity_command_handler.ex`, `handler/movement_handler.ex`.
- `apps/bezgelor_world/lib/bezgelor_world/zone/instance.ex`, `zone/creature_activity.ex`, `zone/creatures.ex`,
  `zone/creature_combat.ex`, `group/manager.ex`, `zone/loot.ex`, `loot/rules.ex`,
  `handler/client_chat_handler.ex`, `vendor.ex`, `visibility_broadcaster.ex`.
- `tools/botkit/` (message layouts and golden vectors).
- `apps/bezgelor_events` and `docs/plans/2026-10-11-event-stream.md`;
  `apps/bezgelor_world/lib/bezgelor_world/telemetry*`.

**External.**
- mod-playerbots: https://github.com/mod-playerbots/mod-playerbots; its AI engine notes
  (`.agents/docs/ai-engine.md`), `AGENTS.md`, `conf/playerbots.conf.dist`; the wiki pages "Playerbot Commands"
  and "Playerbot Configuration" (the 5,000-bot example and the activity profiles).
- The core-patch write-up: https://wishmaster117.github.io/playerbots-docs/core-changes-playerbots (the
  socketless `WorldSession`, packet hooks).
- IKE3's original random bots: https://ike3.github.io/mangosbot/doc/playerbot/RandomBots.html; the cMangos
  playerbots: https://github.com/cmangos/playerbots.
- mod-playerbots issues: #2808 (login storms), #2861 and #2944 (movement through walls, elevators), #3091
  (following a stealthed leader).
- FFXIV Trust and Duty Support (hand-authored party members, no commands):
  https://ffxiv.consolegameswiki.com/wiki/Trust.
- Metaplay bot clients for load testing:
  https://docs.metaplay.io/feature-cookbooks/automated-testing/botclient-testing.
- A 1,800-bot AzerothCore server with language-model chat, and its reception:
  https://nerdzap.com/news/wow-private-server-1800-ai-bots-deepseek/.

**Research gaps.** Player sentiment on Reddit did not surface in search. The community complaints above come
from issue titles and the module's own configuration. A deeper pass is worth doing before phase 4.
