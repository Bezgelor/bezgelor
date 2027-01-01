#!/usr/bin/env python3
"""Publish a day-one run as a community test report.

The day-one test (apps/bezgelor_world/test/e2e/day_one_test.exs) writes a run
report to tmp/day_one/<class>-<mode>.json. This turns it into the published
form in docs/community/test-reports/:

  day-one-<class>-<mode>-<date>.json   one run, schema "bezgelor.day_one.v1"
  day-one-<class>-<mode>-<date>.md     the same, readable
  day-one-history.json                 every published run, one summary each,
                                       schema "bezgelor.day_one.history.v1";
                                       new runs are appended (a run with the
                                       same date, class, mode and commit
                                       replaces its earlier entry)

Blockers are matched to their GitHub issues (Bezgelor/bezgelor) by the rules
in ISSUES below; add a rule when a new issue is filed.

Usage:
  python3 tools/day_one/publish_report.py tmp/day_one/warrior-fast.json \\
      [--out docs/community/test-reports] [--date YYYY-MM-DD] [--label NAME] [--command "..."] [--commit SHA] [--segment FROM-TO]

A segment run (a lane levelled from one level to another, see tools/levelling/README.md) is published with --segment:
the report carries a `segment` {from, to, start, note} and is kept out of the full-run leaderboards; tools/day_one/lane_assembly.py
assembles the lane from its segments.
"""
import argparse
import datetime
import json
import os
import subprocess
import sys

SCHEMA = "bezgelor.day_one.v1"
HISTORY_SCHEMA = "bezgelor.day_one.history.v1"
REPO_ISSUES = "https://github.com/Bezgelor/bezgelor/issues/"

# Quests whose blockers belong to an issue, whatever the blocker kind.
QUEST_ISSUES = {
    8953: 94,  # reputation objective
    4520: 96,  # objective type 28, cages
    10037: 158, 10069: 158, 10073: 158, 10074: 158,  # Combat Training Room, Celestion rooms
    3668: 102, 3673: 102, 4536: 102, 4949: 102,  # creatures with no spawn
    6674: 92,  # quest ability
    3487: 178, 4536: 178, 6662: 178, 6999: 178, 7022: 178, 6968: 178, 6667: 178, 4952: 178, 3765: 178,  # still stuck after the quest audit
    3780: 102,  # no spawn
    9087: 128, 6623: 127,
    5714: 342, 5758: 342, 5693: 342, 6878: 342, 8804: 342,  # EnterZone / find-the-place objectives with no place
    6606: 343, 6890: 343, 5501: 343, 6648: 343,  # CompleteEvent for events that are not open-world
    6612: 353, 6656: 354,  # Sobering Up; Baiting the Giant
    6584: 344,  # Tracking Mistclaw
    6779: 345, 5633: 345,  # type 5 objectives with nothing to activate
}

# Blocker kinds and the issue that explains them.
KIND_ISSUES = {
    "npe_stalled": 90,
    "object_not_spawned": 91,
    "spell_not_known": 92,
    "event_objective": 95,
    "no_spawn": 102,
}

# What each kind of blocker means (the cause in general; the detail says more).
KIND_CAUSES = {
    "npe_stalled": "the New Player Experience's first quests have no starter",
    "no_spawn": "a creature the quest needs has no spawn in the world data",
    "no_live_target": "no live creature of the objective near its spawns (dead, despawned or never spawned)",
    "object_not_spawned": "the target exists only as an object type the zone doesn't spawn",
    "objective_stuck": "the objective didn't advance in three tries",
    "quest_not_achieved": "only blocked or optional objectives were left",
    "unsupported_objective": "an objective type nothing drives",
    "spell_not_known": "the quest ability the objective needs is never granted",
    "accept_refused": "the server didn't accept the quest",
    "turn_in_refused": "the server didn't complete the quest",
    "no_dialog": "no ServerDialogStart after talking to the giver",
    "no_receiver": "no receiver spawned in the worlds played",
    "no_place": "no map marker or spawn in the WorldZone to enter",
    "event_objective": "a public event objective (CompleteEvent)",
    "event_not_started": "a public event didn't start on arrival",
    "event_not_finished": "a joined public event didn't finish",
    "holdout_not_started": "a holdout didn't start from its beacon",
    "holdout_not_finished": "a holdout didn't end",
    "path_mission_stuck": "a path mission wasn't completed",
    "path_mission_unsupported": "a path mission type the bot doesn't drive",
    "teleport_failed": "a GM teleport was refused",
    "equip_refused": "an equipment move was refused",
    "action_set_refused": "an action set change was refused",
    "oracle_rejected": "the client's parser rejected a server packet",
    "unknown_opcode": "a server packet with an opcode the client doesn't know",
    "server_alert": "the server raised an alert",
    "crash": "the run stopped on an exception",
}


def issue_for(blocker, by_quest):
    quest = blocker.get("quest")
    if isinstance(quest, int) and quest in QUEST_ISSUES:
        return QUEST_ISSUES[quest]
    kind = blocker.get("kind")
    if kind in KIND_ISSUES:
        return KIND_ISSUES[kind]
    if kind == "server_alert" and "zone 51/" in (blocker.get("detail") or ""):
        return 93
    if blocker.get("objective_type") in (11, 13, 35, 36):
        return 92
    if "objective type 28" in (blocker.get("detail") or ""):
        return 96
    # Stuck objectives inherit the issue of another blocker of the same quest.
    if isinstance(quest, int):
        return by_quest.get(quest)
    return None


def git_commit():
    try:
        return subprocess.run(["git", "rev-parse", "--short", "HEAD"], capture_output=True, text=True, check=True).stdout.strip()
    except Exception:
        return None


def convert(run, date, command, commit, segment=None):
    config = run.get("config", {})
    character = run.get("character", {})
    quests = []
    for q in run.get("quests", []):
        events = q.get("events", [])
        at = {e["event"]: e.get("at_s") for e in events}
        state = events[-1]["event"] if events else None
        quests.append({
            "id": q["id"],
            "title": q.get("title"),
            "level": q.get("level"),
            "state": state,
            "accepted_at_s": at.get("accepted"),
            "completed_at_s": at.get("completed"),
            "duration_s": q.get("duration_s"),
        })

    first_pass = {}
    for b in run.get("blockers", []):
        i = issue_for(b, {})
        if i and isinstance(b.get("quest"), int):
            first_pass.setdefault(b["quest"], i)

    blockers = []
    for b in run.get("blockers", []):
        i = issue_for(b, first_pass)
        blockers.append({
            "kind": b.get("kind"),
            "count": b.get("count", 1),
            "quest": b.get("quest"),
            "quest_title": b.get("quest_title"),
            "objective": b.get("objective"),
            "level": b.get("level"),
            "world": b.get("world"),
            "at_s": b.get("at_s"),
            "cause": KIND_CAUSES.get(b.get("kind"), ""),
            "detail": b.get("detail"),
            "issue": i,
        })

    counters = {k: v for k, v in run.get("counters", {}).items()}
    completed = [q for q in quests if q["state"] == "completed"]
    out = {
        "schema": SCHEMA,
        "date": date,
        "commit": commit,
        "class": config.get("class_name"),
        "faction": config.get("faction_name"),
        "race": config.get("race_name") or "human",
        "start_world": (run.get("worlds") or [{}])[0].get("world_id"),
        "mode": config.get("mode"),
        "start": {3: "veteran", 4: "novice"}.get(config.get("start"), config.get("start")),
        "target_level": config.get("target_level"),
        "time_budget_s": config.get("time_budget_s"),
        "oracle": config.get("oracle"),
        "config": {"oracle": config.get("oracle"), "bot_revision": config.get("bot_revision")},
        "runtime_s": run.get("runtime_s"),
        "result": run.get("result"),
        "final_level": character.get("level"),
        "deaths": character.get("deaths"),
        "quests_completed": len(completed),
        "quests_attempted": len([q for q in quests if q["accepted_at_s"] is not None or q["state"] == "completed"]),
        "levels": run.get("levels", []),
        "worlds": run.get("worlds", []),
        "quests": quests,
        "blockers": blockers,
        "counters": counters,
        "damage": run.get("damage", []),
        "fights": run.get("fights", []),
        "notes": run.get("notes", []),
        "command": command,
    }
    if segment:
        # Only a segment report has the key, so every other report is the file it always was.
        out["segment"] = {
            "from": segment[0], "to": segment[1], "start": "gm-levelled",
            "note": f"A segment of a lane: the character was created at level {segment[0]} by a test command and "
                    f"placed at the start point, and was levelled to level {segment[1]}. The levels before it were not played in this run.",
        }
    return out


def parse_segment(text):
    a, _, b = text.partition("-")
    if not (a.isdigit() and b.isdigit() and int(a) < int(b)):
        raise SystemExit(f"bad --segment {text!r} (use FROM-TO, e.g. 6-9)")
    return int(a), int(b)


def fmt(v):
    return "" if v is None else str(v)


def markdown(r):
    lines = []
    race = r.get("race")
    who = f"{r['faction']}" + (f", {race}" if race and race != "human" else "")
    lines.append(f"# Day one: {r['class']} ({who}), {r['mode']} mode, {r['date']}")
    lines.append("")
    lines.append(
        "A headless client created a new character through the real protocol and played it from its "
        "starting zone towards level " + fmt(r["target_level"]) + ": quests, combat with the class's abilities, "
        "loot, equipment, public events and path missions. Every server packet was checked by the game client's "
        "own message parser. Synthetic data from a test run; see `docs/research/2026-10-11-day-one.md` for the method."
    )
    lines.append("")
    lines.append("| | |")
    lines.append("|---|---|")
    lines.append(f"| Commit | `{fmt(r['commit'])}` |")
    lines.append(f"| Race | {fmt(r.get('race') or 'human')} |")
    lines.append(f"| Start | {fmt(r['start'])} |")
    if r.get("segment"):
        seg = r["segment"]
        lines.append(f"| Segment | levels {seg['from']} to {seg['to']}: {seg['note']} |")
    lines.append(f"| Result | {fmt(r['result'])}, level {fmt(r['final_level'])} of {fmt(r['target_level'])} |")
    lines.append(f"| Runtime | {fmt(r['runtime_s'])} s (budget {fmt(r['time_budget_s'])} s) |")
    lines.append(f"| Quests | {r['quests_completed']} completed of {r['quests_attempted']} attempted |")
    lines.append(f"| Deaths | {fmt(r['deaths'])} |")
    lines.append("")
    lines.append("## Reproduce")
    lines.append("")
    lines.append("```bash")
    lines.append(r["command"])
    lines.append("```")
    lines.append("")
    lines.append("## Levels over time")
    lines.append("")
    lines.append("| Level | At (s) |")
    lines.append("|---|---|")
    for l in r["levels"]:
        lines.append(f"| {l['level']} | {l['at_s']} |")
    lines.append("")
    lines.append("## Quests")
    lines.append("")
    lines.append("| Quest | Title | Level | State | Accepted (s) | Completed (s) | Took (s) |")
    lines.append("|---|---|---|---|---|---|---|")
    for q in sorted(r["quests"], key=lambda q: (q["accepted_at_s"] is None, q["accepted_at_s"] or 0)):
        lines.append(f"| {q['id']} | {fmt(q['title'])} | {fmt(q['level'])} | {fmt(q['state'])} | {fmt(q['accepted_at_s'])} | {fmt(q['completed_at_s'])} | {fmt(q['duration_s'])} |")
    lines.append("")
    lines.append("## Blockers")
    lines.append("")
    lines.append("| Kind | Times | Quest | Cause | Detail | Issue |")
    lines.append("|---|---|---|---|---|---|")
    for b in r["blockers"]:
        quest = f"{b['quest']} {fmt(b['quest_title'])}" if b["quest"] else ""
        issue = f"[#{b['issue']}]({REPO_ISSUES}{b['issue']})" if b["issue"] else ""
        detail = (b["detail"] or "").replace("|", "/").replace("\n", " ")[:300]
        lines.append(f"| {b['kind']} | {b['count']} | {quest} | {b['cause']} | {detail} | {issue} |")
    lines.append("")
    lines.append("## Counters")
    lines.append("")
    for k, v in sorted(r["counters"].items()):
        lines.append(f"- {k}: {v}")
    lines.append("")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("runs", nargs="+")
    ap.add_argument("--out", default="docs/community/test-reports")
    ap.add_argument("--date", default=datetime.date.today().isoformat())
    ap.add_argument("--command", default=None)
    ap.add_argument("--label", default="", help="a suffix for the file names (e.g. 90min), so a second run of the same class and mode on one day keeps both")
    ap.add_argument("--commit", default=None, help="the commit the run ran on (default: HEAD)")
    ap.add_argument("--segment", default=None, metavar="FROM-TO", help="the run is a segment of a lane, levelled from level FROM to level TO")
    args = ap.parse_args()
    segment = parse_segment(args.segment) if args.segment else None
    os.makedirs(args.out, exist_ok=True)
    commit = args.commit or git_commit()
    history_path = os.path.join(args.out, "day-one-history.json")
    history = {"schema": HISTORY_SCHEMA, "runs": []}
    if os.path.exists(history_path):
        history = json.load(open(history_path))

    for path in args.runs:
        run = json.load(open(path))
        config = run.get("config", {})
        command = args.command or (
            f"cd apps/bezgelor_world && DAY_ONE_CLASSES={config.get('class_name')} DAY_ONE_MODES={config.get('mode')} "
            + (f"DAY_ONE_FACTION={config['faction_name'].lower()} DAY_ONE_RACE={config['race_name']} " if config.get("faction_name") == "Dominion" or config.get("race_name", "human") != "human" else "") +
            f"DAY_ONE_TIME_BUDGET={config.get('time_budget_s')} LIMIT_HEAVY=1 ../../scripts/limited.sh "
            "mix test test/e2e/day_one_test.exs --include day_one"
        )
        r = convert(run, args.date, command, commit, segment)
        base = os.path.join(args.out, f"day-one-{r['class']}-{r['mode']}-{args.date}" + (f"-{args.label}" if args.label else ""))
        json.dump(r, open(base + ".json", "w"), indent=2, ensure_ascii=False)
        open(base + ".md", "w").write(markdown(r))
        summary = {k: r[k] for k in ("date", "commit", "class", "faction", "race", "mode", "start", "target_level", "time_budget_s",
                                     "runtime_s", "result", "final_level", "deaths", "quests_completed", "quests_attempted")}
        if r.get("segment"):
            summary["segment"] = {"from": r["segment"]["from"], "to": r["segment"]["to"]}
        summary["blockers"] = len(r["blockers"])
        summary["issues"] = sorted({b["issue"] for b in r["blockers"] if b["issue"]})
        summary["report"] = os.path.basename(base) + ".json"
        key = (summary["date"], summary["class"], summary["mode"], summary["commit"], summary["time_budget_s"], summary["faction"], summary.get("race"), str(summary.get("segment")))
        history["runs"] = [
            h for h in history["runs"] if (h["date"], h["class"], h["mode"], h["commit"], h.get("time_budget_s"), h.get("faction"), h.get("race"), str(h.get("segment"))) != key
        ] + [summary]
        print(base + ".json", base + ".md")

    json.dump(history, open(history_path, "w"), indent=2, ensure_ascii=False)
    print(history_path)

    # The levelling pages are built from the reports, so every published run updates them.
    subprocess.run([sys.executable, "-I", os.path.join(os.path.dirname(os.path.abspath(__file__)), "levelling_pages.py")], check=True)


if __name__ == "__main__":
    sys.exit(main())
