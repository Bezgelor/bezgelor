# botlink: bot programs to start from

A bot is a character whose player is a program. The server plays the client; your program decides, over one
WebSocket called Bot Link. The protocol is in [docs/design/bot-link.md](../../docs/design/bot-link.md). This folder
has two programs in plain Python (3.10 or later, nothing to install).

| File | What it is |
|---|---|
| `hunter.py` | The smallest useful program, in one file: bots that hunt, loot and get up again |
| `botlink.py` | The sample's client library: the WebSocket, signing in, requests, and `Bot`, what one bot knows. Read it first |
| `brain.py` | The sample's brain: rest, follow a leader, hunt, answer whispers, take quests from items |
| `tour.py` | One pass over the whole API, step by step, recording pass, fail or skip |
| `launcher.py` | Runs either: `tour` (a test) or `play` (bots for a while) |
| `schema/botlink.v1.json` | A JSON Schema of every message, with an example of each in `schema/examples.jsonl` |
| `check.py` | Checks a program in any language against the schema: a stand-in server, or a recorded session |

Every part of the sample is commented as a guide for writing your own program, in any language: what each message
is for, what the server answers, and the habits a program needs (wait for `retry_ms`, stand still when parked, say
why with `trace`, keep `ref`s unique).

## Running it

1. The server runs with `BOTS=on`, and the operator gave your account the role Bot User.
2. Make a token on the website: Settings, Bot Programs. It is shown once; keep it out of files and repositories.
3. Then:

```sh
export BOTLINK_TOKEN=blt_...
tools/botlink/launcher.py tour                          # the whole API, as a test: exit status 1 if a step failed
tools/botlink/launcher.py play --bots 3 --group         # three bots that group up and hunt, for 10 minutes
tools/botlink/launcher.py --report out.json play --class esper --minutes 30
tools/botlink/hunter.py --bots 2 --minutes 30
```

`--url wss://<the site>/botlink` reaches a server on another machine that lets programs in. On a test server you
can also reach it through SSH: `ssh -L 4510:127.0.0.1:4510 <server>`.

## Checking your own program

`check.py` needs no game server, no account and no real token. Start it, point your program at it, and read what it
says:

```sh
tools/botlink/check.py serve --once                     # then: your program, with ws://127.0.0.1:4511/botlink
tools/botlink/check.py serve --record session.jsonl     # also keep the session, without the token
tools/botlink/check.py transcript session.jsonl         # check a session kept earlier, yours or another's
```

It names each message that does not fit, with the field that is wrong, and the habits the real server does not allow
or that lose answers: an intent before `retry_ms` has passed, a `ref` used twice, a bot that is gone, pings left
unanswered. It sends a percept no program knows, and says whether yours went on. The exit status is 1 when there was a
fault, so it can be a step of your tests. Its world is one creature in a field: it checks how a program talks, not how
well it plays. The tour below makes mistakes on purpose, to see them refused, so the kit names those.

`python3 -I tools/botlink/test_check.py` tests the kit itself.

## The tour as a test

`launcher.py tour` makes two bots, takes them through every request and intent, and deletes them at the end, so
it can run again and again. Each step is one of:

- **pass**: the server answered as bot-link.md says;
- **fail**: it did not: a bug in the server, the sample or the documentation;
- **skip**: the world gave no chance to try it here (no creature in reach, no shop near), with the reason.

Steps about answers and refusals pass anywhere. Steps about the world (a fight, a shop, a quest) depend on where
the bots start: `--quest <id>` names a quest the first bot may accept there. `--report` writes the steps as JSON
with the program's name, for comparing runs.

The reasons each bot gives for what it does are on the admin page Player Bots, and on the owner's own bot page.
