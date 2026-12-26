"""Decode area objects and their local collision meshes for build 16042."""

from dataclasses import dataclass
import struct

import numpy as np

from exolab import _place, _triangles


@dataclass(frozen=True)
class Placement:
    uid: int
    path: str
    dressing: int
    transforms: tuple  # local first, world last
    cells: tuple = ()  # the record's rectangle of 32 m map cells: x, z, end x, end z
    flags: int = 0     # HIDDEN_BY_PLUG: gone while a plug lies on its cell


HIDDEN_BY_PLUG = 2     # (client build 16042, 0x1402e9110)


def _tables(data):
    if data[:8] not in (b"aera\0\0\0\0", b"AERA\0\0\0\0"):
        raise ValueError("invalid area signature")
    end = 8
    while end < len(data):
        if end + 8 > len(data):
            raise ValueError("truncated area header")
        tag, size = struct.unpack_from("<4sI", data, end)
        start = end + 8
        end = start + size
        if end > len(data):
            raise ValueError("truncated area chunk")
        if tag == b"pORP":
            yield data[start:end]


def _name(data, offset, first):
    if offset < first or offset >= len(data) or offset % 2:
        raise ValueError("invalid area model offset")
    end = offset
    while end + 1 < len(data) and data[end:end + 2] != b"\0\0":
        end += 2
    if end + 1 >= len(data) or end == offset:
        raise ValueError("invalid area model name")
    return data[offset:end].decode("utf-16le").lower().replace("\\", "/")


def nearby(data, lower, upper):
    """Select by the record's world cell rectangle, including off-tile pivots.

    The record key and parent key are distinct from the visible prop ID.
    Children in a group use local transforms. They keep their own world
    rectangle even when the parent origin is in a different cell.
    """
    for table in _tables(data):
        if len(table) < 4:
            raise ValueError("missing placement count")
        count, = struct.unpack_from("<I", table)
        end = 4 + count * 0x68
        if end > len(table):
            raise ValueError("truncated placement list")
        records = {}
        for pos in range(4, end, 0x68):
            key, = struct.unpack_from("<I", table, pos)
            if not key or key in records:
                raise ValueError("invalid or duplicate placement key")
            records[key] = pos

        for key, pos in records.items():
            kind, offset = struct.unpack_from("<II", table, pos + 0x10)
            # Type 2 has a sound event and a radius instead of a model. A type 4
            # transform group is represented by its individual child records.
            if kind in (2, 4) and offset == 0:
                continue
            x, z, right, bottom = struct.unpack_from("<4H", table, pos + 0x3C)
            if (0 <= x < right <= 2048 and 0 <= z < bottom <= 2048
                    and ((x - 1024) * 32 > upper[0] or (right - 1024) * 32 < lower[0]
                         or (z - 1024) * 32 > upper[2] or (bottom - 1024) * 32 < lower[2])):
                continue
            uid, dressing = struct.unpack_from("<II", table, pos + 0x5C)
            if not uid or not offset:
                raise ValueError(f"unresolved area placement {uid} (type {kind})")
            path = _name(table, offset, end)
            if (kind, path.rsplit(".", 1)[-1]) not in ((0, "m3"), (1, "i3"), (3, "dgn")):
                raise ValueError(f"unsupported area placement {uid} (type {kind})")
            chain = []
            seen = set()
            while key:
                if key in seen or key not in records:
                    raise ValueError(f"invalid placement hierarchy for {uid}")
                seen.add(key)
                rec = records[key]
                scale, *values = struct.unpack_from("<8f", table, rec + 0x1C)
                chain.append((scale, tuple(values[4:]), tuple(values[:4])))
                key, = struct.unpack_from("<I", table, rec + 4)
            flags, = struct.unpack_from("<I", table, pos + 0x44)
            yield Placement(uid, path, dressing, tuple(chain), (x, z, right, bottom), flags)


def collision_states(data):
    """All collision meshes of a MODL, sharing one block of vertices and indices."""
    if len(data) < 0x630 or data[:8] != b"LDOMd\0\0\0":
        raise ValueError("expected MODL version 100")
    count, offset = struct.unpack_from("<QQ", data, 0x490)
    first = 0x630 + offset
    end = first + 0x40 * count
    if not count or end > len(data):
        raise ValueError("invalid model states")
    arrays = memoryview(data)[end:]
    meshes = []
    for rec in range(first, end, 0x40):
        nv, vo, ni, io = struct.unpack_from("<4Q", data, rec + 0x10)
        if not nv and not ni:
            meshes.append(np.empty((0, 3, 3)))
        elif vo + 12 * nv > len(arrays) or io + 4 * ni > len(arrays):
            raise ValueError("truncated model collision data")
        else:
            meshes.append(_triangles(arrays, nv, vo, ni, io))
    return tuple(meshes)


def placed(mesh, transforms):
    """Return the world-space triangles. The cached model stays in local coordinates."""
    for transform in transforms:
        mesh = _place(mesh, *transform)
    return mesh
