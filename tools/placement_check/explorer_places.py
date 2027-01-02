#!/usr/bin/env python3
"""Which places of the Explorer's vistas, areas and caches (and the Settler's caches) can be walked to?

The client offers its Place button within a quarter of a place's radius (WildStar64.exe 0x14056fbe0). Retail
led to some of the places over platforms that a hidden switch opens, and the server has few of those. For each
place this reads the ground, the props and the buildings around it from the client archive, looks for a spot a
player can stand on that near, and follows the walkable ground outward from it: steps of at most UP metres up
on the way in, any way down, gaps of at most GAP metres. UP is within a double jump (the client's JumpHeight is
2.5, so 5). It prints the WorldLocation2 of every place that nothing connects with ground REACH metres away,
with its missions. `BezgelorWorld.Path.Explorer` counts
those places when the player arrives (`@no_way`).

    export WILDSTAR_CLIENT_INDEX=/path/to/Patch/ClientData.index
    python3 -I tools/placement_check/explorer_places.py --jobs 2

Needs NumPy and the tables extracted from the client (BEZGELOR_DATA_DIR). Writes nothing.

It cannot tell a way that only a jump pad, a lift or a taxi gives, and it takes ground that is steep but can be
slid over for closed, so a place it names may have a way after all. A plateau wider than REACH counts as open.
"""
import argparse
import collections
import heapq
import json
import math
import os
import sys
from concurrent.futures import ProcessPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import numpy as np  # noqa: E402

from geometry import HEAD, Geometry, Patch  # noqa: E402

UP, GAP, REACH, HEIGHT = 4.5, 5, 45, 60
KINDS = {3, 15, 27}  # PathMissionTypeEnum: area, vista, cache


def rows(name, key):
    base = os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(
        os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor', 'data')
    with open(os.path.join(base, name)) as f:
        return json.load(f)[key]


def places():
    """{WorldLocation2 id: (world, position, radius, [mission ids])}"""
    nodes = collections.defaultdict(list)
    for n in rows('PathExplorerNode.json', 'pathexplorernode'):
        nodes[n['pathExplorerAreaId']].append(n['worldLocation2Id'])
    at = {}
    for m in rows('path_missions.json', 'pathmission'):
        if m['pathMissionTypeEnum'] in KINDS:
            for loc in nodes[m['objectId']]:
                at.setdefault(loc, []).append(m['ID'])
    return {w['ID']: (w['worldId'], (w['position0'], w['position1'], w['position2']), w['radius'], at[w['ID']])
            for w in rows('world_locations.json', 'worldlocation2') if w['ID'] in at and w['radius'] > 1e-5}


class Ground:
    """The heights a player can stand on, column by column (one metre apart) round a point."""

    def __init__(self, patch, origin):
        self.patch, self.origin, self.columns = patch, origin, {}

    def at(self, x, z):
        p = self.patch
        k, y = p.column(x, z)
        return sorted(float(y[i]) for i in np.flatnonzero(p.up[k] & p.tread[k])
                      if p.headroom(y, y[i]) >= HEAD and not p.inside(k, y, y[i] + 0.05))

    def column(self, a, b):
        if (a, b) not in self.columns:
            self.columns[a, b] = self.at(self.origin[0] + a, self.origin[2] + b)
        return self.columns[a, b]


def starts(ground, pos, near):
    """The columns next to a standing spot within `near` of `pos`, with the spot's height; nearest spot only."""
    step = min(max(near / 3, 0.1), 0.5)
    n, best = int(near / step) + 1, None
    for i in range(-n, n + 1):
        for j in range(-n, n + 1):
            x, z = pos[0] + i * step, pos[2] + j * step
            for y in ground.at(x, z):
                d = math.dist((x, y, z), pos)
                if d <= near and (best is None or d < best[0]):
                    best = (d, y, i * step, j * step)
    if best is None:
        return []
    _, y, dx, dz = best
    cells = [(round(dx) + a, round(dz) + b) for a in (-1, 0, 1) for b in (-1, 0, 1)]
    return [(a, b, h) for a, b in cells for h in ground.column(a, b) if y - h <= UP]


def verdict(geo, world, pos, radius):
    """'way', or why there is none."""
    if not geo.mapped(world):
        return 'the client has no map of the world'
    lo = [pos[0] - REACH - 2, pos[1] - HEIGHT, pos[2] - REACH - 2]
    hi = [pos[0] + REACH + 2, pos[1] + HEIGHT, pos[2] + REACH + 2]
    scene, names, _bad = geo.scene(world, lo, hi)
    if scene is None:
        return 'no ground read'
    ground = Ground(Patch(scene.faces, scene.ids, names), pos)
    todo = [(-math.hypot(a, b), a, b, y) for a, b, y in starts(ground, pos, radius / 4)]
    if not todo:
        return 'no spot to stand on within %.1f m' % (radius / 4)
    heapq.heapify(todo)
    done, far = {q[1:] for q in todo}, 0.0
    while todo:
        d, a, b, y = heapq.heappop(todo)
        far = max(far, -d)
        for i in range(-GAP, GAP + 1):
            for j in range(-GAP, GAP + 1):
                c, e = a + i, b + j
                away = math.hypot(c, e)
                if away >= REACH:
                    return 'way'
                for h in ground.column(c, e):
                    if y - h <= UP and (c, e, h) not in done:
                        done.add((c, e, h))
                        heapq.heappush(todo, (-away, c, e, h))
    return 'closed %d m from it' % far


def check(job):
    index, some = job
    out = []
    with Geometry(index) as geo:
        for loc, (world, pos, radius, missions) in some:
            try:
                why = verdict(geo, world, pos, radius)
            except Exception as e:  # noqa: BLE001  (a tile the archive cannot give: the place is not proven)
                why = 'not read: %r' % e
            out.append((loc, world, missions, why))
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--index', default=os.environ.get('WILDSTAR_CLIENT_INDEX'))
    ap.add_argument('--jobs', type=int, default=1)
    ap.add_argument('--place', type=int, action='append', help='only this WorldLocation2 (repeat)')
    args = ap.parse_args()
    if not args.index:
        ap.error('--index or WILDSTAR_CLIENT_INDEX is needed')
    todo = sorted(places().items())
    if args.place:
        todo = [t for t in todo if t[0] in args.place]
    parts = [(args.index, todo[i::args.jobs * 8]) for i in range(args.jobs * 8)]
    with ProcessPoolExecutor(args.jobs) as pool:
        found = sorted(r for part in pool.map(check, parts) for r in part)
    closed = [r for r in found if r[3] != 'way']
    for loc, world, missions, why in closed:
        print('%-6d world %-5d missions %-12s %s' % (loc, world, ','.join(map(str, missions)), why))
    print('%d of %d places: no way found' % (len(closed), len(found)))


if __name__ == '__main__':
    main()
