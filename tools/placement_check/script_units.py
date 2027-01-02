"""The units that the zone scripts and the housing plugs place from Elixir code, as units.py gives those of the data files.

script_units.exs reads the positions out of the source. What the source does not say is worked out here: the world a
script runs in, from what it is bound to, and the place of a housing plug's unit in the plug's own map.
"""

import io
import json
import math
import os
import shlex
import subprocess
import tarfile
import tempfile

import units as placed

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = 'apps/bezgelor_world/lib'
# A script bound to a creature runs where that creature stands. Where it stands in several worlds, the unit belongs to the
# one with the creature within this many metres of it.
NEAR = 500.0
CELL = 32.0             # metres of a map cell, counted from -32768 (World.tbl chunkBounds)
INVISIBLE = 21780       # Creature2DisplayInfo of the invisible man: the map draws the thing itself


class NoElixir(Exception):
    pass


def read(root):
    """The document of script_units.exs for the sources under `root`. ELIXIR names the command (default: elixir)."""
    command = shlex.split(os.environ.get('ELIXIR') or 'elixir')
    try:
        r = subprocess.run(command + [os.path.join(HERE, 'script_units.exs'), root], capture_output=True, text=True)
    except FileNotFoundError as e:
        raise NoElixir(str(e))
    if r.returncode:
        raise RuntimeError('script_units.exs: %s' % r.stderr.strip()[-2000:])
    return json.loads(r.stdout)


def read_commit(ref, root=placed.ROOT):
    """The same for the sources as they were at git commit `ref`."""
    tar = subprocess.run(['git', '-C', root, 'archive', ref, LIB], capture_output=True, check=True).stdout
    with tempfile.TemporaryDirectory() as tmp:
        tarfile.open(fileobj=io.BytesIO(tar)).extractall(tmp, filter='data')
        return read(tmp)


def homes(reader, units):
    """{creature: [(world, position)]} of everything our data places, the captured world included."""
    out = {}
    for zone in (reader[0](placed.DATA + 'creature_spawns.json') or {}).get('zone_spawns') or []:
        for s in zone.get('creature_spawns') or []:
            pos = placed._position(s.get('position'))
            if pos:
                out.setdefault(s.get('creature_id'), []).append((zone.get('world_id'), pos))
    for u in units:
        out.setdefault(u['creature'], []).append((u['world'], u['pos']))
    return out


def worlds(bound, pos, homes, events):
    """The worlds in which a script bound to `bound` places a unit at `pos`; [] when nothing tells."""
    if bound.get('map'):
        return bound['map']
    if bound.get('public_event'):
        return sorted({events[e] for e in bound['public_event'] if events.get(e)})
    stands = [home for c in bound.get('creature') or [] for home in homes.get(c, [])]
    every = {w for w, _ in stands}
    if len(every) > 1:
        every = {w for w, p in stands if math.dist(p, pos) <= NEAR}
    return sorted(every)


def collect(doc, homes, events):
    """(units, the spawns whose world or place the source does not tell) from a document of read()."""
    out, unknown = [], ['%s:%d: %s' % (_name(o['file']), o['line'], o['why']) for o in doc['open']]
    plugs_of = {}
    for n, u in enumerate(doc['plugs']):
        plugs_of.setdefault(u['creature'], set()).add(u['world'])
        out.append(_unit(u, n, u['world'], True))
    for n, u in enumerate(doc['units']):
        if u['plot']:
            found = sorted({w for c in u['bound'].get('creature') or [] for w in plugs_of.get(c, ())})
        else:
            found = worlds(u['bound'], u['position'], homes, events)
        out += [_unit(u, n, w, u['plot']) for w in found]
        if not found:
            unknown.append('%s:%d: world not known' % (_name(u['file']), u['line']))
    return out, sorted(set(unknown))


def _name(path):
    return path.split('/bezgelor_world/', 2)[-1]


def _unit(u, n, world, plot):
    name = _name(u['file'])
    row = {k: v for k, v in u['opts'].items() if not (k == 'active_prop_id' and v is True)}
    unit = placed._unit(name, n, world, u['creature'], list(u['position']), '', row)
    if u.get('line'):
        unit['id'] = '%s:%d' % (name, u['line'])
    return dict(unit, plot=plot, unseen=row.get('display_info') == INVISIBLE)


def lay_out(units, world_rows):
    """The units of housing plugs moved from their offset on the plot to the plug's own map: the middle and the ground of its cell.
    One whose plug has no cell stays away: there is nothing to stand on."""
    out = []
    for u in units:
        row = world_rows.get(u['world']) if u.get('plot') else None
        if row and row.get('chunkBounds02'):
            x, z = ((row['chunkBounds0%d' % a] + row['chunkBounds0%d' % (a + 2)]) / 2 * CELL - 32768 for a in (0, 1))
            ground = row['plugAverageHeight'] / 8 - 2048
            u = dict(u, pos=[round(x + u['pos'][0], 3), round(ground + u['pos'][1], 3), round(z + u['pos'][2], 3)])
        out.append(u)
    return out


def public_event_worlds(data):
    """{PublicEvent id: its world} from the tables extracted from the client."""
    path = os.path.join(data, 'public_events.json')
    return {r['ID']: r['worldId'] for r in json.load(open(path))['publicevent']} if os.path.exists(path) else {}
