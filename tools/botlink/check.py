#!/usr/bin/env python3
"""Check a bot program against Bot Link's schema (schema/botlink.v1.json, docs/design/bot-link.md), in any language.

    ./check.py serve [--port 4511] [--once] [--record FILE]     a stand-in server: point the program at it
    ./check.py transcript FILE                                  a recorded session

`serve` needs no game server, no account and no real token (it takes any, and shows none). It answers every request
with a message that fits the schema, in a tiny world: one creature that can be hunted, walks that arrive. It tells of
everything the program sends that the real server would refuse or that a program must not do:

  * a message that does not fit the schema, with the field that is wrong;
  * a `ref` used again for another `create` or `delete` (the real server would repeat its first answer);
  * an intent before the `retry_ms` of a `throttled` has passed (the first intent of each bot is throttled);
  * a bot that is not this connection's;
  * WebSocket pings left unanswered.

It also sends a percept, a field and a refusal no program knows yet: a program must go on after them.

A transcript has one message a line: {"from": "program" or "server", "message": {...}}. `--record` writes one.

The exit status is 1 when there was a fault. Python 3.10 or later, nothing to install.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import math
import re
import select
import socket
import struct
import sys
import time
from collections import Counter
from pathlib import Path

SCHEMA = json.loads((Path(__file__).resolve().parent / "schema" / "botlink.v1.json").read_text(encoding="utf-8"))

# --------------------------------------------------------------------------------------------------------------
# The schema
# --------------------------------------------------------------------------------------------------------------

# What the schema uses of JSON Schema. A word that is not here would be passed over in silence: test_check.py
# refuses it.
NOTES = {"$schema", "$id", "$defs", "title", "description", "examples"}
TYPES = {
    "object": lambda v: isinstance(v, dict),
    "array": lambda v: isinstance(v, list),
    "string": lambda v: isinstance(v, str),
    "boolean": lambda v: isinstance(v, bool),
    "null": lambda v: v is None,
    "number": lambda v: isinstance(v, (int, float)) and not isinstance(v, bool),
    "integer": lambda v: isinstance(v, (int, float)) and not isinstance(v, bool) and v == v // 1,
}


def same(a, b) -> bool:
    """Equal as JSON: 1 is not true."""
    return isinstance(a, bool) == isinstance(b, bool) and a == b


def _any_of(value, choices, at):
    """The faults of the alternative that is meant: the one whose constants (its `op`, its kind) fit."""
    tried = []
    for choice in choices:
        faults = check(value, choice, at)
        if not faults:
            return []
        tried.append(faults)
    meant = [faults for faults in tried if not any(fault[2] for fault in faults)]
    if meant:
        return min(meant, key=len)
    return [(at, f"is none of the {len(choices)} things it may be: {json.dumps(value)[:80]}", True)]


def _properties(value, schema, at):
    faults = []
    for key, inner in value.items():
        known = schema.get("properties", {})
        if key in known:
            faults += check(inner, known[key], f"{at}.{key}")
        elif isinstance(schema.get("additionalProperties"), dict):
            faults += check(inner, schema["additionalProperties"], f"{at}.{key}")
        elif schema.get("additionalProperties") is False:
            faults.append((f"{at}.{key}", "is no field of this message", False))
    return faults


WORDS = {
    "$ref": lambda v, name, s, at: check(v, SCHEMA["$defs"][name.removeprefix("#/$defs/")], at),
    "anyOf": lambda v, choices, s, at: _any_of(v, choices, at),
    "not": lambda v, inner, s, at: [] if check(v, inner, at) else [(at, "is not allowed here", True)],
    "const": lambda v, want, s, at: [] if same(v, want) else [(at, f"is not {json.dumps(want)}", True)],
    "enum": lambda v, want, s, at: (
        [] if any(same(v, w) for w in want) else [(at, f"is none of {', '.join(map(str, want))}", False)]
    ),
    "type": lambda v, want, s, at: (
        []
        if any(TYPES[t](v) for t in ([want] if isinstance(want, str) else want))
        else [(at, f"is not {want if isinstance(want, str) else ' or '.join(want)}", False)]
    ),
}

# These say something about one type only, as in JSON Schema.
OBJECT_WORDS = {
    "required": lambda v, keys, s, at: [(f"{at}.{k}", "is missing", False) for k in keys if k not in v],
    "properties": lambda v, _, s, at: _properties(v, s, at),
    "additionalProperties": lambda v, _, s, at: [] if "properties" in s else _properties(v, s, at),
}
ARRAY_WORDS = {
    "prefixItems": lambda v, each, s, at: [f for i, (x, e) in enumerate(zip(v, each)) for f in check(x, e, f"{at}[{i}]")],
    "items": lambda v, each, s, at: [f for i, x in enumerate(v) for f in check(x, each, f"{at}[{i}]")],
    "minItems": lambda v, n, s, at: [] if len(v) >= n else [(at, f"has fewer than {n} entries", False)],
    "maxItems": lambda v, n, s, at: [] if len(v) <= n else [(at, f"has more than {n} entries", False)],
}
STRING_WORDS = {
    "minLength": lambda v, n, s, at: [] if len(v) >= n else [(at, f"is shorter than {n}", False)],
    "maxLength": lambda v, n, s, at: [] if len(v) <= n else [(at, f"is longer than {n}", False)],
    "pattern": lambda v, form, s, at: [] if re.search(form, v) else [(at, f"does not fit {form}", False)],
}
NUMBER_WORDS = {
    "minimum": lambda v, n, s, at: [] if v >= n else [(at, f"is less than {n}", False)],
    "maximum": lambda v, n, s, at: [] if v <= n else [(at, f"is more than {n}", False)],
    "exclusiveMinimum": lambda v, n, s, at: [] if v > n else [(at, f"is not more than {n}", False)],
    "exclusiveMaximum": lambda v, n, s, at: [] if v < n else [(at, f"is not less than {n}", False)],
}
BY_TYPE = {"object": OBJECT_WORDS, "array": ARRAY_WORDS, "string": STRING_WORDS, "number": NUMBER_WORDS}


def check(value, schema: dict, at: str = "message") -> list:
    """The faults of a value: [(where, what, whether another alternative was meant)]."""
    words = dict(WORDS)
    for kind, more in BY_TYPE.items():
        if TYPES[kind](value):
            words |= more
    return [fault for word, want in schema.items() if word in words for fault in words[word](value, want, schema, at)]


def faults(message, who: str) -> list[str]:
    """What is wrong with a message from `program` or `server`, in words; [] when it fits."""
    if not isinstance(message, dict) or not isinstance(message.get("op"), str):
        return ["message is no object with an `op`"]
    name = f"{who}_{message['op']}"
    if name not in SCHEMA["$defs"]:
        return [f"message.op: the {who} sends no {json.dumps(message['op'])}"]
    if name == "program_do" and isinstance(message.get("intent"), str) and message["intent"] not in INTENTS:
        return [f"message.intent: there is no intent {json.dumps(message['intent'])}"]
    return [f"{at}: {what}" for at, what, _ in check(message, SCHEMA["$defs"][name])]


INTENTS = {schema["properties"]["intent"]["const"] for name, schema in SCHEMA["$defs"].items() if name.startswith("do_")}


# --------------------------------------------------------------------------------------------------------------
# The stand-in server
# --------------------------------------------------------------------------------------------------------------


class Gone(Exception):
    """The program closed its connection, or broke the WebSocket."""


class Link:
    """The server's end of one WebSocket (RFC 6455), text frames only."""

    def __init__(self, sock):
        self.sock, self.buffer, self.parts = sock, b"", []
        self.pinged, self.ponged = None, True
        sock.settimeout(10)
        while b"\r\n\r\n" not in self.buffer:
            self._receive()
        head, self.buffer = self.buffer.split(b"\r\n\r\n", 1)
        key = re.search(rb"(?im)^sec-websocket-key:\s*(\S+)", head)
        if not head.startswith(b"GET /botlink") or not key:
            sock.sendall(b"HTTP/1.1 404 Not Found\r\ncontent-length: 0\r\n\r\n")
            raise Gone("the program asked for something else than a WebSocket at /botlink")
        digest = hashlib.sha1(key[1] + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest()
        sock.sendall(
            b"HTTP/1.1 101 Switching Protocols\r\nupgrade: websocket\r\nconnection: Upgrade\r\n"
            b"sec-websocket-accept: " + base64.b64encode(digest) + b"\r\n\r\n"
        )

    def _receive(self):
        try:
            data = self.sock.recv(65536)
        except OSError as error:
            raise Gone(str(error)) from None
        if not data:
            raise Gone("")
        self.buffer += data

    def frame(self, opcode: int, payload: bytes) -> None:
        size = len(payload)
        if size < 126:
            head = struct.pack("!BB", 0x80 | opcode, size)
        elif size < 65536:
            head = struct.pack("!BBH", 0x80 | opcode, 126, size)
        else:
            head = struct.pack("!BBQ", 0x80 | opcode, 127, size)
        try:
            self.sock.sendall(head + payload)
        except OSError as error:
            raise Gone(str(error)) from None

    def texts(self, seconds: float):
        """The text messages that arrive within `seconds`."""
        until = time.monotonic() + seconds
        while True:
            while frame := self._parse():
                last, opcode, payload = frame
                if opcode in (0, 1):
                    self.parts.append(payload)
                    if last:
                        text, self.parts = b"".join(self.parts), []
                        yield text
                elif opcode == 8:
                    raise Gone("")
                elif opcode == 9:
                    self.frame(10, payload)
                elif opcode == 10:
                    self.ponged = True
                else:
                    yield b""
            left = until - time.monotonic()
            if left <= 0 or not select.select([self.sock], [], [], left)[0]:
                return
            self._receive()

    def _parse(self):
        data = self.buffer
        if len(data) < 2:
            return None
        if not data[1] & 128:
            raise Gone("a frame of the program was not masked (RFC 6455, 5.3)")
        size, start = data[1] & 127, 2
        if size > 125:
            start = 4 if size == 126 else 10
            if len(data) < start:
                return None
            size = int.from_bytes(data[2:start], "big")
        if len(data) < start + 4 + size:
            return None
        mask, body = data[start : start + 4], data[start + 4 : start + 4 + size]
        self.buffer = data[start + 4 + size :]
        return data[0] & 128, data[0] & 15, bytes(b ^ mask[i & 3] for i, b in enumerate(body))


WORLD, HOME, BOARS = 426, [4090.0, -780.0, -2400.0], 500
LIMITS = {"online": 5, "owned": 20, "intents_per_s": 20, "logins_per_s": 2}
RETRY_MS = 300


class Body:
    """One bot of the stand-in world. Each has a creature of its own 12 m away, which dies of the second blow."""

    def __init__(self, number: int, character: dict):
        self.id, self.guid, self.boar = f"b-{number}", number, BOARS + number
        self.character, self.pos, self.hits, self.started = character, list(HOME), 0, time.monotonic()
        self.quiet_until, self.throttled, self.later, self.kinds = 0.0, False, [], None

    def me(self):
        c = self.character
        return {"guid": self.guid, "name": c["character"], "class": c["class"], "level": c["level"], "xp": 0,
                "world": WORLD, "pos": self.pos, "hp": 1.0, "dead": False}  # fmt: skip

    def creature(self):
        return {"kind": "creature", "name": "Practice Boar", "level": 3, "pos": [HOME[0] + 12, HOME[1], HOME[2]],
                "hp": 1.0, "stance": "hostile", "id": 1}  # fmt: skip


class Session:
    """One connection: what the program said, what it was told, and what was wrong."""

    def __init__(self, link: Link, report: "Report", characters: dict):
        self.link, self.report, self.characters = link, report, characters
        self.signed_in, self.bodies, self.refs, self.numbers = False, {}, {}, 0

    def say(self, op: str, /, **fields) -> None:
        message = {"op": op, **fields}
        wrong = faults(message, "server")
        assert not wrong, (message, wrong)  # the kit itself must fit
        self.report.wrote("server", message)
        self.link.frame(1, json.dumps(message).encode())

    def see(self, body: Body, *percepts) -> None:
        wanted = [p for p in percepts if body.kinds is None or p[0] in body.kinds]
        if wanted:
            self.say("see", bot=body.id, t=int((time.monotonic() - body.started) * 1000), ev=wanted)

    def run(self) -> None:
        pinged = time.monotonic()
        while True:
            for text in self.link.texts(0.05):
                self.hear(text)
            now = time.monotonic()
            for body in list(self.bodies.values()):
                due = [percept for at, percept in body.later if at <= now]
                body.later = [(at, percept) for at, percept in body.later if at > now]
                self.see(body, *due)
            if now - pinged > 5:
                if not self.link.ponged:
                    self.report.fault(None, "a WebSocket ping was not answered within 5 s (the real server waits 45 s)")
                pinged, self.link.ponged = now, False
                self.link.frame(9, b"")

    def hear(self, text: bytes) -> None:
        try:
            message = json.loads(text)
        except ValueError:
            self.report.fault(None, f"not a JSON text message: {text[:60]!r}")
            return self.say("error", reason="malformed", ref=None)
        self.report.wrote("program", message)
        wrong = faults(message, "program")
        for fault in wrong:
            self.report.fault(message, fault)
        op = message.get("op") if isinstance(message, dict) else None
        if not isinstance(op, str):
            return self.say("error", reason="malformed", ref=None)
        ref = message.get("ref")
        ref = ref if isinstance(ref, (int, str)) else None
        if op == "hello" and not wrong and not self.signed_in:
            self.signed_in = True
            session = message.get("session", "s-check")
            return self.say("welcome", protocol="botlink.v1", session=session, world="Stand-in", limits=LIMITS)
        if not self.signed_in:
            self.report.fault(message, "the program is not signed in: a `hello` that fits comes first")
            self.say("error", reason="sign_in_first")
            raise Gone("")
        if op == "do" and isinstance(message.get("bot"), str) and "id" in message:
            return self.do(message, wrong)
        # A bad entry of a `create` has its own answer; the others are made.
        entries = op == "create" and ref is not None and isinstance(message.get("bots"), list) and message["bots"]
        if (wrong and not entries) or op == "hello":
            if not wrong:
                self.report.fault(message, "the program is signed in already")
            known = f"program_{op}" in SCHEMA["$defs"]
            return self.say("error", reason="invalid" if known else "unknown_op", ref=ref)
        getattr(self, f"on_{op}")(message, ref)

    # -- requests --

    def on_ping(self, _message, ref):
        self.say("pong", ref=ref)

    def once(self, message, op, result) -> None:
        asked = {key: value for key, value in message.items() if key != "ref"}
        before, first = self.refs.get(message["ref"], (asked, None))
        if before != asked:
            self.report.fault(message, "this `ref` was used for another request: its first answer comes again")
        if first is None:
            first = [result(entry) for entry in message["bots"]]
            self.refs[message["ref"]] = (asked, first)
        self.say(op, ref=message["ref"], results=first)

    def on_create(self, message, _ref):
        def made(spec):
            if check(spec, SCHEMA["$defs"]["new_bot"]):
                return {"ok": False, "reason": "invalid"}
            self.numbers += 1
            name = f"Stand-in {self.numbers}"
            one = {"character": name, "level": spec.get("level", 3), "class": spec["class"], "faction": spec["faction"],
                   "race": spec.get("race", "human"), "path": spec.get("path", "soldier")}  # fmt: skip
            self.characters[name] = one
            return {"ok": True, **one}

        self.once(message, "created", made)

    def on_delete(self, message, _ref):
        def deleted(name):
            if any(body.character["character"] == name for body in self.bodies.values()):
                return {"ok": False, "character": name, "reason": "online"}
            if self.characters.pop(name, None) is None:
                return {"ok": False, "character": name, "reason": "no_such_bot"}
            return {"ok": True, "character": name}

        self.once(message, "deleted", deleted)

    def on_list(self, _message, ref):
        online = {body.character["character"] for body in self.bodies.values()}
        bots = [dict(c, online=name in online, assigned_level=None) for name, c in self.characters.items()]
        self.say("list", ref=ref, bots=bots)

    def on_attach(self, message, ref):
        entering, refused = [], []
        online = {body.character["character"] for body in self.bodies.values()}
        for name in (entry["character"] for entry in message["bots"]):
            reason = "no_such_bot" if name not in self.characters else "already_attached" if name in online else None
            if reason:
                refused.append({"character": name, "ok": False, "reason": reason})
            else:
                online.add(name)
                entering.append(name)
        self.say("queued", ref=ref, count=len(entering), eta_ms=0, refused=refused)
        for name in entering:
            self.numbers += 1
            body = Body(self.numbers, self.characters[name])
            self.bodies[body.id] = body
            self.say("attached", ref=ref, bot=body.id, character=name, tier="hot", self=body.me())
            self.see(
                body,
                ["world", WORLD, body.pos],
                ["self", body.guid],
                # What a later server may send: a percept and a field of no program's knowing.
                ["weather", "rain", {"from": "a later server"}],
                ["enter", body.boar, dict(body.creature(), mood="bored")],
                ["abilities", {"0": 101, "1": 102}],
            )
            self.report.strange = True

    def on_detach(self, message, ref):
        known = [bot for bot in message["bots"] if bot in self.bodies]
        unknown = [bot for bot in message["bots"] if bot not in self.bodies]
        self.say("detaching", ref=ref, bots=known, unknown=unknown)
        for bot in dict.fromkeys(known):
            del self.bodies[bot]
            self.say("detached", bot=bot, reason="asked")

    def body(self, message, ref) -> Body | None:
        body = self.bodies.get(message["bot"])
        if body is None:
            self.report.fault(message, f"this connection has no bot {message['bot']}")
            self.say("error", reason="no_such_bot", ref=ref)
        return body

    def on_state(self, message, ref):
        if body := self.body(message, ref):
            state = {"self": body.me(), "quests": [], "completed": [], "money": {"1": 250}, "group": None,
                     "items": [{"item": 1, "count": 1, "at": [1, 0]}], "abilities": {"0": 101, "1": 102},
                     "units": [dict(body.creature(), guid=body.boar)]}  # fmt: skip
            self.say("state", bot=body.id, ref=ref, state=state)

    def on_subscribe(self, message, ref):
        if body := self.body(message, ref):
            body.kinds = message.get("kinds")

    def on_trace(self, message, ref):
        self.body(message, ref)

    # -- intents --

    def do(self, message, wrong) -> None:
        number = message["id"] if isinstance(message["id"], (int, str)) else None
        body = self.body(message, number)
        if body is None:
            return
        name, now = message.get("intent"), time.monotonic()
        say = lambda ok, **fields: self.say("result", bot=body.id, id=number, ok=ok, **fields)  # noqa: E731
        if wrong:
            if name not in INTENTS:
                return say(False, reason="unknown_intent")
            return say(False, reason="invalid", field="arguments")
        if now < body.quiet_until:
            self.report.fault(message, f"sent before the {RETRY_MS} ms of `retry_ms` had passed")
        if not body.throttled:
            body.throttled, body.quiet_until = True, now + RETRY_MS / 1000
            return say(False, reason="throttled", retry_ms=RETRY_MS)
        target = message.get("target")
        if target and target not in (body.guid, body.boar):
            return say(False, reason="not_in_view")
        if name == "move_to":
            far = math.dist(body.pos, message["pos"])
            if far > 200:
                return say(False, reason="too_far", max=200)
            body.pos, seconds = message["pos"], min(far / 8, 1.0)
            say(True, state="moving", eta_ms=int(seconds * 1000))
            body.later += [(now + seconds, ["pos", body.guid, body.pos]), (now + seconds, ["arrived", number])]
        elif name in ("attack", "cast"):
            say(True, **({"cast": 1} if name == "cast" else {"state": "sent"}))
            if target == body.boar:
                self.blow(body)
        elif name == "loot":
            say(True, state="sent")
            self.see(body, ["looted", body.guid, {"type": 0, "item": 1, "count": 1}])
        elif name == "buy" or name == "sell":
            say(False, reason="no_vendor")
        elif name == "resurrect":
            say(False, reason="not_dead")
        elif name == "invite":
            say(False, reason="busy_elsewhere")  # a reason of a later server
        elif name in ("turn_in", "abandon"):
            say(False, reason="no_such_quest")
        else:
            say(True, state="sent")

    def blow(self, body: Body) -> None:
        body.hits += 1
        killed = body.hits % 2 == 0
        self.see(
            body,
            ["damage", body.boar, {"amount": 50, "by": body.guid, "killed": killed, "cast": 1, "shield": 0}],
            ["hp", body.boar, 0.0 if killed else 0.5],
            *([["dead", body.boar, True], ["xp", 120], ["leave", body.boar]] if killed else []),
        )
        if killed:
            body.later.append((time.monotonic() + 1, ["enter", body.boar, body.creature()]))


class Report:
    """The messages counted and the faults told, each kind of fault once with how often it came."""

    def __init__(self, record=None):
        self.counts, self.faults, self.record = Counter(), Counter(), record
        self.strange, self.went_on = False, False

    def wrote(self, who: str, message) -> None:
        op = message.get("op") if isinstance(message, dict) else None
        name = f"{op} {message.get('intent')}" if op == "do" else str(op)
        self.counts[who, name] += 1
        self.went_on = self.went_on or (who == "program" and self.strange)
        if self.record:
            kept = dict(message, token="(left out)") if op == "hello" else message
            self.record.write(json.dumps({"from": who, "message": kept}) + "\n")

    def fault(self, message, what: str) -> None:
        if isinstance(message, dict):
            what = f"{' '.join(str(message[k]) for k in ('op', 'intent') if k in message)}: {what}"
        if not self.faults[what]:
            print("FAULT", what, flush=True)
        self.faults[what] += 1

    def finish(self) -> int:
        sent = {name: n for (who, name), n in sorted(self.counts.items()) if who == "program"}
        print("The program sent", ", ".join(f"{name} ({n})" for name, n in sent.items()) or "nothing")
        if self.strange:
            print("After a percept it does not know the program", "went on" if self.went_on else "said nothing more")
        for what, n in self.faults.items():
            print(f"{n} x {what}")
        print(f"{len(self.faults)} kinds of fault" if self.faults else "No faults")
        return 1 if self.faults else 0


def serve(port: int, once: bool, record, ready=lambda port: None) -> int:
    report, characters = Report(record), {}
    with socket.create_server(("127.0.0.1", port)) as server:
        ready(server.getsockname()[1])
        try:
            while True:
                sock, _ = server.accept()
                with sock:
                    try:
                        Session(Link(sock), report, characters).run()
                    except Gone as gone:
                        if str(gone):
                            report.fault(None, str(gone))
                print("The connection is closed", flush=True)
                if once:
                    break
        except KeyboardInterrupt:
            print()
    return report.finish()


def transcript(lines) -> int:
    report = Report()
    for number, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            entry = json.loads(line)
            who, message = entry["from"], entry["message"]
        except (ValueError, KeyError, TypeError):
            report.fault(None, f"line {number} is not {{\"from\": ..., \"message\": ...}}")
            continue
        if who not in ("program", "server"):
            report.fault(None, f"line {number} is from neither `program` nor `server`")
            continue
        report.wrote(who, message)
        for fault in faults(message, who):
            report.fault(message, f"{fault} (line {number})")
    return report.finish()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    serving = commands.add_parser("serve", help="a stand-in server that checks what a program sends")
    serving.add_argument("--port", type=int, default=4511)
    serving.add_argument("--once", action="store_true", help="end when the first connection closes")
    serving.add_argument("--record", type=Path, help="write the session to this file, without the token")
    reading = commands.add_parser("transcript", help="check a recorded session")
    reading.add_argument("file", type=Path)
    args = parser.parse_args()
    if args.command == "transcript":
        return transcript(args.file.read_text(encoding="utf-8").splitlines())
    tell = lambda port: print(f"Point the program at ws://127.0.0.1:{port}/botlink; Ctrl-C ends it", flush=True)  # noqa: E731
    if not args.record:
        return serve(args.port, args.once, None, tell)
    with args.record.open("w", encoding="utf-8") as record:
        return serve(args.port, args.once, record, tell)


if __name__ == "__main__":
    sys.exit(main())
