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
          A unit tools/designed_spawns already places in the world stays where that tool put it. Only units of the
          step with the unit's own name count as its stand-ins: the Skeech of "Frozen Dinners" (7068) do not make up
          for its Stolen Supplies;
       c. a quest giver or receiver of one faction, when the other unit serves the other faction: the sighting with
          the most units of its faction (and the fewest of the other) round it, its camp;
       d. doors: one Creature2 for each entrance or exit of a cave, all of one name (`NAMED_DOORS`, by hand): the
          sighting at the client's marker for that door;
       e. a lone boss seen in several places (`ONE_PLACE`, by hand): only its busiest place inside the client's marker
          for it stays, the others are where players dragged it;
       f. the units of a world of two halves, one for each side (`TWIN_WORLDS`): Farside's Lost Relic is 38862 in the
          Exiles' half and 40033 in the Dominion's, and the archive has one creature for both. The client's tables say
          whose a unit is (`Sides`) and where its own places are (`own_places`); where each side has one unit of the name,
          a sighting belongs to the one whose places are nearer, within `TWIN_REACH` (`share_twins`, before a to e). Names
          with several units of one side (Experimental Console) and units no table gives a place are in `WRONG_ROWS`.

  6. Step 2 takes one place for all sightings within 25 m (collectables: 35 m), so objects that stand closer together
     lost some of theirs: a Soldier's mission that needs eight cages had five. `CLOSE_UNITS` lists lost places of
     objects a quest, path mission or challenge uses; `add_close_units` puts a spawn on each that has none. Only of
     objects that stand still: their sightings are single cells, where a walker leaves a chain of them a metre apart. In
     seven captured worlds (3,866 sightings of such objects 3 to 25 m from the next one) eight in ten lie on a captured
     spawn of the object, as many as of those 25 to 35 m apart (collectables alone: 73 and 75 %), so a near sighting is
     as good a place as a further one. Sightings within 2.5 m of each other are one object, unless each has a map prop
     of its own or their places are more than `LEVEL_APART` apart in height. Looked at and left out:
       * walkers and what lands or is thrown anywhere, chains of cells: Spybot (34020), Surveillancebot (34021), Daily
         Rations (36403), Eldan Salvage (58604), Dreg Mutagen (36080), Vicious Vlogg's Ship (27759), Eldan Test Subject
         (34147, 34178); on the moon also Meteorite Fall (45161), whose cells lie 1 to 5 m apart in small groups. In
         Bio-Dome 4 it is another unit (45961, step 7), which no step counts;
       * Loftite Crystal (28229), 69 places: Datacube gives no height, and the floor does not tell it: those that
         stand hang up to 23 m over it;
       * Flamewalker Relic (38702), 9 places on the cliffs of Flamewalker Hold, and Damaged Scanbot (38555), 1 place in
         a tree: several floors lie over one another and nothing tells which it was;
       * Damaged Scanbot (39961) at (1321, -1775): the recording that shows two others of step 2's lost places never has
         this one in view; Dirt Mound (45516) at (3848, -1334): most likely the second clue, 45667, 5.5 m away;
       * Valo Alera (38682) and Prickly Cactus (38681), harvest nodes: only part of their places has one at a time (in
         the captures both of two near sightings have a node in 3 cases of 10, against 7 of 10 for objects);
       * Water Bottle (39523) and Farside Triangulation Part (40748): a Settler's project counts only the units the
         server places itself; Aquaplasm Sample (59003): the use of an Ikthian Vent brings it;
       * Exit Tunnel (39529): its second sighting may be the tunnel of another mission (43995).

  7. Of several rows with one name step 3 takes the lowest id when nothing else tells them apart, and that is wrong
     for some names. `WRONG_ROWS` has them with the evidence; `right_rows` gives their spawns the right row,
     puts the right units on the places the archive saw them at, or leaves them out. It runs before step 6.

  8. The archive has a creature where players saw it, also where they had led it. `EMPTY_PLACES` names the places where
     recordings of the live game show nobody standing, with what does stand there; `clear_places` leaves out the rest.

  9. `floor_heights.py`, a tool of its own (it needs the client's map): the height of a creature that stands within 0.6 m
     of a floor is that floor's. Run it after a new import. `SUNK` has the heights of the Dominion's units of step 5 f it
     does not reach (`raise_sunk`, after step 6).

  10. The client writes some names with their plural ("Shard of Aggregor{p:Shards of Aggregor}", text 326933). The extract
     compared whole names, so those creatures have no Creature2 row in it and step 4 left them out. `PLURAL_NAMES` has
     the ones looked up since, with the places step 2 gives their sightings, or step 6 for an object that stands still
     (every sighting of its own); `add_plural_names` puts the unit on each that has none and `still_left_out` takes the
     archive's rows off the `skipped` list. It runs after steps 5 to 8, which are for units the extract does know, and
     before step 9. Left out:
       * Stolen Munitions (36211) at (-22803, -28502), (-22704, -28487) and (-22620, -28407): a platform or a walkway lies
         6 to 19 m over the ground there and nothing tells on which of the two the crate stood.
       * Eldan Maintenance Construct Bay (58829) at (0, 0): the top of a tower 10 m over the ground, and the world's
         origin, so most likely a sighting without a place.
       * Released Aurin (34134): the ghost a Risen Aurin leaves for some seconds as it dies, which the server spawns
         (BezgelorWorld.Scripts.ReleasedExiles); the Released Granok, whose name has no plural, is in `WRONG_ROWS`.

  11. Step 2 takes each creature of the archive by itself. Where the live servers put one of several units on a place,
     each of them was seen there and each got a spawn, and an area with several zone names has one creature for each
     name, so each unit got them more than once. `SHARED_PLACES` has such units with the spawns that stay: step 2's
     rule over the sightings of all of them together gives the places, and a recording how many stand on one.
     `share_places` leaves out the others and puts a spawn that stays on its spot, for units that came to stand in each
     other.

  12. Units an ability makes for a while and the archive typed as plain creatures are left out too (`transient`): the
      Creature2 row's description says so (`TRANSIENT`: "[SUMMON]", "[SPELL]", "[TELEGRAPH]", a leading "(ct)"), or it is
      one of `TRANSIENT_UNITS`. The server makes each when the ability is cast. The check: of the 78,027 captured spawns
      of the other worlds 10 have such a description. A unit a quest step counts stays, and so does what players set up
      and others can use: Settlers' campfires and stations, Soldiers' supply drops, a dance device. It runs before
      step 5: these units have no sightings to give away.
      The same goes for the plants a harvest brings out now and then ("Budding Stoutroot - Harvesting - Farming - Random
      Add"; `HARVEST_ADD`, 20 rows): the archive saw them on the farming nodes, in three of the worlds up to four kinds on
      one. No capture has one, though the captured worlds have some 1,540 farming nodes. They are neutral, so one that
      stands is a yellow dot on the minimap. In Farside's Beryl Forest (1421) four recordings show none within 4 m of 17
      to 28 places each; at Megatech Station in the Crimson Badlands (2997) one shows none where the archive's places
      make 4 to 7. The rest of Farside, 1658 and 2979 were not checked in a recording: there only the description and
      the captures say it. No recording shows what brings one out, and the server never does.

  13. Of the animals of the Beryl Forest that walk more than a quarter did not stand there (`UNSEEN`, `leave_out_unseen`). Four recordings of
      the live game (2014, 2015, 2017 and 2018, both sides) were followed on the minimap, which is north up and has a red
      dot for each hostile unit: 1,622 frames, one a second, each put on the zone's map by its farming icons (to about
      2 m). In each frame every dot went to the nearest of our spawns within 15 m. The check: the Fungal Spores, which do
      not walk, have a dot on 18 of their 19 places, in 78 % of the frames; the other hostile units had one in 27 %, and the
      same ones lacked it in different years. A spawn is left out when it has a dot in less than a fifth of the frames of
      every recording and either two recordings or 100 frames of one have it in view. Rare ones with several places on
      purpose (Maw 62005, Kalifa 50623), the ravenok and the Banespore of the quests there stay. A dot has no name, so
      which kind stood at a place is the archive's word. The attackers of the forest's Soldier holdout (`HOLDOUT_2223`)
      stood round its beacon for good; the holdout brings them itself.
      The same goes for the attackers of Farside's other defence fights (`HOLDOUT_ATTACKERS`: two Soldier missions and five pairs
      of quests, 82 rows, each with what it rests on). Recordings of both sides show nobody at the place of a fight that has
      not begun; of "Skeech Security" (2248, 2349) none was found. Left as they are: the Farside Scrounger (28214) of "Alien
      Ambush" (1565, 1607), which "Aggressive Aliens" counts too and no recording shows missing; what starts a fight (40031, 43720).

Rotation is 0 (the archive has none), the area id 0, the respawn 5 minutes
(the captures' default). The display is the Creature2 display group's entry,
chosen by its weight from the spawn's position (two runs give the same file).

Usage (from the repository root):

    python3 -I tools/spawn_importer/jabbithole_spawns.py EXTRACT.json.gz
    python3 -I tools/spawn_importer/jabbithole_spawns.py EXTRACT.json.gz --world 2979 --zone-name "Star-Comm Basin"

Step 5 reads the client tables (`BezgelorData.DataDir`: BEZGELOR_DATA_DIR, else the default place). It can be run
with steps 6 to 8 and 10 to 13 on the file as it is, without the extract, and changes nothing the second time:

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

# Units an ability makes for a while (step 10): how the Creature2 descriptions call them.
TRANSIENT = re.compile(r"\[(SUMMON|SPELL|TELEGRAPH)\]|^\(ct\)")
# The plants a harvest brings out now and then, as their descriptions call them ("Random Add", "Global Add", "Add").
HARVEST_ADD = re.compile(r"Harvesting - Farming - (?:\w+ )?Add\b")
HARVEST_BASIS = {      # what says so besides the description, by world
    1421: "no capture has one, and four recordings of the Beryl Forest show none standing; the rest of Farside not checked in one",
    2997: "no capture has one, and a recording of Megatech Station shows none standing; the rest not checked in one",
}
# The same, where the description has no such mark.
TRANSIENT_UNITS = {
    33916: "the anchor of a Tether (GameFormula 646)",
    58782: "the anchor of a Storm Tether",
    51942: "the anchor of a Loftite Tether",
    16341: "the base unit of a field a spell lays",
    69390: "the field of a spell (71975)",
    40025: "a mine an ability lays",
    39703: "a mine an ability lays",
    46321: "a construct an ability calls",
    60245: "a swarm an ability calls",
    51021: "the tornado of a boss's ability",
    51075: "an Engineer's bot",
    33854: "an Esper's lantern",
    12014: "a Scientist's scanbot",
}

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


def creature_spawn(spawn_id, candidate, position):
    """A row of `creature_spawns`."""
    return {
        "id": spawn_id,
        "entity_type": entity_type(candidate),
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
    }


def object_spawn(candidate, position):
    """A row of `object_spawns`."""
    return {
        "creature_id": candidate["id"],
        "position": position,
        "rotation": [0.0, 0.0, 0.0],
        "display_info": display(candidate, position),
        "entity_type": entity_type(candidate),
    }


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
                creature_spawns.append(creature_spawn(len(creature_spawns) + 1, candidate, position))
            else:
                object_spawns.append(object_spawn(candidate, position))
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


# Rule d: {world: [(the door's own Creature2, the one of the same name that got its sighting, the WorldLocation2 at the
# door)]}. A door leads where its Creature2 says (objective_teleports.json), so a wrong one leads nowhere or astray.
NAMED_DOORS = {
    # "Ladder to Surface": Keyuri Catacomb's exit (quest 8778). It stood there as an Explorer door of Whitevale.
    # "Dustrunner Hull Door": the door inside each of the two Main Holds ("ExitFromMicro"), not the one outside.
    1421: [(45725, 24926, 37393), (29389, 29385, 22949), (29389, 29385, 22950)],
    # "Enter Drybore Hollow": the second and third entrance. The markers are those of QuestDirection 2011.
    2997: [(36900, 36899, 43860), (36901, 36899, 43851)],
}


# Rule e: {world: [(the boss, the WorldLocation2 of its place)]}. Step 2 keeps every place 25 m from the others.
ONE_PLACE = {
    # Rotter the Undying ("drybore hollow boss"): 43850 is the last marker of QuestDirection 2011. Two of its other
    # places were 3 and 5 m from where the ways into Drybore Hollow end.
    2997: [(37025, 43850)],
    # Augmentor KEL ("Extra Investigations", 7100 and 7101): 26569 is the first marker of their QuestDirection 183. It
    # stood in its room four times, once or twice for each zone name of the lab, and twice where one sighting lies on
    # the surface.
    1658: [(34159, 26569)],
}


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


def dress(s, unit, tables):
    """Makes the spawn `s` one of `unit`, at the place it has."""
    row = tables["creatures"][unit]
    s["creature_id"] = unit
    s["display_info"] = display({"display_infos": tables["displays"](unit)}, s["position"])
    if "faction1" in s:
        if entity_type({"creationTypeEnum": row.get("CreationTypeEnum")}) in CREATURE_TYPES:
            s["entity_type"] = entity_type({"creationTypeEnum": row.get("CreationTypeEnum")})
        s["faction1"] = s["faction2"] = row.get("factionId") or 0


def share_sightings(zone, tables, designed=frozenset()):
    """Step 5 on `zone` (changed in place), but for the `designed` units, which designed_spawns.json or step 7
    (`right_units`) places in this world. Returns [(unit, the unit that had its sightings, rule, how many)]."""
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

    def move(unit, other, taken, rule):
        if taken:
            for s in taken:
                spawns[other].remove(s)
                spawns[unit].append(s)
                dress(s, unit, tables)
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
            dress(s, unit, tables)
            listed.append(s)
            spawns[unit].append(s)
        done.append((unit, other, "a", len(spawns[unit])))

    def others(unit):
        return [c for c in names.get(tables["name"](unit), []) if c != unit and spawns[c]]

    for unit, other, location in NAMED_DOORS.get(zone["world_id"], ()):
        m = tables["locations"].get(location)
        if m and unit in creatures:
            spot = [(m["position0"], m["position2"], MARKER_REACH)]
            move(unit, other, [s for s in spawns[other] if inside(s["position"], spot)], "d")
    for unit, location in ONE_PLACE.get(zone["world_id"], ()):
        m = tables["locations"].get(location)
        # The file has a unit's places busiest first (step 2).
        stays = [s for s in spawns[unit] if m and inside(s["position"], [(m["position0"], m["position2"], m["radius"])])]
        gone = [s for s in spawns[unit] if stays and s is not stays[0]]
        if gone:
            for s in gone:
                spawns[unit].remove(s)
                zone["creature_spawns"].remove(s)
            done.append((unit, unit, "e, left out", len(gone)))
    for units, spots in roles.steps:
        there = {tables["name"](c) for c in units if spawns.get(c) or c in designed}
        for unit, other in [(unit, other) for unit in units for other in others(unit)]:
            if tables["name"](unit) in there:
                continue
            near = [s for s in spawns[other] if inside(s["position"], spots)]
            if twin(unit, other):
                copy(unit, other)
            elif near and not roles.named(other):
                move(unit, other, list(spawns[other]), "b")
            else:
                move(unit, other, [s for s in near if not inside(s["position"], roles.markers.get(other, []))], "b")
            if spawns.get(unit):
                there.add(tables["name"](unit))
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


# Rule f: the worlds of two halves, one for each side. The Crimson Badlands (2997) have such units too, not looked at yet.
TWIN_WORLDS = (1421,)
# Further than this from a unit's own places a sighting is not told to be its. In Farside the furthest that is lies 68 m
# off (Trapped Researcher, 40049); an Experimental Console that no quest names lies 110 m from one.
TWIN_REACH = 100.0
# The names the rule leaves alone, and why.
TWINS_LEFT = {"Lucent": "a hologram that came and went in many places: which of them are spawns is another question"}
BASE_FACTION = {166: DOMINION, 167: EXILE}            # Prerequisite type 250, the player's base faction
CUBE_FACTION = {1: EXILE, 2: DOMINION}                # datacubeFactionEnum (0: both)
EXPERIMENTATION = 22                                  # pathMissionTypeEnum: its object is a PathScientistExperimentation
CHALLENGE_LABEL = re.compile(r"\bch ?(\d+)\b", re.I)  # "Ch954" in a Creature2 row's description
RECEIVER_PLACES = ("WorldLocation2IdReceiver", "worldLocation2IdAltReceiver00", "worldLocation2IdAltReceiver01",
                   "worldLocation2IdAltReceiver02")


class Sides:
    """Whose a unit is by the client's tables."""

    def __init__(self, tables):
        self.tables = tables

    def quest(self, q):
        """The sides that can take a quest."""
        row = self.tables["quests"].get(q or 0)
        if not row:
            return set()
        side = QUEST_FACTION.get(row.get("questPlayerFactionEnum"))
        return {side} if side else {DOMINION, EXILE}

    def gate(self, prerequisite, depth=0):
        """The sides a prerequisite names: by the player's base faction, a quest's state, or another prerequisite."""
        row, found = self.tables.get("prerequisites", {}).get(prerequisite or 0), set()
        for i in range(3) if row and depth < 5 else ():
            kind, comparison, value, thing = (row.get(k + str(i)) for k in (
                "prerequisiteTypeId", "prerequisiteComparisonId", "value", "objectId"))
            if kind == 250 and comparison == 1 and value in BASE_FACTION:
                found.add(BASE_FACTION[value])
            elif kind in (6, 43, 94):
                found |= self.quest(thing)
            elif kind == 11:
                found |= self.gate(thing, depth + 1)
        return found

    def unit(self, c):
        """The one side a unit is for, or None. The first of these that names a side counts: who can see or use it, the
        quests it gives and takes, its datacube, its faction."""
        row = self.tables["creatures"][c]
        gates = [self.gate(v) for k, v in row.items() if k.startswith("prerequisiteId")]
        served = [self.quest(v) for k, v in row.items() if k.startswith(("questIdGiven", "questIdReceive"))]
        cube = self.tables.get("cubes", {}).get(row.get("datacubeId") or 0, {}).get("datacubeFactionEnum")
        for found in (set().union(self.quest(row.get("questAnimStateId")), *gates), set().union(*served),
                      {CUBE_FACTION[cube]} if cube in CUBE_FACTION else set(), {row.get("factionId")} & {DOMINION, EXILE}):
            if found:
                return min(found) if len(found) == 1 else None
        return None


def own_places(world_id, tables, sides):
    """{Creature2: the places (x, z, radius) in the world the client's tables name for it}: the markers of the quest steps
    that count it, but for steps of the other side's quests, where it takes a quest in, its datacube's place, that of the
    path mission whose beacon or experiment it is, that of the challenge its description names, and a Settler depot's."""
    creatures, found = tables["creatures"], collections.defaultdict(list)
    missions, experiments = tables.get("missions", {}), collections.defaultdict(list)
    for m in missions.values():
        if m.get("pathMissionTypeEnum") == EXPERIMENTATION:
            experiments[m.get("objectId")].append(m)

    def add(c, location):
        m = tables["locations"].get(location or 0)
        if c in creatures and m and m["worldId"] == world_id:
            found[c].append((m["position0"], m["position2"], m["radius"]))

    for q in tables["quests"].values():
        for k in ("objective0", "objective01", "objective02", "objective03", "objective04", "objective05"):
            o = tables["objectives"].get(q.get(k) or 0)
            for c in step_units(o, creatures, tables["groups"]) if o else ():
                if sides.unit(c) in sides.quest(q["ID"]):
                    for i in range(4):
                        add(c, o.get("worldLocationsIdIndicator0%d" % i))
    for c, row in creatures.items():
        for k, quest in row.items():
            if k.startswith("questIdReceive") and quest in tables["quests"]:
                for place in RECEIVER_PLACES:
                    add(c, tables["quests"][quest].get(place))
        add(c, tables.get("cubes", {}).get(row.get("datacubeId") or 0, {}).get("worldLocation2Id"))
        add(c, missions.get(row.get("pathMissionIdSoldier") or 0, {}).get("worldLocation2Id00"))
        if row.get("pathScientistExperimentationId"):
            for m in experiments.get(row["pathScientistExperimentationId"], ()):
                add(c, m.get("worldLocation2Id00"))
        for challenge in CHALLENGE_LABEL.findall(row.get("description") or ""):
            add(c, tables.get("challenges", {}).get(int(challenge), {}).get("worldLocation2IdIndicator"))
    for group in tables.get("improvements", {}).values():
        add(group.get("creature2IdDepot"), group.get("worldLocation2IdDisplayPoint"))
    return found


def share_twins(zone, tables):
    """Rule f of step 5 on `zone` (changed in place): a spawn that stands nearer to the places of the other side's unit of
    its name than to its own unit's becomes that unit. Returns [(unit, the unit it was, rule, how many)]."""
    if zone["world_id"] not in TWIN_WORLDS:
        return []
    sides, done = Sides(tables), collections.Counter()
    places, names = own_places(zone["world_id"], tables, sides), collections.defaultdict(list)
    for c in sorted(places):
        if sides.unit(c):
            names[tables["name"](c)].append(c)
    twins = {}
    for name, units in names.items():
        if name and name not in TWINS_LEFT and sorted(sides.unit(c) for c in units) == [DOMINION, EXILE]:
            twins.update({units[0]: units[1], units[1]: units[0]})

    def off(s, c):
        return min(max(0.0, math.hypot(s["position"][0] - x, s["position"][2] - z) - r) for x, z, r in places[c])

    for s in zone["creature_spawns"] + zone["object_spawns"]:
        c = s["creature_id"]
        if c in twins and off(s, twins[c]) < off(s, c) and off(s, twins[c]) <= TWIN_REACH:
            dress(s, twins[c], tables)
            done[twins[c], c] += 1
    return [(unit, other, "f", n) for (unit, other), n in sorted(done.items())]


# Step 6: places where the archive saw objects a quest, path mission or challenge uses, by (world, Creature2). x and z are
# the archive's whole metres (Datacube, https://datacube.nexus). Datacube gives no height, so y is the client's own floor
# there, unless a comment below says otherwise. y is the height of a place step 2 dropped, and tells two places one over
# the other apart (LEVEL_APART). The first two list every place, as many as the mission's count (PathSoldierActivate).
CLOSE_UNITS = {
    # Dustrunner Transit Cage, "RESCUE OP: Exotic Extraterrestrials" (PathMission 1563 and 1676), count 8.
    (1421, 28868): [(3282.0, -738.8, -5709.0), (3295.0, -739.5, -5753.0), (3298.0, -739.6, -5700.0),
                    (3300.0, -738.3, -5690.0), (3305.0, -739.1, -5762.0), (3319.0, -741.5, -5714.0),
                    (3343.0, -739.3, -5709.0), (3351.0, -739.5, -5719.0)],
    # Meteor Masher, "DEMOLITION: Meteor Demolisher" (PathMission 1533 and 1603), count 6.
    (1421, 28729): [(3862.0, -723.8, -5663.0), (3876.0, -727.3, -5660.0), (3924.0, -738.0, -5663.0),
                    (3944.0, -739.4, -5672.0), (3966.0, -743.8, -5709.0), (3976.0, -746.9, -5729.0)],
    # From here on only the places step 2 dropped. A unit that stands on a prop of the map has the prop's height
    # (tools/research/npe/prop_bindings.py then binds it), any other the client's floor, but for the Charge Targets, which hang.
    # Dustrunner Debris, quests 6178 and 6516.
    (1421, 27950): [(3995.0, -737.5, -5440.0)],
    # Charge Target, quests 7927 and 8002 (GitHub #3950): one hangs over each platform of the two walls (map prop
    # PRP_PlayerPaths_Explorer_EldanPlatform_001), and the Charge Retractor flies the player from one to the next. Without
    # these, neighbours on the Exiles' wall lay up to 100 m apart and the retractor reaches 50. The height is the platform's
    # and how far the others hang over theirs: 8.3 m on the Exiles' wall, 5.7 m on the Dominion's (medians). The first two
    # hang over the deck on top, beside the climbing step's marker (WorldLocation2 30659, 32102), at that height over it: a
    # recording of the Exiles' quest has the last shot from the last platform at a target over the deck's edge (4euUaA8luac, 9:40).
    (1421, 38594): [(1447.0, -649.4, -949.0), (1373.0, -651.6, -2109.0),
                    (1432.0, -873.0, -1064.0), (1436.0, -855.9, -1031.0), (1404.0, -841.1, -1016.0),
                    (1404.0, -828.7, -974.0), (1387.0, -813.1, -977.0), (1407.0, -805.0, -981.0),
                    (1430.0, -798.1, -991.0), (1415.0, -781.7, -971.0), (1430.0, -768.7, -989.0),
                    (1415.0, -756.5, -997.0), (1435.0, -737.1, -987.0), (1399.0, -734.5, -995.0),
                    (1436.0, -718.0, -965.0), (1446.0, -697.3, -950.0), (1417.0, -875.6, -1998.0),
                    (1441.0, -843.7, -2062.0), (1424.0, -831.3, -2090.0), (1418.0, -825.1, -2068.0),
                    (1441.0, -815.7, -2089.0), (1399.0, -800.7, -2070.0), (1428.0, -792.4, -2081.0),
                    (1413.0, -784.3, -2092.0), (1394.0, -772.2, -2073.0), (1416.0, -759.1, -2066.0),
                    (1421.0, -748.2, -2094.0), (1399.0, -728.2, -2057.0), (1391.0, -720.6, -2092.0),
                    (1380.0, -699.9, -2103.0)],
    # Farside Target Dummy, challenge 442.
    (1421, 30002): [(2204.0, -603.9, -5859.0), (2259.0, -553.5, -6010.0), (2361.0, -613.0, -5303.0),
                    (2397.0, -478.0, -5215.0), (2474.0, -623.5, -5224.0), (2626.0, -468.2, -5870.0),
                    (2631.0, -467.8, -5869.0), (2682.0, -625.6, -5179.0), (2730.0, -625.9, -5217.0),
                    (2739.0, -625.9, -5200.0), (2742.0, -398.8, -5988.0), (2745.0, -391.5, -5887.0),
                    (2747.0, -395.8, -5906.0), (2844.0, -563.5, -5301.0), (2892.0, -529.5, -5285.0),
                    (2944.0, -456.0, -5332.0), (2957.0, -458.5, -5306.0), (3918.0, -622.2, -5710.0),
                    (3931.0, -619.9, -5727.0), (3931.0, -615.5, -5710.0), (3952.0, -598.2, -5671.0),
                    (3969.0, -605.2, -5713.0)],
    # Tanglevine Cage Door, quests 7732 and 7733.
    (1421, 38508): [(1064.0, -957.4, -1490.0), (1064.0, -955.7, -1566.0), (1083.0, -956.2, -1596.0)],
    # Bio-Analysis Conduit, quest 7920.
    (1421, 38539): [(1546.0, -933.7, -1113.0)],
    # Hydro-Analysis Conduit, quest 7921.
    (1421, 38540): [(1432.0, -931.6, -1119.0), (1443.0, -934.0, -1112.0)],
    # Geo-Analysis Conduit, quest 7918.
    (1421, 38541): [(1632.0, -935.0, -1074.0), (1646.0, -931.9, -1079.0)],
    # Rogue Caretaker Node, quests 7939 and 8005.
    (1421, 38620): [(4808.0, -981.2, -1255.0)],
    # Dried Mud, quests 7740 and 7741.
    (1421, 38665): [(4003.0, -940.2, -1359.0), (4150.0, -932.6, -1500.0), (4190.0, -931.6, -1617.0)],
    # Pell Control Point, quests 7941 and 8007.
    (1421, 38667): [(4396.0, -741.6, -1540.0), (4403.0, -741.6, -1568.0), (4411.0, -765.1, -1531.0),
                    (4413.0, -744.9, -1593.0), (4432.0, -776.9, -1582.0), (4434.0, -764.5, -1536.0),
                    (4438.0, -742.8, -1556.0), (4443.0, -767.0, -1508.0), (4448.0, -750.6, -1541.0),
                    (4471.0, -752.8, -1539.0)],
    # Fresh Crystal, quest 7874.
    (1421, 38816): [(4422.0, -944.4, -1191.0)],
    # Stolen Supplies, quests 7068 and 7069: every place the archive saw but the three round the signal flare
    # (WorldLocation2 26467 to 26469), where the holdout's own crates (34061) stand.
    (1658, 34055): [(-28130.0, -725.5, -29208.0), (-28087.0, -728.5, -29283.0), (-28085.0, -730.5, -29190.0),
                    (-28066.0, -724.4, -29289.0), (-28048.0, -732.5, -29190.0), (-28025.0, -729.5, -29232.0),
                    (-28019.0, -724.5, -29282.0), (-28002.0, -724.6, -29236.0), (-27971.0, -711.8, -29202.0),
                    (-27958.0, -710.6, -29213.0), (-27804.0, -706.5, -29251.0), (-27787.0, -707.5, -29309.0),
                    (-27781.0, -707.5, -29223.0), (-27770.0, -720.5, -29281.0), (-27757.0, -717.8, -29298.0),
                    (-27756.0, -708.5, -29335.0), (-27749.0, -719.5, -29272.0), (-27707.0, -714.5, -29230.0),
                    (-27701.0, -709.5, -29355.0), (-27672.0, -709.5, -29248.0)],
    # Lopp Dirt Mound, path mission 2277.
    (1421, 39437): [(3906.0, -929.1, -1443.0), (4218.0, -916.9, -1346.0)],
    # Elemental Heart, challenge 659 (the Exiles' lab).
    (1421, 39638): [(1308.0, -929.1, -1129.0), (1319.0, -924.7, -1159.0), (1688.0, -925.9, -1009.0),
                    (1700.0, -930.6, -1053.0)],
    # Elemental Heart, challenge 661 (the Dominion's lab).
    (1421, 39656): [(1602.0, -928.1, -2004.0)],
    # Infused Willoweep, challenge 673.
    (1421, 39767): [(1799.0, -914.1, -1342.0), (1867.0, -932.1, -1287.0), (1886.0, -924.0, -1666.0),
                    (1923.0, -932.6, -1278.0)],
    # Vita-Injection Conduit, quest 7995.
    (1421, 39897): [(1569.0, -936.8, -1942.0)],
    # Aqua-Injection Conduit, quest 7996.
    (1421, 39898): [(1446.0, -939.7, -1975.0), (1455.0, -938.6, -1987.0)],
    # Terra-Injection Conduit, quest 7993.
    (1421, 39899): [(1638.0, -931.5, -1966.0), (1652.0, -927.6, -1960.0)],
    # Exile Mine, quest 7079.
    (1658, 34017): [(-28310.0, -742.9, -29019.0), (-28300.0, -743.0, -29112.0), (-28297.0, -742.2, -29137.0),
                    (-28272.0, -744.2, -29013.0), (-28261.0, -739.1, -29146.0), (-28257.0, -735.9, -28976.0),
                    (-28235.0, -740.8, -29097.0), (-28228.0, -741.4, -29057.0), (-28206.0, -736.1, -29123.0),
                    (-28189.0, -738.0, -29058.0), (-28173.0, -732.6, -29112.0)],
    # Dominion Mine, quest 7080.
    (1658, 34018): [(-28687.0, -741.5, -29102.0), (-28603.0, -739.4, -29177.0), (-28566.0, -738.6, -29048.0),
                    (-28540.0, -746.6, -29102.0), (-28534.0, -747.1, -29126.0)],
    # Strain Growth, challenge 1090.
    (2979, 59683): [(141.0, -1091.0, 17.0), (142.0, -1076.7, -125.0), (167.0, -1080.9, 101.0),
                    (170.0, -1073.1, -17.0), (232.0, -1079.0, 91.0), (239.0, -1078.2, 122.0),
                    (311.0, -1052.0, 48.0)],
    # Ikthian Incubator Controls, quest 9387.
    (2979, 64950): [(-74.0, -1069.8, 290.0)],
    # Toxic Egg, quests 7453 and 7456.
    (2997, 36128): [(-22152.0, -986.9, -27649.0), (-22144.0, -988.2, -27617.0), (-22138.0, -990.8, -27533.0),
                    (-22137.0, -988.6, -27588.0), (-22111.0, -965.8, -27607.0), (-22107.0, -989.8, -27635.0),
                    (-22106.0, -965.6, -27617.0), (-22105.0, -990.8, -27576.0), (-22104.0, -990.9, -27663.0),
                    (-22071.0, -993.6, -27553.0), (-22063.0, -993.9, -27621.0)],
    # Marked Location, quests 7465 and 7469.
    (2997, 36152): [(-22098.0, -990.6, -28003.0), (-22047.0, -990.3, -27906.0), (-21955.0, -995.4, -28109.0),
                    (-21922.0, -995.2, -28155.0), (-21887.0, -996.2, -28126.0), (-21874.0, -993.4, -28105.0),
                    (-21868.0, -994.2, -28172.0)],
    # Dreg Grill, quests 7446 and 7447.
    (2997, 36237): [(-22137.0, -990.2, -27969.0), (-22101.0, -991.6, -27990.0), (-22098.0, -991.9, -27947.0),
                    (-22063.0, -993.0, -27953.0), (-21927.0, -995.4, -28130.0), (-21806.0, -992.6, -28162.0)],
    # Waterlogged Victim, quests 7455 and 7458.
    (2997, 36526): [(-21869.0, -999.0, -27565.0), (-21866.0, -999.4, -27662.0), (-21809.0, -998.6, -28347.0),
                    (-21779.0, -998.4, -27489.0), (-21773.0, -999.0, -27455.0), (-21757.0, -998.8, -28301.0),
                    (-21755.0, -997.9, -28133.0), (-21752.0, -997.9, -28262.0), (-21739.0, -998.4, -28101.0),
                    (-21727.0, -998.2, -27987.0), (-21724.0, -999.5, -28227.0)],
    # Sticky Supplies, challenge 601.
    (2997, 36865): [(-22239.0, -986.9, -27670.0), (-22237.0, -985.4, -27702.0), (-22209.0, -989.0, -27661.0),
                    (-22198.0, -983.2, -27600.0), (-22196.0, -988.1, -27656.0), (-22183.0, -988.3, -27670.0),
                    (-22159.0, -986.4, -27690.0), (-22148.0, -989.8, -27537.0), (-22146.0, -984.4, -27648.0),
                    (-22132.0, -990.2, -27538.0), (-22127.0, -988.1, -27623.0), (-22114.0, -965.8, -27613.0),
                    (-22090.0, -992.9, -27642.0), (-22083.0, -993.0, -27562.0), (-22058.0, -991.7, -27605.0),
                    (-22018.0, -995.1, -27632.0)],
    # Derelict Silo Egg, quests 6157 and 6461.
    (1421, 27378): [(5338.0, -459.2, -11956.0), (5343.0, -459.4, -11950.0), (5344.0, -459.2, -11957.0),
                    (5350.0, -459.2, -11958.0), (5350.0, -459.1, -11952.0), (5354.0, -457.9, -11946.0),
                    (5355.0, -458.6, -11952.0), (5359.0, -459.0, -11960.0), (5360.0, -458.2, -11954.0),
                    (5361.0, -459.2, -11981.0), (5361.0, -459.2, -11976.0), (5363.0, -458.9, -11964.0),
                    (5364.0, -459.1, -11970.0), (5366.0, -459.2, -11976.0), (5367.0, -459.2, -11981.0),
                    (5367.0, -457.9, -11951.0), (5368.0, -458.4, -11963.0), (5370.0, -459.0, -11970.0),
                    (5374.0, -459.2, -11995.0), (5374.0, -459.2, -11975.0), (5374.0, -458.2, -11961.0),
                    (5378.0, -459.2, -11984.0), (5382.0, -459.2, -11992.0), (5382.0, -458.4, -12006.0),
                    (5386.0, -459.2, -11998.0), (5387.0, -458.5, -12010.0), (5388.0, -459.2, -11986.0),
                    (5393.0, -459.2, -12009.0), (5399.0, -459.2, -12014.0), (5400.0, -459.2, -11984.0),
                    (5403.0, -459.2, -12005.0), (5405.0, -459.2, -11994.0), (5406.0, -459.2, -12018.0),
                    (5406.0, -459.2, -11999.0), (5406.0, -459.2, -11988.0), (5409.0, -459.2, -12006.0),
                    (5410.0, -459.2, -11992.0), (5410.0, -459.2, -11983.0), (5411.0, -459.2, -11999.0),
                    (5415.0, -459.2, -12005.0), (5433.0, -459.2, -11962.0), (5451.0, -459.2, -11970.0),
                    (5452.0, -459.2, -11963.0), (5454.0, -459.2, -11955.0), (5588.0, -458.9, -11955.0),
                    (5596.0, -459.2, -11973.0), (5596.0, -459.1, -11948.0), (5603.0, -459.2, -11949.0),
                    (5694.0, -459.2, -11965.0), (5964.0, -459.2, -11638.0), (5974.0, -459.2, -11729.0),
                    (5977.0, -459.2, -11733.0), (5979.0, -459.2, -11724.0), (5982.0, -459.2, -11736.0),
                    (5982.0, -459.2, -11730.0), (5987.0, -459.2, -11734.0), (5987.0, -459.2, -11725.0),
                    (5988.0, -459.2, -11749.0), (5989.0, -459.2, -11742.0), (5992.0, -459.2, -11736.0),
                    (5993.0, -459.2, -11746.0), (5995.0, -458.9, -11684.0), (5996.0, -459.2, -11702.0),
                    (5999.0, -459.2, -11698.0), (5999.0, -459.1, -11691.0), (6000.0, -459.2, -11677.0),
                    (6002.0, -459.2, -11704.0), (6002.0, -459.2, -11684.0), (6003.0, -459.2, -11694.0),
                    (6004.0, -459.2, -11699.0), (6006.0, -459.2, -11686.0), (6008.0, -459.2, -11707.0),
                    (6008.0, -459.2, -11680.0), (6009.0, -459.2, -11702.0), (6009.0, -459.2, -11675.0),
                    (6011.0, -459.2, -11713.0), (6011.0, -459.2, -11685.0), (6014.0, -459.2, -11707.0),
                    (6014.0, -459.2, -11702.0), (6014.0, -459.2, -11680.0), (6016.0, -459.2, -11685.0),
                    (6018.0, -459.2, -11700.0), (6018.0, -459.2, -11677.0), (6020.0, -459.2, -11704.0),
                    (6020.0, -459.2, -11689.0), (6021.0, -459.2, -11683.0), (6025.0, -459.2, -11699.0),
                    (6025.0, -459.2, -11690.0), (6026.0, -459.2, -11684.0), (6028.0, -459.2, -11705.0),
                    (6029.0, -459.2, -11694.0)],
    # Datacube Fragment, quests 7718 and 7719.
    (1421, 38409): [(1076.0, -956.8, -1638.0), (1084.0, -962.8, -1447.0), (1102.0, -958.0, -1682.0),
                    (1106.0, -963.0, -1534.0), (1131.0, -965.1, -1693.0), (1147.0, -961.9, -1797.0),
                    (1148.0, -967.6, -1559.0), (1157.0, -967.9, -1551.0), (1166.0, -965.1, -1610.0),
                    (1175.0, -964.7, -1404.0), (1179.0, -964.1, -1626.0), (1189.0, -962.6, -1754.0),
                    (1194.0, -968.9, -1536.0), (1204.0, -964.0, -1564.0), (1245.0, -963.3, -1402.0),
                    (1248.0, -960.5, -1692.0)],
    # Skeech Remains, quests 7720 and 7721.
    (1421, 38413): [(1049.0, -957.3, -1468.0), (1083.0, -958.1, -1631.0)],
    # Damaged Scanbot of the Dominion, quest 8001. A recording of 2018 has the minimap's mark of one on both places
    # (https://www.youtube.com/watch?v=5VBcHQuKVWI&t=2443, 40:43 to 43:57).
    (1421, 39961): [(1252.0, -953.0, -1806.0), (1257.0, -951.2, -1838.0)],
    # Damaged Scanbot, quest 7926.
    (1421, 38555): [(1265.0, -919.9, -1092.0), (1326.0, -921.4, -1010.0), (1365.0, -932.6, -1046.0)],
    # Concentrated Primal Life, quests 7856 and 7857.
    (1421, 38626): [(1857.0, -911.5, -1551.0), (1896.0, -924.9, -1670.0), (1928.0, -925.6, -1771.0),
                    (1928.0, -925.4, -1615.0), (1999.0, -918.2, -1333.0)],
    # Flamewalker Relic, quests 7947 and 8013.
    (1421, 38702): [(4767.0, -934.2, -1576.0), (4849.0, -903.0, -1538.0), (4933.0, -854.2, -1492.0),
                    (4937.0, -870.2, -1537.0), (4937.0, -859.3, -1510.0), (4954.0, -862.1, -1475.0),
                    (4963.0, -859.0, -1471.0), (4963.0, -857.4, -1491.0), (4983.0, -768.7, -1515.0),
                    (4984.0, -851.6, -1494.5), (5001.0, -765.7, -1535.0), (5004.0, -757.4, -1554.0)],
    # Lost Relic, quest 7878, and the Dominion's, quest 7879.
    (1421, 38862): [(4187.0, -934.3, -1134.0), (4210.0, -920.8, -1292.0), (4260.0, -940.4, -1202.0),
                    (4263.0, -928.8, -1274.0), (4409.0, -941.2, -1091.0), (4494.0, -939.2, -1115.0),
                    (4502.0, -943.7, -1235.0), (4507.0, -942.9, -1140.0), (4522.0, -943.1, -1247.0)],
    (1421, 40033): [(4452.0, -957.6, -1962.0), (4559.0, -951.2, -1838.0)],
    # Abandoned Supplies, path mission 2310.
    (1421, 39632): [(3950.0, -928.4, -1377.0), (3998.0, -940.4, -1371.0)],
    # Primal Ragethorn, quests 7858 and 7859.
    (1421, 44283): [(1842.0, -918.5, -1664.0), (2050.0, -896.2, -1592.0)],
    # Dirt Mound, quest 8778.
    (1421, 45516): [(3822.0, -1304.7, -1359.0), (3830.0, -1305.9, -1312.0), (3831.0, -1305.3, -1335.0),
                    (3843.0, -1305.8, -1318.0), (3853.0, -1303.8, -1353.0), (3867.0, -1303.7, -1359.0),
                    (3872.0, -1304.0, -1340.0), (3873.0, -1307.7, -1320.0), (3897.0, -1304.6, -1356.0),
                    (3951.0, -1288.2, -1447.0), (3982.0, -1282.6, -1393.0), (3983.0, -1288.5, -1430.0),
                    (3997.0, -1287.8, -1419.0), (4000.0, -1287.1, -1442.0), (4003.0, -1277.8, -1376.0),
                    (4011.0, -1286.0, -1449.0), (4015.0, -1277.6, -1361.0), (4016.0, -1277.2, -1391.0),
                    (4026.0, -1285.5, -1416.0), (4027.0, -1287.1, -1401.0), (4033.0, -1283.0, -1445.0),
                    (4039.0, -1284.0, -1426.0), (4042.0, -1287.3, -1387.0), (4049.0, -1280.8, -1443.0),
                    (4053.0, -1287.9, -1379.0), (4065.0, -1288.3, -1321.0), (4074.0, -1288.6, -1328.0),
                    (4074.0, -1287.8, -1396.0), (4074.0, -1279.2, -1432.0), (4075.0, -1283.8, -1419.0),
                    (4076.0, -1288.2, -1380.0), (4112.0, -1288.4, -1336.0)],
    # Spigo's Datachron, path missions 1650 and 1655.
    (1421, 46043): [(3392.0, -841.8, -5823.0), (3399.0, -842.0, -5829.0)],
    # Cold Survival Kit, quests 7087 and 7089.
    (1658, 34078): [(-28887.0, -685.1, -28815.0), (-28842.0, -700.4, -28862.0), (-28831.0, -688.6, -28805.0),
                    (-28709.0, -687.5, -28882.0), (-28611.0, -736.3, -29024.0), (-28331.0, -705.9, -28761.0),
                    (-28326.0, -723.3, -28889.0), (-28326.0, -717.4, -28803.0), (-28319.0, -714.4, -28845.0),
                    (-28276.0, -724.1, -28869.0), (-28198.0, -724.6, -28864.0)],
    # Eldan Pylon, quests 7070 and 7071.
    (1658, 34079): [(-27771.0, -720.0, -29269.0), (-27763.0, -707.1, -29254.0)],
    # Ammunition Crate, quests 7093 and 7094.
    (1658, 34101): [(-28859.0, -699.2, -28888.0), (-28856.0, -695.1, -28901.0), (-28822.0, -710.8, -28969.0),
                    (-28820.0, -705.8, -28887.0), (-28811.0, -697.9, -28846.0), (-28767.0, -720.1, -28962.0),
                    (-28738.0, -729.2, -29004.0), (-28712.0, -734.1, -29006.0), (-28702.0, -738.0, -29030.0),
                    (-28674.0, -735.6, -28993.0), (-28388.0, -717.5, -28864.0), (-28371.0, -718.2, -28830.0),
                    (-28345.0, -719.2, -28841.0), (-28313.0, -721.6, -28869.0), (-28292.0, -714.5, -28858.0),
                    (-28283.0, -720.5, -28787.0), (-28281.0, -720.6, -28846.0), (-28275.0, -722.4, -28892.0),
                    (-28261.0, -724.7, -28882.0), (-28254.0, -723.9, -28843.0), (-28240.0, -720.1, -28812.0),
                    (-28196.0, -724.9, -28846.0)],
    # Medical Supplies, quests 7093 and 7094.
    (1658, 34102): [(-28645.0, -745.0, -29144.0), (-28581.0, -737.6, -29031.0), (-28570.0, -745.5, -29100.0),
                    (-28465.0, -751.5, -29272.0), (-28428.0, -750.7, -29223.0), (-28394.0, -751.3, -29249.0),
                    (-28296.0, -741.1, -29279.0), (-28277.0, -742.8, -29116.0), (-28163.0, -732.6, -29070.0)],
    # Landing Site Security Cam, quest 7085.
    (1658, 34177): [(-28633.0, -722.1, -28931.0)],
    # Ikthian Vent, quest 9374.
    (2979, 59001): [(-198.0, -1076.9, 213.0), (-118.0, -1069.9, 303.0), (-114.0, -1078.2, 260.0),
                    (-97.0, -1089.1, 151.0), (-75.0, -1068.4, 276.0), (-74.0, -1089.6, 180.0),
                    (-40.0, -1079.4, 259.0), (-32.0, -1079.4, 279.0), (-16.0, -1085.0, 162.0),
                    (8.0, -1070.4, 297.0)],
    # Blighted Corruption, quest 9951.
    (2979, 59038): [(-63.0, -1082.0, -61.0)],
    # Tainted Stalk, quest 9951.
    (2979, 59329): [(-148.0, -1086.6, -111.0), (-89.0, -1077.1, -82.0)],
    # Salvaged Tech, quest 7498.
    (2997, 36516): [(-22969.0, -995.1, -27326.0)],
}
SAME_PLACE = 1.5    # a spawn this near (seen from above) is the unit of that place, unless LEVEL_APART says otherwise
LEVEL_APART = 20.0      # two places one over the other, this far apart in height, are two (the Charge Targets of a wall)


# Step 9 is for creatures, and for a floor within 0.6 m. These are the other units rule f gave the Dominion that lay under
# their floor: {(world, Creature2): {(x, z): the client's floor there}} (tools/placement_check/geometry.py).
SUNK = {
    (1421, 29138): {(3997.0, -5790.0): -720.1},                                     # a Soldier's beacon
    (1421, 40033): {(4442.0, -1857.0): -930.0, (4482.0, -1883.0): -945.9, (4512.0, -1928.0): -941.9},     # Lost Relic
    (1421, 43880): {(4781.0, -1713.0): -987.0},                                     # Pell Barrel
    (1421, 45271): {(3123.0, -2019.0): -714.9, (3160.0, -2018.0): -724.9},          # Fire Mote, on the ramps of the hall
    (1421, 49451): {(4079.0, -1961.0): -725.1},                                     # Scientist Microscope
    (1421, 54207): {(4690.0, -1948.0): -974.1},                                     # DATACUBE: Problematic Prototype
}


def raise_sunk(zone, sunk=SUNK):
    """Puts the spawns of SUNK on their floor (`zone` is changed in place). Returns how many it moved."""
    moved = 0
    for s in zone["creature_spawns"] + zone["object_spawns"]:
        x, y, z = s["position"]
        floor = sunk.get((zone["world_id"], s["creature_id"]), {}).get((x, z), y)
        if floor != y:
            s["position"] = [x, floor, z]
            moved += 1
    return moved


# Step 7: the units step 3 took the wrong Creature2 row of the archive's name for: (world, wrong row, the right one or
# None when it is no standing unit or [(unit, place)] when several share the name, the part of the world as (min z,
# max z), why).
WRONG_ROWS = [
    (1421, 9875, None, None, "a crate by the holdout markers of 7744 and 7745 (13,523 health; 9875 is level 1)"),
    (1421, 10470, [(29787, (4349.4, -709.6, -5615.4)), (29788, (4025.8, -722.5, -5275.1)),
                   (53949, (5888.1, -496.6, -4846.6)), (53950, (5353.5, -496.6, -4451.4))], None,
     "the archive's terminals are all named \"Transmat Terminal\"; 10470 is the Northern Wilds' and binds nowhere. The four "
     "units of Farside name their places themselves (BindPoint 40, 41, 54, 55): Touchdown Site Bravo, Sovereign's "
     "Landing, Walker's Landing and Virtue's Landing. Each stands on the Eldan gate of the map 1.3 to 2.0 m from its "
     "sighting, as every captured terminal does"),
    (1421, 45161, 45961, (-2976.0, 0.0), "\"Meteorite Fall - Farside - Tract 1\"; 45161 is Tract 2's, the moon's"),
    (1421, 39638, 39656, (-2976.0, -1500.0), "challenge 661's own Elemental Heart, in and round the Dominion's lab"),
    (1421, 28961, 37918, (-1281.0, -1279.0), "the boards of Farside are all named \"Bounty Board\"; this one stands in the "
     "Exiles' camp where \"WANTED: Big Graw\" (7734) is handed in, and 28961 is the second tract's, on the moon"),
    (1421, 28961, 37919, (-1840.0, -1838.0), "the same: in the Dominion's camp where \"WANTED: Big Graw\" (7735) is handed in"),
    (1421, 28961, 37920, (-1171.0, -1169.0), "the same: in the Exiles' camp where \"WANTED: Gritmaw\" (7948) is handed in"),
    (1421, 28961, 37921, (-1966.0, -1964.0), "the same: in the Dominion's camp where \"WANTED: Gritmaw\" (8014) is handed in"),
    (1421, 28961, 29129, (-5391.0, -5389.0), "the Dominion's board of the second tract, in Warbringer's Break, their camp"),
    (1421, 28961, 29129, (-5225.0, -5223.0), "the same, in Sovereign's Landing: the client's Settler mission 3003 names this place "
     "for its jobs 6445 and 6447, so tools/designed_spawns no longer stands it beside Deathclaw, whom 6445 has killed"),
    (1421, 28961, 29129, (-7188.0, -7186.0), "the same, at the Dominion's post of the Ravenous Ravine"),
    (1421, 28961, 37918, (-1065.0, -1063.0), "the Exiles' hub of the first tract: the client's Settler mission 2324 names this "
     "place, Cascade Cliffs and Camp Flameward for 7734 and 7948, which 37918 and 37920 offer alike"),
    (1421, 28961, 37919, (-2051.0, -2049.0), "the Dominion's hub of the first tract: mission 2325 does so for 7735 and 8014, "
     "which 37919 and 37921 offer alike"),
    (1421, 38593, 39970, (-2100.0, -2050.0), "the Eldan Cache on the Dominion's wall is that of \"The Observer's Terrace\" "
     "(8002, objective 14492); 38593 is the Exiles' (7927, objective 14167), and both have one name"),
    (1421, 38552, 38219, (-2127.0, -2118.0), "the consoles of Alpha Complex are all named \"Experimental Console\"; this pair, at "
     "the edge of the two platforms of the Dominion's half, offers \"Primal Empowerment\" (7999). Each stands 1 m from a map prop "
     "of its own model, which the pillars do not have (prop_bindings.json), and a recording shows the quest taken there "
     "(https://www.youtube.com/watch?v=5VBcHQuKVWI&t=2479)"),
    (1421, 38552, 39940, (-2153.0, -2151.0), "the same: one of the two pillars 7999 counts, \"south\" in the "
     "client's table. Which one is south is derived: the quest's TargetGroup (8123) and its markers (WorldLocation2 32078, "
     "32079) both have two entries, taken in their order"),
    (1421, 38552, 39941, (-2145.0, -2143.0), "the same: the other pillar, \"north\" (32078)"),
    (1421, 38552, 38554, (-935.0, -932.0), "the same on the Exiles' side: the pair at the edge of the platforms offers 7924 "
     "(the same map props, and https://www.youtube.com/watch?v=4euUaA8luac&t=666)"),
    (1421, 38552, 38553, (-907.0, -905.0), "the same: \"north\" of 7924's two pillars (32085), by the order of "
     "TargetGroup 8114; \"south\", at (1269, -909), is 38552's own"),
    (1421, 38220, 38221, (-2032.0, -2030.0), "the Destroyed Scanbot of the Dominion's half offers \"Scuttled Scanbots\" "
     "(8001), and a recording shows it taken there (https://www.youtube.com/watch?v=5VBcHQuKVWI&t=2440)"),
    (1421, 27982, 29572, (-5881.0, -5879.0), "\"Q6494\", the Dominion's Human Prisoner, 5.6 m from that quest's marker (22807); "
     "27982 is that of the Exiles' 6162"),
    (1421, 28802, None, (-5368.0, -5366.0), "the chest of the Exiles' 6167 at the marker (23104) of the Dominion's 6499, whose own "
     "four stand round it: the archive cannot tell them apart"),
    (1421, 59135, 59137, (-2027.0, -2025.0), "Amita of the scene with Raju: \"Dominion\" in the client's description, 59135 is the "
     "Exiles'. The scene stands once in each half, and no table gives it a place"),
    (1421, 59136, 59138, (-2027.0, -2025.0), "Raju, the same"),
    (1421, 38224, 38227, (-1734.0, -1732.0), "the Eldan Security Console in the Dominion's half: \"Dominion\" in the client's "
     "description, 38224 is the Exiles'. No quest counts either, and the archive saw one only here"),
    (1421, 29824, [(29824, (3435.0, -724.5, -5661.0)), (28870, (3441.0, -723.2, -5674.0))], None,
     "the two beacons of \"RESCUE OP: Exotic Extraterrestrials\" stand 14 m apart, the Dominion's (mission 1676) and the Exiles' "
     "(1563), each on its own mission's marker; the archive saw one of the name on both places, and step 2 made one spawn of them"),
    (1421, 54513, [(54513, (2934.0, -713.4, -1110.0)), (54514, (2937.0, -713.4, -1112.0)),
                   (54515, (2938.0, -713.4, -1106.0)), (54517, (2893.0, -714.8, -2057.0)),
                   (54518, (2894.0, -714.7, -2053.0)), (54519, (2898.0, -714.6, -2057.0))], None,
     "Bio-Dome Expedition Gear: the three units quest 8791 counts and the three of 8792, on the three places the "
     "archive saw in each camp; which of the three stands on which place is a guess"),
    (1421, 30053, None, None, "\"M1570 M1572 - Burrow - Soldier\": the burrows the wave defences of 1570 and 1572 bring; "
                              "all seven stood on their places"),
    (1421, 44497, None, None, "\"M1570 M1572 - Derelict Squirg Boss\": the boss of the same, all eight round the two beacons"),
    (1421, 28903, None, (-11971.5, -11970.5), "the Exiles' beacon of 1570 at the place of the Dominion's (28904, 1572): its own "
     "is at (5644, -11970), and its burrows are 130 m from this one"),
    (1421, 27986, None, (-6110.0, -6030.0), "Vicious Vlogg on his way to Spigo (6182 and 6472): the archive saw the escort's "
     "unit 28108 under the name of 6180's hostile one, at the stops of the two ways, Spline2 7817 and 8062; "
     "BezgelorWorld.Scripts.BringingBackTheBounty walks him"),
    (1421, 28119, None, None, "\"Darkspur Doubledealer\" at the same stops: the escort's ambushes, which its script brings"),
    (1421, 28120, None, (-6095.0, -5990.0), "\"Darkspur Swindler\" there: the same; those of the two holds "
     "are the attackers of \"Element of Surprise\" (`HOLDOUT_ATTACKERS`)"),
    (1421, 28309, None, (-6100.0, -5970.0), "\"Multi Explosive Trap\" at the same stops: the escort's; those of 6178 stay"),
    (1421, 28483, None, None, "\"Darkspur Destroyerbot\", the escort's boss, which its script brings"),
    (1421, 28493, None, None, "\"Battlebot Trap - Q6182\": the boss's traps, the same"),
    (1421, 28494, None, None, "\"Battlebot Flamethrower\" at the second stop of each way: the escort's, the same"),
    (2997, 36353, None, None, "\"Q7464 Target - Holdout\": an attacker of the wave defence of 7464, which brings it"),
    (2997, 36360, None, None, "\"Q7464 Target - Holdout\": the same"),
    (2997, 36361, None, None, "\"Q7464 Target - Holdout\": the same"),
    (2997, 36363, None, None, "\"Q7468 Target - Holdout\": an attacker of the wave defence of 7468, which brings it"),
    (2997, 36364, None, None, "\"Q7468 Target - Holdout\": the same"),
    (2997, 36365, None, None, "\"Q7468 Target - Holdout\": the same"),
    (1658, 34061, None, None, "\"stolen supplies - frozen dinners holdout\": the crates the wave defence of 7068 and "
                              "7069 brings; the archive saw the quest's own (34055) under the same name"),
    (1658, 33997, None, None, "the Rime Hide Scroungers are the attackers of the same defence: all four places lie within "
                              "55 m of its flare"),
    (2997, 36412, 36985, (-28100.0, -28000.0), "\"Rations Flare 2\" of 7442 and 7443, which the archive merged with the "
     "first by its name: a recording of the thieves' holdout (event 388) is at the western flare, and that event's crates "
     "(37015) are \"Holdout 2\""),
    (2997, 36399, None, None, "\"Holdout\": an attacker of the wave defences of 7442 and 7443, which bring it"),
    (2997, 36400, None, None, "\"Holdout\": the same"),
    (2997, 36401, None, None, "\"Holdout\": the same"),
    (2997, 36402, None, None, "\"Holdout\": the same"),
    (2997, 36403, None, None, "\"Daily Rations - Holdout\": the crates the same defences bring"),
    (2997, 36379, None, None, "\"Q7488_SurgeBeacon\": the beacon a player has placed (BezgelorWorld.Scripts.SurgeBeacons); a "
                              "recording shows none on either overlook before the use"),
    (1421, 27759, None, None, "\"Vicious Vlogg's Ship\" of 6181 and 6518: the archive saw it in flight, along the client's "
                              "Spline2 7889 and 7893, up to 330 m over the ground; it flies for each player who chases it "
                              "(BezgelorWorld.Scripts.LightTheSky)"),
    (1421, 28239, None, (-6200.0, -6050.0), "the ship that gives 6181 and 6518: these eight sightings lie in the air "
     "along Spline2 7888; recordings (see BezgelorWorld.Scripts.LightTheSky) show one, on the ground at the ninth"),
    (2979, 59013, None, None, "\"Enraged Elemental - Q9374\": what a player's opening of an Ikthian Vent lets out "
                              "(BezgelorWorld.Scripts.AquaHysteria); a recording shows none standing round the vents"),
    (2979, 59003, None, None, "the Aquaplasm Sample, which the vent's spell (69530) puts over it for 6 s: all 18 were seen "
                              "over vents, 22.5 to 24 m up"),
    (2979, 59007, None, None, "the Ikthian Geyser, which the same spell puts on the vent for 30 s"),
    (2979, 53480, None, None, "the adventure hub's 70221, which tools/designed_spawns puts on quest 9956's four "
                              "markers, where the archive saw them; 53480 is the Thayd sim core's"),
    (2979, 58865, None, None, "the Eldan Support Construct a Scientist's scan of a bay (58829) brings for five seconds "
                              "(BezgelorWorld.Scripts.StationOptimization): all eight places are bays', and recordings "
                              "show none on a bay before its scan"),
    (1658, 34133, None, None, "the ghost a Risen Granok (33978) leaves for some seconds as it dies "
                              "(BezgelorWorld.Scripts.ReleasedExiles): the archive's sightings lie round the Risen's places, "
                              "and recordings show none where no Risen has just died"),
    (1421, 40345, 45813, None, "\"Farside - 1 - Alpha Complex - Dominion - Warbot\"; 40345 is the enemy of a housing challenge "
     "and attacked the Dominion's own players in their camp"),
    (1421, 40344, 45815, None, "the same in the Exiles' half of the Alpha Complex: \"Alpha Complex - Exile - Warbot\""),
    (1421, 51913, 51914, (-5195.0, -5193.0), "Sovereign's Landing is the Dominion's: their Appearance Modificator, of the same "
     "name and look; 51913 is the Exiles'"),
    (1421, 51913, 51914, (-1939.0, -1932.0), "the same in the Dominion's two camps of the first tract, Silvos Overlook one of them"),
    (1421, 37916, None, (-1965.0, -1960.0), "the Exiles' giver of 7939 in the Dominion's two camps: the archive saw the "
     "Caretakers of 8788 and 8790 (45787, 45789), which stand there"),
    (1421, 37916, None, (-1943.0, -1941.0), "the same: there stands the Dominion's giver of 8005 (37917)"),
    (1421, 37916, None, (-1120.0, -1109.0), "the same in the Exiles' two camps: the Caretakers of 8787 and 8789 (45786, 45788)"),
    (1421, 43669, None, None, "Belle Walker as the enemy of the Halon Ring (7814), 3 m from the quest giver of the name (38211), "
     "whom the archive saw"),
    (1421, 50803, None, None, "the hostile Kezrek Warbringer of a fight in world 2352: Farside's own are the friendly quest "
     "units of the name (27957, 27958, 27960, 27962, 44721), and he stood a metre from two of them"),
    # The flavor units of the first tract's camps. The archive has one creature for a name, and both sides' camps have the
    # name: the Dominion's camps lie south of z -1540, the Exiles' north of it. Each unit below has the faction of the
    # other side by its Creature2 row, so the players who live there saw an enemy; the one put in its place is the camp's
    # own with the same name and part ("Flavor 1" for "Flavor 1"). The Engineers and Biologists have no part and several
    # units on the right side: which of them stands there is our choice. Only places with a guard, vendor, or quest giver
    # of the camp's side within 120 m and none of the other's, or beside the tour panel of one side: the domes between the
    # camps are left as they are.
    (1421, 40207, 40212, (-2098.0, -1967.0), "Bio-Dome Researcher, the Exiles' (faction 171), in a Dominion camp: \"Dominion - Flavor 1\" (170)"),
    (1421, 40207, 40212, (-1961.0, -1955.0), "the same"),
    (1421, 40207, 40212, (-1900.0, -1898.0), "the same"),
    (1421, 40207, 40212, (-1868.0, -1844.0), "the same"),
    (1421, 40207, 46089, (-1825.0, -1823.0), "the same in Bogwatch Post, whose own he is: \"Dom Bogwatch Post Flavor 2\" (170)"),
    (1421, 40211, 40216, (-2102.0, -1968.0), "Bio-Dome Archaeologist, the Exiles' (171), in a Dominion camp: \"Dominion - Flavor 4\" (170)"),
    (1421, 40211, 40216, (-1900.0, -1898.0), "the same"),
    (1421, 40211, 40216, (-1856.0, -1854.0), "the same"),
    (1421, 53963, 54038, (-1252.0, -1217.0), "Bio-Dome Engineer, the Dominion's Chua (170), in an Exile camp: the Granok (171)"),
    (1421, 53963, 54038, (-1191.0, -1189.0), "the same"),
    (1421, 53963, 54038, (-1175.0, -1173.0), "the same"),
    (1421, 53963, 54038, (-1129.0, -1117.0), "the same"),
    (1421, 53963, 54038, (-1109.0, -1107.0), "the same"),
    (1421, 53963, 54038, (-1099.0, -1097.0), "the same"),
    (1421, 53963, 54038, (-1084.0, -1050.0), "the same"),
    (1421, 53963, 54038, (-994.0, -985.0), "the same"),
    (1421, 53963, 54038, (-1019.0, -1017.0), "the same, 26 m from the Exiles' tour panel of Bio-Dome 3 (45490, quest 8787)"),
    (1421, 53964, 54044, (-1224.0, -1218.0), "Bio-Dome Biologist, the Dominion's Mechari (170), in an Exile camp: the Aurin (171)"),
    (1421, 53964, 54044, (-1191.0, -1189.0), "the same"),
    (1421, 53964, 54044, (-1175.0, -1173.0), "the same"),
    (1421, 53964, 54044, (-1159.0, -1157.0), "the same"),
    (1421, 53964, 54044, (-1110.0, -1108.0), "the same"),
    (1421, 53964, 54044, (-1080.0, -1039.0), "the same"),
    (1421, 53964, 54044, (-1010.0, -982.0), "the same"),
    (1421, 53964, 54044, (-1017.0, -1015.0), "the same, beside the Engineer at the Exiles' tour panel"),
    (1421, 46149, 46154, (-1902.0, -1900.0), "Bio-Dome Surveyor, the Exiles' (171), in the Dominion's camp: \"Dom Flavor\" (170)"),
    (1421, 40209, 40215, (-1868.0, -1866.0), "Bio-Dome Geologist, the Exiles' (171), in the Dominion's camp: \"Dominion - "
     "Flavor 3\" (170)"),
    (1421, 28970, 28975, (-5207.0, -5205.0), "the Settlers' Protostar Corporate Vendor of the Exiles (171) in a camp of the "
     "Dominion's: \"Settler - Dominion Farside Tract 2\" (170)"),
    (1421, 28970, 28975, (-5391.0, -5389.0), "the same at the Dominion's Settler place of Shatter Ledge: WorldLocation2 22496 is a metre "
     "off, 22494 beside it is the depot of the Dominion's 29006. The Exiles' vendor and depot are 60 m away"),
    (1421, 28970, 28975, (-12026.0, -12024.0), "the same at the Derelict Silo: WorldLocation2 22478 is a metre off, 22475 beside it "
     "is the depot of the Dominion's 29010"),
    (1421, 18002, 45714, (-2069.0, -1990.0), "Eldan Probe, \"Q4850 Horde Bot - Galeras\" of level 15 to 18 and the Dominion's "
     "side (170), in the Dominion's camp of the Alpha Complex: \"AC Eldan Bot - Flavor\", friendly to both (219)"),
    (1421, 18002, 45714, (-1079.0, -1007.0), "the same in the Exiles' camp there"),
    (1421, 18002, 46167, None, "the same outside of it: \"Farside - 1 - Bio-Dome 4 Flavor Eldan Probe Bot\" (219)"),
    (1421, 39615, 39620, None, "\"Teleport to Alpha Complex - Exile Payoff\" (171) in Bogwatch Post, the Dominion's: \"Dominion "
     "Payoff\" (170)"),
    # A second copy of a quest giver, from another place, 3 m from him: the archive saw him.
    (1421, 37899, None, (-1831.0, -1829.0), "Lucent, the Exiles' giver (171), on the marker (WorldLocation2 30670) of the "
     "Dominion's Lucent (37901) in Bogwatch Post"),
    (1421, 26081, None, None, "Kevo of Levian Bay (5864), beside Farside's Kevo (38215)"),
    (1421, 14515, None, None, "Rusty of a holdout in Algoroc, beside Farside's Rusty (38532)"),
    (1421, 23449, None, None, "Bolt of Algoroc (4826), beside Farside's Bolt (38533)"),
    (1421, 49696, None, None, "the hologram of Artemis Zin of another place, beside Farside's Artemis Zin (38212)"),
    (1421, 49697, None, None, "the hologram of Dorian Walker of another place, beside Farside's Dorian Walker (38213)"),
    (1421, 50149, None, (-6418.0, -6416.0), "the hologram of the Dominion's arkship, beside Commander Durek (27780)"),
    (1421, 50149, None, (-6513.0, -6511.0), "the same, beside Commander Durek (27787)"),
    (1421, 50149, None, (-5505.0, -5503.0), "the same, beside Commander Durek (27404)"),
]


# Step 8: the places where nobody stands: (world, x, z, radius, the creatures that do stand there, why).
EMPTY_PLACES = [
    (2997, -22085.5, -28384.0, 20.0, {36313}, "the ground from the Perimeter Alarm of 7464 to the drills its scouts come out "
     "of: a recording (see designed_quest_holdouts.json) shows it empty before the alarm is used"),
    (2997, -22477.0, -27716.0, 17.0, {36003, 36314}, "the same ground at the alarm of its Dominion twin 7468: what players "
     "had set up there goes, the skitters stay"),
    (1658, -28123.3, -29281.5, 17.0, {34062}, "the ring of the wave defence of 7068 and 7069: three recordings (see "
     "designed_quest_holdouts.json) show the ground round the signal flare empty before it is used"),
    (2997, -22140.9, -28025.6, 17.5, {36985, 56728, 56730}, "the western drop zone of 7442 and 7443: recordings (see "
     "designed_quest_holdouts.json) show the ground round the flare empty before it is lit"),
    (2997, -22132.0, -28006.0, 3.0, set(), "a Tether Anchor, which a player had set, beside the same drop zone"),
    (2997, -22003.8, -27950.8, 20.0, {36001, 36412, 36896, 37025, 16341, 56728, 56730}, "the eastern drop zone, as the western one: what "
     "players had set up there and in the cave below goes, and a Palehusk Snapper; the cave's own units stay"),
    (2997, -22782.0, -28485.0, 24.0, {31934, 36382}, "the stairs before the World Destroyer Control Panel, its platform and "
     "the ground below them, where the wave defence of 7488 comes in: a recording (see docs/design/designed-values.md) shows "
     "nobody there before the panel is used, and nothing of what players had set up"),
    (2997, -22165.0, -28302.3, 8.0, {36371}, "the first rock overlook of 7488: the same recording shows only its mound"),
    (2997, -22446.4, -28440.2, 8.0, {36373}, "the second rock overlook of 7488: the same"),
    (2979, -269.0, -198.0, 3.0, {58829}, "a Settler's Campfire, which a player had set, on a bay of 9396 (step 10)"),
]


def clear_places(zone, places=EMPTY_PLACES):
    """Step 8 on `zone` (changed in place): no creature spawn at a place of EMPTY_PLACES. Returns how many went."""
    before = len(zone["creature_spawns"])
    for world, x, z, radius, stay, _why in places:
        if world == zone["world_id"]:
            zone["creature_spawns"][:] = [
                s for s in zone["creature_spawns"] if s["creature_id"] in stay
                or math.hypot(s["position"][0] - x, s["position"][2] - z) > radius]
    return before - len(zone["creature_spawns"])


def right_rows(zone, tables, wrong=WRONG_ROWS):
    """Step 7 on `zone` (changed in place). Returns [(wrong unit, right unit or None, how many)]."""
    done = []
    for world, old, new, part, _why in wrong:
        if world != zone["world_id"]:
            continue
        count = 0
        for listed in (zone["creature_spawns"], zone["object_spawns"]):
            hit = [s for s in listed if s["creature_id"] == old
                   and (part is None or part[0] <= s["position"][2] <= part[1])]
            if isinstance(new, list):
                rows = [u for u in listed if u["creature_id"] in {unit for unit, _ in new}]
                if not hit or len(rows) == len(new):
                    continue
                listed[:] = [s for s in listed if s not in rows and s not in hit]
                hit = [dict(hit[0], position=list(place), creature_id=unit) for unit, place in new]
                for s in hit:
                    if "id" in s:
                        s["id"] = max(u["id"] for u in listed) + 1
                    listed.append(s)
            count += len(hit)
            if new is None:
                listed[:] = [s for s in listed if s not in hit]
                continue
            for s in hit:
                unit = s["creature_id"] if isinstance(new, list) else new
                dress(s, unit, tables)
        if count:
            done.append((old, new, count))
    return done


def add_close_units(zone, close=CLOSE_UNITS, displays=None):
    """Step 6 on `zone` (changed in place): a spawn on each place of CLOSE_UNITS that has none, a copy of the unit's
    first one. `displays` gives a unit's display group entries (without it the copy keeps the first one's display).
    Returns [(unit, how many)]."""
    done = []
    for (world, unit), spots in sorted(close.items()):
        if world != zone["world_id"]:
            continue
        for listed in (zone["creature_spawns"], zone["object_spawns"]):
            spawns = [s for s in listed if s["creature_id"] == unit]
            if not spawns:
                continue
            free = [p for p in spots
                    if all(math.hypot(p[0] - s["position"][0], p[2] - s["position"][2]) > SAME_PLACE
                           or abs(p[1] - s["position"][1]) > LEVEL_APART for s in spawns)]
            for p in free:
                new = dict(spawns[0], position=list(p))
                if "id" in new:
                    new["id"] = max(s["id"] for s in listed) + 1
                if displays:
                    new["display_info"] = display({"display_infos": displays(unit)}, p)
                listed.append(new)
            if free:
                done.append((unit, len(free)))
    return done


# Step 10: units the extract has no Creature2 row for, because the client's name carries its plural, by (world, Creature2):
# the archive's creatures (Datacube, https://datacube.nexus/#/creatures/<id>) and the places step 2 gives their
# sightings. x and z are the archive's whole metres, y the client's own floor there: Datacube gives no height.
PLURAL_NAMES = {
    # Shard of Aggregor, "Boulders to Pebbles" (quests 7572 and 7573, #3892). 3042 has 111 sightings in Aggregor's Gulch.
    # 30904 has 4 under the name of Drybore Hollow, on the ground above it: three within 7 m of these places and one
    # 30 m off, with no height to tell the cave from the gulch. It adds no place.
    (2997, 36138): ((3042, 30904), [
        (-22393.0, -989.2, -28173.0), (-22367.0, -988.8, -28141.0), (-22367.0, -976.4, -28027.0),
        (-22352.0, -977.0, -27995.0), (-22340.0, -990.7, -28143.0), (-22326.0, -990.6, -28202.0),
        (-22325.0, -991.9, -28170.0), (-22325.0, -982.2, -28015.0), (-22311.0, -984.4, -28039.0),
        (-22306.0, -979.4, -27955.0), (-22302.0, -988.0, -28074.0), (-22299.0, -988.5, -28099.0),
        (-22298.0, -989.6, -28140.0), (-22282.0, -985.9, -27985.0), (-22276.0, -989.2, -28044.0),
        (-22255.0, -988.0, -28080.0), (-22247.0, -985.7, -27964.0), (-22236.0, -989.2, -28141.0),
        (-22233.0, -989.8, -28201.0)]),
    # Stolen Munitions, "Guarding the Front" (quests 7463 and 7467), a crate that stands still: each of the 63 sightings
    # is a place, as in step 6 (16 m and more apart), but for the three the docstring names. A recording
    # (https://www.youtube.com/watch?v=cK2sqiyaDn8&t=1212) shows the player's coordinates at eight crates taken within 80 s:
    # all eight are places of this list, five of them nearer than step 2's 35 m to another. Where a prop is the floor, y is
    # the prop's: the two landing pads, the ramp, the bridge's foot, the bunker, the walkway by Control Panel Beta and the
    # platform of the Radar Dish Control Panel. The same recording shows a crate on the eastern pad (3:30), on that
    # walkway (4:21), on that platform (22:14) and on the ground by the tent under the tower of Panel Beta (4:32).
    (2997, 36211): ((7569,), [
        # Megatech Station
        (-22817.0, -941.2, -28471.0), (-22815.0, -941.2, -28440.0), (-22801.0, -941.2, -28525.0),
        (-22800.0, -926.6, -28400.0), (-22780.0, -940.6, -28549.0), (-22776.0, -941.2, -28494.0),
        (-22771.0, -941.2, -28423.0), (-22759.0, -940.1, -28584.0), (-22743.0, -941.2, -28585.0),
        (-22729.0, -941.2, -28433.0), (-22710.0, -941.2, -28592.0), (-22699.0, -939.9, -28607.0),
        (-22666.0, -941.1, -28599.0), (-22648.0, -940.4, -28577.0), (-22638.0, -949.1, -28429.0),
        (-22630.0, -945.2, -28465.0), (-22609.0, -950.4, -28483.0), (-22603.0, -949.8, -28514.0),
        (-22602.0, -949.7, -28581.0), (-22585.0, -950.0, -28590.0), (-22547.0, -950.1, -28588.0),
        (-22530.0, -950.1, -28407.0), (-22527.0, -950.2, -28552.0), (-22507.0, -933.8, -28545.0),
        (-22504.0, -949.9, -28519.0), (-22469.0, -955.1, -28512.0), (-22463.0, -952.5, -28431.0),
        (-22432.0, -955.3, -28499.0), (-22425.0, -955.1, -28455.0),
        # Megatech Shield Generator
        (-22737.0, -954.6, -27460.0), (-22736.0, -952.5, -27494.0), (-22705.0, -954.6, -27412.0),
        (-22692.0, -951.3, -27453.0), (-22663.0, -949.8, -27397.0), (-22656.0, -943.6, -27538.0),
        (-22654.0, -948.1, -27440.0), (-22642.0, -945.1, -27499.0), (-22638.0, -945.0, -27525.0),
        (-22632.0, -947.4, -27424.0), (-22604.0, -944.1, -27539.0), (-22589.0, -948.2, -27370.0),
        (-22586.0, -948.4, -27441.0), (-22586.0, -948.4, -27392.0), (-22584.0, -931.1, -27418.0),
        (-22571.0, -945.5, -27527.0), (-22565.0, -947.9, -27476.0), (-22560.0, -950.2, -27365.0),
        (-22557.0, -943.2, -27557.0), (-22554.0, -948.0, -27502.0), (-22550.0, -948.4, -27433.0),
        (-22549.0, -948.5, -27394.0), (-22536.0, -958.2, -27351.0), (-22531.0, -948.0, -27469.0),
        (-22517.0, -943.6, -27546.0), (-22516.0, -949.8, -27430.0), (-22509.0, -943.7, -27509.0),
        (-22501.0, -958.1, -27374.0), (-22493.0, -942.6, -27539.0), (-22480.0, -950.6, -27448.0),
        (-22469.0, -955.6, -27411.0)]),
    # Augmented Aurin, "Timely Observations" (quests 7090 and 7091, #3940): one creature for each of the lab's three zone
    # names (Northern Wastes, Kinetic Enhancement Lab, Exo-Lab 729), 220 sightings taken together. y is the lab's floor
    # in the client's map. It shares its places with the other Augmented; these four are its part (SHARED_PLACES).
    (1658, 34083): ((20461, 26133, 27695), [
        (-28889.0, -847.9, -29542.0), (-28876.0, -847.9, -29626.0), (-28872.0, -847.9, -29586.0),
        (-28570.0, -848.3, -29522.0)]),
    # Risen Aurin, "Moodie Mash" (quests 7083 and 7084): 140 sightings all over the Ghostpyre Plains. y is the client's
    # ground, at two of the places the paving of a ruin 0.2 and 0.6 m over it. Ten of the places lie 2 to 10 m from a Risen
    # Granok's (33978): recordings show the two side by side.
    (1658, 33988): ((20509,), [
        (-28464.0, -746.9, -29161.0), (-28458.0, -751.4, -29264.0), (-28436.0, -746.3, -29164.0),
        (-28426.0, -738.4, -29068.0), (-28341.0, -744.5, -29200.0), (-28341.0, -744.1, -29081.0),
        (-28313.0, -741.8, -29228.0), (-28253.0, -739.4, -29124.0), (-28250.0, -741.1, -29099.0),
        (-28245.0, -738.1, -29169.0), (-28241.0, -742.7, -29037.0), (-28236.0, -736.2, -29197.0),
        (-28215.0, -740.4, -29062.0), (-28193.0, -741.1, -29027.0)]),
    # Eldan Maintenance Construct Bay, the Scientist's "Station Optimization" (quest 9396), a pad that stands still: each
    # of the 20 sightings is a place, as in step 6 (53 m and more apart), but for the one the docstring names. The basin
    # has one floor at each of them.
    (2979, 58829): ((31430,), [
        (-405.0, -1080.9, 4.0), (-357.0, -1080.9, -82.0), (-336.0, -1080.9, 61.0), (-317.0, -1080.9, 121.0),
        (-295.0, -1080.9, -134.0), (-269.0, -1080.9, -198.0), (-239.0, -1091.0, 53.0), (-216.0, -1091.0, -166.0),
        (-186.0, -1091.0, 13.0), (-173.0, -1091.0, 65.0), (-146.0, -1091.0, 121.0), (-77.0, -1091.0, -222.0),
        (-23.0, -1080.9, -342.0), (5.0, -1091.0, 77.0), (34.0, -1080.9, -310.0), (34.0, -1091.0, -86.0),
        (63.0, -1091.0, -17.0), (66.0, -1091.0, 41.0), (186.0, -1080.9, 69.0)]),
}


def add_plural_names(zone, tables, plural=PLURAL_NAMES):
    """Step 10 on `zone` (changed in place): a spawn on each place of PLURAL_NAMES that has none. Returns
    [(unit, how many)]."""
    done = []
    for (world, unit), (_archive, spots) in sorted(plural.items()):
        if world != zone["world_id"]:
            continue
        row = tables["creatures"][unit]
        candidate = {"id": unit, "creationTypeEnum": row.get("CreationTypeEnum") or 0, "factionId": row.get("factionId"),
                     "display_infos": tables["displays"](unit)}
        creature = entity_type(candidate) in CREATURE_TYPES
        listed = zone["creature_spawns" if creature else "object_spawns"]
        stand = [s["position"] for s in listed if s["creature_id"] == unit]
        free = [p for p in spots if all(math.hypot(p[0] - q[0], p[2] - q[2]) > SAME_PLACE for q in stand)]
        for p in free:
            listed.append(creature_spawn(max((s["id"] for s in listed), default=0) + 1, candidate, list(p)) if creature
                          else object_spawn(candidate, list(p)))
        if free:
            done.append((unit, len(free)))
    return done


# Step 11: units that stood on the same places, by (world, their Creature2 ids): the spawns that stay, (Creature2, x, z),
# with the floor's y in the client's map as a fourth where step 2's height is half a metre under it.
SHARED_PLACES = {
    # The Augmented of the Kinetic Enhancement Lab (quests 7090 and 7091): Human 34081, Granok 34082, Aurin 34083, Mordesh
    # 34084. The archive has all four on the same places of the west room, and Human and Mordesh on those of the middle
    # room. The 691 places it saw any of them at (Datacube creatures 20486, 26144, 27161, 25068; 20491, 26128, 27369,
    # 23897; 20498, 26141, 28499; 20461, 26133, 27695) give 16 by step 2's rule. A recording
    # (https://www.youtube.com/watch?v=ZkX6_zUPNNc&t=751, 12:31 to 12:34) names who stands in the west room: nine, two
    # on each of three places and one on each of three more; the red dots of its minimap at 12:51 lie on the seven
    # places of that room. The three with two are among the four with more than 100 sightings, so those four have two
    # here and the others one. Which unit has which place follows the units' shares of the room's sightings.
    (1658, (34081, 34082, 34083, 34084)): [
        # the west room, first the four places with two
        (34083, -28876.0, -29626.0), (34082, -28879.0, -29632.0), (34083, -28889.0, -29542.0),
        (34082, -28889.0, -29538.0), (34082, -28910.0, -29565.0), (34084, -28914.0, -29564.0),
        (34083, -28872.0, -29586.0), (34081, -28872.0, -29589.0),
        (34081, -28863.0, -29561.0), (34084, -28902.0, -29600.0), (34081, -28869.0, -29520.0),
        # the middle room
        (34081, -28691.0, -29650.0), (34081, -28745.0, -29640.0), (34081, -28734.0, -29602.0),
        (34084, -28692.0, -29601.0),
        # the east room
        (34081, -28524.0, -29560.0), (34083, -28570.0, -29522.0), (34084, -28590.0, -29556.0),
        (34082, -28564.0, -29590.0), (34084, -28525.0, -29594.0)],
    # The robots of the same lab ("Eldan Eradication", 7077 and 7078): KE-42 Guardian 33986, KE-73 Enhancer 33987, KE-19
    # Watcher 50043 (Datacube creatures 20516, 26146, 27411, 24270; 20458, 26127, 26130, 25067; 20535, 26142, 27339,
    # 24300). The same recording goes round the middle room (8:58 to 13:26), and until 11:54 its markers name the robots
    # too. Guardians stand alone: six by the walls and two that walk, on the places step 2's rule gives. Watchers
    # come in threes (9:36, 10:10), or two about an Enhancer (9:36, 11:37; their sightings lie on a ring round its own).
    # In the corners one robot stands by the Augmented, eight times of eight, a Watcher six times and an Enhancer twice,
    # not always the same in one corner. The outer rooms are not in the recording: there step 2's rule alone thins out
    # the Guardians, and nothing else goes.
    (1658, (33986, 33987, 50043)): [
        # Guardians: the west room and its door, the middle room, the east room
        (33986, -28899.0, -29576.0), (33986, -28878.0, -29612.0), (33986, -28873.0, -29552.0),
        (33986, -28854.0, -29523.0), (33986, -28810.0, -29610.0),
        (33986, -28786.0, -29631.0), (33986, -28786.0, -29596.0), (33986, -28774.0, -29676.0),
        (33986, -28747.0, -29576.0), (33986, -28675.0, -29590.0), (33986, -28667.0, -29668.0),
        (33986, -28653.0, -29630.0), (33986, -28650.0, -29591.0),
        (33986, -28586.0, -29517.0), (33986, -28561.0, -29611.0), (33986, -28547.0, -29573.0),
        (33986, -28535.0, -29596.0),
        # the corners of the middle room: the kind the recording shows in each, an Enhancer where it shows both
        (50043, -28742.0, -29646.0), (50043, -28696.0, -29602.0),
        (33987, -28736.0, -29600.0), (33987, -28695.0, -29653.0),
        # the three places in its south
        (50043, -28772.0, -29569.0), (50043, -28773.0, -29571.0), (50043, -28775.0, -29568.0),
        (33987, -28714.0, -29565.0), (50043, -28714.0, -29559.0), (50043, -28719.0, -29570.0),
        (50043, -28672.0, -29564.0, -840.0), (50043, -28674.0, -29558.0, -840.0), (50043, -28671.0, -29555.0, -840.0),
        # the west room and the east room
        (50043, -28845.0, -29514.0, -847.9), (50043, -28849.0, -29515.0), (33987, -28891.0, -29576.0, -847.9),
        (33987, -28871.0, -29515.0, -847.9), (33987, -28867.0, -29563.0, -847.9), (33987, -28906.0, -29598.0),
        (50043, -28590.0, -29520.0), (50043, -28587.0, -29521.0), (50043, -28581.0, -29519.0),
        (33987, -28588.0, -29553.0), (33987, -28546.0, -29578.0), (33987, -28521.0, -29562.0),
        # the halls above the lab
        (33987, -28649.0, -29407.0), (33987, -28688.0, -29431.0), (33987, -28656.0, -29479.0),
        (33987, -28671.0, -29515.0), (33987, -28654.0, -29444.0)],
}
SHARE_REACH = 6.0   # a spawn this near (seen from above) can be put on a spot of SHARED_PLACES


def share_places(zone, shared=SHARED_PLACES):
    """Step 11 on `zone` (changed in place): of the units of SHARED_PLACES only the spawns it names stay, each on its
    spot. Returns [(units, how many went, how many were moved)]."""
    done = []
    for (world, units), stay in sorted(shared.items()):
        if world != zone["world_id"]:
            continue
        mine = [s for s in zone["creature_spawns"] if s["creature_id"] in units]
        pairs = sorted((d2(s["position"], (x, 0, z)), i, k) for i, (unit, x, z, *_y) in enumerate(stay)
                       for k, s in enumerate(mine) if s["creature_id"] == unit)
        chosen = {}
        for d, i, k in pairs:
            if d <= SHARE_REACH ** 2 and i not in chosen and k not in chosen.values():
                chosen[i] = k
        moved = 0
        for i, (unit, x, z, *y) in enumerate(stay):
            if i not in chosen:
                raise ValueError("world %d: no spawn of %d near (%s, %s)" % (world, unit, x, z))
            position = mine[chosen[i]]["position"]
            spot = [x, *(y or position[1:2]), z]
            moved += position != spot
            position[:] = spot
        gone = {id(s) for k, s in enumerate(mine) if k not in chosen.values()}
        zone["creature_spawns"][:] = [s for s in zone["creature_spawns"] if id(s) not in gone]
        if gone or moved:
            done.append((units, len(gone), moved))
    return done


# Step 13: where the recordings show nobody, or somebody for less than a fifth of the time. (unit, x, z, the frames with a dot of those that have the place in view, by
# recording with 15 or more of them). The recordings of the Beryl Forest: O youtube.com/watch?v=OO2921jQOzE (SuperParsonian, 2014,
# Exile, 1:14 to 3:45), K swK4CKh8wYY (Kirsti, 2015, Exile, 0:28 to 13:42), W WGG_5i44250 (BezScemy, 2017, Dominion, 3:08 to
# 7:42), M iitphxQv5mI (Mofi, 2018, Exile, 12:15 to 19:45).
UNSEEN = {
    1421: [
        # Fungal Spore
        (19193, 2110, -1772, "K 0/100"),
        # Woodland Wildcat
        (38110, 1812, -1359, "O 0/26, M 0/302"),
        (38110, 1891, -1540, "K 13/159, O 14/119, M 14/78, W 15/90"),
        (38110, 1898, -1412, "K 7/42, O 0/17, M 20/305"),
        (38110, 1946, -1558, "K 6/77, M 1/27, W 0/45"),
        (38110, 1956, -1775, "K 0/116, W 0/53"),
        (38110, 1992, -1468, "M 0/327"),
        (38110, 2015, -1419, "M 0/366"),
        # Wildwood Entangler
        (38115, 1848, -1586, "K 0/60, O 0/112, W 0/112"),
        (38115, 1891, -1312, "K 25/165, O 0/18, M 78/409"),
        (38115, 1920, -1464, "K 0/100, O 0/96, M 0/366, W 0/16"),
        (38115, 1932, -1647, "K 0/69, W 0/29"),
        # Savage Bloodtail
        (38127, 1851, -1629, "K 11/82, O 0/106, W 0/95"),
        (38127, 1873, -1445, "K 0/96, O 0/122, M 4/368"),
        (38127, 1901, -1370, "K 10/155, O 0/20, M 0/323"),
        (38127, 1918, -1540, "K 25/168, O 1/119, M 0/113, W 10/55"),
        (38127, 1934, -1697, "K 8/83, W 0/27"),
        (38127, 2000, -1751, "K 0/163, W 5/61"),
        # Savage Grimtail
        (38136, 1851, -1589, "K 0/65, O 0/111, W 0/108"),
        # Fungal Crawler
        (44206, 1960, -1700, "K 17/156, W 0/26"),
        (44206, 1967, -1729, "K 0/133, W 1/44"),
        (44206, 2063, -1780, "K 30/173, W 3/21"),
        # Fungal Slimer
        (44207, 2064, -1765, "K 2/156, W 0/18"),
        (44207, 2080, -1786, "K 0/145, W 0/19"),
        (44207, 2110, -1771, "K 12/101"),
        # Woodland Saberclaw
        (61766, 1805, -1342, "O 0/27, M 1/292"),
        (61766, 1887, -1481, "K 1/72, O 0/123, M 0/322, W 0/54"),
        (61766, 1916, -1294, "K 0/202, O 0/18, M 0/409"),
        (61766, 1922, -1697, "K 0/82, W 0/35"),
        (61766, 1926, -1658, "K 0/23, W 0/29"),
        (61766, 1955, -1252, "K 0/85, M 0/265"),
        (61766, 1957, -1222, "K 0/59, M 0/165"),
        (61766, 1969, -1662, "K 0/168, W 0/23"),
        (61766, 1990, -1425, "M 41/354"),
        (61766, 1996, -1370, "K 0/118, M 0/398"),
        (61766, 2007, -1594, "K 3/110"),
        # Woodland Direpaw
        (62002, 1892, -1470, "K 0/101, O 0/123, M 0/342, W 0/41"),
        # Tanglevine Menace
        (62024, 1916, -1525, "K 22/140, O 8/120, M 0/183, W 11/59"),
        (62024, 1926, -1549, "K 17/156, O 0/99, M 5/75, W 0/61"),
        (62024, 1972, -1608, "K 1/119, W 0/19"),
        (62024, 1999, -1598, "K 0/113"),
        # Guardian Redtail
        (39219, 1977, -1659, "K 0/182, W 0/17"),
        (39219, 1984, -1684, "K 0/190, W 0/15"),
        # Treetopper Scratchtail
        (39221, 1978, -1655, "K 0/136, W 0/17"),
        (39221, 1980, -1680, "K 0/185, W 0/16"),
        # Treetopper Bloodtail
        (39229, 1972, -1657, "K 0/169, W 0/18"),
        (39229, 1980, -1681, "K 0/175"),
        # Treetopper Grimtail
        (39230, 1974, -1658, "K 0/179, W 0/19"),
        # Treetopper Clawtail
        (43517, 1971, -1658, "K 0/180, W 0/19"),
        (43517, 1997, -1650, "K 0/95"),
    ],
}
# The attackers of the Soldier holdout "Grimtail Ambush" ("M2223 - Guardian Redtail - D5 - Farside Holdout"): it brings them.
HOLDOUT_2223 = frozenset({39219, 39221, 39229, 39230, 43517})
# The attackers of Farside's other defence fights, and what they steal: (unit, x, z, the missions or quests, what the row rests on).
# The archive saw them while somebody fought there; with no fight on, a recording shows nobody at the place. Every unit's
# Creature2 description names its fight ("M1536 M1604 - Darktide Infester - Farside - Soldier holdout"), or calls it a holdout's,
# but for three Darkspur of "Element of Surprise": their name plates in the recording of that fight do (28120 and 28948 name 6182 as
# well, whose own come with its script, in Fatalis Fields; 29710 names none).
_INFESTATION = "recording: the Exiles' beacon before the fight, youtube.com/watch?v=RNgAII7nko8&t=1822 (2015)"
_INFESTATION_TWIN = "recording: as at the Exiles' beacon of the same fight, 81 m off, youtube.com/watch?v=RNgAII7nko8&t=1822 (2015); none of this place found"
_SKEECH = "client text and our own holdout, no recording found"
_DISHONOR = "recording: both sides, youtube.com/watch?v=vepsji3-5TI&t=530 (2015), youtube.com/watch?v=qH9foYuzoBc&t=4498 (2018)"
_SURPRISE = "recording: both sides, youtube.com/watch?v=0TpuU-roO4M&t=1908 (2015), youtube.com/watch?v=qH9foYuzoBc&t=2190 (2018)"
_THIRD_GROUP_X = "recording: Exile, youtube.com/watch?v=MZImxQcGYB4&t=314 (2015)"
_THIRD_GROUP_D = "recording: Dominion, youtube.com/watch?v=7yKLNXQ9EcU&t=6111 (2018)"
_RITUAL_X = "recording: Exile, youtube.com/watch?v=H9FYIfKf7dA&t=636 (2015)"
_RITUAL_D = "recording: Dominion, youtube.com/watch?v=qH9foYuzoBc&t=436 (2018)"
_CONSOLE_X = "recording: Exile, the western platform before the press, youtube.com/watch?v=4euUaA8luac&t=670 (2015)"
_CONSOLE_D = "recording: Dominion, the western platform before the press, youtube.com/watch?v=5VBcHQuKVWI&t=2475 (2018)"
_CONSOLE_X_EAST = "recording: as on the western platform of the same step, 520 m off, youtube.com/watch?v=4euUaA8luac&t=670 (2015); none of this one found"
_CONSOLE_D_EAST = "recording: as on the western platform of the same step, 520 m off, youtube.com/watch?v=5VBcHQuKVWI&t=2475 (2018); none of this one found"
HOLDOUT_ATTACKERS = {
    1421: [
        # Darktide Engineer, Invader, Infester, Infecter
        (43971, 3393, -5118, "M1536/M1604 Ikthian Infestation", _INFESTATION),
        (43971, 3358, -5132, "M1536/M1604 Ikthian Infestation", _INFESTATION),
        (43971, 3359, -5104, "M1536/M1604 Ikthian Infestation", _INFESTATION),
        (43971, 3388, -5145, "M1536/M1604 Ikthian Infestation", _INFESTATION),
        (28809, 3376, -5112, "M1536/M1604 Ikthian Infestation", _INFESTATION),
        (28809, 3399, -5123, "M1536/M1604 Ikthian Infestation", _INFESTATION),
        (28813, 3379, -5124, "M1536/M1604 Ikthian Infestation", _INFESTATION),
        (28814, 3377, -5123, "M1536/M1604 Ikthian Infestation", _INFESTATION),
        # the same, at the Dominion's beacon
        (43971, 3441, -5077, "M1536/M1604 Ikthian Infestation", _INFESTATION_TWIN),
        (43971, 3459, -5125, "M1536/M1604 Ikthian Infestation", _INFESTATION_TWIN),
        (43971, 3440, -5106, "M1536/M1604 Ikthian Infestation", _INFESTATION_TWIN),
        (43971, 3471, -5096, "M1536/M1604 Ikthian Infestation", _INFESTATION_TWIN),
        (28809, 3458, -5092, "M1536/M1604 Ikthian Infestation", _INFESTATION_TWIN),
        (28809, 3480, -5123, "M1536/M1604 Ikthian Infestation", _INFESTATION_TWIN),
        (28813, 3451, -5089, "M1536/M1604 Ikthian Infestation", _INFESTATION_TWIN),
        (28814, 3458, -5093, "M1536/M1604 Ikthian Infestation", _INFESTATION_TWIN),
        # Tanglevine Hag, Grunt, Charger, Scout
        (43403, 1196, -1701, "M2248/M2349 Skeech Security", _SKEECH),
        (43403, 1215, -1720, "M2248/M2349 Skeech Security", _SKEECH),
        (43403, 1098, -1400, "M2248/M2349 Skeech Security", _SKEECH),
        (43403, 1124, -1407, "M2248/M2349 Skeech Security", _SKEECH),
        (43403, 1079, -1422, "M2248/M2349 Skeech Security", _SKEECH),
        (39365, 1107, -1399, "M2248/M2349 Skeech Security", _SKEECH),
        (39365, 1210, -1716, "M2248/M2349 Skeech Security", _SKEECH),
        (39366, 1108, -1398, "M2248/M2349 Skeech Security", _SKEECH),
        (39366, 1211, -1718, "M2248/M2349 Skeech Security", _SKEECH),
        (39368, 1106, -1397, "M2248/M2349 Skeech Security", _SKEECH),
        (39368, 1213, -1715, "M2248/M2349 Skeech Security", _SKEECH),
        # Darktide Swarmer, Bodyguard
        (28505, 2898, -6476, "Q6164/Q6496 To the Dishonor", _DISHONOR),
        (28508, 2901, -6477, "Q6164/Q6496 To the Dishonor", _DISHONOR),
        (28508, 2915, -6456, "Q6164/Q6496 To the Dishonor", _DISHONOR),
        # Darkspur Swindler, Mugger and Chomper: every one the archive has in Farside is in one of the two holds
        (28120, 3531, -5933, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28120, 3557, -5926, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28948, 3540, -5930, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28948, 3531, -5933, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28948, 3557, -5923, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (29710, 3532, -5933, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (29710, 3530, -5934, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28120, 3358, -5658, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28948, 3356, -5657, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28948, 3350, -5662, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28948, 3374, -5651, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (29710, 3354, -5659, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (29710, 3348, -5663, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (29710, 3369, -5649, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        # Darkspur Safecracker, and the Brilliant Loftite it steals
        (28950, 3536, -5933, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28950, 3535, -5931, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28950, 3559, -5917, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28950, 3559, -5922, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28950, 3356, -5658, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28950, 3359, -5657, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28950, 3385, -5645, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28204, 3540, -5929, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28204, 3530, -5934, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28204, 3359, -5656, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        (28204, 3361, -5656, "Q6179/Q6471 Element of Surprise", _SURPRISE),
        # Aggravated Snapperling, Charging Sandhoof, Burrowing Spinedragon
        (38712, 4274, -1377, "Q7744/Q7745 Staying Hydrated", _THIRD_GROUP_X),
        (38713, 4272, -1379, "Q7744/Q7745 Staying Hydrated", _THIRD_GROUP_X),
        (38714, 4271, -1375, "Q7744/Q7745 Staying Hydrated", _THIRD_GROUP_X),
        (38714, 4274, -1400, "Q7744/Q7745 Staying Hydrated", _THIRD_GROUP_X),
        # the same, at the Dominion's settlers
        (38712, 4264, -1710, "Q7744/Q7745 Surveyor Support", _THIRD_GROUP_D),
        (38713, 4264, -1726, "Q7744/Q7745 Surveyor Support", _THIRD_GROUP_D),
        (38713, 4262, -1701, "Q7744/Q7745 Surveyor Support", _THIRD_GROUP_D),
        (38714, 4263, -1706, "Q7744/Q7745 Surveyor Support", _THIRD_GROUP_D),
        # Flamewalker Scorch-Foot, Ember, Acolyte Smoke-Seeker
        (38658, 5055, -1291, "Q7940/Q8006 No More Pellementals", _RITUAL_X),
        (44516, 5049, -1291, "Q7940/Q8006 No More Pellementals", _RITUAL_X),
        (38675, 5051, -1289, "Q7940/Q8006 No More Pellementals", _RITUAL_X),
        # the same, at the other ritual
        (38658, 5071, -1815, "Q7940/Q8006 Summoning Shutdown", _RITUAL_D),
        (44516, 5067, -1813, "Q7940/Q8006 Summoning Shutdown", _RITUAL_D),
        (38675, 5057, -1810, "Q7940/Q8006 Summoning Shutdown", _RITUAL_D),
        # Frenzied Garr, Spastic Razortail, Hardened Boulderback
        (38128, 1268, -909, "Q7924/Q7999 Primal Transformation", _CONSOLE_X),
        (38133, 1267, -906, "Q7924/Q7999 Primal Transformation", _CONSOLE_X),
        (38250, 1264, -905, "Q7924/Q7999 Primal Transformation", _CONSOLE_X),
        # the same, on the eastern platform
        (38128, 1793, -902, "Q7924/Q7999 Primal Transformation", _CONSOLE_X_EAST),
        (38133, 1792, -903, "Q7924/Q7999 Primal Transformation", _CONSOLE_X_EAST),
        (38133, 1816, -913, "Q7924/Q7999 Primal Transformation", _CONSOLE_X_EAST),
        (38250, 1793, -897, "Q7924/Q7999 Primal Transformation", _CONSOLE_X_EAST),
        # the same, on the Dominion's two
        (38128, 1274, -2159, "Q7924/Q7999 Primal Empowerment", _CONSOLE_D),
        (38133, 1272, -2159, "Q7924/Q7999 Primal Empowerment", _CONSOLE_D),
        (38250, 1269, -2163, "Q7924/Q7999 Primal Empowerment", _CONSOLE_D),
        (38128, 1791, -2163, "Q7924/Q7999 Primal Empowerment", _CONSOLE_D_EAST),
        (38133, 1791, -2150, "Q7924/Q7999 Primal Empowerment", _CONSOLE_D_EAST),
        (38250, 1790, -2166, "Q7924/Q7999 Primal Empowerment", _CONSOLE_D_EAST),
    ],
}


def leave_out_unseen(zone, *tables):
    """Step 13 on `zone` (changed in place), by the given tables or both of its own. Returns how many spawns of each unit went."""
    rows = {row[:3] for table in tables or (UNSEEN, HOLDOUT_ATTACKERS) for row in table.get(zone["world_id"], ())}
    gone = [s for s in zone["creature_spawns"]
            if (s["creature_id"], s["position"][0], s["position"][2]) in rows]
    zone["creature_spawns"][:] = [s for s in zone["creature_spawns"] if s not in gone]
    return collections.Counter(s["creature_id"] for s in gone)


def still_left_out(skipped, plural=PLURAL_NAMES):
    """The left-out list without the archive's rows step 10 has a unit for."""
    found = {(world, jh_id) for (world, _unit), (archive, _spots) in plural.items() for jh_id in archive}
    return [e for e in skipped if (e.get("world_id", WORLD_ID), e.get("jh_id")) not in found]


def counted(tables):
    """The Creature2 ids the steps of any quest count."""
    return frozenset(c for o in tables["objectives"].values()
                     for c in step_units(o, tables["creatures"], tables["groups"]))


def transient(creature_id, row, world_id=None):
    """Why a unit is one an ability or a harvest makes for a while, or None."""
    if creature_id in TRANSIENT_UNITS:
        return "made for a while: " + TRANSIENT_UNITS[creature_id]
    if TRANSIENT.search(row.get("description") or ""):
        return "made for a while by an ability (description)"
    if HARVEST_ADD.search(row.get("description") or ""):
        return ("comes out of a farming node now and then (description; %s)"
                % HARVEST_BASIS.get(world_id, "no capture has one; not checked in a recording"))
    return None


def leave_out_transients(zone, tables):
    """Step 12 on `zone` (changed in place). Returns the left-out entries, one for each unit."""
    keep, reasons = counted(tables), {}
    for s in zone["creature_spawns"] + zone["object_spawns"]:
        c = s["creature_id"]
        reason = None if c in keep else transient(c, tables["creatures"].get(c, {}), zone["world_id"])
        if reason:
            reasons[c] = reason
    for kind in ("creature_spawns", "object_spawns"):
        zone[kind] = [s for s in zone[kind] if s["creature_id"] not in reasons]
    return [tag({"name": tables["name"](c), "creature_id": c, "reason": reasons[c]}, zone["world_id"])
            for c in sorted(reasons)]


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
            "prerequisites": rows("prerequisites.json"), "missions": rows("path_missions.json"),
            "challenges": rows("challenges.json"), "cubes": rows("Datacube.json"),
            "improvements": rows("PathSettlerImprovementGroup.json"),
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


def right_units(world_id, wrong=WRONG_ROWS):
    """The Creature2 ids step 7 gives their places in the world (`right_rows`): step 5 looks for none of its own."""
    return frozenset(unit for world, _old, new, _part, _why in wrong if world == world_id and new is not None
                     for unit in ([u for u, _ in new] if isinstance(new, list) else [new]))


def finish(zone, tables):
    """Steps 5, 7, 8, 6, 10, 11 and 13 on `zone`, with a line for each change."""
    placed = designed_units(zone["world_id"]) | right_units(zone["world_id"])
    for unit, other, rule, n in share_twins(zone, tables) + share_sightings(zone, tables, placed):
        print("world %d: %d %s: %d sighting(s) of %d (rule %s)"
              % (zone["world_id"], unit, tables["name"](unit), n, other, rule))
    for old, new, n in right_rows(zone, tables):
        what = "left out" if new is None else "now %s" % (new if isinstance(new, int) else [u for u, _ in new])
        print("world %d: %d spawn(s) of %d %s" % (zone["world_id"], n, old, what))
    if cleared := clear_places(zone):
        print("world %d: %d spawn(s) out of places where nobody stands" % (zone["world_id"], cleared))
    for unit, n in add_close_units(zone, displays=tables["displays"]):
        print("world %d: %d %s: %d place(s) step 2 had merged" % (zone["world_id"], unit, tables["name"](unit), n))
    if raised := raise_sunk(zone):
        print("world %d: %d spawn(s) put on their floor" % (zone["world_id"], raised))
    for unit, n in add_plural_names(zone, tables):
        print("world %d: %d %s: %d place(s), its name has a plural" % (zone["world_id"], unit, tables["name"](unit), n))
    for units, n, moved in share_places(zone):
        print("world %d: %s share their places: %d spawn(s) left out, %d put on their spot"
              % (zone["world_id"], list(units), n, moved))
    for unit, n in sorted(leave_out_unseen(zone).items()):
        print("world %d: %d %s: %d spawn(s) the recordings show nobody at" % (zone["world_id"], unit, tables["name"](unit), n))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("extract", nargs="?", help="the archive extract (gzip JSON)")
    ap.add_argument("--share-only", action="store_true",
                    help="only step 12 and steps 5 to 8, 10, 11 and 13, on every world of the file as it is")
    ap.add_argument("--resolve", help="the renamed creatures found another way (gzip JSON)")
    ap.add_argument("--out", default=str(OUT))
    ap.add_argument("--world", type=int, default=WORLD_ID, help="the world the extract is of (default 1421, Farside)")
    ap.add_argument("--zone-name", default=ZONE_NAME)
    args = ap.parse_args()
    if args.share_only:
        out = Path(args.out)
        doc, tables = json.loads(out.read_text()), client_tables()
        for zone in doc["zone_spawns"]:
            doc["skipped"] += leave_out_transients(zone, tables)
            finish(zone, tables)
        doc["skipped"] = still_left_out(doc["skipped"])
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
    tables = client_tables()
    skipped += leave_out_transients(zone, tables)
    finish(zone, tables)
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
        "skipped": still_left_out(skipped),
    }
    out.write_text(json.dumps(doc, indent=1) + "\n")
    print("world %d: %d creature spawns, %d object spawns, %d archive creatures left out"
          % (args.world, len(zone["creature_spawns"]), len(zone["object_spawns"]),
             sum(1 for e in skipped if e.get("world_id", WORLD_ID) == args.world)))


if __name__ == "__main__":
    main()
