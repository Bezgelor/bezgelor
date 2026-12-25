"""Where a placed unit stands in the client's collision geometry: the floor under it, the props it is inside
and the nearest spot a player can stand on.

The scene of a box is read from the client archive with the readers of tools/traversal (terrain, every placed
prop's collision mesh, every sector of every placed building layout with its props). Nothing is extracted or
written. Triangle source ids: 0 terrain, below 0 a layout's sector (-uid), above 0 a prop.

A live event's decoration of a capital (docs/design/live-events.md, "The city plugs") is a rectangle of a separate
map, laid on a socket of the city: `Geometry.scene` adds it for the plug rows it is given.
"""

import collections
import functools
import math
import os
import sys
import tempfile

import numpy as np

TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [os.path.join(TOOLS, 'traversal'), os.path.join(TOOLS, 'tbl_extractor')]

import ground  # noqa: E402
from placements import HIDDEN_BY_PLUG, nearby, placed  # noqa: E402
from tbl_extractor import TblExtractor  # noqa: E402
from walk import Scene  # noqa: E402
from world_geometry import WorldGeometry, _BAD_DATA, _nearby_mesh  # noqa: E402

# A unit's own floor is the highest upward surface at most STEP above its feet; HEAD is the headroom a standing
# spot needs; a surface is standable up to TREAD degrees; R is the radius of the triangles kept per unit.
STEP = 0.6
BURIED = 1.5      # a floor this close over a unit that has none under it: the unit is buried in it
HEAD = 1.8
TREAD = 45.0
R = 7.0
CELL = 32.0       # the client's map cell, which chunkBounds and the sockets' bounds count
GROUND, PROPS = 1, 16  # what a plug's flags take from it
PLUG_IDS = 1 << 62     # source ids of a plug's props and layouts, apart from the city's


class Unread:
    """A piece of a scene that could not be read, and the sphere it lies in (`radius` None: it may be anywhere)."""

    def __init__(self, name, why, center=None, radius=None):
        self.name, self.why, self.center, self.radius = name, why, center, radius

    def near(self, x, z, reach=R):
        """Whether it may be over, under or beside a unit at (x, z)."""
        return self.radius is None or math.hypot(x - self.center[0], z - self.center[2]) <= self.radius + reach


class Laid:
    """A plug on its socket, from its row of designed_live_event_plugs.json, its client World row and the city's
    WorldSocket row."""

    def __init__(self, row, plug, socket):
        self.world, self.flags = row['plug_id'], row['flags']
        self.cells = tuple(socket['bounds%d' % n] for n in range(4))            # its rectangle in the city
        self.own = tuple(plug['chunkBounds0%d' % n] for n in range(4))          # and in the plug map
        self.offset = socket['averageHeight'] - plug['plugAverageHeight']       # in raw heights, 1/8 m
        self.shift = np.array([(self.cells[0] - self.own[0]) * CELL, self.offset / 8.0,
                               (self.cells[1] - self.own[1]) * CELL])

    def over(self, cx, cz):
        return self.cells[0] <= cx < self.cells[2] and self.cells[1] <= cz < self.cells[3]


def _meet(a, b):
    """Whether two rectangles of map cells (x, z, end x, end z) share one."""
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


class Geometry(WorldGeometry):
    """The client archive (build 16042), for scenes of any world."""

    def mapped(self, world_id):
        return bool(self.maps.tiles(world_id))

    @functools.lru_cache(maxsize=None)
    def rows(self, table):
        """{ID: row} of a client table, read from the archive."""
        with tempfile.NamedTemporaryFile(suffix='.tbl') as f:
            f.write(self._read('db/%s.tbl' % table))
            f.flush()
            return {r['ID']: r for r in TblExtractor(f.name).extract()}

    def scene(self, world_id, lower, upper, plugs=()):
        """The triangles of the box `lower`..`upper` of world `world_id`, the names of their sources, and what could
        not be read ([Unread]). Doors (several collision states, open and shut) are left out; any other model uses
        its first state. `plugs`: rows of designed_live_event_plugs.json whose decoration is up.
        `origins` then holds where the world's own map places each prop of the box (doors too): {id: (x, y, z)}."""
        self.origins = {}
        lower = np.asarray(lower, float)
        upper = np.asarray(upper, float)
        laid = [Laid(p, self.rows('world')[p['plug_id']], self.rows('worldsocket')[p['socket_id']]) for p in plugs]
        meshes, ids, names, bad = self._pieces(world_id, lower, upper, laid)
        fresh = {}
        for plug in laid:
            if not plug.flags & PROPS:
                continue
            more, more_ids, more_names, more_bad = self._props(plug.world, lower - plug.shift, upper - plug.shift,
                                                               lambda p: _meet(p.cells, plug.own))
            for mesh, src in zip(more, more_ids):
                # (The two maps number their props apart.)
                uid = int(src[0])
                known = fresh.setdefault((plug.world, uid), (PLUG_IDS + len(fresh)) * (1 if uid > 0 else -1))
                names[known] = more_names.get(uid, '?')
                meshes.append(mesh + plug.shift)
                ids.append(np.full(len(mesh), known, dtype=np.int64))
            for u in more_bad:
                bad.append(Unread(u.name, u.why, None if u.center is None else u.center + plug.shift, u.radius))
        if not meshes:
            return None, names, bad
        return Scene(np.concatenate(meshes), np.concatenate(ids), lower, upper), names, bad

    def _pieces(self, world_id, lower, upper, laid=()):
        """([mesh], [source ids], {source id: name}, [Unread]) of a box of the world's map, with the ground under the
        plugs `laid` and without the props they hide."""
        def stays(p):
            x, _, z = p.transforms[-1][1]
            cell = math.floor(x / CELL) + 1024, math.floor(z / CELL) + 1024
            return not (p.flags & HIDDEN_BY_PLUG and any(q.flags & PROPS and q.over(*cell) for q in laid))

        meshes, ids, names, bad = self._props(world_id, lower, upper, stays, self.origins)
        for (x, z), path in self._tiles(world_id, lower, upper):
            for index, raw, _ in ground.cells(self._asset(path)):
                cx, cz = x * 16 + index % 16, z * 16 + index // 16
                for q in laid:
                    if q.flags & GROUND and q.over(cx, cz):
                        own = self._plug_cell(q.world, cx - q.cells[0] + q.own[0], cz - q.cells[1] + q.own[1])
                        if own is not None:
                            raw = ground.blend(raw, *own, q.offset)
                faces = ground.cell_faces(raw, (cx - 1024) * CELL, (cz - 1024) * CELL, lower, upper)
                if len(faces):
                    meshes.append(faces)
                    ids.append(np.zeros(len(faces), dtype=np.int64))
        return meshes, ids, names, bad

    def _tiles(self, world_id, lower, upper):
        for (x, z), path in self.maps.tiles(world_id).items():
            x0, z0 = (x - 64) * 512, (z - 64) * 512
            if not (x0 > upper[0] or x0 + 512 < lower[0] or z0 > upper[2] or z0 + 512 < lower[2]):
                yield (x, z), path

    @functools.lru_cache(maxsize=64)
    def _plug_tile(self, path):
        # (Copies: a view would keep the whole file.)
        return {index: (raw.copy(), weights) for index, raw, weights in ground.cells(self._asset(path))}

    def _plug_cell(self, world_id, cx, cz):
        """(raw heights, weights) of a cell of the plug map, or None: the city's ground stays as it is."""
        path = self.maps.tiles(world_id).get((cx // 16, cz // 16))
        own = self._plug_tile(path).get(cz % 16 * 16 + cx % 16) if path else None
        return own if own and own[1] is not None else None

    def _mesh(self, mesh, transforms, lower, upper):
        """A piece's triangles in the box. (tools/terrain/extract_floors.py takes more of them.)"""
        return _nearby_mesh(mesh, transforms, lower, upper)

    def _props(self, world_id, lower, upper, wanted, origins=None):
        """As `_pieces`, of the placed props and layouts that are `wanted`. Their places go into `origins`, if given
        (not a plug's: the two maps number their props apart)."""
        meshes, ids, names, bad = [], [], {}, []

        def add(mesh, src):
            if len(mesh):
                meshes.append(mesh)
                ids.append(np.full(len(mesh), src, dtype=np.int64))

        def unread(name, error):
            bad.append(Unread(name, str(error), getattr(error, 'center', None), getattr(error, 'radius', None)))

        props = set()
        for _, path in self._tiles(world_id, lower, upper):
            try:
                props.update(p for p in nearby(self._asset(path), lower, upper) if wanted(p))
            except _BAD_DATA as e:
                unread(path, e)

        def model(uid, name, transforms):
            names[uid] = name
            try:
                if origins is not None:
                    origins[uid] = tuple(float(v) for v in placed(np.zeros(3), transforms))
            except _BAD_DATA:
                pass  # a rotation nobody can read: this prop has no known origin, its mesh is judged below
            try:
                states = self._asset(name)
                if len(states) == 1 or 'door' not in name:
                    add(self._mesh(states[0], transforms, lower, upper), uid)
            except _BAD_DATA as e:
                unread(name, e)

        for p in sorted(props, key=lambda p: (p.uid, p.path, p.transforms)):
            try:
                if p.path.endswith('.m3'):
                    model(p.uid, p.path, p.transforms)
                    continue
                sectors, dressing = self._resolve(p.path, p.dressing)
                names[-p.uid] = p.path
                for sp in sectors:
                    try:
                        sector, = self._asset(sp)
                        add(self._mesh(sector, p.transforms, lower, upper), -p.uid)
                    except _BAD_DATA as e:
                        unread(sp, e)
                for uid, name, scale, pos, quat in dressing:
                    model((uid << 32) | p.uid, name, ((scale, pos, quat), *p.transforms))
            except _BAD_DATA as e:
                unread(p.path, e)
        return meshes, ids, names, bad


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
    [(name, height)], the distance to the nearest prop surface. `terrain_above`: the lowest terrain over it."""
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
    terrain = patch.up[k] & (patch.ids[k] == 0) & (hy > y + STEP)
    out['terrain_above'] = float(hy[terrain].min()) if terrain.any() else None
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
