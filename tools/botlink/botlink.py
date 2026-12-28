"""botlink: a small client library for Bot Link, the server's interface for bot programs.

Read this file first if you are writing your own bot program, in Python or anything else. It is the whole
client side of the protocol, with nothing hidden. The reference is docs/design/bot-link.md; this file follows it
section by section and says where.

The shape of a bot program
--------------------------

    the server (bezgelor_bots)                       your program
    ┌──────────────────────────────┐   WebSocket   ┌──────────────────────────────┐
    │ a *body* per bot: a game     │ ←── JSON ───→ │ a *brain* per bot: decides   │
    │ client without a picture     │               │ what the bot does next       │
    └──────────────────────────────┘               └──────────────────────────────┘

The server plays the client: it walks, sends the game's messages, keeps the rules. Your program only says what to
do ("intents") and hears what the bot's client would know ("percepts"). One connection carries any number of your
bots; every message about a bot names it with the `bot` id the server gave it at `attach`.

What is in here
---------------

* `Socket`: one WebSocket, text frames, nothing to install (RFC 6455, the parts a client needs).
* `Client`: signs in, sends requests, and hands every message from the server to the right place.
* `Bot`: what one bot knows of the world, kept up to date from its percepts. A brain reads it.

The library is single-threaded on purpose: one loop reads messages and calls your code. Nothing happens behind
your back, which makes a bot easy to reason about and to debug. `Client.pump()` reads for a while and dispatches;
`Client.wait_for()` pumps until something you are waiting for arrives.

Python 3.10 or later; standard library only.
"""

from __future__ import annotations

import base64
import itertools
import json
import math
import os
import socket
import ssl
import struct
import time
from dataclasses import dataclass, field
from typing import Any, Callable, Iterator
from urllib.parse import urlsplit

PROTOCOL = "botlink.v1"

# A program's `ref`s must not repeat within a session, and a session outlives a connection: a program that signs in
# again with its earlier session and sends a `create` with an old ref gets the old answer back (that is the point:
# see `Client.__init__`). So the numbers are counted for the whole program, not per connection.
_refs = itertools.count(1)

# The places in the bags, as `at` gives them: [location, index]. Location 1 is the bags, 0 what the character wears.
EQUIPPED, BAGS = 0, 1


class Closed(ConnectionError):
    """The server closed the connection. `reason` is its word for why (bot-link.md, "Other messages from the
    server"): `sign_in_first`, `not_accepted`, `unknown_protocol`, `silent`, `too_many_errors`, `too_slow`,
    `cut_off`, or an empty string when the network went away."""

    def __init__(self, reason: str):
        super().__init__(f"the server closed the connection: {reason or 'no reason given'}")
        self.reason = reason


# --------------------------------------------------------------------------------------------------------------
# The WebSocket
# --------------------------------------------------------------------------------------------------------------


class Socket:
    """One WebSocket connection: text frames out, text frames in, pings answered.

    Any WebSocket library does this job; this one is here so that the sample needs nothing installed, and so you
    can see there is nothing special on the wire. Bot Link sends WebSocket pings every 15 seconds; answering them
    is all a quiet program has to do to stay connected (it is closed as `silent` after 45 seconds without a word).
    """

    def __init__(self, url: str, timeout: float = 10):
        at = urlsplit(url)
        secure = at.scheme == "wss"
        # Bot Link listens on 127.0.0.1 only. From another machine you reach it through the site's TLS proxy, as
        # wss://<the site>/botlink: a token must never cross a network in the clear.
        self.sock = socket.create_connection((at.hostname, at.port or (443 if secure else 80)), timeout=timeout)
        # Intents are small and latency matters more than throughput: no Nagle delay.
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        if secure:
            self.sock = ssl.create_default_context().wrap_socket(self.sock, server_hostname=at.hostname)
        self.buffer = b""
        key = base64.b64encode(os.urandom(16)).decode()
        self.sock.sendall(
            (
                f"GET {at.path or '/botlink'} HTTP/1.1\r\nHost: {at.netloc}\r\nUpgrade: websocket\r\n"
                f"Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {key}\r\n\r\n"
            ).encode()
        )
        while b"\r\n\r\n" not in self.buffer:
            self._receive()
        head, self.buffer = self.buffer.split(b"\r\n\r\n", 1)
        status = head.split(b"\r\n")[0].decode(errors="replace")
        if " 101 " not in status + " ":
            raise ConnectionError(f"not a Bot Link server: {status}")

    def send(self, text: str) -> None:
        self._frame(1, text.encode())

    def close(self) -> None:
        try:
            self._frame(8, struct.pack("!H", 1000))
        except OSError:
            pass
        self.sock.close()

    def frames(self, seconds: float) -> Iterator[str]:
        """The text frames that arrive within `seconds`, as they arrive."""
        until = time.monotonic() + seconds
        while True:
            frame = self._parse()
            if frame:
                opcode, payload = frame
                if opcode == 1:
                    yield payload.decode()
                elif opcode == 9:  # a ping: answer with the same bytes
                    self._frame(10, payload)
                elif opcode == 8:  # the server closes: the reason follows a two-byte code
                    raise Closed(payload[2:].decode(errors="replace"))
                continue
            left = until - time.monotonic()
            if left <= 0:
                return
            self.sock.settimeout(left)
            try:
                self._receive()
            except (TimeoutError, socket.timeout, ssl.SSLWantReadError):
                return

    def _receive(self) -> None:
        data = self.sock.recv(65536)
        if not data:
            raise Closed("")
        self.buffer += data

    def _frame(self, opcode: int, payload: bytes) -> None:
        # A client masks every frame it sends (RFC 6455 5.3).
        size = len(payload)
        if size < 126:
            head = struct.pack("!BB", 0x80 | opcode, 0x80 | size)
        elif size < 65536:
            head = struct.pack("!BBH", 0x80 | opcode, 0x80 | 126, size)
        else:
            head = struct.pack("!BBQ", 0x80 | opcode, 0x80 | 127, size)
        mask = os.urandom(4)
        self.sock.sendall(head + mask + bytes(b ^ mask[i & 3] for i, b in enumerate(payload)))

    def _parse(self) -> tuple[int, bytes] | None:
        data = self.buffer
        if len(data) < 2:
            return None
        size, start = data[1] & 127, 2
        if size == 126:
            if len(data) < 4:
                return None
            size, start = struct.unpack("!H", data[2:4])[0], 4
        elif size == 127:
            if len(data) < 10:
                return None
            size, start = struct.unpack("!Q", data[2:10])[0], 10
        if len(data) < start + size:
            return None
        self.buffer = data[start + size :]
        return data[0] & 15, data[start : start + size]


# --------------------------------------------------------------------------------------------------------------
# What one bot knows
# --------------------------------------------------------------------------------------------------------------


def flat_distance(a, b) -> float:
    """Metres between two positions on the ground. Positions are [x, y, z] with y up."""
    return math.hypot(a[0] - b[0], a[2] - b[2])


@dataclass
class Bot:
    """One bot, as its program knows it: everything here comes from `attached`, `state` and percepts.

    The server tells a bot only what a player's client is told ("A bot is told what a player's client is told, no
    more", bot-link.md, "Percepts"). So this is also a fair picture of what a player could know. `apply()` keeps it
    current; a brain reads the fields and never needs to parse a message itself.
    """

    id: str  # the server's id for this bot on this connection, e.g. "b-7"
    character: str  # its name, always ending in " [bot]" in the game
    guid: int = 0  # its unit in the world: what others' percepts call it
    level: int = 1
    xp: int = 0
    hp: float = 1.0  # a share, 0 to 1
    pos: list = field(default_factory=lambda: [0.0, 0.0, 0.0])
    world: int = 0
    dead: bool = False
    tier: str = "warm"  # hot, warm or parked: how awake the server lets it be (bot-link.md, "Activity")
    in_combat: bool = False
    units: dict = field(default_factory=dict)  # guid -> what is known of each unit in view
    abilities: dict = field(default_factory=dict)  # action bar slot -> spell id
    cooldowns: dict = field(default_factory=dict)  # spell id -> monotonic time it is ready again
    quests: dict = field(default_factory=dict)  # quest id -> {"state": ..., "objectives": {index: progress}}
    completed: set = field(default_factory=set)
    items: list = field(default_factory=list)  # [{item, count, at, starts_quest?}]
    money: dict = field(default_factory=dict)
    group: dict | None = None  # {leader, members: [...]} or None
    invited_by: str | None = None  # a group invitation waiting for an answer
    vendor: int | None = None  # the vendor whose shop is open, and what it sells
    vendor_items: list = field(default_factory=list)
    heard: list = field(default_factory=list)  # chat said to the bot or near it: (channel, {from, unit, text})
    whispered_by: dict = field(default_factory=dict)  # name -> when: the bot may whisper back for 10 minutes
    events: list = field(default_factory=list)  # every percept, for programs and tests that look back

    # -- keeping it current ----------------------------------------------------------------------------------

    def attached(self, message: dict) -> None:
        """`attached` carries the bot's own state, the same as `state`'s `self`."""
        self.tier = message.get("tier", self.tier)
        self._self(message["self"])

    def state(self, state: dict) -> None:
        """The answer to `{"op": "state"}`: everything the bot's client holds, at once."""
        self._self(state["self"])
        self.units = {unit["guid"]: unit for unit in state.get("units", [])}
        self.abilities = {int(slot): spell for slot, spell in state.get("abilities", {}).items()}
        self.quests = {q["quest"]: {"state": q["state"], "objectives": q["objectives"]} for q in state["quests"]}
        self.completed = set(state.get("completed", []))
        self.items = state.get("items", [])
        self.money = state.get("money", {})
        self.group = state.get("group")

    def _self(self, me: dict) -> None:
        self.guid, self.level, self.pos = me["guid"], me["level"], me["pos"] or self.pos
        self.hp, self.dead, self.world = me.get("hp", self.hp), me.get("dead", False), me.get("world", self.world)
        self.xp = me.get("xp", self.xp)

    def apply(self, percepts: list) -> None:
        """A `see` message's percepts, in order. Each is a list: its kind, then its values (bot-link.md table).

        A program must ignore percepts it does not know: new ones are added without a new protocol version.
        """
        for percept in percepts:
            self.events.append(percept)
            kind, *values = percept
            handler = getattr(self, "_see_" + kind, None)
            if handler:
                handler(*values)

    def _unit(self, guid):
        return self.units.get(guid)

    def _see_enter(self, guid, unit):
        self.units[guid] = dict(unit, guid=guid)

    def _see_leave(self, guid):
        self.units.pop(guid, None)

    def _see_world(self, world, pos):
        # A new world: everything seen before is gone; an `enter` follows for each unit in view.
        self.world, self.pos, self.units = world, pos, {}

    def _see_self(self, guid):
        # The bot's own unit has another id after a change of world.
        self.guid = guid

    def _see_pos(self, guid, pos):
        if guid == self.guid:
            self.pos = pos
        elif guid in self.units:
            self.units[guid]["pos"] = pos

    def _see_hp(self, guid, share):
        if guid == self.guid:
            self.hp = share
        elif guid in self.units:
            self.units[guid]["hp"] = share

    def _see_level(self, guid, level):
        if guid == self.guid:
            self.level = level
        elif guid in self.units:
            self.units[guid]["level"] = level

    def _see_dead(self, guid, dead):
        if guid == self.guid:
            self.dead = dead
        elif guid in self.units:
            self.units[guid]["dead"] = dead

    def _see_combat(self, guid, fighting):
        if guid == self.guid:
            self.in_combat = fighting
        elif guid in self.units:
            self.units[guid]["combat"] = fighting

    def _see_target(self, guid, target):
        if guid in self.units:
            self.units[guid]["target"] = target

    def _see_cooldown(self, spell, ms):
        self.cooldowns[spell] = time.monotonic() + ms / 1000

    def _see_abilities(self, slots):
        self.abilities = {int(slot): spell for slot, spell in slots.items()}

    def _see_quest(self, quest, state):
        if state == "completed":
            self.quests.pop(quest, None)
            self.completed.add(quest)
        elif state in ("accepted", "achieved"):
            self.quests.setdefault(quest, {"objectives": {}})["state"] = state
        else:  # botched or gone
            self.quests.pop(quest, None)

    def _see_objective(self, quest, index, progress):
        self.quests.setdefault(quest, {"state": "accepted", "objectives": {}})["objectives"][str(index)] = progress

    def _see_item(self, item):
        # An item came into the bags (bought, looted, a quest's). Ask for `state` for the whole picture.
        self.items = [i for i in self.items if i["at"] != item["at"]] + [item]

    def _see_xp(self, amount):
        self.xp += amount

    def _see_vendor(self, guid, items):
        self.vendor, self.vendor_items = guid, items

    def _see_chat(self, channel, said):
        self.heard.append((channel, said))
        if channel == "whisper":
            self.whispered_by[said["from"]] = time.monotonic()

    def _see_invited(self, name):
        self.invited_by = name

    def _see_group(self, group):
        self.group = group
        if group is None:
            self.invited_by = None

    # -- questions a brain asks ------------------------------------------------------------------------------

    def ready(self, spell: int) -> bool:
        """Whether a spell is off cooldown, as far as the bot has been told."""
        return self.cooldowns.get(spell, 0) <= time.monotonic()

    def seen(self, kind: str) -> list:
        """The percepts of one kind seen so far."""
        return [p for p in self.events if p[0] == kind]

    def nearest(self, test: Callable[[dict], bool]) -> dict | None:
        """The nearest unit in view for which `test` is true."""
        found = [u for u in self.units.values() if u.get("pos") and test(u)]
        return min(found, key=lambda u: flat_distance(u["pos"], self.pos), default=None)

    def item_at(self, at) -> dict | None:
        return next((i for i in self.items if i["at"] == list(at)), None)

    def free_bag_index(self) -> int:
        """A bag index with nothing in it: for asking about a place that is surely empty."""
        used = {i["at"][1] for i in self.items if i["at"][0] == BAGS}
        return next(i for i in itertools.count(40) if i not in used)


# --------------------------------------------------------------------------------------------------------------
# The connection
# --------------------------------------------------------------------------------------------------------------


@dataclass
class Result:
    """The answer to one intent (`{"op": "result", ...}`).

    `ok` with `state` "sent" means the server sent the game message, as a player's click does; what came of it
    shows in the percepts. `ok` false has a `reason` (bot-link.md, "Intents", the refusal table) and sometimes
    details: `retry_ms` for `throttled`, `why` and `code` for `cast_refused`, `field` for `invalid`, `quest` for
    `starts_quest`.
    """

    ok: bool
    reason: str | None
    raw: dict

    def __getitem__(self, key):
        return self.raw.get(key)


class Client:
    """One connection to Bot Link, for any number of the owner's bots.

    Use it like this (bot-link.md, "A session"):

        client = Client(url, token, "mybot/1.0")       # connects and signs in: `hello`, `welcome`
        made = client.request("create", bots=[{"class": "warrior", "faction": "exile"}])
        client.attach([made["results"][0]["character"]])
        bot = next(iter(client.bots.values()))
        client.do(bot, "move_to", pos=[x, y, z])        # returns a Result

    Every message from the server is dispatched by `pump()`: percepts go to the `Bot`s, answers to the requests
    that wait for them, and anything else to `on_message`, which a brain may set.
    """

    def __init__(self, url: str, token: str, client_name: str, session: str | None = None, log=None):
        self.socket = Socket(url)
        self.log = log or (lambda text: None)
        self.bots: dict[str, Bot] = {}  # bot id -> Bot, while it is attached
        self.answers: dict[Any, dict] = {}  # ref or ("result", bot, id) -> the answer, until someone takes it
        self.on_message: Callable[[dict], None] | None = None
        self.on_detached: Callable[[Bot | None, dict], None] | None = None
        self.not_attached: list[dict] = []
        self.errors: list[dict] = []  # `error` messages: a mistake of the program's (ten a second close it)
        self.sent = 0
        self._ids = itertools.count(1)

        # Signing in. The token comes from the website (Settings, Bot Programs): it is the program's only secret.
        # It works on one realm and for a fixed number of days. Never put it in code or in a repository.
        # `client` names the program and its version: staff see it, and results can be compared by it.
        # `session`: a program that lost its connection names its earlier session, and gets the same answers to
        # `create` and `delete` refs it repeats (so it does not make twice as many bots).
        hello = {"op": "hello", "protocol": PROTOCOL, "token": token, "client": client_name}
        if session:
            hello["session"] = session
        self.send(hello)
        self.welcome = self.wait_for(lambda m: m["op"] == "welcome", 10, "no welcome")
        self.session = self.welcome["session"]
        self.limits = self.welcome["limits"]  # online, owned, intents_per_s, logins_per_s: this owner's limits
        self.world = self.welcome["world"]  # the realm's name

    # -- sending ---------------------------------------------------------------------------------------------

    def send(self, message: dict) -> None:
        self.sent += 1
        self.log(f"→ {json.dumps(message)[:300]}")
        self.socket.send(json.dumps(message))

    def ref(self) -> str:
        """A fresh `ref`: the program's own name for a request, carried back by its answer."""
        return f"r{next(_refs)}"

    def request(self, op: str, timeout: float = 15, ref: str | None = None, **fields) -> dict:
        """Sends a request with a `ref` and waits for its answer (`created`, `deleted`, `list`, `pong`, `queued`,
        `detaching`, `state` ...). An `error` with the same ref is an answer too."""
        ref = ref or self.ref()
        self.send({"op": op, "ref": ref, **fields})
        return self.wait_for(lambda m: m.get("ref") == ref, timeout, f"no answer to {op}", take=ref)

    def do(self, bot: Bot, intent: str, timeout: float = 10, patient: bool = True, **fields) -> Result:
        """Asks a bot to do something and waits for the `result`.

        Most intents are answered at once: the body sent the game message ("sent"), started moving ("moving",
        with `eta_ms`), or refused. A cast, a use of an item, an activation and the quest intents wait for the
        server's answer first (up to 3 s, else `no_answer`). Whether it *worked* shows in the percepts after.

        `patient`: when the answer is `throttled` (the bot asked more than its activity allows: a lone bot may ask
        a fifth as often as one near people), wait the `retry_ms` the server gave and ask again, up to five times.
        This is what every program should do; asking again at once only earns another refusal.
        """
        for _ in range(6):
            id = next(self._ids)
            self.send({"op": "do", "bot": bot.id, "id": id, "intent": intent, **fields})
            key = ("result", bot.id, id)
            m = self.wait_for(lambda m: key in self.answers, timeout, f"no result for {intent}", take=key)
            result = Result(m.get("ok", False), m.get("reason"), m)
            if not (patient and result.reason == "throttled"):
                return result
            self.pump(m.get("retry_ms", 250) / 1000)
        return result

    def do_nowait(self, bot: Bot, intent: str, **fields) -> int:
        """Asks without waiting: the result arrives later through `on_message`. For a brain that decides many
        bots at once. Returns the intent's id."""
        id = next(self._ids)
        self.send({"op": "do", "bot": bot.id, "id": id, "intent": intent, **fields})
        return id

    def state(self, bot: Bot) -> dict:
        """Everything the bot's client knows, at once: self, units, quests, items, money, abilities, group. The
        Bot is brought up to date with it too."""
        answer = self.request("state", bot=bot.id)
        if answer["op"] == "state":
            bot.state(answer["state"])
        return answer

    def subscribe(self, bot: Bot, kinds: list[str] | None = None) -> None:
        """Only these percept kinds from now on (none: all). Fewer kinds is less work for the server, and for
        the program. Nothing answers it."""
        self.send({"op": "subscribe", "bot": bot.id, **({"kinds": kinds} if kinds else {})})

    def trace(self, bot: Bot, text: str) -> None:
        """Why the bot does what it does, in a line. Kept by the server (the latest 50) and shown to the owner
        and to staff. Cheap; use it: it is how a person reading the admin page understands your bot."""
        self.send({"op": "trace", "bot": bot.id, "text": text[:500]})

    def attach(self, names: list[str], level: int | None = None, timeout: float = 60) -> tuple[list[Bot], list]:
        """Brings bots into the world and waits until each is in (`attached`) or turned away (`not_attached`).

        `queued` comes first, with `refused` for those that may not even queue (a limit, `already_attached`,
        `bots_off` ...). Logins are paced over the whole server (`logins_per_s`), so a big attach takes a while:
        `eta_ms` says how long.
        """
        entries = [{"character": n, **({"level": level} if level else {})} for n in names]
        queued = self.request("attach", bots=entries)
        if queued["op"] != "queued":
            return [], [queued]
        refused = list(queued.get("refused", []))
        waiting = {n for n in names} - {r["character"] for r in refused}
        came: list[Bot] = []
        until = time.monotonic() + timeout
        while waiting and time.monotonic() < until:
            self.pump(0.2)
            for bot in self.bots.values():
                if bot.character in waiting:
                    waiting.discard(bot.character)
                    came.append(bot)
            for miss in [m for m in self.not_attached if m["character"] in waiting]:
                waiting.discard(miss["character"])
                refused.append(miss)
        return came, refused

    def detach(self, bots: list[Bot], timeout: float = 15) -> dict:
        """Takes bots out of the world; each `detached` follows (reason `asked`)."""
        ids = [b.id for b in bots]
        answer = self.request("detach", bots=ids)
        self.wait_for(lambda m: not any(i in self.bots for i in ids), timeout, "bots did not leave")
        return answer

    def close(self) -> None:
        """Closing the connection does not log the bots out at once: they stand where they are for the grace
        period (`grace_ms`, a minute by default), and a program that comes back can `attach` them again."""
        self.socket.close()

    # -- reading ---------------------------------------------------------------------------------------------

    def pump(self, seconds: float) -> None:
        """Reads and dispatches what arrives within `seconds`."""
        for text in self.socket.frames(seconds):
            self._dispatch(json.loads(text))

    def wait_for(self, test: Callable[[dict], bool], timeout: float, what: str, take=None) -> dict:
        """Pumps until a message passes `test` (or, with `take`, until that answer has arrived), and returns it.
        Everything else that arrives meanwhile is dispatched as usual, so the bots stay current while you wait."""
        until = time.monotonic() + timeout
        while True:
            if take is not None and take in self.answers:
                return self.answers.pop(take)
            for text in self.socket.frames(min(0.2, max(until - time.monotonic(), 0))):
                message = json.loads(text)
                self._dispatch(message)
                if take is None and test(message):
                    return message
                if take is not None and take in self.answers:
                    return self.answers.pop(take)
            if time.monotonic() >= until:
                raise TimeoutError(what)

    def _dispatch(self, m: dict) -> None:
        op = m.get("op")
        if op != "see":
            self.log(f"← {json.dumps(m)[:300]}")
        bot = self.bots.get(m.get("bot")) if "bot" in m else None
        if op == "see" and bot:
            bot.apply(m["ev"])
        elif op == "result":
            self.answers[("result", m["bot"], m["id"])] = m
        elif op == "attached":
            bot = Bot(id=m["bot"], character=m["character"])
            bot.attached(m)
            self.bots[bot.id] = bot
        elif op == "not_attached":
            self.not_attached.append(m)
        elif op == "detached":
            gone = self.bots.pop(m["bot"], None)
            if self.on_detached:
                self.on_detached(gone, m)
        elif op == "tier" and bot:
            bot.tier = m["tier"]
            bot.events.append(["tier", m["tier"]])
        elif op == "state" and bot:
            bot.state(m["state"])
        elif op == "error":
            self.errors.append(m)
        if m.get("ref") is not None and op not in ("attached", "not_attached"):
            self.answers[m["ref"]] = m
        if self.on_message:
            self.on_message(m)
