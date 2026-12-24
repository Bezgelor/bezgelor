"""The captured NPC units of the open world (creature_spawns.json) with what the client's tables say of each."""

import json
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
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


def routes():
    """{(world, creature, x, z)} of the units with a captured path."""
    out = set()
    for world, entities in load('entity_splines.json')['by_world'].items():
        for e in entities:
            p = e['position']
            out.add((int(world), e['creature_id'], round(p[0], 1), round(p[2], 1)))
    return out


def units(table=None, worlds=None):
    """Every captured unit: world, creature, entity type, position, yaw, faction, name, race and whether it has a route.
    Without `worlds` those of entity type 0 (creatures) everywhere; with it all of those worlds, the objects too."""
    table = table or creatures()
    texts = load('texts.json')
    texts = texts.get('texts', texts)
    on_route, out = routes(), []
    keep = ('creature_id', 'entity_type', 'position', 'rotation', 'faction1', 'display_info', 'patrol_path_id')
    for zone in load('creature_spawns.json', keep)['zone_spawns']:
        if worlds and zone['world_id'] not in worlds:
            continue
        for s in zone['creature_spawns'] + (zone['object_spawns'] if worlds else []):
            if (s['entity_type'] or 0) and not worlds:
                continue
            row, p = table.get(s['creature_id']) or {}, s['position']
            out.append({
                'world': zone['world_id'], 'creature': s['creature_id'], 'position': p,
                'name': re.sub(r'\s*[\[{]p:.*$', '', texts.get(str(row.get('localizedTextIdName'))) or '').strip(),
                'race': row.get('unitRaceId') or 0,
                'type': s['entity_type'] or 0, 'yaw': s['rotation'][0], 'faction': s.get('faction1') or 0,
                'display': s.get('display_info') or 0,
                'route': bool(s.get('patrol_path_id')) or
                (zone['world_id'], s['creature_id'], round(p[0], 1), round(p[2], 1)) in on_route,
            })
    return out
