#!/usr/bin/env python3
"""Spawns of the worlds NexusForever never captured, from the Jabbithole archive's retail sightings.

NexusForever's WorldDatabase has no capture of Farside (world 1421) or of Star-Comm
Basin (world 2979), so those zones had no creatures. The Jabbithole addon (2014 to 2016) logged where its
users saw each creature: the archive's `coordinates` table keeps one row per
creature and place, with x, y and z in whole metres (cut toward zero, so a
height of -925.6 is stored as -925) and no rotation or phase. This tool turns
those sightings into `apps/bezgelor_data/priv/data/creature_spawns_jabbithole.json`,
which the server reads after `creature_spawns.json` (the NexusForever capture, which this
tool never touches). One run places one world (`--world`, Farside by default) and
leaves the file's other worlds as they are.

Input: an extract of the archive (made on a machine with the archive and the
client tables; neither is part of this repository), a gzip JSON with

  * `sightings`: coordinates rows (`location_type`, `location_id`, `x`, `y`,
    `z`, `bounds_zone_id`, the smallest zone box of the world that holds the
    point, null outside all of them, and `last_seen_in`, the archive's game
    version);
  * `jh_creatures`: the archive's creatures rows;
  * `creature2`: per archive creature, the client's Creature2 rows of the same
    English name (`candidates`, ids and numbers only);
  * `quest_creatures` (`farside_quest_creatures` in Farside's extract): the
    Creature2 ids the world's quests and public events name (`creature2_id`,
    `role`, `quest_id`).

and optionally a second file (`--resolve`) whose `resolved` list gives, for an
archive creature whose name the client no longer has (renamed, or with a typo),
the Creature2 row found another way (`best`, `best_confidence`, `candidates`):
by description, level, faction and the Farside content that names it. Only a
`high` or `medium` one is taken.

Method (checked against Whitevale and Ellevar, where both the captures and the
sightings exist: a captured spawn has a sighting within 1.1 m in the median,
the height 0.5 m below it in the median; the counts below give about 1.15
units per captured spawn there):

  1. Each sighting is lowered 0.5 m (the stored height is cut toward zero).
  2. A creature's sightings are scored by how many of its sightings lie within
     5 m (where it stood rather than where it was chased). The best-scored
     sighting becomes a spawn, every sighting within 25 m of it is taken
     (35 m for gathering nodes and collectables, which retail scattered over
     more places than it showed at once), and so on until none is left. A
     creature seen once stands where it was seen (in Whitevale and Ellevar 99%
     of those stand within 6 m of a capture).
  3. Of several Creature2 rows with the archive's name the tool takes the one
     that is not a veteran (level 50) twin, then one a Farside quest or public
     event names (giver, receiver or target), then the one whose levels match the
     archive, then the one whose creation type matches the archive's creature
     type, then the one with a display, then the lowest id (a quest of the
     world being placed: for Star-Comm Basin, its own quests) (this picks the
     captured row for 76% of such names in Whitevale and Ellevar).
  4. Left out (`skipped` in the output, with the reason): what players or
     scripts brought (Settler buildings, Vendbots, portals, summoned,
     attacking and escaping units, vehicles, pets, traps, chests, triggers),
     public event units, the units of the gathering events (ore wurms, active
     relic nodes, their probes, the Wurm Tunnel and the Omni-Plasm Laboratory
     Teleporter: `EVENT_UNITS`, the server spawns them), units only an archive version before 4 saw (the beta
     and launch-week data, which holds the raid bosses on Farside's
     coordinates), veteran-only rows, and creatures whose Creature2 row is not
     a unit or object kind the server spawns.

  5. The archive keys a creature by its name, and step 3 takes one Creature2 row for it, so of two units with one
     name (often one for each faction) the first got the sightings of both and the other none: the Dominion's
     Missing Explorer (34152) of Rescue Party (7103) stood nowhere, and the Exiles' (34125) in its marker area.
     `share_sightings` gives a quest's unit without a spawn its sightings back from the unit of the same name:
       a. both, where the client shows one to the Dominion only and the other to Exiles only: a copy on each spot;
       b. a quest step's unit: the sightings inside the step's marker, those of the other unit's own steps excepted
          (all of them when no quest of the world names the other unit at all);
          A unit tools/designed_spawns already places in the world stays where that tool put it;
       c. a quest giver or receiver of one faction, when the other unit serves the other faction: the sighting with
          the most units of its faction (and the fewest of the other) round it, its camp.

  6. Step 2 takes one place for all sightings within 25 m, so objects that stand closer together than that lost some of
     theirs: a Soldier's mission that needs eight cages had five. `CLOSE_UNITS` lists the places of the units whose
     mission needs more of them than step 2 left; `add_close_units` puts a spawn on each that has none.

Rotation is 0 (the archive has none), the area id 0, the respawn 5 minutes
(the captures' default). The display is the Creature2 display group's entry,
chosen by its weight from the spawn's position (two runs give the same file).

Usage (from the repository root):

    python3 -I tools/spawn_importer/jabbithole_spawns.py EXTRACT.json.gz
    python3 -I tools/spawn_importer/jabbithole_spawns.py EXTRACT.json.gz --world 2979 --zone-name "Star-Comm Basin"

Step 5 reads the client tables (`BezgelorData.DataDir`: BEZGELOR_DATA_DIR, else the default place). It can be run
with step 6 on the file as it is, without the extract, and changes nothing the second time:

    python3 -I tools/spawn_importer/jabbithole_spawns.py --share-only

Python 3.8+ standard library only.
"""

import argparse
import collections
import gzip
import json
import math
import os
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE.parent.parent / "apps/bezgelor_data/priv/data/creature_spawns_jabbithole.json"

BASIS = ("The Jabbithole archive's coordinates table (retail sightings, 2014 to 2016, whole metres) clustered "
         "into spawn places by tools/spawn_importer/jabbithole_spawns.py; checked against Whitevale and Ellevar, "
         "where captures exist: median 1.1 m between a captured spawn and the nearest sighting. Rotation and area "
         "id are 0 (the archive has neither).")

WORLD_ID = 1421
ZONE_NAME = "Farside"

HEIGHT_CUT = 0.5
SCORE_RADIUS = 5.0
SPACING = 25.0
NODE_SPACING = 35.0
RESPAWN_MS = 300000
FIRST_VERSION = 4

# The archive's creature types that are no spawned unit: brought by a player or script, or a system of its own.
SKIP_TYPES = {"Vehicle", "Pet", "Trap", "Trigger", "Chest", "PinataLoot", "Taxi", "Door", "Platform",
              "InstancePortal", "Mount"}
# Names of what players (Settler buildings, Vendbots, portals) or scripts (summons, waves) brought.
SKIP_NAMES = re.compile(
    r"^(Summoned|Attacking|Escaping|Settler (Mailbox|Digital Bank Box|Recall Station|XP Booster|Health Rejuvenator)"
    r"|Portal to|Generic Invisible|TriggerVolume)\b"
    r"|Vendbot|Combat Speed Boost Station|Tech-Totem|^Unknown$")

# Units a gathering event brings for a while and the server spawns itself when it happens: the ore wurms
# and active relic nodes ("... - Epic Node"), the Relic Security Probes ("... - Epic Add"), the Wurm Tunnel
# ("Harvesting - Mining Discovery") and the Omni-Plasm Laboratory Teleporter ("Relic Hunter Epic").
# Retail players saw them where nodes stand, so the archive has many; placed as spawns they stood there for
# good (Farside: 66 tunnels, 74 wurms, 80 active nodes, 51 probes, 3 teleporters).
EVENT_UNITS = frozenset({
    22763, 34004, 34006, 34007, 34008, 73306,          # ore wurms
    35379,                                             # Wurm Tunnel
    26456, 27266, 27268, 31814, 31817, 73405,          # active relic nodes
    32083, 32085, 32086, 32087, 32088, 73406,          # Relic Security Probes
    69320,                                             # Omni-Plasm Laboratory Teleporter
})

# Creature2 creation types as the captures carry them as entity types (tools/designed_spawns/generate.py).
CAPTURED_ENTITY_TYPE = {20: 32, 18: 19}
CREATURE_TYPES = (0, 10, 13, 32)          # written to creature_spawns
OBJECT_TYPES = (5, 8, 12, 19)             # written to object_spawns (harvest, collectable, mailbox, bind point)
NODE_TYPES = (5, 8)
JH_CREATION_TYPE = {"NonPlayer": 0, "Simple": 10, "Harvest": 5, "Collectible": 8, "SimpleCollidable": 20,
                    "Mailbox": 12, "BindPoint": 18, "Turret": 13}


def entity_type(candidate):
    t = candidate.get("creationTypeEnum") or 0
    return CAPTURED_ENTITY_TYPE.get(t, t)


def choose(candidates, jh, needed=frozenset()):
    """The Creature2 row the archive's creature is (step 3)."""
    want = JH_CREATION_TYPE.get(jh.get("creature_type"), -1)
    return min(candidates, key=lambda c: (bool(c.get("looks_veteran")), c["id"] not in needed,
                                          not c.get("level_matches_jh"), c.get("creationTypeEnum") != want,
                                          not c.get("display_infos"), c["id"]))


# The two sides' factions (Faction2: Dominion, Exile).
SIDES = (170, 171)
# How far a side's twin looks for the camp it stands in (see `side_twin`).
SIDE_RADIUS = 150.0


def side_twins(candidates, chosen, jh, needed=frozenset()):
    """The other side's row of `chosen`, when the two tie in `choose` but for the id: a Dominion and an Exile row
    of one name ("Dominion - Scanbot - Flavor - NWPC" 62315 and "Exile - Scanbot - Flavor - NWPC" 62316, GitHub
    #2639). {faction: row} for both, or None."""
    if chosen.get("factionId") not in SIDES:
        return None
    want = JH_CREATION_TYPE.get(jh.get("creature_type"), -1)

    def rank(c):
        return (bool(c.get("looks_veteran")), c["id"] not in needed, not c.get("level_matches_jh"),
                c.get("creationTypeEnum") != want, not c.get("display_infos"))

    twins = [c for c in candidates if rank(c) == rank(chosen) and c.get("factionId") in SIDES
             and c.get("factionId") != chosen.get("factionId")]
    return {chosen["factionId"]: chosen, twins[0]["factionId"]: min(twins, key=lambda c: c["id"])} if twins else None


def side_at(point, camps):
    """The side of the nearest unit of one side (`camps`: (x, z, faction)) within SIDE_RADIUS of `point`, or None."""
    near = [(math.hypot(point[0] - x, point[2] - z), f) for x, z, f in camps]
    near = [n for n in near if n[0] <= SIDE_RADIUS]
    return min(near)[1] if near else None


def d2(a, b):
    return (a[0] - b[0]) ** 2 + (a[2] - b[2]) ** 2


def places(points, spacing):
    """Step 2: the spawn places among `points`, best-scored first, each `spacing` from the others."""
    points = sorted(set(points))
    score = [sum(1 for q in points if d2(p, q) <= SCORE_RADIUS ** 2) for p in points]
    chosen = []
    for i in sorted(range(len(points)), key=lambda i: (-score[i], points[i])):
        if all(d2(points[i], c) > spacing ** 2 for c in chosen):
            chosen.append(points[i])
    return chosen


def display(candidate, position):
    """The display group's entry, by weight, picked from the position (deterministic)."""
    entries = candidate.get("display_infos") or []
    if not entries:
        return 0
    total = sum(max(e.get("weight") or 1, 1) for e in entries)
    roll = (int(position[0]) * 73856093 ^ int(position[2]) * 19349663) % total
    for e in entries:
        roll -= max(e.get("weight") or 1, 1)
        if roll < 0:
            return e["displayInfoId"]
    return entries[-1]["displayInfoId"]


def count(value):
    try:
        return int(value or 0)
    except ValueError:
        return 0


def skip_reason(jh, candidate):
    if jh.get("creature_type") in SKIP_TYPES:
        return "archive type %s" % jh["creature_type"]
    if SKIP_NAMES.search(jh.get("name") or ""):
        return "brought by a player or script (name)"
    if count(jh.get("public_event_creatures_count")):
        return "public event unit"
    if candidate.get("id") in EVENT_UNITS:
        return "gathering event unit (spawned by the server when the event happens)"
    if candidate.get("looks_veteran"):
        return "veteran row only"
    if entity_type(candidate) not in CREATURE_TYPES + OBJECT_TYPES:
        return "creation type %s is not spawned from the world data" % candidate.get("creationTypeEnum")
    return None


def build(extract, resolved=(), world_id=WORLD_ID, zone_name=ZONE_NAME):
    jh = {int(c["id"]): c for c in extract["jh_creatures"]}
    matched = {m["jh_id"]: m for m in extract["creature2"]}
    for r in resolved:
        if r.get("best") and r.get("best_confidence") in ("high", "medium"):
            best = [c for c in r["candidates"] if c["id"] == r["best"]]
            matched.setdefault(r["jh_id"], {"jh_id": r["jh_id"], "candidates": best})
    quests = extract.get("quest_creatures", extract.get("farside_quest_creatures", []))
    needed = frozenset(q["creature2_id"] for q in quests)

    seen = collections.defaultdict(list)
    for s in extract["sightings"]:
        if s["location_type"] != "Creature" or s.get("bounds_zone_id") is None:
            continue
        if count(s.get("last_seen_in")) < FIRST_VERSION:
            continue
        seen[s["location_id"]].append((float(s["x"]), s["y"] - HEIGHT_CUT, float(s["z"])))

    # The units of one side whose row has no twin of the other side: the camps a twin's place is read from.
    camps = []
    for jh_id in sorted(seen):
        if jh_id not in matched:
            continue
        chosen = choose(matched[jh_id]["candidates"], jh[jh_id], needed)
        if chosen.get("factionId") in SIDES and not side_twins(matched[jh_id]["candidates"], chosen, jh[jh_id], needed):
            camps += [(x, z, chosen["factionId"]) for x, _y, z in seen[jh_id]]

    creature_spawns, object_spawns, skipped = [], [], []
    taken = set()
    for jh_id in sorted(seen):
        c = jh[jh_id]
        if jh_id not in matched:
            skipped.append(tag({"jh_id": jh_id, "name": c["name"], "reason": "no Creature2 row"}, world_id))
            continue
        candidate = choose(matched[jh_id]["candidates"], c, needed)
        reason = skip_reason(c, candidate)
        if reason:
            skipped.append(tag({"jh_id": jh_id, "name": c["name"], "creature_id": candidate["id"], "reason": reason},
                               world_id))
            continue
        etype = entity_type(candidate)
        twins = side_twins(matched[jh_id]["candidates"], candidate, c, needed)
        chosen = candidate
        for p in places(seen[jh_id], NODE_SPACING if etype in NODE_TYPES else SPACING):
            # A unit with a Dominion and an Exile row stands as the row of the camp it is seen in.
            candidate = twins.get(side_at(p, camps), chosen) if twins else chosen
            key = (candidate["id"], p)
            if key in taken:  # two archive rows of one Creature2 seen at one place
                continue
            taken.add(key)
            position = [p[0], round(p[1], 1), p[2]]
            if etype in CREATURE_TYPES:
                creature_spawns.append({
                    "id": len(creature_spawns) + 1,
                    "entity_type": etype,
                    "creature_id": candidate["id"],
                    "quest_checklist_idx": 0,
                    "position": position,
                    "rotation": [0.0, 0.0, 0.0],
                    "area_id": 0,
                    "display_info": display(candidate, position),
                    "outfit_info": 0,
                    "faction1": candidate.get("factionId") or 0,
                    "faction2": candidate.get("factionId") or 0,
                    "respawn_time_ms": RESPAWN_MS,
                    "patrol_path_id": None,
                })
            else:
                object_spawns.append({
                    "creature_id": candidate["id"],
                    "position": position,
                    "rotation": [0.0, 0.0, 0.0],
                    "display_info": display(candidate, position),
                    "entity_type": etype,
                })
    zone = {
        "world_id": world_id,
        "zone_name": zone_name,
        "creature_spawns": creature_spawns,
        "resource_spawns": [],
        "object_spawns": object_spawns,
    }
    return zone, skipped


# Step 5: what a quest objective's `data` is, by type (the same reading as tools/designed_spawns/generate.py).
UNIT_STEPS = (2, 3, 4, 5, 9, 10, 12, 21, 46)          # a Creature2 (or, when it is none, a TargetGroup)
GROUP_STEPS = (8, 14, 16, 23)                         # a TargetGroup
PANE_STEPS = (5, 25, 28, 32)                          # no unit: the reward pane's TargetGroup names the units
MARKER_REACH = 3.0                                    # a marker's radius is often 1; the sightings are whole metres
CAMP_RADIUS = 45.0
DOMINION, EXILE = 170, 171                            # Faction2
QUEST_FACTION = {0: EXILE, 1: DOMINION}               # questPlayerFactionEnum (2: both)
SEEN_BY = {18: DOMINION, 19: EXILE}                   # Prerequisite: the player is of that faction, nothing else


def members(groups, gid, seen=()):
    g = groups.get(gid)
    if not g or gid in seen:
        return []
    ms = [m for m in (g.get("data%d" % i, 0) for i in range(7)) if m]
    if g.get("type") in (10, 11):
        return [c for m in ms for c in members(groups, m, seen + (gid,))]
    return ms if g.get("type") in (1, 9) else []


def step_units(o, creatures, groups):
    """The Creature2 ids a quest objective counts."""
    t, data, found = o.get("type"), o.get("data") or 0, []
    if t in UNIT_STEPS and data in creatures:
        return [data]
    if t in UNIT_STEPS + GROUP_STEPS:
        found = members(groups, data)
    if not found and t in PANE_STEPS:
        found = members(groups, o.get("targetGroupIdRewardPane") or 0)
    return [c for c in found if c in creatures]


class Roles:
    """What a world's quests want of which Creature2: `markers` (the places of the steps that count it), `serves`
    (the factions of the quests it gives or takes) and `steps` ([(units, markers)])."""

    def __init__(self, world_id, tables):
        creatures, locations = tables["creatures"], tables["locations"]
        self.markers, self.serves, self.steps = collections.defaultdict(list), collections.defaultdict(set), []
        here = {}
        for q in tables["quests"].values():
            for k in ("objective0", "objective01", "objective02", "objective03", "objective04", "objective05"):
                o = tables["objectives"].get(q.get(k) or 0)
                if not o:
                    continue
                spots = [locations.get(o.get("worldLocationsIdIndicator0%d" % i) or 0) for i in range(4)]
                spots = [(m["position0"], m["position2"], max(m["radius"], MARKER_REACH))
                         for m in spots if m and m["worldId"] == world_id]
                if not spots:
                    continue
                here[q["ID"]] = QUEST_FACTION.get(q.get("questPlayerFactionEnum"))
                units = step_units(o, creatures, tables["groups"])
                self.steps.append((units, spots))
                for c in units:
                    self.markers[c] += spots
        for c, row in creatures.items():
            for k, quest in row.items():
                if quest in here and k.startswith(("questIdGiven", "questIdReceive")):
                    self.serves[c].add(here[quest])

    def named(self, c):
        return c in self.markers or c in self.serves


def inside(position, spots):
    return any((position[0] - x) ** 2 + (position[2] - z) ** 2 <= r * r for x, z, r in spots)


def camp_lead(zone, position, faction):
    """How many more spawns of `faction` than of the other stand round `position`."""
    lead = 0
    for s in zone["creature_spawns"]:
        if s["faction1"] in (DOMINION, EXILE) and d2(s["position"], position) <= CAMP_RADIUS ** 2:
            lead += 1 if s["faction1"] == faction else -1
    return lead


def share_sightings(zone, tables, designed=frozenset()):
    """Step 5 on `zone` (changed in place), but for the `designed` units, which designed_spawns.json already places in
    this world. Returns [(unit, the unit that had its sightings, rule, how many)]."""
    creatures, roles = tables["creatures"], Roles(zone["world_id"], tables)
    spawns = collections.defaultdict(list)
    for s in zone["creature_spawns"] + zone["object_spawns"]:
        spawns[s["creature_id"]].append(s)
    names = collections.defaultdict(list)
    for c in sorted(spawns):
        if c in creatures:
            names[tables["name"](c)].append(c)
    names.pop(None, None)
    done = []

    def dress(s, unit):
        row = creatures[unit]
        s["creature_id"] = unit
        s["display_info"] = display({"display_infos": tables["displays"](unit)}, s["position"])
        if "faction1" in s:
            if entity_type({"creationTypeEnum": row.get("CreationTypeEnum")}) in CREATURE_TYPES:
                s["entity_type"] = entity_type({"creationTypeEnum": row.get("CreationTypeEnum")})
            s["faction1"] = s["faction2"] = row.get("factionId") or 0

    def move(unit, other, taken, rule):
        if taken:
            for s in taken:
                spawns[other].remove(s)
                spawns[unit].append(s)
                dress(s, unit)
            done.append((unit, other, rule, len(taken)))

    def twin(unit, other):
        """Rule a: one is shown to one faction only, the other to the other."""
        seen = [SEEN_BY.get(creatures[c].get("prerequisiteIdVisibility")) for c in (unit, other)]
        return None not in seen and seen[0] != seen[1]

    def copy(unit, other):
        for s in list(spawns[other]):
            s = dict(s)
            listed = zone["creature_spawns"] if "id" in s else zone["object_spawns"]
            if "id" in s:
                s["id"] = max(x["id"] for x in listed) + 1
            dress(s, unit)
            listed.append(s)
            spawns[unit].append(s)
        done.append((unit, other, "a", len(spawns[unit])))

    def others(unit):
        return [c for c in names.get(tables["name"](unit), []) if c != unit and spawns[c]]

    for units, spots in roles.steps:
        if any(spawns.get(c) or c in designed for c in units):
            continue
        for unit, other in [(unit, other) for unit in units for other in others(unit)]:
            near = [s for s in spawns[other] if inside(s["position"], spots)]
            if twin(unit, other):
                copy(unit, other)
            elif near and not roles.named(other):
                move(unit, other, list(spawns[other]), "b")
            else:
                move(unit, other, [s for s in near if not inside(s["position"], roles.markers.get(other, []))], "b")
            if spawns.get(unit):
                break
    for unit in sorted(roles.serves):
        if spawns.get(unit) or unit in designed or len(roles.serves[unit]) != 1 or None in roles.serves[unit]:
            continue
        [faction] = roles.serves[unit]
        for other in others(unit):
            if roles.serves.get(other) != {DOMINION + EXILE - faction}:
                continue
            if twin(unit, other):
                copy(unit, other)
                break
            lead, _, best = max((camp_lead(zone, s["position"], faction), -i, s)
                                for i, s in enumerate(spawns[other]))
            if lead > 0 and len(spawns[other]) > 1:
                move(unit, other, [best], "c")
                break
    return done


# Step 6: every place the archive has of a unit whose mission needs more of them than step 2 leaves, by (world,
# Creature2). x and z are the archive's whole metres (Datacube, https://datacube.nexus, creatures 3639 and 15957); each
# list is as long as the mission's count (PathSoldierActivate). y is the client's own terrain there: Datacube gives no
# height. It is used only for a place step 2 dropped.
CLOSE_UNITS = {
    # Dustrunner Transit Cage, "RESCUE OP: Exotic Extraterrestrials" (PathMission 1563 and 1676), count 8.
    (1421, 28868): [(3282.0, -738.8, -5709.0), (3295.0, -739.5, -5753.0), (3298.0, -739.6, -5700.0),
                    (3300.0, -738.3, -5690.0), (3305.0, -739.1, -5762.0), (3319.0, -741.5, -5714.0),
                    (3343.0, -739.3, -5709.0), (3351.0, -739.5, -5719.0)],
    # Meteor Masher, "DEMOLITION: Meteor Demolisher" (PathMission 1533 and 1603), count 6.
    (1421, 28729): [(3862.0, -723.8, -5663.0), (3876.0, -727.3, -5660.0), (3924.0, -738.0, -5663.0),
                    (3944.0, -739.4, -5672.0), (3966.0, -743.8, -5709.0), (3976.0, -746.9, -5729.0)],
}
SAME_PLACE = 1.5    # a spawn this near (seen from above) is the unit of that place


def add_close_units(zone, close=CLOSE_UNITS):
    """Step 6 on `zone` (changed in place): a spawn on each place of CLOSE_UNITS that has none, a copy of the unit's
    first one. Returns [(unit, how many)]."""
    done = []
    for (world, unit), spots in sorted(close.items()):
        spawns = [s for s in zone["creature_spawns"] if s["creature_id"] == unit]
        if world != zone["world_id"] or not spawns:
            continue
        free = [p for p in spots
                if all(math.hypot(p[0] - s["position"][0], p[2] - s["position"][2]) > SAME_PLACE for s in spawns)]
        last = max(s["id"] for s in zone["creature_spawns"])
        zone["creature_spawns"] += [dict(spawns[0], id=last + 1 + i, position=list(p)) for i, p in enumerate(free)]
        if free:
            done.append((unit, len(free)))
    return done


def client_tables():
    """The client tables step 5 reads, from BEZGELOR_DATA_DIR or the default place."""
    data_home = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / "bezgelor"
    base = Path(os.environ.get("BEZGELOR_DATA_DIR") or data_home / "data")

    def rows(name):
        doc = json.loads((base / name).read_text())
        while isinstance(doc, dict):
            doc = next(v for v in doc.values() if isinstance(v, (list, dict)))
        return {r["ID"]: r for r in doc}

    creatures = {}
    for i in range(1, 5):
        creatures.update(rows("creatures_part%d.json" % i))
    texts = json.loads((base / "texts.json").read_text())
    texts = texts.get("texts", texts)
    groups = rows("Creature2DisplayGroupEntry.json")

    def displays(c):
        entries = groups.get(creatures[c].get("creature2DisplayGroupId"), {}).get("entries", [])
        return [{"displayInfoId": e[0], "weight": e[1]} for e in entries]

    return {"creatures": creatures, "quests": rows("quests.json"), "objectives": rows("quest_objectives.json"),
            "locations": rows("world_locations.json"), "groups": rows("TargetGroup.json"), "displays": displays,
            "name": lambda c: texts.get(str(creatures[c].get("localizedTextIdName") or 0))}


def tag(entry, world_id):
    """A left-out entry names its world, Farside's excepted (its list predates the others)."""
    return entry if world_id == WORLD_ID else dict(entry, world_id=world_id)


def merge(doc, zone, skipped):
    """`doc` (the output file as it is, or None) with `zone` and its left-out list in place of that world's."""
    world_id = zone["world_id"]
    zones = [z for z in (doc or {}).get("zone_spawns", []) if z["world_id"] != world_id] + [zone]
    kept = [e for e in (doc or {}).get("skipped", []) if e.get("world_id", WORLD_ID) != world_id]
    return sorted(zones, key=lambda z: z["world_id"]), kept + skipped


def designed_units(world_id):
    """The Creature2 ids tools/designed_spawns places in the world."""
    doc = json.loads((OUT.parent / "designed_spawns.json").read_text())
    return frozenset(e["creature_id"] for e in doc["spawns"] if e["world_id"] == world_id)


def finish(zone, tables):
    """Steps 5 and 6 on `zone`, with a line for each change."""
    for unit, other, rule, n in share_sightings(zone, tables, designed_units(zone["world_id"])):
        print("world %d: %d %s: %d sighting(s) of %d (rule %s)"
              % (zone["world_id"], unit, tables["name"](unit), n, other, rule))
    for unit, n in add_close_units(zone):
        print("world %d: %d %s: %d place(s) step 2 had merged" % (zone["world_id"], unit, tables["name"](unit), n))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("extract", nargs="?", help="the archive extract (gzip JSON)")
    ap.add_argument("--share-only", action="store_true", help="only steps 5 and 6, on every world of the file as it is")
    ap.add_argument("--resolve", help="the renamed creatures found another way (gzip JSON)")
    ap.add_argument("--out", default=str(OUT))
    ap.add_argument("--world", type=int, default=WORLD_ID, help="the world the extract is of (default 1421, Farside)")
    ap.add_argument("--zone-name", default=ZONE_NAME)
    args = ap.parse_args()
    if args.share_only:
        out = Path(args.out)
        doc, tables = json.loads(out.read_text()), client_tables()
        for zone in doc["zone_spawns"]:
            finish(zone, tables)
        out.write_text(json.dumps(doc, indent=1) + "\n")
        return
    if not args.extract:
        ap.error("the extract is needed (or --share-only)")
    extract = json.load(gzip.open(args.extract))
    resolved = []
    if args.resolve:
        more = json.load(gzip.open(args.resolve))
        resolved = more.get("resolved", [])
        extract.setdefault("farside_quest_creatures", more.get("farside_quest_creatures", []))
    zone, skipped = build(extract, resolved, args.world, args.zone_name)
    finish(zone, client_tables())
    out = Path(args.out)
    zones, skipped = merge(json.loads(out.read_text()) if out.exists() else None, zone, skipped)
    doc = {
        "comment": [
            "Worlds NexusForever's WorldDatabase has no capture of, placed from the Jabbithole archive's retail",
            "sightings by tools/spawn_importer/jabbithole_spawns.py (see its docstring for the method). The server",
            "reads this file after creature_spawns.json and adds each world that file does not hold.",
        ],
        "provenance": "derived",
        "basis": BASIS,
        "zone_spawns": zones,
        "skipped": skipped,
    }
    out.write_text(json.dumps(doc, indent=1) + "\n")
    print("world %d: %d creature spawns, %d object spawns, %d archive creatures left out"
          % (args.world, len(zone["creature_spawns"]), len(zone["object_spawns"]),
             sum(1 for e in skipped if e.get("world_id", WORLD_ID) == args.world)))


if __name__ == "__main__":
    main()
