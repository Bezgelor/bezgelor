#!/usr/bin/env python3
"""Write the public event definitions of the expeditions (Evil from the Ether,
Outpost M-13) into apps/bezgelor_data/priv/data/public_event_expeditions.json
and the Outpost M-13 instance document.

The client tables give each event's objectives; what starts each, in which
order, which creature completes which objective and which room appears when
is designed here (docs/research/2026-10-11-matching.md). The text of each
entry says what it is derived from and what is a guess. Re-running replaces
the two entries and the M-13 document.

    python3 tools/research/expedition_definitions.py
"""
import json
import os as _os
import sys as _sys
_sys.path.insert(0, _os.path.join(_os.path.dirname(_os.path.abspath(__file__)), '..', 'provenance'))
from canon import canonicalise  # noqa: E402  (provenance + basis, docs/design/provenance.md)
import math
import random
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from expedition_encounters import ENCOUNTERS_M13  # noqa: E402

ROOT = os.path.join(os.path.dirname(__file__), '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
# world_locations.json is extracted from the client and is not in the repository; the server reads it from
# BEZGELOR_DATA_DIR first and from priv/data second, as BezgelorData.DataDir does.
CLIENT_DATA = os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(
    os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor', 'data')

WL = None


def wl(i):
    global WL
    if WL is None:
        for d in (CLIENT_DATA, DATA):
            path = os.path.join(d, 'world_locations.json')
            if os.path.exists(path):
                doc = json.load(open(path))
                key = [k for k in doc if k != '_comment'][0]
                WL = {r.get('ID', r.get('id')): r for r in doc[key]}
                break
        else:
            raise SystemExit('world_locations.json: not in %s or %s (extract the client tables, '
                             'tools/extract/README.md)' % (CLIENT_DATA, DATA))
    r = WL[i]
    return [r['position0'], r['position1'], r['position2']]


def wl_yaw(i):
    """Yaw in degrees of a WorldLocation2's facing quaternion (about +y), or None when it faces nowhere in particular."""
    r = WL[i] if WL else None
    if r is None:
        wl(i)
        r = WL[i]
    y, w = r['facing1'], r['facing3']
    if abs(y) < 1e-6:
        return None
    return round(math.degrees(2 * math.atan2(y, w)), 1)


def deg_facing(frm, to):
    """Yaw in degrees for a creature at `frm` facing `to` (x, z plane)."""
    return round(math.degrees(math.atan2(to[0] - frm[0], to[2] - frm[2])), 1)


def ring(center, radius, count, start=0.0):
    out = []
    for i in range(count):
        a = start + 2 * math.pi * i / count
        out.append([round(center[0] + radius * math.cos(a), 2), center[1], round(center[2] + radius * math.sin(a), 2)])
    return out


# --------------------------------------------------------------------------------------
# Evil from the Ether (event 781, world 3404)
# --------------------------------------------------------------------------------------

EFTE = {
    "id": 781,
    "name": "Evil from the Ether (expedition, world 3404)",
    "label": "designed. Objectives and their texts, WorldLocation2 areas and target groups are the client tables (derived); the order is read from them and from the NF world DB entity_event phases (which creature stands when, derived); the trigger of each phase, the creature that completes each activation or kill objective (from the target groups) and the medal rules are designs (guess)",
    "start": {"kind": "script"},
    "scope": "instance",
    "medal": "bonus",
    "bonus": [4944, 4947, 4942],
    "hold_unless_failed": [4942],
    "enter": [4974, 4976, 4927],
    # "Enter the Crew Quarters" (4974) is done at the door, where the client's zone of that name begins (WorldZone 4828): the
    # step's own circle is 12 m round the organism (4975), 42 m behind the door. The organism appears when 4974 opens and does
    # not come back, so its death does 4974 too (`credit`), and a death before 4975 is open is kept.
    "enter_zones": {"4974": 4828},
    "early_kills": [4975],
    # (the teleporter's room, pad included: docs/design/designed-values.md)
    "centers": {"4979": [31.5, -840.1, 173.35]},
    "radii": {"4976": 36.0, "4979": 9.0},
    "counts": {"4895": 1},
    "sequence": [[4895], [4908], [4937], [4956], [4957], [4938], [4939], [4940], [4941], [4974], [4975], [4978],
                 [4976], [4977], [4979], [4920], [4921], [4922], [4923], [4924], [4925], [5013], [4927], [4948]],
    "credit": {
        "4895": {"interact": [70999]},
        "4948": {"interact": [70999]},
        "4937": {"activate": [71283]},
        "4956": {"activate": [71322]},
        "4957": {"activate": [71323]},
        "4938": {"activate": [71371]},
        "4939": {"kill": [71287]},
        "4941": {"activate": [71374, 71375]},
        "4947": {"activate": [71234]},
        "4974": {"kill": [71621, 71633]},
        "4975": {"kill": [71621, 71633]},
        "4977": {"kill": [71628, 71634]},
        "4978": {"activate": [71631]},
        "4924": {"activate": [71228]},
        "4925": {"kill": [71037, 71039]},
        "5013": {"activate": [71821]}
    },
    "phase_on": [
        {"phase": 1, "on": "active:4908"},
        {"phase": 2, "on": "active:4937"},
        {"phase": 3, "on": "active:4956"},
        {"phase": 4, "on": "active:4957"},
        {"phase": 5, "on": "succeeded:4957"},
        {"phase": 6, "on": "succeeded:4957"},
        {"phase": 7, "on": "active:4939"},
        {"phase": 8, "on": "succeeded:4939"},
        {"phase": 9, "on": "active:4940"},
        {"phase": 10, "on": "active:4974"},
        {"phase": 14, "on": "active:4977"},
        {"phase": 11, "on": "active:4978"},
        {"phase": 12, "on": "active:4978"},
        {"phase": 15, "on": "active:4979"},
        {"phase": 16, "on": "succeeded:4979"},
        {"phase": 17, "on": "active:4921"},
        {"phase": 18, "on": "active:4922"},
        {"phase": 19, "on": "active:4923"},
        {"phase": 20, "on": "active:4924"},
        {"phase": 22, "on": "active:4925"},
        {"phase": 23, "on": "succeeded:4925"},
        {"phase": 24, "on": "active:4927"},
        {"phase": 25, "on": "succeeded:4927"}
    ]
}

# --------------------------------------------------------------------------------------
# Outpost M-13 (event 108, world 1319)
# --------------------------------------------------------------------------------------

# The end of the run's ring (measured in the client by a community tester), objective 5134's centre: the M13
# dict names it, so it is set before the dict.
M13_END_RING = [-382.42, -500.52, 136.91]

M13 = {
    "id": 108,
    "name": "Outpost M-13 (expedition, world 1319)",
    "label": "designed. The 19 objectives with their texts, flags and WorldLocation2 areas are the client tables (derived); NexusForever has no spawns for this map (only its entrance), so the creatures (Creature2 ids from the objective texts and target groups: Novaburn Corsair/Plunderer, Rorgh, Foreman Krause, Captain Milo, Exit Panel, dead miners, Hive Pod/Infected Miner/Infector/Hive Queen) are placed around the objectives' WorldLocation2 anchors (guess); the order follows the story and the anchors' coordinates (guess)",
    "start": {"kind": "script"},
    "scope": "instance",
    "medal": "bonus",
    # 252 "Defend the Accelerite Shards" opens with the cargo hold (Scripts.OutpostM13Shards activates it with 253:
    # the retail tracker showed it beside "Kill Novaburn Marauders", not from the start).
    # and the gold medal's 20 minutes (4702) run from the cargo hold on, not from the bridge (Scripts.OutpostM13:
    # the retail tracker showed no timer before it). So no objective is active from the start: both are flagged
    # initial in the client's table, script_activates holds them back for the scripts.
    "bonus": [],
    "script_activates": [4702, 252],
    "hold_unless_failed": [252],
    "enter": [1439],
    # The hive stands from the landing on (retail): a kill made before "Defeat Hive Pods..." (256) opens still counts.
    "early_kills": [256],
    # "Head to Captain Milo's shuttle" ends the run at a ring beside the shuttle, measured in the client by a community
    # tester (retail: a blue ring there, and stepping in completes the expedition), not on WorldLocation2 51261 (Milo).
    "centers": {"5134": M13_END_RING},
    "radii": {"5134": 5.0},
    "counts": {"1441": 1, "1440": 1, "4697": 8},
    "sequence": [[1441], [1442], [253], [254], [262], [1440], [656], [4701], [4697, 4700], [1439], [256], [257], [5134]],
    "credit": {
        "1441": {"interact": [41201, 23532]},
        "253": {"kill": [23453, 23454]},
        "254": {"kill": [23455]},
        "262": {"activate": [23470]},
        "1440": {"interact": [29468]},
        "656": {"activate": [29512, 29578, 29579, 29581, 29582, 29583, 29585, 29586, 29587]},
        "4697": {"kill": [23453]},
        "4700": {"kill": [23454]},
        # The hive's 30 weigh by creature (retail, a community tester): a Hive Pod is 10 % (3), a Hive Infector 17 %
        # (5), an Infected Miner 1 (four of them about 13 %); the veteran rows count the same.
        "256": {"kill": [23536, 23514, 23500, 69080, 69079, 69077],
                "amounts": {"23536": 5, "69080": 5, "23514": 3, "69079": 3, "23500": 1, "69077": 1}},
        "257": {"kill": [23513, 69078]}
    },
    "phase_on": [
        {"phase": 1, "on": "active:253"},
        {"phase": 2, "on": "succeeded:262"},
        {"phase": 3, "on": "active:4697"},
        {"phase": 5, "on": "active:257"},
        {"phase": 6, "on": "active:5134"},
        {"phase": 7, "on": "succeeded:253"},
        {"phase": 8, "on": "succeeded:656"}
    ]
}


# WorldLocation2 rows of world 1319 that no PublicEventObjective names (found by listing every
# row of the world): the raiders' camp outside the mine (two waves of four around the anchor
# 49536) and ten points that match the ten dead miners.
# Creature2.factionId of the creatures placed here (derived): the pirates and the hive are hostile to
# both factions, the Steady Traveler's crew and the miners friendly.
M13_FACTIONS = {29612: 513, 29703: 513, 23626: 858, 23539: 859, 23560: 843, 23511: 843, 29471: 466, 29477: 466, 29469: 466, 29470: 466, 41201: 466, 23532: 466, 29428: 466, 29432: 466, 29447: 466, 29468: 466,
                23453: 448, 23454: 395, 23455: 383, 23500: 513, 23514: 514, 23536: 513, 23513: 245, 11470: 219, 23470: 219}
# The surface's own folk (Jabbithole archive, retail sightings in Outpost M-13, merged within 4 m; the Space Fraz
# within 15 m (they roam: nearby sightings are the same animal, a retail minimap shows about ten); the M-13 Miners
# each where seen, the guards where the level 50 rows (28523) were seen, and of the Steady Traveler Mercenaries
# only the two northern sightings (a community tester). The hive's young in the outpost hall are no spawns of the
# document: Scripts.OutpostM13.Event puts a group by each of seven dead miners on the landing (M13_DEAD_MINER_GROUPS).
# name -> (Creature2 ids, faction, Jabbithole creature, [x, y, z]).
# Frizlet pairs beside the five Fraz groups outside the outpost hall (+3/+2 and -2/+3.5 m in x/z; see m13_spawns): a guess.
M13_FRIZLET_PAIRS = [[-220.3, -508.0, -52.3], [-225.3, -508.0, -50.8], [-177.0, -523.0, -100.5], [-182.0, -523.0, -99.0], [-143.0, -450.0, -9.0], [-148.0, -450.0, -7.5], [-138.0, -460.0, -29.0], [-143.0, -460.0, -27.5], [-136.0, -498.0, -76.0], [-141.0, -498.0, -74.5]]
# The three Lonely Lost Larvae (Creature2 29718, achievement 1922), measured in the client: (x, y, z), yaw.
M13_LOST_LARVAE = [[[-466.58, -504.69, 434.6], 139.0], [[-478.99, -504.78, 437.44], 130.35], [[-479.85, -504.73, 424.88], 142.26]]
# The outpost hall between the barracks gate and the way down to the field (x, z; a community tester marked it on
# the client's map between two places measured in the client, -332.44/158.16 and -203.77/-28.08, the outline read
# off that map within a few metres): no Space Fraz inside (retail) and no asteroid strikes in it
# (BezgelorWorld.Scripts.OutpostM13Asteroids keeps the same outline).
# The dead miners (indices into M13_DEAD_MINERS) in the hall by each of which a group of three or four of the
# hive's young waits from the landing on (a community tester marked them on the client's map; Scripts.OutpostM13.Event).
M13_DEAD_MINER_GROUPS = [0, 1, 2, 3, 4, 6, 9]
M13_OUTPOST_HALL = [(-184.2, 171.7), (-283.6, 173.5), (-341.1, 166.0), (-347.7, 82.8), (-330.7, 23.0), (-283.7, -29.6), (-217.0, -38.2), (-162.6, -23.1), (-153.5, 32.6), (-166.0, 142.3)]
M13_SURFACE = {
    'Space Fraz': ([23626], 858, 12022, [[-223.3, -508.0, -54.3], [-198.5, -523.0, -89.2], [-180.0, -523.0, -102.5], [-146.0, -450.0, -11.0], [-141.0, -460.0, -31.0], [-139.0, -498.0, -78.0]]),
    'Space Frizlet': ([23539], 859, 11872, [[-352.0, -511.7, 196.0], [-353.0, -511.0, 191.0], [-356.0, -513.0, 197.0], [-196.0, -523.0, -79.0], [-199.0, -523.0, -89.0], [-192.0, -523.0, -91.0], [-198.0, -523.0, -99.0], [-378.0, -517.0, 208.0], [-384.0, -517.0, 209.0]]),
    'M-13 Security Guard': ([29471, 29477], 466, 28523, [[-228.0, -498.0, 33.0], [-234.0, -498.0, 27.0]]),
    'M-13 Miner': ([29469, 29470], 466, 6106, [[-250.0, -498.0, -3.0], [-253.0, -498.0, -3.0], [-241.0, -498.0, 16.0], [-194.0, -498.0, 17.0], [-197.0, -497.0, 34.0]]),
    'Steady Traveler Mercenary': ([23560, 23511], 843, 11697, [[-200.0, -499.0, -23.0], [-206.0, -499.0, -26.0]]),
}

# The hive in the Abandoned Space Mine (Jabbithole archive, normal rows; see m13_spawns): x, y, z.
# The hive's Hive Pods where the captures saw each (Jabbithole 4432; a community tester: "the pods are all right"),
# and its Infected Miners and Hive Infectors as a community tester placed them in the client: one infector, or four
# infected miners, at each of five places (x, y, z, yaw). They stand from the landing on (phase 2).
M13_HIVE_PODS = [[-364.0, -540.0, 383.0], [-361.0, -540.0, 430.0], [-369.0, -540.0, 393.0], [-371.0, -540.0, 409.0], [-361.0, -540.0, 374.0], [-370.0, -540.0, 430.0], [-325.0, -541.0, 401.0], [-333.0, -538.0, 359.0], [-371.0, -540.0, 386.0], [-368.0, -540.0, 398.0], [-366.0, -540.0, 438.0], [-338.0, -540.0, 445.0], [-348.0, -540.0, 443.0], [-329.0, -540.0, 411.0], [-377.0, -539.0, 418.0], [-327.0, -541.0, 386.0], [-329.0, -540.0, 423.0]]
M13_HIVE_GROUPS = [([-331.90, -537.92, 360.73], -103.07, 'infector', 1), ([-365.64, -540.59, 399.48], 140.54, 'miner', 4),
                   ([-367.74, -540.67, 432.48], 137.86, 'infector', 1), ([-332.20, -541.36, 403.84], -84.50, 'miner', 4),
                   ([-351.93, -540.54, 356.28], 72.62, 'miner', 4)]

CAMP_POINTS = [17257, 17258, 17259, 17260, 17313, 17314, 17315, 17316]
MINER_POINTS = [17261, 17262, 17263, 17264, 17265, 17266, 17267, 17268, 17129, 49828]
# The dead miners' retail places (Jabbithole creature 4419 "Dead M-13 Miner" in Outpost M-13): x, y, z.
M13_DEAD_MINERS = [[-330.0, -506.0, 118.0], [-329.0, -503.0, 151.0], [-314.0, -506.0, 90.0], [-292.0, -506.0, 137.0], [-280.0, -506.0, 103.0], [-265.0, -496.0, 78.0], [-259.0, -506.0, 135.0], [-254.0, -498.0, 63.0], [-235.0, -498.0, 74.0], [-234.0, -503.0, 105.0], [-230.0, -503.0, 121.0], [-224.0, -503.0, 151.0], [-214.0, -503.0, 114.0], [-211.0, -498.0, 61.0], [-196.0, -498.0, 85.0], [-194.0, -498.0, 18.0]]


# The hold's lower exit (towards the stores), measured in the client: where Rorgh comes in.
M13_LOWER_EXIT = [9781.80, -945.25, 5186.51]
M13_LOWER_EXIT_YAW = -89.53

# The Exit Panel (Creature2 23470): measured in the client (the Jabbithole archive's one retail sighting,
# 9687 -926 5035, agrees), facing as measured.
M13_EXIT_PANEL = [9687.39, -926.88, 5035.08]
M13_EXIT_PANEL_YAW = 168.24
# The barracks gate (area prop 2502137) and its Door Controls (measured in the client).
# The end of the run (measured in the client by a community tester): the blue ring beside Milo's shuttle and its ladder out.
M13_EXIT_LADDER = [-403.39, -487.69, 114.59]
M13_EXIT_LADDER_YAW = 173.12
M13_BARRACKS_GATE = [-332.26, -503.97, 156.84]
# (seen in the client: 2 m higher and half a metre further south-west than measured, kept at that height on the wall)
M13_DOOR_CONTROLS = [-335.64, -501.54, 152.41]
M13_DOOR_CONTROLS_YAW = -47.69
# The bridge door (issue #965): the map's area prop 1057013, PRP_Shiphand_Door_000, and the place its unit stands.
M13_BRIDGE_DOOR = [9782.28, -929.38, 5224.59]
# The two ships the map has parked on the surface: (area prop, name, position, yaw = the prop's 2 atan2(y, w) + 180).
M13_PARKED_SHIPS = [
    (1050346, "Landed Ship", [-103.514, -526.743, -165.36], 111.08, 'PRP_Ship_Bandit_000', 'arrival (GC176) lands its own ship'),
    (1250626, "Parked Shuttle", [-414.235, -487.49, 109.544], 82.75, 'PRP_Ship_SmugglerFighter_RustBrown_000', 'departure (GC179) starts its own shuttle'),
]


# The 17 shards of the hold, read off a retail screenshot whose perspective was fitted to three points
# measured in the client (the middle floor plate and the two shards on the front walkway), then pressed
# north-south between the southern walkway shard and the hold's northern edge of shards, measured in the
# client at z 5102.47 (no shard lies further north; 1.5 m kept for the random spread): x, z.
M13_SHARDS = [(9751.25, 5116.56), (9752.56, 5109.07), (9766.89, 5104.0), (9766.0, 5107.69), (9768.55, 5114.75),
              (9777.33, 5108.62), (9789.18, 5113.41), (9803.45, 5105.66), (9799.09, 5116.56), (9807.66, 5111.96),
              (9766.31, 5126.19), (9786.21, 5125.65), (9797.27, 5124.8), (9771.78, 5131.39), (9793.11, 5130.64),
              (9781.27, 5118.18), (9782.31, 5123.86)]
M13_SHARD_FLOOR = -942.9


def shard_points(_anchor):
    """The hold's 17 shards (see M13_SHARDS)."""
    return [[x, M13_SHARD_FLOOR, z] for x, z in M13_SHARDS]


def m13_spawns():
    spawns = []
    n = {}

    def add(phase, creature, name, pos, yaw, basis, source='guess', role=None, encounter=None):
        n[phase] = n.get(phase, 0) + 1
        s = {
            'id': 'p%d-%d' % (phase, n[phase]), 'creature_id': creature, 'name': name,
            'position': [round(pos[0], 2), round(pos[1], 2), round(pos[2], 2)], 'yaw': yaw, 'phase': phase,
            'source': source, 'basis': basis,
        }
        # A spawned creature has no faction unless the capture gives one (the NF world DB has none for
        # this map): the Creature2 row's own, or the creature would stand there neutral (faction 219).
        f = M13_FACTIONS.get(creature, 466 if name.startswith(('Dead', 'Steady', 'Captain', 'Foreman')) else None)
        if f:
            s['faction1'] = f
            s['faction2'] = f
        if role:
            s['role'] = role
        if encounter:
            s['encounter'] = encounter
        spawns.append(s)

    bridge = wl(22152)
    start = wl(16970)
    add(0, 41201, 'Captain Milo', bridge, deg_facing(bridge, start),
        'Objective 1441 "Talk to Captain Milo onboard the Steady Traveler\'s Bridge" at WorldLocation2 22152 (derived); TargetGroup 5308 = Creature2 41201 (derived); standing on the anchor is a guess', 'derived')
    for i, (cid, nm, off) in enumerate([(29428, 'Steady Traveler Mate', (-4, 3)), (29432, 'Steady Traveler Bosun', (4, 3)),
                                        (29447, 'Steady Traveler Engineer', (-3, -4))]):
        pos = [bridge[0] + off[0], bridge[1], bridge[2] + off[1]]
        add(0, cid, nm, pos, deg_facing(pos, start), 'Crew of the Steady Traveler (Creature2 %d) on the bridge: flavor, a guess' % cid)

    # The bridge door: the way out of the first room to the cargo hold, on the map's own door prop 1057013.
    # The mission's own door unit, Creature2 23591, has an animation prerequisite that never holds (4106), so the
    # client kept the prop drawn shut (issue #965); Infestation's door, 22494, is the same model without one.
    add(0, 22494, 'Shiphand Door', M13_BRIDGE_DOOR, -180.0,
        "The bridge's way out to the cargo hold (reports 1575, 1810): Map/ShiphandAsteroidMining places PRP_Shiphand_Door_000.m3 as area prop 1057013 here (identity rotation), 7 m from report 1575's position and 151.6 m from objective 1442's cargo hold (WorldLocation2 33115, radius 150). Creature2 22494 'Shiphand Door - W1232' stands in (the prop's model, display 24764): the mission's own door 23591 has an animation prerequisite (4106, never true), so the client kept it drawn shut (issue #965), as on Rage Logic (tools/research/expedition_door_props.py). Bound to the prop by ActivePropId (an area prop's own id, as the captured Explorer Door 884629). Derived: the place, the unit. Open from the start: the expeditions' designed door rule (Scripts.Expedition), as Fragment Zero's iris doors.", 'derived')
    spawns[-1].update({'entity_type': 4, 'display_info': 24764, 'faction1': 219, 'faction2': 219, 'active_prop_id': 1057013, 'open': True})

    # The Exit Panel: using it completes 262 "Go to the asteroid surface" and phase 2 takes the group
    # down to WorldLocation2 33042. No capture of the map places it; Jabbithole saw it once, in the ship.
    add(0, 23470, 'Exit Panel', M13_EXIT_PANEL, M13_EXIT_PANEL_YAW,
        'Objective 262 "Go to the asteroid surface" (credit: activate Creature2 23470 "Exit Panel"); the place measured in the client by a community tester (9687.39 -928.88 5036.08 standing before it; seen in the client: 2 m higher and a metre further north, kept at that height on the wall), the Jabbithole archive\'s one retail sighting agrees (9687 -926 5035); the facing as measured', 'reference')

    # The barracks gate on the surface (map prop 2502137, closed) and its Door Controls, which appear when
    # the ten datachrons (656) are in (phase 8) and open it (Scripts.OutpostM13).
    add(0, 41224, 'Barracks Door', M13_BARRACKS_GATE, -180.0,
        "The barracks' gate on the surface, the way to the mine: Map/ShiphandAsteroidMining places PRP_Shiphand_Door_000.m3 as area prop 2502137 here, 5.7 m from the Door Controls measured in the client. Creature2 41224 'W1319 - Barracks Door (Controller Unit)' (CreationTypeEnum 4, display group 27351 = display 24764, the bridge door's model) is bound to it by ActivePropId (an area prop's own id) (derived). Closed until the Door Controls (41221) are used (Scripts.OutpostM13; retail, a community tester); the facing as the bridge door's (guess)", 'derived')
    spawns[-1].update({'entity_type': 4, 'display_info': 24764, 'faction1': 219, 'faction2': 219, 'active_prop_id': 2502137})

    # The parked ships: a cinematic hides the world's units, not the map's props. The cinematics take these
    # away through a unit bound to each (Cinematic.ShiphandScene); this one gets the prop back.
    for prop, name, pos, yaw, model, film in M13_PARKED_SHIPS:
        add(0, 34156, name, pos, yaw,
            "Map/ShiphandAsteroidMining places %s.m3 as area prop %d here (derived: the place and the facing). The %s in the same spot, and a cinematic hides the world's units but not the map's props: a community tester saw both ships. Creature2 34156 'Generic Unit - Cinematic Active Prop Controller 1' (no model of its own) is bound to the prop by ActivePropId, as the capture has it on the arrival props of other maps (Crimson Isle's 1622093, creature_spawns.json 971): the cinematic's own 34156 takes the ship away meanwhile (Cinematic.ShiphandScene), and this unit gets the prop back when it ends. That retail had one here is a guess" % (model, prop, film))
        spawns[-1].update({'position': pos, 'entity_type': 10, 'display_info': 21780, 'keep_height': True, 'active_prop_id': prop})

    add(8, 41221, 'Door Controls', M13_DOOR_CONTROLS, M13_DOOR_CONTROLS_YAW,
        "Creature2 41221 'W1319 - Door Controls (Barracks Exit)' (CreationTypeEnum 10, activate spell 42455 of the same name) (derived); the place and facing measured in the client by a community tester (-335.29 -503.54 152.06, yaw -47.69; seen in the client: 2 m higher and half a metre further south-west, kept at that height on the wall), the Jabbithole archive's retail sighting agrees (creature 4454, -336 -501 152). Retail: usable once the ten datachrons are in (a community tester; on normal 'search the mine' (1439) opens in that moment). On veteran the gathering (4701) and the raiders' camp (4697, 4700) come between the two and lie beyond the gate, so it appears with phase 8 ('succeeded:656') and opens the barracks gate (41224, Scripts.OutpostM13)", 'reference')
    spawns[-1].update({'faction1': 219, 'faction2': 219, 'keep_height': True})

    # The cargo hold: the Accelerite Shards lie on the floor and the marauders come for them
    # (BezgelorWorld.Scripts.OutpostM13Shards spawns the thieves at the exits); Rorgh comes in
    # through the lower exit when the twelfth marauder is dead (phase 7, "succeeded:253").
    hold = wl(23113)
    for p in shard_points(hold):
        add(1, 23451, 'Accelerite Fragment', p, 0.0,
            'Objective 252 "Defend the Accelerite Shards" (optional, count 1; the number of shards is not in the tables, retail footage shows 17 and 15); TargetGroup 2447 = Creature2 23451 "Accelerite Fragment - W1319 - Quest Object" (derived). Places read off a retail screenshot of the hold (retail-shard-layout), its perspective fitted to three points measured in the client (the middle floor plate 9782.26 -942.55 5103.65 and the two shards on the front walkway 9770.89 -943.09 5130.33, 9792.22 -943.17 5131.18): within about 2 m; one shard hidden behind the character is a guess. Each run moves them up to 1.5 m at random (Scripts.OutpostM13.Event)')
        # (sent at the measured floor height: the client's terrain lookup set them about 4 m up in the hold)
        spawns[-1].update({'keep_height': True})
    add(7, 23455, '"Ransacker" Rorgh', M13_LOWER_EXIT, M13_LOWER_EXIT_YAW,
        'Objective 254 "Kill $(creature=23455)" (derived, boss: Creature2 difficulty 5); retail: he comes in through the hold\'s lower exit when the twelfth marauder of 253 is dead, the place measured in the client (designed)', 'designed', role='boss', encounter='rorgh')

    krause = wl(33042)
    add(2, 29468, 'Foreman Krause', krause, 0.0,
        'Objective 1440 "Find $(creature=29468) on Outpost M-13" at WorldLocation2 33042 (derived); TargetGroup 5295 = Creature2 29468 (derived)', 'derived')
    # The dead miners where the retail captures saw them (Jabbithole creature 4419, 16 places; 10 datachrons
    # are needed), each in one of the nine poses by turns.
    poses = [29512, 29578, 29579, 29581, 29582, 29583, 29585, 29586, 29587]
    for i, p in enumerate(M13_DEAD_MINERS):
        add(2, poses[i % len(poses)], 'Dead Miner', p, round((i * 36.0) % 360, 1),
            'Objective 656 "Collect Datachrons from the dead miners on M-13" (10); TargetGroup 10832/10833/10834 = Creature2 29512..29587 (derived). The 16 places where the retail captures saw Jabbithole creature 4419 "Dead M-13 Miner" in Outpost M-13 (reference); the pose of each (one of the nine Creature2 rows) and its facing are a guess', 'reference')

    # The surface's creatures and folk where the retail captures saw them (phase 2, with the group's arrival).
    for name, (cids, _faction, jh, points) in M13_SURFACE.items():
        for i, p in enumerate(points):
            add(2, cids[i % len(cids)], name, p, round((i * 137.5) % 360 - 180, 1),
                'Retail sightings of Jabbithole creature %d "%s" (level 13) in Outpost M-13, merged within %s (reference); the facing is a guess'
                % (jh, name, {'Space Fraz': '15 m: Fraz roam, so nearby sightings are the same animal seen at different times; a retail minimap shows about ten. None inside the outpost hall (M13_OUTPOST_HALL; retail, a community tester)', 'M-13 Miner': '0 m: each where it was seen (a community tester)', 'Steady Traveler Mercenary': '4 m, only the two northern spots (a community tester)'}.get(name, '4 m')),
                'reference')
        if name == 'Space Frizlet':
            for i, p in enumerate(M13_FRIZLET_PAIRS):
                add(2, 23539, name, p, round((i * 137.5) % 360 - 180, 1),
                    'Space Frizlets beside the Space Fraz (Creature2 23539, neutral to players, faction 859): a retail minimap of the surface shows about fourteen yellow dots between the red Fraz, mostly in pairs (a community tester), the Jabbithole archive saw few (players rarely fight a neutral animal). A pair 3 to 4 m from each of the five Fraz groups outside the outpost hall is a guess')

    # The Lonely Lost Larvae for "Love of the Larva" (1922): friendly, activated once each (Creature2 29718).
    for p, yaw in M13_LOST_LARVAE:
        add(2, 29718, 'Lonely Lost Larva', p, yaw, 'Achievement 1922 "Love of the Larva" (type 15: interact with Creature2 29718) (derived); Creature2 29718 \'Lonely Lost Larva - Shiphand - Asteroid Mine - W1319 - Mini Pet\' (Friendly To All 219, activate spell 31722, a 2.5 s activation) (derived). One larva at each of three places measured in the client by a community tester, facing as measured (retail: friendly, clicked once for the achievement)', 'reference')
        spawns[-1].update({'faction1': 219, 'faction2': 219})

    camp = wl(49536)
    for i, loc in enumerate(CAMP_POINTS):
        p = wl(loc)
        add(3, 23453, 'Novaburn Corsair', p, wl_yaw(loc) if wl_yaw(loc) is not None else deg_facing(p, camp),
            'Objective 4697 "Kill the Novaburn Marauders on M13" (8) at WorldLocation2 49536 and "Marauder Wave 1/2" (4733, 4734, same anchor) (derived). Eight WorldLocation2 rows of world 1319 that no objective uses lie within 30 m of that anchor (17257-17260, 17313-17316): two waves of four. A raider on each is a guess about what the rows are (position derived, assignment guess)')
    leader = wl(49537)
    add(3, 23454, 'Novaburn Leader (Plunderer)', leader, deg_facing(leader, wl(49538)),
        'Objective 4700 "Kill the Novaburn Leader" at WorldLocation2 49537 (derived); there is no leader creature, a Plunderer stands in (guess)', 'guess', role='elite', encounter='novaburn_leader')

    a, b = wl(17282), wl(17235)
    # The hive: the Hive Pods where the captures saw each, and the infectors and infected miners as placed in the
    # client by a community tester (M13_HIVE_GROUPS); all from the landing on (phase 2), as in retail.
    hive_basis = 'Objective 256 "Defeat Hive Pods, Infected Miners and Hive Infectors in the Abandoned Space Mine" (30); TargetGroup 10835 = Creature2 23536/23514/23500 (derived). '
    for i, pos in enumerate(M13_HIVE_PODS):
        add(2, 23514, 'Hive Pod', pos, round((i * 137.5) % 360 - 180, 1),
            hive_basis + 'Retail sightings of Jabbithole creature 4432 "Hive Pod", each where it was seen (reference); stands from the landing on (retail, a community tester); the facing is a guess', 'reference')
    # The miners face their group's way give or take 60 degrees, drawn once (seed 1319) so the data stays the same.
    turn = random.Random(1319)
    # (`count`, not `n`: `add` counts the spawns in `n`.)
    for pos, yaw, kind, count in M13_HIVE_GROUPS:
        cid, nm = (23536, 'Hive Infector') if kind == 'infector' else (23500, 'Infected Miner')
        for j in range(count):
            a = j * 2 * math.pi / count
            p = pos if count == 1 else [pos[0] + 2.0 * math.cos(a), pos[1], pos[2] + 2.0 * math.sin(a)]
            face = yaw if count == 1 else round(((yaw + turn.uniform(-60, 60) + 180) % 360) - 180, 2)
            add(2, cid, nm, p, face,
                hive_basis + 'Placed in the client by a community tester (%s %s %s, facing %s: %s); four miners stand 2 m round the place, each turned at random up to 60 degrees off the facing (a community tester asked; guess); from the landing on (retail)' % (pos[0], pos[1], pos[2], yaw, 'one infector' if count == 1 else 'four infected miners'), 'reference')
    add(5, 23513, 'Hive Queen', [b[0], b[1], b[2] - 4.0], 180.0,
        'Objective 257 "Kill the $(creature=23513) in the Abandoned Space Mine" at WorldLocation2 17235 (derived); TargetGroup 5318 = Creature2 23455/23513/69078 (derived); at the end of the mine (guess)', 'guess', role='boss', encounter='hive_queen')

    shuttle = wl(51261)
    add(6, 23532, 'Captain Milo', shuttle, 0.0,
        'Objective 5134 "Head to Captain Milo\'s shuttle outside the mine" at WorldLocation2 51261 (derived, completes the event: flag 0x10)', 'derived')
    # The end: a blue ring beside the shuttle (stepping in completes 5134, the event's `centers`) and the shuttle's
    # ladder out of the expedition. (No extra shuttle unit: the shuttle is part of the map; retail shows no second one.)
    add(6, 69886, 'Objective Ring', M13_END_RING, 0.0,
        "The ring that marks the end (retail: a blue ring here, stepping in completes the expedition; the place measured in the client by a community tester). Creature2 69886 'W1319 - Gather Marker Veteran Outside' is this map's only ring unit (display group 32958, the client's objective ring); that it serves here too is a guess")
    spawns[-1].update({'faction1': 219, 'faction2': 219})
    add(6, 36660, 'Return to Nexus', M13_EXIT_LADDER, M13_EXIT_LADDER_YAW,
        "The shuttle's ladder out (retail: a ladder that takes the group out, at about this place measured in the client by a community tester; the Jabbithole archive's 'Return to Nexus', 4439, seen once at -404 -487 115). Creature2 36660 (named 'Return to Nexus', text 335030; entity type 14, InstancePortal 16, activate spell 39942, range 3 m, display group 25578 = PRP_Tools_Ladder_Tan_000) (derived); stands from 'Head to Captain Milo's shuttle' on (guess)", 'reference')
    spawns[-1].update({'entity_type': 14, 'faction1': 219, 'faction2': 219})
    return spawns


# The open-world doors to the expedition: Creature2 rows "W1319 - Transport to Steady Traveler" (entity
# type 14, InstancePortal 15 Dominion / 29 Exile, levels 12-16), spawned in the static spawn data of
# Algoroc (world 51) and Auroria (world 22). Found by listing the Creature2 rows that name W1319.
M13_PORTALS = [
    {"kind": "open_world_portal", "label": "W1319 - Transport to Steady Traveler (Exile), Algoroc", "world_id": 51,
     "creature_id": 36642, "instance_portal_id": 29, "position": [4367.97, -1057.19, -3978.62], "yaw": -40.2,
     "source": "derived",
     "basis": "creature_spawns.json world 51 (object spawns): Creature2 36642 'W1319 - Transport to Steady Traveler (Exile)', entity type 14, InstancePortal 29 'Steady Traveler' levels 12-16"},
    {"kind": "open_world_portal", "label": "Exile Transport to Steady Traveler - W1319 - Quest Object, Algoroc", "world_id": 51,
     "creature_id": 51805, "instance_portal_id": 29, "position": [3023.4, -932.8, -2943.56], "yaw": -78.4,
     "source": "derived",
     "basis": "creature_spawns.json world 51 (object spawns): Creature2 51805 'Exile Transport to Steady Traveler - W1319 - Quest Object - CM1', entity type 14, InstancePortal 29"},
    {"kind": "open_world_portal", "label": "W1319 - Transport to Steady Traveler (Dominion), Auroria", "world_id": 22,
     "creature_id": 23765, "instance_portal_id": 15, "position": [-4881.05, -930.88, -95.77], "yaw": 9.6,
     "source": "derived",
     "basis": "creature_spawns.json world 22 (object spawns): Creature2 23765 'W1319 - Transport to Steady Traveler (Dominion)', entity type 14, InstancePortal 15 'Steady Traveler' levels 12-16"},
    {"kind": "open_world_portal", "label": "Transport to Steady Traveler - Ellevar - CM1 (Dominion), Auroria", "world_id": 22,
     "creature_id": 51752, "instance_portal_id": 15, "position": [-2375.09, -770.31, -3383.74], "yaw": 11.5,
     "source": "derived",
     "basis": "creature_spawns.json world 22 (object spawns): Creature2 51752 'Transport to Steady Traveler - Ellevar - CM1', entity type 14, InstancePortal 15"},
    {"kind": "exit_portal", "label": "Return to Nexus (the shuttle's ladder at the end)", "world_id": 1319,
     "creature_id": 36660, "instance_portal_id": 16, "position": M13_EXIT_LADDER, "yaw": M13_EXIT_LADDER_YAW,
     "provenance": "reference",
     "basis": "Creature2 36660 (named 'Return to Nexus' in the client, text 335030; entity type 14, InstancePortal 16 = exit, activate spell 39942 'Returning to Nexus', display group 25578 = PRP_Tools_Ladder_Tan_000) (derived): retail has a ladder at Milo's shuttle that takes the group out, the Jabbithole archive's 'Return to Nexus' (4439, a ladder) seen once at -404 -487 115; the place measured in the client by a community tester (about there). It stands from 'Head to Captain Milo's shuttle' on (phase 6, guess)"},
]


# Where the Exit Panel sets the group down on the surface (Scripts.OutpostM13.Event has the same place): measured in the
# client by a community tester, the facing too (112.35 degrees).
M13_ARRIVAL = [-121.55, -520.33, -158.35]
M13_ARRIVAL_YAW = 1.9609
# Beside Foreman Krause: half way on the straight line from him (WorldLocation2 33042) to the M-13 Security Guard at
# -234 27, two places people stand on the same floor; facing the outpost hall.
M13_BY_KRAUSE = [-237.32, -497.93, 22.18]


def m13_holocrypts():
    """Where a dead player wakes, and where one left on the ship is taken (Scripts.OutpostM13)."""
    return {
        "stations": [
            {"name": "the Steady Traveler", "position": [round(c, 2) for c in wl(16970)], "yaw": 0.0, "until": 262},
            {"name": "the landing place on the asteroid", "position": M13_ARRIVAL, "yaw": M13_ARRIVAL_YAW, "after": 262},
            {"name": "Foreman Krause's outpost", "position": M13_BY_KRAUSE, "yaw": 3.1416, "after": 1440},
            {"name": "the Abandoned Space Mine", "position": [round(c, 2) for c in wl(17282)], "yaw": 3.1416, "after": 1439},
        ],
        "source": "guess",
        "basis": "Where a player who dies wakes: the nearest of the places the group has reached (`after`: the objective that "
                 "reaches it). The Steady Traveler counts until the group has left it (262): no way leads from the ship to "
                 "the asteroid but the Exit Panel's one move of the group. The places are the group's own landing place "
                 "(measured in the client), a spot beside Foreman Krause (WorldLocation2 33042, objective 1440) and the "
                 "place that completes 'Search the Mine' (WorldLocation2 17282, objective 1439: beyond the barracks gate, "
                 "so it counts only once somebody has gone through it) (derived); that a player wakes there is our choice, as no "
                 "source shows a death in this expedition. No Holo-Crypt unit stands there."
    }


def m13_doc():
    start = wl(16970)
    return {
        "schema": "bezgelor.instance.v2",
        "generated_by": "tools/research/expedition_definitions.py (docs/research/2026-10-11-matching.md) from docs/raids/expeditions-and-shiphands.md, PublicEventObjective rows of event 108, WorldLocation2, Creature2 and TargetGroup",
        "slug": "outpost-m-13",
        "name": "Outpost M-13",
        "kind": "expedition",
        "world_id": 1319,
        "world_asset": "Map/ShiphandAsteroidMining",
        "zone_ids": [1540, 1541, 1183, 1184, 1185, 1186],
        "public_event_ids": [108],
        "matching_game_map_ids": [73, 80, 116],
        "level": {"normal_creature_level": 14, "veteran_creature_level": 50, "portal_level_range": [12, 50], "source": "guess",
                  "basis": "MatchingGameType 59 'Expeditions - 12+' (derived); the creatures' level is a guess one above the entry level. "
                           "Veteran: the Prime maps of world 1319 (MatchingGameMap 80 and 116, recommended item level 55) are "
                           "MatchingGameTypes 88 and 82, minLevel and maxLevel 50 (derived)"},
        "group_size": {"max": 5, "source": "derived", "basis": "MatchingGameType 59 teamSize 5"},
        "lockout": {"period": "none", "source": "reference", "basis": "Expeditions had no lockout."},
        "spawn_source": "instance",
        "coordinate_note": "position = [x, y, z] with y up; yaw in degrees about +y",
        "labels": {"derived": "from client tables or the NF world database (table and row cited in basis)",
                   "reference": "from a public guide or video (URL in basis)", "guess": "extrapolated (reasoning in basis)"},
        "entrances": [
            {"kind": "start", "label": "expedition start (players appear here, aboard the Steady Traveler)", "world_id": 1319,
             "world_location_id": 16970, "position": [round(c, 2) for c in start], "yaw": 0.0, "source": "derived",
             "basis": "NF world DB Instance/Expedition/Outpost M13.sql: map_entrance (mapId 1319, team 0, WorldLocation2 16970)"},
            {"kind": "outpost", "label": "arrival on Outpost M-13 (the Steady Traveler's airlock leads here)", "world_id": 1319,
             "world_location_id": 33042, "position": [round(c, 2) for c in wl(33042)], "yaw": 0.0, "source": "guess",
             "basis": "WorldLocation2 33042 is where objective 1440 sends the players first (derived); using it as the airlock's far side is a guess"}
        ] + M13_PORTALS,
        "routes": {"holocrypts": m13_holocrypts()},
        "objectives": [],
        "spawns": m13_spawns(),
        "encounters": ENCOUNTERS_M13,
        "phases": {"event_id": 108, "basis": "Designed rooms (expedition_definitions.py): see public_event_definitions.json phase_on", "counts": {}},
        "notes": [
            "Open-world doors: four Creature2 'Transport to Steady Traveler' portals (entity type 14) stand in the static spawn data of Algoroc (Exile) and Auroria (Dominion), InstancePortal 29 and 15, levels 12-16; the expedition is also entered through the group finder, !instance enter 1319 or the admin portal.",
            "Exit portals exist as Creature2 rows (23596 'Return to Nexus', 23611 'Taxi to Deradune', 36660 'Taxi to Algoroc', InstancePortal 16); no capture places them, 36660 (named 'Return to Nexus' in the client) stands as the shuttle's ladder at the end (phase 6, place measured in the client). Players can also leave with the group finder's Leave button (ClientMatchingMatchLeave), !instance leave or the end of the match.",
            "Encounter scripts (script blocks of the encounters): tools/research/expedition_encounters.py."
        ],
        "sources": ["docs/raids/expeditions-and-shiphands.md"]
    }


DEFINITIONS = os.path.join(DATA, 'public_event_expeditions.json')
INSTANCE = os.path.join(DATA, 'instances', 'outpost-m-13.json')


def definitions_doc():
    """The definitions file with events 781 and 108 replaced: the other events stay as they stand."""
    d = json.load(open(DEFINITIONS))
    events = [e for e in d['events'] if e['id'] not in (EFTE['id'], M13['id'])]
    events += [canonicalise(EFTE), canonicalise(M13)]
    events.sort(key=lambda e: e['id'])
    d['events'] = events
    return d


def instance_doc():
    doc = m13_doc()
    counts = {}
    for s in doc['spawns']:
        counts[str(s['phase'])] = counts.get(str(s['phase']), 0) + 1
    doc['phases']['counts'] = counts
    return canonicalise(doc)


# What a regeneration alone decides about a spawn: the unit, where it stands and how it is carried, and whether a
# `switch` gates it. `basis` and `provenance` are prose its editors write and revise, and `keep_height` is set by
# hand on some rows, so the check compares the placement and the switched keys.
SPAWN_FIELDS = ('id', 'creature_id', 'name', 'position', 'yaw', 'phase', 'entity_type', 'display_info',
                'faction1', 'faction2', 'active_prop_id', 'open', 'switch', 'role', 'encounter')


def placement(doc):
    """The document with the spawns keyed by id and the prose dropped, as --check compares it."""
    return dict({k: _no_basis(v) for k, v in doc.items() if k != 'spawns'},
                spawns={s['id']: {k: s[k] for k in SPAWN_FIELDS if k in s} for s in doc['spawns']})


def _no_basis(obj):
    if isinstance(obj, dict):
        return {k: _no_basis(v) for k, v in obj.items() if k != 'basis'}
    if isinstance(obj, list):
        return [_no_basis(v) for v in obj]
    return obj


def render(doc, indent):
    """The bytes `json.dump(doc, ..., indent=indent)` writes."""
    import io
    buf = io.StringIO()
    json.dump(doc, buf, indent=indent)
    return buf.getvalue()


def main(argv):
    instance = instance_doc()
    definitions = definitions_doc()
    if '--check' in argv:
        stale = []
        if placement(json.load(open(INSTANCE))) != placement(instance):
            stale.append(INSTANCE)
        if open(DEFINITIONS).read() != render(definitions, 2):
            stale.append(DEFINITIONS)
        if stale:
            raise SystemExit('stale, re-run tools/research/expedition_definitions.py: %s' % ', '.join(stale))
        print('outpost-m-13.json and public_event_expeditions.json are current')
        return
    with open(INSTANCE, 'w') as f:
        f.write(render(instance, 1))
    with open(DEFINITIONS, 'w') as f:
        f.write(render(definitions, 2))
    print('wrote outpost-m-13.json (%d spawns) and the definitions of 781 and 108' % len(instance['spawns']))


if __name__ == '__main__':
    main(sys.argv[1:])
