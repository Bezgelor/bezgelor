"""The captured NPC units of the open world (creature_spawns.json) with what the client's tables say of each, and those of the
worlds nobody captured, which players' sightings placed (creature_spawns_jabbithole.json): these have no facing."""

import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
SIGHTED = 'creature_spawns_jabbithole.json'
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')


def load(name, columns=None):
    """A data file. With `columns`, a dict that has the first of them keeps only those (the big tables fit in memory)."""
    def slim(pairs):
        d = dict(pairs)
        return {k: d.get(k) for k in columns} if columns[0] in d else d
    for base in (os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(DATA_HOME, 'data'), DATA):
        path = os.path.join(base, name)
        if os.path.exists(path):
            with open(path) as f:
                return json.load(f, object_pairs_hook=slim if columns else None)
    raise SystemExit('%s: not found (tools/extract/README.md)' % name)


def rows(name, columns=None):
    """The rows of an extracted table (a list, or a dict that holds one)."""
    data = load(name, columns)
    return data if isinstance(data, list) else next(v for v in data.values() if isinstance(v, list))


def creatures(columns=('localizedTextIdName', 'unitRaceId')):
    """{Creature2 id: {column: value}} (the table is 53,000 rows of 170 columns: only what is asked for is kept)."""
    return {r['ID']: r for part in range(1, 5) for r in rows('creatures_part%d.json' % part, ('ID', *columns))}


def looks(table):
    """{Creature2 id: (walking speed, hit radius)} of the creatures whose row names no model (creature2ModelInfoId 0) and whose look has them
    (Creature2DisplayInfo, by the display group): the slowest and the widest of its looks, none when one of them has no speed. The
    speed is not among the extracted tables, so this reads the client's own ($WILDSTAR_DB, else $XDG_DATA_HOME/bezgelor/client-data/DB)."""
    sys.path.insert(0, os.path.join(ROOT, 'tools', 'tbl_extractor'))
    from tbl_extractor import TblExtractor
    path = os.path.join(os.environ.get('WILDSTAR_DB') or os.path.join(DATA_HOME, 'client-data', 'DB'), 'Creature2DisplayInfo.tbl')
    shown = {d['ID']: (d['walkLand'] or 0, (d['hitRadius'] or 0) * (d['scale'] or 1)) for d in TblExtractor(path).extract()}
    groups = {g['ID']: [shown.get(i, (0, 0)) for i, _ in g['entries']] for g in rows('Creature2DisplayGroupEntry.json')}
    out = {}
    for i, row in table.items():
        those = groups.get(row['creature2DisplayGroupId']) if not row['creature2ModelInfoId'] else None
        if those and min(those)[0] > 0:
            out[i] = (round(min(those)[0], 2), max(r for _, r in those))
    return out


def routes():
    """{(world, creature, x, z)} of the units with a captured path."""
    out = set()
    for world, entities in load('entity_splines.json')['by_world'].items():
        for e in entities:
            p = e['position']
            out.add((int(world), e['creature_id'], round(p[0], 1), round(p[2], 1)))
    return out


def _unit(table, texts, on_route, world, s):
    row, p = table.get(s['creature_id']) or {}, s['position']
    return {
        'world': world, 'creature': s['creature_id'], 'position': p,
        'name': re.sub(r'\s*[\[{]p:.*$', '', texts.get(str(row.get('localizedTextIdName'))) or '').strip(),
        'race': row.get('unitRaceId') or 0,
        'type': s['entity_type'] or 0, 'yaw': s['rotation'][0], 'faction': s.get('faction1') or 0,
        'display': s.get('display_info') or 0,
        'route': bool(s.get('patrol_path_id')) or (world, s['creature_id'], round(p[0], 1), round(p[2], 1)) in on_route}


def _texts():
    texts = load('texts.json')
    return texts.get('texts', texts)


def placed(table):
    """The units that we placed by hand (designed_spawns.json), the objects too, as `units` gives the captured ones. `for`: what the unit is
    there for, None when its entry says how it stands (its height, its pose, a prop it is part of) or that it moves. One without a
    facing is `blind`."""
    texts, out = _texts(), []
    for s in load('designed_spawns.json')['spawns']:
        own = any(s.get(k) for k in ('keep_height', 'active_prop_id', 'stand_state', 'mode', 'switch', 'wander',
                                          'patrol_path_id'))
        out.append({**_unit(table, texts, (), s['world_id'], s), 'for': None if own else s['role'],
                    **({} if any(s['rotation']) else {'blind': True})})
    return out


def lowered():
    """{(world, creature): [(where a unit was captured, where it stands now, None when it is taken out)]} of the entries of
    designed_spawn_moves.json that are about `one_unit`: it hung in the air, or was captured twice."""
    out = {}
    for m in load('designed_spawn_moves.json')['moves']:
        if m.get('one_unit'):
            out.setdefault((m['world_id'], m['creature_id']), []).append((m['from'], None if m.get('retire') else m['to']))
    return out


def _now(unit, moves):
    """The unit where it stands now (within 5 cm, as DesignedSpawns.apply_moves/3 finds it), None when it is taken out."""
    for was, to in moves.get((unit['world'], unit['creature']), ()):
        if math.dist(was, unit['position']) <= 0.05:
            return {**unit, 'position': to} if to else None
    return unit


def units(table=None, worlds=None, as_captured=False):
    """Every captured unit: world, creature, entity type, position, yaw, faction, name, race and whether it has a route.
    Without `worlds` those of entity type 0 (creatures) everywhere; with it all of those worlds, the objects too, and there the units
    of a world without a capture, which are `blind`: nobody knows where they look. Those that hung in the air are where we put them
    (`lowered`), unless `as_captured`."""
    table = table or creatures()
    texts, on_route, out, moves = _texts(), routes(), [], {} if as_captured else lowered()
    keep = ('creature_id', 'entity_type', 'position', 'rotation', 'faction1', 'display_info', 'patrol_path_id')
    zones = [(z, False) for z in load('creature_spawns.json', keep)['zone_spawns']]
    if worlds:
        held = {z['world_id'] for z, _ in zones}
        zones += [(z, True) for z in load(SIGHTED, keep)['zone_spawns'] if z['world_id'] not in held]
    for zone, blind in zones:
        if worlds and zone['world_id'] not in worlds:
            continue
        for s in zone['creature_spawns'] + (zone['object_spawns'] if worlds else []):
            if (s['entity_type'] or 0) and not worlds:
                continue
            unit = _now(_unit(table, texts, on_route, zone['world_id'], s), moves)
            if unit:
                out.append({**unit, **({'blind': True} if blind else {})})
    return out
