# Bot Link: programs that play bots

A bot is a character in the world whose player is a program. The server runs the **body**: a game client without a
picture, held to the same rules as every player's. The program is the **brain**: it runs anywhere, in any language,
and talks to the server over one WebSocket, **Bot Link**. This page is the reference. The reasons are in the
[specification](../plans/2026-12-14-player-bots-spec.md). `tools/botlink/` has working programs in Python: `hunter.py`,
the smallest, and a commented sample (`launcher.py`, `brain.py`, `botlink.py`) whose `tour` uses every request and
intent on this page and reports each as passed, failed or skipped. `tools/botlink/schema/botlink.v1.json` is a JSON
Schema of every message, and `tools/botlink/check.py` checks a program in any language against it, without a game
server ([Checking a program](#checking-a-program)).

The server's half is the app `bezgelor_bots`. It is off unless the configuration turns it on.

## Running it

| Setting (`config :bezgelor_bots`) | Environment | Default | |
|---|---|---|---|
| `enabled` | `BOTS=on` | off | Nothing runs and no port is open without it |
| `link.port` | `BOTS_PORT` | 4510 | Always on 127.0.0.1 |
| `link.external` | `BOTS_EXTERNAL=on` | off | Accept programs that a TLS proxy on this host passes on |
| `limits.total` | `BOTS_MAX` | 600 | Bots in the world |
| `limits.per_owner` | `BOTS_PER_PERSON` | 5 | One person's bots in the world |
| `bot_token_days` of `:bezgelor_db` | `BOTS_TOKEN_DAYS` | 30 | How long a program's token works, in days |
| `limits.owned` | | 20 | One person's bots, in the world or not |
| `limits.logins_per_s` | | 2 | How fast bots enter, over all owners |
| `limits.intents_per_s` | | 20 | What one bot near people may ask for in a second |
| `activity.max_hot`, `max_warm_share`, `min_warm`, `throttle` | | 150, 0.15, 20, true | See [Activity](#activity) |
| `grace_ms` | | 60000 | How long a bot stands in the world without its program |

**From other machines.** Tokens must never cross a network in the clear, so Bot Link itself listens on this host only.
Set `BOTS_EXTERNAL=on` and let the web proxy pass `/botlink` on; the site's Caddy file has the line, commented out:

```
reverse_proxy /botlink 127.0.0.1:4510
```

Programs then connect to `wss://<the site>/botlink`.

**Who may.** A person needs the role **Bot User** (permission `bots.run`), given on the admin site. They sign in to
the website as usual, copy a token for each program from **Settings, Bot Programs** (in the menu only for those with the
role), and the program signs in to Bot Link with it. No program ever has a password or a two-factor code. A token is
shown once, works on one realm for 30 days (`BOTS_TOKEN_DAYS`), and can be renewed or revoked on the same page. The operator's own program uses an account with **Bot Companions**
(`bots.companions`), which the per-person limits do not hold.

**What they did.** The same page shows each of the person's bots now, and graphs of their kills, deaths, quests and
levels for the last day, week or month, from the event stream (`Bezgelor.Events.BotStats`). What a program sends with
`trace` is shown there and to staff.

**Watching and stopping.** **Admin, Player Bots** (`bots.manage`) lists the bots and what each is doing, the connected
programs and the tokens; it has graphs of how many bots there are, what they ask and are refused, and their memory
(`BezgelorBots.Meter`: a sample a minute for 24 hours, gone with a restart). Staff can log a bot out, revoke a token,
and switch every bot off at once.

## A session

Every message is a JSON object in a text frame with an `op`. Program to server is `→`, server to program `←`.

```
→ {"op":"hello","protocol":"botlink.v1","token":"blt_...","client":"mybot/0.1"}
← {"op":"welcome","protocol":"botlink.v1","session":"s-91c2...","world":"Bezgelor",
   "limits":{"online":5,"owned":20,"intents_per_s":20,"logins_per_s":2}}
→ {"op":"create","ref":1,"bots":[{"class":"warrior","faction":"exile"}]}
← {"op":"created","ref":1,"results":[{"ok":true,"character":"Brenis Ashford","level":3,"class":"warrior",
   "race":"human","faction":"exile","path":"soldier"}]}
→ {"op":"attach","ref":2,"bots":[{"character":"Brenis Ashford"}]}
← {"op":"queued","ref":2,"count":1,"eta_ms":500,"refused":[]}
← {"op":"attached","ref":2,"bot":"b-7","character":"Brenis Ashford","tier":"warm",
   "self":{"guid":536872523,"level":3,"hp":1.0,"pos":[4090.0,-780.2,-2399.8],"world":426, ...}}
← {"op":"see","bot":"b-7","t":812,"ev":[["enter",88213,{"kind":"creature","name":"Yeti Snowstalker", ...}]]}
→ {"op":"do","bot":"b-7","id":1,"intent":"move_to","pos":[4110.0,-781.0,-2391.0]}
← {"op":"result","bot":"b-7","id":1,"ok":true,"state":"moving","eta_ms":3100}
← {"op":"see","bot":"b-7","t":4020,"ev":[["arrived",1]]}
→ {"op":"detach","ref":3,"bots":["b-7"]}
← {"op":"detaching","ref":3,"bots":["b-7"],"unknown":[]}
← {"op":"detached","bot":"b-7","reason":"asked"}
```

One connection runs any number of its owner's bots: every message names its `bot`. Creating one bot and creating a
hundred is the same call.

`ref` is the program's own number or string for a request; the answer carries it. **The same `ref` again gets the first
answer again** for `create` and `delete`, for 10 minutes, so a program that lost its connection can repeat a request
without making twice as many bots. For that it names its earlier session in `hello`: `"session":"s-91c2..."`.

### Messages from the program

| `op` | Fields | Answer |
|---|---|---|
| `hello` | `protocol`, `token`, `client`, `session` | `welcome`, or the connection closes |
| `ping` | `ref` | `pong` |
| `create` | `ref`, `bots`: up to 100 of `{class, faction, race, sex, path, start, level}` | `created`, a result for each, in order |
| `delete` | `ref`, `bots`: names | `deleted`. An online bot is not deleted (`online`); one still leaving is waited for, up to 5 s. Names are never given out again |
| `list` | `ref` | `list`: the owner's bots |
| `attach` | `ref`, `bots`: up to 100 of `{character, level}` | `queued`, then `attached` or `not_attached` for each |
| `detach` | `ref`, `bots`: ids | `detaching`, then `detached` for each |
| `do` | `bot`, `id`, `intent`, ... | `result` with the same `id` |
| `state` | `bot`, `ref` | `state`: everything the bot's client knows |
| `subscribe` | `bot`, `kinds`: percepts wanted (none: all) | |
| `trace` | `bot`, `text` (500 characters) | Kept (the latest 50) for the admin page: why the bot does what it does |

`create`: `class` (`warrior`, `engineer`, `esper`, `medic`, `stalker`, `spellslinger`) and `faction` (`exile`,
`dominion`) are required; the rest is chosen at random when left out. `race`: `human`, `granok`, `aurin`, `mordesh`,
`cassian`, `draken`, `mechari`, `chua`. `path`: `soldier`, `settler`, `scientist`, `explorer`. `start`: `nexus` (level 3,
the default) or `tutorial`. `level` may be given at creation or at `attach`, up to the highest level of the owner's own
characters, and never lowered. The server picks the name.

`attach` takes over a bot that is still in the world after its program was lost, without a new login.

Refusals: `limit_owned`, `limit_online`, `world_full` (each with `max`), `level_above_owner`, `level_too_low`,
`no_such_character` (no such race in that class or faction), `no_such_bot`, `already_attached`, `leaving`, `bots_off`,
`login_failed`, `invalid` (with `field`). `seed` is not supported yet and refused as `seed_not_allowed`.

### Other messages from the server

| `op` | |
|---|---|
| `see` | Percepts of one bot; `t` is milliseconds since it entered |
| `tier` | The bot's [activity](#activity) changed |
| `detached` | The bot left the world: `asked`, `kicked`, `bots_off`, `cut_off`, `disconnected`, `overloaded`, `crashed` |
| `error` | `reason` and the message's `ref`; ten in a second close the connection |

When the server closes the connection it says why: `sign_in_first` (nothing within 5 s), `not_accepted` (the token, without
more detail), `unknown_protocol`, `silent` (nothing heard for 45 s; WebSocket pings come every 15 s and answering them is
enough), `too_many_errors`, `too_slow` (the program does not read what it is sent), `cut_off` (the token was revoked, the
role taken away or the account suspended; the bots leave at once).

Ten wrong tokens in a minute from one address: the address waits a minute.

## Intents

`{"op":"do","bot":...,"id":...,"intent":...}`. `target` is a unit's `guid`, `at` a place in the bags as `state` gives it.

| Intent | Fields | |
|---|---|---|
| `move_to` | `pos`, `run` (false: walk) | Up to 200 m, in a straight line; the server has no pathfinding. `arrived` or `stopped` follows |
| `stop`, `face` | `yaw` or `target` | |
| `target` | `target` (null: none) | |
| `attack` | `target` | Select it and start the default attack |
| `cast` | `slot`, `target` (none: itself), `release` | `ok` once the cast began. `release: true` lets a charging ability go |
| `interact` | `target`, `as: "vendor"` | Talk to it, or open its shop |
| `activate` | `target` | Use an object, a node, a quest thing |
| `accept_quest`, `turn_in`, `abandon` | `quest`, `reward`; for a quest an item starts, `at` (the item's place) | `ok` once the server changed the quest |
| `loot` | | Take everything near that is the bot's |
| `buy`, `sell`, `equip`, `use_item` | `index` and `count`; `at`; `at` and `slot`; `at` and `target` | |
| `resurrect` | | |
| `say` | `text`, `channel`: `say` or `party` | |
| `whisper` | `to`, `text` | Only to somebody who whispered to the bot in the last 10 minutes |
| `emote` | `emote`, `target` | |
| `accept_invite` | `accept` (false: decline) | |
| `invite` | `name` | Another bot only |
| `leave_group` | | |

`"ok":true` with `"state":"sent"` means the request went to the server as a player's click does; what came of it is in
the percepts.

Refused: `"ok":false` and a `reason`.

| Reason | |
|---|---|
| `yield_to_player` | A person is after this creature, or stands at this node |
| `throttled`, `quiet` | Too often; ask again after `retry_ms` |
| `parked` | The bot is [parked](#activity): it may only move |
| `cast_refused` | The server refused the cast; `why`: `cooldown`, `no_resource`, `no_target`, `no_line_of_sight`, `no_charges`, `prerequisite`, `controlled` (a stun, a root), `moving`, `already_casting`, `unknown_spell`, `cancelled`, `dead`, `other`; `code` is the game's own number |
| `replaced` | A later press took this one's place while both waited for the global cooldown |
| `no_answer` | The server said nothing within 3 s, as for a press while an ability charges |
| `starts_quest` | `use_item` on an item that starts a quest (`quest`): accept it with `accept_quest` and the item's `at` |
| `not_a_quest_item` | `accept_quest` with an `at` whose item starts no quest |
| `casting`, `loading`, `dead`, `not_dead`, `not_in_view`, `too_far`, `empty_slot`, `no_vendor`, `no_such_item`, `no_such_quest`, `quest_not_achieved`, `no_invitation`, `no_group`, `not_a_bot`, `not_spoken_to`, `channel_off`, `invalid`, `unknown_intent` | |

## Percepts

In `see`, each is a list: its kind, then its values. A bot is told what a player's client is told, no more. Positions are
in metres, `hp` a share from 0 to 1.

| Percept | |
|---|---|
| `["enter", guid, unit]`, `["leave", guid]` | `unit`: `kind` (`creature`, `player`, `node`, `object`, `loot`, `ghost`), `name`, `level`, `pos`, `hp`, `stance` (`hostile`, `neutral`, `friendly`), `id` (a creature's), `bot` (a player's) |
| `["pos", guid, [x,y,z]]` | The latest only, when several waited |
| `["hp", guid, share]`, `["level", guid, n]`, `["dead", guid, bool]`, `["combat", guid, bool]`, `["target", guid, guid]` | |
| `["cast_start", caster, {cast, spell, target, telegraphs}]`, `["cast_end", cast]` | `telegraphs`: what is drawn on the ground |
| `["damage", guid, {amount, by, killed, ...}]`, `["heal", guid, {amount, by, spell}]` | |
| `["cooldown", spell, ms]`, `["abilities", {slot: id}]` | |
| `["arrived", id]`, `["stopped", id, why]` | Of the `move_to` with this `id`; `why`: `stop`, `new_move`, `moved`, `dead`, `world_change` |
| `["quest", id, state]`, `["objective", quest, index, progress]` | |
| `["loot", guid, items]`, `["looted", guid, item]`, `["item", {item, count, at}]`, `["xp", n]` | An item that starts a quest also has `starts_quest`, the quest's id |
| `["vendor", guid, items]`, `["dialog", guid]`, `["refused", code]`, `["resurrect", {cost, wait_ms, wake_here_ms}]` | `refused`: the game's error message number |
| `["chat", channel, {from, unit, text}]` | `say`, `yell`, `whisper`, `party` |
| `["invited", name]`, `["group", {leader, members} or null]`, `["ready_check", character]` | |
| `["world", id, pos]` | The world the bot is in: first after `attached`, and after each change. Units seen before it are gone; an `enter` for each one in view follows |
| `["self", guid]` | The id of the bot's own unit, after each `world`: a change of world gives it another one, and `pos`, `hp`, `level`, `combat` and `dead` name it by this id. A program that subscribes to chosen kinds hears it only if it names this one |

Programs must ignore percepts, fields and reasons they do not know: new ones come without a new protocol version.

## Activity

The server decides how awake each bot is, so that bots never cost people their server:

| Tier | When | Percepts every | Intents |
|---|---|---|---|
| `hot` | within 150 m of a person, or in a group with one | 50 ms | all |
| `warm` | alone, as far as the share of awake bots goes | 250 ms | a fifth |
| `parked` | alone beyond that, or in a zone that is busy | 1 s | a twentieth, and only moving |

In a zone whose tick comes near its alert threshold no bot wakes, and above that the bots there without people are parked.

## What a bot always does, whatever its program asks

- Its name ends in ` [bot]` wherever the game or the website shows it, and nobody else may have such a name.
- It leaves creatures, nodes and objects to people who are after them.
- It is quiet: a line near it every 5 minutes, one in its group every 30 seconds, no global channels, no chat commands.
- Somebody who whispers to it, and gets no answer from the program within 2 seconds, is told by the server that it is a
  bot.
- It moves as fast as a player runs and stands still through its casts.
- It stands where it is when its program is lost, and logs out when the grace period ends.

## Checking a program

`tools/botlink/schema/botlink.v1.json` (JSON Schema, draft 2020-12) describes every message both ways: `from_program`
and `from_server`, each message as `program_<op>` or `server_<op>`, each intent as `do_<intent>` and each percept as
`see_<kind>`. Generators of types and validators in most languages read it. `schema/examples.jsonl` has an example of
each. What the server sends may have more than the schema names, as said above; what a program sends may not, so that a
misspelled field is found.

`tools/botlink/check.py serve` is a stand-in server for a program's first steps and for its tests: it needs no game
server and no token, checks every message it gets and says what is wrong. `tools/botlink/check.py transcript` checks a
recorded session. `tools/botlink/README.md` has the commands.

The server is held to the same file: every message that the programs in the tests of `bezgelor_bots` hear is checked
against it (`BezgelorBots.Test.Schema`), and there a field, percept or reason that it does not name is a fault.

## Adding to it

`BezgelorBots.Body` plays the client: it turns intents (`BezgelorBots.Intents`) into client messages
(`BezgelorProtocol.ClientMessages`) and server messages (`BezgelorProtocol.ServerMessages`) into percepts
(`BezgelorBots.View`). A new percept needs a reader for its message and a clause in `View`; a new intent a writer and a
clause in `Intents`. Both also need their form in `tools/botlink/schema/botlink.v1.json` and an example beside it.
Rules a program must not get round belong in the server, not in a program.
