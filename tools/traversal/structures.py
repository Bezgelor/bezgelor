"""Resolve build 16042 structure placements from their DNGN and IDEF manifests."""

import re
import struct

from exolab import _placements

# No dressing: the structure's own sectors only. No catalog of the maps of Alizar and Olyssia lists this id (0 is a
# listed one), and structures without a catalog are placed with it too.
UNDRESSED = 0xFFFFFFFF


def _path(data, base, field, suffix):
    # Lengths include the UTF-16 terminator. Offsets are bytes from the
    # beginning of the corresponding array payload.
    length, offset = struct.unpack_from("<QQ", data, field)
    start = base + offset
    end = start + 2 * length
    if length < 2 or offset % 2 or end > len(data) or data[end - 2:end] != b"\0\0":
        raise ValueError("invalid structure path")
    path = data[start:end - 2].decode("utf-16le").lower().replace("\\", "/")
    if "\0" in path or not path.endswith(suffix):
        raise ValueError(f"expected {suffix} path in structure manifest")
    return path


def _layout(data, dressing):
    """Read the IDEF path and the requested dressing's file (None when undressed) by id, not ordinal."""
    header, stride = 0x50, 0x28
    if len(data) < header or data[:8] != b"NGND\x06\0\0\0":
        raise ValueError("expected DNGN version 6")
    root = _path(data, header, 0x28, ".i3")
    count, offset = struct.unpack_from("<QQ", data, 0x38)
    first = header + offset
    # The dressing records have their own string block after 16-byte alignment.
    base = (first + count * stride + 15) & ~15
    if not count or base > len(data):
        raise ValueError("invalid dressing catalog")
    selected = None
    for i in range(count):
        rec = first + stride * i
        if struct.unpack_from("<I", data, rec)[0] == dressing:
            if selected is not None:
                raise ValueError("duplicate dressing id")
            selected = _path(data, base, rec + 0x18, ".dgn")
    if selected is None and dressing != UNDRESSED:
        raise ValueError(f"unlisted dressing {dressing}")
    return root, selected


def _sectors(data, root):
    """IDEF sector records index a UTF-16 name pool also used for portals."""
    header, stride = 0x170, 0x40
    if len(data) < header or data[:8] != b"FEDI\x29\0\0\0":
        raise ValueError("expected IDEF version 41")
    count, records = struct.unpack_from("<QQ", data, 0x20)
    chars, pool, names, offsets = struct.unpack_from("<4Q", data, 0x120)
    size = len(data) - header
    if (not count or records + count * stride > size or names <= count
            or pool + chars * 2 > size or offsets + names * 4 > size):
        raise ValueError("invalid structure sector table")
    paths = []
    for i in range(count):
        index, = struct.unpack_from("<I", data, header + records + stride * i)
        # Name zero is the structure. Portal names follow the sector names.
        if not 0 < index <= count:
            raise ValueError("invalid sector name index")
        # Unlike the DNGN byte offsets, these offsets count UTF-16 code units.
        field = header + offsets + 4 * index
        start, = struct.unpack_from("<I", data, field)
        end = struct.unpack_from("<I", data, field + 4)[0] if index + 1 < names else chars
        if not start < end <= chars:
            raise ValueError("invalid sector name range")
        base = header + pool
        name = data[base + 2 * start:base + 2 * end].decode("utf-16le")
        if not re.fullmatch(r"[a-zA-Z0-9_]+\0", name):
            raise ValueError("invalid sector name")
        paths.append(f"{root[:-3]}.{name[:-1].lower()}.i3")
    if len(set(paths)) != count:
        raise ValueError("duplicate sector name")
    return tuple(paths)


def _props(data, dressing):
    if len(data) < 0x30:
        raise ValueError("truncated structure dressing")
    identity, count, offset, _, following = struct.unpack_from("<5Q", data)
    if identity != dressing or offset or (not count and following) or count > (len(data) - 0x30) // 0x80:
        raise ValueError("inconsistent structure dressing")
    if not count:
        return ()
    return tuple(_placements(data, dressing))


class Structures:
    """Resolve a placement to sector files and local props before world transforms."""

    def __init__(self, entries, read):
        self.entries = entries
        self.read = read

    def _require(self, path):
        if path not in self.entries:
            raise ValueError(f"missing structure file {path}")
        return path

    def resolve(self, path, dressing):
        path = path.lower().replace("\\", "/")
        if path.endswith(".dgn"):
            root, layout = _layout(self.read(self._require(path)), dressing)
            props = _props(self.read(self._require(layout)), dressing) if layout else ()
        elif path.endswith(".i3") and dressing in (0, UNDRESSED):
            # Direct structures have no dressing catalog.
            root, props = path, ()
        else:
            raise ValueError(f"unsupported structure placement {path} dressing {dressing}")
        sectors = _sectors(self.read(self._require(root)), root)
        for sector in sectors:
            self._require(sector)
        return sectors, props
