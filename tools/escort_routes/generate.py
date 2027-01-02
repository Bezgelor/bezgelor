#!/usr/bin/env python3
"""The routes of the 1-15 quests' escort and tour objectives (`apps/bezgelor_data/priv/data/escort_routes.json`,
bez-yvb).

Some objectives ask the player to go with a unit that moves: "Escort $(creature=32509) as he explores the
excavation site" (6878), "Escort the $(creature=20063) to its post" (5101), "Wait for a $(creature=19387) to
detonate antitank mines" (4762), "Take the first tour of Thayd" (9898, on the tour's Grinder). No client table
says how such an objective is done: the type is the plain ActivateEntity (5) or SucceedCSI (12), the target a
TargetGroup or a creature, and no Creature2, Spline2 or QuestObjective column names a route. The client's
Spline2 table holds splines nothing else uses, and for most of these one starts where the unit stands and
ends where the objective goes (docs/research/2026-10-22-escort-routes.md).

The objectives (of a quest of conLevel 1 to MAX_LEVEL):

  * `ride`: an objective of a quest vehicle's quest (`vehicle_routes.json`) that comes after the boarding
    objective and names the vehicle (its TargetGroup, `data` or a `$(creature=ID)` link), shares the boarding
    objective's TargetGroup, or has a map marker within END_RANGE of where the vehicle's route ends, past the
    MARKER_RADIUS the server counts the smallest marker in (tools/vehicle_routes/generate.py) ("Take the
    first tour of Thayd", 18896; "Ride the Hoverbike to your destination", 12984; "Travel with the Greenbough
    Guardian to Woodhaven", 11579). It is done when the ride ends; its route is the vehicle's. A marker does not
    make a ride of a step that names a unit with an activate spell, no Taxi, which the player uses: the Housing Model
    Hologram (18081, 18082) stands where the housing trams stop.
    The boarding objective itself is one, whatever its quest's level, where a recording of the ride shows it done as
    the rider is set down (`counts_at_end` of the vehicle's route): "Ride the Stinger Transport to Skywatch" (8156).
  * `escort` and `watch`: an objective whose full or short text says "escort", "follow", "tour" or "travel
    with" (`escort`: the player goes with the unit), "wait for <unit> to" (`watch`: the player waits while it
    goes, 4762), or "protect <unit> as he/she/it ..." (`escort`: the quest's walker dies if the player does not
    go with it; 5064 "Protect $(creature=19936) as he digs for truffles", whose quest has the walker row
    "Whitevale - 1 - Pathing Mr. Wiggles Q5064 - Personal Phase", 20357), that is not a ride, not the boarding
    of a vehicle, not of a kind that is credited by arriving already (TalkTo 3, EnterZone 17, TalkToTargetGroup
    18, EnterArea 22), a kill (2, 8, 15, 16, 46: 6588's hidden "Escort Lifter" row) or a checklist (10, 13,
    14: the capitals' Tour Holoprojectors), and whose text is not about a trail, a cable or a signature (the
    Scent Trail of 3167) nor "for escort" (7018 secures a prisoner). Its unit is one the objective names
    (TargetGroup members, `data`, `$(creature=ID)` links): the first whose Creature2 description names the
    quest ("Q5014"), else the first. It walks the route from `start` to `destination`, and the objective is
    done when it arrives (6165's, the Spatial Anomaly, is flown by BezgelorWorld.Scripts.AnomalyChases instead).
    One escort is found by its id, not by its text (LED_ESCORTS): 17791 of "An Earnest Request" (9306), "Carry the
    $(creature=54885) to the hilltop graveyard", names the urn, and its TargetGroup the unit that leads the way (54896).

The level band: a quest of conLevel 1 to MAX_LEVEL, and above it one whose "protect <unit> as he ..."
objective has a "Pathing" walker row for it (`pathing/1`), as 5064 (level 23) has. That row is what makes a
route above the band findable: the unit itself is a row of the quest, so its spline, its attackers and its
collect objective are in the tables. Only 5064 is such a quest (9011, level 40, has a Pathing row but its
objective says "Follow ... as she scans", not "protect").

Rule `spline` (derived), for an escort or a watch: a Spline2 of the world that no TaxiRoute and no captured
creature uses, with no camera field of view, at least MIN_LENGTH long, whose first travelled node is within
START_RANGE (sideways) of an anchor and whose last is within reach of a place the objective goes. The places:
the objective's own map markers, a later objective's, the quest's receiver location, a following quest's
(`tools/vehicle_routes/generate.py` `targets`), each reached within END_RANGE or its WorldLocation2 radius if
larger (the Spatial Anomaly's 40764 is 40 m wide); and the captured spawns of units whose Creature2 description
names the quest, within END_RANGE (the Pack Kurg's 4323 ends between the two "Supply Handler - Q4749" of
Tempest Refuge). The anchors, best first: the captured spawns (NexusForever's world data) of the objective's
units, of the quest's givers and of the units of its earlier objectives; the map markers of the objective and
of the earlier ones (where the player meets the unit); the designed spawns of its units. Of several, the
nearest start, then the nearest end. A watch whose unit has no captured spawn may start anywhere: the spline
that ends nearest a place the objective goes.

Rule `designed` (guess), with no such spline: a straight line from a captured spawn of the unit, else the
marker of the latest earlier objective (where the player finds it: "Find Myyn Longweed" comes before "Help him
escape", 8816), else the first anchor, to the objective's own marker (the first more than START_RANGE from the anchor), else a later objective's, else the quest's receiver
location (WAY_OUT_ENDS: along named points to the way out inside; `marker` is then the objective's own marker), a point every STEP: at the terrain's height (`BEZGELOR_TERRAIN_DIR`) when both ends stand within
GROUND of it, else straight between the two ends' heights (a cave or a structure the height map does not
have). With no terrain file for the world or no anchor, no route.

`speed` (u/s, derived): the unit's model's `walkLand` (Creature2ModelInfo) times its MoveSpeedMultiplier
(Creature2OverrideProperties, UnitProperty2 100); WALK for a unit with no model row (the most common walkLand).

`copies`: the other creatures of the unit's name whose description names the quest (the copies of an NPC
for the steps of its story); the server walks the first of the unit and its copies whose visibility
prerequisite shows it to the player at that moment (BezgelorWorld.Escorts.walker/2).

`events`: a node of the spline with an `eventId` (Spline2Node) beside which (EVENT_RANGE, sideways) a unit of
another, hidden objective of the quest stands (QuestObjective flags 0x8: the player has no other way to do it): when the escort reaches that node the player uses that unit (6878's
hidden checklist "invis - updates checklist" of the five Strange Panels, whose five node events are each 6 to
8 m from one of them).

`attackers` (the creature derived, the group and the nodes a guess), for a **protect** escort only (an
objective whose text says "protect <unit> as he/she/it ..."): the Creature2 rows whose description names the
quest and that stand for none of its steps: not the walker or a copy of it, not a unit an objective of the
quest names (a TargetGroup member, `data` or a `$(creature=ID)` link, which is where the truffles come from),
not a giver, and a NonPlayer (CreationTypeEnum 0) rather than an object. 5064's is the
"Frost-striped Hunter Pumera - Q5064 Q5117" (20914). Other escorts are left alone: their quests' rows that
name them are a dozen, some of them the quest's own guards and quest objects (4749's nine, 4945's eight), and
no table says which of them attacks.

`attackers.nodes` are travelled points spaced along the route, `attackers.group` the units of each: the
group the escort spawns on its walker there, aggressive, only while it runs (docs/design/designed-values.md,
"Escorts and tours").

`truffles` (derived, with the nodes a guess), for a route whose quest has a collect objective whose text
names the walker: a VirtualCollect (32) or CollectItem (4) of the walker's name, whose units are
CollectableUnits (Creature2 CreationTypeEnum 8). The walker digs one up at each of `truffles.nodes` (points
spaced along the route), and only the escorting player can use it. 5064's: 7238 collects 6 of virtual item
426 (the Tundra Truffle 20356), "dug up by $(creature=19936)", Mr. Wiggles' own name.

`lines` (a guess), for an escort of LED_ESCORTS: the text ids its unit says (`call`, `start`, `near`, `end`, `far`,
`lost`; BezgelorWorld.Scripts.Escorts says when), with a provenance and a basis of their own.
`challenge_id`, for the same: the Challenge its end completes (LED_CHALLENGES).

`starts_on_use` (derived), for an escort whose objective is SucceedCSI (12) and whose unit has an activate spell of its own
(Creature2 spell4IdActivate00): it sets out when its player has used that unit, not when they come near. Of the escorts
only 6604 is one ("Inspecting Supplies", the Pack Kurg).
`scene` (its basis says what is seen and what is a guess), for an escort a recording of the live game shows (SCENES): who walks along with the unit, who
ambushes it at which of the spline's own events (Spline2Node `eventId`), what they say, what share of the unit's health each of them takes a second (`maul`), who greets it at the end; and
the speed measured on the recording (MEASURED_SPEEDS), in place of the model's.

    python3 -I tools/escort_routes/generate.py [--data DIR] [--terrain DIR] [--out FILE] [--check] [--report]

`--check` exits 1 when the committed file would change (2 without the client tables). `--report` prints every
objective's candidates.
"""
import argparse
import importlib.util
import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))


def _vehicle_routes():
    """tools/vehicle_routes/generate.py (its tables, `targets`, the terrain), under a name of its own."""
    spec = importlib.util.spec_from_file_location('vehicle_routes_generate',
                                                  os.path.join(ROOT, 'tools', 'vehicle_routes', 'generate.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


vr = _vehicle_routes()

PRIV = vr.PRIV
OUT = os.path.join(PRIV, 'escort_routes.json')
VEHICLE_ROUTES = os.path.join(PRIV, 'vehicle_routes.json')

MAX_LEVEL = 15
MAX_LEVEL_PROTECT = 50     # above the band: a quest with a "protect <unit> as he ..." escort and a Pathing walker
START_RANGE = 30.0       # a route's first travelled node is this close to an anchor, sideways
END_RANGE = 30.0         # ... its last this close to where the objective goes (or within the marker's radius)
MIN_LENGTH = 50.0
EVENT_RANGE = 10.0       # a node event uses a unit of the quest standing this close
STEP = 10.0              # a designed route: a point every STEP
GROUND = 3.0             # ... on the terrain when both its ends stand this close to it
WALK = 3.0               # walkLand of a unit with no model row (the most common value)
MOVE_SPEED = 100         # UnitProperty2 MoveSpeedMultiplier

# Designed counts (docs/design/designed-values.md, "Escorts and tours"): a protect escort spawns its attackers
# in groups this size, at the travelled points of these fractions of the route, and its walker digs up one of
# each collect objective's units at these fractions (the two sets interleaved so a group and a truffle rarely
# fall on one point).
ATTACKER_GROUP = 2
ATTACKER_FRACTIONS = (1 / 8, 3 / 8, 5 / 8, 7 / 8)
TRUFFLE_FRACTIONS = tuple(i / 7 for i in range(1, 7))

ESCORT_TEXT = re.compile(r'\b(escort|follow|tour)\b|\btravel with\b', re.I)
WATCH_TEXT = re.compile(r'\bwait for (an? |the )?\$\(creature=\d+\) to\b', re.I)
PROTECT_TEXT = re.compile(r'\bprotect (an? |the )?\$\(?creature=\d+\)? as (he|she|it)\b', re.I)
NOT_AN_ESCORT = re.compile(r'\b(trails?|cables?|signature)\b|\bfor escort\b', re.I)
ARRIVAL_TYPES = {3, 17, 18, 22}
# Escorts no text rule finds, by objective, with the lines (text ids) the unit says on the way (`BezgelorWorld.Escorts`).
# An Earnest Request (9306): "Carry the $(creature=54885) to the hilltop graveyard" names the urn, and the objective's
# TargetGroup the ghost who leads the way ("Cassian Ghost Guide", 54896).
# `challenge_id`: the Challenge the walk's end completes. 1054 ("IMBUEMENT: An Urnest Request", its text: carry the urn to the
# graveyard before time runs out) names no target, and its indicator is its own start (WorldLocation2 43265, the urn).
LED_CHALLENGES = {17791: 1054}
LED_ESCORTS = {
    17791: {'call': 565087, 'start': 525878, 'near': 525880, 'end': 565775, 'far': 538352, 'lost': 538350,
            'provenance': 'guess',
            'basis': 'No client table names the speaker; the words fit the ghost, her urn and the way to her grave. '
                     'When each is said is ours.'},
}
# What a recording of the live game shows of an escort, by objective (see the docstring). `ambushes` name the event id of the
# spline's node; the generator adds the node. All of 6604's is in https://www.youtube.com/watch?v=YF28O2IInvY&t=4847
# (Ghost Ravenstorm, captured 2016 to 2018): the inspection at 80:51, the ambushes at 81:22, 81:43 and 82:06, the end at 82:29.
SCENES = {
    6604: {
        # "Q4749 Escorting Pack Kurg": the player has it while the kurg walks; the prompt of the kurg reads it
        # (Prerequisite 20687: the quest under way and not this spell).
        'player_spell': 48825,
        'depart_ms': 3000,
        # Nibben's Ranch Farmhands, behind the kurg; the first of them speaks.
        'companions': {'creature_ids': [17572, 17572], 'behind': [7.0, 11.0], 'text_id': 157874},
        'ambushes': [
            {'event_id': 2, 'creature_ids': [17568, 17569], 'text_id': 157881, 'speaker': 'companion',
             'maul': 0.003},
            {'event_id': 3, 'creature_ids': [17568, 17570, 17570], 'text_id': 534213, 'speaker': 'companion',
             'maul': 0.004},
            {'event_id': 4, 'creature_ids': [17566], 'text_id': 175496, 'speaker': 'attacker', 'maul': 0.015},
        ],
        # Its walk ends at the spline's event 5, some 18 m short of where the parked one stands.
        'arrival': {'event_id': 5},
        'greetings': [{'creature_id': 20397, 'text_id': 175488, 'after_ms': 0},
                      {'creature_id': 20398, 'text_id': 175489, 'after_ms': 5000}],
        'provenance': 'guess',
        'basis': 'A recording of the quest on the live servers (https://www.youtube.com/watch?v=YF28O2IInvY&t=4847): who '
                 'comes, their names, the lines, the times and the kurg\'s health after each fight (9.2k, 8.5k and 8.7k of 9.5k). That each ambush and the arrival are at an event of the spline is our '
                 'reading (the times fit); which of the texts "Watch out!" the second is, how far behind the farmhands walk and '
                 'which handler speaks first are guesses.',
    },
}
MEASURED_SPEEDS = {
    6604: (5.0, 'the model\'s walkLand 5 alone, as a recording shows (132, 80 and 78 m to the three ambushes in 26, 15 and '
                '16 s; https://www.youtube.com/watch?v=YF28O2IInvY&t=4847)'),
}
# Designed routes that end at the way out inside a place rather than at the objective's marker outside it: objective -> (the
# WorldLocation2 of the way out, the points of the way there, the last short of it). "Help Myyn Longweed escape from the Arachnotorium" (8816)
# is marked on the teleport pad at the surface, 133 units over the cave, and no way on foot leads there: the line ran through
# the rock, where nobody can follow. He walks to the pad inside (38139) and stops short of its 4 m trigger. The straight line
# there runs through walls, so the points go round through the big cave, on the floor of the client's map
# (tools/placement_check).
WAY_OUT_ENDS = {15832: (38139, [
    (2567.8, -1039.5, -1351.0), (2551.3, -1039.5, -1352.5), (2507.8, -1039.5, -1354.0), (2501.8, -1039.5, -1361.5),
    (2500.3, -1039.5, -1408.0), (2495.8, -1039.5, -1438.0), (2486.8, -1039.5, -1445.5), (2459.8, -1039.5, -1442.5),
    (2449.3, -1038.1, -1430.5),
])}
KILL_TYPES = {2, 8, 15, 16, 46}
CHECKLIST_TYPES = {10, 13, 14}
SUCCEED_CSI = 12         # QuestObjectiveType: a unit used through a client-side interaction
CREATURE_LINK = re.compile(r'\$\(?creature= ?(\d+)\)?')
# QuestObjectiveType whose `data` names a creature or a TargetGroup (not an area, a zone, an item or a quest).
UNIT_DATA_TYPES = {2, 3, 5, 8, 9, 10, 12, 14, 15, 16, 18, 21, 23, 28, 32, 46}
HIDDEN = 0x0008          # QuestObjectiveFlags: hidden
NON_PLAYER = 0           # Creature2 CreationTypeEnum: a NonPlayer unit (not an object or a collectable)
COLLECTABLE_UNIT = 8     # Creature2 CreationTypeEnum: a CollectableUnit (a quest object to pick up)
VIRTUAL_COLLECT = 32     # QuestObjectiveType: a virtual item collected from a unit
COLLECT_ITEM = 4         # QuestObjectiveType: an item that drops from a unit
COLLECT_TYPES = (VIRTUAL_COLLECT, COLLECT_ITEM)
SKIP_RANGE = 12.0        # a truffle and an attacker group keep this far apart (sideways)


class Tables(vr.Tables):
    def __init__(self, d):
        super().__init__(d)
        self.groups = {g['ID']: g for g in vr.load(d, 'TargetGroup.json')}
        self.overrides = {o['ID']: dict((p[0], p[1]) for p in o['properties'])
                          for o in vr.load(d, 'Creature2OverrideProperties.json')}
        self.captured = []
        for z in vr.read_json(os.path.join(PRIV, 'creature_spawns.json'))['zone_spawns']:
            for s in z['creature_spawns']:
                self.captured.append((z['world_id'], s['creature_id'], tuple(s['position'])))
        self.designed = [(s['world_id'], s['creature_id'], tuple(s['position']))
                         for s in vr.read_json(os.path.join(PRIV, 'designed_spawns.json'))['spawns']]
        self.givers = {}
        for cid, c in self.creatures.items():
            for k, v in c.items():
                if k.startswith('questIdGiven') and v:
                    self.givers.setdefault(v, []).append(cid)
        # The "Pathing" rows by quest, read once: `in_band/3` asks for every quest above the band.
        self._pathing = {}

    def text(self, tid):
        return self.texts.get(str(tid or 0), '')

    def radius(self, wid):
        return (self.locations.get(wid) or {}).get('radius') or 0.0

    def tagged(self, cid, qid):
        return re.search(r'\bQ%d\b' % qid, (self.creatures.get(cid) or {}).get('description') or '') is not None

    def pathing(self, qid):
        """The Creature2 rows whose description says "Pathing" and names the quest ("Whitevale - 1 - Pathing Mr.
        Wiggles Q5064 - Personal Phase"): the walker a quest above the band is found by."""
        if qid not in self._pathing:
            self._pathing[qid] = sorted(
                c for c, row in self.creatures.items()
                if re.search(r'\bPathing\b', row.get('description') or '') and self.tagged(c, qid))
        return self._pathing[qid]

    def is_collectable(self, cid):
        return (self.creatures.get(cid) or {}).get('CreationTypeEnum') == COLLECTABLE_UNIT

    def members(self, gid, seen=()):
        g = self.groups.get(gid)
        if not g or gid in seen:
            return []
        ms = [g.get('data%d' % i, 0) for i in range(7)]
        ms = [m for m in ms if m]
        if g['type'] in (1, 9):
            return ms
        if g['type'] in (10, 11):
            return [x for m in ms for x in self.members(m, seen + (gid,))]
        return []

    def units(self, o):
        """The creatures an objective names: its TargetGroup's, `data` (a creature, else a TargetGroup) and the
        `$(creature=ID)` links of its text, in that order."""
        out = list(self.members(o.get('targetGroupIdRewardPane') or 0))
        data = (o.get('data') or 0) if o['type'] in UNIT_DATA_TYPES else 0
        if data in self.creatures:
            out.append(data)
        elif data:
            out += self.members(data)
        for tid in (o.get('localizedTextIdFull'), o.get('localizedTextIdShort')):
            out += [int(m) for m in CREATURE_LINK.findall(self.text(tid))]
        return [c for c in dict.fromkeys(out) if c in self.creatures]

    def speed(self, cid):
        c = self.creatures.get(cid) or {}
        m = self.models.get(c.get('creature2ModelInfoId') or 0)
        walk = m.get('walkLand') if m else None
        mult = self.overrides.get(cid, {}).get(MOVE_SPEED, 1.0)
        what = ('Creature2ModelInfo %d walkLand %g' % (m['ID'], walk)) if walk else 'walk %g (no model row)' % WALK
        if mult != 1.0:
            what += ' times MoveSpeedMultiplier %g' % mult
        return vr.r((walk or WALK) * mult, 3), what


def vehicle_records():
    # (the ride back after a path mission, the one from the race of Challenge 511 and the two a question starts belong to no
    # quest and have no objective to end)
    return [r for r in vr.read_json(VEHICLE_ROUTES)['vehicle_routes'] if 'quest_id' in r]


def ride_of(t, rides, objectives, i, o, qid):
    """The vehicle route whose ride objective `o` (index `i` of quest `qid`) is, or None, and why."""
    for route in rides.get(qid, []):
        if route['objective_id'] not in objectives or i <= objectives.index(route['objective_id']):
            continue
        board = t.objectives[route['objective_id']]
        tg = o.get('targetGroupIdRewardPane') or 0
        if route['creature_id'] in t.units(o):
            return route, 'names the vehicle'
        if tg and tg == (board.get('targetGroupIdRewardPane') or 0):
            return route, 'shares its TargetGroup (%d)' % tg
        if any(t.creatures[c].get('spell4IdActivate00') and t.creatures[c].get('CreationTypeEnum') != vr.TAXI
               for c in t.units(o)):
            continue
        for w in t.markers(o['ID']):
            loc = t.location(w)
            if loc and loc[0] == route['world_id'] and \
                    vr.h(loc[1], route['destination']) - vr.MARKER_RADIUS <= END_RANGE:
                return route, 'its marker (WorldLocation2 %d) is where the route ends' % w
    return None, None


def ride_record(route, oid, why):
    return {
        'quest_id': route['quest_id'], 'objective_id': oid, 'kind': 'ride', 'world_id': route['world_id'],
        'vehicle_creature_id': route['creature_id'], 'provenance': route['provenance'],
        'basis': ('Done when the ride on %d ends: %s; the route is the vehicle\'s (vehicle_routes.json).'
                  % (route['creature_id'], why)),
    }


def escort_kind(t, o, boarding):
    if o['ID'] in LED_ESCORTS:
        return 'escort'
    if o['ID'] in boarding or o['type'] in ARRIVAL_TYPES | KILL_TYPES | CHECKLIST_TYPES:
        return None
    text = ' '.join(t.text(o.get(k)) for k in ('localizedTextIdFull', 'localizedTextIdShort'))
    if NOT_AN_ESCORT.search(text):
        return None
    if WATCH_TEXT.search(text):
        return 'watch'
    if ESCORT_TEXT.search(text) or PROTECT_TEXT.search(text):
        return 'escort'
    return None


def objective_text(t, o):
    return ' '.join(t.text(o.get(k)) for k in ('localizedTextIdFull', 'localizedTextIdShort'))


def anchors(t, world, qid, objectives, i, units):
    """[(what, position)]: where an escort may start (see the docstring), best first, no place twice."""
    out = []

    def spawns(what, cids, rows):
        for cid in cids:
            out.extend(('%s %d' % (what, cid), p) for w, c, p in rows if w == world and c == cid)

    spawns('the captured spawn of', units, t.captured)
    spawns('the captured spawn of the quest giver', t.givers.get(qid, []), t.captured)
    for o in objectives[:i]:
        spawns('the captured spawn of', t.units(t.objectives[o]), t.captured)
    for o in [objectives[i]] + objectives[:i]:
        for wid in t.markers(o):
            loc = t.location(wid)
            if loc and loc[0] == world:
                out.append(('the marker of objective %d (WorldLocation2 %d)' % (o, wid), loc[1]))
    spawns('the designed spawn of', units, t.designed)
    seen, unique = set(), []
    for what, p in out:
        if p not in seen:
            seen.add(p)
            unique.append((what, p))
    return unique


def goals_of(t, world, qid, oid, units):
    """[(what, position, reach)]: where the objective goes (see the docstring)."""
    out = [('%s (WorldLocation2 %d)' % (what, wid), p, max(END_RANGE, t.radius(wid)))
           for what, wid, p, _rank, _reach in vr.targets(t, world, qid, oid)]
    out += [('%d, a unit whose description names Q%d' % (c, qid), p, END_RANGE)
            for w, c, p in t.captured if w == world and c not in units and t.tagged(c, qid)]
    return out


def candidates(t, world, at, goals, anywhere=False):
    """Unused splines from `at` (anywhere: wherever they start) to a goal: dicts, best first."""
    out = []
    for sid, ns in t.nodes.items():
        s = t.splines.get(sid)
        if not s or s['worldId'] != world or sid in t.taxi_splines or sid in t.entity_splines:
            continue
        if any(n.get('fovy') for n in ns):
            continue
        tn = vr.travelled(ns)
        if not tn:
            continue
        points = [vr.pos(n) for n in tn]
        start = vr.h(at, points[0]) if at else 0.0
        if (not anywhere and start > START_RANGE) or vr.length(points) < MIN_LENGTH:
            continue
        ends = sorted((vr.h(points[-1], p), what) for what, p, reach in goals if vr.h(points[-1], p) <= reach)
        if ends:
            out.append(dict(spline_id=sid, start=start, end=ends[0][0], goal=ends[0][1], points=points))
    out.sort(key=lambda c: (round(c['start'], 3), round(c['end'], 3), c['spline_id']))
    return out


def node_events(t, world, qid, oid, spline_id):
    """Node events beside a unit of another, hidden objective of the quest (see the docstring)."""
    own = set(t.units(t.objectives[oid]))
    others = {}
    for o in t.quest_objectives(qid):
        if o != oid and t.objectives[o].get('flags', 0) & HIDDEN:
            for cid in t.units(t.objectives[o]):
                if cid not in own:
                    others.setdefault(cid, o)
    out = []
    for idx, n in enumerate(vr.travelled(t.nodes.get(spline_id, []))):
        if not n.get('eventId'):
            continue
        at = vr.pos(n)
        near = sorted((vr.h(at, p), c, p) for w, c, p in t.captured + t.designed
                      if w == world and c in others and vr.h(at, p) <= EVENT_RANGE)
        if near:
            d, cid, p = near[0]
            out.append({'node': idx, 'event_id': n['eventId'], 'creature_id': cid, 'objective_id': others[cid],
                        'at': [vr.r(v) for v in p]})
    return out


def designed_start(t, world, objectives, i, units, starts):
    """Where a designed route starts: a captured spawn of the unit, else the marker of the latest earlier
    objective (where the player found it: "Find Myyn Longweed" before "Help him escape", 8816), else the first
    anchor."""
    unit = next(((w, p) for w, p in starts if w.startswith('the captured spawn of ')
                 and int(w.split()[-1]) in units), None)
    if unit:
        return unit
    for o in reversed(objectives[:i]):
        for wid in t.markers(o):
            loc = t.location(wid)
            if loc and loc[0] == world:
                return ('the marker of objective %d (WorldLocation2 %d)' % (o, wid), loc[1])
    return starts[0] if starts else None


def designed_goal(t, world, qid, oid, start):
    if oid in WAY_OUT_ENDS:
        wid, way = WAY_OUT_ENDS[oid]
        return ('a place %.0f m before the way out inside (WorldLocation2 %d)' % (vr.h(way[-1], t.location(wid)[1]), wid),
                way[-1])
    own = [(wid, t.location(wid)) for wid in t.markers(oid)]
    own = [('a marker of objective %d (WorldLocation2 %d)' % (oid, wid), loc[1]) for wid, loc in own
           if loc and loc[0] == world and vr.h(loc[1], start) > START_RANGE]
    later = [('%s (WorldLocation2 %d)' % (what, wid), p)
             for what, wid, p, rank, _reach in sorted(vr.targets(t, world, qid, oid), key=lambda g: (g[3] != 1, g[3]))
             if rank < 3 and vr.h(p, start) > START_RANGE]
    return (own + later or [None])[0]


def designed_points(start, dest, height):
    """A point every STEP from `start` to `dest`: on the terrain `height(x, z)` when both ends stand within GROUND
    of it, else straight between their heights. None off the map."""
    hs, hd = height(start[0], start[2]), height(dest[0], dest[2])
    if hs is None or hd is None:
        return None, None
    on_ground = abs(start[1] - hs) <= GROUND and abs(dest[1] - hd) <= GROUND
    steps = max(1, int(math.ceil(vr.h(start, dest) / STEP)))
    out = []
    for i in range(steps + 1):
        f = i / steps
        x, z = start[0] + (dest[0] - start[0]) * f, start[2] + (dest[2] - start[2]) * f
        y = height(x, z) if on_ground else start[1] + (dest[1] - start[1]) * f
        if y is None:
            return None, None
        out.append((x, y, z))
    return out, on_ground


def way_out_points(start, way):
    """From `start` along the points of `way` (WAY_OUT_ENDS), a point at least every STEP, at their own heights."""
    out = [tuple(start)]
    for goal in way:
        if vr.h(out[-1], goal) < 1.0:
            continue
        leg, _on_ground = designed_points(out[-1], goal, lambda _x, _z: -math.inf)
        out += leg[1:]
    return out


def own_marker(t, world, oid):
    """The first map marker of objective `oid` in `world`, or None."""
    return next((loc[1] for loc in map(t.location, t.markers(oid)) if loc and loc[0] == world), None)


def walker(t, qid, units):
    """The unit that walks: the first whose Creature2 description names the quest, else the first."""
    return next((c for c in units if t.tagged(c, qid)), units[0])


def copies(t, qid, cid):
    """The other creatures of the walker's name whose description names the quest: the copies of an NPC for
    the steps of its story, one of which the server shows at the escort's step ("Rogum - Q9087 - Escort
    Target" 53295 beside the giver's Rogum 53147, each behind a visibility prerequisite)."""
    name = t.text((t.creatures.get(cid) or {}).get('localizedTextIdName'))
    return sorted(c for c, row in t.creatures.items()
                  if c != cid and name and t.tagged(c, qid) and t.text(row.get('localizedTextIdName')) == name)


def attacker_ids(t, qid, walker, copies_of):
    """The quest's rows that stand for none of its steps (the attackers of a protect escort, see the docstring):
    the walker and its copies, the units of every objective of the quest (a TargetGroup member, `data` or a
    `$(creature=ID)` link: where the truffles come from), and its givers."""
    named = {walker} | set(copies_of) | set(t.givers.get(qid, []))
    for oid in t.quest_objectives(qid):
        named |= set(t.units(t.objectives[oid]))

    return sorted(c for c, row in t.creatures.items()
                  if c not in named and t.tagged(c, qid) and row.get('CreationTypeEnum') == NON_PLAYER
                  and not t.is_ridden_taxi(c))


def collect_objective(t, qid, walker_id):
    """(objective, unit) of the quest's collect step the walker digs up: a VirtualCollect (32) or CollectItem
    (4) whose own units (its TargetGroup's, and its `data` as a creature for a CollectItem) are CollectableUnits
    (Creature2 CreationTypeEnum 8) and whose text names a creature of the walker's own name. None otherwise."""
    walker_name = t.text((t.creatures.get(walker_id) or {}).get('localizedTextIdName'))
    if not walker_name:
        return None, None
    named = {c for c in t.creatures
             if t.text(t.creatures[c].get('localizedTextIdName')) == walker_name}
    for oid in t.quest_objectives(qid):
        o = t.objectives[oid]
        if o['type'] not in COLLECT_TYPES or (o.get('count') or 0) < 1:
            continue
        text_names = {int(m) for k in ('localizedTextIdFull', 'localizedTextIdShort')
                      for m in CREATURE_LINK.findall(t.text(o.get(k)))}
        if not (text_names & named):
            continue
        if o['type'] == VIRTUAL_COLLECT:
            # A VirtualCollect's `data` is the virtual item, not a unit: its units are its TargetGroup's.
            units = t.members(o.get('targetGroupIdRewardPane') or 0)
        else:
            units = t.units(o)
        found = [c for c in dict.fromkeys(units) if t.is_collectable(c)]
        if found:
            return o, found[0]
    return None, None


def spread_nodes(points, fractions, skip=()):
    """The travelled point indexes at `fractions` of the route's length, never the first or last, nor one
    within SKIP_RANGE of a point `skip` already holds (sideways)."""
    if len(points) < 3:
        return []
    total = vr.length(points)
    out = []
    taken = list(skip)
    for f in fractions:
        goal = total * f
        best = None
        walked = 0.0
        for i in range(1, len(points) - 1):
            walked += vr.h(points[i - 1], points[i])
            d = abs(walked - goal)
            if any(vr.h(points[i], points[j]) < SKIP_RANGE for j in taken):
                continue
            if best is None or d < best[0]:
                best = (d, i)
        if best is not None:
            out.append(best[1])
            taken.append(best[1])
    return out


def extras(t, qid, oid, kind, cid, copies_of):
    """An escort's attackers and truffles (see the docstring), or {} for a quest that is not a protect one."""
    text = objective_text(t, t.objectives[oid])
    if kind != 'escort' or not PROTECT_TEXT.search(text):
        return {}
    out = {}
    ids = attacker_ids(t, qid, cid, copies_of)
    if ids:
        out['attackers'] = {
            'creature_ids': ids, 'group': ATTACKER_GROUP, 'nodes': [],
            # The attacker ids are derived; the group and the points they come in at are a guess.
            'provenance': 'guess',
            'basis': ('Creature2 %s, whose description names Q%d and that stands for none of the quest\'s steps '
                      '(not the walker, a copy of it, a unit an objective of the quest names, or a giver); the '
                      'group of %d and the points it comes in at are a guess (docs/design/designed-values.md, '
                      '"Escorts and tours", `escort_routes.json` `attackers`).'
                      % (', '.join(map(str, ids)), qid, ATTACKER_GROUP)),
        }
    objective, unit = collect_objective(t, qid, cid)
    if objective:
        out['truffles'] = {
            'objective_id': objective['ID'], 'creature_id': unit, 'count': objective.get('count') or 0,
            # The objective and the unit are derived; the points they are dug up at are a guess.
            'nodes': [], 'provenance': 'guess',
            'basis': ('QuestObjective %d collects %d of the units its text says %d digs up: Creature2 %d, a '
                      'CollectableUnit; the walker digs one up at each point, and the points are a guess.'
                      % (objective['ID'], objective.get('count') or 0, cid, unit)),
        }
    return out


def put_marks(record, points):
    """The travelled point indexes the record's attackers come in at and its truffles are dug up at (see the
    docstring), the truffles between the attacker groups."""
    attacker_nodes = spread_nodes(points, ATTACKER_FRACTIONS) if record.get('attackers') else []
    truffle_nodes = []
    if record.get('truffles'):
        wanted = min(record['truffles']['count'], len(TRUFFLE_FRACTIONS))
        truffle_nodes = spread_nodes(points, TRUFFLE_FRACTIONS[:wanted], skip=attacker_nodes)
    if record.get('attackers'):
        record['attackers']['nodes'] = attacker_nodes
    if record.get('truffles'):
        record['truffles']['nodes'] = truffle_nodes
    return record


def escort_record(t, world, qid, objectives, i, oid, kind, units, terrain, report):
    record = {'quest_id': qid, 'objective_id': oid, 'kind': kind, 'world_id': world,
              'creature_id': walker(t, qid, units)}
    cid = record['creature_id']
    record['copies'] = copies(t, qid, cid)
    if oid in LED_ESCORTS:
        record['lines'] = LED_ESCORTS[oid]
        record['challenge_id'] = LED_CHALLENGES[oid]
    if t.objectives[oid]['type'] == SUCCEED_CSI and (t.creatures[cid].get('spell4IdActivate00') or 0):
        record['starts_on_use'] = True
    extra = extras(t, qid, oid, kind, cid, record['copies'])
    record.update(extra)
    goals = goals_of(t, world, qid, oid, units)
    found = []
    starts = anchors(t, world, qid, objectives, i, units)
    for what, at in starts:
        found += [(c, what) for c in candidates(t, world, at, goals)]
    found.sort(key=lambda f: (round(f[0]['start'], 3), round(f[0]['end'], 3), f[0]['spline_id']))
    how = None
    if found:
        c, what = found[0]
        how = 'starts %.1f m from %s' % (c['start'], what)
        others = sorted({f[0]['spline_id'] for f in found} - {c['spline_id']})
    elif kind == 'watch' and not any(w == world and u in units for w, u, _p in t.captured):
        ends = candidates(t, world, None, goals, anywhere=True)
        ends.sort(key=lambda c: (round(c['end'], 3), c['spline_id']))
        if ends:
            c, others = ends[0], [e['spline_id'] for e in ends[1:]]
            how = ('comes from %.0f m away (the unit has no captured spawn: it comes to the player)'
                   % vr.h(c['points'][0], c['points'][-1]))
            if report:
                print('   %s ends %.1f m from %s: %s' % (c['spline_id'], c['end'], c['goal'], how))
    if report:
        print('%d/%d %s, unit %d of %s; anchors %s' % (qid, oid, kind, cid, units,
                                                       [(w, [round(v) for v in p]) for w, p in starts][:4]))
        for f, what in found[:3]:
            print('   spline %d starts %.1f m from %s, ends %.1f m from %s' % (f['spline_id'], f['start'], what,
                                                                            f['end'], f['goal']))
    speed, speed_what = MEASURED_SPEEDS.get(oid) or t.speed(cid)
    if how:
        points = c['points']
        record.update({
            'spline_ids': [c['spline_id']],
            'start': [vr.r(v) for v in points[0]],
            'destination': [vr.r(v) for v in points[-1]],
            'destination_yaw': vr.r(vr.heading(points[-2], points[-1]), 4),
            'speed': speed,
            'events': node_events(t, world, qid, oid, c['spline_id']),
            'provenance': 'derived',
            'basis': ('Spline2 %d, which nothing else uses, %s and ends %.1f m from %s, %.0f m of travel (rule '
                      '`spline`); at %s.%s' % (c['spline_id'], how, c['end'], c['goal'], vr.length(points),
                                               speed_what, ' Also matching: %s.' % ', '.join(map(str, others))
                                               if others else '')),
        })
        put_marks(record, points)
        put_scene(t, record, c['spline_id'])
        return record
    start = designed_start(t, world, objectives, i, units, starts)
    goal = designed_goal(t, world, qid, oid, start[1]) if start else None
    way_out = WAY_OUT_ENDS.get(oid)
    if start and way_out:
        points, on_ground = way_out_points(start[1], way_out[1]), False
    else:
        points, on_ground = designed_points(start[1], goal[1], terrain) if goal and terrain else (None, None)
    if report:
        print('   designed from %s to %s: %s' % (start and start[0], goal and goal[0], 'ok' if points else 'none'))
    if not points:
        record.update(provenance='guess', basis='No unused Spline2 and no designed line (%s): no route.'
                      % ('no anchor' if not start else 'no goal' if not goal else 'no terrain'))
        return record
    record.update({
        'points': [[vr.r(v, 1) for v in p] for p in points],
        'start': [vr.r(v) for v in points[0]],
        'destination': [vr.r(v) for v in points[-1]],
        'destination_yaw': vr.r(vr.heading(points[-2], points[-1]), 4),
        'speed': speed,
        'events': [],
        'provenance': 'guess',
        'basis': ('No unused Spline2 runs from the unit to where the objective goes: a designed %s from '
                  '%s to %s, %.0f m, %s (rule `designed`); at %s. A recording of the retail escort would settle it.'
                  % ('way on foot' if way_out else 'straight line', start[0], goal[0],
                     vr.length(points) if way_out else vr.h(points[0], points[-1]),
                     'on the floor of the client\'s map' if way_out else 'on the terrain' if on_ground else 'between the two ends\' heights (off the height map)',
                     speed_what)),
    })
    if way_out and own_marker(t, world, oid):
        record['marker'] = [vr.r(v) for v in own_marker(t, world, oid)]
    put_marks(record, points)
    return record


def put_scene(t, record, spline_id):
    """The scene of SCENES, each ambush and the arrival at the travelled node that has its event."""
    scene = SCENES.get(record['objective_id'])
    if not scene:
        return
    nodes = {n['eventId']: i for i, n in enumerate(vr.travelled(t.nodes[spline_id])) if n.get('eventId')}
    record['scene'] = dict(scene, ambushes=[
        dict({'node': nodes[a['event_id']]}, **a) for a in scene['ambushes']],
        arrival=dict({'node': nodes[scene['arrival']['event_id']]}, **scene['arrival']))


def protect_escort(t, qid, boarding):
    """Is an objective of quest `qid` a "protect <unit> as he/she/it ..." escort (see the docstring)?"""
    for oid in t.quest_objectives(qid):
        if escort_kind(t, t.objectives[oid], boarding) == 'escort' and \
                PROTECT_TEXT.search(objective_text(t, t.objectives[oid])):
            return True
    return False


def in_band(t, qid, boarding=()):
    """Is the quest one the generator reads for escorts: of conLevel 1 to MAX_LEVEL, or above it a protect escort
    whose quest has a "Pathing" walker row (5064 sees the docstring)."""
    level = t.quests[qid].get('conLevel') or 0
    if 1 <= level <= MAX_LEVEL:
        return True
    return level <= MAX_LEVEL_PROTECT and t.pathing(qid) != [] and protect_escort(t, qid, boarding)


def build(d, terrain_dir, report=False):
    t = Tables(d)
    worlds = {w['ID']: w for w in vr.load(d, 'World.json')}
    routes = vehicle_records()
    rides = {}
    for route in routes:
        rides.setdefault(route['quest_id'], []).append(route)
    boarding = {route['objective_id'] for route in routes}
    terrains = {}
    records = []
    for qid in sorted(t.quests):
        for route in rides.get(qid, []):
            if route.get('counts_at_end'):
                records.append(ride_record(route, route['objective_id'], 'a recording of the ride has the boarding '
                                           'objective itself done as the rider is set down'))
        if not in_band(t, qid, boarding):
            continue
        objectives = t.quest_objectives(qid)
        for i, oid in enumerate(objectives):
            o = t.objectives[oid]
            route, why = ride_of(t, rides, objectives, i, o, qid)
            if route:
                records.append(ride_record(route, oid, 'the objective comes after its boarding (%d) and %s'
                                           % (route['objective_id'], why)))
                if report:
                    print('%d/%d ride on %d: %s' % (qid, oid, route['creature_id'], why))
                continue
            kind = escort_kind(t, o, boarding)
            units = [c for c in t.units(o) if not t.is_ridden_taxi(c)] if kind else []
            if not units:
                if kind and report:
                    print('%d/%d %s: names no unit' % (qid, oid, kind))
                continue
            locs = [t.location(w) for w in t.markers(oid) + t.receivers(qid)]
            spawned = [w for w, c, _p in t.captured + t.designed if c in units]
            world = next((loc[0] for loc in locs if loc), spawned[0] if spawned else None)
            if world is None:
                records.append({'quest_id': qid, 'objective_id': oid, 'kind': kind, 'world_id': None,
                                'creature_id': walker(t, qid, units), 'provenance': 'guess',
                                'basis': 'No map marker, receiver or spawn names a world: no route.'})
                continue
            if world not in terrains:
                terrains[world] = vr.terrain_for(world, terrain_dir, worlds)
            terrain = terrains[world]
            records.append(escort_record(t, world, qid, objectives, i, oid, kind, units, terrain, report))
    return {
        '_comment': ('The escort and tour objectives of the 1-15 quests and their routes (BezgelorWorld.Escorts): '
                     'generated by tools/escort_routes/generate.py (the rules are in its docstring). `kind`: '
                     '`escort` (the unit walks, the player goes with it), `watch` (the player waits while it goes), '
                     '`ride` (done when the ride on `vehicle_creature_id` ends, vehicle_routes.json). `creature_id` '
                     'walks from `start` along `spline_ids` (a client Spline2) or `points` (designed) to '
                     '`destination` at `speed`; at each of `events` (a travelled node of the spline) the player uses '
                     'that unit. 6165, the Spatial Anomaly, is not walked: BezgelorWorld.Scripts.AnomalyChases flies it. '
                     'Designed: docs/design/designed-values.md, "Escorts and tours".'),
        'escort_routes': records,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--data')
    parser.add_argument('--terrain', default=os.environ.get('BEZGELOR_TERRAIN_DIR') or os.path.join(vr.DATA_HOME, 'terrain'))
    parser.add_argument('--out', default=OUT)
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--report', action='store_true')
    args = parser.parse_args()

    d = vr.data_dir(args.data)
    if not os.path.exists(os.path.join(d, 'Spline2.json')):
        print('no client tables in %s' % d, file=sys.stderr)
        sys.exit(2)

    text = json.dumps(build(d, args.terrain, args.report), indent=1) + '\n'
    if args.check:
        current = open(args.out, encoding='utf8').read() if os.path.exists(args.out) else ''
        if current != text:
            print('%s is stale: run tools/escort_routes/generate.py' % os.path.relpath(args.out, ROOT), file=sys.stderr)
            sys.exit(1)
        return
    if not args.report:
        with open(args.out, 'w', encoding='utf8') as f:
            f.write(text)
        print('wrote %s (%d objectives)' % (os.path.relpath(args.out, ROOT), len(json.loads(text)['escort_routes'])))


if __name__ == '__main__':
    main()
