"""The units the project places itself, from the data files in apps/bezgelor_data/priv/data.

Read: designed_spawns.json, designed_scenery.json, designed_live_event_spawns.json (every event), the targets of
designed_spawn_moves.json, and every unit with a creature and a position in instances/*.json (spawns, doors,
entrances, totems). Not read: the captured world (creature_spawns.json) and the client's own rows.
"""

import glob
import json
import os
import subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = 'apps/bezgelor_data/priv/data/'
FILES = ['designed_spawns.json', 'designed_scenery.json', 'designed_live_event_spawns.json',
         'designed_spawn_moves.json']


def working_tree(root=ROOT):
    """A reader of the files as they are on disk: (relative path) -> parsed JSON, or None."""
    def read(path):
        full = os.path.join(root, path)
        return json.load(open(full)) if os.path.exists(full) else None

    def listing():
        return sorted(os.path.relpath(p, root) for p in glob.glob(os.path.join(root, DATA, 'instances', '*.json')))
    return read, listing


def at_commit(ref, root=ROOT):
    """A reader of the files as they were at git commit `ref`."""
    def read(path):
        r = subprocess.run(['git', '-C', root, 'show', '%s:%s' % (ref, path)], capture_output=True, text=True)
        return json.loads(r.stdout) if r.returncode == 0 else None

    def listing():
        r = subprocess.run(['git', '-C', root, 'ls-tree', '--name-only', ref, DATA + 'instances/'],
                           capture_output=True, text=True, check=True)
        return sorted(p for p in r.stdout.split() if p.endswith('.json'))
    return read, listing


def _creature(value):
    if isinstance(value, int):
        return value
    if isinstance(value, dict):
        ids = [v for v in value.values() if isinstance(v, int)]
        return value.get('normal') if isinstance(value.get('normal'), int) else (ids[0] if ids else None)
    return None


def _position(value):
    if isinstance(value, (list, tuple)) and len(value) == 3 and all(isinstance(v, (int, float)) for v in value):
        return [float(v) for v in value]
    return None


def _unit(source, n, world, creature, pos, label='', prop=None):
    return {'id': '%s#%d' % (source, n), 'source': source, 'world': world, 'creature': creature,
            'pos': pos, 'label': label, 'prop': prop}


def _spawns(source, rows):
    out = []
    for n, s in enumerate(rows or []):
        pos = _position(s.get('position'))
        if pos and isinstance(s.get('world_id'), int):
            out.append(_unit(source, n, s['world_id'], _creature(s.get('creature_id')), pos, s.get('label') or '',
                             s.get('active_prop_id')))
    return out


def _instance(source, doc):
    """Every dict with a creature and a position, in the world of the nearest enclosing `world_id`."""
    out = []

    def walk(node, world):
        if isinstance(node, dict):
            world = node['world_id'] if isinstance(node.get('world_id'), int) else world
            pos, creature = _position(node.get('position')), _creature(node.get('creature_id'))
            if pos and creature and world:
                label = node.get('id') or node.get('name') or node.get('label') or ''
                out.append(_unit(source, len(out), world, creature, pos, str(label)))
            for key, value in node.items():
                if key != 'position':
                    walk(value, world)
        elif isinstance(node, list):
            for value in node:
                walk(value, world)
    walk(doc, None)
    return out


def collect(reader):
    """All units the project places (`prop`: the world prop it is drawn in place of, if any), from `reader` (working_tree() or at_commit(ref))."""
    read, listing = reader
    out = []
    spawns = read(DATA + 'designed_spawns.json') or {}
    out += _spawns('designed_spawns', spawns.get('spawns'))
    out += _spawns('designed_scenery', (read(DATA + 'designed_scenery.json') or {}).get('spawns'))
    events = (read(DATA + 'designed_live_event_spawns.json') or {}).get('events') or {}
    for event in sorted(events):
        out += _spawns('live_event:' + event, (events[event] or {}).get('spawns'))
    moves = (read(DATA + 'designed_spawn_moves.json') or {}).get('moves') or []
    out += _spawns('spawn_moves', [dict(m, position=m.get('to')) for m in moves])
    for path in listing():
        out += _instance('instances/' + os.path.basename(path), read(path))
    return out


def key(unit):
    """What identifies a placement across commits: world, creature and position to the centimetre."""
    return (unit['world'], unit['creature'], tuple(round(v, 2) for v in unit['pos']))
