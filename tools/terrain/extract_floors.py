#!/usr/bin/env python3
"""Floors of buildings, platforms, bridges and props for the server, from the client's collision meshes.

The terrain files (extract_terrain.py) hold the ground only. This writes one `<Map>.bzf` per map beside them with the
heights of everything else a body can lie on, read by `BezgelorData.Floors`: a dead flyer comes to rest on the
highest surface at or under it (`BezgelorWorld.Zone.CorpseFall`).

Read are the 32 m cells of a map within 64 m of a unit (captured, of the Jabbithole archive's sightings, designed, an
event's or an instance's) or of the path a captured flyer patrols, with the readers of tools/placement_check: every
placed prop's collision mesh and every sector of every placed building. The file keeps, at the middle of each 1 m
square, the heights of all faces that look up, floors above one another included. Of surfaces less than 0.5 m apart it
keeps the upper one. Left out:

* doors, which are open or shut (geometry.py);
* the client's invisible blocking volumes (`collision_*`): a body on one would lie in the air;
* the decoration of a live event, which is there for its days only;
* pieces that cannot be read, and those whose rotation can be read in two ways that lie more than 1 m apart: their
  number is printed.

    "BZFL" | version u32 = 1 | 128 * 128 u32 grid offsets (index z * 128 + x, 0 = not read)
    per grid: 256 u32 cell offsets (index z * 16 + x, 0 = not read, 1 = no surface there)
    per cell: u32 bytes | zlib of: 32 * 32 u8 number of heights in each square (z outer, x inner)
              | the low bytes of all heights, square by square, upwards | their high bytes

All little-endian. A height is round((y + 2048) * 8), as in the terrain files. Its top bit marks the terrain, which
is in the cells that were read while the map had no terrain file (extract_terrain.py writes none for most instances by
itself): the server takes a terrain file's height where there is one.

Usage:
    python3 -I tools/terrain/extract_floors.py [--maps Eastern,Western] [--out DIR] [--patch DIR] [--jobs N]
    python3 -I tools/terrain/extract_floors.py --check [--maps Eastern,Western] [--out DIR]

It needs Python 3.11 or newer with NumPy (tools/traversal/requirements.txt). --out and --patch are those of
extract_terrain.py ($BEZGELOR_TERRAIN_DIR and $WILDSTAR_PATCH). --jobs reads N areas at once, each in a process of its
own. A run that was stopped goes on where it was, and a later run reads only the cells a file does not have yet;
delete a `.bzf`, and the `.work-floors-` folder of its map if there is one, to make it anew. The files are generated
from the client installation and are not part of the repository. Each file is checked when it is written; --check does
only that. See tools/extract/README.md, "Floors of buildings".
"""
import argparse
import collections
import concurrent.futures
import contextlib
import json
import math
import multiprocessing
import os
import shutil
import struct
import sys
import threading
import time
import zlib
from concurrent.futures.process import BrokenProcessPool

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(os.path.dirname(HERE), 'placement_check')]

try:
    import numpy as np
except ImportError:
    sys.exit('extract_floors.py needs NumPy: python3 -m pip install -r tools/traversal/requirements.txt')

import extract_terrain as terrain  # noqa: E402
from check_spawns import Terrain  # noqa: E402
from geometry import Geometry  # noqa: E402
from placements import placed  # noqa: E402
from world_geometry import UncertainRotation, _BAD_DATA, _crop  # noqa: E402

MAGIC = b'BZFL'
VERSION = 1
GRIDS = terrain.GRIDS
AREA = 512
BLOCK = 256       # metres of an area read at once: a whole one can take more than 4 GB
CELL = 32
REACH = 64        # cells this near a unit are read: a fight moves
NOTHING = 1       # the offset of a cell without a surface
SAME = 0.5        # surfaces closer than this are one
TERRAIN = 0x8000
HEADER = 8 + GRIDS * GRIDS * 4
PAUSES = 5, 30    # seconds before an area that could not be read is tried again
CANDIDATES = 2_000_000  # points tried at once
NEAR = 1.0        # how right a height is to be
# The check: a ground creature this far over the terrain stands on something.
RAISED = 2.0
# Ground creatures over the terrain that must stand on a floor of the file; fewer than FEW say nothing.
SHARE = 0.6
FEW = 50


def raster(faces, x0, z0, n):
    """(square, height) of each face over the middle of each square of the n x n squares of 1 m from (x0, z0);
    a square's number is z * n + x."""
    x, y, z = faces[:, :, 0] - x0 - .5, faces[:, :, 1], faces[:, :, 2] - z0 - .5
    i0, i1 = (np.clip(np.ceil(x.min(1) - 1e-6), 0, n).astype(np.int64),
              np.clip(np.floor(x.max(1) + 1e-6), -1, n - 1).astype(np.int64))
    k0, k1 = (np.clip(np.ceil(z.min(1) - 1e-6), 0, n).astype(np.int64),
              np.clip(np.floor(z.max(1) + 1e-6), -1, n - 1).astype(np.int64))
    d = (z[:, 1] - z[:, 2]) * (x[:, 0] - x[:, 2]) + (x[:, 2] - x[:, 1]) * (z[:, 0] - z[:, 2])
    wide = i1 - i0 + 1
    todo = np.flatnonzero((i0 <= i1) & (k0 <= k1) & (np.abs(d) > 1e-9))
    count = (wide * (k1 - k0 + 1))[todo]
    total = np.cumsum(count)
    squares, heights = [np.empty(0, np.int64)], [np.empty(0)]
    start = 0
    while start < len(todo):
        done = total[start - 1] if start else 0
        end = max(start + 1, int(np.searchsorted(total, done + CANDIDATES)))
        some = count[start:end]
        t = np.repeat(todo[start:end], some)
        nth = np.arange(len(t)) - np.repeat(np.cumsum(some) - some, some)
        i, k = i0[t] + nth % wide[t], k0[t] + nth // wide[t]
        a = ((z[t, 1] - z[t, 2]) * (i - x[t, 2]) + (x[t, 2] - x[t, 1]) * (k - z[t, 2])) / d[t]
        b = ((z[t, 2] - z[t, 0]) * (i - x[t, 2]) + (x[t, 0] - x[t, 2]) * (k - z[t, 2])) / d[t]
        c = 1 - a - b
        on = (a >= -1e-7) & (b >= -1e-7) & (c >= -1e-7)
        squares.append((k * n + i)[on])
        heights.append((a * y[t, 0] + b * y[t, 1] + c * y[t, 2])[on])
        start = end
    return np.concatenate(squares), np.concatenate(heights)


def upward(faces):
    a, b = faces[:, 1] - faces[:, 0], faces[:, 2] - faces[:, 0]
    return a[:, 2] * b[:, 0] - a[:, 0] * b[:, 2] > 0


def levels(squares, heights, ground):
    """The surfaces of each square upwards, of those less than SAME apart the upper: (square, height, is terrain)."""
    order = np.lexsort((heights, squares))
    squares, heights, ground = squares[order], heights[order], ground[order]
    keep = np.ones(len(squares), bool)
    keep[:-1] = (squares[1:] != squares[:-1]) | (heights[1:] - heights[:-1] > SAME)
    return squares[keep], heights[keep], ground[keep]


def surfaces(scene, names, x0, z0, n, with_terrain):
    """`levels` of a scene's faces: its buildings and props, and its terrain when asked for."""
    unseen = [i for i, name in names.items() if name.split('/')[-1].startswith('collision_')]
    up = upward(scene.faces)
    solid = up & (scene.ids != 0) & ~np.isin(scene.ids, unseen)
    squares, heights = raster(scene.faces[solid], x0, z0, n)
    ground = np.zeros(len(squares), bool)
    if with_terrain:
        more, high = raster(scene.faces[up & (scene.ids == 0)], x0, z0, n)
        squares, heights = np.concatenate([squares, more]), np.concatenate([heights, high])
        ground = np.concatenate([ground, np.ones(len(more), bool)])
    return levels(squares, heights, ground)


def pack_cells(squares, heights, ground, n):
    """{(cell x, cell z): bytes} of a block of n x n squares."""
    raw = np.clip(np.round((heights + 2048) * 8), 0, TERRAIN - 1).astype(np.int64) | ground * TERRAIN
    x, z = squares % n, squares // n
    cell, place = z // CELL * (n // CELL) + x // CELL, z % CELL * CELL + x % CELL
    order = np.lexsort((np.arange(len(raw)), place, cell))
    cell, place, raw = cell[order], place[order], raw[order]
    out = {}
    starts = np.flatnonzero(np.r_[True, cell[1:] != cell[:-1]]) if len(cell) else []
    for start, end in zip(starts, [*starts[1:], len(cell)]):
        counts = np.bincount(place[start:end], minlength=CELL * CELL)
        if counts.max() > 255:
            raise ValueError('more than 255 surfaces over one another')
        some = raw[start:end]
        data = zlib.compress(b''.join(a.astype('u1').tobytes() for a in (counts, some & 255, some >> 8)), 9)
        number = int(cell[start])
        out[number % (n // CELL), number // (n // CELL)] = struct.pack('<I', len(data)) + data
    return out


def unpack_cell(data):
    """(number of heights of each square, where each square's start, raw heights) of a cell's bytes."""
    if len(data) != 4 + struct.unpack_from('<I', data)[0]:
        raise ValueError('a cell is cut short')
    raw = np.frombuffer(zlib.decompress(data[4:]), 'u1')
    counts = raw[:CELL * CELL].astype(np.int64)
    n = int(counts.sum())
    if len(raw) != CELL * CELL + 2 * n:
        raise ValueError('a cell of %d heights has %d bytes' % (n, len(raw)))
    low, high = raw[CELL * CELL:CELL * CELL + n], raw[CELL * CELL + n:]
    return counts, np.cumsum(counts) - counts, low + high.astype(np.int64) * 256


def pack_grid(cells, start=0):
    """An area's bytes at offset `start` of a file, from {cell index: bytes, b'' for a cell without a surface}."""
    table, body = [0] * 256, bytearray()
    for index in sorted(cells):
        table[index] = start + 256 * 4 + len(body) if cells[index] else NOTHING
        body += cells[index]
    return struct.pack('<256I', *table) + body


def unpack_grid(data, start=0):
    """The cells of an area that lies at `start` of `data` (`pack_grid`)."""
    out = {}
    for index, at in enumerate(struct.unpack_from('<256I', data, start)):
        if at > NOTHING:
            out[index] = data[at:at + 4 + struct.unpack_from('<I', data, at)[0]]
        elif at:
            out[index] = b''
    return out


def write_map(path, grids):
    """grids: {(gx, gz): an area's cells (`pack_grid`)}."""
    offsets = [0] * (GRIDS * GRIDS)
    with open(path + '.tmp', 'wb') as f:
        f.seek(HEADER)
        for gx, gz in sorted(grids):
            offsets[gz * GRIDS + gx] = f.tell()
            f.write(pack_grid(grids[gx, gz], f.tell()))
        if f.tell() >= 1 << 32:
            raise ValueError('a map of more than 4 GB')
        f.seek(0)
        f.write(MAGIC + struct.pack('<I', VERSION) + struct.pack('<%dI' % len(offsets), *offsets))
    os.replace(path + '.tmp', path)


class Floors:
    """A `.bzf` file, as the server reads it."""

    def __init__(self, path):
        with open(path, 'rb') as f:
            self.data = f.read()
        if self.data[:8] != MAGIC + struct.pack('<I', VERSION) or len(self.data) < HEADER:
            raise ValueError('%s is not a floors file of version %d' % (path, VERSION))
        self.offsets = struct.unpack_from('<%dI' % (GRIDS * GRIDS), self.data, 8)
        self.cells = {}

    def grids(self):
        """{(gx, gz): an area's cells}, as `write_map` takes them."""
        return {(n % GRIDS, n // GRIDS): unpack_grid(self.data, at) for n, at in enumerate(self.offsets) if at}

    def cell(self, gx, gz, index):
        """`unpack_cell` of a cell, or None."""
        key = gx, gz, index
        if key not in self.cells:
            grid = self.offsets[gz * GRIDS + gx]
            at = struct.unpack_from('<I', self.data, grid + 4 * index)[0] if grid else 0
            if at <= NOTHING:
                self.cells[key] = None
            else:
                self.cells[key] = unpack_cell(self.data[at:at + 4 + struct.unpack_from('<I', self.data, at)[0]])
        return self.cells[key]

    def levels(self, x, z):
        """[(height, is terrain)] at a point, upwards."""
        tx, tz = math.floor(x) + GRIDS // 2 * AREA, math.floor(z) + GRIDS // 2 * AREA
        if not (0 <= tx < GRIDS * AREA and 0 <= tz < GRIDS * AREA):
            return []
        cell = self.cell(tx // AREA, tz // AREA, tz % AREA // CELL * 16 + tx % AREA // CELL)
        if cell is None:
            return []
        counts, starts, raw = cell
        square = tz % CELL * CELL + tx % CELL
        some = raw[starts[square]:starts[square] + counts[square]]
        return [(int(h & (TERRAIN - 1)) / 8 - 2048, bool(h & TERRAIN)) for h in some]


# ---- the cells to read ----

def places():
    """[(world id, creature id, (x, y, z))] of every unit of the captured world, of the Jabbithole archive's for the
    worlds the capture has none of (as BezgelorData.Store takes them) and of those the project places. The creature is
    None for the last two: their heights are not the retail server's and prove nothing."""
    import units
    flying = creatures(flies)
    zones = spawn_zones('creature_spawns.json')
    captured = {zone['world_id'] for zone in zones}
    out = [(zone['world_id'], None, s['position']) for zone in spawn_zones('creature_spawns_jabbithole.json')
           if zone['world_id'] not in captured for s in zone.get('creature_spawns') or []]
    patrols = {}
    for zone in zones:
        for s in zone.get('creature_spawns') or []:
            out.append((zone['world_id'], s['creature_id'], s['position']))
            if s.get('patrol_path_id') and s['creature_id'] in flying:
                patrols.setdefault(s['patrol_path_id'], set()).add(zone['world_id'])
    for path, points in paths(patrols).items():
        out += [(world, None, point) for world in sorted(patrols[path]) for point in points]
    return out + [(u['world'], None, u['pos']) for u in units.collect(units.working_tree())]


def spawn_zones(name):
    with open(os.path.join(terrain.DATA, name)) as f:
        return json.load(f)['zone_spawns']


def paths(wanted):
    """{path id: [(x, y, z)]} of the client's splines `wanted`, a point at least every CELL metres."""
    nodes = {}
    for row in rows('Spline2Node_part%d.json', 'splineId'):
        if row['splineId'] in wanted:
            nodes.setdefault(row['splineId'], []).append(
                (row['ordinal'], [row['position%d' % n] for n in range(3)]))
    return {path: along([point for _, point in sorted(points)]) for path, points in nodes.items()}


def along(points):
    out = points[:1]
    for a, b in zip(points, points[1:]):
        steps = max(1, math.ceil(math.dist(a, b) / CELL))
        out += [[p + (q - p) * n / steps for p, q in zip(a, b)] for n in range(1, steps + 1)]
    return out


def by_map(found, names):
    """{map name: (one of its worlds, {(gx, gz): {cell index}} to read, [(captured creature's id, position)])}."""
    out = {}
    for world, creature, position in found:
        if world in names:
            _, areas, stand = out.setdefault(names[world], (world, {}, []))
            x, _, z = (math.floor(v / CELL) + GRIDS * 8 for v in position)
            reach = REACH // CELL
            for cx in range(max(0, x - reach), min(GRIDS * 16, x + reach + 1)):
                for cz in range(max(0, z - reach), min(GRIDS * 16, z + reach + 1)):
                    areas.setdefault((cx // 16, cz // 16), set()).add(cz % 16 * 16 + cx % 16)
            if creature is not None:
                stand.append((creature, position))
    return out


def rows(parts, key):
    """The rows of a client table that is extracted in four parts."""
    for part in range(1, 5):
        with open(terrain.data_file(parts % part)) as f:
            for value in json.load(f).values():
                if isinstance(value, list) and value and key in value[0]:
                    yield from value


def creatures(kind):
    """The ids of the Creature2 rows that are of a kind."""
    return {r['ID'] for r in rows('creatures_part%d.json', 'creature2ArcheTypeId') if kind(r)}


def flies(row):
    """As BezgelorWorld.Zone.CorpseFall.flyer_row?/1: flags 0x20 or 0x1000, no swimmer (0x200), no object (29)."""
    return bool(row['flags'] & 0x1020) and not row['flags'] & 0x200 and row['creature2ArcheTypeId'] != 29


def walks(row):
    """No flyer, hoverer, swimmer or object, of the plain kind (CreationTypeEnum 0)."""
    return not row['flags'] & 0x1220 and row['creature2ArcheTypeId'] != 29 and not row['CreationTypeEnum']


# ---- reading ----

def readings(mesh, transforms):
    """A mesh placed by quaternions that are not of length 1, read in both ways: as if they were, and as they are."""
    one = two = mesh
    for scale, pos, quat in transforms:
        square = np.dot(quat, quat)
        unit = np.asarray(quat) / math.sqrt(square)
        one = placed(one, ((scale, pos, unit),))
        # (The matrix of q is 1 + |q|^2 (R - 1), R the one of its unit.)
        two = (two + square * (placed(two, ((1, (0, 0, 0), unit),)) - two)) * scale + pos
    return one, two


class Client(Geometry):
    """The client archive, with the pieces of uncertain rotation whose two readings are as good as one here."""

    def _mesh(self, mesh, transforms, lower, upper):
        try:
            return super()._mesh(mesh, transforms, lower, upper)
        except UncertainRotation:
            one, two = readings(mesh, transforms)
            if np.linalg.norm(one - two, axis=2).max() > NEAR:
                raise
            return _crop(one, lower, upper)


_geometry = None


def open_client(index):
    global _geometry
    _geometry = Client(index)


def read_area(task):
    """`read_once`, tried again after a while: a disk that is reached over a network, or a Windows disk from WSL, can
    refuse a large file for a moment when memory is short."""
    for pause in PAUSES:
        answer = read_once(task)
        if not isinstance(answer[1], str):
            return answer
        time.sleep(pause)
    return read_once(task)


def read_once(task):
    """(area, {cell index: bytes}, seconds, [name of a piece that could not be read]) of the wanted cells of one area;
    an error as text instead of the cells when the reading failed as such: such an area is not kept."""
    world, (gx, gz), wanted, with_terrain = task
    start = time.time()
    cells, unread = dict.fromkeys(wanted, b''), set()
    try:
        for bx in range(0, AREA, BLOCK):
            for bz in range(0, AREA, BLOCK):
                if not any(c % 16 // 8 == bx // BLOCK and c // 16 // 8 == bz // BLOCK for c in wanted):
                    continue
                x0, z0 = (gx - GRIDS // 2) * AREA + bx, (gz - GRIDS // 2) * AREA + bz
                scene, names, bad = _geometry.scene(world, (x0, -2048, z0), (x0 + BLOCK, 2048, z0 + BLOCK))
                for piece in bad:
                    # (An area file, or a disk or memory error: everything there would be missing.)
                    if piece.name.endswith('.area') or piece.why.startswith('[Errno'):
                        raise ValueError('%s: %s' % (piece.name, piece.why))
                # (A sector of boundaries only has no floor to miss.)
                bad = [p for p in bad if p.why != 'empty interior sector']
                unread |= {(p.name, None if p.center is None else tuple(np.round(p.center, 2))) for p in bad}
                if scene is None:
                    continue
                found = surfaces(scene, names, x0, z0, BLOCK, with_terrain)
                for (cx, cz), data in pack_cells(*found, BLOCK).items():
                    index = (bz // CELL + cz) * 16 + bx // CELL + cx
                    if index in cells:
                        cells[index] = data
    except (*_BAD_DATA, MemoryError) as error:
        return (gx, gz), '%s: %s' % (type(error).__name__, error), time.time() - start, []
    return (gx, gz), cells, time.time() - start, [name for name, _ in unread]


def sound(cells):
    """The cells that can be unpacked: a file may have been cut or damaged."""
    out = {}
    for index, data in cells.items():
        with contextlib.suppress(ValueError, struct.error, zlib.error):
            if data:
                unpack_cell(data)
            out[index] = data
    return out


def make_map(name, world, areas, there, out, results, with_terrain):
    """Write `<name>.bzf` with the cells of `areas`: those of an earlier file and of a stopped run are kept.
    `results`: a function from tasks to an iterable of `read_area`'s answers. True when every cell is there. `there`: the
    areas the client's map has; the cells of any other have nothing."""
    path = os.path.join(out, name + '.bzf')
    work = os.path.join(out, '.work-floors-v%d-%s' % (VERSION, name))
    grids = {}
    if os.path.exists(path):
        try:
            grids = Floors(path).grids()
        except (ValueError, struct.error) as error:
            print('%s: made anew (%s)' % (name, error))
    before = sum(map(len, grids.values()))
    grids = {area: sound(cells) for area, cells in grids.items()}
    old = before > 0 and sum(map(len, grids.values())) == before
    os.makedirs(work, exist_ok=True)
    for part in os.listdir(work):
        if part.endswith('.part'):
            with open(os.path.join(work, part), 'rb') as f:
                with contextlib.suppress(struct.error):
                    grids.setdefault((int(part[2:4], 16), int(part[:2], 16)), {}).update(sound(unpack_grid(f.read())))
                old = False
    todo = {area: cells - set(grids.get(area, ())) for area, cells in sorted(areas.items())}
    changed = any(todo.values()) or not old
    for area in set(todo) - there:
        grids.setdefault(area, {}).update(dict.fromkeys(todo[area], b''))
    todo = {area: cells for area, cells in todo.items() if cells and area in there}
    print('%s: %d areas, %d to read' % (name, len(areas), len(todo)), flush=True)
    start, failed, unread = time.time(), 0, collections.Counter()
    for done, ((gx, gz), data, seconds, bad) in enumerate(
            results([(world, area, cells, with_terrain) for area, cells in todo.items()]), 1):
        if isinstance(data, str):
            failed += 1
            print('  area %02x%02x could not be read: %s' % (gz, gx, data), flush=True)
            continue
        part = os.path.join(work, '%02x%02x.part' % (gz, gx))
        with open(part + '.tmp', 'wb') as f:
            f.write(pack_grid(data))
        os.replace(part + '.tmp', part)
        grids.setdefault((gx, gz), {}).update(data)
        unread.update(bad)
        left = (time.time() - start) / done * (len(todo) - done)
        size = sum(map(len, data.values())) // 1024
        print('  %d of %d: area %02x%02x, %d KB, %.0f s, about %d min left'
              % (done, len(todo), gz, gx, size, seconds, math.ceil(left / 60)), flush=True)
    if failed:
        print('%s: NOT WRITTEN, %d areas could not be read; run the same command again' % (name, failed))
        return False
    if changed:
        write_map(path, grids)
    shutil.rmtree(work)
    if unread:
        print('%s: %d pieces left out, not readable: %s' % (name, sum(unread.values()), ', '.join(
            '%s (%d)' % (n.split('/')[-1], c) for n, c in unread.most_common(5))))
    return True


# ---- the check of a file ----

def check_map(name, areas, stand, walkers, out):
    """Reads the whole file back, and sees whether the captured ground creatures that stand over the terrain have a
    floor in it. Prints one line. True when all is well."""
    path = os.path.join(out, name + '.bzf')
    try:
        floors = Floors(path)
        have = {area: set(cells) for area, cells in floors.grids().items()}
        cells = heights = 0
        for (gx, gz), indexes in have.items():
            for index in indexes:
                cell = floors.cell(gx, gz, index)
                if cell is not None:
                    cells, heights = cells + 1, heights + len(cell[2])
    except (OSError, ValueError, struct.error, zlib.error) as error:
        print('%s: FAILED, %s' % (name, error))
        return False
    ground = os.path.join(out, name + '.bzt')
    ground = Terrain(ground) if os.path.exists(ground) else None
    over = on = 0
    for creature, (x, y, z) in stand:
        if creature not in walkers:
            continue
        here = floors.levels(x, z)
        soil = ground.height(x, z) if ground else max((h for h, t in here if t and h <= y + NEAR), default=None)
        if soil is not None and y - soil > RAISED:
            over += 1
            on += any(abs(h - y) <= NEAR for h, t in here if not t)
    missing = sum(len(wanted - have.get(area, set())) for area, wanted in areas.items())
    well = not missing and (over < FEW or on >= SHARE * over)
    print('%s: %s, %d areas, %d cells, %d heights, %.1f MB%s%s' % (
        name, 'ok' if well else 'FAILED', len(have), cells, heights, os.path.getsize(path) / 1e6,
        '; of %d captured ground creatures over the terrain %d stand on a floor of the file' % (over, on)
        if over else '; no captured ground creature over the terrain to tell by',
        '; %d cells are missing' % missing if missing else ''), flush=True)
    return well


def _begin(start, argument):
    """In a reading process: end with the command that started it, also when that was killed (only the command writes
    files), and begin."""
    def follow():
        multiprocessing.parent_process().join()
        os._exit(1)

    threading.Thread(target=follow, daemon=True).start()
    start(argument)


@contextlib.contextmanager
def readers(start, argument, jobs):
    """A pool of `jobs` processes that each begin with `start(argument)` and end with this one. Unlike
    multiprocessing.Pool it tells when one cannot start or is ended (BrokenProcessPool). On an error the tasks that
    still wait are dropped."""
    pool = concurrent.futures.ProcessPoolExecutor(max(1, jobs), multiprocessing.get_context('spawn'), _begin,
                                                  (start, argument))
    try:
        yield pool
    finally:
        pool.shutdown(cancel_futures=True)


def each(pool, function, tasks):
    """The answers of `function` to the tasks, as they come."""
    for done in concurrent.futures.as_completed([pool.submit(function, task) for task in tasks]):
        yield done.result()


def needs_terrain(name, out):
    """Whether the cells of a map take the terrain in: the server has no terrain file of it to read."""
    return not os.path.exists(os.path.join(out, name + '.bzt'))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--maps', help='comma-separated map names (World.assetPath without Map\\)')
    parser.add_argument('--out', default=terrain.DEFAULT_OUT)
    parser.add_argument('--patch', default=terrain.DEFAULT_PATCH)
    parser.add_argument('--jobs', type=int, default=1, help='areas read at once (default 1)')
    parser.add_argument('--check', action='store_true', help='only check the files that are there')
    args = parser.parse_args()

    maps = by_map(places(), terrain.map_names())
    if args.maps:
        unknown = set(args.maps.split(',')) - set(maps)
        if unknown:
            parser.error('no unit stands on: %s' % ', '.join(sorted(unknown)))
        maps = {name: maps[name] for name in args.maps.split(',')}
    index = os.path.join(args.patch, 'ClientData.index')
    if not args.check and not os.path.exists(index):
        parser.error('no client in %s: name its Patch folder with --patch' % args.patch)
    os.makedirs(args.out, exist_ok=True)
    walkers = creatures(walks)
    start, wrong = time.time(), []

    if args.check:
        for name in sorted(maps):
            if not check_map(name, *maps[name][1:], walkers, args.out):
                wrong.append(name)
    else:
        with readers(open_client, index, args.jobs) as pool:
            with_map = pool.submit(mapped, sorted(world for world, _, _ in maps.values())).result()
            for name in sorted(maps):
                world, areas, stand = maps[name]
                if world not in with_map:
                    print('%s: not in the client' % name)
                    maps.pop(name)
                    continue
                made = make_map(name, world, areas, with_map[world], args.out,
                                lambda tasks: each(pool, read_area, tasks), needs_terrain(name, args.out))
                if not (made and check_map(name, areas, stand, walkers, args.out)):
                    wrong.append(name)

    size = sum(os.path.getsize(os.path.join(args.out, n + '.bzf')) for n in maps
               if os.path.exists(os.path.join(args.out, n + '.bzf')))
    print('%d maps, %.0f MB in %s, %d min: %s' % (len(maps), size / 1e6, args.out, (time.time() - start) / 60,
                                                  'FAILED: ' + ', '.join(wrong) if wrong else 'all ok'))
    return 1 if wrong else 0


def mapped(worlds):
    """{world id: {(gx, gz)} of its map's areas} of the worlds the client has a map of."""
    return {w: set(_geometry.maps.tiles(w)) for w in worlds if _geometry.mapped(w)}


if __name__ == '__main__':
    try:
        sys.exit(main())
    except BrokenProcessPool:
        sys.exit('A reading process could not start or was ended. Its error is above if it printed one (another client '
                 'build, a missing archive); too little memory ends it without one. What was read is kept.')
