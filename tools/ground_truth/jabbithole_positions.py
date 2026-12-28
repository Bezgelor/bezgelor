#!/usr/bin/env python3
"""
Where Jabbithole's contributors saw the quest creatures the captures lack (writes
apps/bezgelor_data/priv/data/jabbithole_positions.json).

Usage:
    python3 -I tools/ground_truth/jabbithole_positions.py JABBITHOLE_SQL [--check]

JABBITHOLE_SQL is the PostgreSQL dump of Jabbithole's database (the "data reloaded" users' copy,
jabbithole-data-reloaded-users-free.sql, about 650 MB). Its creatures, quests, quest_starter_creatures,
quest_finisher_creatures, quest_creatures and coordinates tables are read; the client tables (creature names)
come from BEZGELOR_DATA_DIR, the captured spawns and the spawned worlds from apps/bezgelor_data/priv/data.

Jabbithole's coordinates are where its users' addon saw a creature, in the game's own axes (x, y up, z),
rounded to the unit. Checked against the captures: for creatures both have in one world (16,362 sightings
of 7,655 creatures), half the sightings lie within 5.6 units of a captured spawn of the creature and a quarter
within 1.1 (the rounding); creatures that walk, or that stand in several places in turn, spread further.

A creature is written for a quest and a world when:

  * the captures have no spawn of it in that world, and the world is one the server spawns
    (designed_spawns.json `worlds`);
  * a Jabbithole creature of its name (English LocalizedText) in that world is linked to the quest
    (it starts it, finishes it or is one of its objective creatures), or its name is the only Creature2
    row of that name;
  * its sightings in that world agree: all within `SPREAD` units of their median. The position is that
    median (each axis). Creatures seen in several places (a walker, an NPC that moves on) are left out.

`tools/designed_spawns/generate.py` can place a creature it would otherwise list as unplaced at its
position here, for that quest (provenance reference); the units in SCRIPT_SPAWNED it
leaves to the map script that spawns them.
"""
import argparse
import collections
import glob
import json
import math
import os
import re
import statistics
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "apps/bezgelor_data/priv/data"
OUT = DATA / "jabbithole_positions.json"
TABLES = ("creatures", "quests", "quest_starter_creatures", "quest_finisher_creatures", "quest_creatures",
          "coordinates")
SPREAD = 25.0


def read_dump(path):
    out = {t: [] for t in TABLES}
    table, cols = None, None
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if table is None:
                m = re.match(r"COPY (\w+) \((.*)\) FROM stdin;", line)
                if m and m.group(1) in out:
                    table, cols = m.group(1), [c.strip() for c in m.group(2).split(",")]
                continue
            if line.startswith("\\."):
                table = None
                continue
            row = dict(zip(cols, line.rstrip("\n").split("\t")))
            if table != "coordinates" or row.get("location_type") == "Creature":
                out[table].append(row)
    return out


def creature_names(data_dir):
    texts = json.load(open(os.path.join(data_dir, "texts.json")))
    texts = texts.get("texts", texts)
    by_name = collections.defaultdict(set)
    for f in sorted(glob.glob(os.path.join(data_dir, "creatures_part*.json"))):
        d = json.load(open(f))
        rows = d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list))
        for r in rows:
            name = texts.get(str(r.get("localizedTextIdName") or 0), "").strip()
            if name:
                by_name[name.lower()].add(r["ID"])
    return by_name


def build(dump, data_dir):
    by_name = creature_names(data_dir)
    worlds = set(json.load(open(DATA / "designed_spawns.json"))["worlds"])
    captured = collections.defaultdict(set)
    for zone in json.load(open(DATA / "creature_spawns.json"))["zone_spawns"]:
        for s in zone["creature_spawns"]:
            captured[zone["world_id"]].add(s["creature_id"])

    quest = {q["id"]: int(q["game_id"]) for q in dump["quests"] if q.get("game_id", "").isdigit()}
    linked = collections.defaultdict(set)
    for t in ("quest_starter_creatures", "quest_finisher_creatures", "quest_creatures"):
        for r in dump[t]:
            if r.get("enabled", "t") == "t" and r.get("quest_id") in quest:
                linked[r["creature_id"]].add(quest[r["quest_id"]])
    seen = collections.defaultdict(list)
    for r in dump["coordinates"]:
        seen[r["location_id"]].append((float(r["x"]), float(r["y"]), float(r["z"])))

    # (Creature2 id, quest, world) -> sightings, and the Jabbithole creatures they come from
    found = collections.defaultdict(lambda: ([], set()))
    for c in dump["creatures"]:
        if not c.get("worldid", "").isdigit() or c["id"] not in seen:
            continue
        world = int(c["worldid"])
        ids = by_name.get(c["name"].strip().lower(), set())
        if world not in worlds or not ids:
            continue
        for qid in sorted(linked.get(c["id"], ())):
            for cid in ids:
                if cid in captured[world] or (len(ids) > 1 and not quest_names(cid, qid)):
                    continue
                points, sources = found[(cid, qid, world)]
                points += seen[c["id"]]
                sources.add(int(c["id"]))
    return found


# A Creature2 row of a shared name is taken for a quest only when the client ties that row to it.
QUEST_IDS = {}


def quest_names(cid, qid):
    return qid in QUEST_IDS.get(cid, ())


def load_quest_ties(data_dir):
    """Creature2 id -> the quests its row names (questIdGiven, questIdReceive) and the quests whose
    objectives name it (QuestObjective data, for the objective types that name a creature)."""
    ties = collections.defaultdict(set)
    for f in sorted(glob.glob(os.path.join(data_dir, "creatures_part*.json"))):
        d = json.load(open(f))
        rows = d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list))
        for r in rows:
            for k, v in r.items():
                if (k.startswith("questIdGiven") or k.startswith("questIdReceive")) and v:
                    ties[r["ID"]].add(v)
    objectives = json.load(open(os.path.join(data_dir, "quest_objectives.json")))
    objectives = objectives if isinstance(objectives, list) else next(v for v in objectives.values() if isinstance(v, list))
    quests = json.load(open(os.path.join(data_dir, "quests.json")))
    quests = quests if isinstance(quests, list) else next(v for v in quests.values() if isinstance(v, list))
    by_objective = collections.defaultdict(set)
    for q in quests:
        for k, v in q.items():
            if k.startswith("objective") and v:
                by_objective[v].add(q["ID"])
    for o in objectives:
        for qid in by_objective.get(o["ID"], ()):
            ties[o.get("data", 0)].add(qid)
    return ties


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump")
    ap.add_argument("--data-dir", default=os.environ.get("BEZGELOR_DATA_DIR",
                    os.path.expanduser("~/.local/share/bezgelor/data")))
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    QUEST_IDS.update(load_quest_ties(a.data_dir))
    found = build(read_dump(a.dump), a.data_dir)

    entries, spread_out = [], 0
    for (cid, qid, world), (points, sources) in sorted(found.items()):
        median = tuple(statistics.median(p[i] for p in points) for i in range(3))
        if max(math.dist(p, median) for p in points) > SPREAD:
            spread_out += 1
            continue
        entries.append({"creature_id": cid, "quest_id": qid, "world_id": world,
                        "position": [round(v, 1) for v in median], "sightings": len(points),
                        "jabbithole_creatures": sorted(sources)})
    doc = {
        "_comment": ("Where Jabbithole's users saw quest creatures the captures lack, by Creature2 id, quest and world; "
                     "written by tools/ground_truth/jabbithole_positions.py from Jabbithole's database (its users' "
                     "copy), read by tools/designed_spawns/generate.py. Do not edit."),
        "provenance": "reference",
        "spread": SPREAD,
        "positions": entries,
    }
    text = json.dumps(doc, indent=1) + "\n"
    if a.check:
        if not OUT.exists() or OUT.read_text() != text:
            sys.exit(f"{OUT} is stale: run tools/ground_truth/jabbithole_positions.py")
        print(f"{OUT} is current")
        return
    OUT.write_text(text)
    print(f"wrote {OUT}: {len(entries)} positions; {spread_out} left out (sightings more than {SPREAD:.0f} units apart)")


if __name__ == "__main__":
    main()
