#!/usr/bin/env python3
"""Inventory of the open-world public events and the definitions generated from the client tables.

The client's PublicEvent rows of type 0 in the levelling zones (the 115 of `tools/community/fidelity_map.py`) say what
each event's objectives are, but not how the event is driven: what starts it, where it is, which creatures are its
units. The server's engine (`BezgelorWorld.PublicEvent`) runs an event from a definition
(`BezgelorWorld.PublicEvent.Definitions`). This tool

  * classifies every event: *data-only* (a definition derived from the tables is enough), *needs a mechanic*
    (the engine lacks a generic rule; the mechanic is named), *script* (nothing in the tables says how it is
    driven), or *instanced* / *no map content* (the event belongs to a map the server cannot run it on);
  * writes `apps/bezgelor_data/priv/data/public_event_open_world.json` for the events that can run (every record
    carries `provenance` and `basis`);
  * writes the inventory page `docs/research/2026-10-14-open-world-events.md`.

    python3 -I tools/research/open_world_events.py            # rewrite both files
    python3 -I tools/research/open_world_events.py --check    # exit 1 when either is stale
    python3 -I tools/research/open_world_events.py --table    # print the classification

Reads only apps/bezgelor_data/priv/data (client tables, the retail spawn captures, quests); no network.
"""
import collections
import json
import math
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
for sub in ('ground_truth', 'community', 'provenance'):
    sys.path.insert(0, os.path.join(ROOT, 'tools', sub))

import gt_common as g  # noqa: E402
import fidelity_map as fm  # noqa: E402
import event_quests as eq  # noqa: E402
from canon import canonicalise  # noqa: E402
from scope import Ours  # noqa: E402

OUT = os.path.join(g.DATA, 'public_event_open_world.json')
DOC = os.path.join(ROOT, 'docs', 'research', '2026-10-14-open-world-events.md')
ISSUES = 'https://github.com/Bezgelor/bezgelor/issues/'

# A map a player walks is a World row of type 0. Farside, Star-Comm Basin, Crimson Badlands and Arcterra have no
# captured creature spawns yet (#309): an event there spawns everything it needs.

TYPE_NAMES = {
    0: 'KillTargetGroup', 1: 'KillEventUnit', 2: 'CollectItem', 3: 'ActivateTargetGroup',
    4: 'ActivateTargetGroupChecklist', 5: 'Script', 6: 'ParticipantsInTriggerVolume', 7: 'InteractDepot',
    8: 'KillEventObjectiveUnit', 9: 'ScriptWithoutCount', 10: 'KillOtherTeam', 11: 'ControlPointDefend',
    12: 'DefendObjectiveUnit', 13: 'TimedWin', 14: 'KillClusterTargetGroup', 15: 'KillClusterEventUnit',
    16: 'KillClusterEventObjectiveUnit', 17: 'TalkTo', 18: 'TalkToChecklist', 19: 'Turnstile', 20: 'Exterminate',
    21: 'ResourcePool', 22: 'VirtualCollect', 23: 'ContestedArea', 24: 'State', 25: 'ScriptWithoutMax',
    26: 'GatherResource', 27: 'CapturePointDefend', 28: 'VirtualItemDeposit', 30: 'CapturePoint',
    31: 'BombDeployment', 32: 'VictoryPool', 34: 'HardMode',
}
KILL_GROUP = {0, 14}
EVENT_UNITS = {1, 8, 15, 16, 20}
ACT_GROUP = {3, 4}
TALK_GROUP = {17, 18}
SCRIPT = {5, 9, 25}
FLAG_INITIAL, FLAG_COMPLETES, FLAG_NOT_REQUIRED = 0x01, 0x10, 0x04
CATEGORIES = {0: 'main', 1: 'optional', 2: 'player_path', 3: 'challenge'}

# Designed numbers (docs/design/designed-values.md, "Public events"): how an event the tables leave without a
# size is sized.
DEFAULT_RADIUS = 100.0
SPAWN_RING = 14.0          # units the event spawns stand on a ring this wide round the anchor
EXTERMINATE_COUNT = 6      # an Exterminate objective with no count: the event spawns this many
COOLDOWN_MS = 300_000      # a proximity event can start again after five minutes
# The wards of the Lightspire rest for half an hour after a run (their sisters 702 and 703 are written by hand in
# public_event_definitions.json), and five minutes after one in which nobody did anything.
WARDS = (699, 700, 701, 704)
WARD_COOLDOWN_MS = 1_800_000
MAX_SPAWN = 40
# Units a quest needs while an event's last countdown runs. "Defense of the Lightspire" (9792) seals a Dimensional Rift
# at the Ward of the Archon (68422) and the Ward of the Watcher (68429), whose Creature2 visibility prerequisites (36238,
# 36268) are the countdown "The ward has been defended" being active: the event spawns each with that objective, 3 m from
# its WorldLocation2, where the event's own rift (68231, 68244) stands: the server sends a player both, as it does not
# judge a visibility prerequisite that names an event. Objective -> (the unit, why).
QUEST_UNITS = {
    4511: (68422, 'the rift that quest 9792 seals (objective 18763), shown while objective 4511 is active (prerequisite 36238)'),
    4512: (68429, 'the rift that quest 9792 seals (objective 18768), shown while objective 4512 is active (prerequisite 36268)'),
}
REGION = 2500.0            # how far from an event we look for a creature kind the tables name but do not place in its area

# Kill objectives whose units the tables name, but not by an id the rules below can follow: {objective: (the unit, the
# creature it comes with, how many stand at each of those, how far from it, why)}. The word rule took the camp on the
# hill above the refuge (110 m and more from the event; the client describes it "Upper Tempest") and the drills
# themselves, props nobody can attack, for the units of 52, so the event could not end.
UNITS_AT = {
    52: (19286, 37395, 2, 3.0,
         'Creature2 19286 (Groundswell Surgeshot), described "Dynamic Event Creature -Groundswell Fodder", the words of '
         'the objective text, in one TargetGroup (1921) with the captain of objective 53, and recorded in the event by '
         'Jabbithole under its name'),
}

# Events that spawn enemies in a place where players talk and trade: every unit they spawn stands at least
# SERVICE_DISTANCE from each quest giver, vendor, flight master and bind point there (`Ctx.services`, `clear_place`), and
# is not `aggro`, which would set it on the nearest player of the zone as it appears, however far. It notices whoever
# comes near by itself, as every creature does (12 m, `Zone.CreatureCombat`).
CLEAR_OF_SERVICES = {43}
SERVICE_DISTANCE = 20.0

ZONE_ORDER = [z[0] for z in fm.ZONES]

# The `enhancement` issue of each zone's events that wait for a script (made with --issues), and the client test.
ZONE_ISSUES = {'Algoroc': 367, 'Arcterra': 368, 'Auroria': 369, 'Celestion': 370, 'Ellevar': 371, 'Farside': 372,
               'Galeras': 373, 'Grimvault': 374, 'Illium': 375, 'Malgrave': 376, 'Star-Comm Basin': 377, 'Thayd': 378,
               'Whitevale': 379, 'outside the zone tree': 380}
CLIENT_TEST_ISSUE = 381

# Script objectives that are a chain of two units: one is picked up and used on the other. {objective: the unit that is
# picked up, the unit it is used on (its use counts, every time), the WorldLocation2 rows each stands at, how long after
# it was taken the first comes back, why}. The spell of the first puts an aura on the player, the first is offered only
# without it, the second only with it, and the spell of the second takes it off (Creature2 `prerequisiteIdActivateSpell00`,
# Spell4 40054, 40055, 40056 for 681).
CARRIED = {
    681: {'pick_up': 31859, 'pick_up_at': [29879, 29880, 29881, 31509, 29882, 29883, 29884], 'back_ms': 30_000,
          'use_on': 36971, 'use_on_at': [24053, 24055, 24054],
          'why': 'the client describes the aura of Creature2 31859 (Primal Water Core) with "You are carrying a Primal '
                 'Water Core, use it to boost the Dominion Artillery!", and Creature2 36971 (Dominion Artillery) is the '
                 'unit that takes it'},
}


def dist(a, b):
    return math.sqrt(sum((x - y) ** 2 for x, y in zip(a, b)))


def r1(x):
    return round(float(x), 1)


class Ctx:
    """The tables, loaded once."""

    def __init__(self):
        self.ours = Ours()
        o = self.ours
        self.zone = fm.zone_resolver(o, set(ZONE_ORDER))
        self.wls = {w['ID']: w for w in g.jload('world_locations.json')['worldlocation2']}
        self.worlds = {w['ID']: w for w in g.jload('World.json')['world']}
        self.pes = {p['ID']: p for p in g.jload('public_events.json')['publicevent']}
        self.objs = collections.defaultdict(list)
        for ob in g.jload('public_event_objectives.json')['publiceventobjective']:
            self.objs[ob['publicEventId']].append(ob)
        for lst in self.objs.values():
            lst.sort(key=lambda ob: (ob.get('displayOrder', 0), ob['ID']))
        self.tgs = {t['ID']: t for t in g.jload('TargetGroup.json')['targetgroup']}
        self.depots = {d['ID']: d for d in g.jload('public_event_depots.json')['publiceventdepot']}
        self.quest_objectives = {q['ID']: q for q in g.jload('quest_objectives.json')['questobjective']}
        self.spawn_cells = collections.defaultdict(lambda: collections.defaultdict(list))  # world -> cell -> [(cid, pos)]
        self.spawn_by_cid = collections.defaultdict(lambda: collections.defaultdict(list))  # world -> cid -> [pos]
        for zs in g.jload('creature_spawns.json')['zone_spawns']:
            for sp in zs['creature_spawns']:
                p = tuple(sp['position'])
                self.spawn_cells[zs['world_id']][(int(p[0] // 100), int(p[2] // 100))].append((sp['creature_id'], p))
                self.spawn_by_cid[zs['world_id']][sp['creature_id']].append(p)
        self.spawned_worlds = {w for w, lst in self.spawn_by_cid.items() if any(len(v) for v in lst.values())}
        self.names = collections.defaultdict(list)  # lower-case creature name -> ids
        for cid, c in o.creatures.items():
            n = o.text(c['name_text_id'])
            if n:
                self.names[n.lower()].append(cid)
        self.world_zones = fm.world_zone_map(self.zone, set(ZONE_ORDER))
        self.wls_by_zone = collections.defaultdict(list)
        for w in self.wls.values():
            if w.get('worldZoneId'):
                self.wls_by_zone[w['worldZoneId']].append(w)
        # The creatures Jabbithole recorded taking part in each event (tools/ground_truth/jabbithole_event_units.py).
        ref = os.path.join(g.DATA, 'public_event_units_reference.json')
        self.event_units = ({int(k): v['creatures'] for k, v in json.load(open(ref))['events'].items()}
                            if os.path.exists(ref) else {})
        self.service_ids = self._service_ids()
        self.quests_by_event = self._quests_by_event()
        self.run_before = self._run_before()

    def _quests_by_event(self):
        out = collections.defaultdict(list)
        for q in self.ours.quests.values():
            for k in ('objective0', 'objective01', 'objective02', 'objective03', 'objective04', 'objective05'):
                ob = self.quest_objectives.get(q.get(k))
                if ob and ob['type'] == 25 and q['ID'] not in [x['ID'] for x in out[ob['data']]]:
                    out[ob['data']].append(q)
        return out

    def _service_ids(self):
        """The creatures a player talks to or trades with: quests given or received, a flight, a bind point, a stock."""
        ids = {v['creature_id'] for v in g.jload('vendor_stock.json')['vendor_stock']}
        for part in range(1, 5):
            for c in next(v for v in g.jload('creatures_part%d.json' % part).values() if isinstance(v, list)):
                if c.get('taxiNodeId') or c.get('bindPointId') or any(
                        c.get('%s%02d' % (k, i)) for k in ('questIdGiven', 'questIdReceive') for i in range(25)):
                    ids.add(c['ID'])
        return ids

    def services(self, world, pos, radius):
        return [p for cid, p in self.near(world, pos, radius) if cid in self.service_ids]

    def _run_before(self):
        """Event ids the server ran before this tool: the hand-written file only."""
        return {e['id'] for e in g.jload('public_event_definitions.json')['events']}

    def text(self, tid):
        return self.ours.text(tid) if tid else ''

    def cname(self, cid):
        return self.ours.creature_name(cid) or '?'

    def near(self, world, pos, radius):
        """Captured spawns of `world` within `radius` of `pos`: [(creature_id, position)]."""
        cx, cz = int(pos[0] // 100), int(pos[2] // 100)
        k = int(radius // 100) + 1
        out = []
        for dx in range(-k, k + 1):
            for dz in range(-k, k + 1):
                for cid, p in self.spawn_cells[world].get((cx + dx, cz + dz), ()):
                    if dist(p, pos) <= radius:
                        out.append((cid, p))
        return out

    def members(self, gid, seen=()):
        """Creature ids of a TargetGroup (CreatureIdGroup 1 and 9; groups of groups 10 and 11)."""
        t = self.tgs.get(gid)
        if not t or gid in seen:
            return set()
        ms = [t.get('data%d' % i, 0) for i in range(7)]
        ms = [m for m in ms if m]
        if t['type'] in (1, 9):
            return set(ms)
        if t['type'] in (10, 11):
            r = set()
            for m in ms:
                r |= self.members(m, seen + (gid,))
            return r
        return set()


def wl_pos(ctx, wid):
    w = ctx.wls.get(wid)
    return (w['position0'], w['position1'], w['position2']) if w else None


def objective_rows(ctx, ev_id):
    rows = []
    for ob in ctx.objs[ev_id]:
        t = ob.get('publicEventObjectiveTypeEnum', 0)
        flags = ob.get('publicEventObjectiveFlags', 0)
        rows.append({
            'id': ob['ID'], 'type': t, 'tname': TYPE_NAMES.get(t, str(t)), 'flags': flags,
            'category': CATEGORIES.get(ob.get('publicEventObjectiveCategoryEnum', 0), 'main'),
            'count': ob.get('count', 0), 'oid': ob.get('objectId', 0), 'wl': ob.get('worldLocation2Id', 0),
            'fail_ms': ob.get('failureTimeMs', 0),
            'text': ctx.text(ob.get('localizedTextId')) or ctx.text(ob.get('localizedTextIdShort')),
            'initial': bool(flags & FLAG_INITIAL), 'completes': bool(flags & FLAG_COMPLETES),
            'not_required': bool(flags & FLAG_NOT_REQUIRED),
        })
    return rows


CREATURE_REF = re.compile(r'creature=(\d+)')


def text_creatures(ctx, text):
    ids = [int(x) for x in CREATURE_REF.findall(text or '')]
    return [i for i in ids if i in ctx.ours.creatures]


# Words of Creature2 names that are props, captives and remains, not units a player fights or defends.
PROP_WORDS = {'cage', 'bag', 'prisoner', 'corpse', 'dead', 'wreck', 'wreckage', 'crate', 'chest', 'cache', 'console',
              'panel', 'terminal', 'door', 'gate', 'switch', 'banner', 'trap', 'beacon', 'generator', 'barrel', 'box',
              'sign', 'bench', 'planks', 'rock', 'light', 'lamp', 'bed', 'tent', 'cart', 'wagon', 'crystal', 'node',
              'marker', 'portal', 'teleporter', 'statue', 'grave', 'remains', 'debris', 'pile', 'cocoon', 'egg'}


PLACE_WORDS = {'at', 'in', 'near', 'guarding', 'around', 'inside', 'outside', 'beneath', 'within', 'throughout', 'into',
               'across', 'through', 'towards', 'toward', 'behind', 'above', 'below', 'under', 'over'}


def is_unit_name(name):
    words = set(re.findall(r"[a-z']+", (name or '').lower()))
    return bool(words) and not (words & PROP_WORDS) and (name or '').lower() not in ('invisible unit', 'target dummy')


def name_candidates(ctx, text):
    """[(position in the text, words, phrase, ids)] for the Creature2 names that are word-aligned phrases of the
    objective text (plural s dropped), unit names only, earliest first and longest first at a position.

    Only phrases of two or more words, or a single capitalised word (not the first of the text) that names exactly
    one creature: "damage" or "Moodie" would match unrelated creatures."""
    clean = re.sub(r'\$[a-z]*\([^)]*\)', ' ', text or '')
    words = re.findall(r"[A-Za-z'\-]+", clean)
    out = {}
    for n in (4, 3, 2, 1):
        for i in range(len(words) - n + 1):
            phrase = words[i:i + n]
            before = [w.lower() for w in words[max(0, i - 2):i]]
            if (before[-1:] and before[-1] in PLACE_WORDS) or (len(before) == 2 and before[1] in ("the", "a", "an") and before[0] in PLACE_WORDS):
                continue  # "at the Ward of the Maker": a place, not a unit
            for variant in {' '.join(phrase).lower(), ' '.join(phrase[:-1] + [phrase[-1].rstrip('s')]).lower()}:
                ids = [c for c in ctx.names.get(variant, ()) if is_unit_name(variant)]
                if not ids or len(variant) < 5:
                    continue
                if n == 1 and not (len(ids) == 1 and phrase[0][0].isupper() and i > 0):
                    continue
                out.setdefault(variant, (i, -n, variant, ids))
    return [(i, -neg_n, variant, ids) for i, neg_n, variant, ids in sorted(out.values())]


class Event:
    pass


def analyse(ctx, pe, zone_name):
    """Everything the classification needs about one event row."""
    ev = Event()
    ev.id, ev.pe, ev.zone = pe['ID'], pe, zone_name
    ev.world = pe['worldId']
    ev.name = ctx.text(pe['localizedTextIdName']) or 'Event %d' % ev.id
    ev.map = ctx.worlds.get(ev.world, {}).get('assetPath', '?')
    ev.objectives = objective_rows(ctx, ev.id)
    ev.quests = ctx.quests_by_event.get(ev.id, [])
    ev.level = min([q.get('conLevel') or 0 for q in ev.quests if q.get('conLevel')] + ([pe['minPlayerLevel']] if pe.get('minPlayerLevel') else []) or [0])
    ev.run_before = ev.id in ctx.run_before
    ev.notes = []
    ev.blockers = []   # (kind, text): kind 'script' | 'mechanic:<name>' | 'unknown'
    ev.definition = None
    ev.zone_start = None
    return ev


def find_anchor(ctx, ev):
    """(position, radius, source) of the event's area, or None."""
    world = ev.world
    wl = ctx.wls.get(ev.pe.get('worldLocation2Id'))
    if wl and wl['worldId'] == world:
        pos = (wl['position0'], wl['position1'], wl['position2'])
        radius = max(wl['radius'] * 2, DEFAULT_RADIUS)
        return pos, radius, 'the event\'s WorldLocation2 %d' % wl['ID'], wl['ID']
    # the objectives' WorldLocation2: the first of the main/initial ones, every other within 300 widens the area
    cands = []
    for o in ev.objectives:
        w = ctx.wls.get(o['wl'])
        if w and w['worldId'] == world:
            cands.append((o, w))
    if cands:
        cands.sort(key=lambda c: (not c[0]['initial'], c[0]['category'] != 'main'))
        o0, w0 = cands[0]
        pos = (w0['position0'], w0['position1'], w0['position2'])
        radius = max(w0['radius'] * 2, DEFAULT_RADIUS)
        for o, w in cands[1:]:
            d = dist(pos, (w['position0'], w['position1'], w['position2']))
            if d <= 300:
                radius = max(radius, d + max(w['radius'], 20))
        return pos, min(radius, 300.0), 'objective %d\'s WorldLocation2 %d' % (o0['id'], w0['ID']), w0['ID']
    # the WorldLocation2 rows of the event's WorldZone (a cave or a lab the event is named after): a small zone's markers
    # lie together, and the event starts when a player enters the zone
    wz = ev.pe.get('worldZoneId') or 0
    zone_wls = [w for w in ctx.wls_by_zone.get(wz, ()) if w['worldId'] == world]
    if zone_wls and len(zone_wls) <= 12:
        cx = sum(w['position0'] for w in zone_wls) / len(zone_wls)
        cy = sum(w['position1'] for w in zone_wls) / len(zone_wls)
        cz = sum(w['position2'] for w in zone_wls) / len(zone_wls)
        spread = max(dist((w['position0'], w['position1'], w['position2']), (cx, cy, cz)) for w in zone_wls)
        if spread <= 100:
            ev.zone_start = wz
            return (cx, cy, cz), max(DEFAULT_RADIUS, spread + 40), 'the %d WorldLocation2 rows of WorldZone %d (%s)' % (
                len(zone_wls), wz, ctx.ours.text(ctx.ours.zones[wz]['name_text_id']) if wz in ctx.ours.zones else '?'), None
    # the static spawns of an objective's target group, when they lie together
    for o in ev.objectives:
        if o['oid'] and o['type'] in KILL_GROUP | ACT_GROUP | TALK_GROUP:
            ps = [p for cid in ctx.members(o['oid']) for p in ctx.spawn_by_cid[world].get(cid, ())]
            if ps:
                cx = sum(p[0] for p in ps) / len(ps)
                cy = sum(p[1] for p in ps) / len(ps)
                cz = sum(p[2] for p in ps) / len(ps)
                spread = max(dist(p, (cx, cy, cz)) for p in ps)
                if spread <= 250:
                    return (cx, cy, cz), max(DEFAULT_RADIUS, spread + 20), 'the centre of objective %d\'s %d static spawns' % (o['id'], len(ps)), None
    return None


# What a Script objective's text asks the player to do (its first word). The tables do not say how the retail script
# progressed it; a verb and a TargetGroup in `objectId`, or a WorldLocation2 for a place, are enough to drive it with
# the engine's own rules (the definition's `credit` and `enter`). Designed, labelled in the basis.
KILL_VERBS = {'eliminate', 'kill', 'destroy', 'defeat', 'slay', 'wipe', 'exterminate', 'neutralize', 'clear', 'stop',
              'take', 'crush', 'smash', 'burn', 'blast', 'shoot', 'dismantle', 'defend'}
ACT_VERBS = {'activate', 'use', 'deploy', 'arm', 'hack', 'open', 'disable', 'repair', 'ignite', 'release', 'free',
             'charge', 'power', 'plant', 'place', 'light', 'seal', 'close', 'rescue', 'awaken', 'collect', 'pick',
             'return', 'deposit', 'deliver', 'bring', 'touch', 'catch', 'kick', 'obtain', 'gather', 'summon', 'break',
             'disarm', 'destroy', 'defuse'}
TALK_VERBS = {'speak', 'talk', 'report', 'meet', 'ask'}
ENTER_VERBS = {'listen', 'enter', 'go', 'reach', 'investigate', 'explore', 'observe', 'examine', 'search', 'follow',
               'return', 'escape', 'hide', 'find', 'gather', 'assemble', 'wait', 'watch', 'survive'}


FAILURE_TEXT = re.compile(r'has failed|will restart|event failed', re.I)


def first_verb(text):
    words = re.findall(r"[A-Za-z]+", re.sub(r'\([^)]*\)', ' ', text or ''))
    return words[0].lower() if words else ''


def in_area(ctx, world, cid, pos, radius):
    return [p for p in ctx.spawn_by_cid[world].get(cid, ()) if dist(p, pos) <= radius * 2]


def clear_place(services, pos, spec):
    """`spec` where every unit of it is SERVICE_DISTANCE and more from the places `services`: at its own place, else at
    the nearest one round it (steps of 1 m, 16 directions; of those as near, the one with the most room)."""
    ox, oy, oz = spec.get('offset') or (0.0, 0.0, 0.0)
    n, ring = spec['count'], spec['radius']
    for step in range(0, 60):
        best = None
        for turn in range(16 if step else 1):
            x = r1(ox + step * math.cos(turn * math.pi / 8))
            z = r1(oz + step * math.sin(turn * math.pi / 8))
            units = [(pos[0] + x + ring * math.cos(2 * math.pi * i / n), pos[2] + z + ring * math.sin(2 * math.pi * i / n))
                     for i in range(n)]
            room = min((math.hypot(u[0] - p[0], u[1] - p[2]) for u in units for p in services), default=SERVICE_DISTANCE)
            if room >= SERVICE_DISTANCE and (best is None or room > best[0]):
                best = (room, x, z)
        if best:
            return dict(spec, offset=[best[1], r1(oy), best[2]]) if step else spec
    raise SystemExit('no place %d m from every quest giver and vendor for %r' % (SERVICE_DISTANCE, spec))


def named_elsewhere(ctx, ev, o):
    """Creature ids the texts of the event's other objectives name (a Creature2 reference or a creature's name)."""
    ids = set()
    for other in objective_rows(ctx, ev.id):
        if other['id'] == o['id']:
            continue
        ids.update(text_creatures(ctx, other['text']))
        for _i, _n, _variant, allids in name_candidates(ctx, other['text']):
            ids.update(allids)
    return ids


def resolve_creatures(ctx, ev, o, pos, radius, use_group=True, want=None, group_first=False):
    """Creature ids an objective is about: the text's creature references, a name of two or more words, the
    objective's TargetGroup, a word of the text found on the creatures of the area. (ids, why). `want` 'activate'
    keeps only creatures with an activate spell (a barrier or a banner that is only named is not what is used)."""
    text = o['text']
    if o['type'] == 12:
        # "Protect the Citizens from Ravenous Mordesh": the units to defend come before the "from"
        text = re.split(r'\bfrom\b', text or '', maxsplit=1, flags=re.I)[0]

    def usable(ids):
        if want == 'activate':
            ids = [c for c in ids if any(ctx.ours.creatures[c].get('spells', ()))]
        return ids

    if group_first and o['oid']:
        # (a Script objective's objectId is a hint for the script or the UI; where it is a TargetGroup it says what the step is about)
        ms = usable(sorted(ctx.members(o['oid'])))
        if ms:
            near = [c for c in ms if pos and in_area(ctx, ev.world, c, pos, radius)]
            return (near or ms), 'target group %d (%d creatures)' % (o['oid'], len(ms))
    ids = usable(text_creatures(ctx, text))
    if ids:
        return ids, 'the objective text names Creature2 %s' % ', '.join(map(str, ids))
    if pos:
        for _i, _n, variant, allids in name_candidates(ctx, text):
            allids = usable(allids)
            near = [c for c in allids if in_area(ctx, ev.world, c, pos, radius)]
            if near:
                return near[:1], 'the name "%s" matches Creature2 %d, captured in the area' % (variant, near[0])
            if allids and len(allids) <= 3:
                return allids[:1], 'the name "%s" matches Creature2 %d' % (variant, allids[0])
    if use_group and o['oid']:
        ms = usable(sorted(ctx.members(o['oid'])))
        if ms:
            near = [c for c in ms if pos and in_area(ctx, ev.world, c, pos, radius)]
            return (near or ms), 'target group %d (%d creatures)' % (o['oid'], len(ms))
    if pos:
        ids, tok = area_token(ctx, ev, text, pos, radius)
        ids = usable(ids)
        found = (ids, 'the word "%s" of the text names %d captured creature kinds in the area (%s)' % (
            tok, len(ids), ', '.join(sorted({ctx.cname(c) for c in ids})[:3]))) if ids else None
        if found and '(the nearest' not in tok:
            return found
        # Before the nearest creature of a word of the text, captured far from the event: the units Jabbithole's
        # players recorded in this event, those captured in the area first. A creature another objective of the
        # event names (its boss) is that objective's, not one of these units.
        if o['type'] in EVENT_UNITS:
            rec = [c for c in usable(ctx.event_units.get(ev.id, ()))
                   if c in ctx.ours.creatures and is_unit_name(ctx.cname(c)) and c not in named_elsewhere(ctx, ev, o)]
            # When a word of the text names some of the recorded kinds (their name or description), only those:
            # the Hidden Mines of Algoroc record each other's units, and "Exterminate Skeech" is not a skug. When it
            # names none and every recorded kind was also recorded in another event, the record is that mix, not
            # this event's own: the creature of the text's word found above is kept.
            toks = text_tokens(text)
            named = [c for c in rec if toks & creature_words(ctx, c)]
            shared = all(any(c in units for e, units in ctx.event_units.items() if e != ev.id) for c in rec)
            if named:
                rec = named
            elif found and shared:
                return found
            near = [c for c in rec if in_area(ctx, ev.world, c, pos, radius)]
            if near or rec:
                # The weakest kind first (Creature2Difficulty), then the most captured in the world: the event spawns
                # its first kind when none stands in the area, and a camp's boss is not its rank and file.
                ids = sorted(near or rec, key=lambda c: (ctx.ours.creatures[c].get('difficulty_id') or 0,
                                                         -len(ctx.spawn_by_cid[ev.world].get(c, ())), c))
                return ids, 'Jabbithole recorded %d creature kinds in the event (%s)%s' % (
                    len(rec), ', '.join(sorted({ctx.cname(c) for c in ids})[:3]),
                    ', %d captured in the area' % len(near) if near else '')
        if found:
            return found
    return [], ''


STOP = {'kill', 'slay', 'destroy', 'eliminate', 'defeat', 'wipe', 'clear', 'defend', 'protect', 'survive', 'strange',
        'invading', 'escaped', 'within', 'vicinity', 'around', 'inside', 'their', 'these', 'those', 'other', 'before',
        'after', 'while', 'until', 'enemies', 'creatures', 'forces', 'troops', 'exterminate', 'stop', 'attack',
        'ancient', 'large', 'giant', 'every', 'remaining', 'nearby', 'using', 'from', 'with', 'into', 'that', 'this'}


def text_tokens(text):
    """The distinctive words of an objective text (five letters or more, not STOP), plural s dropped."""
    clean = re.sub(r'\$[a-z]*\([^)]*\)', ' ', text or '')
    return {w[:-1] if w.endswith('s') else w for w in (x.lower() for x in re.findall(r"[A-Za-z']+", clean))
            if len(w) >= 5 and w not in STOP}


def creature_words(ctx, cid):
    """The words of a creature's name and of its Creature2 description, plural s dropped."""
    c = ctx.ours.creatures.get(cid) or {}
    words = re.findall(r"[a-z']+", ('%s %s' % (ctx.cname(cid), c.get('description') or '')).lower())
    return {w[:-1] if w.endswith('s') else w for w in words}


def area_token(ctx, ev, text, pos, radius):
    """Captured creatures of the area whose name has a distinctive word of the objective text: (ids, word)."""
    clean = re.sub(r'\$[a-z]*\([^)]*\)', ' ', text or '')
    toks = []
    for w in re.findall(r"[A-Za-z']+", clean):
        w = w.lower()
        if len(w) >= 5 and w not in STOP:
            toks.append(w[:-1] if w.endswith('s') else w)
    near = collections.Counter(cid for cid, _p in ctx.near(ev.world, pos, radius * 2) if is_unit_name(ctx.cname(cid)))
    for tok in toks:
        hit = []
        for cid in near:
            words = set(re.findall(r"[a-z']+", ctx.cname(cid).lower()))
            if tok in words or tok + 's' in words:
                hit.append(cid)
        if hit:
            return sorted(hit), tok
    # nothing in the area: the creature of that kind captured nearest to it (a hidden cave's dwellers are not captured
    # in the cave, but the same kind lives in the zone)
    region = collections.defaultdict(list)
    for cid, p in ((c, q) for c, q in ctx.near(ev.world, pos, REGION) if is_unit_name(ctx.cname(c))):
        region[cid].append(dist(p, pos))
    for tok in toks:
        hit = []
        for cid, ds in region.items():
            words = set(re.findall(r"[a-z']+", ctx.cname(cid).lower()))
            if tok in words or tok + 's' in words:
                hit.append((min(ds), -len(ds), cid))
        if hit:
            return [min(hit)[2]], tok + ' (the nearest in %d m)' % int(min(hit)[0])
    return [], ''


def plan_event(ctx, ev):
    """Decide how the event runs. Fills ev.klass, ev.reason and ev.definition (when it can run)."""
    ev.anchor = None
    ev.definition = None
    ev.mechanics = []
    if ctx.worlds.get(ev.world, {}).get('type') != 0:
        ev.klass, ev.reason = 'instanced', 'the event belongs to the map %s (world %d), not to a map a player walks' % (ev.map.replace('Map\\', ''), ev.world)
        return
    anchor = find_anchor(ctx, ev)
    ev.anchor = anchor
    objs = ev.objectives
    if not objs:
        ev.klass, ev.reason = 'script', 'the event has no objectives in the table'
        return

    # An objective must succeed for the event to end when it is a Main one without the NotRequired flag (the engine
    # ends an event on a completes-flag objective, or when every such objective succeeded). We drive every one of
    # them, not only the completes objective: skipping a step the retail event had would make a shorter event.
    # (the failure branch of a chain, "The event has failed, but will restart momentarily", is not a step towards success)
    required = [o for o in objs if o['category'] == 'main' and not o['not_required'] and not FAILURE_TEXT.search(o['text'] or '')]
    relevant = {o['id'] for o in required} | {o['id'] for o in objs if o['initial']}
    plans, spawns, units, credit, enter, counts, each_use = {}, {}, [], {}, [], {}, []
    spawned_for = {}
    blockers = []
    pos, radius = (anchor[0], anchor[1]) if anchor else (None, DEFAULT_RADIUS)

    def spec(cid, count, ring=SPAWN_RING, aggro=True, offset=None):
        s = {'creature_id': cid, 'count': max(1, min(count, MAX_SPAWN)), 'radius': ring if count > 1 else 0, 'aggro': aggro}
        if offset:
            s['offset'] = [r1(offset[0]), r1(offset[1]), r1(offset[2])]
        return s

    def offset_of(wid):
        # (a step's units stand at its WorldLocation2 also where that lies outside the event's area: The Iceblood
        # Coven, 858, starts at its first boss and ends 569 units away)
        p = wl_pos(ctx, wid) if wid else None
        if p and pos:
            return (p[0] - pos[0], p[1] - pos[1], p[2] - pos[2])
        return None

    def supply(o, ids, why, need, aggro):
        """Make sure `need` of the creatures `ids` are in the area: static ones count, the event spawns the rest.
        Returns the status text."""
        static = {c: len(in_area(ctx, ev.world, c, pos, radius)) for c in ids}
        have = sum(static.values())
        txt = '%s; %d captured in the area' % (why, have)
        if have < need and o not in required:
            txt += ' (not needed for success: the event spawns nothing for it)'
        elif have < need:
            cid = max(ids, key=lambda c: (static[c], -c)) if have else ids[0]
            extra = need - have
            key = (cid, 'start' if o['initial'] else o['id'])
            if key in spawned_for and o['type'] not in EVENT_UNITS:
                # (two objectives active together for one kind of unit, e.g. one per team: they share the units. Not a
                # KillEventObjectiveUnit and its like, which counts only the unit spawned for it: the Ward of the
                # Maker, 701, has a womb on each of its four markers)
                txt += ', shares the %d Creature2 %d units of objective %d' % (min(extra, MAX_SPAWN), cid, spawned_for[key])
            elif not have and aggro and len(ids) == need > 1:
                # (as many named kinds as the step wants: one of each, Zura and Dura of the Iceblood Coven)
                # on the places of the ring that `need` of one kind would have
                x, y, z = offset_of(o['wl']) or (0.0, 0.0, 0.0)
                for i, c in enumerate(ids):
                    a = 2 * math.pi * i / need
                    place = (x + SPAWN_RING * math.cos(a), y, z + SPAWN_RING * math.sin(a))
                    spawns.setdefault(o['id'], []).append(spec(c, 1, offset=place, aggro=aggro))
                txt += ', the event spawns one of each (Creature2 %s)' % ', '.join('%d, %s' % (c, ctx.cname(c)) for c in ids)
            else:
                spawned_for.setdefault(key, o['id'])
                spawns.setdefault(o['id'], []).append(spec(cid, extra, offset=offset_of(o['wl']), aggro=aggro))
                txt += ', the event spawns %d more (Creature2 %d, %s)' % (min(extra, MAX_SPAWN), cid, ctx.cname(cid))
        return txt

    for o in objs:
        t = o['type']
        verb = first_verb(o['text'])
        status = ('script', '%s: nothing in the tables says how it progresses' % o['tname'])
        if o['id'] not in relevant:
            plans[o['id']] = ('skip', 'not active at the start and not needed for success')
            continue
        if t in KILL_GROUP | ACT_GROUP | TALK_GROUP:
            ms = sorted(ctx.members(o['oid'])) if o['oid'] else []
            if not ms or not pos:
                status = ('script', '%s names no usable target group' % o['tname'])
            else:
                need = max(1, o['count'])
                if t in ACT_GROUP | TALK_GROUP:
                    need = min(need, 12)
                status = ('ok', supply(o, ms, 'target group %d' % o['oid'], need, t in KILL_GROUP))
        elif o['id'] in UNITS_AT and pos:
            cid, host, each, ring, why = UNITS_AT[o['id']]
            places = [p for c, p in ctx.near(ev.world, pos, radius) if c == host]
            spawns[o['id']] = [spec(cid, each, ring=ring, offset=(p[0] - pos[0], p[1] - pos[1], p[2] - pos[2])) for p in places]
            status = ('ok', '%s; the event spawns %d at each of the %d captured Creature2 %d (%s)' % (
                why, each, len(places), host, ctx.cname(host)))
        elif t in EVENT_UNITS or t == 12:
            ids, why = resolve_creatures(ctx, ev, o, pos, radius, use_group=(t != 12))
            if ids and pos:
                static = [c for c in ids if in_area(ctx, ev.world, c, pos, radius)]
                if static and t in EVENT_UNITS:
                    units.append({'objective': o['id'], 'creature_ids': static})
                    status = ('ok', '%s; %d captured in the area are its units' % (why, len(static)))
                else:
                    n = o['count'] or (3 if t == 12 else EXTERMINATE_COUNT)
                    status = ('ok', supply(o, ids, why, n, t != 12))
            else:
                status = ('script', '%s names no creature (no Creature2 id in its text, no name match, no group)' % o['tname'])
        elif t == 13:
            if o['fail_ms']:
                status = ('ok', 'timer %d s' % (o['fail_ms'] // 1000))
            else:
                status = ('script', 'TimedWin without a time')
        elif t == 6:
            status = ('ok', 'presence in WorldLocation2 %d' % o['wl']) if o['wl'] else ('script', 'ParticipantsInTriggerVolume without an area')
        elif t == 7:
            dep = ctx.depots.get(o['oid'])
            cid = dep.get('creature2Id') if dep else 0
            if cid and pos:
                status = ('ok', supply(o, [cid], 'depot %d' % o['oid'], 1, False))
            else:
                status = ('mechanic:depot', 'InteractDepot names no depot creature')
        elif o['id'] in CARRIED and pos:
            carried = CARRIED[o['id']]
            places = []
            for wid in carried['use_on_at']:
                w = ctx.wls[wid]
                gun = spec(carried['use_on'], 1, aggro=False, offset=[w['position%d' % i] - pos[i] for i in range(3)])
                gun['yaw'] = round(2 * math.atan2(w['facing1'], w['facing3']), 3)
                gun['invulnerable'] = True  # (it is hostile to one side, and none would come back for the event)
                places.append(gun)
            for wid in carried['pick_up_at']:
                w = ctx.wls[wid]
                core = spec(carried['pick_up'], 1, aggro=False, offset=[w['position%d' % i] - pos[i] for i in range(3)])
                core['respawn_ms'] = carried['back_ms']
                places.append(core)
            spawns[o['id']] = places
            credit[o['id']] = {'activate': [carried['use_on']]}
            each_use.append(o['id'])
            status = ('ok', 'script objective credited by every use of Creature2 %d: %s; the event spawns it at '
                            'WorldLocation2 %s and Creature2 %d at %s' % (
                                carried['use_on'], carried['why'], ', '.join(map(str, carried['use_on_at'])),
                                carried['pick_up'], ', '.join(map(str, carried['pick_up_at']))))
        elif t in SCRIPT:
            want = 'activate' if verb in ACT_VERBS - KILL_VERBS else None
            ids, why = resolve_creatures(ctx, ev, o, pos, radius, want=want, group_first=True) if pos and (o['oid'] or verb in KILL_VERBS | ACT_VERBS | TALK_VERBS) else ([], '')
            if o not in required and why.startswith('the word'):
                ids = []  # (an optional step is driven only when the tables name its creature, not by a guessed word)
            n = max(1, o['count'])
            takes_credit = (ids and pos and verb in KILL_VERBS | ACT_VERBS | TALK_VERBS) or (
                verb in ENTER_VERBS and o['wl'] and o['count'] <= 1 and t != 25)
            if takes_credit and o['count'] < 1:
                counts[o['id']] = 1  # (a count-less script objective needs one step)
            if ids and verb in KILL_VERBS and pos:
                credit[o['id']] = {'kill': ids}
                status = ('ok', 'script objective credited by kills (%s): %s' % ('"%s"' % verb, supply(o, ids, why, n, True)))
            elif ids and verb in ACT_VERBS and pos:
                credit[o['id']] = {'activate': ids}
                status = ('ok', 'script objective credited by activations ("%s"): %s' % (verb, supply(o, ids, why, min(n, 12), False)))
            elif ids and verb in TALK_VERBS and pos:
                credit[o['id']] = {'interact': ids}
                status = ('ok', 'script objective credited by talking ("%s"): %s' % (verb, supply(o, ids, why, 1, False)))
            elif verb in ENTER_VERBS and o['wl'] and o['count'] <= 1 and t != 25:
                enter.append(o['id'])
                status = ('ok', 'script objective completed by being in WorldLocation2 %d ("%s")' % (o['wl'], verb))
            else:
                status = ('script', '%s: progress set by a content script' % o['tname'])
        elif t == 2:
            status = ('mechanic:collect', 'CollectItem has no producer (#244)')
        elif t in (22, 28):
            status = ('mechanic:virtual-collect', '%s has no producer (#244)' % o['tname'])
        elif t == 19:
            status = ('mechanic:turnstile', 'Turnstile has no rule (#245)')
        elif t == 21:
            status = ('mechanic:resource-pool', 'ResourcePool has no rule (#245)')
        else:
            status = ('mechanic:' + o['tname'].lower(), '%s has no engine rule (#245)' % o['tname'])
        plans[o['id']] = status
        if o in required and status[0] != 'ok':
            blockers.append((status[0], 'objective %d (%s): %s' % (o['id'], o['tname'], status[1])))

    if ev.id in CLEAR_OF_SERVICES:
        services = ctx.services(ev.world, pos, radius + SERVICE_DISTANCE)
        spawns = {oid: [dict(clear_place(services, pos, s), aggro=False) for s in specs] for oid, specs in spawns.items()}

    ev.plans, ev.spawns, ev.units, ev.credit, ev.enter, ev.required, ev.counts = plans, spawns, units, credit, enter, required, counts
    ev.each_use = each_use

    if not required:
        ev.klass, ev.reason = 'script', 'no objective that must succeed'
        return
    # An event of timers alone ("Intermission", "The signal will return soon") is a pause between the parts of a
    # scripted chain, not an event a player can take part in.
    if all(o['type'] == 13 for o in required) and not any(o['type'] in KILL_GROUP | EVENT_UNITS | ACT_GROUP | TALK_GROUP | {6, 7, 12} for o in objs if o['category'] == 'main' and plans[o['id']][0] == 'ok'):
        ev.klass, ev.reason = 'script', 'only timers: a pause between the parts of a scripted chain of events'
        return
    if anchor is None:
        ev.klass, ev.reason = 'script', 'no WorldLocation2 on the event or its objectives, and no static spawns to place it by'
        return
    if blockers:
        kinds = {b[0] for b in blockers}
        mech = sorted(k for k in kinds if k.startswith('mechanic:'))
        ev.reason = '; '.join(b[1] for b in blockers)
        if mech and 'script' not in kinds:
            ev.klass = 'mechanic'
            ev.mechanics = [m.split(':', 1)[1] for m in mech]
        else:
            ev.klass = 'script'
            ev.mechanics = [m.split(':', 1)[1] for m in mech]
        return
    ev.klass, ev.reason = 'data-only', 'every objective that must succeed is driven by the tables'
    ev.definition = build_definition(ctx, ev)


def build_definition(ctx, ev):
    pos, radius, src, _wid = ev.anchor
    objs = ev.objectives
    d = {
        'id': ev.id,
        'name': '%s (%s)' % (ev.name, ev.zone),
        'start': {'kind': 'zone', 'zone_id': ev.zone_start} if ev.zone_start else {'kind': 'proximity'},
        'anchor': [r1(pos[0]), r1(pos[1]), r1(pos[2])],
        'radius': int(round(radius)),
        'cooldown_ms': WARD_COOLDOWN_MS if ev.id in WARDS else COOLDOWN_MS,
    }
    if ev.id in WARDS:
        d['untouched_cooldown_ms'] = COOLDOWN_MS
    if ev.zone_start:
        d['scope'] = 'zone'
    if ev.units:
        d['units'] = ev.units
    if ev.spawns:
        d['objective_spawns'] = {str(k): v for k, v in sorted(ev.spawns.items())}
    quest_units = [(o['id'],) + QUEST_UNITS[o['id']] for o in objs if o['id'] in QUEST_UNITS]
    for oid, cid, _why in quest_units:
        spawns = dict(d.get('objective_spawns', {}))
        spawns[str(oid)] = [{'creature_id': cid, 'count': 1, 'radius': 0, 'aggro': False, 'offset': [3.0, 0.0, 0.0]}]
        d['objective_spawns'] = dict(sorted(spawns.items()))
    if ev.credit:
        d['credit'] = {str(k): v for k, v in sorted(ev.credit.items())}
    if ev.each_use:
        d['each_use'] = sorted(ev.each_use)
    if ev.enter:
        d['enter'] = sorted(ev.enter)
    if ev.counts:
        d['counts'] = {str(k): v for k, v in sorted(ev.counts.items())}
    # The steps: the objectives the table starts active, then the others that must succeed in display order, the one
    # that completes the event last. With an objective that completes the event, a countdown ("Defeat Kulgha before
    # ...", "Time until the Ravenous reach the district") is not a step: it runs beside the others, or not at all.
    completes = [o for o in ev.required if o['completes']]
    chain = [o for o in ev.required if not (completes and o['type'] == 13 and not o['completes'])]
    initial = [o['id'] for o in chain if o['initial']]
    later = [o for o in chain if o['id'] not in initial]
    later.sort(key=lambda o: (o['completes'], objs.index(o)))
    seq = [initial] if initial else []
    seq += [[o['id']] for o in later]
    if len(seq) > 1 or (seq and not initial):
        d['sequence'] = seq
    # Main objectives outside the chain do not hold the event up (the engine ends an event with no completes objective
    # when every Main objective without the NotRequired flag succeeded) and may run out or fail.
    outside = [o['id'] for o in objs if o['category'] == 'main' and not o['not_required'] and o not in chain]
    if outside:
        d['not_required'] = outside
    may_fail = [o['id'] for o in objs if o['category'] == 'main' and o not in chain and o['id'] in ev.plans and ev.plans[o['id']][0] != 'skip']
    if may_fail:
        d['may_fail'] = may_fail
    parts = ['derived: ' + src]
    for o in ev.required:
        parts.append('objective %d %s: %s' % (o['id'], o['tname'], ev.plans[o['id']][1]))
    for _oid, cid, why in quest_units:
        parts.append('Creature2 %d: %s' % (cid, why))
    guesses = ['zone entry start' if ev.zone_start else 'proximity start', 'area radius']
    if ev.spawns:
        guesses.append('where and how many of the spawned units%s' % (
            ' (each %d m and more from every quest giver, vendor, flight master and bind point)' % SERVICE_DISTANCE
            if ev.id in CLEAR_OF_SERVICES else ''))
    if ev.credit or ev.enter:
        guesses.append('what progresses the script objectives (read from the text\'s verb)')
    if 'sequence' in d:
        guesses.append('the order of the steps')
    d['provenance'] = 'guess'
    d['basis'] = '; '.join(parts) + '. Guesses: ' + ', '.join(guesses) + ' (docs/design/designed-values.md, Public events)'
    return d


def universe(ctx):
    """The 115 open-world events of the fidelity map, then the quest-named events outside them."""
    names = set(ZONE_ORDER)
    rows = list(fm.open_world_events(ctx.zone, names, ctx.world_zones, ctx.wls))
    rows.sort(key=lambda r: (ZONE_ORDER.index(r[0]), r[1]['ID']))
    return rows


def extra_rows(ctx, in115, in115_events):
    """Type 0 events of the walkable maps that the fidelity map's zone rule does not place in a zone of ours (their
    WorldZone is missing or outside the zone tree we rate): (zone name or 'elsewhere', row, WorldLocation2)."""
    out = []
    maps = {e.world for e in in115_events}
    for pe in ctx.pes.values():
        if pe['publicEventTypeEnum'] != 0 or pe['ID'] in in115:
            continue
        if pe['worldId'] not in maps:
            continue
        wl = ctx.wls.get(pe.get('worldLocation2Id')) or {}
        zid = pe['worldZoneId'] or wl.get('worldZoneId') or 0
        out.append(((ctx.ours.top_zone_name(zid) if zid else None) or 'no zone', pe, wl))
    out.sort(key=lambda r: r[1]['ID'])
    return out


def other_quest_events(ctx, in115):
    """Events that quests name and that are not among the 115: (row, kind) with the kind of content they belong to."""
    out = []
    for eid in sorted(ctx.quests_by_event):
        if eid in in115:
            continue
        pe = ctx.pes.get(eid)
        out.append((eid, pe))
    return out


def run_all():
    ctx = Ctx()
    rows = universe(ctx)
    events = []
    for zn, pe, _wl in rows:
        ev = analyse(ctx, pe, zn)
        ev.extra = False
        plan_event(ctx, ev)
        events.append(ev)
    for zn, pe, _wl in extra_rows(ctx, {e.id for e in events}, list(events)):
        ev = analyse(ctx, pe, zn)
        ev.extra = True
        plan_event(ctx, ev)
        events.append(ev)
    # the quests that name an event: how each is completed before and with the generated definitions
    tables = eq.Tables(ctx.ours.quests)
    open_before, inst_ids = eq.definitions(open_world_file=False)
    open_after = open_before | {e.id for e in events if e.definition and not e.run_before}
    ctx.quest_before = eq.quest_statuses(ctx.ours.quests, open_before, inst_ids, tables, level_rule=False)
    ctx.quest_after = eq.quest_statuses(ctx.ours.quests, open_after, inst_ids, tables)
    ctx.instance_blocked = blocked_instance_quests(ctx, tables, open_after, inst_ids)
    return ctx, events


def definitions_file(events):
    defs = [e.definition for e in events if e.definition and not e.run_before]
    doc = {
        '_comment': ('How the open-world public events the client places in the levelling zones run on this server '
                     '(BezgelorWorld.PublicEvent.Definitions). Generated by tools/research/open_world_events.py from '
                     'PublicEvent, PublicEventObjective, WorldLocation2, TargetGroup, the retail spawn captures and '
                     'the objective texts; do not edit by hand. Every record says what it is derived from and what '
                     'is a guess.'),
        'events': defs,
    }
    canonicalise(doc)
    return json.dumps(doc, indent=1, ensure_ascii=False) + '\n'


# ---------------------------------------------------------------------------------------------------------------
# the inventory page
# ---------------------------------------------------------------------------------------------------------------

def kind(e):
    if e.run_before:
        return 'runs (hand-written)'
    if e.definition:
        return 'data-only'
    return {'mechanic': 'needs a mechanic', 'script': 'needs a script'}.get(e.klass, e.klass)


def label(e):
    """How the event stands, in the words of the issue: data-only, a mechanic, a script."""
    if e.run_before:
        return 'runs (hand-written)'
    if e.definition:
        built = []
        if e.zone_start:
            built.append('zone scope')
        if e.definition.get('not_required'):
            built.append('steps outside the chain')
        if e.credit or e.enter:
            built.append('script objectives read from their text')
        return 'data-only' + (' (uses: %s)' % ', '.join(built) if built else '')
    if e.klass == 'mechanic':
        return 'needs a mechanic: ' + ', '.join(e.mechanics)
    if e.klass == 'script':
        return 'needs a script' + (' (and a mechanic: %s)' % ', '.join(e.mechanics) if e.mechanics else '')
    return e.klass


def runs_now(e):
    return e.run_before or e.definition is not None


def blocked_instance_quests(ctx, tables, open_ids, inst_ids):
    """Quests whose CompleteEvent names an instanced event of another world: only an instance run completes them."""
    rows = []
    for qid, q in sorted(ctx.ours.quests.items()):
        for o in tables.event_objectives(q):
            if eq.status_of(tables, q, o, open_ids, inst_ids) == 'instance':
                pe = ctx.pes.get(o['data'])
                rows.append((qid, q.get('conLevel'), ctx.zone(q.get('worldZoneId') or 0) or '—', o['data'],
                             ctx.text(pe['localizedTextIdName']) if pe else '?',
                             ctx.worlds.get(pe['worldId'], {}).get('assetPath', '?').replace('Map\\', '') if pe else '?',
                             (ctx.text(o['localizedTextIdFull']) or '')[:60]))
    return rows


def render(ctx, events):
    main = [e for e in events if not e.extra]
    extra = [e for e in events if e.extra]
    L = []
    run_before = sum(e.run_before for e in main)
    run_after = sum(runs_now(e) for e in main)
    by = collections.Counter(kind(e) for e in main)
    L.append('# Open-world public events: the inventory\n')
    L.append('Generated by `python3 -I tools/research/open_world_events.py` from the client tables and the retail spawn '
             'captures; do not edit by hand. Issue [#310](%s310). The %d events are the PublicEvent rows of type 0 in the '
             'levelling zones, starting zones and capitals that [the fidelity map](../community/fidelity-map.md) counts '
             '(`tools/community/fidelity_map.py`); %d more rows of type 0 on the same maps lie outside the zone tree it rates '
             'and are listed at the end.\n' % (ISSUES, len(main), len(extra)))
    L.append('## Summary\n')
    L.append('* The server ran **%d of %d** before (the hand-written `public_event_definitions.json`: world bosses, the first '
             'starting-zone events, a few levelling-zone events).' % (run_before, len(main)))
    L.append('* It runs **%d of %d** now: those plus **%d** generated into `public_event_open_world.json`.' % (
        run_after, len(main), run_after - run_before))
    L.append('')
    L.append('| How it stands | Events | Meaning |')
    L.append('|---|---:|---|')
    meaning = [
        ('runs (hand-written)', 'a hand-written definition (a world boss, or an event designed by hand)'),
        ('data-only', 'the tables give an anchor, a start rule and the units, and the engine had or now has every rule: a generated definition runs it'),
        ('needs a mechanic', 'the engine lacks a generic rule; the mechanic is named in the event\'s row below'),
        ('needs a script', 'nothing in the tables says how it is driven: no area or creatures, or progress is set by a content script'),
        ('instanced', 'the row belongs to an adventure, dungeon or arena map, not to a map a player walks'),
    ]
    for k, text in meaning:
        L.append('| %s | %d | %s |' % (k, by.get(k, 0), text))
    L.append('')
    L.append('Events that need a script are grouped by zone in [Left for scripts](#left-for-scripts-and-mechanics) and tracked '
             'in one `enhancement` issue per zone.\n')

    # --- quests ----------------------------------------------------------------------------
    b, a = ctx.quest_before, ctx.quest_after
    L.append('## Quests that name an event\n')
    L.append('%d quests of the client have a CompleteEvent objective (all zones, both factions). How each is completed, by '
             'the server\'s own rule (`tools/community/event_quests.py`):\n' % len(a))
    L.append('| Completed by | Before | Now |')
    L.append('|---|---:|---:|')
    names = [('run', 'a run of the event (open-world, or instanced in the world the quest is done in)'),
             ('stand-in', 'a map marker standing in for an event the server does not run'),
             ('paired', 'the step before it (no event, no marker)'),
             ('instance', 'only a run of an adventure, dungeon or arena of another world')]
    for k, text in names:
        L.append('| %s | %d | %d |' % (text, eq.summary(b)[k], eq.summary(a)[k]))
    L.append('')
    gained = sorted(q for q in a if a[q] == 'run' and b.get(q) != 'run')
    L.append('Quests that moved to a real run of the event: %s.\n' % (', '.join(str(q) for q in gained) or 'none'))
    L.append('The quests Dominion levelling stopped on, **6606 Recognition of Faith** (CompleteEvent 289) and **5501 Dark Moodie '
             'Magic** (148), name events that are not open-world events: 289 "Galixio\'s List" is a step of the Crimelords of '
             'Whitevale adventure (PublicEvent type 11, map AdventureWhitevale, entry level 40) and 148 "No Merrier Place Than '
             'Hell" is the Skullcano dungeon (type 1, entry level 35). The objective texts ("Protect the Provisions from enraged '
             'wildlife", "Eliminate Ancient Skeletons in caverns near ...") describe open-world tasks at the objective\'s marker '
             'in Deradune, and the quests are level 6 and 8. A quest is not held by a run of another world (below): '
             'neither waits for such a run now, nor does any other of the %d quests of the kind. See [#343](%s343) and '
             '[#2020](%s2020).\n' % (sum(1 for q in b if b[q] == 'instance' and a.get(q) != 'instance'), ISSUES, ISSUES))

    # --- mechanics built -----------------------------------------------------------------------
    L.append('## Mechanics added with the generated definitions\n')
    L.append('Every rule below is generic (a field of the definition or a change of the zone), tested with a sample event in a '
             'real zone and the client oracle (`apps/bezgelor_world/test/bezgelor_world/public_event/open_world_events_zone_test.exs`):\n')
    L.append('* **`scope: "zone"`**: an event named after a WorldZone (a cave, a lab: "Hidden Cavern", "Beast Den") starts when a '
             'player enters the zone and takes every player inside it as a member, wherever they stand. %d events.' % sum(
                 1 for e in main if e.definition and e.zone_start))
    L.append('* **`not_required`**: Main objectives that do not hold up an event with no completes-flag objective (a countdown '
             'beside the steps, the failure branch of a chain, "The event has failed, but will restart momentarily"). %d events.' % sum(
                 1 for e in main if e.definition and e.definition.get('not_required')))
    L.append('* **Plain activation counts for events**: pressing the key on a unit with no activate spell credited quests and '
             'paths but not public events or challenges (`Zone.Instance`); it does now.')
    L.append('* **A quest is not held by a run of another world** (`ObjectiveRules.unserved?/1`): a CompleteEvent that names '
             'an event of an adventure, dungeon or arena of a world that is none of the quest\'s is stood in for by the '
             'objective\'s marker like an event the server does not run, or done by the script that runs the step\'s '
             'fight, at any level (designed; #343, then #2020). %d quests.' % sum(
                 1 for q in b if b[q] == 'instance' and a.get(q) != 'instance'))
    L.append('* **A quest that waits for an event restarts it**: an event resting after a run starts again for a player in its '
             'area (or zone) whose quest has an unfinished CompleteEvent objective naming it (`QuestLog.waiting_for_event?/2`).')
    L.append('')

    # --- per zone ------------------------------------------------------------------------------
    L.append('## Per zone\n')
    L.append('| Zone | Rows | Ran before | Run now | data-only (new) | needs a mechanic | needs a script | instanced |')
    L.append('|---|---:|---:|---:|---:|---:|---:|---:|')
    tot = collections.Counter()
    for zn in ZONE_ORDER:
        zs = [e for e in main if e.zone == zn]
        if not zs:
            continue
        c = collections.Counter(kind(e) for e in zs)
        row = (len(zs), sum(e.run_before for e in zs), sum(runs_now(e) for e in zs), c['data-only'], c['needs a mechanic'],
               c['needs a script'], c['instanced'])
        tot.update(dict(enumerate(row)))
        L.append('| %s | %d | %d | %d | %d | %d | %d | %d |' % ((zn,) + row))
    L.append('| **All** | %d | %d | %d | %d | %d | %d | %d |' % tuple(tot[i] for i in range(7)))
    L.append('')

    # --- left ------------------------------------------------------------------------------------
    L.append('## Left for scripts and mechanics\n')
    L.append('Grouped by zone; each group is one `enhancement` issue.\n')
    for zn in ZONE_ORDER:
        zs = [e for e in main if e.zone == zn and not runs_now(e) and e.klass in ('script', 'mechanic')]
        if not zs:
            continue
        L.append('### %s%s\n' % (zn, ' ([#%d](%s%d))' % (ZONE_ISSUES[zn], ISSUES, ZONE_ISSUES[zn]) if zn in ZONE_ISSUES else ''))
        for e in zs:
            L.append('* **%d %s**: %s' % (e.id, e.name, e.reason))
        L.append('')

    L.append('## Client test\n')
    L.append('[#%d](%s%d) lists the events to try with their `!teleport coordinates <x> <y> <z> <world>` commands: one for each rule '
             '(static units, units named by the text, activation credit, a zone start, the quest restart) and the two Dominion '
             'quests of #343. `!event start <id>` starts an event in the zone from chat; the portal\'s `/admin/events` lists the '
             'defined events with their start and cooldown.\n' % (CLIENT_TEST_ISSUE, ISSUES, CLIENT_TEST_ISSUE))

    # --- every event ------------------------------------------------------------------------------
    def table(rows):
        out = ['| Event | Level | Objectives (type x count) | Start | Quests | How it stands | Why |', '|---|---:|---|---|---|---|---|']
        for e in rows:
            obj = ', '.join('%s%s' % (o['tname'], ' x%d' % o['count'] if o['count'] else '') for o in e.objectives[:6])
            if len(e.objectives) > 6:
                obj += ', ... (%d)' % len(e.objectives)
            qs = ', '.join('%d' % q['ID'] for q in e.quests) or '—'
            start = ('zone entry' if e.zone_start else 'proximity') if e.definition else (
                'hand-written' if e.run_before else '—')
            why = 'hand-written definition' if e.run_before else e.reason
            out.append('| %d %s | %s | %s | %s | %s | %s | %s |' % (
                e.id, e.name.replace('|', '/'), e.level or '—', obj.replace('|', '/') or '—', start, qs, label(e),
                why.replace('|', '/')))
        return out

    L.append('## Every event\n')
    L.append('Level is the lowest of the naming quests\' levels and the event\'s minimum level. "Quests" lists the quests whose '
             'CompleteEvent objective names the event.\n')
    for zn in ZONE_ORDER:
        zs = [e for e in main if e.zone == zn]
        if zs:
            L.append('### %s\n' % zn)
            L += table(zs)
            L.append('')
    if extra:
        L.append('### Outside the rated zone tree\n')
        L.append('Type 0 rows on the same maps whose WorldZone is missing or lies outside the zones the fidelity map rates.\n')
        L += table(extra)
        L.append('')

    # --- instanced quests ----------------------------------------------------------------------------
    L.append('## Quests that still wait for an instance run (#343, #2020)\n')
    L.append('A CompleteEvent objective whose event is defined and instanced in a world that is none of the quest\'s is '
             'stood in for by its marker (`BezgelorWorld.Quest.ObjectiveRules.event_stand_in?/1`), unless a script '
             'runs the step\'s fight, as for In Too Deep: the 15 quests listed '
             'here until #2020 (In Too Deep, Field Study, the Overlord quests, Heresy Cubed and others) have a marker in the '
             'open world and an objective text that describes an open-world task. Any left below have no marker, or name '
             'an instance of their own world:\n')
    L.append('| Quest | Level | Zone | Event | Its map | Objective text |')
    L.append('|---:|---:|---|---|---|---|')
    for qid, lvl, zone, eid, ename, emap, text in ctx.instance_blocked:
        L.append('| %d | %s | %s | %d %s | %s | %s |' % (qid, lvl, zone, eid, ename.replace('|', '/'), emap, text.replace('|', '/')))
    L.append('')
    return '\n'.join(L) + '\n'


def issue_bodies(events):
    """{zone: (title, body)} for the events that wait for a script or a mechanic: one `enhancement` issue per zone."""
    out = {}
    for zn in ZONE_ORDER + ['outside the zone tree']:
        extra = zn == 'outside the zone tree'
        zs = [e for e in events if (e.extra if extra else e.zone == zn and not e.extra) and not runs_now(e) and e.klass in ('script', 'mechanic')]
        if not zs:
            continue
        rows = [x for x in events if (x.extra if extra else x.zone == zn and not x.extra)]
        L = ['Part of #310. The client places %d open-world public events %s %s; %d run now and %d cannot be run from the '
             'tables alone. Each of those is listed with what is missing. The full inventory is '
             '`docs/research/2026-10-14-open-world-events.md`.\n' % (
                 len(rows), 'in' if not extra else '', zn, sum(runs_now(x) for x in rows), len(zs)),
             '| Event | Level | Quests | What is missing |', '|---|---:|---|---|']
        for e in zs:
            qs = ', '.join(str(q['ID']) for q in e.quests) or '—'
            texts = []
            for o in e.objectives:
                st = e.plans.get(o['id']) if hasattr(e, 'plans') else None
                if st and st[0] not in ('ok', 'skip') and o in getattr(e, 'required', []):
                    texts.append('%d "%s" (%s): %s' % (o['id'], o['text'][:70].replace('|', '/'), o['tname'], st[1][:120]))
            why = e.reason if not texts else '; '.join(texts[:4]) + (' ...' if len(texts) > 4 else '')
            if e.reason.startswith('no WorldLocation2'):
                why = ('no area: the tables place it nowhere (no WorldLocation2 on the event, its objectives or its WorldZone), '
                       'so a designer has to say where it is and what is in it; objective: "%s"' % (e.objectives[0]['text'][:80] if e.objectives else ''))
            L.append('| %d %s | %s | %s | %s |' % (e.id, e.name.replace('|', '/'), e.level or '—', qs, why.replace('|', '/')))
        L += ['', 'What would settle it: the retail script or a recording of the event (what starts it, which creatures it spawns, '
              'how its script objectives advance); until then the event stays out of `public_event_open_world.json`. '
              'Re-run `python3 -I tools/research/open_world_events.py` after a rule is added: an event whose tables now '
              'suffice is generated, not hand-written.']
        out[zn] = ('Open-world public events: %s (%d need a script or a design)' % (zn, len(zs)), '\n'.join(L))
    return out


def main():
    ctx, events = run_all()
    if '--table' in sys.argv:
        print('quests before', eq.summary(ctx.quest_before), 'now', eq.summary(ctx.quest_after))
        for e in events:
            print(e.zone[:10], e.id, e.klass, e.run_before, e.name[:30], '|', e.reason[:150])
        c = collections.Counter(e.klass for e in events)
        print(c, 'run before', sum(e.run_before for e in events), 'definable', sum(1 for e in events if e.definition))
        return 0
    if '--issues' in sys.argv:
        directory = sys.argv[sys.argv.index('--issues') + 1]
        os.makedirs(directory, exist_ok=True)
        for zn, (title, body) in issue_bodies(events).items():
            with open(os.path.join(directory, zn.replace(' ', '_') + '.md'), 'w', encoding='utf8') as f:
                f.write(title + '\n\n' + body + '\n')
        return 0
    if '--defs' in sys.argv:
        for e in events:
            if e.definition and not e.run_before:
                print(e.id, e.name, '| level', e.level, '| quests', [q['ID'] for q in e.quests])
                print('   ', json.dumps({k: v for k, v in e.definition.items() if k not in ('provenance', 'name', 'id')}, ensure_ascii=False)[:1200])
                for o in e.objectives:
                    print('      obj', o['id'], o['tname'], 'cnt', o['count'], 'flags', hex(o['flags']), o['category'], ('REQ' if o in e.required else ''), '|', e.plans[o['id']][0], e.plans[o['id']][1][:110], '|', o['text'][:60])
        return 0
    out = definitions_file(events)
    doc = render(ctx, events)
    if '--check' in sys.argv:
        cur = open(OUT, encoding='utf8').read() if os.path.exists(OUT) else ''
        curdoc = open(DOC, encoding='utf8').read() if os.path.exists(DOC) else ''
        if cur != out or curdoc != doc:
            print('open-world event definitions or inventory are stale: run python3 -I tools/research/open_world_events.py')
            return 1
        return 0
    with open(OUT, 'w', encoding='utf8') as f:
        f.write(out)
    with open(DOC, 'w', encoding='utf8') as f:
        f.write(doc)
    print('wrote', os.path.relpath(OUT, ROOT), os.path.relpath(DOC, ROOT))
    return 0


if __name__ == '__main__':
    sys.exit(main())
