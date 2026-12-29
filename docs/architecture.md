# Bezgelor Architecture

A comprehensive guide to the Bezgelor server architecture for engineers unfamiliar with Elixir/OTP.

## Table of Contents

1. [Elixir/OTP Primer](#elixirotp-primer)
2. [High-Level Overview](#high-level-overview)
3. [Umbrella Application Structure](#umbrella-application-structure)
4. [Process Model](#process-model)
5. [Supervision Trees](#supervision-trees)
6. [Message Passing](#message-passing)
7. [Packet Flow](#packet-flow)
8. [Data Architecture](#data-architecture)
   - [Saving Player Progress (Write-Behind)](#saving-player-progress-write-behind)
9. [Player Session Lifecycle](#player-session-lifecycle)
10. [Key Design Patterns](#key-design-patterns)

---

## Elixir/OTP Primer

Before diving into the architecture, here are key Elixir/OTP concepts explained for engineers from other ecosystems:

### Processes (Not OS Processes)

Elixir processes are **lightweight, isolated units of execution** - think goroutines or Erlang actors:

| Concept | Elixir | Java/C# Equivalent |
|---------|--------|-------------------|
| Process | ~2KB memory, millions possible | Thread (~1MB stack) |
| Communication | Message passing only | Shared memory + locks |
| Failure | Isolated, doesn't crash others | Can corrupt shared state |
| State | Each process owns its state | Shared mutable state |

```
┌─────────────────────────────────────────────────────────┐
│                      BEAM VM                            │
│  ┌─────────┐ ┌─────────┐ ┌─────────┐ ┌─────────┐       │
│  │Process 1│ │Process 2│ │Process 3│ │Process N│  ...  │
│  │  ~2KB   │ │  ~2KB   │ │  ~2KB   │ │  ~2KB   │       │
│  │ mailbox │ │ mailbox │ │ mailbox │ │ mailbox │       │
│  └─────────┘ └─────────┘ └─────────┘ └─────────┘       │
│        ↑           ↑           ↑           ↑           │
│        └───────────┴───────────┴───────────┘           │
│                  Message Passing                        │
└─────────────────────────────────────────────────────────┘
```

### GenServer (Generic Server)

A **GenServer** is a process that:
- Maintains state between calls
- Handles synchronous requests (call) and async messages (cast)
- Has lifecycle callbacks (init, handle_call, handle_cast, handle_info, terminate)

Think of it as a **stateful microservice** running in-process:

```
┌──────────────────────────────────────┐
│            GenServer                 │
│  ┌────────────────────────────────┐  │
│  │         State: %{...}          │  │
│  └────────────────────────────────┘  │
│                                      │
│  handle_call(request) → response     │  ← Synchronous (caller waits)
│  handle_cast(message) → :ok          │  ← Asynchronous (fire & forget)
│  handle_info(message) → :ok          │  ← System/arbitrary messages
└──────────────────────────────────────┘
```

### Supervisor

A **Supervisor** is a process that monitors child processes and restarts them on failure:

```
         ┌─────────────┐
         │ Supervisor  │
         │ (monitors)  │
         └──────┬──────┘
        ┌───────┼───────┐
        ↓       ↓       ↓
   ┌────────┐┌────────┐┌────────┐
   │Child 1 ││Child 2 ││Child 3 │
   └────────┘└────────┘└────────┘
        ↓
   (crashes)
        ↓
   ┌────────┐
   │Child 1 │  ← Restarted automatically
   │ (new)  │
   └────────┘
```

**Restart Strategies:**
- `one_for_one`: Only restart the failed child
- `one_for_all`: Restart all children if one fails
- `rest_for_one`: Restart the failed child and all children started after it

### ETS (Erlang Term Storage)

**ETS** is an in-memory key-value store with:
- O(1) lookups
- Lock-free concurrent reads
- Shared across all processes
- Perfect for static/read-heavy data

Think of it as an **in-process Redis** without serialization overhead.

### Registry

A **Registry** maps names to process IDs, enabling:
- Looking up processes by custom keys
- Pub/sub patterns
- Process groups

---

## High-Level Overview

Bezgelor is a WildStar MMORPG server emulator handling authentication, realm selection, and game world simulation.

```
┌─────────────────────────────────────────────────────────────────────┐
│                         Game Client                                 │
└───────────────────────────────┬─────────────────────────────────────┘
                                │
        ┌───────────────────────┼───────────────────────┐
        │                       │                       │
        ▼                       ▼                       ▼
┌───────────────┐      ┌───────────────┐      ┌───────────────┐
│  Auth Server  │      │ Realm Server  │      │ World Server  │
│   Port 6600   │      │  Port 23115   │      │  Port 24000   │
│               │      │               │      │               │
│  - SRP6 Auth  │      │ - Token Valid │      │ - Gameplay    │
│  - Game Token │──────│ - Session Key │──────│ - Characters  │
│               │      │ - Realm List  │      │ - Combat/AI   │
└───────────────┘      └───────────────┘      └───────────────┘
        │                       │                       │
        └───────────────────────┴───────────────────────┘
                                │
                    ┌───────────┴───────────┐
                    │                       │
                    ▼                       ▼
            ┌───────────────┐      ┌───────────────┐
            │  PostgreSQL   │      │  ETS Tables   │
            │  (Persistent) │      │ (Static Data) │
            │               │      │               │
            │ - Accounts    │      │ - Creatures   │
            │ - Characters  │      │ - Spells      │
            │ - Inventory   │      │ - Items       │
            │ - Quests      │      │ - Zones       │
            └───────────────┘      └───────────────┘
```

---

## Umbrella Application Structure

Bezgelor uses an **umbrella application** - a monorepo pattern where multiple apps share dependencies but have clear boundaries:

```
bezgelor/
├── apps/
│   ├── bezgelor_core/      # Shared game logic (pure functions)
│   ├── bezgelor_crypto/    # Encryption & authentication
│   ├── bezgelor_protocol/  # Network protocol & packet handling
│   ├── bezgelor_db/        # Database schemas & queries
│   ├── bezgelor_data/      # Static game data (ETS)
│   ├── bezgelor_auth/      # Auth server (port 6600)
│   ├── bezgelor_realm/     # Realm server (port 23115)
│   ├── bezgelor_world/     # World server (port 24000)
│   ├── bezgelor_api/       # REST API (port 4002)
│   ├── bezgelor_bots/      # Player bots: Bot Link (port 4510, local, off by default)
│   └── bezgelor_portal/    # Web portal (port 4000)
├── config/                 # Shared configuration
└── mix.exs                 # Umbrella project definition
```

### Dependency Graph

```
                    ┌──────────────────┐
                    │  bezgelor_core   │
                    │  (pure logic)    │
                    └────────┬─────────┘
                             │
         ┌───────────────────┼───────────────────┐
         │                   │                   │
         ▼                   ▼                   ▼
┌─────────────────┐ ┌─────────────────┐ ┌─────────────────┐
│ bezgelor_crypto │ │  bezgelor_db    │ │ bezgelor_data   │
│ (encryption)    │ │  (PostgreSQL)   │ │ (ETS tables)    │
└────────┬────────┘ └────────┬────────┘ └────────┬────────┘
         │                   │                   │
         └───────────────────┼───────────────────┘
                             │
                             ▼
                  ┌─────────────────────┐
                  │ bezgelor_protocol   │
                  │ (packets, framing)  │
                  └──────────┬──────────┘
                             │
         ┌───────────────────┼───────────────────┐
         │                   │                   │
         ▼                   ▼                   ▼
┌─────────────────┐ ┌─────────────────┐ ┌─────────────────┐
│ bezgelor_auth   │ │ bezgelor_realm  │ │ bezgelor_world  │
│ (STS server)    │ │ (realm server)  │ │ (game server)   │
└─────────────────┘ └─────────────────┘ └─────────────────┘
```

### App Responsibilities

| App | Purpose | Key Modules |
|-----|---------|-------------|
| **bezgelor_core** | Pure game logic - no side effects | Entity, Vector3, Spell, Combat, XP, AI |
| **bezgelor_crypto** | Security primitives | SRP6, PacketCrypt, Password |
| **bezgelor_protocol** | Binary protocol | Packets, Framing, Connection, TcpListener |
| **bezgelor_db** | Persistence layer | Repo, Schemas, Context modules |
| **bezgelor_data** | Static game data | Store (ETS), Compiler |
| **bezgelor_auth** | Authentication | Sts.Connection, SRP6 handlers |
| **bezgelor_realm** | Realm management | Session key generation |
| **bezgelor_world** | Game simulation | WorldManager, ZoneInstance, Handlers |

---

## Process Model

### One Process Per Connection

Each connected client gets a dedicated **Connection process**:

```
┌─────────────────────────────────────────────────────────────────┐
│                        World Server                             │
│                                                                 │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐              │
│  │ Connection  │  │ Connection  │  │ Connection  │    ...       │
│  │  Player 1   │  │  Player 2   │  │  Player 3   │              │
│  │             │  │             │  │             │              │
│  │ - Socket    │  │ - Socket    │  │ - Socket    │              │
│  │ - Encrypt   │  │ - Encrypt   │  │ - Encrypt   │              │
│  │ - Session   │  │ - Session   │  │ - Session   │              │
│  │ - Entity    │  │ - Entity    │  │ - Entity    │              │
│  └─────────────┘  └─────────────┘  └─────────────┘              │
│         │                │                │                     │
│         └────────────────┴────────────────┘                     │
│                          │                                      │
│                          ▼                                      │
│                  ┌───────────────┐                              │
│                  │ WorldManager  │  ← Central session registry  │
│                  │               │                              │
│                  │ - Sessions    │                              │
│                  │ - GUID gen    │                              │
│                  │ - Chat route  │                              │
│                  └───────────────┘                              │
└─────────────────────────────────────────────────────────────────┘
```

**Benefits:**
- **Isolation**: One player's crash doesn't affect others
- **Concurrency**: Each connection processes packets independently
- **Simplicity**: No locks, no shared mutable state
- **Scalability**: Processes spread across CPU cores automatically

### One Process Per Zone

Each active zone shard runs as its own **Zone.Instance process**:

```
┌─────────────────────────────────────────────────────────────────┐
│                    Zone Instance Supervisor                     │
│                    (DynamicSupervisor)                          │
│                                                                 │
│  ┌──────────────────┐  ┌──────────────────┐  ┌────────────────┐ │
│  │ Zone.Instance    │  │ Zone.Instance    │  │ Zone.Instance  │ │
│  │ Thayd (1,1)      │  │ Illium (2,1)     │  │ Dungeon (3,5)  │ │
│  │                  │  │                  │  │                │ │
│  │ Entities: 150    │  │ Entities: 89     │  │ Entities: 12   │ │
│  │ Players: 45      │  │ Players: 23      │  │ Players: 5     │ │
│  │ Creatures: 105   │  │ Creatures: 66    │  │ Creatures: 7   │ │
│  └──────────────────┘  └──────────────────┘  └────────────────┘ │
│                                                                 │
│  Registry: {zone_id, instance_id} → pid                         │
└─────────────────────────────────────────────────────────────────┘
```

---

## Supervision Trees

### World Server Supervision Hierarchy

```
BezgelorWorld.Supervisor (one_for_one)
│
├── WorldManager (GenServer)
│   └── Central registry for all player sessions
│
├── CreatureManager (GenServer)
│   └── Spawns and manages NPC creatures
│
├── BuffManager (GenServer)
│   └── Tracks temporary effects on entities
│
├── CorpseManager (GenServer)
│   └── Manages lootable corpses
│
├── TickScheduler (GenServer)
│   └── Periodic game updates (buffs, etc.)
│
├── ZoneRegistry (Registry)
│   └── Maps {zone_id, instance_id} → Zone.Instance pid
│
├── Zone.InstanceSupervisor (DynamicSupervisor)
│   ├── Zone.Instance (Thayd, 1)
│   ├── Zone.Instance (Illium, 1)
│   ├── Zone.Instance (Dungeon, 5)
│   └── ... (created on demand)
│
├── Instance.Supervisor (DynamicSupervisor)
│   └── Dungeon/Raid instances
│
├── GroupFinder (GenServer)
│   └── Matchmaking queue
│
├── PvP Subsystem
│   ├── DuelManager
│   ├── BattlegroundSupervisor
│   ├── ArenaQueue
│   └── ...
│
└── TcpListener (Ranch)
    └── Spawns Connection processes for each client
```

### Failure Isolation Example

```
                    ┌─────────────────┐
                    │   Supervisor    │
                    │ (one_for_one)   │
                    └────────┬────────┘
           ┌─────────────────┼─────────────────┐
           │                 │                 │
           ▼                 ▼                 ▼
    ┌────────────┐    ┌────────────┐    ┌────────────┐
    │  Player 1  │    │  Player 2  │    │  Player 3  │
    │ Connection │    │ Connection │    │ Connection │
    └────────────┘    └─────┬──────┘    └────────────┘
                            │
                      Player 2 crashes
                      (bad packet, bug)
                            │
                            ▼
                    ┌────────────┐
                    │  Player 2  │  ← Supervisor restarts
                    │ Connection │    (client reconnects)
                    │   (new)    │
                    └────────────┘

    Players 1 & 3 continue unaffected!
```

---

## Message Passing

### Synchronous Call (Request/Response)

```elixir
# Caller blocks until response
result = GenServer.call(WorldManager, {:get_session, account_id})
```

```
┌─────────────┐                      ┌─────────────┐
│  Handler    │                      │WorldManager │
│  Process    │                      │  Process    │
└──────┬──────┘                      └──────┬──────┘
       │                                    │
       │  GenServer.call({:get_session})    │
       │ ─────────────────────────────────► │
       │                                    │
       │         (blocks waiting)           │ handle_call
       │                                    │ looks up session
       │                                    │
       │  {:ok, %{character_name: "Bob"}}   │
       │ ◄───────────────────────────────── │
       │                                    │
       ▼                                    ▼
```

### Asynchronous Cast (Fire & Forget)

```elixir
# Caller continues immediately
GenServer.cast(WorldManager, {:broadcast_chat, message})
```

```
┌─────────────┐                      ┌─────────────┐
│  Handler    │                      │WorldManager │
│  Process    │                      │  Process    │
└──────┬──────┘                      └──────┬──────┘
       │                                    │
       │  GenServer.cast({:broadcast})      │
       │ ─────────────────────────────────► │
       │                                    │
       │  (continues immediately)           │ handle_cast
       │                                    │ sends to all
       ▼                                    │
                                            ▼
```

### Direct Send (For Broadcasts)

```elixir
# Send directly to a process
send(connection_pid, {:send_packet, :server_chat, payload})
```

```
┌─────────────┐                      ┌─────────────┐
│WorldManager │                      │ Connection  │
│  Process    │                      │  Process    │
└──────┬──────┘                      └──────┬──────┘
       │                                    │
       │  send({:send_packet, ...})         │
       │ ─────────────────────────────────► │
       │                                    │ handle_info
       │  send({:send_packet, ...})         │ encrypts & sends
       │ ─────────────────────────────────► │
       │                                    │
       ▼                                    ▼
  (to next player)
```

### Chat Broadcast Flow

```
┌──────────────────────────────────────────────────────────────────┐
│ Player sends: "Hello everyone!"                                  │
└──────────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌──────────────────────────────────────────────────────────────────┐
│ Connection Process (Player 1)                                    │
│ └── ChatHandler.handle(packet, state)                            │
│     └── WorldManager.broadcast_chat(:say, message, position)     │
└──────────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌──────────────────────────────────────────────────────────────────┐
│ WorldManager Process                                             │
│ └── handle_cast({:broadcast_chat, ...})                          │
│     └── For each session in same zone:                           │
│         └── send(session.connection_pid, {:send_chat, ...})      │
└──────────────────────────────────────────────────────────────────┘
                              │
              ┌───────────────┼───────────────┐
              ▼               ▼               ▼
┌───────────────────┐ ┌───────────────────┐ ┌───────────────────┐
│ Connection (P2)   │ │ Connection (P3)   │ │ Connection (P4)   │
│ handle_info       │ │ handle_info       │ │ handle_info       │
│ {:send_chat}      │ │ {:send_chat}      │ │ {:send_chat}      │
│ └── encrypt       │ │ └── encrypt       │ │ └── encrypt       │
│ └── socket.send   │ │ └── socket.send   │ │ └── socket.send   │
└───────────────────┘ └───────────────────┘ └───────────────────┘
```

---

## Packet Flow

### End-to-End Packet Processing

```
┌─────────────────────────────────────────────────────────────────────┐
│                          GAME CLIENT                                │
│  ┌─────────────────────────────────────────────────────────────┐    │
│  │ Player types "/say Hello!" → ClientChat packet              │    │
│  └─────────────────────────────────────────────────────────────┘    │
└─────────────────────────────────────┬───────────────────────────────┘
                                      │ TCP
                                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│ 1. TCP RECEIVE                                                      │
│    Connection.handle_info({:tcp, socket, raw_bytes})                │
│    └── Accumulate in buffer                                         │
└─────────────────────────────────────┬───────────────────────────────┘
                                      │
                                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│ 2. FRAMING                                                          │
│    Framing.parse_packets(buffer)                                    │
│    └── Extract: [{opcode: 0x03DC, payload: <<...>>}, ...]           │
│    └── Return remaining buffer for next read                        │
└─────────────────────────────────────┬───────────────────────────────┘
                                      │
                                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│ 3. DECRYPTION (if encrypted)                                        │
│    PacketCrypt.decrypt(encryption_state, payload)                   │
│    └── Returns: {decrypted_payload, new_encryption_state}           │
└─────────────────────────────────────┬───────────────────────────────┘
                                      │
                                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│ 4. OPCODE LOOKUP                                                    │
│    Opcode.from_integer(0x07B0) → {:ok, :client_chat}                │
└─────────────────────────────────────┬───────────────────────────────┘
                                      │
                                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│ 5. HANDLER DISPATCH                                                 │
│    PacketRegistry.lookup(:client_chat)                              │
│    └── Returns: BezgelorWorld.Handler.ChatHandler                   │
│                                                                     │
│    ChatHandler.handle(payload, connection_state)                    │
│    └── Parse: ClientChat.read(payload) → %ClientChat{message: ...}  │
│    └── Validate: Middleware.require_in_world()                      │
│    └── Process: WorldManager.broadcast_chat(...)                    │
│    └── Return: {:ok, new_state}                                     │
└─────────────────────────────────────┬───────────────────────────────┘
                                      │
                                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│ 6. RESPONSE PACKETS (to other players)                              │
│    For each recipient connection:                                   │
│    └── ServerChat.write(%ServerChat{...})                           │
│    └── PacketCrypt.encrypt(payload)                                 │
│    └── Frame with opcode 0x03DC                                     │
│    └── socket.send(framed_packet)                                   │
└─────────────────────────────────────────────────────────────────────┘
```

### Handler Registration (Breaking Circular Dependencies)

The protocol layer needs to dispatch to world handlers, but the world layer depends on protocol. This is solved with **runtime registration**:

```
┌─────────────────────────────────────────────────────────────────────┐
│ COMPILE TIME                                                        │
│                                                                     │
│   bezgelor_protocol                    bezgelor_world               │
│   ┌─────────────────┐                  ┌─────────────────┐          │
│   │ PacketRegistry  │                  │ ChatHandler     │          │
│   │ (empty map)     │                  │ SpellHandler    │          │
│   │                 │                  │ CombatHandler   │          │
│   │ No dependency   │ ──────────────── │ (26 handlers)   │          │
│   │ on handlers!    │                  │                 │          │
│   └─────────────────┘                  └─────────────────┘          │
└─────────────────────────────────────────────────────────────────────┘
                              │
                              │ Application starts
                              ▼
┌─────────────────────────────────────────────────────────────────────┐
│ RUNTIME (BezgelorWorld.Application.start)                           │
│                                                                     │
│   # Register handlers BEFORE supervision tree                       │
│   HandlerRegistration.register_all()                                │
│   │                                                                 │
│   └── PacketRegistry.register(:client_chat, ChatHandler)            │
│   └── PacketRegistry.register(:client_cast_spell, SpellHandler)     │
│   └── PacketRegistry.register(:client_movement, MovementHandler)    │
│   └── ... (26 total)                                                │
│                                                                     │
│   # NOW start supervision tree (including TCP listener)             │
│   Supervisor.start_link(children, opts)                             │
└─────────────────────────────────────────────────────────────────────┘
```

---

## Data Architecture

### Two Data Stores

```
┌─────────────────────────────────────────────────────────────────────┐
│                        DATA ARCHITECTURE                             │
├─────────────────────────────────┬───────────────────────────────────┤
│         POSTGRESQL              │              ETS                   │
│       (bezgelor_db)             │         (bezgelor_data)            │
├─────────────────────────────────┼───────────────────────────────────┤
│                                 │                                    │
│  MUTABLE / PERSISTENT           │  IMMUTABLE / STATIC                │
│                                 │                                    │
│  • Accounts                     │  • Creature definitions            │
│  • Characters                   │  • Spell data                      │
│  • Inventory items              │  • Item templates                  │
│  • Quest progress               │  • Zone definitions                │
│  • Guild membership             │  • Loot tables                     │
│  • Achievement progress         │  • XP curves                       │
│  • Mail                         │  • Spawn locations                 │
│                                 │                                    │
│  Access: Ecto queries           │  Access: O(1) ETS lookup           │
│  Latency: ~1-5ms                │  Latency: ~1-10μs                  │
│                                 │                                    │
└─────────────────────────────────┴───────────────────────────────────┘
```

### ETS Table Loading

```
┌─────────────────────────────────────────────────────────────────────┐
│ APPLICATION STARTUP                                                 │
│                                                                     │
│   priv/data/creatures.json ─────┐                                   │
│   priv/data/spells.json    ─────┤                                   │
│   priv/data/items.json     ─────┼──► BezgelorData.Store.init()      │
│   priv/data/zones.json     ─────┤    │                              │
│   priv/data/quests.json    ─────┘    │                              │
│                                      ▼                              │
│                              ┌─────────────────┐                    │
│                              │   ETS Tables    │                    │
│                              │                 │                    │
│                              │  :creatures     │                    │
│                              │  :spells        │                    │
│                              │  :items         │                    │
│                              │  :zones         │                    │
│                              │  :quests        │                    │
│                              │  ... (66 total) │                    │
│                              └─────────────────┘                    │
│                                      │                              │
│   Any process can read:              │                              │
│   BezgelorData.get_creature(1234) ───┘                              │
│   └── :ets.lookup(:creatures, 1234)                                 │
│   └── Returns in ~1μs                                               │
└─────────────────────────────────────────────────────────────────────┘
```

### Database Context Pattern

```
┌─────────────────────────────────────────────────────────────────────┐
│ CONTEXT PATTERN (Domain-Driven Design)                              │
│                                                                     │
│   Handler Layer          Context Layer           Schema Layer       │
│   (bezgelor_world)       (bezgelor_db)           (bezgelor_db)      │
│                                                                     │
│   ┌─────────────┐       ┌─────────────┐        ┌─────────────┐      │
│   │ ChatHandler │       │             │        │             │      │
│   │             │       │  Accounts   │        │   Account   │      │
│   │ Character   │       │  .get()     │───────►│   Schema    │      │
│   │ SelectHdlr  │──────►│  .create()  │        │             │      │
│   │             │       │  .update()  │        └─────────────┘      │
│   │ QuestHandler│       │             │                             │
│   └─────────────┘       └─────────────┘        ┌─────────────┐      │
│                                                │             │      │
│                         ┌─────────────┐        │  Character  │      │
│                         │             │        │   Schema    │      │
│                         │ Characters  │───────►│             │      │
│                         │ .list()     │        └─────────────┘      │
│                         │ .create()   │                             │
│                         │ .delete()   │        ┌─────────────┐      │
│                         └─────────────┘        │             │      │
│                                                │    Item     │      │
│                         ┌─────────────┐        │   Schema    │      │
│                         │             │───────►│             │      │
│                         │  Inventory  │        └─────────────┘      │
│                         │ .add_item() │                             │
│                         │ .remove()   │                             │
│                         └─────────────┘                             │
│                                                                     │
│   RULE: Handlers NEVER call Repo directly                           │
│         Always go through Context modules                           │
└─────────────────────────────────────────────────────────────────────┘
```

### Saving Player Progress (Write-Behind)

Loot, experience, credits, quest and path progress and the supply satchel are
**written behind**: the zone tells the client at once and the database follows
a moment later (`BezgelorDb.WriteBehind`, `apps/bezgelor_db/lib/bezgelor_db/write_behind.ex`).
Under disk pressure on 2026-10-20 single writes took 0.4-2.6 s while reads took
1-4 ms; with the zone waiting on each write, loot reached the client 7 s after
the Vacuum key. Now the player never waits for the disk.

```
┌─────────────────────────────────────────────────────────────────────┐
│ WRITE-BEHIND                                                        │
│                                                                     │
│   Zone.Instance (a kill, a pickup, a quest step)                    │
│     1. packets to the client, now                                   │
│     2. WriteBehind.put_overlay(cid, key, state the client was told) │
│     3. WriteBehind.enqueue(cid, tag, fun, key: ..., after: ...)     │
│          │                                                          │
│          ▼                                                          │
│   ┌──────────────────────┐        ┌──────────────────────────────┐  │
│   │ jobs (ETS, ordered)  │        │ Writer (one per character)   │  │
│   │ owned by             │───────►│ a batch: up to 50 jobs or    │  │
│   │ WriteBehind.Tables   │        │ 250 ms of work, in ONE       │  │
│   │ {{cid, seq}, tag,    │        │ Repo.transaction,            │  │
│   │  key, job}           │        │ SET LOCAL synchronous_commit │  │
│   └──────────────────────┘        │ TO OFF                       │  │
│                                   └──────────────┬───────────────┘  │
│                                                  ▼                  │
│   after the commit: job off the queue, :after (overlay cleared),    │
│   [:bezgelor_db, :write_behind, :written], flush/3 callers answered │
│                                                                     │
│   Readers: WriteBehind.flush(cid, tags) waits for that character's  │
│   queued jobs of those tags; Inventory.load/1 reads the session     │
│   cache (the overlay, for a character not in the world).            │
└─────────────────────────────────────────────────────────────────────┘
```

**The flow.**

- **Client first.** The zone builds the packets and sends them, records the state
  it told the client in an **overlay** (ETS, `put_overlay/3`), and queues the
  write with `enqueue/4`. `enqueue/4` never waits for the database.
- **One writer per character** (`BezgelorDb.WriteBehind.Writer`, under a
  `DynamicSupervisor`, found through a `Registry`) runs that character's jobs in
  the order they were queued. The jobs live in an ETS table owned by
  `BezgelorDb.WriteBehind.Tables`, not in the writer, so a writer that crashes is
  restarted and carries on. A job with a `:key` is a "latest value" write (a
  quest's state, the experience): a queued one is skipped when a later one has
  the same key.
- **The overlay.** While a write is queued, readers that rebuild a character's
  state from the database read the overlay instead
  (`BezgelorWorld.Inventory.load/1` returns the bags as they will be). The job's
  `:after` callback clears it after the commit.
- **The session cache.** From world entry to logout or disconnect, an online
  character's inventory stays in memory (the same ETS tables, keyed
  `{character_id, :inventory}`, with a version):
  `BezgelorWorld.Inventory.load/1` reads it with no flush and no query, so a
  zone process never waits on the database for a loot or quest check. The entry
  means "the database as it will be once the queued jobs are written". Entry:
  `BezgelorDb.Inventory.seed_session/1` (called by `BezgelorProtocol.MapEntry`)
  opens the session and fills it. Every write-behind commit puts the state the
  client was told (`session_put/4`) and the job leaves it alone when it commits.
  Every other write to `inventory_items` (trade, mail, auction, vendor, quest
  turn-ins, crafting, salvage, grants, GM commands, durability, imbuements)
  invalidates it in the `BezgelorDb` function that makes the write, once the
  transaction has ended (`BezgelorDb.Repo.after_transaction/1`, so a write inside
  a caller's transaction waits for the caller's commit). A miss reads the
  database as before (flush, then query) and fills the entry. The race (a reader
  that loaded old rows just before a commit) is closed by the version: it is new
  on every put and invalidation, and a fill or a put lands only if the version
  is the one read. Logout closes the session (`close_session/1`); so does the end
  of the process that owns it. The inventory is the first tag; the others
  (`:currency`, `:character`, `:quests`, `:paths`, `:satchel`) follow the same
  pattern once every writer of their rows invalidates.
- **A gain is added, not set.** Loot does not wait for a craft or a move that is
  under way, so either may write first. A stack and a satchel slot are therefore
  written as a change to the stored count (`BezgelorDb.Inventory.apply_changes/2`,
  `BezgelorDb.Tradeskills.change_satchel/2`), as credits are, and both count.
  Where the count ends up different from what the client was told, the client is
  sent the stored one. A gain for a stack that is gone by then becomes a new stack
  in the first free place, as does what a stack has no room for and a new item whose
  place was taken; with no place free it goes by mail, as loot does for full bags. A
  satchel slot keeps what is above its limit.
- **Flush before reads and synchronous paths.** `WriteBehind.flush(cid, tags)`
  waits until nothing with those tags is queued or running for the character.
  Login, a zone change, the quest log and currency reads flush first; so does
  every path that moves value (below), before it opens its transaction
  (`WriteBehind.transaction/3` does both). When the writes are not made in time
  (`flush_timeout`), the transaction is not opened: the player is told, and
  nothing is taken or given.

**Batches and asynchronous commit.** A writer takes its queued jobs a batch at
a time (`batch_max_jobs`, 50, or `batch_max_ms`, 250 ms of work) and runs them in
one transaction, so a slow disk flushes once per batch instead of once per
write. Each job runs in a nested transaction, so its own `Repo.transaction`
joins the batch's and a job that rolls back its own transaction is caught at
once. If any job fails (an error, a raise, an exit or a rollback), the batch is
rolled back and its jobs run again one at a time, each in its own transaction,
the failed one with retries (5 attempts, backoff from 200 ms to 5 s): one bad
write never blocks or drops the others. A failure that says the database could
not be reached (no connection free in the pool, the connection lost, PostgreSQL
shutting down or starting) is not one of the 5 attempts: the write waits, with
the same backoff, until the database answers. Callbacks, removal from the queue, the
`:written` telemetry and the replies to `flush/3` come after the commit; a
`clear_overlay/3` called from inside a job waits for the commit too, so a reader
never sees the old row without the overlay. Every write-behind transaction
starts with `SET LOCAL synchronous_commit TO OFF`: Postgres confirms the commit
before its WAL reaches the disk. The synchronous paths keep the full guarantee.

**What each failure loses.**

| Failure | What is lost | Why |
|---|---|---|
| A writer crashes | Nothing | The queue is in ETS owned by `Tables`; the writer restarts and carries on |
| The database cannot be reached for a while (a restart, a failover, no connection free in the pool) | Nothing, while the game server runs | The write and the writes behind it stay queued, in order, and are tried again (at most every 5 s) until the database answers; these tries are not counted as attempts. The lag alert (`write_behind_lag`) reports the wait |
| A write keeps failing | That one write, after 5 attempts, logged as an error, counted and shown on the admin metrics page; an alert (`write_behind_dropped`) | The player was told of a change the database never got; nothing is lost silently |
| Clean stop (`systemctl stop bezgelor`, the release's `stop`) | Nothing | The world stops first and logs every player out; then `bezgelor_db` stops its writers, which write what is queued (up to 30 s, in parallel), before the Repo. `TimeoutStopSec` (180 s) covers the worst case of every step (`BezgelorWorld.Application.stop_budget/0`) |
| The game server's VM dies (`kill -9`, out of memory) | What was still queued: normally a few hundred milliseconds of a character's loot, experience, credits and quest progress | The ETS tables die with the VM. Batching keeps the queue short even when the disk is slow |
| Postgres or the host crashes | At most about 3 × `wal_writer_delay` (200 ms by default, about 0.6 s) of committed write-behind work, plus the queue if the VM died too | Asynchronous commit. No corruption: the database comes back as it was at an earlier commit |

**No duplicates.** Anything that moves value between characters or out of the
game (trades, mail with items or credits, auction listings, bids and commodity
orders, vendor buy and sell, salvage, crafting, guild bank deposits and
withdrawals, the guild registration fee, housing plug payments, quest
turn-ins) flushes the giver's (and, where it matters, the receiver's) queue and
then writes synchronously, in one transaction with full durability. A crash can
therefore roll a player back by up to a second, but an item or credits never
end up in two places. `apps/bezgelor_world/test/write_behind/no_duplicate_test.exs`
checks each path: loot queued behind a slow write, the path, then a simulated
crash (the queue deleted), and the item or credits exist exactly once.

**Settings** (`config :bezgelor_db, :write_behind, ...`): `enabled` (default
true; false runs every write at once in the caller), `async_commit` (true),
`batch_max_jobs` (50), `batch_max_ms` (250), `max_attempts` (5),
`base_backoff_ms` (200), `max_backoff_ms` (5000), `idle_ms` (a writer with
nothing to do stops after 30 s), `flush_timeout` (15 s).

**Telemetry.** `[:bezgelor_db, :write_behind, :written]` (per job:
`duration_ms`, `lag_ms` from queued to committed; `tag`, `character_id`, `what`,
`batch_size`), `:retried`, `:dropped` (with `reason`) and `:flush` (time a flush
waited). `BezgelorDb.WriteBehind.Stats` keeps the queue depth, the oldest queued
job, the worst and p95 lag of the last 5 minutes, retries, dropped writes and
the last drops; the admin metrics page shows them ("Saving player progress"),
`/health` reports them (`write_behind`), and the alert rules `write_behind_lag`
and `write_behind_dropped` make the health report `degraded`
(`docs/observability.md`).

---

## Player Session Lifecycle

### Complete Login Flow

```
┌─────────────────────────────────────────────────────────────────────┐
│ PHASE 1: AUTHENTICATION (Port 6600)                                 │
├─────────────────────────────────────────────────────────────────────┤
│                                                                     │
│   Client                           Auth Server                      │
│      │                                 │                            │
│      │  TCP Connect                    │                            │
│      │ ──────────────────────────────► │                            │
│      │                                 │ Spawn Sts.Connection       │
│      │                                 │                            │
│      │  ClientHelloAuth (SRP6 init)    │                            │
│      │ ──────────────────────────────► │                            │
│      │                                 │                            │
│      │  ServerAuthChallenge            │                            │
│      │ ◄────────────────────────────── │                            │
│      │                                 │                            │
│      │  ClientAuthResponse             │                            │
│      │ ──────────────────────────────► │ Verify credentials         │
│      │                                 │                            │
│      │  ServerAuthComplete + Token     │                            │
│      │ ◄────────────────────────────── │                            │
│      │                                 │                            │
│      │  Disconnect                     │                            │
│      │ ──────────────────────────────► │                            │
│                                                                     │
└─────────────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────────────┐
│ PHASE 2: REALM SELECTION (Port 23115)                               │
├─────────────────────────────────────────────────────────────────────┤
│                                                                     │
│   Client                           Realm Server                     │
│      │                                 │                            │
│      │  TCP Connect                    │                            │
│      │ ──────────────────────────────► │                            │
│      │                                 │ Spawn Connection           │
│      │                                 │                            │
│      │  ClientHelloAuthRealm + Token   │                            │
│      │ ──────────────────────────────► │ Validate token             │
│      │                                 │ Generate session_key       │
│      │                                 │ Store in database          │
│      │                                 │                            │
│      │  ServerRealmInfo                │                            │
│      │ ◄────────────────────────────── │                            │
│      │                                 │                            │
│      │  ClientRealmList                │                            │
│      │ ──────────────────────────────► │                            │
│      │                                 │                            │
│      │  ServerRealmList                │                            │
│      │ ◄────────────────────────────── │                            │
│      │                                 │                            │
│      │  ClientRealmSelect              │                            │
│      │ ──────────────────────────────► │                            │
│      │                                 │                            │
│      │  ServerRealmSelected            │                            │
│      │ ◄────────────────────────────── │ Includes world server addr │
│      │                                 │                            │
└─────────────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────────────┐
│ PHASE 3: WORLD ENTRY (Port 24000)                                   │
├─────────────────────────────────────────────────────────────────────┤
│                                                                     │
│   Client                           World Server                     │
│      │                                 │                            │
│      │  TCP Connect                    │                            │
│      │ ──────────────────────────────► │                            │
│      │                                 │ Spawn Connection           │
│      │                                 │                            │
│      │  ClientHelloRealm + SessionKey  │                            │
│      │ ──────────────────────────────► │ Validate session_key       │
│      │                                 │ Store account_id in state  │
│      │                                 │                            │
│      │  ServerAuthEncrypted (enable)   │                            │
│      │ ◄────────────────────────────── │ Encryption now active      │
│      │                                 │                            │
│      │  ClientCharacterList            │                            │
│      │ ──────────────────────────────► │                            │
│      │                                 │ Query: Characters.list()   │
│      │                                 │                            │
│      │  ServerCharacterList            │                            │
│      │ ◄────────────────────────────── │                            │
│      │                                 │                            │
│      │  ClientCharacterSelect          │                            │
│      │ ──────────────────────────────► │                            │
│      │                                 │ Load character             │
│      │                                 │ Generate entity GUID       │
│      │                                 │ Register session           │
│      │                                 │                            │
│      │  ServerWorldEnter               │                            │
│      │ ◄────────────────────────────── │                            │
│      │                                 │                            │
│      │  ServerEntityCreate (self)      │                            │
│      │ ◄────────────────────────────── │                            │
│      │                                 │                            │
│      │  (Loading screen...)            │                            │
│      │                                 │                            │
│      │  ClientEnteredWorld             │                            │
│      │ ──────────────────────────────► │                            │
│      │                                 │ Set in_world = true        │
│      │                                 │ Add to Zone.Instance       │
│      │                                 │ Start quest timer          │
│      │                                 │                            │
│      │  ServerEntityCreate (others)    │                            │
│      │ ◄────────────────────────────── │ Nearby players/creatures   │
│      │                                 │                            │
│      ▼                                 ▼                            │
│                  PLAYING THE GAME                                   │
└─────────────────────────────────────────────────────────────────────┘
```

### Session State

```
┌─────────────────────────────────────────────────────────────────────┐
│ CONNECTION PROCESS STATE                                             │
├─────────────────────────────────────────────────────────────────────┤
│                                                                      │
│  %Connection{                                                        │
│    socket: #Port<0.1234>,          # TCP socket                      │
│    transport: :ranch_tcp,          # Transport module                │
│    connection_type: :world,        # :auth | :realm | :world         │
│    buffer: <<...>>,                # Incomplete packet data          │
│    encryption: %PacketCrypt{...},  # Encryption state                │
│    state: :authenticated,          # Connection state                │
│                                                                      │
│    session_data: %{                # Player session                  │
│      account_id: 12345,                                              │
│      character_id: 67890,                                            │
│      character_name: "PlayerOne",                                    │
│      entity_guid: 0x2000_0000_0001_0935,                            │
│      entity: %Entity{...},         # Current entity state            │
│      in_world: true,                                                 │
│      zone_id: 426,                 # Current zone                    │
│      instance_id: 1,                                                 │
│      in_combat: false,                                               │
│                                                                      │
│      # Quest system                                                  │
│      active_quests: %{quest_id => progress},                        │
│      completed_quest_ids: MapSet<[...]>,                            │
│      quest_dirty: false,           # Needs persistence               │
│                                                                      │
│      # Achievement tracking                                          │
│      achievement_handler: #PID<0.456.0>                             │
│    }                                                                 │
│  }                                                                   │
│                                                                      │
└─────────────────────────────────────────────────────────────────────┘
```

---

## Key Design Patterns

### 1. Process Per Connection

Each player connection is an isolated process. Benefits:
- Crash isolation
- No locking
- Natural concurrency
- Clean state management

### 2. Central Registry (WorldManager)

Single source of truth for active sessions:
- O(1) lookup by account, name, or GUID
- Maintains zone indexes for broadcasts
- Routes inter-player communication

### 3. Handler Middleware

Composable validation pipeline:
```
Middleware.run(state, [
  Middleware.log_entry("SpellHandler"),
  &Middleware.require_in_world/1,
  &Middleware.extract_entity/1,
  &Middleware.require_alive/1,
  &Middleware.require_not_in_combat/1
], fn context ->
  # Guaranteed: in_world, alive, not in combat
  cast_spell(context)
end)
```

### 4. ETS for Static Data

All immutable game data in ETS:
- Zero database queries for lookups
- Lock-free concurrent reads
- Microsecond latency

### 5. Context Pattern

Database access through domain modules:
- `Characters.create(attrs)` not `Repo.insert(changeset)`
- Business logic in contexts
- Handlers stay thin

### 6. Dynamic Supervisors

Zone instances created on demand:
- `DynamicSupervisor.start_child(ZoneSupervisor, {Zone.Instance, opts})`
- Automatic cleanup when empty
- Fault tolerance per zone

### 7. Registry for Named Lookups

```elixir
# Register zone instance
{:via, Registry, {ZoneRegistry, {zone_id, instance_id}}}

# Call by name tuple
Zone.Instance.add_entity({426, 1}, entity)
```

---

## Summary

Bezgelor's architecture leverages Elixir/OTP's strengths:

| Challenge | Solution |
|-----------|----------|
| Many concurrent players | Process per connection |
| Crash isolation | Supervision trees |
| Shared game state | Message passing, no locks |
| Fast static data access | ETS tables |
| Player session tracking | Central registry (WorldManager) |
| Zone management | Process per zone instance |
| Circular dependencies | Runtime handler registration |
| Code organization | Umbrella apps with clear boundaries |

The result is a highly concurrent, fault-tolerant server that can handle thousands of players while remaining maintainable and debuggable.
