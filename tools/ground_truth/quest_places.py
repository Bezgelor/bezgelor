#!/usr/bin/env python3
"""
Where the Jabbithole archive saw the units of the quests no capture has enough of (writes
apps/bezgelor_data/priv/data/jabbithole_quest_places.json).

Usage:
    python3 tools/ground_truth/quest_places.py DATACUBE_DIR [--index ClientData.index] [--world N] [--check]

DATACUBE_DIR holds creatures.json.gz and quests.json.gz of Datacube (https://datacube.nexus), the public copy of
Jabbithole's data: each creature with the quests it belongs to and the places its users saw it, in whole metres of
x and z with the fraction cut off, without a height. --world N does that world only and keeps the others as the
file has them (one world takes up to 1.6 GB). Needs NumPy and your own client (tools/placement_check/README.md).

The height comes from the client's own surfaces in that square metre (its collision geometry, tools/placement_check).
A sample of the captured quest objects of worlds 22 and 51 says how far that goes: of 320 with one level to stand on under
them 196 stand within 0.7 m of it, 62 of the others fly or hang in trees, the rest are on walls, machines or props of the
map; of 155 with several levels 34 stand on the lowest.
So a place counts when its square metre has one level, and is left out when it has several, unless
  * a recording shows which (LEVELS), or
  * the place lies inside the radius of a marker of a step that names the unit, one level lies within MARKER_NEAR of the
    marker's own height and no other within MARKER_CLEAR of it (both ours): that level. Without it the burrow and the crates
    in the middle of a marked area of 5960 and 6708 were left out for a floor 31 m lower.
A place in the middle of no surface is left out too. Two places of a unit that stands still less than SAME_PLACE apart
across the ground are one, the lower: neighbouring square metres of one unit (a bomb place of 5357 was counted a second time
on the roof of a generator). Both stay when a recording shows two (LEVELS: the jars on the shed of 6198 and under it).

QUEST_UNITS lists the units: those `tools/designed_spawns/generate.py` stood on a ring round the objective's marker
(its "top-up to count") which the archive has places for, with every other member of their groups it has places for.
Left out: ICI Surveillance Units (5074), the Field Journal Pages of 8076, the prisoners of 3668 (Scripts.ColdburrowPrisoners
places them, by the archive), the units that stand on props or points of the client's map (4530, 4670, 5261, 7162), the Skeech
of 5960, which 5959 counts too, the Battle Suits of 6161 and 6493 (vehicles a player rides, #2814), and the Golden Jabbits
of 8993 and 9003, whose stations the captures have (STATIONS there).
"""
import argparse
import collections
import gzip
import json
import math
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "apps/bezgelor_data/priv/data/jabbithole_quest_places.json"
STEP = 0.7      # surfaces closer than this are one level
SAMPLES = (0.1, 0.3, 0.5, 0.7, 0.9)
MIN_SAMPLES = 6  # of 25: a smaller surface (an edge, a post) is no level
HEAD = 1.8
MARKER_NEAR = 1.0    # a level this near a marker's height is the marker's
MARKER_CLEAR = 10.0  # when no other level is this near it
SAME_PLACE = 2.0     # two places of a standing unit nearer than this across the ground are one
CELL = 64.0
# Units that stand still: each place the archive has is one unit's. The others walk or drive: a place is where one was
# seen, and says nothing of how many there are.
OBJECTS = {"Simple", "SimpleCollidable", "Collectible"}

# world -> quest -> its creatures (Creature2)
QUEST_UNITS = {
    22: {3160: [9768], 5666: [24666], 6037: [26910, 26911, 26912, 26917, 26932, 26953], 6198: [27499], 6344: [28453],
         6587: [30307], 6708: [30870], 6893: [32560], 6915: [33043], 7756: [59018], 8061: [58826]},
    51: {4621: [16950, 16951], 4757: [20404, 20405], 4762: [17576], 4908: [18481], 5067: [20192],
         5110: [44320], 5315: [20427], 5357: [45043, 45046, 45047], 5386: [22581, 22875, 22877, 23377], 5478: [23568], 5489: [37464],
         5543: [24335], 5832: [26210], 5837: [26429, 26667, 26668], 6979: [52872], 7002: [33127, 33255], 7003: [33159],
         7005: [33119], 8986: [51673], 9257: [56678, 56679, 56680]},
    990: {6297: [45535, 45537], 6308: [46004]},
    1061: {7167: [35238], 7422: [37589], 7668: [38715, 38720, 38722], 7671: [39370], 8058: [40241, 40242, 40243, 40244],
           8132: [43123],
           8996: [52832, 52836, 53001], 9001: [54222, 54328], 9005: [54338, 54339, 54340], 9014: [52589],
           9149: [60077], 9161: [53879]},
    1387: {5859: [25986, 25988, 28883, 50920], 5960: [26640]},
    1421: {6155: [27398], 7869: [40040], 7881: [40049], 8001: [39961], 8008: [43880]},
    2979: {9956: [70221]},
}

# quest -> (x, z) of the archive -> the height, near which the level is taken, where a recording of the live game shows it.
LEVELS = {
    # A Farmer's Secret... (6198): youtube.com/watch?v=782m0q1wDZ4, 28:36 to 34:00. The jars stand on what is there: on the
    # hay bale by the barn and on the crates beside it, under a shed and on its roof, on a rock's ledge.
    6198: {
        (-1711, -842): -916.3, (-1712, -846): -918.6,   # hay bale, crates (33:43, 33:49)
        (-1698, -914): -919.5,                          # the ledge of the standing rock (30:36)
        (-1652, -872): -908.9,                          # the plank walk on the bales, as the place at its other end
        (-1706, -827): -920.2,                          # the ground at the scaffold's foot, not its platform 16 m up
        (-1716, -895): -922.0, (-1717, -895): -918.2,   # on the crate under the shed, on the shed's roof (31:25, 31:37)
        (-1636, -862): -916.5, (-1648, -809): -918.3, (-1663, -876): -917.6,  # hay
        (-1672, -825): -918.2, (-1682, -836): -918.0, (-1683, -834): -918.2, (-1684, -819): -918.2, (-1685, -812): -918.2,  # barn
        (-1690, -834): -917.9, (-1692, -818): -918.2, (-1683, -841): -920.2, (-1683, -810): -920.5, (-1686, -838): -914.9,
    },
}


def names(data_dir):
    texts = json.load(open(os.path.join(data_dir, "texts.json")))
    texts = texts.get("texts", texts)
    out = {}
    for f in sorted(Path(data_dir).glob("creatures_part*.json")):
        d = json.load(open(f))
        for r in d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list)):
            out[r["ID"]] = texts.get(str(r.get("localizedTextIdName") or 0), "").strip().lower()
    return out


def sightings(archive, name_of, world, quest, cid):
    """The archive's creatures of the unit's name that belong to the quest in that world: their ids, whether they are
    objects, and the places."""
    creatures, game_id = archive
    ids, places, kinds = [], set(), set()
    for c in creatures.get(name_of.get(cid) or None, ()):
        if c.get("worldid") == world and quest in {game_id.get(t["id"]) for t in c.get("questTarget", ())}:
            ids.append(c["id"])
            kinds.add(c.get("creature_type"))
            places |= {tuple(p) for p in c.get("locations", ())}
    return sorted(ids), bool(kinds) and kinds <= OBJECTS, sorted(places)


def levels(patch, x, z):
    """[(height, nearest sample to the middle)] of the levels to stand on in the square metre from (x, z) outwards."""
    found = []
    for fx in SAMPLES:
        for fz in SAMPLES:
            k, h = patch.column(x + math.copysign(fx, x), z + math.copysign(fz, z))
            for t in range(len(k)):
                y = float(h[t])
                if (patch.up[k[t]] and patch.tread[k[t]] and patch.headroom(h, y) >= HEAD
                        and not any(patch.inside(k, h, y + up) for up in (0.02, 0.05, 0.1, 0.2))):
                    found.append((y, fx, fz))
    groups = []
    for y, fx, fz in sorted(found):
        if groups and y - groups[-1][-1][0] < STEP:
            groups[-1].append((y, fx, fz))
        else:
            groups.append([(y, fx, fz)])
    out = []
    for g in groups:
        if len({(fx, fz) for _, fx, fz in g}) >= MIN_SAMPLES:
            y, fx, fz = min(g, key=lambda s: (math.hypot(s[1] - 0.5, s[2] - 0.5), -s[0]))
            out.append([round(x + math.copysign(fx, x), 1), round(y, 2), round(z + math.copysign(fz, z), 1)])
    return out


def step_markers(data_dir):
    """(quest, creature) -> [(x, y, z, radius, world)]: the map markers of the quest's steps that name the creature, alone or in
    a TargetGroup."""
    def rows(name):
        d = json.load(open(os.path.join(data_dir, name)))
        return {r["ID"]: r for r in (d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list)))}

    objectives, groups, locations = rows("quest_objectives.json"), rows("TargetGroup.json"), rows("world_locations.json")

    def members(gid, seen=()):
        g = groups.get(gid)
        if not g or gid in seen:
            return set()
        ids = {g.get(f"data{i}") for i in range(7)} - {0, None}
        return ids if g["type"] == 1 else set().union(*(members(i, seen + (gid,)) for i in ids)) if g["type"] in (10, 11) else set()

    out = collections.defaultdict(list)
    for q in rows("quests.json").values():
        for k, v in q.items():
            o = objectives.get(v) if k.startswith("objective") else None
            if not o:
                continue
            marks = [locations[o[m]] for m in (f"worldLocationsIdIndicator0{i}" for i in range(4)) if o.get(m) in locations]
            named = {o.get("data")} | members(o.get("data", 0)) | members(o.get("targetGroupIdRewardPane", 0))
            for cid in named if marks else ():
                out[(q["ID"], cid)] += [(m["position0"], m["position1"], m["position2"], m["radius"], m["worldId"]) for m in marks]
    return out


def settled(found, place, marks):
    """The one level of `found` a unit seen at `place` stood on, or None."""
    if len(found) == 1:
        return found[0]
    for x, y, z, radius, _ in marks:
        if math.hypot(place[0] - x, place[1] - z) <= radius:
            near = [lv for lv in found if abs(lv[1] - y) <= MARKER_CLEAR]
            if len(near) == 1 and abs(near[0][1] - y) <= MARKER_NEAR:
                return near[0]
    return None


def one_each(places):
    """`places` [(place, shown by a recording)] of a unit that stands still, without the higher of two that are one."""
    out = []
    for p, shown in sorted(places, key=lambda e: e[0][1]):
        if all(math.hypot(p[0] - q[0], p[2] - q[2]) >= SAME_PLACE or (shown and also) for q, also in out):
            out.append((p, shown))
    return sorted(p for p, _ in out)


def measure(index, world, near):
    """{(x, z): levels} for the places of one world; `near`: place -> a height near it (the quest's marker)."""
    sys.path.insert(0, str(ROOT / "tools/placement_check"))
    from geometry import R as REACH, Geometry, Patch
    cells, out = collections.defaultdict(list), {}
    for p in near:
        cells[(math.floor(p[0] / CELL), math.floor(p[1] / CELL))].append(p)
    with Geometry(index) as geo:
        for (cx, cz), places in sorted(cells.items()):
            ys = [near[p] for p in places]
            scene, sources, bad = geo.scene(world, [cx * CELL - REACH, min(ys) - 150, cz * CELL - REACH],
                                            [(cx + 1) * CELL + REACH, max(ys) + 150, (cz + 1) * CELL + REACH], [])
            for x, z in places:
                if any(b.near(x, z) for b in bad):
                    out[(x, z)] = []
                    continue
                # wide enough for the whole prop a point may be inside of
                box = ((scene.low[:, 0] <= x + REACH) & (scene.high[:, 0] >= x - REACH)
                       & (scene.low[:, 2] <= z + REACH) & (scene.high[:, 2] >= z - REACH))
                out[(x, z)] = levels(Patch(scene.faces[box], scene.ids[box], sources), x, z)
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("datacube")
    ap.add_argument("--index", default=os.environ.get("WILDSTAR_CLIENT_INDEX"))
    ap.add_argument("--data-dir", default=os.environ.get("BEZGELOR_DATA_DIR",
                    os.path.expanduser("~/.local/share/bezgelor/data")))
    ap.add_argument("--world", type=int, action="append")
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    if not a.index:
        ap.error("--index (or WILDSTAR_CLIENT_INDEX) is needed")
    read = lambda n: json.load(gzip.open(os.path.join(a.datacube, n)))  # noqa: E731
    creatures = collections.defaultdict(list)
    for c in read("creatures.json.gz").values():
        creatures[c.get("n", "").strip().lower()].append(c)
    archive = creatures, {int(k): q.get("game_id") for k, q in read("quests.json.gz").items()}
    name_of = names(a.data_dir)

    designed = json.load(open(ROOT / "apps/bezgelor_data/priv/data/designed_spawns.json"))["spawns"]
    height = {}
    for s in designed:
        height.setdefault((s["world_id"], s["quest_id"]), s["position"][1])
    kept = json.load(open(OUT))["units"] if OUT.exists() else []
    units = [u for u in kept if a.world and u["world_id"] not in a.world]
    marks = step_markers(a.data_dir)
    wrong = []
    for world in sorted(a.world or QUEST_UNITS):
        seen = {(q, cid): sightings(archive, name_of, world, q, cid) for q, ids in QUEST_UNITS[world].items() for cid in ids}
        near = {p: height.get((world, q), -900.0) for (q, _), (_, _, places) in seen.items() for p in places}
        found = measure(a.index, world, near)
        for (q, cid), (ids, still, places) in sorted(seen.items()):
            good = []
            for p in places:
                lv, shown = found[p], LEVELS.get(q, {}).get(p)
                if shown is not None:
                    lv = sorted(lv, key=lambda s: abs(s[1] - shown))[:1]
                    if not lv or abs(lv[0][1] - shown) > STEP:
                        wrong.append(f"LEVELS: quest {q} has no level near {shown} at {p}: {[s[1] for s in found[p]]}")
                        continue
                level = lv[0] if shown is not None else settled(lv, p, [m for m in marks[(q, cid)] if m[4] == world])
                if level:
                    good.append((level, shown is not None))
            good = one_each(good) if still else sorted(p for p, _ in good)
            units.append({"world_id": world, "quest_id": q, "creature_id": cid, "datacube_creatures": ids,
                          "stands_still": still, "sightings": len(places), "places": good})
            print(world, q, cid, name_of.get(cid), len(places), "places,", len(good), "settled", flush=True)
    if wrong:
        sys.exit("\n".join(wrong))
    units.sort(key=lambda u: (u["world_id"], u["quest_id"], u["creature_id"]))
    doc = {
        "_comment": ("Where the Jabbithole archive (its public copy, https://datacube.nexus) saw the units of quests no capture "
                     "has enough of, on the client's own surface there; `sightings` counts the archive's places, `places` "
                     "those where it is settled which level the unit stood on. Written by tools/ground_truth/quest_places.py, read by "
                     "tools/designed_spawns/generate.py. Do not edit."),
        "provenance": "reference",
        "units": units,
    }
    # a place, and the list of the archive's ids, on one line each
    text = re.sub(r"\[\s+(-?[\d.]+(?:,\s+-?[\d.]+)*)\s+\]", lambda m: "[" + re.sub(r"\s+", " ", m.group(1)) + "]",
                  json.dumps(doc, indent=1)) + "\n"
    if a.check:
        if not OUT.exists() or OUT.read_text() != text:
            sys.exit(f"{OUT} is stale: run tools/ground_truth/quest_places.py")
        print(f"{OUT} is current")
        return
    OUT.write_text(text)


if __name__ == "__main__":
    main()
