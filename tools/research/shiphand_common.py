"""Shared helpers of the shiphand generators (tools/research/shiphand_*.py; docs/research/2026-10-13-shiphands.md).

A shiphand (the final client calls them expeditions) is a 1 to 5 player instanced mission run by one PublicEvent. The client tables give
the event's objectives, the creatures of its target groups and the WorldLocation2 anchors; no retail spawn list survives (NexusForever has
only the map entrance), so the generators place each objective's creatures around its anchor and say so. Every record carries

    provenance: derived  (client tables: the table and row are in the basis)
                reference (an archived public source: the URL is in the basis)
                guess     (our extrapolation: the reasoning is in the basis)

`Build` collects one shiphand: its spawns by phase, its encounters, its event definition (written into public_event_expeditions.json by id,
so the other expeditions' entries are kept) and its instance document (instances/<slug>.json).
"""
import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
sys.path.insert(0, HERE)
from canon import canonicalise  # noqa: E402

ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')

_main_cache = os.environ.get('RESEARCH_CACHE_FALLBACK', '')  # e.g. the main checkout's cache, from a worktree
if 'RESEARCH_CACHE' not in os.environ and not os.path.isdir(os.path.join(HERE, '.cache')) and os.path.isdir(_main_cache):
    os.environ['RESEARCH_CACHE'] = _main_cache
import q as _q  # noqa: E402

T = _q.T
row = _q.row
tx = _q.tx

N = 'normal'
V = 'veteran'

DEFINITIONS = os.path.join(DATA, 'public_event_expeditions.json')
HOSTILE = 691  # Creature2 faction of the invisible hazard casters (hostile to players), as the dungeons use
HAZARD = 56572  # "Suppression Field": an invisible caster that stands where a telegraph must be
DAMAGE_SCALE_NORMAL = 1.0  # the retail formula unscaled (the dungeons' former 0.08 was a bot-simulator stopgap, GitHub #169 / #230)

PATCH_2015_09 = 'https://web.archive.org/web/20220120142917/https://wildstaronline-archive.fandom.com/wiki/Patch_notes/Reloaded'
SHIPHAND_WIKI = 'https://web.archive.org/web/20250815110929/https://wildstaronline-archive.fandom.com/wiki/Shiphand_Missions'


# -- tables ---------------------------------------------------------------------------------------------------------

_WL = {}


def wl_row(i):
    if not _WL:
        for r in T['WorldLocation2']:
            _WL[r['ID']] = r
    return _WL[i]


def wl(i):
    """The position of a WorldLocation2 anchor (derived)."""
    r = wl_row(i)
    return [round(r['position0'], 2), round(r['position1'], 2), round(r['position2'], 2)]


def wl_radius(i):
    return wl_row(i)['radius']


def wl_yaw(i):
    """Yaw in degrees of an anchor's facing quaternion (about +y), or None when it faces nowhere in particular."""
    r = wl_row(i)
    y, w = r['facing1'], r['facing3']
    if abs(y) < 1e-6:
        return None
    return round(math.degrees(2 * math.atan2(y, w)), 1)


def world_anchors(world):
    """Every WorldLocation2 of a world: id -> position."""
    return {r['ID']: wl(r['ID']) for r in T['WorldLocation2'] if r['worldId'] == world}


def facing(frm, to):
    """Yaw in degrees for a creature at `frm` facing `to` (x, z plane)."""
    return round(math.degrees(math.atan2(to[0] - frm[0], to[2] - frm[2])), 1)


def off(p, dx=0.0, dz=0.0, dy=0.0):
    return [round(p[0] + dx, 2), round(p[1] + dy, 2), round(p[2] + dz, 2)]


def lerp(a, b, t):
    return [round(a[i] + (b[i] - a[i]) * t, 2) for i in range(3)]


def dist(a, b):
    return math.hypot(a[0] - b[0], a[2] - b[2])


def ring(center, radius, count, start_deg=0.0):
    out = []
    for i in range(count):
        a = math.radians(start_deg + 360.0 * i / count)
        out.append([round(center[0] + radius * math.cos(a), 2), center[1], round(center[2] + radius * math.sin(a), 2)])
    return out


def line(a, b, count):
    return [lerp(a, b, (i + 1) / (count + 1)) for i in range(count)]


def cname(cid):
    r = row('Creature2', cid)
    return re.sub(r'\{p:[^}]*\}', '', tx(r['localizedTextIdName'])).strip() if r else str(cid)


def cdesc(cid):
    r = row('Creature2', cid)
    return (r.get('description') or '') if r else ''


def faction_of(cid):
    r = row('Creature2', cid)
    return (r and r.get('factionId')) or None


def tg(tid):
    """Creature2 ids of a target group (type 1: a list, 10 and 11: groups of groups)."""
    t = row('TargetGroup', tid)
    if not t:
        return []
    ds = [t['data%d' % i] for i in range(7) if t['data%d' % i]]
    if t['type'] == 1:
        return ds
    out = []
    for g in ds:
        out += tg(g)
    return out


_VET = {}
# Normal rows whose veteran twin the descriptions do not pair (found by hand in Creature2.tbl; 0: there is none). Each generator adds its own.
VET_OVERRIDE = {}


def _norm(d):
    d = d or ''
    d = re.sub(r'\[(NORMAL|VETERAN)\]', '', d, flags=re.I)
    d = re.sub(r'\bveteran\b', '', d, flags=re.I)
    d = re.sub(r'\s*-\s*-\s*', ' - ', d)
    return re.sub(r'\s+', ' ', d).strip(' -').lower()


def vet_of(cid):
    """The veteran row of a normal Creature2 row: same name and description once the word Veteran is dropped, tier 2 (or 3) instead of 1."""
    if not _VET:
        for r in T['Creature2']:
            _VET.setdefault((_norm(r.get('description')), cname(r['ID'])), []).append(r)
    if cid in VET_OVERRIDE:
        return VET_OVERRIDE[cid] or None
    r = row('Creature2', cid)
    if r is None:
        return None
    group = sorted(_VET.get((_norm(r.get('description')), cname(cid)), []), key=lambda x: x['ID'])
    normals = [x['ID'] for x in group if x['creature2TierId'] == 1]
    vets = [x['ID'] for x in group if x['creature2TierId'] in (2, 3)]
    if cid in normals and normals.index(cid) < len(vets):
        return vets[normals.index(cid)]
    return None


def ids(cid, vet=None):
    """{'normal': n, 'veteran': v} for a normal creature (the veteran row where one exists)."""
    v = vet if vet is not None else vet_of(cid)
    return {N: cid, V: v} if v else cid


# -- spells ---------------------------------------------------------------------------------------------------------

def spell_row(sid):
    return row('Spell4', sid)


def spell_desc(sid):
    r = spell_row(sid)
    return (r.get('description') or '') if r else ''


def spell_cd(sid):
    r = spell_row(sid)
    return r['spellCoolDown'] if r else 0


def spell_cast(sid):
    r = spell_row(sid)
    return r['castTime'] if r else 0


def spell_name(sid):
    r = spell_row(sid)
    if not r:
        return str(sid)
    b = row('Spell4Base', r['spell4BaseIdBaseSpell'])
    n = tx(b['localizedTextIdName']) if b else ''
    return n or spell_desc(sid)[:40]


# -- encounter blocks (the format of Script.EncounterSpec) ----------------------------------------------------------------

def ab(name, spell, first, every, target, label, basis, phases=None, jitter=0, hazard=None, burst=None, actions=None,
       difficulty=None, veteran_spell=None, while_casting=False):
    a = {'name': name, 'spell4_id': spell, 'first_ms': first, 'every_ms': every, 'jitter_ms': jitter, 'target': target}
    if phases:
        a['phases'] = phases
    if hazard:
        a['hazard'] = hazard
    if burst:
        a['burst'] = burst
    if actions:
        a['actions'] = actions
    if difficulty:
        a['difficulty'] = difficulty
    if veteran_spell:
        a['veteran_spell4_id'] = veteran_spell
    if while_casting:
        a['while_casting'] = True
    a['provenance'] = label
    a['basis'] = basis
    return a


def ph(pid, below, label, basis, on_enter=None, difficulty=None):
    p = {'id': pid, 'health_below': below, 'provenance': label, 'basis': basis}
    if on_enter:
        p['on_enter'] = on_enter
    if difficulty:
        p['difficulty'] = difficulty
    return p


def hazard(linger=3200, creature=HAZARD, level=None, faction=HOSTILE, scale=True):
    """scale: True for the default DAMAGE_SCALE_NORMAL, a number for its own scale, False for none."""
    h = {'creature': creature, 'linger_ms': linger, 'faction': faction}
    if level is not None:
        h['level'] = level
    if scale is True:
        h['damage_scale'] = DAMAGE_SCALE_NORMAL
    elif scale:
        h['damage_scale'] = scale
    return h


def tuning(hp_n, hp_v=None, scale=DAMAGE_SCALE_NORMAL):
    t = {N: {'health': hp_n, 'damage_scale': scale}}
    if hp_v:
        t[V] = {'health': hp_v}
    return t


def encounter(eid, name, objective, creature, abilities, phases, label, basis, role='boss', notes=None, enc_extra=None, tune=None,
              module=None, provenance='derived', record_basis=None, leash=70.0, auto_attack=True):
    enc = {'leash_range': leash, 'auto_attack': auto_attack, 'abilities': abilities, 'phases': phases}
    if tune:
        enc['tuning'] = tune
    if enc_extra:
        enc.update(enc_extra)
    out = {'id': eid, 'name': name, 'role': role, 'creature_id': creature, 'provenance': provenance,
           'basis': record_basis or 'Creature2 %s (%s)' % (creature, cdesc(creature if isinstance(creature, int) else creature[N])),
           'script': {'provenance': label, 'basis': basis, 'encounter': enc}}
    if objective:
        out['objective_id'] = objective
    if notes:
        out['notes'] = notes
    if module:
        out['script']['module'] = module
    return out


# -- the build ------------------------------------------------------------------------------------------------------------

class Build:
    def __init__(self, slug, name, world, asset, event, zones, matching_maps, level_n, level_v, entry_level, level_basis, entrance_wl,
                 entrance_basis, doc_basis, portals=None, extra_events=None, group_basis=None):
        self.slug, self.name, self.world, self.asset, self.event = slug, name, world, asset, event
        self.zones, self.maps, self.level_n, self.level_v, self.entry_level = zones, matching_maps, level_n, level_v, entry_level
        self.level_basis, self.entrance_wl, self.entrance_basis, self.doc_basis = level_basis, entrance_wl, entrance_basis, doc_basis
        self.portals = portals or []
        self.extra_events = extra_events or []
        self.spawns = []
        self.counts = {}
        self.encounters = []
        self.trash = []
        self.notes = []
        self.sources = []
        self.definition = {}
        self.extra = {}
        self.entrances_extra = []
        self.group_basis = group_basis or 'MatchingGameType teamSize 5 (derived)'

    def add(self, phase, cid, pos, yaw=None, basis='', prov='guess', role=None, encounter=None, name=None, faction=None, tag=None,
            vet=None, entity_type=None, level=None, display=None):
        """One spawn. The faction is the Creature2 row's (a spawned creature has no faction of its own: neutral, 219)."""
        self.counts[phase] = self.counts.get(phase, 0) + 1
        s = {'id': 'p%d-%d' % (phase, self.counts[phase]), 'creature_id': ids(cid, vet), 'name': name or cname(cid),
             'position': [round(pos[0], 2), round(pos[1], 2), round(pos[2], 2)], 'yaw': yaw if yaw is not None else 0.0, 'phase': phase,
             'provenance': prov, 'basis': basis}
        f = faction if faction is not None else faction_of(cid)
        if f:
            s['faction1'] = f
            s['faction2'] = f
        if role:
            s['role'] = role
        if encounter:
            s['encounter'] = encounter
        if entity_type is not None:
            s['entity_type'] = entity_type
        if level is not None:
            s['level'] = level
        if display is not None:
            s['display_info'] = display
        if tag:
            s['tag'] = tag
        self.spawns.append(s)
        return s

    def ring_of(self, phase, creatures, center, radius, basis, prov='guess', face=None, start=0.0, role=None):
        """creatures spread around a point, facing it (or `face`)."""
        pts = ring(center, radius, len(creatures), start)
        for cid, p in zip(creatures, pts):
            self.add(phase, cid, p, facing(p, face or center), basis=basis, prov=prov, role=role)

    def entrances(self):
        start = wl(self.entrance_wl)
        out = [{'kind': 'start', 'label': 'expedition start (players appear here)', 'world_id': self.world, 'world_location_id': self.entrance_wl,
                'position': start, 'yaw': wl_yaw(self.entrance_wl) or 0.0, 'provenance': 'derived', 'basis': self.entrance_basis}]
        return out + self.entrances_extra + self.portals

    def document(self):
        counts = {str(k): v for k, v in sorted(self.counts.items())}
        doc = {
            'schema': 'bezgelor.instance.v2',
            'generated_by': 'tools/research/%s.py (docs/research/2026-10-13-shiphands.md): %s' % (self.slug.replace('-', '_'), self.doc_basis),
            'slug': self.slug, 'name': self.name, 'kind': 'expedition', 'world_id': self.world, 'world_asset': self.asset,
            'zone_ids': self.zones, 'public_event_ids': [self.event] + self.extra_events, 'matching_game_map_ids': self.maps,
            'level': {'normal_creature_level': self.level_n, 'veteran_creature_level': self.level_v, 'portal_level_range': [self.entry_level, 50],
                      'provenance': 'derived' if 'derived' in self.level_basis[:20] else 'guess', 'basis': self.level_basis},
            'group_size': {'max': 5, 'provenance': 'derived', 'basis': self.group_basis},
            'lockout': {'period': 'none', 'provenance': 'reference',
                        'basis': 'Expeditions had no lockout ("repeatable", %s); the Reloaded patch notes move each expedition\'s quest inside the instance (%s)' % (SHIPHAND_WIKI, PATCH_2015_09)},
            'spawn_source': 'instance',
            'coordinate_note': 'position = [x, y, z] with y up; yaw in degrees about +y',
            'labels': {'derived': 'from client tables or the NF world database (table and row cited in basis)',
                       'reference': 'from a public guide or video (URL in basis)', 'guess': 'extrapolated (reasoning in basis)'},
            'entrances': self.entrances(),
            'objectives': [],
            'spawns': self.spawns,
            'encounters': self.encounters,
            'phases': {'event_id': self.event, 'provenance': 'guess', 'basis': 'Designed rooms (tools/research/%s.py): see public_event_expeditions.json phase_on' % self.slug.replace('-', '_'), 'counts': counts},
            'notes': self.notes,
            'sources': self.sources,
        }
        if self.trash:
            doc['trash'] = [t for t in self.trash if t]
        doc.update(self.extra)
        return doc

    def write(self):
        doc = canonicalise(self.document())
        path = os.path.join(DATA, 'instances', self.slug + '.json')
        with open(path, 'w') as f:
            json.dump(doc, f, indent=1)
            f.write('\n')
        write_definition(self.definition)
        print('wrote %s: %d spawns in %d phases, %d encounters, event %d' % (path, len(self.spawns), len(self.counts), len(self.encounters), self.event))


def write_definition(definition):
    """Put one event's definition in public_event_expeditions.json (by id: the other events are kept)."""
    d = json.load(open(DEFINITIONS))
    events = [e for e in d['events'] if e['id'] != definition['id']]
    events.append(canonicalise(definition))
    events.sort(key=lambda e: e['id'])
    d['events'] = events
    with open(DEFINITIONS, 'w') as f:
        json.dump(d, f, indent=2)
        f.write('\n')


# -- the doors in the open world -----------------------------------------------------------------------------------------------

_SPAWNS = []


def open_world_portals(creature_ids, what):
    """The 'Transport to ...' units of the open world (entity type 14) that lead into a shiphand: entrances of kind open_world_portal.

    Found by listing the Creature2 rows that name the shiphand's world; their static spawns are in creature_spawns.json (derived, the NexusForever world
    database), and Creature2.instancePortalId names the InstancePortal row."""
    if not _SPAWNS:
        _SPAWNS.append(json.load(open(os.path.join(DATA, 'creature_spawns.json')))['zone_spawns'])
    out = []
    for z in _SPAWNS[0]:
        for key in ('creature_spawns', 'object_spawns'):
            for s in z.get(key, []):
                if s.get('creature_id') in creature_ids:
                    r = row('Creature2', s['creature_id'])
                    out.append({'kind': 'open_world_portal', 'label': '%s, world %d' % (cname(s['creature_id']), z['world_id']), 'world_id': z['world_id'],
                                'creature_id': s['creature_id'], 'instance_portal_id': r['instancePortalId'] if r else 0,
                                'position': [round(c, 2) for c in s['position']], 'yaw': round(math.degrees(s['rotation'][0]), 1),
                                'provenance': 'derived',
                                'basis': 'creature_spawns.json world %d (object spawns): Creature2 %d \'%s\', entity type %d, InstancePortal %s; %s' % (
                                    z['world_id'], s['creature_id'], cdesc(s['creature_id'])[:60], s.get('entity_type', 0), r['instancePortalId'] if r else '?', what)})
    return out


def objective_text(oid):
    for o in T['PublicEventObjective']:
        if o['ID'] == oid:
            return tx(o['localizedTextId']).strip()
    return ''


def definition(event, name, basis, sequence, credit, phase_on, bonus, hold=None, enter=None, counts=None, extra=None):
    d = {'id': event, 'name': name, 'label': basis, 'start': {'kind': 'script'}, 'scope': 'instance', 'medal': 'bonus',
         'bonus': bonus, 'hold_unless_failed': hold or [], 'enter': enter or [], 'counts': {str(k): v for k, v in (counts or {}).items()},
         'sequence': sequence, 'credit': {str(k): v for k, v in credit.items()}, 'phase_on': phase_on}
    if extra:
        d.update(extra)
    return d
