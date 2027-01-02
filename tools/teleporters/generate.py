#!/usr/bin/env python3
"""Teleporter pairs: the Exo-Lab doors and the other Eldan teleporters (#383).

Retail moved a player through an Eldan Teleporter on the server (a trigger on an
invisible unit beside the pad); no client table holds the destination. What the
client tables and the retail captures do hold is both ends of each door:

  * Rule `quest_direction` (derived): a quest direction (QuestDirection, QuestDirectionEntry) is the
    client's own list of "where to go next, by the zone you are in", innermost first. Where an entry
    for an interior zone is followed by an entry for an unrelated zone, the second entry's
    WorldLocation2 is the door on the outside and the interior zone's exit marker
    (WorldZone.worldLocation2IdExit) is the pad inside. Only directions of teleporter quests
    (an objective text naming a teleporter) or of Exo-Lab / Exo-Site / Lab zones count, so a cave you walk
    into is not a door. The outside end is moved to the retail capture's invisible unit "Generic
    Invisible Creature - Simple" (Creature2 21956) when one stands within 30 units: the capture put it
    at each Exo-Lab door. A door marker that stands on a captured teleporter pad unit is a door whatever
    the quest says, and its zone's exit marker may have the default radius (the Elder Vault's pads to
    Engineering Sublevel Theta and Security Hub Sigma, report 48); a door already paired by the strict
    reading keeps that pair, and one named after two zones as often is left out.
  * Rule `paired_spawns` (guess): two captured pad units whose Creature2 descriptions differ only in
    one word of a pair (Outside / Inside, Entrance / Exit, Top / Bottom, Upper / Lower), one spawn each
    in the same world: one is the other's pad. Consoles and panels (units you use) are left out.
  * Rule `pad_controller` (derived): an EnterZone objective whose map marker stands on a captured
    "Q<quest> - Teleport Pad Controller" unit leads into the objective's zone: the marker is the pad outside,
    the zone's exit marker (WorldZone.worldLocation2IdExit) the pad inside ("Making Contact", 6969, into the
    Augmentation Chamber below Camp Viridian, and the Celestion quests after it).
  * Rule `twin_quest_pads` (guess): one teleporter unit captured twice in a world, each spawn on a marker the
    directions of one quest point at: a pad pair between those places (the Water Temple of "The Sunken Temple").
    Its trigger (`radius`) is the pad's own size, the pad display's hitRadius times the unit's modelScale.
    A pair a recording of the live game shows (RECORDED_TWINS) is `reference`, and its way is a `cut` without the
    loading picture.
  * Rule `enter_zone_pads` (derived): an EnterZone objective whose map marker stands on a captured
    teleporter pad (a creature or an object spawn), into a zone whose exit marker stands on a captured pad
    too: the marker is the door and the exit marker the pad inside ("Deciphering the Unknown", 6878, the
    Ellevar Teleporter into the Bio-Mech AH47 Complex; reports 650 and 651).

  * Rule `way_out_direction` (guess): a step that names a teleporter, and the way out of the zone it leads into, the
    entry a direction lists first for that zone when its target stands outside: the step's marker and that entry are
    a pad pair (Beryl Forest, Exo-Lab 22).
  * Rule `mutual_directions` (derived): two floors whose directions send a player on each to a captured pad on it,
    each the way to the other floor (the Bio-Mech AH47 Complex's Level One, Level Two and Recombination Chamber;
    reports 1342 and 1086).
  * Rule `lab_in_zone` (derived): rule 1's door for a lab that is a child zone of the zone outside it, where the
    door marker stands on a captured pad (Exo-Lab 22 under Scarhide Camp, Crimson Isle; report 130).
  * Rule `map_pads` (derived): a direction lists an interior zone and then a marker for anyone elsewhere, and both that
    marker and the zone's exit marker stand on a teleport pad of the client's own map (`MAP_PADS`): the door and the
    pad inside, though no text names a teleporter and no pad unit was captured (Derelict Silo E23, Farside, issue 3266;
    the two Command Centers of the Corrupted Installation, Southern Grimvault, issue 3170).
  * Rule `zone_chain` (derived): rule 1's door for the rooms of a facility named in `CHAIN_ZONES`: its directions give
    the way in room by room, though its quests name no teleporter and its exit markers have the default radius (the
    Nursery in Blighthaven, from its entrance to the Genesis Chamber; issue 3265).
  * Rule `quest_pad` (derived): a direction of a quest that has a pad unit of its own ("q7922 exile jungle
    teleporter") lists a room and then a marker for anyone elsewhere: that marker is the door, the room's exit marker
    the pad inside (the Primary Security Matrix rooms of Farside's Bio-Dome 3; issue 3949). Where the client draws
    the unit switched off under a prerequisite, the way in names it (`closed_by`) and carries nobody who meets it.
  * Rule `lab_floors` (derived): rule 1's door between two floors of one lab. Rule 1 takes a door inside a lab only where
    its quest names a teleporter, because most of them are doorways of one floor; where the door marker and the exit
    marker are TWIN_VERTICAL or more apart in height nobody walks from one to the other, so the door is a pad (the
    upper hall of Exo-Lab 729 and the Kinetic Enhancement Lab below it; issue 3940). An end whose marker has the default
    facing takes the facing of the marker beside it that has one.
  * Rule `sim_core_pads` (derived): a direction entry for a Sim Core followed by the way in for anyone elsewhere, a
    marker on a captured "Generic Transimulation Core Entrance Teleporter" (Creature2 47375): the door. The pad inside
    is the Sim Core's exit marker, or, where it has none, its own marker at the place the other Sim Cores' exit
    markers stand in their rooms (Sim Core A-01, H-01, M-24; reports 1672, 712, 1811, 1640).

Where a player lands (the `arrival` of a record's `to` end) is not the pad end itself: a captured
pad unit stands at the foot of the pad, about 4.7 units under the pad's top where the map marker
is (report 45: landing on the unit put the player under the Elder Vault's pad). An end whose marker
stands on its pad (within ON_PAD sideways) lands on the marker, and so does an end whose unit stands
more than MARKER_GAP sideways from its marker (the unit is not under that pad: Exo-Lab A37's inner
unit is 29 units from the marker, in the wall at the end of the hall, reports 347 and 537); any other
captured pad unit lands the median height of a marker above its pad unit higher (the client drops a
player onto what is below); an end that is a marker lands on it.

Each pair gives two records, one per direction. Records with `rule` designed are hand-written and kept on
regeneration; one may lead one way only (`reverse` null, `one_way` says why). `apps/bezgelor_data/priv/data/eldan_teleporters.json`
is checked in so the pairs can be read and argued with; docs/design/designed-values.md ("Teleporters")
records the runtime rules (trigger radius, arrival, re-arming).

Designed arrivals (`DESIGNED_ARRIVALS`): where a captured arrival is under the floor it lands on, the record
carries a `designed_arrival` beside the captured `arrival`. The runtime uses it
(docs/design/designed-values.md, "Teleporters").

Usage (from the repository root; needs the client tables):

    python3 -I tools/teleporters/generate.py [--client-db $XDG_DATA_HOME/bezgelor/client-data/DB]
"""
import argparse
import collections
import json
import math
import os
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')  # external inputs live here by default
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/')

# Designed arrivals, by record id: where the captured arrival stands under the floor a player can stand on. None at
# present: Exo-Lab 83's way in had one (reports 2011, 2155), which did not help (report 2336 fell straight down at its
# x and z); the way in now lands on the lab's own pad (`pad_inside`). Designed (docs/design/designed-values.md,
# "Teleporters").
DESIGNED_ARRIVALS = {}
sys.path.insert(0, os.path.join(ROOT, 'tools/tbl_extractor'))
sys.path.insert(0, os.path.join(ROOT, 'tools/provenance'))

# The unit the retail captures put at each Exo-Lab door and at the pads inside Exo-Lab A37.
INVISIBLE_UNIT = 21956
SNAP_RANGE = 30.0          # a door marker is moved to the invisible unit when one stands this close
MIN_SEPARATION = 12.0      # the two ends of a pair are at least this far apart, or it is not a door
TWIN_HORIZONTAL = 60.0     # a shaft: the twin pads of one unit are this close sideways ...
TWIN_VERTICAL = 40.0       # ... and at least this far apart in height
ON_PAD = 2.0               # a marker this close sideways to its pad unit stands on the pad
PAD_RISE = 8.0             # ... and at most this much above or below it (a pad's marker is about 4.7 up)
MARKER_GAP = 6.0           # a unit further than this sideways from its marker is not under the marker's pad: land
                           # on the marker (BezgelorWorld.Teleporters puts a second trigger there for the same gap)
PAIR_RANGE = 12.0          # a door marker's pair (the next id) this close to the zone's exit marker is the pad inside

TELEPORTER_TEXT = re.compile(r'teleporter|teleport pad|teleport platform', re.I)
# An Eldan lab: "Exo-Lab 79", "Exo-Site", and the labs named without the prefix ("Primal Kinesis Lab 9" of "The
# Megadroids", 7768; "Integral Functions Lab" of 8217-8219): the same door in their directions, a door marker
# beside a pad inside, 240 to 320 units apart in height, and a marker id one apart from the other end.
LAB_ZONE = re.compile(r'exo-?lab|exo-?site|\blab\b', re.I)
# Pad pairs by name: (a, b) swapped for each other in an otherwise equal description.
NAME_PAIRS = [('outside', 'inside'), ('entrance', 'exit'), ('top', 'bottom'), ('upper', 'lower')]
# Units you use (a panel, a console, a control) are not pads you step on.
NOT_A_PAD = re.compile(r'panel|console|control|terminal|switch|door', re.I)
# A quest's invisible unit at a pad (rule 5): "Q6969 - Teleport Pad Controller - Celestion T2E2 (Quest Flavor)".
PAD_CONTROLLER = re.compile(r'^Q\d+ - Teleport Pad Controller\b', re.I)
# A pad unit made for one quest (rule `quest_pad`): "q7922 exile jungle teleporter - farside tract 1 - twh".
QUEST_PAD = re.compile(r'^q(\d+)\b.*\bteleporter\b', re.I)
# ModelSequence 1118 is read as the off look of the Eldan pad (Creature2DisplayInfo 26221): twelve other units drawn with it
# play 1120 under a condition and 1118 otherwise. Against it: 54202, a working pad of that model, always plays 1118. On
# another pad's model (27559, Zone.PortalPads) 1118 is the lit look.
AP_STATE0_IDLE = 1118
ELDAN_PAD_DISPLAY_GROUP = 28504   # its one entry is display 26221
ENTER_ZONE = 17
# Facilities whose rooms are joined by pads (rule `zone_chain`): the zone around the rooms, the quests whose
# directions give the way in room by room (others, as 9537's, list the chambers side by side), and what shows the pads.
CHAIN_ZONES = {
    4310: ({9014, 9015, 9016, 9017},
           'A recording of the live game goes through all the pads, both ways '
           '(https://www.youtube.com/watch?v=pELeR-F4CAE, 26:32 to 51:24): the entrance hall, the Nursery Checkpoint, the '
           'Observation Rooms (30:13), the Transfusion Chamber (37:17), the Genesis Chamber (39:07) and the six chambers '
           'one after the other (41:57 to 47:18); which of the six pads leads to which chamber is read from the directions'),
    # The way into the Phagelab (GitHub #2453), two rooms in a row under Western Grimvault: "Down into the Phagelabs" (8164).
    2299: ({8164},
           'A recording of the live game takes this pad (https://www.youtube.com/watch?v=Lrd1_zXyoVw, 1:46), from the '
           'platform of Bio-Mech Facility Alpha to the south pad of the Divergence'),
    2298: ({8164},
           'A recording of the live game takes this pad (https://www.youtube.com/watch?v=Lrd1_zXyoVw, 2:36), from the '
           'north-east pad of the Divergence to the first level of the Phagelab, where the step "Enter the Phagelabs" is done'),
}
# Markers that stand on a teleport pad of the client's map (rule `map_pads`): WorldLocation2 -> the model and the uid of
# the prop (art/prop/constructed/floors/eldan/). The marker is on the pad's top, at most 0.5 m from its middle; those of
# the Corrupted Installation stand 3.0 to 3.7 m above the prop's own origin, on a teleport sign (prp_sign_pod_teleport_002)
# each. Read from the client's map files, which this tool does not open. Only pads that were looked up are here: a
# marker that is missing may stand on one too.
MAP_PADS = {
    21036: ('prp_floor_pod_teleport_002', 1195363),    # Ravenous Ravine (Farside), outside Derelict Silo E23
    21001: ('prp_floor_pod_teleport_002', 1190383),    # inside the silo
    # The Command Centers of the Corrupted Installation (Southern Grimvault), the Dominion's and the Exiles'
    30434: ('prp_floors_eldan_strain_teleport_000', 2178773),
    30451: ('prp_floors_eldan_strain_teleport_000', 700085165951),
    32194: ('prp_floors_eldan_strain_teleport_000', 2210077),
    32195: ('prp_floors_eldan_strain_teleport_000', 700085201809),
    29846: ('prp_floor_pod_teleport_002', 2280372),          # Windfall Digsite (Auroria), outside the XT-9 Element Augment Complex
    29847: ('prp_floor_pod_teleport_002', 1262722665399),    # inside the complex
    38138: ('prp_floor_pod_teleport_002', 2738743),          # Celestion, down into the Arachnotorium
    38139: ('prp_floor_pod_teleport_002', 2933379),          # inside the Arachnotorium
    41291: ('prp_floor_pod_teleport_002', 3366433),           # Gilded Fields (Blighthaven), outside Exo-Lab Z42
    41292: ('prp_floor_pod_teleport_002', 48661982838484),    # Lazarin's Laboratory, Exo-Lab Z42
    41294: ('prp_floor_pod_teleport_002', 48511658983124),    # Lazarin's Laboratory, to the Ethereal Caverns
    41301: ('prp_floor_pod_teleport_002', 7911333476963),     # the Ethereal Caverns
    42410: ('prp_floor_pod_teleport_002', 3370820),           # Auric Gardens (Blighthaven), outside Exo-Lab Y23
    42413: ('prp_floor_pod_teleport_002', 48661982838486),    # Mondo's Manufactory, Exo-Lab Y23
    42416: ('prp_floor_pod_teleport_002', 48511658983126),    # Mondo's Manufactory, to the Empyreal Caverns
    42421: ('prp_floor_pod_teleport_002', 7911333476965),     # the Empyreal Caverns
}
# Of those, the pads outside that are a captured unit of their own, which a player walks into (`objective_teleports.json`,
# Zone.PortalPads): WorldLocation2 -> Creature2. The rule gives such a pair the way out only.
MAP_PAD_UNITS = {
    29846: 37753,    # the Eldan Dig Door, down into the XT-9 Element Augment Complex
    41291: 54200,    # the Eldan Teleporter in the Gilded Fields, down into Exo-Lab Z42
    42410: 54201,    # the Eldan Teleporter in the Auric Gardens, down into Exo-Lab Y23
}
# The Sim Cores (rule `sim_core_pads`): their parent zone, their door pad unit (Creature2 47375) and the hub unit in
# each room ("Astrovoid Adventure Hub - Illium Sim Core", 53446).
SIM_CORE_ROOT = re.compile(r'^The Transimulation Core$')
SIM_CORE_PAD = re.compile(r'Transimulation Core Entrance Teleporter', re.I)
SIM_CORE_HUB = re.compile(r'Adventure Hub - .*Sim Core$', re.I)


# Creature2 of a pad captured twice => the recording that shows a player carried both ways.
RECORDED_TWINS = {31897: 'youtube sS__6KsjlCk, 3:06 and 3:45'}


def load(name):
    # The tables extracted from the client (texts, quests, objectives) are not in a public checkout's priv/data:
    # read them from BEZGELOR_DATA_DIR, as the server does (BezgelorData.DataDir).
    path = DATA + name
    env = os.environ.get('BEZGELOR_DATA_DIR')
    if not os.path.exists(path) and env and os.path.exists(os.path.join(env, name)):
        path = os.path.join(env, name)
    d = json.load(open(path))
    ks = [k for k in d if k != '_comment']
    return d[ks[0]] if len(ks) == 1 else d


def yaw(f):
    """NexusForever MathsExtensions.ToEuler yaw of a WorldLocation2 quaternion (x, y, z, w)."""
    x, y, z, w = f
    return math.atan2(2 * (x * z + y * w), 1 - 2 * (x * x + y * y))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--client-db', default=os.path.join(DATA_HOME, 'client-data', 'DB'))
    ap.add_argument('--out', default=DATA + 'eldan_teleporters.json')
    args = ap.parse_args()

    from tbl_extractor import TblExtractor

    def table(name):
        return TblExtractor(os.path.join(args.client_db, name + '.tbl')).extract()

    wl = {r['ID']: r for r in table('WorldLocation2')}
    wz = {r['ID']: r for r in table('WorldZone')}
    qd = {r['ID']: r for r in table('QuestDirection')}
    qe = {r['ID']: r for r in table('QuestDirectionEntry')}
    c2 = {r['ID']: r for r in table('Creature2')}
    texts = load('texts.json')
    quests = {q['ID']: q for q in load('quests.json')}
    objectives = {o['ID']: o for o in load('quest_objectives.json')}

    def text(i):
        return texts.get(str(i), '')

    def zone_name(z):
        return text(wz[z]['localizedTextIdName']) if z in wz else ''

    def ancestors(z):
        out = []
        while z and z in wz and z not in out:
            out.append(z)
            z = wz[z]['parentZoneId']
        return out

    def related(a, b):
        return a in ancestors(b) or b in ancestors(a)

    def lab_root(z):
        """The name of the topmost Exo-Lab / Exo-Site / Lab zone above z (z included), or None."""
        names = [zone_name(a) for a in ancestors(z) if LAB_ZONE.search(zone_name(a))]
        return names[-1] if names else None

    def entries(direction_id):
        d = qd.get(direction_id)
        if not d:
            return []
        return [qe[d['questDirectionEntryId%02d' % i]] for i in range(20)
                if d.get('questDirectionEntryId%02d' % i) in qe]

    # Quests and their directions: which quests a pair serves, and which directions name a teleporter.
    # A door inside a lab also counts when another objective of the same quest names the teleporter
    # (`teleporter_quest_direction`): "Security Sync" (5992) says "Use the teleporter to travel to the
    # security level" in objective 9088, whose direction stops at the wing's pad; the direction that
    # crosses the pad into the security level (688) is objective 9091's.
    direction_quests = collections.defaultdict(set)
    teleporter_direction = set()
    teleporter_quest_direction = set()
    for q in quests.values():
        quest_objectives = [objectives[v] for k, v in q.items()
                            if k.startswith('objective') and isinstance(v, int) and v in objectives]
        names = {o['ID']: bool(TELEPORTER_TEXT.search(text(o['localizedTextIdFull']) + ' ' + text(o['localizedTextIdShort'])))
                 for o in quest_objectives}
        for o in quest_objectives:
            if o['questDirectionId']:
                direction_quests[o['questDirectionId']].add(q['ID'])
                if names[o['ID']]:
                    teleporter_direction.add(o['questDirectionId'])
                if any(names.values()):
                    teleporter_quest_direction.add(o['questDirectionId'])

    # Captured spawns: the invisible units, and the pad units of rule 2.
    spawns = json.load(open(DATA + 'creature_spawns.json'))['zone_spawns']
    invisible = collections.defaultdict(list)
    pad_units = collections.defaultdict(list)     # the invisible units and the units described as teleporters
    pad_like_units = collections.defaultdict(list)   # (creature id, position) of the units described as teleporters
    by_creature = collections.defaultdict(list)
    pad_like = {cid for cid, c in c2.items()
                if re.search(r'teleporter|teleport pad', c['description'] or '', re.I) and not NOT_A_PAD.search(c['description'] or '')}
    for z in spawns:
        for s in z['creature_spawns']:
            by_creature[s['creature_id']].append((z['world_id'], s))
            if s['creature_id'] == INVISIBLE_UNIT:
                invisible[z['world_id']].append(s['position'])
            if s['creature_id'] == INVISIBLE_UNIT or s['creature_id'] in pad_like:
                pad_units[z['world_id']].append(s['position'])
            if s['creature_id'] in pad_like:
                pad_like_units[z['world_id']].append((s['creature_id'], s['position']))

    def pad_near(world, pos):
        return any(math.dist(p, pos) <= SNAP_RANGE for p in pad_units[world])

    def pos3(w):
        return [w['position%d' % i] for i in range(3)]

    def on_pad(world, pos):
        """The captured teleporter pad unit (Creature2 id) a marker stands on, or None."""
        for cid, p in pad_like_units[world]:
            if math.hypot(p[0] - pos[0], p[2] - pos[2]) <= ON_PAD and abs(p[1] - pos[1]) <= PAD_RISE:
                return cid
        return None

    def snap(world, pos):
        best = min(pad_units[world], key=lambda p: math.dist(p, pos), default=None)
        if best is not None and math.dist(best, pos) <= SNAP_RANGE:
            return best, True
        return pos, False

    # The pad inside an interior is its exit marker (WorldZone.worldLocation2IdExit), unless that marker belongs to
    # another zone: it then does not stand inside. Exo-Lab 83 (WorldZone 1118) exits at WorldLocation2 20386, a marker
    # of the Excavation Site around it (1017), 33 units west of the nearest unit captured in the lab and with no floor
    # under it (reports 2011, 2155, 2336: the player fell below the map, also with the arrival lifted to the lab's
    # floor height). Where exactly one marker of the interior (or of a zone inside it) stands on a captured teleporter
    # pad, that marker is the pad inside: the lab's 16000 on Creature2 36301 "Eldan Teleporter - Galeras Tract 2 -
    # Exo-Lab 83". Otherwise the exit marker stays. Of the ways in that land on an exit marker, only Exo-Lab 83's has
    # one outside its zone.
    def pad_inside(interior, exit_wl):
        """(marker of the pad inside, the reason it is not the exit marker or None)."""
        if interior in ancestors(exit_wl['worldZoneId']):
            return exit_wl, None
        own = [w for w in wl.values() if w['worldId'] == exit_wl['worldId'] and interior in ancestors(w['worldZoneId'])
               and on_pad(w['worldId'], pos3(w)) is not None]
        if len(own) != 1:
            return exit_wl, None
        inner = own[0]
        cid = on_pad(inner['worldId'], pos3(inner))
        return inner, ('WorldZone %d\'s exit marker WorldLocation2 %d belongs to zone %d %s, not to the zone: it does not '
                       'stand inside. The pad inside is WorldLocation2 %d (zone %d), the one marker of the zone on a '
                       'captured teleporter pad, Creature2 %d "%s"; the exit marker is %.0f units from it.'
                       % (interior, exit_wl['ID'], exit_wl['worldZoneId'], zone_name(exit_wl['worldZoneId']) or '?',
                          inner['ID'], inner['worldZoneId'], cid, c2[cid]['description'],
                          math.dist(pos3(exit_wl), pos3(inner))))

    def faced_beside(marker):
        """`marker`, or, where it has the default facing, the nearest marker of the default radius on the same pad that
        has a facing of its own: the spot a player is set down on (rule `lab_floors`)."""
        def faced(w):
            return [w['facing%d' % i] for i in range(4)] != [0, 0, 0, 1]
        if faced(marker):
            return marker
        x, y, z = pos3(marker)
        beside = [(math.hypot(w['position0'] - x, w['position2'] - z), w['ID']) for w in wl.values()
                  if w['worldId'] == marker['worldId'] and faced(w) and round(w['radius'], 3) == 1.0
                  and abs(w['position1'] - y) <= ON_PAD]
        return wl[min(beside)[1]] if beside and min(beside)[0] <= ON_PAD else marker

    # The client's pad markers come in pairs, one id apart and equally wide: the one after the door's is the pad inside.
    # At seven labs (doors 18545, 18762, 19281, 19426, 19932, 25326, 25383) it stands within 0.6 units of the zone's exit
    # marker, which is kept. The Main Augmentation Area of Exo-Lab A37 (WorldZone 1352, door 24941) exits at 20223 (4 m
    # wide), 8.1 m sideways from the pad's middle (24942) and 3.4 m under its top, among the ooze at its edge: a player
    # arrived inside the pad and had to jump out (#1504, report 1617). So an exit marker off its pad gives way to the pair.
    def paired_marker(door_wl, interior, exit_wl):
        """(the door marker's pair inside, the reason it is not the exit marker or None)."""
        m = wl.get(door_wl['ID'] + 1)
        if (m is None or m['ID'] == exit_wl['ID'] or m['worldId'] != exit_wl['worldId']
                or interior not in ancestors(m['worldZoneId']) or abs(m['radius'] - door_wl['radius']) > 0.01
                or not ON_PAD < math.dist(pos3(m), pos3(exit_wl)) <= PAIR_RANGE):
            return exit_wl, None
        return m, ('The pad inside is WorldLocation2 %d, the pair of the door\'s marker %d (the next id, as wide, zone %d); '
                   'the exit marker is %.1f units from it, beside the pad.'
                   % (m['ID'], door_wl['ID'], m['worldZoneId'], math.dist(pos3(exit_wl), pos3(m))))

    open_worlds = {z['world_id'] for z in spawns if z['world_id'] < 5000}
    pairs = {}    # key -> dict(outside, inside, ...)

    # ---- rule 1: quest directions ---------------------------------------------------------
    for did in sorted(qd):
        es = entries(did)
        for a, b in zip(es, es[1:]):
            za, zb = a['worldZoneId'], b['worldZoneId']
            if not za or related(za, zb):
                continue
            interior = next((z for z in ancestors(za)
                             if wz[z]['worldLocation2IdExit'] in wl and wl[wz[z]['worldLocation2IdExit']]['radius'] > 1.0), None)
            if interior is None:
                continue
            lab = bool(LAB_ZONE.search(zone_name(interior)) or LAB_ZONE.search(zone_name(za)))
            if zb == 0:
                # the direction's last entry is the door of the first lab it names
                if not lab:
                    continue
            elif lab_root(zb) is not None:
                # a door inside a lab (a hall of the lab, another floor): only where the quest names a teleporter
                if did not in teleporter_direction and did not in teleporter_quest_direction:
                    continue
                door_pos = wl.get(b['worldLocation2Id'])
                if door_pos is None or not pad_near(door_pos['worldId'], [door_pos['position%d' % i] for i in range(3)]):
                    continue
            elif not (did in teleporter_direction or lab):
                continue
            exit_wl = wl[wz[interior]['worldLocation2IdExit']]
            door_wl = wl.get(b['worldLocation2Id'])
            if door_wl is None or door_wl['worldId'] != exit_wl['worldId'] or door_wl['worldId'] not in open_worlds:
                continue
            door = [door_wl['position%d' % i] for i in range(3)]
            inner = [exit_wl['position%d' % i] for i in range(3)]
            if math.dist(door, inner) < MIN_SEPARATION:
                continue
            key = (exit_wl['ID'], door_wl['ID'])
            p = pairs.setdefault(key, {
                'rule': 'quest_direction', 'world': door_wl['worldId'], 'door_wl': door_wl, 'exit_wl': exit_wl,
                'interior': interior, 'quests': set(), 'directions': set()})
            p['quests'] |= direction_quests.get(did, set())
            p['directions'].add(did)

    # ---- rule 1, a door on a pad: the direction's door marker stands on a captured teleporter pad --------
    # The quest of the direction need not name the teleporter, and the zone's exit marker may have the default
    # radius (1.0): the pad unit under the door says it is a door. Report 48: "Skeech Incursion" (5960) points
    # from the Elder Vault at WorldLocation2 19932, on the pad unit "Levian Bay - ACT I - Eldan Teleporter -
    # Surface", for Engineering Sublevel Theta, whose exit marker 20475 has radius 1.0. A door already paired by
    # the strict reading keeps that pair (Surfskitter Cave's 19336 also follows Theta's entries in two
    # directions, which list the Elder Vault first); otherwise a door leads into the zone most directions name
    # before it, and a tie is left out.
    strict_doors = {door_id for (_, door_id) in pairs}
    candidates = collections.defaultdict(lambda: collections.defaultdict(set))   # door -> interior -> directions
    for did in sorted(qd):
        es = entries(did)
        for a, b in zip(es, es[1:]):
            za, zb = a['worldZoneId'], b['worldZoneId']
            door_wl = wl.get(b['worldLocation2Id'])
            if not za or not zb or related(za, zb) or door_wl is None or door_wl['ID'] in strict_doors:
                continue
            if door_wl['worldId'] not in open_worlds or on_pad(door_wl['worldId'], pos3(door_wl)) is None:
                continue
            interior = next((z for z in ancestors(za) if wz[z]['worldLocation2IdExit'] in wl), None)
            if interior is None:
                continue
            exit_wl = wl[wz[interior]['worldLocation2IdExit']]
            if exit_wl['worldId'] != door_wl['worldId'] or math.dist(pos3(door_wl), pos3(exit_wl)) < MIN_SEPARATION:
                continue
            candidates[door_wl['ID']][interior].add(did)
    for door_id, by_interior in sorted(candidates.items()):
        ranked = sorted(by_interior.items(), key=lambda kv: (-len(kv[1]), kv[0]))
        if len(ranked) > 1 and len(ranked[0][1]) == len(ranked[1][1]):
            continue
        interior, dids = ranked[0]
        door_wl = wl[door_id]
        exit_wl = wl[wz[interior]['worldLocation2IdExit']]
        pairs[(exit_wl['ID'], door_id)] = {
            'rule': 'quest_direction', 'world': door_wl['worldId'], 'door_wl': door_wl, 'exit_wl': exit_wl,
            'interior': interior, 'quests': set().union(*(direction_quests.get(d, set()) for d in dids)),
            'directions': set(dids), 'door_pad': on_pad(door_wl['worldId'], pos3(door_wl))}

    # ---- rule `map_pads`: a door whose two ends stand on teleport pads of the client's map ----------
    # The directions of the six quests of Derelict Silo E23 (6152, 6156, 6157, 6456, 6460, 6461) list the silo
    # (WorldZone 1430) and then WorldLocation2 21036, in the ravine outside, for a player anywhere else. Rule 1 leaves
    # them out: no text of the quests names a teleporter, the silo is not named a lab, and its exit marker 21001 has the
    # default radius. The rules that look for a pad unit find none: Farside has no captured ones. The client's map has
    # the pad at both markers (issue 3266). A recording of the live game shows both trips
    # (https://www.youtube.com/watch?v=QSKr3BPWCbw, 0:23 and 26:16). A door that no direction names for a player anywhere
    # else may be one of a lab's rooms: then the directions count that name it for the zone around it.
    map_doors = collections.defaultdict(set)    # (exit wl, door wl, interior) -> directions
    room_doors = collections.defaultdict(set)   # the same, of the directions that name the door for one zone
    for did in sorted(qd):
        es = entries(did)
        for a, b in zip(es, es[1:]):
            door_id = b['worldLocation2Id']
            if not a['worldZoneId'] or door_id not in MAP_PADS:
                continue
            interior = next((z for z in ancestors(a['worldZoneId']) if wz[z]['worldLocation2IdExit'] in MAP_PADS), None)
            if interior is None or interior in ancestors(wl[door_id]['worldZoneId']):
                continue
            exit_id = wz[interior]['worldLocation2IdExit']
            if wl[exit_id]['worldId'] == wl[door_id]['worldId'] and exit_id != door_id:
                (room_doors if b['worldZoneId'] else map_doors)[(exit_id, door_id, interior)].add(did)
    for key, dids in room_doors.items():
        map_doors.setdefault(key, dids)
    for (exit_id, door_id, interior), dids in sorted(map_doors.items()):
        pairs.setdefault((exit_id, door_id), {
            'rule': 'map_pads', 'world': wl[door_id]['worldId'], 'door_wl': wl[door_id], 'exit_wl': wl[exit_id],
            'interior': interior, 'quests': set().union(*(direction_quests.get(d, set()) for d in dids)),
            'directions': dids})

    # ---- rule 1, a facility of rooms joined by pads ----------------------------------------------
    # The directions of the Nursery's quests (9014 to 9017) list its rooms from the target outwards: the Chamber of
    # Primal Fire, then the Transfusion Chamber's marker 41245, the Observation Rooms' 41227, the Checkpoint's 41223
    # and the entrance hall's 41219. Each is the pad towards the room listed before it, and that room's exit marker
    # the pad it lands on, as in rule 1, which leaves them out: their quests name no teleporter, and the exit markers
    # have the default radius.
    chain = collections.defaultdict(set)    # (exit wl, door wl, room) -> directions
    for did in sorted(qd):
        es = entries(did)
        for a, b in zip(es, es[1:]):
            room, zb = a['worldZoneId'], b['worldZoneId']
            root = next((z for z in CHAIN_ZONES if z in ancestors(room)), None)
            door_wl, exit_wl = wl.get(b['worldLocation2Id']), wl.get(wz.get(room, {}).get('worldLocation2IdExit'))
            if root is None or not zb or related(room, zb) or door_wl is None or exit_wl is None:
                continue
            if not CHAIN_ZONES[root][0] & direction_quests.get(did, set()):
                continue
            if zb not in ancestors(door_wl['worldZoneId']) or door_wl['worldId'] != exit_wl['worldId']:
                continue
            chain[(exit_wl['ID'], door_wl['ID'], room)].add(did)
    for (exit_id, door_id, room), dids in sorted(chain.items()):
        pairs.setdefault((exit_id, door_id), {
            'rule': 'zone_chain', 'world': wl[door_id]['worldId'], 'door_wl': wl[door_id], 'exit_wl': wl[exit_id],
            'interior': room, 'evidence': CHAIN_ZONES[next(z for z in CHAIN_ZONES if z in ancestors(room))][1],
            'quests': set().union(*(direction_quests.get(d, set()) for d in dids)), 'directions': dids})

    # ---- rule 1, two floors of a lab -------------------------------------------------------------
    # The directions to the Kinetic Enhancement Lab (WorldZone 4037; 180, 183, 184, 195) send a player in the upper hall
    # of Exo-Lab 729 (1803) to WorldLocation2 26637, and the lab exits at 43408, 147 units lower. Rule 1 leaves the pair
    # out: the door is inside the lab and none of the quests names a teleporter. The exit marker needs a radius of its
    # own, as in rule 1: with the default one it can be a doorway (4039's 43409 opens on the next room). A direction may
    # list another room of the lab between the two (194), so the quests are those of every direction that lists the
    # floor below and then the door. A door another rule or a hand-written record pairs is left to it.
    designed = [r for r in (json.load(open(args.out)).get('teleporters', []) if os.path.exists(args.out) else [])
                if r.get('rule') == 'designed']
    known_doors = {door for (_, door) in pairs} | {r.get('from_marker') for r in designed}
    floors = {}    # (exit wl, door wl) -> lower zone
    for did in sorted(qd):
        es = entries(did)
        for a, b in zip(es, es[1:]):
            za, zb = a['worldZoneId'], b['worldZoneId']
            door_wl = wl.get(b['worldLocation2Id'])
            if not za or not zb or related(za, zb) or lab_root(za) is None or lab_root(za) != lab_root(zb):
                continue
            interior = next((z for z in ancestors(za) if wl.get(wz[z]['worldLocation2IdExit'], {}).get('radius', 0) > 1.0), None)
            if interior is None or door_wl is None or door_wl['ID'] in known_doors:
                continue
            exit_wl = wl[wz[interior]['worldLocation2IdExit']]
            if door_wl['worldId'] != exit_wl['worldId'] or zb not in ancestors(door_wl['worldZoneId']):
                continue
            if abs(door_wl['position1'] - exit_wl['position1']) >= TWIN_VERTICAL:
                floors[(exit_wl['ID'], door_wl['ID'])] = interior
    for (exit_id, door_id), interior in sorted(floors.items()):
        dids = set()
        for did in qd:
            es = entries(did)
            at = next((i for i, e in enumerate(es) if e['worldLocation2Id'] == door_id), 0)
            if any(interior in ancestors(e['worldZoneId']) for e in es[:at]):
                dids.add(did)
        pairs[(exit_id, door_id)] = {
            'rule': 'lab_floors', 'world': wl[door_id]['worldId'], 'door_wl': wl[door_id], 'exit_wl': wl[exit_id],
            'interior': interior, 'quests': set().union(*(direction_quests.get(d, set()) for d in dids)),
            'directions': dids}

    # ---- rule 6: two floors whose directions point at each other's pad ---------------------------
    # A direction's first entry is the zone its target is in; each later entry tells a player in another zone where
    # to go next. Where the directions to a place on one floor send a player on the other floor to a captured pad on
    # that floor, and the directions to a place on the other floor send a player on the first floor to a captured pad
    # on the first, the two pads are each other's far end. The Bio-Mech AH47 Complex (Ellevar): the directions to
    # the consoles on Level Two (QuestDirection 143-145, "Language of the Gods", 6885) send a player on Level One
    # (WorldZone 406) to WorldLocation2 25082, and the directions to the consoles on Level One (140-142) send a player
    # on Level Two (407) to 25083; both stand on captured pads (reports 1342, 1086: the teleporter to the fourth
    # console did nothing). Rule 1 reads a direction as innermost first, which these sibling floors are not, and the
    # floors are not labs, so it pairs nothing here. A floor pair only, one pad each way, and only both ways.
    # A pad that is the way to more than one floor is the first hop of a longer trip, so a pair starts from a pad the
    # directions name for one floor only: Level Two's 25083 (only ever the way to Level One) pairs with Level One's
    # 25082, though 25082 is also the first hop to the Recombination Chamber (331) beyond Level Two; Level Two's
    # 25084 (only the way to the chamber) pairs with the chamber's 25464. The pads there are captured as objects
    # (`object_spawns`), as the rule `enter_zone_pads` below reads them.
    floor_pads = collections.defaultdict(list)
    for z in spawns:
        for s in z['creature_spawns'] + (z.get('object_spawns') or []):
            if s['creature_id'] in pad_like and s.get('position'):
                floor_pads[z['world_id']].append(s['position'])

    def on_floor_pad(world, pos):
        return any(math.hypot(p[0] - pos[0], p[2] - pos[2]) <= ON_PAD and abs(p[1] - pos[1]) <= PAD_RISE
                   for p in floor_pads[world])

    floor_doors = collections.defaultdict(lambda: collections.defaultdict(set))   # (from zone, to zone) -> wl -> dirs
    for did in sorted(qd):
        es = entries(did)
        if not es or not es[0]['worldZoneId']:
            continue
        target = es[0]['worldZoneId']
        for e in es[1:]:
            za, door_wl = e['worldZoneId'], wl.get(e['worldLocation2Id'])
            if not za or related(za, target) or door_wl is None or door_wl['worldId'] not in open_worlds:
                continue
            if za not in ancestors(door_wl['worldZoneId']) or not on_floor_pad(door_wl['worldId'], pos3(door_wl)):
                continue
            floor_doors[(za, target)][door_wl['ID']].add(did)
    used = {d for key in pairs for d in key}
    serves = collections.defaultdict(set)    # pad -> the floors it is the way to
    for (za, zb), doors in floor_doors.items():
        for d in doors:
            serves[d].add(zb)
    for (zb, za), back in sorted(floor_doors.items()):
        doors = floor_doors.get((za, zb))
        if not doors or len(doors) != 1 or len(back) != 1:
            continue
        (x_id, x_dids), = doors.items()
        (y_id, y_dids), = back.items()
        if len(serves[y_id]) != 1:
            continue
        x_wl, y_wl = wl[x_id], wl[y_id]
        if x_id in used or y_id in used or x_wl['worldId'] != y_wl['worldId'] or \
                math.dist(pos3(x_wl), pos3(y_wl)) < MIN_SEPARATION:
            continue
        pairs[(y_id, x_id)] = {
            'rule': 'mutual_directions', 'world': x_wl['worldId'], 'door_wl': x_wl, 'exit_wl': y_wl, 'interior': zb,
            'from_zone': za, 'quests': set().union(*(direction_quests.get(d, set()) for d in x_dids | y_dids)),
            'directions': x_dids | y_dids, 'out_directions': x_dids, 'back_directions': y_dids}
        used |= {x_id, y_id}

    # ---- rule 7: a lab inside the zone its door stands in ------------------------------------------
    # Rule 1 leaves out a door whose lab is a child zone of the zone outside it (`related`). Where a direction lists
    # the lab (or a zone inside it) and then the zone around it, and the second entry's marker stands on a captured
    # pad, that pad is the lab's door and the lab's exit marker (WorldZone.worldLocation2IdExit) the pad inside, as
    # in rule 1. Exo-Lab 22 under Scarhide Camp (Crimson Isle, report 130: the Eldan Teleporter did nothing): the
    # directions 2401 and 2402 to places in the lab (1244) send a player on Crimson Isle (622) to WorldLocation2
    # 19281, on the captured "Crimson Isle - ACT II - Eldan Teleporter - Surface" pad, and the lab's exit marker
    # 20393 is 54 units below. Only labs (the zone's name), only a door on a pad, and not a pad another rule pairs.
    nested = collections.defaultdict(set)    # (exit wl, door wl, lab zone) -> directions
    for did in sorted(qd):
        es = entries(did)
        for a, b in zip(es, es[1:]):
            za, zb = a['worldZoneId'], b['worldZoneId']
            door_wl = wl.get(b['worldLocation2Id'])
            if not za or not zb or za == zb or zb not in ancestors(za) or door_wl is None:
                continue
            lab = next((z for z in ancestors(za) if z != zb and zb in ancestors(z) and LAB_ZONE.search(zone_name(z))
                        and wz[z]['worldLocation2IdExit'] in wl), None)
            if lab is None or door_wl['worldId'] not in open_worlds or not on_floor_pad(door_wl['worldId'], pos3(door_wl)):
                continue
            exit_wl = wl[wz[lab]['worldLocation2IdExit']]
            if exit_wl['worldId'] != door_wl['worldId'] or math.dist(pos3(door_wl), pos3(exit_wl)) < MIN_SEPARATION:
                continue
            if lab in ancestors(door_wl['worldZoneId']):
                continue    # the marker is inside the lab: not its door
            nested[(exit_wl['ID'], door_wl['ID'], lab)].add(did)
    for (exit_id, door_id, lab), dids in sorted(nested.items()):
        if exit_id in used or door_id in used:
            continue
        pairs[(exit_id, door_id)] = {
            'rule': 'lab_in_zone', 'world': wl[door_id]['worldId'], 'door_wl': wl[door_id], 'exit_wl': wl[exit_id],
            'interior': lab, 'quests': set().union(*(direction_quests.get(d, set()) for d in dids)), 'directions': dids}
        used |= {exit_id, door_id}

    # ---- rule `quest_pad` : a quest with a pad unit of its own -----------------------------------------
    # The client has a pad unit made for one quest ("q7922 exile jungle teleporter - farside tract 1", Creature2 45342)
    # that no capture and no sighting has, so no rule above sees a pad at the door. Where a direction of that quest
    # lists a room and then a marker for anyone elsewhere, that marker is the door and the room's exit marker
    # (WorldZone.worldLocation2IdExit) the pad inside. The Primary Security Matrix rooms of Bio-Dome 3 (issue 3949,
    # report 4343): a recording shows a player walk onto the pad at 37247, land on the one at 37248 and leave by it.
    quest_pads = collections.defaultdict(list)    # quest -> its pad units
    for cid in sorted(pad_like):
        m = QUEST_PAD.match(c2[cid]['description'] or '')
        if m:
            quest_pads[int(m.group(1))].append(cid)
    quest_doors = collections.defaultdict(set)    # (exit wl, door wl, room, pad unit) -> directions
    for did in sorted(qd):
        units = sorted({cid for q in direction_quests.get(did, ()) for cid in quest_pads.get(q, ())})
        es = entries(did)
        for a, b in zip(es, es[1:]):
            room, door_wl = a['worldZoneId'], wl.get(b['worldLocation2Id'])
            if len(units) != 1 or not room or b['worldZoneId'] or door_wl is None:
                continue
            exit_wl = wl.get(wz[room]['worldLocation2IdExit'])
            if exit_wl is None or room not in ancestors(exit_wl['worldZoneId']) or room in ancestors(door_wl['worldZoneId']):
                continue
            if door_wl['worldId'] != exit_wl['worldId'] or math.dist(pos3(door_wl), pos3(exit_wl)) < MIN_SEPARATION:
                continue
            quest_doors[(exit_wl['ID'], door_wl['ID'], room, units[0])].add(did)
    for (exit_id, door_id, room, unit), dids in sorted(quest_doors.items()):
        if exit_id in used or door_id in used:
            continue
        pairs[(exit_id, door_id)] = {
            'rule': 'quest_pad', 'world': wl[door_id]['worldId'], 'door_wl': wl[door_id], 'exit_wl': wl[exit_id],
            'interior': room, 'quests': set().union(*(direction_quests.get(d, set()) for d in dids)),
            'directions': dids, 'quest_pad': unit}
        used |= {exit_id, door_id}

    # ---- rule 5: a quest's pad controller ------------------------------------------------------
    # An EnterZone objective whose map marker stands on a captured "Teleport Pad Controller" unit (a quest's
    # invisible unit at the pad, Creature2 described "Q<quest> - Teleport Pad Controller") is a door into the
    # objective's zone: the marker is the pad outside, the zone's exit marker (WorldZone.worldLocation2IdExit)
    # the pad inside. "Making Contact" (6969) objective 12714 "Enter the Augmentation Chamber": its marker
    # 25326 stands on Creature2 33001 in Camp Viridian, WorldZone 376 exits at 26540, 340 units below. The
    # chamber is a child of the camp's zone and the objective names no teleporter, so rule 1 leaves it out.
    # Both ends are the markers (the controller is not a pad unit to snap to).
    pad_controller = {cid for cid, c in c2.items() if PAD_CONTROLLER.search(c['description'] or '')}
    controllers = collections.defaultdict(list)
    for cid in pad_controller:
        for world, s in by_creature.get(cid, []):
            controllers[world].append((cid, s['position']))
    paired_doors = {door_id for (_, door_id) in pairs}
    for oid, o in sorted(objectives.items()):
        if o['type'] != ENTER_ZONE or o['data'] not in wz or wz[o['data']]['worldLocation2IdExit'] not in wl:
            continue
        exit_wl = wl[wz[o['data']]['worldLocation2IdExit']]
        for i in range(4):
            door_wl = wl.get(o['worldLocationsIdIndicator%02d' % i])
            if door_wl is None or door_wl['ID'] in paired_doors or door_wl['worldId'] != exit_wl['worldId']:
                continue
            if door_wl['worldId'] not in open_worlds or math.dist(pos3(door_wl), pos3(exit_wl)) < MIN_SEPARATION:
                continue
            dp = pos3(door_wl)
            unit = next((cid for cid, p in controllers[door_wl['worldId']]
                         if math.hypot(p[0] - dp[0], p[2] - dp[2]) <= ON_PAD and abs(p[1] - dp[1]) <= PAD_RISE), None)
            if unit is None:
                continue
            quests_served = {q['ID'] for q in quests.values()
                             if oid in [v for k, v in q.items() if k.startswith('objective')]}
            pairs[(exit_wl['ID'], door_wl['ID'])] = {
                'rule': 'pad_controller', 'world': door_wl['worldId'], 'door_wl': door_wl, 'exit_wl': exit_wl,
                'interior': o['data'], 'quests': quests_served, 'directions': set(), 'objective': oid,
                'controller': unit}
            paired_doors.add(door_wl['ID'])

    records = []
    # How a player stands on each end: ('marker', p) an end that is a map marker, ('on_pad', p) a captured pad
    # unit with its marker on top of the pad; any other end is a captured pad unit without a marker on it.
    standing = {}

    def end_key(e):
        return (e['world_id'], tuple(e['position']))

    for (zone_exit_id, door_id), p in sorted(pairs.items()):
        door_wl, exit_wl = p['door_wl'], p['exit_wl']
        moved = None
        if wz.get(p['interior'], {}).get('worldLocation2IdExit') == zone_exit_id:
            exit_wl, moved = pad_inside(p['interior'], exit_wl)
            if moved is None:
                exit_wl, moved = paired_marker(door_wl, p['interior'], exit_wl)
        exit_id = exit_wl['ID']
        door_pos = [door_wl['position%d' % i] for i in range(3)]
        inner_pos = [exit_wl['position%d' % i] for i in range(3)]
        if p['rule'] == 'pad_controller':
            (pad, door_snapped), (inner, inner_snapped) = (door_pos, False), (inner_pos, False)
        else:
            pad, door_snapped = snap(p['world'], door_pos)
            inner, inner_snapped = snap(p['world'], inner_pos)
        twin = next((r for r in records if r['from']['world_id'] == p['world'] and r['rule'] == p['rule']
                     and math.dist(r['from']['position'], pad) < 8 and math.dist(r['to']['position'], inner) < 8), None)
        if twin is not None:     # the same door named by a second marker: one pair, serving both quests
            for r in records:
                if r is twin or r['id'] == twin['reverse']:
                    r['quests'] = sorted(set(r['quests']) | p['quests'])
            continue
        lab = zone_name(p['interior']) or ('zone %d' % p['interior'])
        snapped = ('; '.join(
            'the %s end is the captured pad unit (the invisible unit Creature2 21956 or a unit described as a teleporter), %.0f units from the marker' % (n, d)
            for n, d, ok in (('outside', math.dist(pad, door_pos), door_snapped), ('inside', math.dist(inner, inner_pos), inner_snapped))
            if ok) or 'both ends are the map markers (no captured pad unit within 30)')
        basis = ('QuestDirection %s lists a door (WorldLocation2 %d, zone %d %s) after the entries of %s; WorldZone %d exits at '
                 'WorldLocation2 %d (the pad inside); %s.'
                 % (', '.join(str(d) for d in sorted(p['directions'])), door_id, door_wl['worldZoneId'],
                    zone_name(door_wl['worldZoneId']) or '?', lab, p['interior'], zone_exit_id, snapped))
        if p['rule'] == 'pad_controller':
            basis = ('QuestObjective %d "%s" (EnterZone %d %s) has its map marker WorldLocation2 %d (zone %d %s) on the captured '
                     'unit Creature2 %d "%s": the pad outside; WorldZone %d exits at WorldLocation2 %d (the pad inside); both '
                     'ends are the map markers. No table names the trip; the pad and the exit marker are the client\'s own.'
                     % (p['objective'], re.sub(r'<[^>]+>', '', text(objectives[p['objective']]['localizedTextIdFull'])).strip(),
                        p['interior'], lab, door_id, door_wl['worldZoneId'], zone_name(door_wl['worldZoneId']) or '?',
                        p['controller'], c2[p['controller']]['description'], p['interior'], zone_exit_id))
        if p['rule'] == 'mutual_directions':
            basis = ('QuestDirection %s (places in WorldZone %d %s) send a player in WorldZone %d %s to WorldLocation2 %d, and '
                     'QuestDirection %s (places in WorldZone %d) send a player in WorldZone %d to WorldLocation2 %d: each pad is '
                     'the way to the other floor, so each is the other\'s far end (rule mutual_directions); %s.'
                     % (', '.join(str(d) for d in sorted(p['out_directions'])), p['interior'], lab, p['from_zone'],
                        zone_name(p['from_zone']) or '?', door_id,
                        ', '.join(str(d) for d in sorted(p['back_directions'])), p['from_zone'], p['interior'], exit_id,
                        snapped))
        if p['rule'] == 'map_pads':
            basis += (' The client\'s map has a teleport pad (%s) at both markers: prop %d outside, prop %d inside '
                      '(rule map_pads).' % (MAP_PADS[door_id][0], MAP_PADS[door_id][1], MAP_PADS[zone_exit_id][1]))
        if p['rule'] == 'lab_in_zone':
            basis += (' The lab is a child zone of the zone its door stands in, which rule 1 leaves out; the door marker '
                      'stands on a captured pad (rule lab_in_zone).')
        if p['rule'] == 'zone_chain':
            basis += ' %s (rule zone_chain).' % p['evidence']
        closed_by = None
        if p['rule'] == 'quest_pad':
            unit = c2[p['quest_pad']]
            if (unit['creature2DisplayGroupId'], unit['modelSequenceIdAnimationPriority00']) == (ELDAN_PAD_DISPLAY_GROUP, AP_STATE0_IDLE):
                closed_by = unit['prerequisiteIdPriority00'] or None
            basis += (' The quest has a pad unit of its own, Creature2 %d "%s", which nobody captured (rule quest_pad).'
                      % (p['quest_pad'], c2[p['quest_pad']]['description'].strip()))
            if closed_by:
                basis += (' The client draws the pad with ModelSequence %d for a player who meets prerequisite %d, which we read '
                          'as switched off: the way in carries no such player. No recording shows one on it.' % (AP_STATE0_IDLE, closed_by))
        door_facing, exit_facing = door_wl, exit_wl
        if p['rule'] == 'lab_floors':
            basis += (' Both are in %s and %.0f units apart in height: two floors, so the door is a pad and not a doorway '
                      '(rule lab_floors).' % (lab_root(p['interior']), abs(door_pos[1] - inner_pos[1])))
            door_facing, exit_facing = faced_beside(door_wl), faced_beside(exit_wl)
            for end, marker, w in (('outside', door_wl, door_facing), ('inside', exit_wl, exit_facing)):
                if w is not marker:
                    basis += (' The %s marker has the default facing; a player arrives there facing as WorldLocation2 %d '
                              'beside it does.' % (end, w['ID']))
        if p.get('door_pad'):
            basis += (' The door marker stands on the captured pad unit Creature2 %d "%s", which makes it a door though no '
                      'objective of these directions names a teleporter.' % (p['door_pad'], c2[p['door_pad']]['description']))
        if moved:
            basis = basis.replace('exits at WorldLocation2 %d (the pad inside)' % zone_exit_id,
                                  'exits at WorldLocation2 %d' % zone_exit_id) + ' ' + moved
        outside = {'world_id': p['world'], 'zone_id': door_wl['worldZoneId'], 'position': [round(v, 3) for v in pad],
                   'rotation': [round(yaw([door_facing['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
        inside = {'world_id': p['world'], 'zone_id': exit_wl['worldZoneId'], 'position': [round(v, 3) for v in inner],
                  'rotation': [round(yaw([exit_facing['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
        for e, snapped_end, marker in ((outside, door_snapped, door_pos), (inside, inner_snapped, inner_pos)):
            if not snapped_end:
                standing[end_key(e)] = ('marker', marker)
            elif math.hypot(e['position'][0] - marker[0], e['position'][2] - marker[2]) <= ON_PAD:
                standing[end_key(e)] = ('on_pad', marker)
            elif math.hypot(e['position'][0] - marker[0], e['position'][2] - marker[2]) > MARKER_GAP:
                standing[end_key(e)] = ('off_pad', marker)
        base = 'wl%d-wl%d' % (door_id, exit_id)
        quests_served = sorted(p['quests'])
        records.append({'id': base + ':in', 'name': '%s: in' % lab, 'rule': p['rule'], 'from': outside, 'to': inside,
                        'reverse': base + ':out', 'quests': quests_served, 'from_marker': door_id, 'to_marker': exit_id, 'provenance': 'derived', 'basis': basis})
        if closed_by:
            records[-1]['closed_by'] = closed_by
        records.append({'id': base + ':out', 'name': '%s: out' % lab, 'rule': p['rule'], 'from': inside, 'to': outside,
                        'reverse': base + ':in', 'quests': quests_served, 'from_marker': exit_id, 'to_marker': door_id, 'provenance': 'derived', 'basis': basis})
        if p['rule'] == 'map_pads' and door_id in MAP_PAD_UNITS:
            cid = MAP_PAD_UNITS[door_id]
            del records[-2]
            records[-1]['reverse'] = None
            records[-1]['one_way'] = ('the way in is the pad\'s own unit, Creature2 %d "%s" (objective_teleports.json)'
                                      % (cid, c2[cid]['description'].strip()))

    # ---- rule 2: pad pairs by name --------------------------------------------------------
    index = collections.defaultdict(list)
    for cid, c in c2.items():
        d = c['description'] or ''
        if not d or NOT_A_PAD.search(d) or not re.search(r'teleport', d, re.I) or cid not in by_creature:
            continue
        toks = [t for t in re.split(r'[^a-z0-9]+', d.lower()) if t]
        for a0, b0 in NAME_PAIRS:
            for a, b in ((a0, b0), (b0, a0)):
                for j, t in enumerate(toks):
                    if t == a:
                        index[(tuple(toks[:j] + ['#'] + toks[j + 1:]), a, b)].append(cid)
    taken = {(r['from']['world_id'], tuple(r['from']['position'])) for r in records}
    for (rest, a, b), ids in sorted(index.items()):
        other = index.get((rest, b, a))
        if not other or (a, b) not in NAME_PAIRS:
            continue
        for i in ids:
            for k in other:
                si, sk = by_creature[i], by_creature[k]
                if len(si) != 1 or len(sk) != 1 or si[0][0] != sk[0][0]:
                    continue
                world = si[0][0]
                pi, pk = si[0][1], sk[0][1]
                if math.dist(pi['position'], pk['position']) < MIN_SEPARATION:
                    continue
                # a is the outside / entrance / top end, b the inside / exit / bottom end
                outside_s, inside_s = pi, pk
                def end(s):
                    r = s.get('rotation') or [0.0, 0.0, 0.0]
                    return {'world_id': world, 'zone_id': 0, 'position': [round(v, 3) for v in s['position']],
                            'rotation': [round(r[0], 4), 0.0, 0.0]}
                basis = ('Creature2 %d "%s" and %d "%s" differ in one word (%s / %s); one captured spawn each in world %d '
                         '(NexusForever world database). The pairing by name is a guess; the retail script is not available.'
                         % (i, c2[i]['description'], k, c2[k]['description'], a, b, world))
                base = 'cr%d-cr%d' % (i, k)
                name = re.sub(r'\s+', ' ', c2[i]['description']).replace(a.capitalize(), '').strip(' -')
                records.append({'id': base + ':in', 'name': name + ': ' + a + ' to ' + b, 'rule': 'paired_spawns', 'from': end(outside_s),
                                'to': end(inside_s), 'reverse': base + ':out', 'quests': [], 'provenance': 'guess', 'basis': basis})
                records.append({'id': base + ':out', 'name': name + ': ' + b + ' to ' + a, 'rule': 'paired_spawns', 'from': end(inside_s),
                                'to': end(outside_s), 'reverse': base + ':in', 'quests': [], 'provenance': 'guess', 'basis': basis})

    # ---- rule 3: one pad unit captured twice, one above the other ---------------------------
    # A teleporter unit with exactly two spawns, almost one above the other, is a shaft: a pad on
    # the surface and its twin below (Eldan Teleporter - Surface - Everstar Grove, the Arboretum).
    covered = [(r['from']['world_id'], r['from']['position']) for r in records]
    for cid, c in sorted(c2.items()):
        d = c['description'] or ''
        ss = by_creature.get(cid, [])
        if len(ss) != 2 or ss[0][0] != ss[1][0] or ss[0][0] not in open_worlds:
            continue
        if not re.search(r'teleporter|teleport pad', d, re.I) or NOT_A_PAD.search(d):
            continue
        world = ss[0][0]
        a, b = sorted((ss[0][1], ss[1][1]), key=lambda s: -s['position'][1])    # a is the higher one
        horizontal = math.hypot(a['position'][0] - b['position'][0], a['position'][2] - b['position'][2])
        vertical = a['position'][1] - b['position'][1]
        if horizontal > TWIN_HORIZONTAL or vertical < TWIN_VERTICAL:
            continue
        if any(w == world and math.dist(p, a['position']) < 40 for w, p in covered):
            continue

        def end(s):
            r = s.get('rotation') or [0.0, 0.0, 0.0]
            return {'world_id': world, 'position': [round(v, 3) for v in s['position']], 'rotation': [round(r[0], 4), 0.0, 0.0]}
        basis = ('Creature2 %d "%s" has two captured spawns in world %d (NexusForever world database), %.0f units apart '
                 'sideways and %.0f one above the other: a pad on the surface and its twin below. The pairing is a guess; '
                 'the retail script is not available.' % (cid, d, world, horizontal, vertical))
        base = 'cr%d-twin' % cid
        records.append({'id': base + ':in', 'name': d + ': down', 'rule': 'twin_spawns', 'from': end(a), 'to': end(b),
                        'reverse': base + ':out', 'quests': [], 'provenance': 'guess', 'basis': basis})
        records.append({'id': base + ':out', 'name': d + ': up', 'rule': 'twin_spawns', 'from': end(b), 'to': end(a),
                        'reverse': base + ':in', 'quests': [], 'provenance': 'guess', 'basis': basis})

    # ---- rule 3b: one pad unit captured twice, each end where its quest points -------------------
    # A teleporter unit with exactly two spawns in one world, each on a marker the directions of one quest point at
    # (within ON_PAD * 2.5 sideways and PAD_RISE in height), is a pad pair between those two places. "The Sunken
    # Temple" (6794): the Eldan Teleporter 31897 of the Water Temple stands at 24445, where "Enter the Transporter"
    # (11518) points, and at 24444, where "Return to the main room" (18471) points, 114 units apart at one height,
    # with the quest's force shields (31958) between the rooms. Over all the captured teleporter units only this one
    # has the shape. The player lands on the other pad's marker. A guess: no table names the destination.
    direction_marks = collections.defaultdict(set)   # WorldLocation2 -> quests whose directions point at it
    for did, qs in direction_quests.items():
        for e in entries(did):
            if e['worldZoneId'] and e['worldLocation2Id'] in wl:
                direction_marks[e['worldLocation2Id']] |= qs
    # (The Water Temple's pads are captured as objects, Platform units the zone does not spawn: the pad is the
    # server's trigger at the unit's place, as the Exo-Lab pads are.)
    pad_spawns = collections.defaultdict(list)
    for z in spawns:
        for s in z['creature_spawns'] + (z.get('object_spawns') or []):
            if s['creature_id'] in pad_like and s.get('position'):
                pad_spawns[s['creature_id']].append((z['world_id'], s))
    # The trigger of such a pad is the pad's own size: its display's hitRadius times the unit's modelScale (the rule
    # `Spell.Unit.hit_radius/1` and the speed pads use), where the Exo-Lab doors take the runtime default. The Water
    # Temple's pad (display 26221, hitRadius 15.0, modelScale 0.35) is 5.25 m round; its mesh, about 12 m across at
    # that scale, is wider than the default 4 m trigger, so a player could stand on it and go nowhere (round 11, B6).
    group_displays = collections.defaultdict(list)
    for g in table('Creature2DisplayGroupEntry'):
        group_displays[g['creature2DisplayGroupId']].append(g['creature2DisplayInfoId'])
    display_info = {r['ID']: r for r in table('Creature2DisplayInfo')}

    def pad_radius(cid):
        c = c2[cid]
        sizes = [display_info[d]['hitRadius'] * (display_info[d]['scale'] or 1.0)
                 for d in group_displays.get(c['creature2DisplayGroupId'], []) if d in display_info]
        return round(max(sizes) * (c['modelScale'] or 1.0), 2) if sizes else None

    ends = [(r['from']['world_id'], r['from']['position']) for r in records]
    for cid in sorted(pad_spawns):
        ss = pad_spawns[cid]
        if len(ss) != 2 or ss[0][0] != ss[1][0] or ss[0][0] not in open_worlds:
            continue
        world = ss[0][0]
        a, b = ss[0][1], ss[1][1]
        if math.dist(a['position'], b['position']) < MIN_SEPARATION or any(
                w == world and math.dist(p, s['position']) < SNAP_RANGE for w, p in ends for s in (a, b)):
            continue

        def marks(s):
            p = s['position']
            return [wl[m] for m in direction_marks if wl[m]['worldId'] == world
                    and math.hypot(wl[m]['position0'] - p[0], wl[m]['position2'] - p[2]) <= ON_PAD * 2.5
                    and abs(wl[m]['position1'] - p[1]) <= PAD_RISE]

        ma, mb = marks(a), marks(b)
        shared = set().union(*(direction_marks[m['ID']] for m in ma)) & set().union(*(direction_marks[m['ID']] for m in mb)) \
            if ma and mb else set()
        if not shared:
            continue
        ma = min((m for m in ma if direction_marks[m['ID']] & shared), key=lambda m: math.dist(pos3(m), a['position']))
        mb = min((m for m in mb if direction_marks[m['ID']] & shared), key=lambda m: math.dist(pos3(m), b['position']))

        def end(s, m):
            r = s.get('rotation') or [0.0, 0.0, 0.0]
            return {'world_id': world, 'zone_id': m['worldZoneId'], 'position': [round(v, 3) for v in s['position']],
                    'rotation': [round(r[0], 4), 0.0, 0.0]}
        ea, eb = end(a, ma), end(b, mb)
        standing[end_key(ea)] = ('marker', pos3(ma))
        standing[end_key(eb)] = ('marker', pos3(mb))
        basis = ('Creature2 %d "%s" has two captured spawns in world %d (NexusForever world database), %.0f units apart, '
                 'one at WorldLocation2 %d and one at %d, both markers the directions of quest %s point at: a pad pair '
                 'between those places. The pairing is a guess; no table names the destination.'
                 % (cid, c2[cid]['description'], world, math.dist(a['position'], b['position']), ma['ID'], mb['ID'],
                    ', '.join(str(q) for q in sorted(shared))))
        base = 'cr%d-wl%d-wl%d' % (cid, ma['ID'], mb['ID'])
        name = zone_name(ma['worldZoneId']) or c2[cid]['description']
        radius = pad_radius(cid)
        sized = {'radius': radius} if radius else {}
        if radius:
            basis += (' Its trigger is %.2f units round the pad unit: the pad display\'s hitRadius times the unit\'s '
                      'modelScale.' % radius)
        # A pair a recording of the live game shows: the pairing is no guess, and the way is a cut from one pad to the other.
        seen = RECORDED_TWINS.get(cid)
        if seen:
            basis = basis.replace(' The pairing is a guess; no table names the destination.', '') + (
                ' A recording of the live game shows both ways, each a cut without a loading picture (%s).' % seen)
            sized['cut'] = True
        known = 'reference' if seen else 'guess'
        records.append({'id': base + ':in', 'name': name + ': across', 'rule': 'twin_quest_pads', 'from': ea, 'to': eb,
                        'reverse': base + ':out', 'quests': sorted(shared), 'from_marker': ma['ID'], 'to_marker': mb['ID'],
                        'provenance': known, 'basis': basis, **sized})
        records.append({'id': base + ':out', 'name': name + ': back', 'rule': 'twin_quest_pads', 'from': eb, 'to': ea,
                        'reverse': base + ':in', 'quests': sorted(shared), 'from_marker': mb['ID'], 'to_marker': ma['ID'],
                        'provenance': known, 'basis': basis, **sized})

    # ---- rule 4: a shaft named by its objective ----------------------------------------------
    # An objective naming a teleporter whose map marker stands straight above or below a marker of its own
    # direction: the direction's marker is the pad the player stands on, the objective's the far end, where
    # the objective is credited. "Precision Strike" (4829) objective 8083 "Go through the teleporter to exit
    # Exo-Lab 14": its marker 37190 is 153 units above the direction's marker 20384 (radius 10.9, in the
    # Annihilator Control Room where the previous objective ends), 1 unit apart sideways. A guess: no table
    # names the destination.
    ends = [(r['from']['world_id'], r['from']['position']) for r in records]
    for oid, o in sorted(objectives.items()):
        if not TELEPORTER_TEXT.search(text(o['localizedTextIdFull']) + ' ' + text(o['localizedTextIdShort'])):
            continue
        marks = [wl[o['worldLocationsIdIndicator%02d' % i]] for i in range(4) if o['worldLocationsIdIndicator%02d' % i] in wl]
        d = qd.get(o['questDirectionId'])
        pads = [wl[e['worldLocation2Id']] for e in entries(o['questDirectionId'])] if d else []
        for m in marks:
            for pw in pads:
                if pw['worldId'] != m['worldId'] or pw['worldId'] not in open_worlds:
                    continue
                pm, pp = pos3(m), pos3(pw)
                if math.hypot(pm[0] - pp[0], pm[2] - pp[2]) > ON_PAD * 2.5 or abs(pm[1] - pp[1]) < TWIN_VERTICAL:
                    continue
                if any(w == pw['worldId'] and math.dist(p, pp) < SNAP_RANGE for w, p in ends):
                    continue
                world = pw['worldId']
                quests_served = sorted(q['ID'] for q in quests.values()
                                       if oid in [v for k, v in q.items() if k.startswith('objective')])
                pad = {'world_id': world, 'zone_id': pw['worldZoneId'], 'position': [round(v, 3) for v in pp],
                       'rotation': [round(yaw([pw['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
                far = {'world_id': world, 'zone_id': m['worldZoneId'], 'position': [round(v, 3) for v in pm],
                       'rotation': [round(yaw([m['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
                for e, marker in ((pad, pp), (far, pm)):
                    standing[end_key(e)] = ('marker', marker)
                basis = ('QuestObjective %d "%s" names a teleporter; its map marker (WorldLocation2 %d, zone %d %s) stands '
                         '%.0f units %s its direction\'s marker WorldLocation2 %d (zone %d %s), %.1f apart sideways: a shaft, '
                         'the direction\'s marker the pad and the objective\'s the far end. The pairing is a guess; no table '
                         'names the destination.'
                         % (oid, re.sub(r'<[^>]+>', '', text(o['localizedTextIdFull'])), m['ID'], m['worldZoneId'],
                            zone_name(m['worldZoneId']) or '?', abs(pm[1] - pp[1]), 'above' if pm[1] > pp[1] else 'below',
                            pw['ID'], pw['worldZoneId'], zone_name(pw['worldZoneId']) or '?',
                            math.hypot(pm[0] - pp[0], pm[2] - pp[2])))
                base = 'wl%d-wl%d' % (pw['ID'], m['ID'])
                name = zone_name(pw['worldZoneId']) or ('zone %d' % pw['worldZoneId'])
                records.append({'id': base + ':in', 'name': name + ': through', 'rule': 'objective_shaft', 'from': pad,
                                'to': far, 'reverse': base + ':out', 'quests': quests_served, 'from_marker': pw['ID'],
                                'to_marker': m['ID'], 'provenance': 'guess', 'basis': basis})
                records.append({'id': base + ':out', 'name': name + ': back', 'rule': 'objective_shaft', 'from': far,
                                'to': pad, 'reverse': base + ':in', 'quests': quests_served, 'from_marker': m['ID'],
                                'to_marker': pw['ID'], 'provenance': 'guess', 'basis': basis})
                ends.append((world, pp))

    # ---- rule 5: an EnterZone step whose two ends stand on pads ---------------------------------
    # An EnterZone objective whose map marker stands on a captured teleporter pad, into a zone whose exit
    # marker (WorldZone.worldLocation2IdExit, of the zone or the nearest zone above it that has one) stands on a
    # captured teleporter pad too: the step is taken through that door, and the exit marker is the pad inside.
    # The pads may be captured as objects (`object_spawns`), which the rules above do not read. "Deciphering the
    # Unknown" (6878) objective 12604 "Enter the Recombination Complex": its marker 25080 stands on an "Ellevar
    # Teleporter" (Creature2 32630) at the excavation, and zone 406's exit marker 25081, 107 units below in the
    # Bio-Mech AH47 Complex, on another (reports 650 and 651: the escort done, nothing carried the player in).
    # The Arboretum's and Bio-Mech's other EnterZone doors this rule also finds are paired by rule 1 already.
    object_pads = collections.defaultdict(list)
    for z in spawns:
        for s in z.get('creature_spawns', []) + z.get('object_spawns', []):
            if s['creature_id'] in pad_like:
                object_pads[z['world_id']].append((s['creature_id'], s['position']))

    def on_any_pad(world, pos):
        for cid, p in object_pads[world]:
            if math.hypot(p[0] - pos[0], p[2] - pos[2]) <= ON_PAD * 2.5 and abs(p[1] - pos[1]) <= PAD_RISE:
                return cid
        return None

    ends = [(r['from']['world_id'], r['from']['position']) for r in records]
    for oid, o in sorted(objectives.items()):
        if o['type'] != 17 or not o['data']:
            continue
        interior = next((z for z in ancestors(o['data']) if wz[z]['worldLocation2IdExit'] in wl), None)
        if interior is None:
            continue
        e = wl[wz[interior]['worldLocation2IdExit']]
        inside_pad = on_any_pad(e['worldId'], pos3(e))
        if inside_pad is None or e['worldId'] not in open_worlds:
            continue
        for m in [wl[o['worldLocationsIdIndicator%02d' % i]] for i in range(4) if o['worldLocationsIdIndicator%02d' % i] in wl]:
            outside_pad = on_any_pad(m['worldId'], pos3(m))
            if outside_pad is None or m['worldId'] != e['worldId'] or math.dist(pos3(m), pos3(e)) < MIN_SEPARATION:
                continue
            if any(w == m['worldId'] and (math.dist(p, pos3(m)) < SNAP_RANGE or math.dist(p, pos3(e)) < SNAP_RANGE)
                   for w, p in ends):
                continue
            world = m['worldId']
            quests_served = sorted(q['ID'] for q in quests.values()
                                   if oid in [v for k, v in q.items() if k.startswith('objective')])
            door = {'world_id': world, 'zone_id': m['worldZoneId'], 'position': [round(v, 3) for v in pos3(m)],
                    'rotation': [round(yaw([m['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
            inner = {'world_id': world, 'zone_id': e['worldZoneId'], 'position': [round(v, 3) for v in pos3(e)],
                     'rotation': [round(yaw([e['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
            for end_, marker in ((door, pos3(m)), (inner, pos3(e))):
                standing[end_key(end_)] = ('marker', marker)
            lab = zone_name(interior) or ('zone %d' % interior)
            basis = ('QuestObjective %d "%s" (EnterZone %d) has its map marker WorldLocation2 %d (zone %d %s) on the captured '
                     'teleporter pad Creature2 %d "%s"; WorldZone %d exits at WorldLocation2 %d (zone %d %s), %.0f units away, '
                     'on the captured pad Creature2 %d: the step is taken through that door, and the exit marker is the pad '
                     'inside.'
                     % (oid, re.sub(r'<[^>]+>', '', text(o['localizedTextIdFull'])), o['data'], m['ID'], m['worldZoneId'],
                        zone_name(m['worldZoneId']) or '?', outside_pad, c2[outside_pad]['description'], interior, e['ID'],
                        e['worldZoneId'], zone_name(e['worldZoneId']) or '?', math.dist(pos3(m), pos3(e)), inside_pad))
            base = 'wl%d-wl%d' % (m['ID'], e['ID'])
            records.append({'id': base + ':in', 'name': '%s: in' % lab, 'rule': 'enter_zone_pads', 'from': door, 'to': inner,
                            'reverse': base + ':out', 'quests': quests_served, 'from_marker': m['ID'], 'to_marker': e['ID'],
                            'provenance': 'derived', 'basis': basis})
            records.append({'id': base + ':out', 'name': '%s: out' % lab, 'rule': 'enter_zone_pads', 'from': inner, 'to': door,
                            'reverse': base + ':in', 'quests': quests_served, 'from_marker': e['ID'], 'to_marker': m['ID'],
                            'provenance': 'derived', 'basis': basis})
            ends += [(world, pos3(m)), (world, pos3(e))]

    # ---- rule 6: the way out of the zone a step leads into ----------------------------------
    # A step that names a teleporter leads into the zone of the quest's next objective (its marker's zone, else the
    # zone its direction names first). A direction that lists that zone first, for a target with a map marker outside
    # it, points a player who is inside at the way out: that entry's marker is the pad inside, the step's marker the
    # pad outside. A direction for a target inside the zone (no marker outside it) is not read so: its first entry is
    # the target itself. Beryl Forest (7856, 7857) and Exo-Lab 22 (7438, 7440). A guess: no table names the
    # destination.
    ends = [(r['from']['world_id'], r['from']['position']) for r in records]

    def marks_of(o):
        return [wl[o['worldLocationsIdIndicator%02d' % i]] for i in range(4) if o['worldLocationsIdIndicator%02d' % i] in wl]

    way_out = collections.defaultdict(list)     # zone -> [(WorldLocation2 id, direction id, zones it lists)]
    for o in objectives.values():
        es = entries(o['questDirectionId'])
        if not es or not es[0]['worldZoneId'] or es[0]['worldLocation2Id'] not in wl:
            continue
        z = es[0]['worldZoneId']
        if any(m['worldZoneId'] and not related(m['worldZoneId'], z) for m in marks_of(o)):
            way_out[z].append((es[0]['worldLocation2Id'], o['questDirectionId'], {e['worldZoneId'] for e in es}))

    # A step a hand-written objective teleport serves is left to it.
    served_by_hand = set()
    if os.path.exists(DATA + 'objective_teleports.json'):
        served_by_hand = {e.get('objective') for e in json.load(open(DATA + 'objective_teleports.json'))['teleports']
                          if not e.get('generated')}

    found = collections.OrderedDict()           # (step marker, way-out marker) -> what found it
    for qid in sorted(quests):
        q = quests[qid]
        qo = [objectives[q[k]] for k in ('objective0', 'objective01', 'objective02', 'objective03', 'objective04',
                                         'objective05') if q.get(k) in objectives]
        for o, after in zip(qo, qo[1:]):
            if o['ID'] in served_by_hand or not TELEPORTER_TEXT.search(
                    text(o['localizedTextIdFull']) + ' ' + text(o['localizedTextIdShort'])):
                continue
            marks, after_marks, after_dir = marks_of(o), marks_of(after), entries(after['questDirectionId'])
            if after_marks:
                z = after_marks[0]['worldZoneId']
            else:
                z = after_dir[0]['worldZoneId'] if after_dir else 0
            if not marks or not z or not marks[0]['worldZoneId'] or related(marks[0]['worldZoneId'], z):
                continue
            m = marks[0]
            # Of several ways out (Bio-Dome 3 has one per faction), the one whose direction lists the zone the
            # step's marker stands in.
            here = [c for c in way_out.get(z, []) if m['worldZoneId'] in c[2]]
            candidates = here or way_out.get(z, [])
            if len({c[0] for c in candidates}) != 1:
                continue
            p = wl[candidates[0][0]]
            if p['worldId'] != m['worldId'] or math.dist(pos3(m), pos3(p)) < MIN_SEPARATION:
                continue
            f = found.setdefault((m['ID'], p['ID']), {'zone': z, 'quests': set(), 'steps': [], 'dids': set()})
            f['quests'].add(qid)
            f['steps'].append((o['ID'], after['ID']))
            f['dids'] |= {c[1] for c in candidates}

    for (mid, pid), f in found.items():
        m, p, z = wl[mid], wl[pid], f['zone']
        world = m['worldId']
        if any(w == world and (math.dist(at, pos3(m)) < SNAP_RANGE or math.dist(at, pos3(p)) < SNAP_RANGE)
               for w, at in ends):
            continue
        door = {'world_id': world, 'zone_id': m['worldZoneId'], 'position': [round(v, 3) for v in pos3(m)],
                'rotation': [round(yaw([m['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
        inner = {'world_id': world, 'zone_id': z, 'position': [round(v, 3) for v in pos3(p)],
                 'rotation': [round(yaw([p['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
        for end_, marker in ((door, pos3(m)), (inner, pos3(p))):
            standing[end_key(end_)] = ('marker', marker)
        basis = ('%s: the step names a teleporter and leads into WorldZone %d; its map marker is WorldLocation2 %d '
                 '(zone %d). QuestDirection %s, for a target outside zone %d, lists that zone first, at WorldLocation2 '
                 '%d: the way out for a player inside, %.0f units from the step\'s marker. The two are taken as one pad '
                 'pair. The pairing is a guess; no table names the destination.'
                 % (', '.join('QuestObjective %d (next objective %d)' % s for s in f['steps']), z, mid,
                    m['worldZoneId'], ', '.join(str(d) for d in sorted(f['dids'])), z, pid,
                    math.dist(pos3(m), pos3(p))))
        base = 'wl%d-wl%d' % (mid, pid)
        name = 'Zone %d' % z
        records.append({'id': base + ':in', 'name': name + ': in', 'rule': 'way_out_direction', 'from': door, 'to': inner,
                        'reverse': base + ':out', 'quests': sorted(f['quests']), 'from_marker': mid, 'to_marker': pid,
                        'provenance': 'guess', 'basis': basis})
        records.append({'id': base + ':out', 'name': name + ': out', 'rule': 'way_out_direction', 'from': inner, 'to': door,
                        'reverse': base + ':in', 'quests': sorted(f['quests']), 'from_marker': pid, 'to_marker': mid,
                        'provenance': 'guess', 'basis': basis})
        ends += [(world, pos3(m)), (world, pos3(p))]

    # ---- rule `sim_core_pads` (derived): the Sim Cores' entrance pads ----------------------------
    # A Sim Core (a child zone of WorldZone 1997 "The Transimulation Core") is a room under a city or a hub, entered
    # from a captured "Generic Transimulation Core Entrance Teleporter" pad (Creature2 47375). The directions to places
    # inside one list the Sim Core's marker and then the door marker for any other zone (the entry's worldZoneId is 0),
    # which rule 1 reads only for labs; only Sim Core N-12, whose directions 2286 and 2313 give the door's zone
    # (Whitevale), was paired. Reports 1672, 712 and 1811 ("Marvelous Mimicry", 8833, Sim Core A-01) and 1640 ("A
    # Remarkable Discovery", 8834, Sim Core H-01): the pad did nothing. Here a direction entry for a zone, followed by
    # an entry for an unrelated zone (or 0) whose marker stands on a captured Creature2 47375, is the door into that
    # zone. The pad inside is the zone's exit marker (WorldZone.worldLocation2IdExit) where it has one (G-33, W-28).
    # A-01, H-01 and M-24 have none, and each has a WorldLocation2 of its own zone where the three exit markers (N-12,
    # G-33, W-28) stand from their room's captured adventure hub unit ("... Adventure Hub - ... Sim Core"): 37.4 to
    # 38.0 units along +z, 0.5 lower. That marker (38341, 38339, 41718) is the pad inside. A Sim Core with neither a
    # captured door pad nor a marker so placed is left out (N-41, G-18 and W-06 no direction names; L-86's world 2979
    # has no captured spawns). The ends are markers: the existing pairs and the median pad height are unchanged.
    sim_zones = {z for z in wz if any(SIM_CORE_ROOT.search(zone_name(a)) for a in ancestors(z)[1:])}
    sim_pad_units = {cid for cid, c in c2.items() if SIM_CORE_PAD.search(c['description'] or '')}
    hubs = collections.defaultdict(list)     # world -> [(Creature2 id, position)] of the Sim Cores' hub units
    hub_units = {cid for cid, c in c2.items() if SIM_CORE_HUB.search(c['description'] or '')}
    for z in spawns:
        for s in z['creature_spawns'] + (z.get('object_spawns') or []):
            if s['creature_id'] in hub_units and s.get('position'):
                hubs[z['world_id']].append((s['creature_id'], s['position']))
    paired_from = {r.get('from_marker') for r in records}
    sim_doors = collections.OrderedDict()    # (zone, door marker) -> {'directions', 'markers'}
    for did in sorted(qd):
        es = entries(did)
        for a, b in zip(es, es[1:]):
            z, door_wl, inner_wl = a['worldZoneId'], wl.get(b['worldLocation2Id']), wl.get(a['worldLocation2Id'])
            if z not in sim_zones or related(z, b['worldZoneId']) or door_wl is None or inner_wl is None:
                continue
            if door_wl['worldId'] not in open_worlds or door_wl['worldId'] != inner_wl['worldId']:
                continue
            if door_wl['ID'] in paired_from or on_pad(door_wl['worldId'], pos3(door_wl)) not in sim_pad_units:
                continue
            d = sim_doors.setdefault((z, door_wl['ID']), {'directions': set(), 'markers': set()})
            d['directions'].add(did)
            d['markers'].add(inner_wl['ID'])

    def sim_hub(z, markers):
        """The captured hub unit of the Sim Core whose direction markers are `markers`: the nearest within 30 units."""
        world = wl[next(iter(markers))]['worldId']
        found = [(math.dist(p, pos3(wl[m])), cid, p) for cid, p in hubs[world] for m in markers]
        best = min(found, default=None)
        return (best[1], best[2]) if best and best[0] <= SNAP_RANGE else None

    # The exit markers' place in their room, from every Sim Core that has one (N-12, paired by rule 1, included).
    calibration = []
    for z in sorted(sim_zones):
        exit_id = wz.get(z, {}).get('worldLocation2IdExit')
        markers = {e['worldLocation2Id'] for did in qd for e in entries(did)
                   if e['worldZoneId'] == z and e['worldLocation2Id'] in wl}
        hub = sim_hub(z, markers) if markers else None
        if exit_id in wl and hub:
            calibration.append((z, exit_id, [a - b for a, b in zip(pos3(wl[exit_id]), hub[1])]))
    offset = None
    # The same place in each room: within 1 unit sideways and 2 in height (a captured unit's height is its capture's,
    # M-24's hub unit stands 1.0 lower against its markers than the others do).
    def same_place(a, b):
        return math.hypot(a[0] - b[0], a[2] - b[2]) <= 1.0 and abs(a[1] - b[1]) <= 2.0

    if len(calibration) >= 2 and all(same_place(c[2], calibration[0][2]) for c in calibration):
        offset = [sum(c[2][i] for c in calibration) / len(calibration) for i in range(3)]

    for (z, door_id), d in sim_doors.items():
        door_wl = wl[door_id]
        world = door_wl['worldId']
        exit_id = wz[z]['worldLocation2IdExit']
        if exit_id in wl:
            inner_wl = wl[exit_id]
            how_inside = 'WorldZone %d exits at WorldLocation2 %d (the pad inside)' % (z, exit_id)
        else:
            hub = sim_hub(z, d['markers'])
            if hub is None or offset is None:
                continue
            spot = [h + o for h, o in zip(hub[1], offset)]
            near = [w for w in wl.values() if w['worldId'] == world and w['worldZoneId'] == z
                    and same_place(pos3(w), spot)]
            if len(near) != 1:
                continue
            inner_wl = near[0]
            rel = [a - b for a, b in zip(pos3(inner_wl), hub[1])]
            how_inside = ('WorldZone %d has no exit marker; WorldLocation2 %d (zone %d) stands at (%.1f, %.1f, %.1f) from '
                          'the room\'s captured hub unit Creature2 %d "%s", where the exit markers of %s stand from '
                          'theirs (%s): the pad inside'
                          % (z, inner_wl['ID'], z, rel[0], rel[1], rel[2], hub[0], c2[hub[0]]['description'],
                             ', '.join('%s (WorldLocation2 %d)' % (zone_name(cz), ce) for cz, ce, _ in calibration),
                             ', '.join('(%.1f, %.1f, %.1f)' % tuple(co) for _, _, co in calibration)))
        door_pos, inner_pos = pos3(door_wl), pos3(inner_wl)
        if math.dist(door_pos, inner_pos) < MIN_SEPARATION:
            continue
        pad, _ = snap(world, door_pos)
        cid = on_pad(world, door_pos)
        name = zone_name(z) or ('zone %d' % z)
        basis = ('QuestDirection %s list %s (WorldZone %d) and then WorldLocation2 %d, the way in for a player in any '
                 'other zone, which stands on the captured pad unit Creature2 %d "%s" (%.0f units sideways from the '
                 'marker): the door. %s. The trigger outside is the captured pad unit (rule sim_core_pads).'
                 % (', '.join(str(x) for x in sorted(d['directions'])), name, z, door_id, cid, c2[cid]['description'],
                    math.hypot(pad[0] - door_pos[0], pad[2] - door_pos[2]), how_inside))
        outside = {'world_id': world, 'zone_id': door_wl['worldZoneId'], 'position': [round(v, 3) for v in pad],
                   'rotation': [round(yaw([door_wl['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
        inside = {'world_id': world, 'zone_id': z, 'position': [round(v, 3) for v in inner_pos],
                  'rotation': [round(yaw([inner_wl['facing%d' % i] for i in range(4)]), 4), 0.0, 0.0]}
        standing[end_key(outside)] = ('marker', door_pos)
        standing[end_key(inside)] = ('marker', inner_pos)
        quests_served = sorted(set().union(*(direction_quests.get(x, set()) for x in d['directions'])))
        base = 'wl%d-wl%d' % (door_id, inner_wl['ID'])
        records.append({'id': base + ':in', 'name': '%s: in' % name, 'rule': 'sim_core_pads', 'from': outside,
                        'to': inside, 'reverse': base + ':out', 'quests': quests_served, 'from_marker': door_id,
                        'to_marker': inner_wl['ID'], 'provenance': 'derived', 'basis': basis})
        records.append({'id': base + ':out', 'name': '%s: out' % name, 'rule': 'sim_core_pads', 'from': inside,
                        'to': outside, 'reverse': base + ':in', 'quests': quests_served, 'from_marker': inner_wl['ID'],
                        'to_marker': door_id, 'provenance': 'derived', 'basis': basis})

    # ---- where a player lands: on top of the destination pad ------------------------------
    # A captured pad unit stands at the foot of its pad; a marker on the pad stands on its top. The
    # height of a pad is the median of marker over unit where both are on one pad (4.66 for the
    # Exo-Lab and Elder Vault pads); an end without a marker on its pad lands that much higher.
    rises = sorted(m[1] - k[1][1] for k, (kind, m) in standing.items() if kind == 'on_pad')
    pad_height = round(rises[len(rises) // 2], 2) if rises else 0.0
    for r in records:
        to = dict(r['to'])
        kind, marker = standing.get(end_key(to), ('unit', None))
        if kind in ('marker', 'on_pad', 'off_pad'):
            to['arrival'] = [round(v, 3) for v in marker]
            how = {'on_pad': 'on the map marker of the pad',
                   'off_pad': ('on the map marker, not on the captured unit: the unit stands more than %.0f units sideways '
                               'from the marker, too far to be the foot of the pad the marker is on' % MARKER_GAP),
                   'marker': 'on its map marker'}[kind]
        else:
            x, y, z = to['position']
            to['arrival'] = [x, round(y + pad_height, 3), z]
            how = ('%.2f above the captured pad unit (the median height of a pad\'s marker above its unit, %d pads)'
                   % (pad_height, len(rises)))
        r['to'] = to
        r['basis'] = r['basis'] + ' A player arrives %s.' % how
        if r['id'] in DESIGNED_ARRIVALS:
            r['designed_arrival'] = dict(DESIGNED_ARRIVALS[r['id']])

    # Hand-written records (`rule` designed) are kept as they are: a pad no rule above pairs, such as the Star-Comm
    # Station surface pad into The Elder Vault, a child zone of the station (wl19318-wl20473:in, one way).
    if os.path.exists(args.out):
        records += [r for r in json.load(open(args.out)).get('teleporters', []) if r.get('rule') == 'designed']

    # Rule `captured` (retail): The Elder Vault's hub pad in Levian Bay leads up to Star-Comm Station. The retail
    # captures hold a world change into 1387 (ServerChangeWorld 3460 -> 1387) that lands on the Star-Comm pad, beside
    # its console, at (-2690.8, -1027.7, -5877.9), above the hub pad (captured Creature2 26007). So the hub pad pairs
    # with the Star-Comm surface pad, and the Surfskitter Cave door is a way in only.
    by_id = {r['id']: r for r in records}
    star, cave_in = by_id.get('wl19318-wl20473:in'), by_id.get('wl19336-wl20473:in')
    if star and cave_in:
        records = [r for r in records if r['id'] not in ('wl19336-wl20473:out', 'wl19318-wl20473:out')]
        cave_in['reverse'] = None
        cave_in['one_way'] = ('the Elder Vault hub pad, where this door lands, leads up to Star-Comm Station '
                              '(wl19318-wl20473:out), so this door only leads in')
        star['reverse'] = 'wl19318-wl20473:out'
        star.pop('one_way', None)
        records.append({
            'id': 'wl19318-wl20473:out', 'name': 'The Elder Vault: out to Star-Comm Station', 'rule': 'captured',
            'from': dict(star['to']),
            'to': {'world_id': 1387, 'position': list(star['from']['position']), 'arrival': [-2690.8, -1027.7, -5877.9],
                   'rotation': [0.0, 0.0, 0.0]},
            'reverse': 'wl19318-wl20473:in', 'from_marker': 20473, 'quests': list(star['quests']),
            'provenance': 'derived',
            'basis': ('Retail captures: ServerChangeWorld 3460 -> 1387 lands on the Star-Comm Station pad at '
                      '(-2690.8, -1027.7, -5877.9), beside its console; the Elder Vault pad below is the captured '
                      'Creature2 26007 at (-2711.996, -1327.246, -5896.079). World 3460 may be the new player '
                      'tutorial, so the capture shows where retail stood a player on that pad, not the trip up '
                      'from the vault itself.')})

    out = {'_comment': 'Generated by tools/teleporters/generate.py; see docs/research/2026-10-14-exo-lab-teleporters.md.',
           'teleporters': records}
    try:
        from canon import canonicalise
        canonicalise(out)
    except ImportError:
        pass
    with open(args.out, 'w') as f:
        json.dump(out, f, indent=1, sort_keys=True)
        f.write('\n')
    by_rule = collections.Counter(r['rule'] for r in records)
    print('wrote %d teleporters (%s) to %s' % (len(records), dict(by_rule), args.out))
    for r in records:
        print(' ', r['id'], r['name'][:60], r['from']['world_id'], [round(v) for v in r['from']['position']], '->',
              [round(v) for v in r['to']['position']] if r.get('to') else None, r['quests'])


if __name__ == '__main__':
    main()
