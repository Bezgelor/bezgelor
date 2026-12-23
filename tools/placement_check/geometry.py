"""Where a placed unit stands in the client's collision geometry: the floor under it, the props it is inside
and the nearest spot a player can stand on.

The scene of a box is read from the client archive with the readers of tools/traversal (terrain, every placed
prop's collision mesh, every sector of every placed building layout with its props). Nothing is extracted or
written. Triangle source ids: 0 terrain, below 0 a layout's sector (-uid), above 0 a prop.
"""

import collections
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'traversal'))

import ground  # noqa: E402
from placements import nearby, placed  # noqa: E402
from walk import Scene  # noqa: E402
from world_geometry import WorldGeometry, _BAD_DATA, _nearby_mesh  # noqa: E402

# A unit's own floor is the highest upward surface at most STEP above its feet; HEAD is the headroom a standing
# spot needs; a surface is standable up to TREAD degrees; R is the radius of the triangles kept per unit.
STEP = 0.6
BURIED = 1.5      # a floor this close over a unit that has none under it: the unit is buried in it
HEAD = 1.8
TREAD = 45.0
R = 7.0


class Geometry(WorldGeometry):
    """The client archive (build 16042), for scenes of any world."""

    def mapped(self, world_id):
        return bool(self.maps.tiles(world_id))

    def scene(self, world_id, lower, upper):
        """The triangles of the box `lower`..`upper` of world `world_id`, and the names of their sources.
        Doors (several collision states, open and shut) are left out; any other model uses its first state.
        `origins` then holds where the map places each of those props (doors too): {id: (x, y, z)}."""
        self.origins = {}
        lower = np.asarray(lower, float)
        upper = np.asarray(upper, float)
        meshes, ids, names, bad = [], [], {}, []

        def add(mesh, src):
            if len(mesh):
                meshes.append(mesh)
                ids.append(np.full(len(mesh), src, dtype=np.int64))

        props = set()
        for (x, z), path in self.maps.tiles(world_id).items():
            x0, z0 = (x - 64) * 512, (z - 64) * 512
            if x0 > upper[0] or x0 + 512 < lower[0] or z0 > upper[2] or z0 + 512 < lower[2]:
                continue
            data = self._asset(path)
            add(ground.faces(data, x, z, lower, upper), 0)
            try:
                props.update(nearby(data, lower, upper))
            except _BAD_DATA as e:
                bad.append((path, str(e)))

        def model(uid, name, transforms):
            names[uid] = name
            try:
                self.origins[uid] = tuple(float(v) for v in placed(np.zeros(3), transforms))
            except _BAD_DATA:
                pass  # a rotation nobody can read: this prop has no known origin, its mesh is judged below
            try:
                states = self._asset(name)
            except _BAD_DATA as e:
                bad.append((name, str(e)))
                return
            try:
                if len(states) == 1 or 'door' not in name:
                    add(_nearby_mesh(states[0], transforms, lower, upper), uid)
            except _BAD_DATA as e:
                bad.append((name, str(e)))

        for p in sorted(props, key=lambda p: (p.uid, p.path, p.transforms)):
            try:
                if p.path.endswith('.m3'):
                    model(p.uid, p.path, p.transforms)
                    continue
                sectors, dressing = self._resolve(p.path, p.dressing)
                for sp in sectors:
                    names[-p.uid] = p.path
                    sector, = self._asset(sp)
                    add(_nearby_mesh(sector, p.transforms, lower, upper), -p.uid)
                for uid, name, scale, pos, quat in dressing:
                    model((uid << 32) | p.uid, name, ((scale, pos, quat), *p.transforms))
            except _BAD_DATA as e:
                bad.append((p.path, str(e)))
        if not meshes:
            return None, names, bad
        return Scene(np.concatenate(meshes), np.concatenate(ids), lower, upper), names, bad


def _bary(F, x, z):
    """Which faces of F (n, 3, 3) contain (x, z) seen from above, and their height there."""
    a, b, c = F[:, 0], F[:, 1], F[:, 2]
    d = (b[:, 2] - c[:, 2]) * (a[:, 0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (a[:, 2] - c[:, 2])
    ok = np.abs(d) > 1e-12
    d = np.where(ok, d, 1)
    l1 = ((b[:, 2] - c[:, 2]) * (x - c[:, 0]) + (c[:, 0] - b[:, 0]) * (z - c[:, 2])) / d
    l2 = ((c[:, 2] - a[:, 2]) * (x - c[:, 0]) + (a[:, 0] - c[:, 0]) * (z - c[:, 2])) / d
    l3 = 1 - l1 - l2
    e = -1e-7
    return ok & (l1 >= e) & (l2 >= e) & (l3 >= e), l1 * a[:, 1] + l2 * b[:, 1] + l3 * c[:, 1]


def _distance(p, F):
    """The distance from point p to each triangle of F."""
    a, b, c = F[:, 0], F[:, 1], F[:, 2]
    ab, ac = b - a, c - a
    n = np.cross(ab, ac)
    nn = np.maximum((n * n).sum(1), 1e-18)
    t = ((p - a) * n).sum(1) / nn
    q = p - n * t[:, None]
    # barycentric coordinates of the projection
    v0, v1, v2 = ab, ac, q - a
    d00, d01, d11 = (v0 * v0).sum(1), (v0 * v1).sum(1), (v1 * v1).sum(1)
    d20, d21 = (v2 * v0).sum(1), (v2 * v1).sum(1)
    den = np.maximum(d00 * d11 - d01 * d01, 1e-18)
    v = (d11 * d20 - d01 * d21) / den
    w = (d00 * d21 - d01 * d20) / den
    inside = (v >= 0) & (w >= 0) & (v + w <= 1)

    def seg(a, b):
        s = np.clip(((p - a) * (b - a)).sum(1) / np.maximum(((b - a) ** 2).sum(1), 1e-18), 0, 1)
        return np.linalg.norm(a + (b - a) * s[:, None] - p, axis=1)

    plane = np.where(inside, np.linalg.norm(q - p, axis=1), np.inf)
    return np.min([plane, seg(a, b), seg(b, c), seg(c, a)], axis=0)


class Patch:
    """The triangles near one unit."""

    def __init__(self, faces, ids, names):
        self.F, self.ids, self.names = faces, ids, names
        n = np.cross(faces[:, 1] - faces[:, 0], faces[:, 2] - faces[:, 0])
        length = np.linalg.norm(n, axis=1) + 1e-12
        self.up = n[:, 1] > 0
        self.tread = n[:, 1] >= length * math.cos(math.radians(TREAD)) - 1e-9
        self.lo, self.hi = faces.min(1), faces.max(1)

    def column(self, x, z):
        """The faces over or under (x, z), and their heights there."""
        k = np.flatnonzero((self.lo[:, 0] <= x) & (self.hi[:, 0] >= x) & (self.lo[:, 2] <= z) & (self.hi[:, 2] >= z))
        if not len(k):
            return k, np.empty(0)
        m, y = _bary(self.F[k], x, z)
        return k[m], y[m]

    def inside(self, k, y, at):
        """The props (and their height) inside which the point at height `at` lies: a ray straight up and a
        ray straight down both cross the prop's surface an odd number of times. One ray alone is fooled by a
        prop with doubled or inner faces (an odd count above a unit standing far below a platform); two odd
        counts also put the point between faces of the prop above and below it, within its bounds."""
        props = self.ids[k] > 0
        if not (props & (y > at)).any():
            return []

        def crossings(sel):
            # a ray through a shared edge or corner meets each triangle there: count each crossing height once
            return collections.Counter(i for i, _ in {(int(i), round(float(h), 4))
                                                      for i, h in zip(self.ids[k][sel], y[sel])})
        up, down = crossings(props & (y > at)), crossings(props & (y < at))
        out = []
        for i, n in up.items():
            if n % 2 and down.get(i, 0) % 2:
                ys = self.F[self.ids == i][:, :, 1]
                out.append((i, float(ys.max() - ys.min())))
        return out

    def headroom(self, y, at):
        above = y[y > at + 0.03]
        return float(above.min() - at) if len(above) else 99.0

    def name(self, i):
        return (self.names.get(i) or '?').split('/')[-1]


def look(patch, pos):
    """What is under and around a unit at `pos`: floor (or None), the floor's source, the props it is inside
    [(name, height)], the distance to the nearest prop surface."""
    x, y, z = pos
    k, hy = patch.column(x, z)
    below = patch.up[k] & (hy <= y + STEP)
    out = {'floor': None, 'floor_source': None, 'above': None}
    if below.any():
        j = int(np.argmax(np.where(below, hy, -1e9)))
        out['floor'] = float(hy[j])
        out['floor_source'] = int(patch.ids[k][j])
    else:
        # no floor under it: a surface a player could stand on just over its head means it is buried in it
        over = patch.up[k] & (hy > y + STEP) & (hy <= y + BURIED)
        if over.any():
            out['above'] = float(hy[over].min())
    out['inside'] = [(patch.name(i), h) for i, h in patch.inside(k, hy, y + 0.05)]
    near = np.flatnonzero((patch.ids > 0) & (patch.lo[:, 0] <= x + 3) & (patch.hi[:, 0] >= x - 3)
                          & (patch.lo[:, 2] <= z + 3) & (patch.hi[:, 2] >= z - 3)
                          & (patch.lo[:, 1] <= y + 3) & (patch.hi[:, 1] >= y - 3))
    out['near_prop'] = float(_distance(np.array(pos, float), patch.F[near]).min()) if len(near) else None
    return out


def spots(patch, pos, radius=6.0, step=0.5):
    """Free standing spots within `radius` (seen from above) of `pos`, nearest first: [(distance, x, y, z)].
    A spot is a surface of at most TREAD degrees, not inside a prop, with HEAD of headroom."""
    x0, y0, z0 = pos
    out = []
    n = int(radius / step)
    for i in range(-n, n + 1):
        for j in range(-n, n + 1):
            if i * i + j * j > n * n:
                continue
            px, pz = x0 + i * step, z0 + j * step
            k, hy = patch.column(px, pz)
            for t in np.flatnonzero(patch.up[k] & patch.tread[k]):
                sy = float(hy[t])
                if abs(sy - y0) > 12 or patch.inside(k, hy, sy + 0.05) or patch.headroom(hy, sy) < HEAD:
                    continue
                out.append((math.dist((px, sy, pz), (x0, y0, z0)), px, sy, pz))
    return sorted(out)
