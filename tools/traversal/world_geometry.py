"""Assemble walkable scenes on demand from the current world and XYZ trace."""

from collections import OrderedDict
from functools import lru_cache
import lzma
from pathlib import Path
import struct
from threading import RLock

import numpy as np

import ground
from exolab import _sector, unpack
from placements import collision_states, nearby, placed
from structures import Structures
from sweep import hits
from walk import Body, Result, Scene
from world_tiles import WorldTiles

BUILD = 16042
_MAX_TILES = 16
_CACHE_BYTES = 192 * 1024 * 1024
_BAD_DATA = (ValueError, KeyError, IndexError, OSError, OverflowError, struct.error,
             lzma.LZMAError, unpack.ArchiveError)


def _tiles(points, radius):
    """Tiles touched by the moving footprint, including both sides of a seam."""
    keys = set()
    for a, b in zip(points, points[1:]):
        x, z = a[0], a[2]
        dx, dz = b[0] - x, b[2] - z
        lo = np.floor((np.minimum(a, b)[::2] - radius) / 512).astype(int)
        hi = np.floor((np.maximum(a, b)[::2] + radius) / 512).astype(int)
        if max(hi - lo) >= _MAX_TILES:
            raise ValueError("split long walks into shorter legs")
        for ix in range(lo[0], hi[0] + 1):
            for iz in range(lo[1], hi[1] + 1):
                # Clip the center line against the expanded tile along both axes.
                first, last = 0., 1.
                for start, delta, cell in ((x, dx, ix), (z, dz, iz)):
                    if delta:
                        t = (512 * cell - radius - start) / delta
                        u = (512 * (cell + 1) + radius - start) / delta
                        first, last = max(first, min(t, u)), min(last, max(t, u))
                if first <= last:
                    keys.add((ix + 64, iz + 64))
                    if len(keys) > _MAX_TILES:
                        raise ValueError("split long walks into shorter legs")
    return sorted(keys)


def _crop(mesh, lower, upper):
    keep = ((mesh.max(axis=1) >= lower) & (mesh.min(axis=1) <= upper)).all(axis=1)
    return mesh[keep]


def _near_path(mesh, points, body):
    """Can a candidate state supply support or obstruct the body along this leg?"""
    if not len(mesh):
        return False
    # The walk checker sweeps both the encoded heights and projected feet.
    # Leave a full extra step above and below for interpolation over a riser.
    low, high = mesh.min(axis=1), mesh.max(axis=1)
    reach = 2 * body.step + .001
    padding = [body.radius, reach, body.radius]
    for a, b in zip(points, points[1:]):
        candidates = ((high >= np.minimum(a, b) - padding)
                      & (low <= np.maximum(a, b) + padding + [0, body.height, 0])).all(axis=1)
        count = np.count_nonzero(candidates)
        if count:
            start, end = (np.broadcast_to(p - [0, reach, 0], (count, 3)) for p in (a, b))
            if hits(mesh[candidates], start, end, body.radius, 0., body.height + 2 * reach).any():
                return True
    return False


class UncertainRotation(ValueError):
    """An object whose rotation can be read in two ways, and that may reach the box. It lies in the sphere of
    `radius` round `center` in either reading."""

    def __init__(self, center, radius):
        super().__init__("uncertain rotation near walk")
        self.center, self.radius = center, radius


def _nearby_mesh(mesh, transforms, lower, upper):
    """Exclude distant objects even when an unnormalized rotation is ambiguous."""
    if not len(mesh):
        return mesh
    if any(abs(sum(v*v for v in q) - 1) > .001 for _, _, q in transforms):
        # Enclose both normalized and raw quaternion interpretations. Propagate
        # a sphere up the hierarchy, including each child's offset from its pivot.
        radius = np.linalg.norm(mesh, axis=2).max()
        center = np.zeros(3)
        for scale, pos, q in transforms:
            if not np.isfinite((scale, *pos, *q)).all() or scale <= 0:
                raise ValueError("invalid object transform")
            norm = np.dot(q, q)
            if abs(norm - 1) <= .001:
                center = placed(center, ((scale, pos, q),))
            else:
                radius += np.linalg.norm(center)
                center = np.asarray(pos)
            radius *= scale * (abs(1 - norm) + norm)
        if (center + radius < lower).any() or (center - radius > upper).any():
            return np.empty((0, 3, 3))
        raise UncertainRotation(center, radius)
    return _crop(placed(mesh, transforms), lower, upper)


class WorldGeometry:
    """One reusable local archive. No running game or extracted files required."""

    def __init__(self, index):
        index = Path(index)
        parsed = unpack.Index(index)
        if parsed.build != BUILD:
            raise ValueError(f"expected build {BUILD}, got {parsed.build}")
        self.entries = {e.path.lower(): e for e in parsed.entries}
        if len(self.entries) != len(parsed.entries):
            raise ValueError("ambiguous archive paths")
        self._lock = RLock()
        self._cache = OrderedDict()
        self._size = 0
        self._archive = unpack.ArchiveData(unpack.archive_path_for(index))
        try:
            self.maps = WorldTiles(self.entries, self._read)
            self._resolve = lru_cache(maxsize=16)(Structures(self.entries, self._read).resolve)
        except BaseException:
            self._archive.close()
            raise

    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()

    def close(self):
        with self._lock:
            self._archive.close()
            self._cache.clear()
            self._size = 0
            self._resolve.cache_clear()

    def _read(self, name):
        return b"".join(unpack.file_data(self._archive, self.entries[name]))

    def _asset(self, name):
        # Cache decoded collision arrays, not complete textures or model files.
        if name in self._cache:
            self._cache.move_to_end(name)
            return self._cache[name][0]
        data = self._read(name)
        if name.endswith(".area"):
            asset, size = data, len(data)
        else:
            asset = (_sector(data),) if name.endswith(".i3") else collision_states(data)
            size = sum(mesh.nbytes for mesh in asset)
        while self._cache and self._size + size > _CACHE_BYTES:
            self._size -= self._cache.popitem(last=False)[1][1]
        if size <= _CACHE_BYTES:
            self._cache[name] = asset, size
            self._size += size
        return asset

    def _scene(self, world_id, points, states, body, watched):
        tiles = self.maps.tiles(world_id)
        if not tiles:
            raise ValueError(f"no full-detail map for world {world_id}")
        # Cover both the encoded path and the reachable ground beneath it.
        padding = np.array([body.radius, body.step * 2, body.radius]) + 0.001
        lower = points.min(axis=0) - padding
        upper = points.max(axis=0) + padding + [0, body.height, 0]
        meshes, ids = [], []
        props = set()

        def add(mesh, source):
            if len(mesh):
                meshes.append(mesh)
                ids.append(np.full(len(mesh), source, dtype=np.int64))

        for x, z in _tiles(points, body.radius):
            if (x, z) not in tiles:
                raise ValueError(f"missing full-detail tile {z:02x}{x:02x}")
            data = self._asset(tiles[x, z])
            add(ground.faces(data, x, z, lower, upper), 0)
            props.update(nearby(data, lower, upper))

        def model(uid, name, transforms):
            states_for_model = self._asset(name)
            if len(states_for_model) == 1:
                add(_nearby_mesh(states_for_model[0], transforms, lower, upper), uid)
                return
            # State0 and State1 are sent as 3 and 4. Never assume an unobserved
            # mutable object is open, or use its inactive mesh as floor support.
            possible = [_nearby_mesh(m, transforms, lower, upper) for m in states_for_model]
            if any(_near_path(mesh, points, body) for mesh in possible):
                state = states.get(uid)
                if len(possible) != 2 or type(state) is not int or state not in (3, 4):
                    raise ValueError(f"unresolved collision state for prop {uid}")
                watched.add(uid)
                add(possible[state - 3], uid)

        for prop in sorted(props, key=lambda p: (p.uid, p.path, p.transforms)):
            if prop.path.endswith(".m3"):
                model(prop.uid, prop.path, prop.transforms)
                continue
            sectors, dressing = self._resolve(prop.path, prop.dressing)
            for path in sectors:
                sector, = self._asset(path)
                add(_nearby_mesh(sector, prop.transforms, lower, upper), -prop.uid)
            for uid, name, scale, pos, quat in dressing:
                # Layout bindings use the child ID as the high word and the
                # area's layout prop ID as the low word (see prop_bindings.py).
                model((uid << 32) | prop.uid, name, ((scale, pos, quat), *prop.transforms))
        if not meshes:
            raise ValueError("no geometry at walk height")
        return Scene(np.concatenate(meshes), np.concatenate(ids), lower, upper)

    def check(self, world_id, positions, *, states=None, body=Body(), watched=None):
        """Check XYZ feet positions and record which observed door states the leg depends on."""
        points = np.asarray(positions, dtype=float)
        if (type(world_id) is not int or world_id <= 0 or points.ndim != 2
                or points.shape[1] != 3 or len(points) < 2 or not np.isfinite(points).all()
                or np.max(np.abs(points)) > 32768):
            raise ValueError("expected a world ID and at least two finite in-map XYZ positions")
        try:
            # One archive handle uses seek/read. A cancelled worker may still be
            # decoding the previous leg when the next request starts.
            with self._lock:
                scene = self._scene(world_id, points, states or {}, body,
                                    set() if watched is None else watched)
            return scene.check(points, body)
        except _BAD_DATA as error:
            return Result("unknown", str(error), None, None)
