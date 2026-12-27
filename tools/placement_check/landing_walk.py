"""Can a player walk from where a door sets them down into the void?

Each destination of `objective_teleports.json` is walked in the client's collision geometry: the floor round it is
flooded in steps of STEP metres, walls stop the walk, and a step with no surface within DROP metres under it is the
void. A room's exit marker can lie outside its door, where the floor ends over nothing: the Enigma Chamber's two did,
and from the Reception's players fell out of the world.

A walk alone finds too much: the client's terrain has holes at the mouths of caves. So under a roof or a world overhead
the void has to be in sight too: SIDES or more of 36 level lines meet nothing within SIGHT metres. The verdicts:

    void     the walk ends in the void and the void is in sight, or there is no floor under the landing at all
    open     the walk ends in the void under the open sky, where the sight says nothing: look at it in the client
    unread   a piece of the map there could not be read, which looks like the void: look at it in the client
    closed   none of these

The scene leaves out the map's doors that open and shut. A unit of the table that creature_spawns.json,
designed_spawns.json or designed_scenery.json places counts as shut, a lever or a console too; a landing that only
such a unit closes is printed with the unit's id.

    python3 -I tools/placement_check/landing_walk.py --all --jobs 2
    python3 -I tools/placement_check/landing_walk.py --creature 62188 --creature 62186

Exit 0: no landing is `void` or `unread`. Exit 1: one is. Exit 2: wrong arguments. It needs the client's archive
(WILDSTAR_CLIENT_INDEX) and the extracted tables (BEZGELOR_DATA_DIR), as placement_check.py does.
"""

import argparse
import collections
import concurrent.futures
import json
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from geometry import Geometry  # noqa: E402

DATA = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'apps',
                                     'bezgelor_data', 'priv', 'data'))
RADIUS = 24.0     # how far from the landing the walk goes
STEP = 0.75
RISE = 0.8        # the highest step up; a ledge higher than FALL is not walked down (the player gets hurt, not lost)
FALL = 2.5
DROP = 60.0
CHEST = (0.9, 1.4)
BODY = 0.3
DOOR = 3.5        # a door unit shuts the floor this near to it: the Reception's outer door fills an opening of 7 m
BUCKET = 3.0
SIGHT = 60.0
SIDES = 6         # the two exit markers have 7 and 8; the table's walks to the void 0 to 5, its two unread ones 6 and 8
LIMIT = 2500      # grid points: a hall larger than that is taken as closed


class Mesh:
    """Triangles, looked up by the column they stand over."""

    def __init__(self, faces):
        faces = np.asarray(faces, float)
        self.a = faces[:, 0]
        self.e1, self.e2 = faces[:, 1] - self.a, faces[:, 2] - self.a
        self.up = np.cross(self.e1, self.e2)[:, 1] > 0
        low, high = faces.min(1) // BUCKET, faces.max(1) // BUCKET
        cells = collections.defaultdict(list)
        for i in range(len(faces)):
            for cx in range(int(low[i, 0]), int(high[i, 0]) + 1):
                for cz in range(int(low[i, 2]), int(high[i, 2]) + 1):
                    cells[cx, cz].append(i)
        self.cells = {k: np.array(v) for k, v in cells.items()}

    def hits(self, origin, direction, *columns, floors=False):
        """The distances at which a ray meets the triangles over the columns [(x, z)]; `floors`: only those that look
        up, as only they carry a player."""
        keys = {(int(x // BUCKET), int(z // BUCKET)) for x, z in columns}
        near = [self.cells[k] for k in keys if k in self.cells]
        if not near:
            return np.array([])
        i = np.unique(np.concatenate(near))
        if floors:
            i = i[self.up[i]]
        a, e1, e2 = self.a[i], self.e1[i], self.e2[i]
        p = np.cross(direction, e2)
        det = (e1 * p).sum(1)
        ok = abs(det) > 1e-9
        inv = 1 / np.where(ok, det, 1)
        s = origin - a
        u = (s * p).sum(1) * inv
        q = np.cross(s, e1)
        v = (q @ direction) * inv
        t = (e2 * q).sum(1) * inv
        return t[ok & (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6) & (t >= 0)]

    def open_sides(self, x, y, z):
        """How many of 36 level lines from a standing player's chest meet nothing within SIGHT, or None under the open
        sky."""
        chest = np.array((x, y + CHEST[1], z))
        if not len(self.hits(chest, np.array((0.0, 1.0, 0.0)), (x, z))):
            return None
        count = 0
        for k in range(36):
            ahead = np.array((math.sin(k * math.pi / 18), 0.0, math.cos(k * math.pi / 18)))
            way = [(x + ahead[0] * d, z + ahead[2] * d) for d in np.arange(0, SIGHT, 1.0)]
            count += not (self.hits(chest, ahead, *way) <= SIGHT).any()
        return count

    def floor(self, x, y, z):
        """The highest surface at most RISE above y, down to DROP below it, or None."""
        t = self.hits(np.array((x, y + RISE, z)), np.array((0.0, -1.0, 0.0)), (x, z), floors=True)
        t = t[t <= DROP + RISE]
        return y + RISE - t.min() if len(t) else None


def void_at(mesh, x, y, z, doors=()):
    """The distance from the landing at which a walk first steps into the void, 0.0 when the landing itself has no
    floor, or None. `doors`: [(x, y, z)] of door units."""
    start = mesh.floor(x, y + 0.5, z)
    if start is None:
        return 0.0
    queue, seen = collections.deque([(0, 0, start)]), {(0, 0)}
    while queue and len(seen) < LIMIT:
        i, j, height = queue.popleft()
        px, pz = x + i * STEP, z + j * STEP
        for di, dj in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            key = i + di, j + dj
            away = math.hypot(*key) * STEP
            if key in seen or away > RADIUS - 1:
                continue
            nx, nz = x + key[0] * STEP, z + key[1] * STEP
            if any(math.dist((nx, height, nz), d) < DOOR and math.dist((px, height, pz), d) >= math.dist((nx, height, nz), d)
                   for d in doors):
                continue
            ahead = np.array((float(di), 0.0, float(dj)))
            if any((mesh.hits(np.array((px, height + c, pz)), ahead, (px, pz), (nx, nz)) < STEP + BODY).any()
                   for c in CHEST):
                continue
            seen.add(key)
            floor = mesh.floor(nx, height, nz)
            if floor is None:
                return away
            if floor >= height - FALL:
                queue.append((*key, floor))
    return None


def rows(path):
    with open(path, encoding='utf-8') as f:
        doc = json.load(f)
    return doc if isinstance(doc, list) else next(v for v in doc.values() if isinstance(v, list))


def landings(data_dir):
    """{(world, (x, y, z)): [(id, label)]} of the table's destinations, and {world: [(creature, (x, y, z))]} of its
    units."""
    places = {r['ID']: (r['worldId'], tuple(r['position%d' % n] for n in range(3)))
              for r in rows(os.path.join(data_dir, 'world_locations.json'))}
    table = rows(os.path.join(DATA, 'objective_teleports.json'))
    out = collections.defaultdict(list)
    for e in table:
        to = e.get('to')
        if to:
            place = places[to['world_location']] if 'world_location' in to else (to['world_id'], tuple(to['position']))
            out[place].append((e.get('creature') or e.get('objective'), e['label']))
    wanted = {e['creature'] for e in table if e.get('creature')}
    units = collections.defaultdict(list)
    for name in ('creature_spawns.json', 'designed_spawns.json', 'designed_scenery.json'):
        with open(os.path.join(DATA, name), encoding='utf-8') as f:
            stack = [(json.load(f), None)]
        while stack:
            node, world = stack.pop()
            if isinstance(node, dict):
                world = node.get('world_id', world)
                if node.get('creature_id') in wanted and node.get('position') and world is not None:
                    units[world].append((node['creature_id'], tuple(node['position'])))
                stack.extend((v, world) for v in node.values() if isinstance(v, (dict, list)))
            else:
                stack.extend((v, world) for v in node if isinstance(v, (dict, list)))
    return out, units


def judge(job):
    """(verdict, how far the walk to the void is or None, the ids of the units that alone close the walk)."""
    index, world, (x, y, z), units = job

    def scene(g, reach, down, up):
        return g.scene(world, [x - reach, y - down, z - reach], [x + reach, y + up, z + reach])

    def unread(pieces):
        return any(u.near(x, z, RADIUS) for u in pieces)

    with Geometry(index) as g:
        near, _, missing = scene(g, RADIUS + 2, DROP, 12)
        if near is None:
            return 'unread', None, []
        mesh = Mesh(near.faces)
        away = void_at(mesh, x, y, z, [at for _, at in units])
        if away is None:
            shut = [c for k, (c, _) in enumerate(units)
                    if void_at(mesh, x, y, z, [at for n, (_, at) in enumerate(units) if n != k]) is not None]
            return 'closed', None, shut
        if away == 0.0:
            return ('unread' if unread(missing) else 'void'), away, []
        wide, _, more = scene(g, SIGHT, 3, 400)
    sides = Mesh(wide.faces).open_sides(x, y, z) if wide is not None else None
    if sides is None:
        return ('unread' if unread(missing) else 'open'), away, []
    if sides < SIDES:
        return 'closed', None, []
    return ('unread' if unread([*missing, *more]) else 'void'), away, []


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('--all', action='store_true')
    p.add_argument('--creature', type=int, action='append', default=[], help='a unit or an objective of the table')
    p.add_argument('--jobs', type=int, default=1)
    a = p.parse_args(argv)
    if not (a.all or a.creature):
        p.error('--all or --creature')
    index = os.environ.get('WILDSTAR_CLIENT_INDEX')
    if not index or not os.path.exists(index):
        p.error('WILDSTAR_CLIENT_INDEX does not name a ClientData.index')
    places, units = landings(os.environ.get('BEZGELOR_DATA_DIR') or os.path.expanduser('~/.local/share/bezgelor/data'))
    lost = set(a.creature) - {n for names in places.values() for n, _ in names}
    if lost:
        p.error('no destination in the table for %s' % ', '.join(map(str, sorted(lost))))
    chosen = [(w, at, names) for (w, at), names in sorted(places.items())
              if a.all or any(n in a.creature for n, _ in names)]
    jobs = [(index, w, at, [u for u in units[w] if math.dist(u[1], at) < RADIUS + DOOR]) for w, at, _ in chosen]
    bad = 0
    with concurrent.futures.ProcessPoolExecutor(a.jobs) as pool:
        for (w, at, names), (verdict, away, shut) in zip(chosen, pool.map(judge, jobs)):
            bad += verdict in ('void', 'unread')
            if verdict != 'closed' or shut or a.creature:
                print(verdict, '' if away is None else '%.1f m' % away, w, [round(c, 1) for c in at],
                      '; '.join('%s %s' % n for n in names),
                      '(closed only by %s)' % ', '.join(map(str, sorted(set(shut)))) if shut else '', flush=True)
    print('%d landings, %d void or unread' % (len(chosen), bad))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
