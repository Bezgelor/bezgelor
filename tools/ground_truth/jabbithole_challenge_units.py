#!/usr/bin/env python3
"""
Where Jabbithole's contributors saw the challenge objects the captures lack (writes
apps/bezgelor_data/priv/data/jabbithole_challenge_units.json).

Usage:
    python3 -I tools/ground_truth/jabbithole_challenge_units.py JABBITHOLE_SQL [--check]

JABBITHOLE_SQL is the PostgreSQL dump of Jabbithole's database (the "data reloaded" users' copy,
jabbithole-data-reloaded-users-free.sql, about 650 MB). Its creatures and coordinates tables are read;
the client tables (Challenge, TargetGroup, WorldLocation2, Creature2, names) come from BEZGELOR_DATA_DIR,
the captured and designed spawns from apps/bezgelor_data/priv/data.

A challenge's reward pane (Challenge.targetGroupIdRewardPane) lists the units it counts: the roses of
Picking the Desert Rose, the shinies of Tunnel Vision, the pearls of Shiny Pearls. Several of these objects
were never captured, so the challenge could not be done. Each object stands in one place (it is used, and
comes back there), so here every place Jabbithole's users saw one is a spawn, unlike the median that
jabbithole_positions.py takes for a quest NPC.

A sighting is written as a unit of a challenge when:

  * the challenge's indicator (worldLocation2IdIndicator) lies in a world the server spawns
    (designed_spawns.json `worlds`);
  * the unit is one of its reward pane's units and is an object to use: it has an activation spell
    (spell4IdActivate00) and no combat difficulty (creature2DifficultyId 0). Creatures that walk are left out:
    where they were seen is not where they stand. For a Combat (0) challenge none of whose target's
    creatures (Challenge.target, a TargetGroup of creatures) the world spawns, a unit of that target
    instead, fought where it was seen: the Grublings of Grubling Gluttony (111), the Primal Essences of
    Up in the Air (1010). Not a challenge the client marks "[Deprecate]", nor one in `NOT_STANDING`;
  * a Jabbithole creature of its name (English LocalizedText) was seen in that world, within `RADIUS`
    units of the indicator. A name several pane units share (Radiant Contraband's and Don't Drink and Fly's
    beer cans) gives each sighting to the challenge whose indicator is nearest, and to the first such
    unit of its pane;
  * the world has no captured or designed spawn of that unit (one the server makes);
  * no other sighting written for the unit lies within `SAME` units (the coordinates are rounded to the
    unit: one object seen twice).

`tools/designed_spawns/generate.py` places each one (provenance reference).
"""
import argparse
import collections
import glob
import json
import math
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "apps/bezgelor_data/priv/data"
OUT = DATA / "jabbithole_challenge_units.json"
TABLES = ("creatures", "coordinates")
RADIUS = 300.0
COMBAT = 0
# Combat challenges whose creatures were seen but do not stand in the world: Incorruptible (657) has its
# players "fight off the Bio-Phage Illusions while affected by the Bio-Phage"; the illusions come with
# that effect, which Jabbithole's users had when they saw them.
NOT_STANDING = {657}
SAME = 2.0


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


def rows(path):
    d = json.load(open(path))
    return d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list))


def client(data_dir):
    texts = json.load(open(os.path.join(data_dir, "texts.json")))
    texts = texts.get("texts", texts)
    creatures = {}
    for f in sorted(glob.glob(os.path.join(data_dir, "creatures_part*.json"))):
        for r in rows(f):
            creatures[r["ID"]] = r
    # "Tunnelweb Shinies{p:Tunnelweb Shinies}": the client's plural form follows the name
    names = {cid: re.sub(r"\{p:[^}]*\}", "", texts.get(str(r.get("localizedTextIdName") or 0), "")).strip().lower()
             for cid, r in creatures.items()}
    groups = {r["ID"]: r for r in rows(os.path.join(data_dir, "TargetGroup.json"))}
    locations = {r["ID"]: r for r in rows(os.path.join(data_dir, "world_locations.json"))}
    challenges = rows(os.path.join(data_dir, "challenges.json"))
    for c in challenges:
        c["name"] = texts.get(str(c.get("localizedTextIdName") or 0), "") or ""
    return creatures, names, groups, locations, challenges


def build(dump, data_dir):
    creatures, names, groups, locations, challenges = client(data_dir)
    designed = json.load(open(DATA / "designed_spawns.json"))
    worlds = set(designed["worlds"])
    spawned = collections.defaultdict(set)
    # the captured spawns counted here: the creatures and the object kinds 8, 12, 19, 14 and 5. The server also places
    # some doors and Platform units; tools/designed_spawns/generate.py counts the Platform units with a pad record.
    for zone in json.load(open(DATA / "creature_spawns.json"))["zone_spawns"]:
        for kind in ("creature_spawns", "object_spawns", "resource_spawns"):
            for s in zone.get(kind, []):
                if kind == "creature_spawns" or s.get("entity_type") in (8, 12, 19, 14, 5):
                    spawned[zone["world_id"]].add(s["creature_id"])
    for s in designed["spawns"]:
        if "unit challenge" not in s["basis"]:  # not one generate.py placed from this file
            spawned[s["world_id"]].add(s["creature_id"])

    # (world, name) -> [(challenge, indicator, unit)]: the pane units of each name
    wanted = collections.defaultdict(list)
    for c in sorted(challenges, key=lambda c: c["ID"]):
        combat = c.get("challengeTypeEnum") == COMBAT
        pane = groups.get((c.get("target") if combat else c.get("targetGroupIdRewardPane")) or 0)
        loc = locations.get(c.get("worldLocation2IdIndicator") or 0)
        if not pane or pane.get("type") != 1 or not loc or loc["worldId"] not in worlds:
            continue
        world = loc["worldId"]
        indicator = (loc["position0"], loc["position1"], loc["position2"])
        members = [pane.get(f"data{i}") for i in range(8) if pane.get(f"data{i}")]
        if combat and (c["ID"] in NOT_STANDING or any(u in spawned[world] for u in members)
                       or c["name"].startswith("[Deprecate")):
            continue
        for i in range(8):
            unit = pane.get(f"data{i}") or 0
            row = creatures.get(unit)
            if not row or not names.get(unit):
                continue
            if not combat and (not row.get("spell4IdActivate00") or row.get("creature2DifficultyId", 0) != 0):
                continue
            if all(u != unit or ch != c["ID"] for ch, _, u in wanted[(world, names[unit])]):
                wanted[(world, names[unit])].append((c["ID"], indicator, unit))
    # A name with no unit left to place gives nothing; one with a spawned unit still takes the sightings
    # nearest that unit's challenge (Radiant Contraband's beer cans stand; Don't Drink and Fly's do not).
    wanted = {k: v for k, v in wanted.items() if any(u not in spawned[k[0]] for _, _, u in v)}

    seen = collections.defaultdict(list)
    for r in dump["coordinates"]:
        seen[r["location_id"]].append((float(r["x"]), float(r["y"]), float(r["z"])))

    found = collections.defaultdict(lambda: ([], set()))  # (world, unit, challenge) -> points, sources
    for jc in sorted(dump["creatures"], key=lambda r: int(r["id"])):
        if not jc.get("worldid", "").isdigit() or jc["id"] not in seen:
            continue
        candidates = wanted.get((int(jc["worldid"]), jc["name"].strip().lower()))
        if not candidates:
            continue
        for p in seen[jc["id"]]:
            ch, indicator, unit = min(candidates, key=lambda t: (math.dist(p, t[1]), t[0]))
            if math.dist(p, indicator) > RADIUS or unit in spawned[int(jc["worldid"])]:
                continue
            points, sources = found[(int(jc["worldid"]), unit, ch)]
            if any(math.dist(p, q) <= SAME for q in points):
                continue
            points.append(p)
            sources.add(int(jc["id"]))
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump")
    ap.add_argument("--data-dir", default=os.environ.get("BEZGELOR_DATA_DIR",
                    os.path.expanduser("~/.local/share/bezgelor/data")))
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    found = build(read_dump(a.dump), a.data_dir)
    combat_ids = {c["ID"] for c in client(a.data_dir)[4] if c.get("challengeTypeEnum") == COMBAT}

    entries = []
    for (world, unit, ch), (points, sources) in sorted(found.items()):
        entries.append({"challenge_id": ch, "creature_id": unit, "world_id": world,
                        "role": "kill" if ch in combat_ids else "activate",
                        "positions": sorted([round(v, 1) for v in p] for p in points),
                        "jabbithole_creatures": sorted(sources)})
    doc = {
        "_comment": ("Where Jabbithole's users saw the challenge objects (reward pane units) the captures lack, by "
                     "challenge, Creature2 id and world; written by tools/ground_truth/jabbithole_challenge_units.py "
                     "from Jabbithole's database (its users' copy), read by tools/designed_spawns/generate.py. Do not edit."),
        "provenance": "reference",
        "radius": RADIUS,
        "units": entries,
    }
    text = json.dumps(doc, indent=1) + "\n"
    if a.check:
        if not OUT.exists() or OUT.read_text() != text:
            sys.exit(f"{OUT} is stale: run tools/ground_truth/jabbithole_challenge_units.py")
        print(f"{OUT} is current")
        return
    OUT.write_text(text)
    print(f"wrote {OUT}: {len(entries)} units, {sum(len(e['positions']) for e in entries)} positions")


if __name__ == "__main__":
    main()
