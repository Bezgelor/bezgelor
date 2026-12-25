"""The units the project places itself, from the data files in apps/bezgelor_data/priv/data.

Read: designed_spawns.json, designed_scenery.json, crashed_ships.json, designed_live_event_spawns.json (every event), the targets of
designed_spawn_moves.json, the events' decoration of the capitals (designed_live_event_plugs.json), and every unit
with a creature and a position in instances/*.json (spawns, doors, entrances, totems). Not checked: the captured world
(creature_spawns.json, read only for the map props its units are bound to) and the client's own rows.
"""

import glob
import json
import os
import subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = 'apps/bezgelor_data/priv/data/'
FILES = ['designed_spawns.json', 'designed_scenery.json', 'crashed_ships.json', 'designed_live_event_spawns.json',
         'designed_spawn_moves.json', 'designed_live_event_plugs.json']
EDGE = 7.0         # a decoration this near a unit counts for it (geometry.R)
SAME_PLACE = 0.05  # how BezgelorWorld.LiveEvents.Plugs.place/2 tells a unit by its place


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


def _unit(source, n, world, creature, pos, label='', row=None, retail=False):
    """`keep_height`: the server sends the unit at its own height (BezgelorWorld.DesignedSpawns: a museum's display
    too). `tipped`: with a pitch or a roll, which makes it a Free unit for the client. `on_prop`: the client draws it in
    place of a prop of its own map (`active_prop_id`). `prop`: that prop, or the one it is set into (`in_prop`)."""
    row = row or {}
    return {'id': '%s#%d' % (source, n), 'source': source, 'world': world, 'creature': creature,
            'pos': pos, 'label': label,
            'keep_height': row.get('keep_height') is True or row.get('role') == 'display',
            'tipped': bool(row.get('pitch') or row.get('roll')),
            'on_prop': isinstance(row.get('active_prop_id'), int) and row['active_prop_id'] > 0,
            'prop': row.get('active_prop_id') or row.get('in_prop'), 'retail': retail}


def _retail_height(node):
    """Whether a unit hangs where retail had it: a place seen in retail (`reference`), sent at its own height
    (`keep_height`), and that height not one we worked out ourselves (`height` says so)."""
    return bool(node.get('keep_height')) and node.get('provenance') == 'reference' and not node.get('height')


def _spawns(source, rows):
    out = []
    for n, s in enumerate(rows or []):
        pos = _position(s.get('position'))
        if pos and isinstance(s.get('world_id'), int):
            out.append(_unit(source, n, s['world_id'], _creature(s.get('creature_id')), pos, s.get('label') or '', s))
    return out


def _captured(doc):
    """The captured units, read only for the map props they are bound to."""
    return [u for zone in (doc or {}).get('zone_spawns') or []
            for u in _spawns('captured', [dict(s, world_id=zone.get('world_id'))
                                          for s in zone.get('creature_spawns') or [] if s.get('active_prop_id')])]


def _instance(source, doc):
    """Every dict with a creature and a position, in the world of the nearest enclosing `world_id`."""
    out = []

    def walk(node, world):
        if isinstance(node, dict):
            world = node['world_id'] if isinstance(node.get('world_id'), int) else world
            pos, creature = _position(node.get('position')), _creature(node.get('creature_id'))
            if pos and creature and world:
                label = node.get('id') or node.get('name') or node.get('label') or ''
                out.append(_unit(source, len(out), world, creature, pos, str(label), node, _retail_height(node)))
            for key, value in node.items():
                if key != 'position':
                    walk(value, world)
        elif isinstance(node, list):
            for value in node:
                walk(value, world)
    walk(doc, None)
    return out


def plug_rows(reader, event):
    """The rows of designed_live_event_plugs.json of an event."""
    events = (reader[0](DATA + 'designed_live_event_plugs.json') or {}).get('events') or {}
    return (events.get(event) or {}).get('plugs') or []


def decorated(units, plugs):
    """An event's units as they stand with its plugs up (BezgelorWorld.LiveEvents.Plugs.place/2): those in a plug's
    way are moved or gone, and each unit of the world has the plugs to be judged with."""
    moves = [(p['world_id'], u) for p in plugs for u in p.get('units') or []]
    out = []
    for unit in units:
        mine = [p for p in plugs if p['world_id'] == unit['world']]
        for world, move in moves:
            if (world == unit['world'] and move['creature_id'] == unit['creature']
                    and all(abs(a - b) <= SAME_PLACE for a, b in zip(move['at'], unit['pos']))):
                unit = None if move.get('gone') else dict(unit, pos=_position(move['to']))
                break
        if unit:
            out.append(dict(unit, plugs=mine) if mine else unit)
    return out


def collect(reader):
    """All units the project places, from `reader` (working_tree() or at_commit(ref)). `prop` is the map prop a unit
    is drawn in place of or set into, if any: its own `active_prop_id` or `in_prop`, or that of the scenery or captured unit it names (the
    `entrances` of an instance repeat the creature and position of a unit that stands elsewhere in our data)."""
    read, listing = reader
    out = []
    spawns = read(DATA + 'designed_spawns.json') or {}
    out += _spawns('designed_spawns', spawns.get('spawns'))
    out += _spawns('designed_scenery', (read(DATA + 'designed_scenery.json') or {}).get('spawns'))
    out += _spawns('crashed_ships', (read(DATA + 'crashed_ships.json') or {}).get('spawns'))
    events = (read(DATA + 'designed_live_event_spawns.json') or {}).get('events') or {}
    for event in sorted(events):
        out += decorated(_spawns('live_event:' + event, (events[event] or {}).get('spawns')),
                         plug_rows(reader, event))
    moves = (read(DATA + 'designed_spawn_moves.json') or {}).get('moves') or []
    out += _spawns('spawn_moves', [dict(m, position=m.get('to')) for m in moves])
    for path in listing():
        out += _instance('instances/' + os.path.basename(path), read(path))
    bound = {key(u): u['prop'] for u in _captured(read(DATA + 'creature_spawns.json')) + out if u['prop']}
    return [dict(u, prop=u['prop'] or bound.get(key(u))) for u in out]


def key(unit):
    """What identifies a placement across commits: world, creature and position to the centimetre, and the event
    decoration laid where it stands."""
    x, _, z = unit['pos']
    laid = tuple((p['socket_id'], p['plug_id'], p['flags']) for p in unit.get('plugs') or []
                 if p['area'][0] - EDGE <= x <= p['area'][2] + EDGE and p['area'][1] - EDGE <= z <= p['area'][3] + EDGE)
    return (unit['world'], unit['creature'], tuple(round(v, 2) for v in unit['pos']), laid)


def changed(now, before):
    """The units of `now` that `before` does not have at the same place, bound to the same map prop and with a height of
    the same standing (seen in retail or not)."""
    known = {(key(u), u['prop'], u.get('retail')) for u in before}
    return [u for u in now if (key(u), u['prop'], u.get('retail')) not in known]
