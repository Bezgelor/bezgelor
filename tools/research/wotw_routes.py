#!/usr/bin/env python3
"""The roads the two armies of War of the Wilds walk (world 1393), computed from the client's ground.

    WILDSTAR_CLIENT_INDEX=<install>/Patch/ClientData.index python3 -I tools/research/wotw_routes.py [--grid FILE] [--check]

1. The floor of the adventure's map on a 2 m grid: every tread of 45 degrees or less with 2.2 m of room above it, terrain and models (tools/placement_check/geometry.py).
2. For each pair of neighbouring places the way on foot that costs least: from cell to cell at a slope of at most 0.8, steep ground and cells beside an edge cost more.
   Two places are neighbours when no third one lies on the way between them.
3. Those ways joined into one network and straightened, as long as the straight line stays on the floor (0.5 m steps, 0.5 m of height).

It writes tools/research/wotw_routes.json (`points`, and `lines` of point numbers), which wotw.py puts into war-of-the-wilds.json. `--grid` keeps step 1 in a file
between runs; `--check` walks the lines of the written file over the floor and says whether a place is off the network, without writing.
"""
import heapq
import json
import math
import os
import pickle
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
OUT = os.path.join(HERE, 'wotw_routes.json')
DOC = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/instances/war-of-the-wilds.json')
WORLD, CELL, TILE = 1393, 2.0, 32
X0, X1, Z0, Z1 = 3890, 5090, -5860, -5250
STEPS = [(1, 0), (0, 1), (-1, 0), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]


def floor_grid(index):
    """{(i, j): [heights]} of the walkable floor, i and j counted from X0 and Z0."""
    sys.path.insert(0, os.path.join(ROOT, 'tools/placement_check'))
    import numpy as np
    from geometry import Geometry, _bary
    grid = {}
    with Geometry(index) as g:
        for x in range(X0, X1, TILE):
            for z in range(Z0, Z1, TILE):
                scene, _names, _bad = g.scene(WORLD, np.array([x - 1, -900., z - 1]), np.array([x + TILE + 1, -560., z + TILE + 1]))
                if scene is None:
                    continue
                f = scene.faces
                n = np.cross(f[:, 1] - f[:, 0], f[:, 2] - f[:, 0])
                tread = n[:, 1] >= (np.linalg.norm(n, axis=1) + 1e-12) * math.cos(math.radians(45))
                lo, hi = f.min(1), f.max(1)
                for i in range(int(TILE / CELL)):
                    cx = x + i * CELL + CELL / 2
                    mx = (lo[:, 0] <= cx) & (hi[:, 0] >= cx)
                    for j in range(int(TILE / CELL)):
                        cz = z + j * CELL + CELL / 2
                        m = mx & (lo[:, 2] <= cz) & (hi[:, 2] >= cz)
                        if not m.any():
                            continue
                        inside, h = _bary(f[m], cx, cz)
                        if not inside.any():
                            continue
                        hs, ts = h[inside], tread[m][inside]
                        floors = [float(y) for y in sorted(set(np.round(hs[ts], 2))) if not ((hs > y + 0.4) & (hs < y + 2.2)).any()]
                        if floors:
                            grid[(int((x - X0) / CELL) + i, int((z - Z0) / CELL) + j)] = floors
    return grid


def cell(x, z):
    return int((x - X0) // CELL), int((z - Z0) // CELL)


def centre(n, y):
    return X0 + n[0] * CELL + CELL / 2, y, Z0 + n[1] * CELL + CELL / 2


class Floor:
    def __init__(self, grid):
        self.grid = grid
        self.y = {(i, j, k): y for (i, j), ys in grid.items() for k, y in enumerate(ys)}
        self.next = {n: list(self._around(n)) for n in self.y}
        self.free = {n: len({m[:2] for m, _, _ in v}) for n, v in self.next.items()}

    def _around(self, n):
        i, j, k = n
        for a, b in STEPS:
            for kk, yy in enumerate(self.grid.get((i + a, j + b), ())):
                d = CELL * math.hypot(a, b)
                if abs(yy - self.y[n]) <= 0.8 * d + 0.2:
                    yield (i + a, j + b, kk), d, abs(yy - self.y[n])

    def near(self, p):
        """The floor cell a place stands on (or the nearest one)."""
        i0, j0 = cell(p[0], p[2])
        found = []
        for i in range(i0 - 4, i0 + 5):
            for j in range(j0 - 4, j0 + 5):
                for k, y in enumerate(self.grid.get((i, j), ())):
                    q = centre((i, j), y)
                    found.append((math.dist((q[0], q[2]), (p[0], p[2])) + 3 * abs(y - p[1]) + (0 if self.free[(i, j, k)] >= 8 else 2), (i, j, k)))
        return min(found)[1]

    def ways(self, start):
        cost, back, heap = {start: 0.0}, {}, [(0.0, start)]
        while heap:
            c, n = heapq.heappop(heap)
            if c > cost[n]:
                continue
            for m, d, dy in self.next[n]:
                if self.free[m] < 5:
                    continue
                e = c + d * (1 + 4 * (dy / d) ** 2) * (1 + 0.35 * (8 - self.free[m]))
                if e < cost.get(m, 1e18):
                    cost[m], back[m] = e, n
                    heapq.heappush(heap, (e, m))
        return cost, back

    def on_floor(self, a, b, tolerance=0.5):
        """Does the straight line from a to b stay on the floor?"""
        steps = max(1, int(math.dist(a, b) / 0.5))
        for s in range(steps + 1):
            t = s / steps
            x, y, z = (a[c] + (b[c] - a[c]) * t for c in range(3))
            if not any(abs(self.height(x, z, k) - y) <= tolerance for k in self.floors(x, z)):
                return False
        return True

    def floors(self, x, z):
        i, j = cell(x, z)
        return [(i, j, k) for k in range(len(self.grid.get((i, j), ())))]

    def height(self, x, z, n):
        """The floor under (x, z): the cell's height and its neighbours' on that side, blended."""
        cx, y, cz = centre(n[:2], self.y[n])
        out = y
        for axis, d in ((0, x - cx), (1, z - cz)):
            step = (int(math.copysign(1, d)), 0) if axis == 0 else (0, int(math.copysign(1, d)))
            for m, _, _ in self.next[n]:
                if (m[0] - n[0], m[1] - n[1]) == step:
                    out += (self.y[m] - y) * abs(d) / CELL
                    break
        return out


def places():
    """The places the armies walk between, by name (war-of-the-wilds.json)."""
    p = json.load(open(DOC))['adventure']['places']
    out = {'skeech totem': p['skeech_base']['totem'], 'skeech spawn': p['skeech_base']['spawn'], 'gate': p['village_gate'], 'lair': p['moodie_base']['spawn'], 'champions': p['moodie_base']['champions'],
           'start': p['start']}
    out.update({'point %d' % t['index']: t['position'] for t in p['totems']})
    out.update({'shrine %s' % k: s['position'] for k, s in p['shrines'].items()})
    return out


def network(floor):
    pts = places()
    at = {k: floor.near(p) for k, p in pts.items()}
    names = sorted(pts)
    ways = {k: floor.ways(at[k]) for k in names}
    cost = {(a, b): ways[a][0].get(at[b], 1e18) for a in names for b in names}
    edges = {}
    for a in names:
        for b in names:
            if a >= b or cost[a, b] >= 1e18:
                continue
            # (a third place lies on the way when it is nearer to both than they are to each other, and no detour)
            if any(c not in (a, b) and max(cost[a, c], cost[c, b]) < cost[a, b] and cost[a, c] + cost[c, b] < 1.08 * cost[a, b] for c in names):
                continue
            n, back = at[b], ways[a][1]
            while n in back:
                m = back[n]
                edges.setdefault(n, set()).add(m)
                edges.setdefault(m, set()).add(n)
                n = m
    keep = {n for n, v in edges.items() if len(v) != 2} | set(at.values())
    chains, seen = [], set()
    for n in sorted(keep & set(edges)):
        for m in sorted(edges[n]):
            if (n, m) in seen:
                continue
            chain = [n, m]
            seen.update({(n, m), (m, n)})
            while chain[-1] not in keep:
                nxt = next(q for q in edges[chain[-1]] if q != chain[-2])
                seen.update({(chain[-1], nxt), (nxt, chain[-1])})
                chain.append(nxt)
            chains.append(chain)
    points, number, lines = [], {}, []

    def num(n):
        if n not in number:
            number[n] = len(points)
            x, y, z = centre(n[:2], floor.y[n])
            points.append([x, round(y, 2), z])
        return number[n]

    for chain in chains:
        line, i = [chain[0]], 0
        while i < len(chain) - 1:
            j = next((j for j in range(len(chain) - 1, i + 1, -1) if floor.on_floor(centre(chain[i][:2], floor.y[chain[i]]), centre(chain[j][:2], floor.y[chain[j]]))), i + 1)
            line.append(chain[j])
            i = j
        lines.append([num(n) for n in line])
    return {'points': points, 'lines': lines}


def check(net, floor):
    pts, bad = net['points'], []
    for line in net['lines']:
        for a, b in zip(line, line[1:]):
            if math.dist(pts[a][::2], pts[b][::2]) > 3 and not floor.on_floor(pts[a], pts[b], 0.6):
                bad.append('off the floor between %s and %s' % (pts[a], pts[b]))
    for name, p in places().items():
        d = min(math.dist((p[0], p[2]), (q[0], q[2])) for q in pts)
        if d > 6:
            bad.append('%s is %.1f m from the network' % (name, d))
    group = list(range(len(pts)))

    def root(i):
        while group[i] != i:
            i = group[i]
        return i

    for line in net['lines']:
        for a, b in zip(line, line[1:]):
            group[root(a)] = root(b)
    if len({root(i) for i in range(len(pts))}) > 1:
        bad.append('the network is in pieces')
    return bad


def main():
    args = sys.argv[1:]
    cache = args[args.index('--grid') + 1] if '--grid' in args else None
    if cache and os.path.exists(cache):
        grid = pickle.load(open(cache, 'rb'))
        grid = grid[3] if isinstance(grid, tuple) else grid
    else:
        grid = floor_grid(os.environ['WILDSTAR_CLIENT_INDEX'])
        if cache:
            pickle.dump(grid, open(cache, 'wb'))
    floor = Floor(grid)
    net = json.load(open(OUT)) if '--check' in args else network(floor)
    bad = check(net, floor)
    if '--check' not in args:
        with open(OUT, 'w') as f:
            json.dump(net, f, separators=(',', ':'))
            f.write('\n')
    print('%d points, %d lines, %d legs' % (len(net['points']), len(net['lines']), sum(len(x) - 1 for x in net['lines'])))
    print('\n'.join(bad) or 'every leg is on the floor')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
