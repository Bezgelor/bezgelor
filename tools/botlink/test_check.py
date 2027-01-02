#!/usr/bin/env python3
"""Tests of the schema and the kit: `python3 -I tools/botlink/test_check.py`. Nothing else has to run."""

import contextlib
import io
import json
import os
import re
import socket
import subprocess
import sys
import threading
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import check  # noqa: E402

EXAMPLES = [json.loads(line) for line in (HERE / "schema" / "examples.jsonl").read_text(encoding="utf-8").splitlines()]
DEFS = check.SCHEMA["$defs"]


def schemas(schema):
    """A schema and all those in it."""
    yield schema
    for word, value in schema.items():
        if word in ("properties", "$defs"):
            inner = value.values()
        elif word in ("anyOf", "prefixItems"):
            inner = value
        elif word in ("items", "not") or (word == "additionalProperties" and isinstance(value, dict)):
            inner = [value]
        else:
            continue
        for one in inner:
            yield from schemas(one)


class Schema(unittest.TestCase):
    def test_the_kit_reads_every_word_of_the_schema(self):
        known = check.NOTES | set(check.WORDS).union(*check.BY_TYPE.values())
        for schema in schemas(check.SCHEMA):
            self.assertLessEqual(set(schema), known, schema)
            if "$ref" in schema:
                self.assertIn(schema["$ref"].removeprefix("#/$defs/"), DEFS)

    def test_the_examples_fit_and_show_every_message_intent_and_percept(self):
        shown = set()
        for example in EXAMPLES:
            who, message = example["from"], example["message"]
            self.assertEqual(check.faults(message, who), [], message)
            self.assertEqual(check.check(message, check.SCHEMA), [], message)
            shown.add(f"{who}_{message['op']}")
            if message["op"] == "do":
                shown |= {name for name in DEFS if name.startswith("do_") and not check.check(message, DEFS[name])}
            shown |= {f"see_{percept[0]}" for percept in message.get("ev", [])}
        wanted = {name for name in DEFS if re.match("program_|server_|do_|see_", name)} - {"see_unknown"}
        self.assertEqual(wanted - shown, set())

    def test_programs_may_meet_what_a_later_server_sends(self):
        for message in (
            {"op": "see", "bot": "b-7", "t": 1, "ev": [["weather", "rain"]]},
            {"op": "detached", "bot": "b-7", "reason": "a new one", "more": 1},
        ):
            self.assertEqual(check.faults(message, "server"), [])

    def test_a_known_percept_is_held_to_its_form(self):
        found = check.faults({"op": "see", "bot": "b-7", "t": 1, "ev": [["hp", 5, 40]]}, "server")
        self.assertEqual(found, ["message.ev[0][2]: is more than 1"])


class Programs(unittest.TestCase):
    def wrong(self, text, /, **message):
        found = check.faults(message, "program")
        self.assertTrue(any(text in fault for fault in found), (message, found))

    def test_faults_are_named(self):
        self.wrong("message.token: is missing", op="hello", protocol="botlink.v1")
        self.wrong("message.ref: is missing", op="create", bots=[{"class": "esper", "faction": "exile"}])
        self.wrong("message.bots[0].class", op="create", ref=1, bots=[{"class": "bard", "faction": "exile"}])
        self.wrong("message.bots[0].seed: is no field", op="attach", ref=1, bots=[{"character": "A", "seed": 1}])
        self.wrong("has more than 100", op="delete", ref=1, bots=["A"] * 101)
        self.wrong("sends no", op="fly")
        do = {"op": "do", "bot": "b-7", "id": 1}
        self.wrong("there is no intent", intent="dance", **do)
        self.wrong("message.id: is missing", op="do", bot="b-7", intent="loot")
        self.wrong("message.pos: is not array", intent="move_to", pos="home", **do)
        self.wrong("message.pos: has fewer than 3", intent="move_to", pos=[1, 2], **do)
        self.wrong("message.target: is missing", intent="attack", **do)
        self.wrong("message.taget: is no field", intent="cast", slot=1, taget=5, **do)
        self.wrong("message.slot: is not integer", intent="cast", slot=True, **do)
        self.wrong("message.slot: is more than 47", intent="cast", slot=48, **do)
        self.wrong("message.text: does not fit", intent="say", text=" /dance", **do)
        self.wrong("message.text: is longer", intent="say", text="a" * 201, **do)


class Serving(unittest.TestCase):
    """The stand-in server and the smallest sample program, each as its user runs it."""

    def serve(self, run):
        ready, out, end = threading.Event(), io.StringIO(), {}

        def serving():
            def tell(port):
                end["port"] = port
                ready.set()

            end["status"] = check.serve(0, True, None, tell)

        with contextlib.redirect_stdout(out):
            thread = threading.Thread(target=serving, daemon=True)
            thread.start()
            self.assertTrue(ready.wait(5))
            run(end["port"])
            thread.join(10)
        self.assertFalse(thread.is_alive())
        return end["status"], out.getvalue()

    def test_the_hunter_hunts_without_a_fault(self):
        def hunt(port):
            subprocess.run(
                [sys.executable, "-I", HERE / "hunter.py", "--url", f"ws://127.0.0.1:{port}/botlink", "--minutes", "0.07"],
                env=dict(os.environ, BOTLINK_TOKEN="blt_made_up"), check=True, capture_output=True, timeout=30,
            )  # fmt: skip

        status, said = self.serve(hunt)
        self.assertEqual(status, 0, said)
        self.assertIn("do attack", said)
        self.assertIn("went on", said)
        self.assertNotIn("blt_made_up", said)

    def test_a_program_with_bad_habits_is_told(self):
        def talk(port):
            from botlink import Socket

            link = Socket(f"ws://127.0.0.1:{port}/botlink")
            hear = (json.loads(text) for text in link.frames(5))
            tell = lambda **message: link.send(json.dumps(message))  # noqa: E731
            until = lambda op: next(message for message in hear if message["op"] == op)  # noqa: E731
            tell(op="hello", protocol="botlink.v1", token="t")
            one = {"class": "esper", "faction": "dominion"}
            tell(op="create", ref=1, bots=[one])
            name = until("created")["results"][0]["character"]
            tell(op="create", ref=1, bots=[one, one])
            self.assertEqual(len(until("created")["results"]), 1)
            tell(op="attach", ref=2, bots=[{"character": name}])
            bot = until("attached")["bot"]
            tell(op="do", bot=bot, id=1, intent="loot")
            self.assertEqual(until("result")["reason"], "throttled")
            tell(op="do", bot=bot, id=2, intent="stop")
            tell(op="state", bot="b-none", ref=3)
            self.assertEqual(until("error")["reason"], "no_such_bot")
            link.close()

        status, said = self.serve(talk)
        self.assertEqual(status, 1, said)
        for fault in ("this `ref` was used", "before the 300 ms", "has no bot b-none"):
            self.assertIn(fault, said)
        self.assertIn("3 kinds of fault", said)


if __name__ == "__main__":
    unittest.main()
