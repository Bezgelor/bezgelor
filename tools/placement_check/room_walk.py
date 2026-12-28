#!/usr/bin/env python3
"""Walks an instance on the client's own geometry: from every room's start to each of its bosses.

    WILDSTAR_CLIENT_INDEX=.../ClientData.index python3 -I tools/placement_check/room_walk.py ultimate-protogames
        [--room KEY] [--file OTHER.json] [--json OUT.json]

Reads apps/bezgelor_data/priv/data/instances/<slug>.json. An instance with `routes.rooms` is walked room by room;
any other one from its start (`entrances`) to the first encounter's place, and from each to the next, in the order of the
document's spawns; a leg longer than 700 m as the crow flies is named and left out (a lift, a teleporter). It prints the height of a start over the floor,
how many of eight spots 2 m round it a player can stand on, whether a player can walk 12 m away from it, and whether a
walking body reaches each goal (the bosses in order, the places of a wave's creatures).

A door of the client's map (a prop with a shut and an open shape) is shut unless a unit of the instance document is
bound to it (`active_prop_id` of a spawn or of `doors`). A bound prop with only one shape counts as gone: whether the
client really lets go of it can be seen only in the client. A door that opens during the run counts as open. The walk
knows no jump, lift or teleporter, so outside `routes.rooms` "no way" is a question, not a verdict.
Exit 0: every goal is reached. Exit 1: at least one is not.
"""

import argparse
import collections
import heapq
import json
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(os.path.dirname(HERE), 'traversal')]

import numpy as np  # noqa: E402

import ground  # noqa: E402
from geometry import HEAD, Geometry, Patch, look  # noqa: E402
from placements import nearby  # noqa: E402
from structures import _path, _sectors  # noqa: E402
from walk import Scene  # noqa: E402
from world_geometry import _BAD_DATA, _nearby_mesh  # noqa: E402

DATA = os.path.join(os.path.dirname(os.path.dirname(HERE)), 'apps/bezgelor_data/priv/data/instances')
DOOR = re.compile('door|gate|fence|forcefield|wall')   # a prop with several shapes and such a name is a door
GRIDS = (1.5, 1.0, 0.5)   # meters between the spots tried; a finer grid only when the coarser one finds no way
NEAR, LEVEL = 2.5, 3.0    # a goal is reached this close to it (seen from above), and this close in height
FLOAT = 0.6               # a start may stand this far over its floor (a step down) ...
SUNK = 0.5                # ... or this far under it (the client lifts a body out of the ground)
BULKY = 9.0               # a boss who stands in a prop (a pot, a machine) is reached at its edge
RING = 12.0               # a player must get this far from the start: a room may begin when one leaves the starter ring
SPOTS = 15000
FAR = 700.0               # a longer leg is not walked: another island, or a scene too large for this machine
CRACK = 0.1               # two floor pieces of the map may leave a gap this thin on either side of a point: a foot does not fall in
DOORS = 250.0
PAD = (45, 45, 45)


def scene(geometry, world, lower, upper, bound):
    """The scene of a box with the doors standing as described above, and the names of its sources."""
    lower, upper = np.asarray(lower, float), np.asarray(upper, float)
    meshes, ids, names, doors, bad, props = [], [], {}, set(), [], set()

    def add(mesh, src):
        if len(mesh):
            meshes.append(mesh)
            ids.append(np.full(len(mesh), src, dtype=np.int64))

    def model(uid, name, transforms):
        names[uid] = name
        states = geometry._asset(name)
        if len(states) > 1:
            if DOOR.search(name):
                doors.add(uid)
            add(_nearby_mesh(states[1 if uid in bound else 0], transforms, lower, upper), uid)
        elif uid not in bound:
            add(_nearby_mesh(states[0], transforms, lower, upper), uid)

    for (x, z), path in geometry.maps.tiles(world).items():
        x0, z0 = (x - 64) * 512, (z - 64) * 512
        if x0 > upper[0] or x0 + 512 < lower[0] or z0 > upper[2] or z0 + 512 < lower[2]:
            continue
        data = geometry._asset(path)
        add(ground.faces(data, x, z, lower, upper), 0)
        props.update(nearby(data, lower, upper))

    for p in sorted(props, key=lambda p: (p.uid, p.path, p.transforms)):
        try:
            if p.path.endswith('.m3'):
                model(p.uid, p.path, p.transforms)
                continue
            try:
                sectors, dressing = geometry._resolve(p.path, p.dressing)
            except ValueError as e:
                if 'unlisted dressing' not in str(e):
                    raise
                # the building itself (its floors and walls), without its furniture
                root = _path(geometry._read(p.path), 0x50, 0x28, '.i3')
                sectors, dressing = _sectors(geometry._read(root), root), []
                bad.append((p.path, 'without its furniture'))
            names[-p.uid] = p.path
            for sector in sectors:
                add(_nearby_mesh(geometry._asset(sector)[0], p.transforms, lower, upper), -p.uid)
            for uid, name, scale, pos, quat in dressing:
                model((uid << 32) | p.uid, name, ((scale, pos, quat), *p.transforms))
        except _BAD_DATA as e:
            bad.append((p.path, str(e)))
    s = Scene(np.concatenate(meshes), np.concatenate(ids), lower, upper)
    return s, Patch(s.faces, s.ids, names), doors, bad


def standable(patch, pos):
    seen = look(patch, pos)
    if seen['floor'] is None or seen['inside'] or abs(seen['floor'] - pos[1]) > 1.5:
        return False
    k, y = patch.column(pos[0], pos[2])
    return patch.headroom(y, seen['floor']) >= HEAD


def stride(s, a, b, y):
    """One straight step of the walk from a to b (x, z) at height y: (the height at b or None, what stopped it)."""
    r, points = s.project([a, b], start_y=y)
    if r.status == 'clear':
        return points[-1][1], None
    if r.reason not in ('step', 'no walkable surface'):
        return None, r.source
    # The point without a floor may be a crack between two pieces of the floor: go up to it, and on behind it.
    length = math.dist(a, b)
    d = ((b[0] - a[0]) / length, (b[1] - a[1]) / length)
    along = (r.position[0] - a[0]) * d[0] + (r.position[2] - a[1]) * d[1]

    def on(m):
        return a[0] + d[0] * m, a[1] + d[1] * m

    if along > CRACK:
        r1, points = s.project([a, on(along - CRACK)], start_y=y)
        if r1.status != 'clear':
            return None, r.source
        y = points[-1][1]
    beyond = along + CRACK
    r2, points = s.project([on(beyond), b if beyond < length - 0.01 else on(beyond + CRACK)], start_y=y)
    if r2.status != 'clear' or abs(points[0][1] - y) > 2 * CRACK:
        return None, r.source
    return points[-1][1], None


def walk(s, patch, start, goal, grid, near=NEAR):
    """A best-first walk on a grid. {reached, meters, nearest, spots, end: the last or nearest spot, stops: what stood in the way}"""
    floor = look(patch, (start[0], start[1] + 0.5, start[2]))['floor']
    out = {'reached': False, 'grid': grid, 'spots': 0, 'nearest': None, 'meters': None, 'stops': {}, 'end': start}
    if floor is None:
        return out

    def at(c):
        return start[0] + c[0] * grid, start[2] + c[1] * grid

    def away(c):
        return math.dist(at(c), (goal[0], goal[2]))

    seen, back, stops, nearest, best = {(0, 0): floor}, {}, collections.Counter(), 1e9, (0, 0)
    heap = [(away((0, 0)), (0, 0))]
    while heap and out['spots'] < SPOTS:
        d, c = heapq.heappop(heap)
        out['spots'] += 1
        if abs(seen[c] - goal[1]) < LEVEL:
            if d < nearest:
                nearest, best = d, c
            if d < near:
                out['end'] = (at(c)[0], seen[c], at(c)[1])
                meters = 0
                while c in back:
                    meters, c = meters + grid, back[c]
                out.update(reached=True, meters=round(meters), nearest=round(d, 1))
                return out
        for step in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            n = (c[0] + step[0], c[1] + step[1])
            if n in seen:
                continue
            y, source = stride(s, at(c), at(n), seen[c])
            if y is None:
                if source:
                    stops[source] += 1
                continue
            seen[n], back[n] = y, c
            heapq.heappush(heap, (away(n), n))
    out.update(nearest=None if nearest == 1e9 else round(nearest, 1), stops=dict(stops.most_common(8)), whole=not heap,
               end=(at(best)[0], seen[best], at(best)[1]))
    return out


def leaves(s, patch, start):
    """Whether a player can walk RING meters away from the start."""
    return any(walk(s, patch, start, (start[0] + 3 * RING * math.cos(a * math.pi / 4), start[1], start[2] + 3 * RING * math.sin(a * math.pi / 4)),
                    1.5, 2 * RING)['reached'] for a in range(8))


def legs(doc):
    """[(name, start, [(goal, place, whether the group walks on from there)])]"""
    places = {s['encounter']: s['position'] for s in doc['spawns'] if s.get('encounter')}
    rooms = (doc.get('routes') or {}).get('rooms')
    if not (isinstance(rooms, dict) and all(isinstance(r, dict) and r.get('start') and 'bosses' in r for r in rooms.values())):
        stops = [('start', e['position']) for e in doc['entrances'] if e.get('kind') == 'start' and e.get('world_id') == doc['world_id']][:1]
        stops += list(places.items())
        out = []
        for (a, here), (b, there) in zip(stops, stops[1:]):
            if math.dist(here, there) > FAR:
                print(f'{a} to {b}: {math.dist(here, there):.0f} m apart, not walked')
            else:
                out.append((a, here, [(b, there, False)]))
        return out
    out = []
    for key, cfg in rooms.items():
        goals = [(b['enc'], places[b['enc']], True) for b in cfg['bosses']]
        goals += [(f'wave {i + 1}.{j + 1}', p, False) for i, w in enumerate(cfg.get('waves') or []) for j, p in enumerate(w.get('at') or [])]
        out.append((key, cfg['start'], goals or [('center', cfg['center'], True)]))
    return out


def leg(geometry, doc, name, start, goals):
    opened = {d['active_prop_id']: d['position'] for d in [*doc['spawns'], *(doc.get('doors') or [])] if d.get('active_prop_id')}
    bound = set(opened)
    # a way may lead round a building: the scene takes in the doors that the document opens near here
    box = np.array([start] + [p for _, p, _ in goals] + [p for p in opened.values() if math.dist(p, start) < DOORS], float)
    s, patch, doors, bad = scene(geometry, doc['world_id'], box.min(0) - PAD, box.max(0) + PAD, bound)
    floor = look(patch, start)['floor']
    over = None if floor is None else round(start[1] - floor, 2)
    ring = sum(standable(patch, (start[0] + 2 * math.cos(a * math.pi / 4), start[1] + 0.3, start[2] + 2 * math.sin(a * math.pi / 4))) for a in range(8))
    out = {'room': name, 'start': start, 'floor': None if floor is None else round(floor, 2), 'over_floor': over, 'free_spots_of_8': ring,
           'stands': over is not None and -SUNK <= over <= FLOAT, 'leaves_ring': leaves(s, patch, start),
           'bound': sorted(i for i in bound if i in patch.names), 'goals': []}
    here = start
    for goal, place, move_on in goals:
        for grid in GRIDS:
            w = walk(s, patch, here, place, grid)
            w['edge'] = not w['reached'] and w['nearest'] is not None and w['nearest'] <= BULKY
            if w['reached'] or w['edge']:
                break
        w['stops'] = {f"{patch.name(i)} {i}{' (door, shut)' if i in doors and i not in bound else ''}": n for i, n in w['stops'].items()}
        out['goals'].append({'goal': goal, **w})
        # the next boss of the room comes when this one is down: the group walks on from where it reached him
        if move_on:
            here = w['end']
    return out


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('slug')
    p.add_argument('--room', action='append')
    p.add_argument('--file', help='read this instance file instead')
    p.add_argument('--json')
    a = p.parse_args()
    with open(a.file or os.path.join(DATA, a.slug + '.json')) as f:
        doc = json.load(f)
    results = []
    with Geometry(os.environ['WILDSTAR_CLIENT_INDEX']) as g:
        for name, start, goals in legs(doc):
            if a.room and name not in a.room:
                continue
            r = leg(g, doc, name, start, goals)
            results.append(r)
            print(f"{name}: start {r['start']} floor {r['floor']} over it {r['over_floor']} m "
                  f"{'ok' if r['stands'] else 'NOT ON THE FLOOR'}, {r['free_spots_of_8']} of 8 spots free, "
                  f"{'can walk' if r['leaves_ring'] else 'CANNOT WALK'} {RING:.0f} m away, doors bound here {len(r['bound'])}")
            for w in r['goals']:
                print(f"   to {w['goal']}: " + (f"walks {w['meters']} m (grid {w['grid']})" if w['reached'] else
                      f"walks to within {w['nearest']} m, the edge of what it stands in (grid {w['grid']})" if w['edge'] else
                      f"NO WAY: nearest {w['nearest']} m, {w['spots']} spots{', all there are' if w.get('whole') else ''}; stopped by {w['stops']}"))
            sys.stdout.flush()
    if a.json:
        with open(a.json, 'w') as f:
            json.dump(results, f, indent=1)
    return 0 if all(r['stands'] and r['leaves_ring'] and all(w['reached'] or w['edge'] for w in r['goals']) for r in results) else 1


if __name__ == '__main__':
    sys.exit(main())
