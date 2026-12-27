# Where Bezgelor's messages differ from NexusForever's

Bezgelor began as a port of [NexusForever](https://github.com/NexusForever/NexusForever), the C# WildStar server. Its
opcode names, message models, and login and encryption work are the foundation of our protocol code, and we are
grateful for them. This page is for developers who know one of the two code bases and read the other.

Compared with NexusForever's `game_rework` branch on 26 December 2026. Their code changes often: check it before you
rely on a difference listed here.

## What is the same

* **Opcodes.** `apps/bezgelor_protocol/lib/bezgelor_protocol/opcode/table.ex` is generated from NexusForever's
  `GameMessageOpcode` enum by `tools/gen_opcodes.py`. `opcode.ex` adds aliases and a few messages found in the client.
* **Login.** The SRP6 variant: generator 2, a 1024-bit prime, SHA-256.
* **Packet cipher.** A 1024-bit key, multiplier `0xAA7F8EA9`, initial value `0x718DA9074F2DEB91`, client build 16042.

| Server | Port | Protocol |
|---|---|---|
| Auth (STS) | 6600 | STS/1.0 text protocol; it does not use game opcodes |
| Realm | 23115 | Game messages |
| World | 24000 | Game messages |

## Message layouts

Where the client reads a message differently from the NexusForever model, Bezgelor follows the client and records the
difference in the packet module. Two examples:

| Message | Field | The client reads | NexusForever's model writes | Recorded in |
|---|---|---|---|---|
| ServerPathUnlockResult | unlocked path mask | 4 bits | 64 bits (the default width of an enum) | `packets/world/server_path_unlock_result.ex` |
| ServerHousingNeighbourUpdate | result | 3 bits | 7 bits | `packets/world/housing_packets.ex` |

All differences we found, for every message, are in the
[layout notes](community/protocol/layout-notes.md) of the [protocol reference](community/protocol/README.md). That
comparison was made on 11 October 2026; at least 13 of the 59 widths it lists match the client in NexusForever's code
of 26 December 2026.

## What Bezgelor does its own way

* **Handlers.** The protocol application registers its own handlers, and the world application adds its handlers at
  startup (`BezgelorWorld.HandlerRegistration.register_all/0`), so the protocol layer does not depend on the world.
* **Tokens.** Game tokens and session keys are stored on the account row in the database. The realm server accepts a
  game token once, within 120 seconds by default (`:game_token_ttl_seconds`), and issues the session key the world
  server asks for (`BezgelorDb.Accounts`).
* **Damage.** Spell damage is ported from NexusForever's `DamageCalculator`. The differences, each with its reason, are
  listed in the module documentation of `BezgelorWorld.Spell.DamageCalculator`.
* **Processes.** Each connection and each zone instance is a process of its own. [Why Elixir & OTP](community/why-elixir.md)
  explains how that maps to NexusForever's managers and entities.

## Adding a difference

Say what the client reads and how you know (its reader, or the [client oracle](community/oracle/README.md)), what
NexusForever's model writes and on which date you looked, and record it in the packet module. Describe it neutrally:
"the client reads this as 6 bits, the model writes 32".

## Links

* [NexusForever on GitHub](https://github.com/NexusForever/NexusForever) and its site,
  [emulator.ws](https://www.emulator.ws)
* [SRP6, RFC 2945](https://www.rfc-editor.org/rfc/rfc2945)
