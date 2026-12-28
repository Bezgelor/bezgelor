#!/usr/bin/env python3
"""A small bot program for Bot Link (docs/design/bot-link.md): its bots hunt what is near, loot, and get up again.

    BOTLINK_TOKEN=blt_... ./hunter.py [--url ws://127.0.0.1:4510/botlink] [--bots 1] [--class warrior] [--minutes 10]

It shows how a program is put together; it is no good player. Python 3.10 or later, nothing to install.
"""

import argparse
import base64
import json
import math
import os
import socket
import ssl
import struct
import sys
import time
from urllib.parse import urlsplit


class Link:
    """One WebSocket, text frames only (RFC 6455)."""

    def __init__(self, url):
        at = urlsplit(url)
        secure = at.scheme == "wss"
        self.sock = socket.create_connection((at.hostname, at.port or (443 if secure else 80)), timeout=10)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        if secure:
            self.sock = ssl.create_default_context().wrap_socket(self.sock, server_hostname=at.hostname)
        self.buffer = b""
        self.sock.sendall(
            (
                f"GET {at.path or '/botlink'} HTTP/1.1\r\nHost: {at.netloc}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                f"Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {base64.b64encode(os.urandom(16)).decode()}\r\n\r\n"
            ).encode()
        )
        while b"\r\n\r\n" not in self.buffer:
            self._receive()
        head, self.buffer = self.buffer.split(b"\r\n\r\n", 1)
        if b" 101 " not in head.split(b"\r\n")[0] + b" ":
            raise ConnectionError(head.split(b"\r\n")[0].decode())

    def _receive(self):
        data = self.sock.recv(65536)
        if not data:
            raise ConnectionError("the server closed the connection")
        self.buffer += data

    def _frame(self, opcode, payload):
        size = len(payload)
        if size < 126:
            head = struct.pack("!BB", 0x80 | opcode, 0x80 | size)
        elif size < 65536:
            head = struct.pack("!BBH", 0x80 | opcode, 0x80 | 126, size)
        else:
            head = struct.pack("!BBQ", 0x80 | opcode, 0x80 | 127, size)
        mask = os.urandom(4)
        self.sock.sendall(head + mask + bytes(b ^ mask[i & 3] for i, b in enumerate(payload)))

    def tell(self, **message):
        self._frame(1, json.dumps(message).encode())

    def _parse(self):
        """The next whole frame in the buffer, or None."""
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

    def hear(self, seconds):
        """The messages that arrive within `seconds`, as they come."""
        until = time.monotonic() + seconds
        while True:
            frame = self._parse()
            if frame:
                opcode, payload = frame
                if opcode == 1:
                    yield json.loads(payload)
                elif opcode == 9:
                    self._frame(10, payload)
                elif opcode == 8:
                    raise ConnectionError(f"the server closed the connection: {payload[2:].decode()}")
                continue
            left = until - time.monotonic()
            if left <= 0:
                return
            self.sock.settimeout(left)
            try:
                self._receive()
            except (TimeoutError, ssl.SSLWantReadError):
                return


def flat(a, b):
    return math.hypot(a[0] - b[0], a[2] - b[2])


class Hunter:
    """One bot: what it knows, and what it does next."""

    def __init__(self, link, message):
        self.link, self.id, self.name = link, message["bot"], message["character"]
        me = message["self"]
        self.guid, self.pos, self.level, self.dead = me["guid"], me["pos"], me["level"], me["dead"]
        self.units, self.slots, self.avoid = {}, [], {}
        self.target, self.walking, self.busy_until, self.turn, self.last_id = None, False, 0.0, 0, 0
        self.asked = {}
        self.kills = self.deaths = self.xp = self.hits = 0
        self.fighting_since = 0.0
        link.tell(op="state", bot=self.id)

    def do(self, intent, **args):
        self.last_id += 1
        self.asked[self.last_id] = intent
        self.link.tell(op="do", bot=self.id, id=self.last_id, intent=intent, **args)

    def why(self, text):
        self.link.tell(op="trace", bot=self.id, text=text)

    def state(self, state):
        me = state["self"]
        self.guid, self.pos, self.level, self.dead = me["guid"], me["pos"], me["level"], me["dead"]
        self.units = {unit["guid"]: unit for unit in state["units"]}
        self.slots = sorted(int(slot) for slot in state["abilities"])

    def result(self, message):
        intent, reason = self.asked.pop(message["id"], None), message.get("reason")
        if message["ok"]:
            return
        if reason in ("throttled", "quiet"):
            self.busy_until = time.monotonic() + message["retry_ms"] / 1000
        elif reason in ("yield_to_player", "not_in_view", "too_far"):
            self.leave(reason)
        if intent == "move_to":
            self.walking = False

    def leave(self, reason):
        if self.target:
            self.avoid[self.target] = time.monotonic() + 60
            self.why(f"leaves {self.units.get(self.target, {}).get('name')}: {reason}")
        self.target = None

    def see(self, events):
        for kind, *rest in events:
            unit = self.units.get(rest[0]) if rest and isinstance(rest[0], int) else None
            if kind == "enter":
                self.units[rest[0]] = rest[1]
            elif kind == "leave":
                self.units.pop(rest[0], None)
                self.target = None if self.target == rest[0] else self.target
            elif kind == "world":
                self.units, self.target, self.walking, self.pos = {}, None, False, rest[1]
            elif kind == "self":
                self.guid = rest[0]
            elif kind == "pos" and rest[0] == self.guid:
                self.pos = rest[1]
            elif kind == "pos" and unit:
                unit["pos"] = rest[1]
            elif kind == "hp" and unit:
                unit["hp"] = rest[1]
            elif kind in ("arrived", "stopped"):
                self.walking = False
            elif kind == "abilities":
                self.slots = sorted(int(slot) for slot in rest[0])
            elif kind == "xp":
                self.xp += rest[0]
            elif kind == "level" and rest[0] == self.guid:
                self.level = rest[1]
            elif kind == "damage" and rest[1].get("by") == self.guid:
                self.hits += 1
                self.fighting_since = time.monotonic()
            elif kind == "dead" and rest[0] == self.guid:
                self.dead = rest[1]
                self.deaths += rest[1]
                self.target, self.walking = None, False
            elif kind == "dead" and rest[1]:
                if unit:
                    unit["hp"] = 0
                if rest[0] == self.target:
                    self.kills += 1
                    self.target = None
                    self.do("loot")

    def choose(self):
        now = time.monotonic()
        near = [
            (flat(unit["pos"], self.pos), guid)
            for guid, unit in self.units.items()
            if unit["kind"] == "creature"
            and unit["stance"] != "friendly"
            and unit["hp"]
            and unit["level"] <= self.level + 1
            and self.avoid.get(guid, 0) < now
        ]
        distance, guid = min(near, default=(None, None))
        if guid:
            self.target, self.fighting_since = guid, now + distance / 7
            self.why(f"hunts {self.units[guid]['name']}, {distance:.0f} m away")
            self.do("attack", target=guid)

    def act(self):
        now = time.monotonic()
        if now < self.busy_until:
            return
        self.busy_until = now + 0.5
        if self.dead:
            self.busy_until = now + 5
            return self.do("resurrect")
        if not self.target:
            return self.choose()
        unit = self.units[self.target]
        if now - self.fighting_since > 20:
            return self.leave("it cannot be hit")
        if flat(unit["pos"], self.pos) > 3:
            if not self.walking:
                self.walking = True
                # At most 200 m at a time; the creature may have moved by then.
                part = min(1, 100 / flat(unit["pos"], self.pos))
                goal = (unit["pos"][0] + 1, unit["pos"][1], unit["pos"][2])
                self.do("move_to", pos=[here + (there - here) * part for here, there in zip(self.pos, goal)])
        elif self.slots:
            self.do("face", target=self.target)
            self.turn += 1
            self.do("cast", slot=self.slots[self.turn % len(self.slots)], target=self.target)
            self.busy_until = now + 0.8

    def report(self):
        doing = self.units.get(self.target, {}).get("name", "nothing") if self.target else "nothing"
        return f"{self.name}: level {self.level}, {self.kills} kills, {self.hits} hits, {self.xp} xp, {self.deaths} deaths; hunts {doing}"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--url", default="ws://127.0.0.1:4510/botlink")
    parser.add_argument("--bots", type=int, default=1)
    parser.add_argument("--class", dest="class_name", default="warrior")
    parser.add_argument("--faction", default="exile")
    parser.add_argument("--minutes", type=float, default=10)
    args = parser.parse_args()
    token = os.environ.get("BOTLINK_TOKEN")
    if not token:
        sys.exit("Set BOTLINK_TOKEN to a token from the website (Settings, Bot Programs).")

    link = Link(args.url)
    link.tell(op="hello", protocol="botlink.v1", token=token, client="hunter/1")
    hunters, until, next_report = {}, time.monotonic() + args.minutes * 60, 0.0

    while time.monotonic() < until:
        for m in link.hear(0.1):
            op = m["op"]
            if op == "welcome":
                print(f"signed in to {m['world']}; at most {m['limits']['online']} bots online")
                link.tell(op="list", ref="list")
            elif op == "list":
                names = [bot["character"] for bot in m["bots"] if bot["class"] == args.class_name][: args.bots]
                missing = args.bots - len(names)
                if names:
                    link.tell(op="attach", ref="attach", bots=[{"character": name} for name in names])
                if missing > 0:
                    spec = {"class": args.class_name, "faction": args.faction}
                    link.tell(op="create", ref="create", bots=[spec] * missing)
            elif op == "created":
                made = [r["character"] for r in m["results"] if r["ok"]]
                for refused in (r for r in m["results"] if not r["ok"]):
                    print("not created:", refused["reason"])
                if made:
                    link.tell(op="attach", ref="attach2", bots=[{"character": name} for name in made])
            elif op == "queued":
                for refused in m["refused"]:
                    print(f"{refused['character']} may not enter: {refused['reason']}")
            elif op == "attached":
                hunters[m["bot"]] = Hunter(link, m)
                print(f"{m['character']} is in the world")
            elif op == "detached":
                gone = hunters.pop(m["bot"], None)
                print(f"{gone.name if gone else m['bot']} left: {m['reason']}")
            elif op == "error":
                print("error:", m["reason"])
            elif op in ("state", "result", "see") and m["bot"] in hunters:
                hunter = hunters[m["bot"]]
                {"state": lambda: hunter.state(m["state"]), "result": lambda: hunter.result(m), "see": lambda: hunter.see(m["ev"])}[op]()
        for hunter in hunters.values():
            hunter.act()
        if hunters and time.monotonic() > next_report:
            next_report = time.monotonic() + 15
            for hunter in hunters.values():
                print(hunter.report(), flush=True)

    link.tell(op="detach", ref="bye", bots=list(hunters))
    for m in link.hear(10):
        if m["op"] == "detached":
            hunter = hunters.pop(m["bot"])
            print("finished.", hunter.report())
            if not hunters:
                break


if __name__ == "__main__":
    try:
        main()
    except (ConnectionError, OSError) as error:
        sys.exit(str(error))
