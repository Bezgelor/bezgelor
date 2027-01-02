"""Shared helpers of the Crimelords of Whitevale generator (tools/research/crimelords.py).

The instance document is the research pass of 2026-10-10 (docs/dungeons/crimelords-of-whitevale.md); the generator patches it.
Every value carries a label: derived (client tables, table and row in the basis), reference (an archived public source, the URL in the
basis) or guess (our extrapolation, the reasoning in the basis).
"""
import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'provenance'))
sys.path.insert(0, HERE)
from canon import canonicalise  # noqa: E402,F401

ROOT = os.path.join(HERE, '..', '..')
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
DOC_PATH = os.path.join(DATA, 'instances', 'crimelords-of-whitevale.json')

_main_cache = os.environ.get('RESEARCH_CACHE_FALLBACK', '')  # e.g. the main checkout's cache, from a worktree
if 'RESEARCH_CACHE' not in os.environ and not os.path.isdir(os.path.join(HERE, '.cache')) and os.path.isdir(_main_cache):
    os.environ['RESEARCH_CACHE'] = _main_cache
try:
    import q as _q  # noqa: E402
    T = _q.T
    row = _q.row
    tx = _q.tx
except Exception:  # no research cache
    _q = None
    T = None
    row = None
    tx = None

from crimelords_jh import JH  # noqa: E402

N = 'normal'
V = 'veteran'
WOA = 'https://wildstaronline-archive.fandom.com/wiki/Crimelords_of_Whitevale'
JHP = 'http://web.archive.org/web/%s/http://www.jabbithole.com/npcs/%s'
HOSTILE = 691   # Creature2 faction of the invisible hazard casters (hostile to players), as Kel Voreth / Skullcano
HAZARD = 56572  # "Suppression Field" invisible unit: a caster that stands where a telegraph must be
LEVEL = {N: 40, V: 50}
# Damage scale of normal-difficulty encounters: 1.0, the retail formula unscaled (the former 0.08 of GitHub #169 / #230 was a
# stopgap for the bot simulator, whose bots lack shields, AMPs, defensive cooldowns and a healer).
DAMAGE_SCALE_NORMAL = 1.0


def nv(normal, veteran):
    """A value that differs by difficulty (BezgelorWorld.Script.EncounterSpec resolves it)."""
    return {N: normal, V: veteran}


_doc0 = json.load(open(DOC_PATH))
ANCH = {a['world_location_id']: a['position'] for a in _doc0['anchors']}
ANCH_R = {a['world_location_id']: a.get('radius') for a in _doc0['anchors']}


def A(wl):
    return list(ANCH[wl])


def off(p, dx=0.0, dz=0.0, dy=0.0):
    return [round(p[0] + dx, 2), round(p[1] + dy, 2), round(p[2] + dz, 2)]


def lerp(a, b, t):
    return [round(a[i] + (b[i] - a[i]) * t, 2) for i in range(3)]


def ring(center, radius, count, start_deg=0.0):
    out = []
    for i in range(count):
        a = math.radians(start_deg + 360.0 * i / count)
        out.append([round(center[0] + radius * math.cos(a), 2), center[1], round(center[2] + radius * math.sin(a), 2)])
    return out


# -- creatures ---------------------------------------------------------------------------------------------

def _norm(d):
    d = d or ''
    d = re.sub(r'\[(NORMAL|VETERAN)\]', '', d)
    d = re.sub(r'\bVETERAN\b', '', d)
    d = re.sub(r'\s*-\s*-\s*', ' - ', d)
    d = re.sub(r'\s+', ' ', d).strip(' -')
    d = re.sub(r'\s*-\s*', '-', d)
    return d.lower()


_VET = {}
# Veteran rows whose description does not normalise to the normal row's (found by hand in Creature2.tbl, derived).
VET_OVERRIDE = {24737: 52256, 24705: 52123, 24756: 52125, 24757: 52126, 23809: 52097, 38330: 52133, 39887: 52179, 39074: 52152, 23805: 52093, 24453: 52122}


def _key(r):
    return (_norm(r['description']), re.sub(r'\{p:[^}]*\}', '', tx(r['localizedTextIdName'])))


def vet_of(cid):
    """The veteran Creature2 row of a normal row (same description without the VETERAN tag, tier 3; rows that share a description are paired in id order), or None."""
    if cid in VET_OVERRIDE:
        return VET_OVERRIDE[cid]
    if row is None:
        return None
    if not _VET:
        for r in T['Creature2']:
            _VET.setdefault(_key(r), []).append(r)
    r = row('Creature2', cid)
    if r is None:
        return None
    group = sorted(_VET.get(_key(r), []), key=lambda x: x['ID'])
    normals = [x['ID'] for x in group if x['creature2TierId'] != 3]
    vets = [x['ID'] for x in group if x['creature2TierId'] == 3]
    if cid in normals and normals.index(cid) < len(vets):
        return vets[normals.index(cid)]
    return None


def ids(cid):
    """{'normal': n, 'veteran': v} for a normal creature (the veteran row where one exists)."""
    v = vet_of(cid)
    return {N: cid, V: v} if v else {N: cid}


def faction_of(cid):
    if row is None:
        return None
    r = row('Creature2', cid)
    return (r and r.get('factionId')) or None


def cname(cid):
    if row is None:
        return str(cid)
    r = row('Creature2', cid)
    return tx(r['localizedTextIdName']) if r else str(cid)


# -- encounter blocks ------------------------------------------------------------------------------------------

def ab(name, spell, first, every, target, label, basis, phases=None, jitter=0, hazard=None, burst=None, actions=None,
       difficulty=None, veteran_spell=None, while_casting=False, at_most=None):
    a = {'name': name, 'spell4_id': spell, 'first_ms': first, 'every_ms': every, 'jitter_ms': jitter, 'target': target}
    if phases:
        a['phases'] = phases
    if hazard:
        a['hazard'] = hazard
    if burst:
        a['burst'] = burst
    if actions:
        a['actions'] = actions
    if at_most:
        a['at_most'] = at_most
    if difficulty:
        a['difficulty'] = difficulty
    if veteran_spell:
        a['veteran_spell4_id'] = veteran_spell
    if while_casting:
        a['while_casting'] = True
    a['label'] = label
    a['basis'] = basis
    return a


def ph(pid, below, label, basis, on_enter=None, difficulty=None):
    p = {'id': pid, 'health_below': below, 'label': label, 'basis': basis}
    if on_enter:
        p['on_enter'] = on_enter
    if difficulty:
        p['difficulty'] = difficulty
    return p


# A veteran page that was not archived for its zone, and the page of the same creature (same rank and level) in the other zone.
SAME_CREATURE = {'hot-stuff-grazati-197-veteran': 'hot-stuff-grazati-35-veteran'}


def jh_basis(slug_n, slug_v=None):
    """The citation of a boss's health: the normal and veteran Jabbithole pages."""
    out = []
    for s in (slug_n, SAME_CREATURE.get(slug_v, slug_v)):
        if s and s in JH:
            h = JH[s]
            out.append('%s (%s, Drop %s snapshot %s)' % (JHP % (h[6], s), 'health %s' % (('%d' % h[0]) if h[0] == h[1] else '%d-%d' % (h[0], h[1])), h[5].replace('Drop ', ''), h[6]))
    return '; '.join(out)


def health(slug_n, slug_v=None, fallback_ratio=None):
    """(normal, veteran, label) from the archived pages: the high end of a page's range (the boss's own row is the largest of its pooled rows)."""
    n = JH[slug_n][1]
    slug_v = SAME_CREATURE.get(slug_v, slug_v)
    if slug_v and slug_v in JH:
        return n, JH[slug_v][1], 'reference'
    return n, int(n * (fallback_ratio or 1.9)), 'reference (normal) / guess (veteran: %.1f times normal, the ratio of the bosses whose both pages exist)' % (fallback_ratio or 1.9)


def tuning(hp_n, hp_v, scale_note=True):
    t = {N: {'health': hp_n, 'damage_scale': DAMAGE_SCALE_NORMAL}, V: {'health': hp_v}}
    return t


def hazard(linger=3200, scale=True, creature=HAZARD, level=None):
    h = {'creature': creature, 'linger_ms': linger, 'level': nv(LEVEL[N], LEVEL[V]) if level is None else level, 'faction': HOSTILE}
    if scale:
        h['damage_scale'] = DAMAGE_SCALE_NORMAL
    return h


def signal_map(name, boss):
    return {'signal': 'map', 'name': name, 'data': {'boss': boss}}


def encounter_block(eid, name, objective, creature, notes, abilities, phases, enc_extra, label, basis, module=None, role='boss'):
    enc = {'leash_range': 90.0, 'auto_attack': True, 'abilities': abilities, 'phases': phases}
    enc.update(enc_extra)
    out = {
        'id': eid, 'name': name, 'role': role, 'objective_id': objective, 'creature_id': creature, 'notes': notes,
        'script': {'label': label, 'basis': basis, 'encounter': enc},
    }
    if module:
        out['script']['module'] = module
    return out
