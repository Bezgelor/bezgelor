#!/usr/bin/env python3
"""
Derive the server-side data the client tables don't hold for path missions
(writes apps/bezgelor_data/priv/data/path_mission_targets.json).

Usage: python tools/tbl_extractor/path_mission_targets.py $XDG_DATA_HOME/bezgelor/client-data/DB [--out DIR]

The input files (texts.json, world_locations.json, creature_spawns.json,
items.json) are read from apps/bezgelor_data/priv/data; --out changes only where
the result is written (default: the same directory).

The client knows a mission's table row (PathMission objectId -> PathSoldierEvent,
PathScientistCreatureInfo, ...) but not which creatures take part: in live that
came from server scripts and spawn data. What this derives, and from what:

* holdouts (PathMission type 0): the beacon is the Creature2 whose
  pathMissionIdSoldier is the mission (reference: a client column); the
  attackers, bosses and defend units are the Creature2 rows whose designer
  description is tagged "M<mission id>" (derived: e.g. "Northern Wilds Holdout -
  M33 - Bruiser"), each in the part its own row gives it (part()): nobody a player
  cannot kill is ever an attacker; the number of waves is the event's PathSoldierEventWave rows
  (reference); the wave composition is read from a recording for 1743 and 1572
  (RECORDED, and 1570 has its twin's), else a guess (compose()): no stacking of
  the earlier waves; the first half sends the easy version of each kind (the
  creatures that share a name), the second half every kind: the harder
  version up to difficulty 3, or the easiest one of a kind whose versions are
  all harder (they come last); each wave of a half starts where the last left
  off; 3 or 4 creatures a wave, a second boss in the wave before the
  last and the boss in the last. Some descriptions write
  the tag in lower case ("m432 - ...", "Soldier m663 Creature - ..."), and one row
  can name two missions ("M2337/2339"); both are read. An NPC of the mission
  faction's own (662 "The East Wall": the Exile militia) is an ally, not an attacker.
  A holdout with no tag at all gets creatures only from
  DESIGNED_ATTACKERS (guess).
* scan targets (Scan 2, ScanChecklist 14, FieldStudy 20, SpecimenSurvey 23):
  creatures tagged "M<mission id>" (derived). When none are tagged, the archived
  list (reference: the creatures Jabbithole recorded for the mission,
  scan_targets_reference.json, written by
  tools/ground_truth/jabbithole_scan_targets.py), exactly, whenever every creature
  in it has a spawn in our data and enough of them for the mission's scans
  (scans_needed) stand within 600 units of its location: the archive names a
  creature by name, so an id of it can be a namesake elsewhere (709's control
  panels). Otherwise creatures of the episode's world within 600 units of the
  location whose name holds the mission title's first word ("BIOLOGY: Skeech
  Physiology" -> Skeech) (guess). A tagged or guessed list gains the archived
  creatures.
* settler resource nodes: the "<item> - Common Settler Resource" creatures for
  each resource item, by name (derived).
* settler project resources: the creatures a player collects a project's
  (PathSettlerInfrastructure) resources from (reference). Half of the rows name
  them (creature2IdResource00-02); for the others the creature names the
  project: its activate spell is the project's resource spell
  (spell4IdResource00-02), or the client offers it only by the stacks of that
  spell the player carries (Creature2.prerequisiteIdAnimState with a condition
  of type 59 or 15 on the spell). Where such a condition also names a project
  (type 148, InfrastructureState), the creature belongs to that project alone:
  the two Wilderrun projects (101, 102) share one spell.
* datacube creatures (Creature2.datacubeId) and experimentation creatures
  (Creature2.pathScientistExperimentationId) (reference).
* the other Soldier missions (Assassinate 4, Demolition 5, Rescue 6, SWAT 7):
  their beacons (Creature2.pathMissionIdSoldier, reference) and the mission's
  tool spell - the Spell4 the client shows on the mission (PathMission GetSpell
  reads the server's ServerQuestSpellShortcut, reason 0). No table links a
  mission to its spell; the Spell4 rows tagged "M<mission id>" in their
  designer description are (derived: "M3181 - Galeras - T1 - SWAT - Emp Gun
  swap - base"), less the ones another of them casts by proxy (the effect
  spells), and the [NOT USED]/[DEPRECATED]/TEST rows. Of several, the one with
  the name of the virtual item a SWAT mission shows (PathSoldierSWAT
  virtualItemIdDisplay: 2424's "WE-75 Mark II" is 42385; derived when it is the
  only one). Else a Path - Soldier spell (Spell4SpellTypes 43) described "base"
  first, then the lowest id (guess when there was a choice).
"""
import argparse
import collections
import json
import math
import os
import re
import sys
from pathlib import Path

HOLDOUT_BASIS = "Beacons and wave count are reference, the creatures are derived from the client tables"
GUESSED_WAVES = "; the composition of each wave is a guess (field_provenance)."

sys.path.insert(0, str(Path(__file__).parent))
from tbl_extractor import TblExtractor  # noqa: E402

DATA = Path(__file__).parent / "../../apps/bezgelor_data/priv/data"
EVENT_TYPES = ["Holdout", "Defend", "Timed", "TimedDefend", "TowerDefense", "WhackAMole",
               "WhackAMoleTimed", "StopTheThieves", "StopTheThievesTimed"]
OBJECT = re.compile(r"drop ?pod|burrow(?!er)|invisible|invis caster|transport|drilldozer|collision|beam|ship|"
                    r"artifact|spawner|teleporter|flavor|control panel|amplifier|target -", re.I)
DEFEND = re.compile(r"defend|protectee|defendant|injured survivor|tester koree|researcher", re.I)
# Mission 430 "Defend the XAS Fuel Supply": its tagged "Fuel Tank" is the supply.
LOWER_TAG_DEFEND = re.compile(r"fuel tank", re.I)
# PathMission pathMissionFactionEnum -> that faction's own NPC faction
# (Faction2 171 "Exile", 170 "Dominion NPC").
OWN_NPCS = {1: 171, 2: 170}
# Faction2 1086 "Generic Soldier Faction - Friendly" and 1084 "... - Aggressive": the client's own sides of a holdout.
SOLDIERS_FRIEND, SOLDIERS_FOE = 1086, 1084
# Faction2 165, the parent of both player factions, and the level of Faction2Relationship from which a faction is a friend.
PLAYERS, FRIENDLY = 165, 8
# A unit whose faction the live servers did not take from its row, as Jabbithole's users saw it (Datacube creature 10802:
# 23638 "Exile Warbot" fights round the beacon of 1009, as an Exile). In the row's faction, which is friendly to every player,
# nobody could aim at it.
LIVE_FACTIONS = {23638: 171}
# The client's points of four holdouts (WorldLocation2, rows that no table names; their ids follow the beacon's or each
# other, one metre in radius): the one each wave comes in at, and those of the people it defends. Which wave comes in at
# which point is a guess (the order of the rows); a holdout with fewer points than waves starts them again.
# ITEMS and BURROWS have the points of four more.
PLACES = {
    683: {"waves": [13917, 13918, 13919], "defend": [13920, 13921, 13922]},
    1286: {"waves": [19659, 19660, 19661], "defend": [19656, 19657, 19658]},
    3177: {"waves": [41992, 41993, 41994, 41995]},
    3224: {"waves": [43021, 43022, 43023, 43024]},
}
# One creature row for several people: 1286's "Protect the Freebots" has one Freebot Miner and three places.
SEVERAL = {1286: {26414: 3}}
# Units a mission has without their tag: 3224 is the Dominion's twin of 3177, whose tag stands on two of the four kinds
# only. Jabbithole's users saw all four round both beacons (Datacube creatures 21710, 21734; reference).
TWINS = {3224: [53384, 53385, 53386, 53547]}
# The pause after a wave is dead, measured on recordings from the last death to "Incoming!" (docs/design/designed-values.md,
# "Paths"); it differs from mission to mission, and the others have the designed one of BezgelorWorld.Path.Holdout.
CLEAR_PAUSES = {156: 4500, 1570: 1600, 1572: 1600, 1623: 2000, 1743: 2600}
PAUSE_SOURCES = {
    156: "https://www.youtube.com/watch?v=EGsDwWfeeeU at 0:54, 1:03 and 1:13",
    1570: "the recordings of the twin 1572",
    1572: "https://www.youtube.com/watch?v=YAu0Cr5ytAA at 59:43 and https://www.youtube.com/watch?v=6bgm74x4Pac at 27:08 and 28:23",
    1623: "https://www.youtube.com/watch?v=0FvsGmfaTqQ at 2:31:26 and 2:31:38",
    1743: "https://www.youtube.com/watch?v=0FvsGmfaTqQ at 2:43:45",
}
# The ground that opens under a player: the invisible unit that casts, and the spell the player has before it does
# (57841 "Living Grounds - Holdout Version 1 - M3177", whose DelayedSignal row runs 6 s; the unit casts 57840, "Version 2").
GROUNDS = {mission: {"unit": 53547, "mark": 57841, "mark_ms": 6000} for mission in (3177, 3224)}
# Creature2 archetype 29: an object.
OBJECT_ARCHETYPE = 29
# The holdouts a recording shows wave by wave, each wave's creatures and numbers in the order they come (and `late_ms`, how long
# after the first of them). In "Burrowed Menace" (1572) a wave is `draw` burrows for each player, each with one of the kinds:
# the client's target frame shows their health, the same for 44491, 44508 and 44509 (docs/design/designed-values.md). The twin 1570 has
# no recording and gets the same.
SQUIRG_EASY = [44489, 44491, 44508, 44509]
SQUIRG = [44488, 44489, 44490, 44491, 44493, 44508, 44509]
BURROWED = [{"spawns": [[c, 1] for c in kinds], "draw": draw} for kinds, draw in
            ((SQUIRG_EASY, 2), (SQUIRG_EASY, 3), (SQUIRG, 3), (SQUIRG, 3))] + [{"spawns": [[44497, 1]]}]
RECORDED = {
    1743: [{"spawns": [[31475, 2], [31473, 1]]}, {"spawns": [[31475, 3], [31473, 2]]},
           {"spawns": [[31473, 1], [31475, 2], [31473, 1]], "late_ms": [0, 750, 750, 1000]}],
    1572: BURROWED, 1570: BURROWED,
}
# What the thieves of a StopTheThieves holdout carry off: the item, who takes it, the spell he carries it under (Spell4 rows
# described with the mission), and the client's points (WorldLocation2) of the items, of the attackers' way in and of the way
# out ([]: the way in).
ITEMS = {
    1743: {"item": 31462, "thieves": [31473], "carry": 35233, "at": [24768, 24340, 24769],
           "in": [24328, 24330, 24331, 24332, 24333], "out": []},
    2079: {"item": 36926, "thieves": [36937, 42703], "carry": 40019, "at": [29072, 29073, 29074],
           "in": [29075, 29076, 29077], "out": [29078, 29079, 29080]},
}
# The burrows of a WhackAMole holdout: the client's points round the beacon, at each of which Jabbithole's users saw one
# (Datacube creature 13520), the flare that goes up from the beacon with each wave, and the cast of 10 s before a burrow
# opens. The flare's own model is a light without a body; the rocket and the star are VisualEffect 2504 ("Flare_Up_16m_RED") on the
# beacon, which looks in the client as the recordings do (33495, the same with a large light, lights the whole silo). No spell is
# described for the cast: 29362 "Burrow" (a Stumpkin's) has the time and the name, neither a telegraph nor a missile, no look of its
# own on a burrow (seen in the client), and castBarType 0: the recordings' target frame has no bar for a burrow either.
BURROWS = {mission: {"creature_id": 30053, "at": at, "cast": 29362, "hatch_ms": 10000, "flare": flare, "flare_effect": 2504} for mission, at, flare in (
    (1572, list(range(22341, 22356)), 44541),
    (1570, [22356, 22357, 22358, 22359, 22360, 22364, 22365, 22366, 22368, 22369], 44534))}
# Units that only stand there while it runs: 1743's three securitybots, 3 m behind a crate each, as the recording shows them. Two
# of the places are Datacube creature 24437's, the third is as far behind the third crate.
STANDS = {1743: [(31460, [-2179.0, -916.22, -568.0], 24768), (31460, [-2175.3, -916.22, -572.0], 24340),
                 (31460, [-2171.7, -916.22, -575.2], 24769)]}
# The story panel for who begins it (no table names the text), how long the dead lie there, and whether the beacon goes with the
# victory: read from 1743's recording.
PANELS = {1743: {"text_id": 276707, "ms": 14000}}
BODIES = {1743: 6400}
BEACON_GOES = {1743}
# Tagged units that are left out (guess): 28949 "Derelict Skug - M1570/M1571" is no Squirg, has not the Soldiers' faction,
# and 1570's twin has none.
STRANGERS = {1570: [28949]}
# A mission's tag, also the second of two that share one ("M2337/2339 Junkyard Mauler").
TAG = re.compile(r"\bM(\d{1,4})\b((?:\s*/\s*M?\d{1,4}\b)*)")
# Designed (guess): attackers for a holdout no Creature2 row is tagged for. 2513
# "Distressed Wildlife" (Southern Grimvault, "unusually aggressive wildlife"):
# wild animals captured within 150 units of its location.
DESIGNED_ATTACKERS = {2513: [46551, 46556, 47457]}
SCAN_RADIUS = 600.0
# A Scan mission (type 2) gains 20 percent a scan: five scans complete it. The other kinds need one scan
# for each checklist bit (BezgelorWorld.Path.Missions counts the same columns), and a unit is scanned once.
SCANS_NEEDED = 5
SOLDIER_TYPES = {4: "Assassinate", 5: "Demolition", 6: "Rescue", 7: "SWAT"}
SPELL_TAG = re.compile(r"(?<![A-Za-z0-9])M(\d{2,5})(?![0-9])")
UNUSED = re.compile(r"NOT USED|DEPRECATED|\bTEST\b", re.I)
# Spell4EffectType: Proxy (0x1A), ProxyLinearAE (0x13), ProxyChannel (0x19),
# ProxyChannelVariableTime (0x5E), ProxyRandomExclusive (0x60)
PROXY_EFFECTS = {0x13, 0x19, 0x1A, 0x5E, 0x60}
SPELL_TYPE_PATH_SOLDIER = 43
# PrerequisiteType: a unit under a spell, the stacks of a spell, the state of a Settler project
HAS_SPELL, SPELL_STACKS, INFRASTRUCTURE_STATE = 15, 59, 148


# The targets of scan missions the rule in main() gets wrong.
#
# A tag that also stands on units the mission does not scan. "Power of the Resonator" (3242, "Scan Tower
# Controllers and Eldan Generator Consoles", checklistCount 7): four towers, two generator controllers, and the Power Infuser
# Control Panel, which its own interaction condition (Prerequisite 32902) opens once both controllers are done. The Data
# Screens and the sparks carry the tag and are not scanned.
# "DREDplex Weapon Designs" (2132): the terminals. The DREDplex Cannon (37482) carries the tag and the index of a terminal;
# the archive lists the terminals alone.
#
# Missions whose own units the capture lacks (tools/designed_spawns/scan_units.py places them), so that the rule took
# another unit with a word of the title for the target, or none: the Hoogle Statues ("Scientist Scan - Hoogle Statue - Thayd") of
# "Hoogle Stones" (3184), not the Transmorphing Speed Hoogle Totem; the Sparking Wire (tag M3156) of "Power Outage" (3156);
# the five clues tagged M3218 of "The X-Periment" (3218) and of its Exile twin "Big Baby" (3225); the scan unit of the
# Exanite Eruptions (tag M3178) of both missions "Exanite Extraction" (3178, 3227). The archive lists each by name.
SCAN_CLUES = [54491, 54492, 54494, 54495, 54497]
SCAN_TARGETS = {
    2132: [37471, 37473],
    3156: [53027],
    3178: [53417],
    3184: [54358, 54359],
    3218: SCAN_CLUES,
    3225: SCAN_CLUES,
    3227: [53417],
    3242: [56558, 56563, 56579, 64849],
}


def basis_of(mission):
    """HOLDOUT_BASIS and the sources of what this holdout has beyond the rule."""
    more = []
    if mission in TWINS:
        more.append("The units its tag leaves out are those Jabbithole's users saw round both beacons: Datacube creatures 21710, "
                    "21734 and 20454 (locations).")
    if mission in PLACES:
        ids = ", ".join(str(i) for i in PLACES[mission]["waves"] + PLACES[mission].get("defend", []))
        more.append(f"Places: WorldLocation2 {ids}; which wave has which is a guess.")
    if mission in GROUNDS:
        more.append("The ground: Spell4 57841 and 57840, described with M3177.")
    if mission == 1009:
        more.append("factions: Datacube creature 10802, seen round the beacon.")
    if mission == 1743:
        more.append("Waves, bots, panel, bodies and beacon: https://www.youtube.com/watch?v=0FvsGmfaTqQ at 2:43:18 to 2:44:31; the bots' places: "
                    "Datacube creature 24437.")
    if mission in ITEMS:
        ids = ", ".join(str(i) for key in ("at", "in", "out") for i in ITEMS[mission][key])
        more.append(f"The items and the ways in and out: WorldLocation2 {ids}; where Jabbithole's users saw items and thieves "
                    f"(Datacube creatures {'19254, 13516' if mission == 1743 else '14220, 16679'}) tells which are which.")
    if mission in BURROWS:
        ids = ", ".join(str(i) for i in BURROWS[mission]["at"])
        more.append(f"The burrows: WorldLocation2 {ids}, Datacube creature 13520"
                    + ("; waves, times and numbers: https://www.youtube.com/watch?v=YAu0Cr5ytAA at 59:13 to 1:01:34 (four players) and "
                       "https://www.youtube.com/watch?v=6bgm74x4Pac at 26:40 to 28:36 (one)." if mission == 1572
                       else "; no recording: the waves are those of the twin 1572."))
    if mission in CLEAR_PAUSES:
        more.append(f"clear_pause_ms: read from the last death to the next wave's call in {PAUSE_SOURCES[mission]}.")
    return " ".join([HOLDOUT_BASIS + ("." if mission in RECORDED else GUESSED_WAVES)] + more)


def tags(description):
    """The missions whose upper-case tag stands in a designer description."""
    return {int(n) for first, more in TAG.findall(description or "") for n in [first] + re.findall(r"\d+", more)}


def friends_of_all(factions, relations):
    """The factions friendly to every player: by a Faction2Relationship row of their own or of a parent, the nearest first."""
    parent = {f["ID"]: f["faction2IdParent"] for f in factions}
    level = {(r["factionId0"], r["factionId1"]): r["factionLevel"] for r in relations}
    friends = set()
    for faction in parent:
        line, at = [], faction
        while at and at not in line:
            line.append(at)
            at = parent.get(at)
        known = [level[pair] for f in line for pair in ((f, PLAYERS), (PLAYERS, f)) if pair in level]
        if known and known[0] >= FRIENDLY:
            friends.add(faction)
    return friends


def part(row, own=None, friends=frozenset()):
    """What a tagged creature is in its holdout: "defend", "object" or "attacker".

    Its own row says it before the words of the description do. A unit of difficulty 0, of the object archetype or of the
    Soldiers' friendly faction is never an attacker: it is somebody the players protect, or a thing the event shows or uses
    (3177's "Grimwort - Base", the ground a Grimwort comes out of, whose death every wave of it waited for; 1743's
    Research Data, which the thieves are after). Nor is a unit
    whose faction is a friend of every player (`friends`): the client lets nobody aim at it. They look on (2079's Protostar
    Honey Hunter, 1336's Porcine Retrieval Specialist, 3077's Matron: Jabbithole's users saw the last two as friends without a
    spell, and never the first), but for one that had another faction on the live servers (LIVE_FACTIONS). Nor is one of the Soldiers' foes
    ever protected (2248's Tanglevine Hag, "Defend Boss"), and a boss is no object (210's Augmented Greystone Ambusher)."""
    text, faction = row["description"] or "", LIVE_FACTIONS.get(row["ID"], row["factionId"])
    if DEFEND.search(text) and faction != SOLDIERS_FOE:
        return "defend"
    thing = not row["creature2DifficultyId"] or row["creature2ArcheTypeId"] == OBJECT_ARCHETYPE
    if faction == SOLDIERS_FRIEND and row["creature2DifficultyId"] and not OBJECT.search(text):
        return "defend"
    if thing or faction in (SOLDIERS_FRIEND, own) or faction in friends:
        return "object"
    return "object" if OBJECT.search(text) and not re.search(r"\bboss\b", text, re.I) else "attacker"


def tbl(db, name):
    return TblExtractor(str(Path(db) / f"{name}.tbl")).extract()


def scans_needed(ty, row):
    """Scans a scan-type mission needs; `row` is its objectId's row (None when it has none)."""
    if ty == 2:
        return SCANS_NEEDED
    if ty == 14:
        return (row or {}).get("checklistCount", 0)
    column = {20: "localizedTextIdChecklist", 23: "localizedTextIdObjective"}[ty]
    return sum(1 for key, value in (row or {}).items() if key.startswith(column) and value)


def project_resources(projects, c2, prerequisites):
    """`{project: {"creatures": {resource index: [creature ids]}, ...}}` (see the module doc)."""
    slots = range(3)
    by_spell = collections.defaultdict(list)
    found = collections.defaultdict(lambda: collections.defaultdict(set))
    for p in projects:
        for i in slots:
            if p[f"spell4IdResource0{i}"]:
                by_spell[p[f"spell4IdResource0{i}"]].append((p["ID"], i))
            if p[f"creature2IdResource0{i}"] in c2:
                found[p["ID"]][i].add(p[f"creature2IdResource0{i}"])
    named = {p["ID"]: bool(found[p["ID"]]) for p in projects}
    for cid, row in c2.items():
        gate = prerequisites.get(row["prerequisiteIdAnimState"], {})
        conditions = [(gate.get(f"prerequisiteTypeId{i}"), gate.get(f"objectId{i}"), gate.get(f"value{i}")) for i in slots]
        spells = {row[f"spell4IdActivate0{i}"] for i in range(4)}
        spells |= {obj for ty, obj, _ in conditions if ty == SPELL_STACKS} | {v for ty, _, v in conditions if ty == HAS_SPELL}
        states = {obj for ty, obj, _ in conditions if ty == INFRASTRUCTURE_STATE}
        for spell in spells & by_spell.keys():
            for project, i in by_spell[spell]:
                if not states or project in states:
                    found[project][i].add(cid)
    return {p["ID"]: {"creatures": {str(i): sorted(found[p["ID"]][i]) for i in slots if found[p["ID"]][i]},
                      "provenance": "reference",
                      "basis": "PathSettlerInfrastructure.creature2IdResource00-02" if named[p["ID"]] else
                               "Creature2 activate spell or prerequisiteIdAnimState on the project's resource spell"}
            for p in projects if any(found[p["ID"]].values())}


def compose(trash, boss, minis, n, name, c2):
    """The creatures of each of `n` waves (guess, see the module doc). A kind is the creatures that share a name;
    the first half of the waves sends the easy version of each common kind (difficulty 2 or less), the second half
    each kind's hardest version up to difficulty 3 (a kind with only harder versions: its easiest one); 3 creatures a wave, 4 in the second half when there are kinds
    enough; a second boss in the wave before the last, the boss in the last."""
    diff = lambda c: c2[c]["creature2DifficultyId"]
    kinds = collections.defaultdict(list)
    for c in sorted(trash, key=lambda c: (diff(c), c)):
        kinds[re.sub(r"\{.*?\}", "", name(c)).strip()].append(c)
    kinds = sorted(kinds.values(), key=lambda k: (diff(k[0]), k[0]))
    easy = [k[0] for k in kinds if diff(k[0]) <= 2] or [k[0] for k in kinds]
    # every kind comes in the second half: its hardest version up to difficulty 3, or, when all its versions
    # are harder (designed elites), its easiest one; those kinds sort last, so they come in the last waves
    hard = [([c for c in k if diff(c) <= 3] or k[:1])[-1] for k in kinds] or easy
    waves, offset = [], {False: 0, True: 0}
    for i in range(n):
        second = i >= n // 2
        pick, cap = (hard, 4) if second else (easy, 3)
        special = boss[:1] if boss and i == n - 1 else minis[:1] if minis and i == n - 2 else []
        size = min(max(len(pick), 3) + len(special), cap) - len(special)
        # (more kinds than fit: each wave of a half starts where the last one of that half left off)
        wave = [pick[(offset[second] + j) % len(pick)] for j in range(size)] if pick else []
        offset[second] += size
        waves.append(collections.Counter(wave + special))
    return waves


def main(db_dir, out_dir):
    db = Path(db_dir).expanduser()
    texts = json.load(open(DATA / "texts.json"))["texts"]
    t = lambda i: texts.get(str(i), "")
    c2 = {r["ID"]: r for r in tbl(db, "Creature2")}
    name = lambda cid: t(c2[cid]["localizedTextIdName"]) if cid in c2 else ""
    friends = friends_of_all(tbl(db, "Faction2"), tbl(db, "Faction2Relationship"))
    missions = {m["ID"]: m for m in tbl(db, "PathMission")}
    episodes = {e["ID"]: e for e in tbl(db, "PathEpisode")}
    events = {e["ID"]: e for e in tbl(db, "PathSoldierEvent")}
    waves = collections.defaultdict(list)
    for w in tbl(db, "PathSoldierEventWave"):
        waves[w["pathSoldierEventId"]].append(w)
    locations = {w["ID"]: w for w in json.load(open(DATA / "world_locations.json"))["worldlocation2"]}
    spawns = collections.defaultdict(list)
    for zone in json.load(open(DATA / "creature_spawns.json"))["zone_spawns"]:
        for s in zone["creature_spawns"]:
            spawns[zone["world_id"]].append((s["creature_id"], s["position"]))
    # Where each creature stands, (world, position), from the server's three sources.
    stands = collections.defaultdict(list)
    for source in ("creature_spawns.json", "creature_spawns_jabbithole.json"):
        for zone in json.load(open(DATA / source))["zone_spawns"]:
            for s in zone["creature_spawns"]:
                stands[s["creature_id"]].append((zone["world_id"], s["position"]))
    for s in json.load(open(DATA / "designed_spawns.json"))["spawns"]:
        stands[s["creature_id"]].append((s["world_id"], s["position"]))
    scan_rows = {ty: {r["ID"]: r for r in tbl(db, name)} for ty, name in (
        (14, "PathScientistCreatureInfo"), (20, "PathScientistFieldStudy"), (23, "PathScientistSpecimenSurvey"))}
    archived = {int(k): v["creatures"] for k, v in
                json.load(open(DATA / "scan_targets_reference.json"))["missions"].items()}

    tagged = collections.defaultdict(list)
    lower_tagged = collections.defaultdict(list)
    for cid, row in c2.items():
        for mid in tags(row["description"]):
            tagged[mid].append(cid)
        for mid in re.findall(r"\bm(\d{1,4})\b", row["description"] or ""):
            lower_tagged[int(mid)].append(cid)
    beacons = collections.defaultdict(list)
    for cid, row in c2.items():
        if row.get("pathMissionIdSoldier"):
            beacons[row["pathMissionIdSoldier"]].append(cid)

    def loc(m):
        w = locations.get(m["worldLocation2Id00"])
        if not w:
            return None
        return {"id": w["ID"], "world": w["worldId"], "radius": round(w["radius"], 2),
                "position": [round(w["position0"], 2), round(w["position1"], 2), round(w["position2"], 2)]}

    def place(location):
        w = locations[location]
        return [round(w[f"position{i}"], 2) for i in range(3)]

    def yaw(location):
        x, y, z, w = (locations[location][f"facing{i}"] for i in range(4))
        return round(math.degrees(math.atan2(2 * (y * w + x * z), 1 - 2 * (x * x + y * y))), 1)

    holdouts, scans = {}, {}
    for mid, m in sorted(missions.items()):
        ty = m["pathMissionTypeEnum"]
        if ty == 0 and m["objectId"] in events:
            e = events[m["objectId"]]
            own = OWN_NPCS.get(m["pathMissionFactionEnum"])
            units = [c for c in dict.fromkeys(tagged[mid] + lower_tagged[mid] + TWINS.get(mid, []))
                     if c not in beacons[mid] and c not in STRANGERS.get(mid, [])]
            parts = {c: part(c2[c], own, friends) for c in units}
            # (430's tank is an object by its row, and the supply its players guard)
            parts |= {c: "defend" for c in lower_tagged[mid] if LOWER_TAG_DEFEND.search(c2[c]["description"])}
            defend, objects, attackers = ([c for c in units if parts[c] == which] for which in ("defend", "object", "attacker"))
            defend = [c for c in defend for _ in range(SEVERAL.get(mid, {}).get(c, 1))]
            creatures_provenance = "derived"
            if not attackers and mid in DESIGNED_ATTACKERS:
                attackers = DESIGNED_ATTACKERS[mid]
                creatures_provenance = "guess"
            boss = [c for c in attackers if re.search(r"boss", c2[c]["description"], re.I)]
            if not boss:
                top = max((c2[c]["creature2DifficultyId"] for c in attackers), default=0)
                if top >= 5:
                    boss = [max(attackers, key=lambda c: (c2[c]["creature2DifficultyId"], c))]
            boss, minis = boss[:1], boss[1:]
            trash = [c for c in attackers if c not in boss and c not in minis]
            idx = sorted({w["waveIndex"] for w in waves[e["ID"]]}) or [0, 1, 2]
            plan = [{"wave": wi, "boss": bool(boss and wi == idx[-1]), "spawns": [[c, n] for c, n in sorted(comp.items())]}
                    for wi, comp in zip(idx, compose(trash, boss, minis, len(idx), name, c2))]
            places = PLACES.get(mid, {})
            for i, wave in enumerate(plan):
                if mid in RECORDED:
                    wave |= RECORDED[mid][i]
                if mid in ITEMS:
                    wave["from"] = [place(p) for p in ITEMS[mid]["in"]]
                if places:
                    wave["at"] = place(places["waves"][i % len(places["waves"])])
            holdouts[mid] = {
                "event": e["ID"], "type": e["pathSoldierEventType"],
                "type_name": EVENT_TYPES[e["pathSoldierEventType"]] if e["pathSoldierEventType"] < len(EVENT_TYPES) else "?",
                "max_time_between_waves": e["maxTimeBetweenWaves"], "max_event_time": e["maxEventTime"],
                "initial_spawn_time": e["initialSpawnTime"], "location": loc(m),
                "beacons": beacons[mid], "defend": defend, "objects": objects, "boss": boss,
                "waves": plan,
                "field_provenance": {"beacons": "reference", "creatures": creatures_provenance, "wave_count": "reference",
                                     "wave_composition": "guess"},
                "provenance": "guess",
                "basis": basis_of(mid),
            }
            live = {str(c): LIVE_FACTIONS[c] for c in attackers if c in LIVE_FACTIONS}
            if live:
                holdouts[mid]["factions"] = live
                holdouts[mid]["field_provenance"]["factions"] = "reference"
            provenance = holdouts[mid]["field_provenance"]
            if mid in RECORDED:
                provenance["wave_composition"] = "derived" if mid == 1570 else "reference"
            if mid in ITEMS:
                i = ITEMS[mid]
                holdouts[mid]["items"] = {"creature_id": i["item"], "at": [place(p) for p in i["at"]], "yaws": [yaw(p) for p in i["at"]],
                                          "thieves": i["thieves"], "carry": i["carry"], "exits": [place(p) for p in i["out"]]}
                provenance |= {"items": "derived", "from": "derived"}
            if mid in BURROWS:
                holdouts[mid]["burrows"] = BURROWS[mid] | {"at": [place(p) for p in BURROWS[mid]["at"]]}
                provenance |= {"burrows": "reference" if mid == 1572 else "derived", "burrow_cast": "guess", "who_is_in_a_burrow": "guess"}
            if mid in STANDS:
                holdouts[mid]["stands"] = [{"creature_id": c, "at": at, "yaw": yaw(crate)} for c, at, crate in STANDS[mid]]
                provenance["stands"] = "derived"
            for key, table in (("panel", PANELS), ("body_ms", BODIES)):
                if mid in table:
                    holdouts[mid][key] = table[mid]
                    provenance[key] = "reference"
            if mid in BEACON_GOES:
                holdouts[mid]["beacon_goes"] = True
                provenance["beacon_goes"] = "reference"
            if "defend" in places:
                holdouts[mid]["defend_places"] = [place(p) for p in places["defend"]]
            if places:
                holdouts[mid]["field_provenance"] |= {"places": "derived", "place_of_each_wave": "guess"}
            if mid in CLEAR_PAUSES:
                holdouts[mid]["clear_pause_ms"] = CLEAR_PAUSES[mid]
                holdouts[mid]["field_provenance"]["clear_pause_ms"] = "derived" if mid == 1570 else "reference"
            if mid in GROUNDS:
                holdouts[mid]["grounds"] = GROUNDS[mid]
                holdouts[mid]["field_provenance"]["grounds"] = "derived"
        elif ty in (2, 14, 20, 23):
            ep = episodes.get(m["pathEpisodeId"])
            l = loc(m)
            world = ep["worldId"] if ep else None
            spawned = {cid for cid, _ in spawns.get(world, [])}
            targets = SCAN_TARGETS.get(mid) or [c for c in tagged[mid] if c in spawned]
            basis = "derived (list by hand)" if mid in SCAN_TARGETS else "derived"
            if not targets and ep and l:
                title = t(m["localizedTextIdName"]).split(":", 1)[-1]
                summary = t(m["localizedTextIdSummary"])
                words = re.findall(r"[A-Z][a-z]{3,}", title) + list(reversed(re.findall(r"[A-Z][a-z]{4,}", summary)))
                for word in words:
                    stem = word.lower().rstrip("s")
                    near = {cid for cid, p in spawns[world]
                            if math.dist(p, l["position"]) <= SCAN_RADIUS and stem in name(cid).lower()
                            and not c2.get(cid, {}).get("pathMissionIdSoldier")}
                    if near:
                        targets = sorted(near)
                        basis = f"guess (name holds '{word}')"
                        break
            # (A list by hand is the mission's list: the archive's ids can be namesakes, as two other Eldan Artifacts are.)
            recorded = [] if mid in SCAN_TARGETS else archived.get(mid, [])
            needed = scans_needed(ty, scan_rows.get(ty, {}).get(m["objectId"]))
            near = sum(1 for c in recorded for w, p in stands[c]
                       if l and w == l["world"] and math.dist(p, l["position"]) <= SCAN_RADIUS)
            tagged_targets = targets and basis == "derived"
            if recorded and not tagged_targets and all(stands[c] for c in recorded) and near >= max(needed, 1):
                targets = recorded
                basis = "reference (Jabbithole archive)"
                provenance = "reference"
            else:
                targets = set(targets) | set(recorded)
                provenance = "guess" if basis.startswith("guess") else "derived"
            scans[mid] = {"type": ty, "object": m["objectId"], "creatures": sorted(set(targets)), "basis": basis,
                          "provenance": provenance, "location": l}

    resources = {}
    for cid, row in c2.items():
        mt = re.match(r"(.+?) - Common Settler Resource", row["description"] or "")
        if mt:
            resources[mt.group(1).strip().lower()] = cid
    items = {i["id"]: i for i in json.load(open(DATA / "items.json"))["items"]}
    hubs = tbl(db, "PathSettlerHub")
    resource_nodes = {}
    for h in hubs:
        for k in range(3):
            item = h[f"item2IdResource0{k}"]
            if not item or item in resource_nodes:
                continue
            nm = t(items.get(item, {}).get("name_text_id", 0)).split("{")[0].strip().lower()
            for key, cid in resources.items():
                if key.rstrip("s") == nm.rstrip("s"):
                    resource_nodes[item] = cid
    projects = project_resources(tbl(db, "PathSettlerInfrastructure"), c2,
                                 {r["ID"]: r for r in tbl(db, "Prerequisite")})
    datacubes = {cid: r["datacubeId"] for cid, r in c2.items() if r["datacubeId"]}
    experiments = {cid: r["pathScientistExperimentationId"] for cid, r in c2.items() if r["pathScientistExperimentationId"]}

    soldier = soldier_missions(db, missions, beacons, t)

    out = {
        "source": "tools/tbl_extractor/path_mission_targets.py (Creature2, PathMission, PathSoldierEvent*, Spell4, spawns)",
        "holdouts": {str(k): v for k, v in holdouts.items()},
        "scans": {str(k): v for k, v in scans.items()},
        "settler_resource_nodes": {str(k): v for k, v in sorted(resource_nodes.items())},
        "settler_project_resources": {str(k): v for k, v in sorted(projects.items())},
        "datacube_creatures": {str(k): v for k, v in sorted(datacubes.items())},
        "experimentation_creatures": {str(k): v for k, v in sorted(experiments.items())},
        "soldier_missions": {str(k): v for k, v in sorted(soldier.items())},
    }
    path = out_dir / "path_mission_targets.json"
    json.dump(out, open(path, "w"), separators=(",", ":"))
    print(f"wrote {path}: {len(holdouts)} holdouts, {len(scans)} scan missions, "
          f"{len(resource_nodes)} resource items, {len(projects)} settler projects, {len(datacubes)} datacube creatures, "
          f"{len(soldier)} soldier missions ({sum(1 for v in soldier.values() if v['spell'])} with a tool spell)")


def plain(text):
    """A name without the client's plural markup ("Super Blaster X-350!{p:Super Blaster X-350s!}")."""
    return re.sub(r"\{[pPsS]:[^}]*\}", "", text or "")


def soldier_missions(db, missions, beacons, t):
    """Beacons and tool spell of every non-holdout Soldier mission (see the module doc)."""
    spells = tbl(db, "Spell4")
    bases = tbl(db, "Spell4Base")
    spell_type = {b["ID"]: b["spell4SpellTypesIdSpellType"] for b in bases}
    spell_name = {b["ID"]: plain(t(b["localizedTextIdName"])) for b in bases}
    item_name = {v["ID"]: plain(t(v["localizedTextIdName"])) for v in tbl(db, "VirtualItem")}
    swat_item = {r["ID"]: item_name.get(r["virtualItemIdDisplay"]) for r in tbl(db, "PathSoldierSWAT")}
    proxies = collections.defaultdict(set)
    for e in tbl(db, "Spell4Effects"):
        if e["effectType"] in PROXY_EFFECTS and e["dataBits00"]:
            proxies[e["spellId"]].add(e["dataBits00"])
    tagged = collections.defaultdict(list)
    for r in spells:
        desc = r["description"] or ""
        if UNUSED.search(desc):
            continue
        for mid in set(SPELL_TAG.findall(desc)):
            tagged[int(mid)].append(r)

    out = {}
    for mid, m in sorted(missions.items()):
        ty = m["pathMissionTypeEnum"]
        if m["pathTypeEnum"] != 0 or ty not in SOLDIER_TYPES:
            continue
        rows = tagged.get(mid, [])
        cast = {p for r in rows for p in proxies[r["ID"]]}
        buttons = [r for r in rows if r["ID"] not in cast]
        item = swat_item.get(m["objectId"]) if SOLDIER_TYPES[ty] == "SWAT" else None
        named = {r["ID"] for r in buttons if item and spell_name.get(r["spell4BaseIdBaseSpell"]) == item}
        ranked = sorted(buttons, key=lambda r: (r["ID"] not in named,
                                                 spell_type.get(r["spell4BaseIdBaseSpell"]) != SPELL_TYPE_PATH_SOLDIER,
                                                 "base" not in (r["description"] or "").lower(), r["ID"]))
        spell = ranked[0]["ID"] if ranked else None
        if spell is None:
            basis = "Beacons: Creature2.pathMissionIdSoldier. No Spell4 is tagged for this mission: no tool spell."
            provenance = "reference"
        elif len(ranked) == 1:
            basis = ("Beacons: Creature2.pathMissionIdSoldier. Tool spell: the one Spell4 tagged M%d that no other "
                     "tagged spell casts by proxy (%s)." % (mid, ranked[0]["description"]))
            provenance = "derived"
        elif len(named) == 1:
            basis = ("Beacons: Creature2.pathMissionIdSoldier. Tool spell: of %d Spell4 tagged M%d, the one with the name of "
                     "the mission's virtual item, %s (%s)." % (len(ranked), mid, item, ranked[0]["description"]))
            provenance = "derived"
        else:
            basis = ("Beacons: Creature2.pathMissionIdSoldier. Tool spell picked among %d Spell4 tagged M%d "
                     "(Path - Soldier type, 'base' first, then lowest id): %s." % (len(ranked), mid, ranked[0]["description"]))
            provenance = "guess"
        out[mid] = {"type": ty, "type_name": SOLDIER_TYPES[ty], "name_text_id": m["localizedTextIdName"],
                    "beacons": sorted(beacons.get(mid, [])), "spell": spell,
                    "other_spells": [r["ID"] for r in ranked[1:]],
                    "provenance": provenance, "basis": basis}
    return out


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("db_dir", help="directory holding the .tbl files")
    parser.add_argument("--out", default=str(DATA), help="output directory (default: apps/bezgelor_data/priv/data)")
    args = parser.parse_args()
    main(args.db_dir, Path(os.path.abspath(args.out)))
